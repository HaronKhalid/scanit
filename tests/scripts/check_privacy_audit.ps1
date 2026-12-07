[CmdletBinding()]
param(
    [string]$RepoRoot = "",
    [switch]$RequireReleaseArtifacts
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
} else {
    $RepoRoot = (Resolve-Path $RepoRoot).Path
}

$appDir = Join-Path $RepoRoot "app"
$failures = 0

Write-Host "=== ScanIt Offline & Privacy Audit ==="
Write-Host "Repo Root : $RepoRoot"
Write-Host ""

# ---------------------------------------------------------------------------
# 1. Dependency tree check: zero jni / native_toolchain_c
# ---------------------------------------------------------------------------
Write-Host "[1/3] Checking 'flutter pub deps --no-dev' for forbidden native/JNI packages..."
Push-Location $appDir
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
try {
    $pubDepsOutput = (& flutter pub deps --no-dev 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $pubDepsExit = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $prevEap
    Pop-Location
}

if ($pubDepsExit -ne 0) {
    Write-Host "[FAIL] 'flutter pub deps --no-dev' exited with code $pubDepsExit" -ForegroundColor Red
    Write-Host $pubDepsOutput
    $failures++
} else {
    $forbiddenDeps = @("jni", "jni_flutter", "native_toolchain_c")
    $foundForbiddenDeps = @()
    foreach ($dep in $forbiddenDeps) {
        if ($pubDepsOutput -match ("(?im)^\s*[-|+`\\ ]*\b" + [regex]::Escape($dep) + "\b")) {
            $foundForbiddenDeps += $dep
        }
    }
    if ($foundForbiddenDeps.Count -gt 0) {
        Write-Host ("[FAIL] Forbidden dependencies found in pub deps: {0}" -f ($foundForbiddenDeps -join ", ")) -ForegroundColor Red
        $failures++
    } else {
        Write-Host "[PASS] Zero jni / native_toolchain_c packages in runtime dependency tree." -ForegroundColor Green
    }
}

# ---------------------------------------------------------------------------
# 2. Static source audit in app/lib/ and app/android/
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "[2/3] Scanning app/lib/ and app/android/ for network, tracker, ad, and wakelock patterns..."

$scanDirs = @(
    (Join-Path $appDir "lib"),
    (Join-Path $appDir "android")
)

$targetExtensions = @(".dart", ".kt", ".java", ".xml", ".gradle", ".kts")
$sourceFiles = @()

foreach ($dir in $scanDirs) {
    if (Test-Path -LiteralPath $dir) {
        $files = Get-ChildItem -Path $dir -Recurse -File | Where-Object {
            $ext = $_.Extension.ToLowerInvariant()
            $full = $_.FullName
            ($targetExtensions -contains $ext) -and
            ($full -notmatch "\\(\.gradle|build)\\")
        }
        $sourceFiles += $files
    }
}

$codeRules = @(
    @{ Name = "dart:io HttpClient"; Pattern = "\bHttpClient\b"; Scope = "dart" },
    @{ Name = "package:http"; Pattern = "package:http(/|\b)"; Scope = "dart" },
    @{ Name = "package:dio / Dio client"; Pattern = "(package:dio\b|\bDio\s*\()"; Scope = "dart" },
    @{ Name = "Socket.connect / network socket"; Pattern = "\b(Socket|RawSocket|ServerSocket|WebSocket)\.(connect|bind)\b"; Scope = "dart" },
    @{ Name = "AdMob SDK"; Pattern = "(?i)\badmob\b"; Scope = "all" },
    @{ Name = "Firebase SDK"; Pattern = "(?i)\bfirebase\b"; Scope = "all" },
    @{ Name = "Analytics SDK"; Pattern = "(?i)\banalytics\b"; Scope = "all" },
    @{ Name = "Wakelock plugin/API"; Pattern = "(?i)(package:wakelock|wakelock_plus|PowerManager\.WakeLock|FLAG_KEEP_SCREEN_ON)"; Scope = "all" },
    @{ Name = "Google Play Services (gms)"; Pattern = "(?i)(com\.google\.android\.gms|google_mlkit|cunning_document_scanner)"; Scope = "all" }
)

$sourceHits = @()

foreach ($file in $sourceFiles) {
    $isDart = ($file.Extension.ToLowerInvariant() -eq ".dart")
    $lines = Get-Content -LiteralPath $file.FullName -ErrorAction SilentlyContinue
    if ($null -eq $lines) { continue }

    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        foreach ($rule in $codeRules) {
            if (($rule.Scope -eq "dart") -and (-not $isDart)) { continue }
            if ($line -match $rule.Pattern) {
                $rel = $file.FullName.Substring($RepoRoot.Length).TrimStart("\")
                $sourceHits += ("{0}:{1} [{2}] -> {3}" -f $rel, ($i + 1), $rule.Name, $line.Trim())
            }
        }
    }
}

if ($sourceHits.Count -gt 0) {
    Write-Host ("[FAIL] Found {0} forbidden network/tracker/ad/wakelock reference(s):" -f $sourceHits.Count) -ForegroundColor Red
    foreach ($hit in $sourceHits) {
        Write-Host "  - $hit" -ForegroundColor Red
    }
    $failures++
} else {
    Write-Host ("[PASS] Clean static scan across {0} source/manifest/gradle files." -f $sourceFiles.Count) -ForegroundColor Green
}

# Verify source AndroidManifest.xml declares allowBackup="false"
$mainManifestPath = Join-Path $appDir "android\app\src\main\AndroidManifest.xml"
if (Test-Path -LiteralPath $mainManifestPath -PathType Leaf) {
    $mainManifestText = Get-Content -LiteralPath $mainManifestPath -Raw
    if ($mainManifestText -notmatch 'android:allowBackup\s*=\s*"false"') {
        Write-Host "[FAIL] app/android/app/src/main/AndroidManifest.xml missing android:allowBackup=`"false`"." -ForegroundColor Red
        $failures++
    } else {
        Write-Host "[PASS] Source AndroidManifest.xml sets android:allowBackup=`"false`"." -ForegroundColor Green
    }
}

# ---------------------------------------------------------------------------
# 3. Merged release manifest & release APK manifest audit
# ---------------------------------------------------------------------------
Write-Host ""
Write-Host "[3/3] Checking merged release manifest and release APKs (if built)..."

$forbiddenPermissions = @(
    "android.permission.INTERNET",
    "android.permission.ACCESS_NETWORK_STATE",
    "android.permission.RECORD_AUDIO",
    "android.permission.WAKE_LOCK",
    "android.permission.WRITE_EXTERNAL_STORAGE"
)

function Test-ManifestContent {
    param(
        [string]$Label,
        [string]$XmlText
    )
    $localFailures = 0
    foreach ($perm in $forbiddenPermissions) {
        if ($XmlText -match [regex]::Escape($perm)) {
            Write-Host ("[FAIL] {0} contains forbidden permission: {1}" -f $Label, $perm) -ForegroundColor Red
            $localFailures++
        }
    }
    if ($XmlText -notmatch 'android:allowBackup\s*=\s*"false"') {
        Write-Host ("[FAIL] {0} does not enforce android:allowBackup=`"false`"" -f $Label) -ForegroundColor Red
        $localFailures++
    }
    if ($localFailures -eq 0) {
        Write-Host ("[PASS] {0}: zero forbidden permissions & allowBackup=`"false`" verified." -f $Label) -ForegroundColor Green
    }
    return $localFailures
}

$checkedAnyReleaseManifest = $false
$mergedManifestPath = Join-Path $appDir "build\app\intermediates\merged_manifests\release\processReleaseManifest\AndroidManifest.xml"

if (Test-Path -LiteralPath $mergedManifestPath -PathType Leaf) {
    $checkedAnyReleaseManifest = $true
    $mergedXml = Get-Content -LiteralPath $mergedManifestPath -Raw
    $failures += Test-ManifestContent -Label "Merged release manifest" -XmlText $mergedXml
}

$apkPaths = @(
    (Join-Path $appDir "build\app\outputs\flutter-apk\app-arm64-v8a-release.apk"),
    (Join-Path $appDir "build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk")
)

$apkanalyzer = $null
if ($env:ANDROID_HOME) {
    $candidate = Join-Path $env:ANDROID_HOME "cmdline-tools\latest\bin\apkanalyzer.bat"
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { $apkanalyzer = $candidate }
}
if (-not $apkanalyzer) {
    $fallback = "C:\Android\sdk\cmdline-tools\latest\bin\apkanalyzer.bat"
    if (Test-Path -LiteralPath $fallback -PathType Leaf) { $apkanalyzer = $fallback }
}

foreach ($apk in $apkPaths) {
    if (Test-Path -LiteralPath $apk -PathType Leaf) {
        if ($apkanalyzer) {
            $checkedAnyReleaseManifest = $true
            $apkName = Split-Path $apk -Leaf
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            try {
                $apkManifest = (& $apkanalyzer manifest print $apk 2>&1 | ForEach-Object { "$_" }) -join "`n"
                $apkAnalyzerExit = $LASTEXITCODE
            } finally {
                $ErrorActionPreference = $prevEap
            }
            if ($apkAnalyzerExit -ne 0) {
                Write-Host ("[FAIL] apkanalyzer failed on {0}: {1}" -f $apkName, $apkManifest) -ForegroundColor Red
                $failures++
            } else {
                $failures += Test-ManifestContent -Label ("APK manifest ({0})" -f $apkName) -XmlText $apkManifest
            }
        } else {
            Write-Host ("[WARN] Release APK exists ({0}) but apkanalyzer.bat was not found." -f (Split-Path $apk -Leaf)) -ForegroundColor Yellow
        }
    }
}

if (-not $checkedAnyReleaseManifest) {
    if ($RequireReleaseArtifacts) {
        Write-Host "[FAIL] Merged release manifest / release APK not found (build release artifacts first)." -ForegroundColor Red
        $failures++
    } else {
        Write-Host "[SKIP] Merged release manifest and release APKs not yet built; skipping post-build manifest audit." -ForegroundColor Yellow
    }
}

Write-Host ""
if ($failures -gt 0) {
    Write-Host ("RESULT: FAILED ({0} privacy audit failure(s))." -f $failures) -ForegroundColor Red
    exit 1
}

Write-Host "RESULT: PASSED (privacy audit clean)." -ForegroundColor Green
exit 0
