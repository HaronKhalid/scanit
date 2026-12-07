[CmdletBinding()]
param(
    [string]$RepoRoot = ""
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
} else {
    $RepoRoot = (Resolve-Path $RepoRoot).Path
}

$expectedIdentity = "HaronKhalid <muhammadharoonkhalid786@gmail.com>"
$conventionalRegex = '^(feat|fix|docs|test|chore|ci|refactor|perf|build)(\([a-z0-9\-/]+\))?: .+'
$forbiddenPatterns = @(
    @{ Label = "Co-authored-by"; Regex = "(?i)Co-authored-by" },
    @{ Label = "AI"; Regex = "(?i)\bAI\b" },
    @{ Label = "Claude"; Regex = "(?i)\bClaude\b" },
    @{ Label = "Gemini"; Regex = "(?i)\bGemini\b" },
    @{ Label = "Antigravity"; Regex = "(?i)\bAntigravity\b" },
    @{ Label = "GPT"; Regex = "(?i)\bGPT\b" },
    @{ Label = "agent"; Regex = "(?i)\bagent\b" },
    @{ Label = "bot"; Regex = "(?i)\bbot\b" }
)

Write-Host "=== ScanIt Git History & Secret Hygiene Audit ==="
Write-Host "Repo Root : $RepoRoot"
Write-Host "Identity  : $expectedIdentity"
Write-Host ""

$failures = 0

# 1. Inspect every commit across all refs
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$logLines = & git -C $RepoRoot log --all --format="%H|%an <%ae>|%cn <%ce>|%s" 2>&1
$gitLogExit = $LASTEXITCODE
$ErrorActionPreference = $prevEap
if ($gitLogExit -ne 0) {
    Write-Host "[FAIL] git log failed." -ForegroundColor Red
    exit 1
}

$commitCount = 0
foreach ($line in $logLines) {
    if ([string]::IsNullOrWhiteSpace($line)) { continue }
    $commitCount++
    $parts = $line -split "\|", 4
    if ($parts.Count -lt 4) {
        Write-Host "[FAIL] Unexpected git log format: $line" -ForegroundColor Red
        $failures++
        continue
    }

    $hash = $parts[0]
    $shortHash = $hash.Substring(0, [Math]::Min(7, $hash.Length))
    $author = $parts[1]
    $committer = $parts[2]
    $subject = $parts[3]

    if ($author -ne $expectedIdentity) {
        Write-Host ("[FAIL] {0}: Invalid author '{1}' (expected '{2}')" -f $shortHash, $author, $expectedIdentity) -ForegroundColor Red
        $failures++
    }
    if ($committer -ne $expectedIdentity) {
        Write-Host ("[FAIL] {0}: Invalid committer '{1}' (expected '{2}')" -f $shortHash, $committer, $expectedIdentity) -ForegroundColor Red
        $failures++
    }
    if ($subject -cnotmatch $conventionalRegex) {
        Write-Host ("[FAIL] {0}: Subject does not match Conventional Commits: '{1}'" -f $shortHash, $subject) -ForegroundColor Red
        $failures++
    }

    $fullBody = (& git -C $RepoRoot show -s --format="%B" $hash) | Out-String
    if ($LASTEXITCODE -ne 0) {
        Write-Host ("[FAIL] {0}: Failed to read commit message body." -f $shortHash) -ForegroundColor Red
        $failures++
        continue
    }

    foreach ($fp in $forbiddenPatterns) {
        if ($fullBody -match $fp.Regex) {
            Write-Host ("[FAIL] {0}: Commit message contains forbidden term '{1}'" -f $shortHash, $fp.Label) -ForegroundColor Red
            $failures++
        }
    }
}

if ($commitCount -eq 0) {
    Write-Host "[FAIL] No commits found in repository." -ForegroundColor Red
    $failures++
} else {
    Write-Host ("[INFO] Checked {0} commit(s) across all refs." -f $commitCount)
}

# 2. Check tracked files for keystores or secrets
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$trackedFiles = & git -C $RepoRoot ls-files 2>&1
$gitLsExit = $LASTEXITCODE
$ErrorActionPreference = $prevEap
if ($gitLsExit -ne 0) {
    Write-Host "[FAIL] git ls-files failed." -ForegroundColor Red
    exit 1
}

$secretRegex = '(?i)(\.jks$|\.keystore$|(^|/|\\)key\.properties$|(^|/|\\)\.env(\..+)?$)'
$secretHits = @()
foreach ($tracked in $trackedFiles) {
    if ($tracked -match $secretRegex) {
        $secretHits += $tracked
    }
}

if ($secretHits.Count -gt 0) {
    Write-Host "[FAIL] Tracked secret/keystore file(s) found:" -ForegroundColor Red
    foreach ($hit in $secretHits) {
        Write-Host "  - $hit" -ForegroundColor Red
    }
    $failures++
} else {
    Write-Host "[PASS] Zero tracked keystores, key.properties, or .env files." -ForegroundColor Green
}

Write-Host ""
if ($failures -gt 0) {
    Write-Host ("RESULT: FAILED ({0} git hygiene violation(s))." -f $failures) -ForegroundColor Red
    exit 1
}

Write-Host "RESULT: PASSED (all commits and tracked files comply with git hygiene rules)." -ForegroundColor Green
exit 0
