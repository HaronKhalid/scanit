[CmdletBinding()]
param(
    [string]$RepoRoot = "",
    [long]$MaxBytes = 41943040,
    [long]$MaxAabBytes = 157286400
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
        LimitBytes = $MaxBytes
        LimitLabel = "40 MB"
    },
    @{
        Name = "armeabi-v7a split APK"
        RelPath = "app\build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk"
        LimitBytes = $MaxBytes
        LimitLabel = "40 MB"
    },
    @{
        Name = "Release multi-ABI AAB"
        RelPath = "app\build\app\outputs\bundle\release\app-release.aab"
        LimitBytes = $MaxAabBytes
        LimitLabel = "150 MB"
    }
)

Write-Host "=== ScanIt Release Artifact Size Check ==="
Write-Host "Repo Root     : $RepoRoot"
Write-Host ("Max Split APK : {0:N0} bytes ({1:N2} MB)" -f $MaxBytes, ($MaxBytes / 1MB))
Write-Host ("Max Multi-AAB : {0:N0} bytes ({1:N2} MB)" -f $MaxAabBytes, ($MaxAabBytes / 1MB))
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
    $limitBytes = [long]$item.LimitBytes
    $headroomMb = [math]::Round(($limitBytes - $sizeBytes) / 1MB, 2)

    if ($sizeBytes -le 0) {
        Write-Host ("[FAIL] {0}: EMPTY (0 bytes) at {1}" -f $item.Name, $fullPath) -ForegroundColor Red
        $failures++
    } elseif ($sizeBytes -ge $limitBytes) {
        Write-Host ("[FAIL] {0}: OVERSIZED {1:N0} bytes ({2:N2} MB) >= {3:N0} bytes ({4})" -f $item.Name, $sizeBytes, $sizeMb, $limitBytes, $item.LimitLabel) -ForegroundColor Red
        $failures++
    } else {
        Write-Host ("[PASS] {0}: {1:N0} bytes ({2:N2} MB) < {3} | headroom: {4:N2} MB" -f $item.Name, $sizeBytes, $sizeMb, $item.LimitLabel, $headroomMb) -ForegroundColor Green
    }
}

Write-Host ""
if ($failures -gt 0) {
    Write-Host ("RESULT: FAILED ({0} artifact check(s) failed)." -f $failures) -ForegroundColor Red
    exit 1
}

Write-Host "RESULT: PASSED (release split APKs < 40 MB and multi-ABI AAB < 150 MB)." -ForegroundColor Green
exit 0
