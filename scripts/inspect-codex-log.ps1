<#
.SYNOPSIS
  Inspect a local Codex CLI background task log to classify runtime health and
  recommend the exact next commander action.

.DESCRIPTION
  Parses session ID, idle seconds since last log write, test progress, error
  signatures (usage limit, 401 token_revoked, at capacity, WebSocket
  Reconnecting stalls), and active child test processes so the commander can
  reliably distinguish a stalled Codex stream from an active regression suite.

.PARAMETER LogPath
  Path to the Codex CLI task log file.

.PARAMETER StallSeconds
  Idle threshold (in seconds) while stuck on Reconnecting before flagging
  STALLED_RECONNECT (default: 150).

.PARAMETER Json
  Emit compact JSON instead of a human-readable summary.
#>
param(
    [Parameter(Mandatory = $true)]
    [string]$LogPath,
    [int]$StallSeconds = 150,
    [switch]$Json
)

$ErrorActionPreference = "Stop"
$utf8 = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = $utf8
[Console]::OutputEncoding = $utf8

if (-not (Test-Path -LiteralPath $LogPath)) {
    throw "Log file not found: $LogPath"
}

$item = Get-Item -LiteralPath $LogPath
$idleSeconds = [int][Math]::Max(0, ((Get-Date) - $item.LastWriteTime).TotalSeconds)

# Read head for session id and tail for latest runtime state (fast even on huge logs)
$headLines = Get-Content -LiteralPath $LogPath -Encoding UTF8 -TotalCount 40 -ErrorAction SilentlyContinue
$tailLines = Get-Content -LiteralPath $LogPath -Encoding UTF8 -Tail 120 -ErrorAction SilentlyContinue
$headText = ($headLines -join "`n")
$tailText = ($tailLines -join "`n")

$sessionId = ""
if ($headText -match "session id:\s*([0-9a-fA-F-]+)") {
    $sessionId = $Matches[1]
}

$reconnectHits = ([regex]::Matches($tailText, "ERROR:\s*Reconnecting\.\.\.\s*\d+/\d+")).Count
$lastReconnect = ""
if ($tailText -match "(?s).*(ERROR:\s*Reconnecting\.\.\.\s*\d+/\d+)") {
    $lastReconnect = $Matches[1]
}

$hasUsageLimit = ($tailText -match "You['’]ve hit your usage limit|usage limit")
$hasRevoked = ($tailText -match "token_revoked|401 Unauthorized")
$hasCapacity = ($tailText -match "Selected model is at capacity")
$hasTokensUsed = ($tailText -match "(?m)^tokens used\s*$")

# Detect latest test progress
$ranTests = ""
$ranMatches = [regex]::Matches($tailText, "Ran\s+(\d+)\s+tests?\s+in\s+[0-9.]+s")
if ($ranMatches.Count -gt 0) {
    $ranTests = $ranMatches[$ranMatches.Count - 1].Value
}
$testsOk = ($tailText -match "(?m)^OK\s*$") -and [bool]$ranTests
$testsFailed = ($tailText -match "(?m)^FAILED\s*\(")

# Detect active local Python/Codex workers (avoid killing healthy long test suites)
$activeCodex = @(Get-Process -Name "codex" -ErrorAction SilentlyContinue).Count
$activePython = @(Get-Process -Name "python","python3","py" -ErrorAction SilentlyContinue).Count

# Check if the tail ends in a Reconnecting line (after last command output)
$tailTrimmed = ($tailLines | Where-Object { $_.Trim() -ne "" } | Select-Object -Last 6) -join "`n"
$endingInReconnect = ($tailTrimmed -match "ERROR:\s*Reconnecting\.\.\.")

$verdict = "ACTIVE"
$action = "WAIT_WITH_WATCHDOG"
$watchdogSeconds = 180
$reason = "Task appears active. Arm a one-shot watchdog timer (180s, cancelled on task completion) if the initial timeout already fired."

