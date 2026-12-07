[CmdletBinding()]
param(
    [string]$RepoRoot = "",
    [long]$MaxBytes = 41943040
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
} else {
    $RepoRoot = (Resolve-Path $RepoRoot).Path
}

$artifacts = @(
    @{
        Name = "arm64-v8a split APK"
        RelPath = "app\build\app\outputs\flutter-apk\app-arm64-v8a-release.apk"
    },
    @{
        Name = "armeabi-v7a split APK"
        RelPath = "app\build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk"
    },
    @{
        Name = "Release AAB"
        RelPath = "app\build\app\outputs\bundle\release\app-release.aab"
    }
)

Write-Host "=== ScanIt Release Artifact Size Check ==="
Write-Host "Repo Root : $RepoRoot"
Write-Host ("Max Size  : {0:N0} bytes ({1:N2} MB)" -f $MaxBytes, ($MaxBytes / 1MB))
Write-Host ""

$failures = 0

foreach ($item in $artifacts) {
    $fullPath = Join-Path $RepoRoot $item.RelPath
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        Write-Host ("[FAIL] {0}: MISSING at {1}" -f $item.Name, $fullPath) -ForegroundColor Red
        $failures++
        continue
    }

    $fileInfo = Get-Item -LiteralPath $fullPath
    $sizeBytes = [long]$fileInfo.Length
    $sizeMb = [math]::Round($sizeBytes / 1MB, 2)
    $headroomMb = [math]::Round(($MaxBytes - $sizeBytes) / 1MB, 2)

    if ($sizeBytes -le 0) {
        Write-Host ("[FAIL] {0}: EMPTY (0 bytes) at {1}" -f $item.Name, $fullPath) -ForegroundColor Red
        $failures++
    } elseif ($sizeBytes -ge $MaxBytes) {
        Write-Host ("[FAIL] {0}: OVERSIZED {1:N0} bytes ({2:N2} MB) >= {3:N0} bytes" -f $item.Name, $sizeBytes, $sizeMb, $MaxBytes) -ForegroundColor Red
        $failures++
    } else {
        Write-Host ("[PASS] {0}: {1:N0} bytes ({2:N2} MB) | headroom: {3:N2} MB" -f $item.Name, $sizeBytes, $sizeMb, $headroomMb) -ForegroundColor Green
    }
}

Write-Host ""
if ($failures -gt 0) {
    Write-Host ("RESULT: FAILED ({0} artifact check(s) failed)." -f $failures) -ForegroundColor Red
    exit 1
}

Write-Host "RESULT: PASSED (all release split APKs and AAB are under 40 MB)." -ForegroundColor Green
exit 0