if ($hasRevoked) {
    $verdict = "REVOKED"
    $action = "KILL_EXCLUDE_AND_ROTATE"
    $watchdogSeconds = 0
    $reason = "Detected 401 / token_revoked; kill task, exclude this account, rotate, and check partial state before rerunning."
} elseif ($hasUsageLimit) {
    $verdict = "LIMIT_HIT"
    $watchdogSeconds = 0
    if ($testsOk) {
        $action = "AUDIT_AND_FINISH"
        $reason = "Usage limit hit AFTER regression passed ($ranTests OK). Audit completed steps and finish only remaining cutover/summary."
    } else {
        $action = "ROTATE_AND_RESUME"
        $reason = "5h usage limit reached. Rotate to a healthy account and resume session (or start fresh short session with checkpoint)."
    }
} elseif ($hasTokensUsed -and -not $hasUsageLimit) {
    $verdict = "COMPLETED"
    $action = "VERIFY_OUTPUT"
    $watchdogSeconds = 0
    $reason = "Codex finished turn and reported token usage."
} elseif ($hasCapacity -and $endingInReconnect) {
    $verdict = "CAPACITY"
    $action = "KILL_AND_ROTATE"
    $watchdogSeconds = 0
    $reason = "Upstream model capacity warning with active reconnect loop; rotate to another shard/account."
} elseif ($endingInReconnect -and $idleSeconds -ge $StallSeconds) {
    $verdict = "STALLED_RECONNECT"
    $watchdogSeconds = 0
    if ($testsOk) {
        $action = "KILL_AUDIT_AND_FINISH"
        $reason = "Stuck on $lastReconnect for ${idleSeconds}s (>= ${StallSeconds}s) AFTER regression passed ($ranTests OK). Kill task, audit completed steps, and finish only remaining cutover/summary."
    } else {
        $action = "KILL_AND_ROTATE"
        $reason = "Stuck on $lastReconnect for ${idleSeconds}s (>= ${StallSeconds}s). Kill task and rotate to a clean account."
    }
} elseif ($endingInReconnect) {
    $verdict = "RECONNECTING"
    $action = "WAIT_WITH_WATCHDOG"
    $watchdogSeconds = [Math]::Max(30, $StallSeconds - $idleSeconds + 15)
    $reason = "Currently showing $lastReconnect (${idleSeconds}s < ${StallSeconds}s threshold). Arm a ${watchdogSeconds}s watchdog timer and re-inspect; kill & rotate if still stuck."
} elseif ($activePython -gt 0 -and $tailText -match "test_|unittest|pytest|playwright") {
    $verdict = "RUNNING_TESTS"
    $action = "WAIT_WITH_WATCHDOG"
    $watchdogSeconds = 180
    $reason = "Test runner appears active ($activePython python process(es)); do not interrupt. Arm a 180s watchdog timer (cancelled on task completion) to catch post-test stalls."
} elseif ($idleSeconds -ge ($StallSeconds * 2) -and $activeCodex -gt 0) {
    $verdict = "SUSPECT_STALL"
    $action = "INSPECT_PROCESSES"
    $watchdogSeconds = 0
    $reason = "No log output for ${idleSeconds}s with codex process alive; check child processes before deciding to rotate."
}

$result = [PSCustomObject]@{
    verdict           = $verdict
    recommendedAction = $action
    watchdogSeconds   = $watchdogSeconds
    reason            = $reason
    sessionId         = $sessionId
    idleSeconds       = $idleSeconds
    reconnectHitsTail = $reconnectHits
    lastReconnect     = $lastReconnect
    ranTests          = $ranTests
    testsOk           = $testsOk
    testsFailed       = $testsFailed
    activeCodexProcs  = $activeCodex
    activePythonProcs = $activePython
    logBytes          = $item.Length
}

if ($Json) {
    $result | ConvertTo-Json -Compress
} else {
    $result | Format-List
}
