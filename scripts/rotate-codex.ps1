<#
.SYNOPSIS
  Portable Cockpit Tools helper for listing, checking quota, and rotating
  eligible ChatGPT Plus Codex accounts.

.DESCRIPTION
  Dynamically discovers accounts from Cockpit Tools CLI, strips UTF-8 BOM,
  excludes API key accounts and user-configured forbidden tags, refreshes
  live 5h/weekly quota, and switches to the first healthy eligible account.

.PARAMETER Action
  list   - Display all Codex accounts with allowed/blocked status.
  quota  - Query refreshed hourly/weekly remaining quota for -AccountId.
  rotate - Switch to the first eligible account with hourly quota >= -MinHourly.

.PARAMETER AccountId
  Target account ID (required for -Action quota).

.PARAMETER MinHourly
  Minimum 5-hour remaining quota percentage required when rotating (default: 70).

.PARAMETER Exclude
  Comma/semicolon/whitespace-separated account IDs or emails to skip
  (e.g., current stalled account or 401 token_revoked accounts).

.PARAMETER ForbiddenTags
  Comma-separated tag substrings to exclude. Defaults to $env:CODEX_FORBIDDEN_TAGS
  or built-in defaults (reclaimed/risk/direct-sub tags).

.PARAMETER CliPath
  Path to cockpit-cli-bundled.exe. Defaults to $env:COCKPIT_CLI_PATH or auto-discovery.

.PARAMETER GuiPath
  Path to cockpit-tools.exe. Defaults to $env:COCKPIT_GUI_PATH or sibling of CliPath.
#>
param(
    [ValidateSet("list", "quota", "rotate")]
    [string]$Action = "list",
    [string]$AccountId = "",
    [int]$MinHourly = 70,
    [string]$Exclude = "",
    [string]$ForbiddenTags = "",
    [string]$CliPath = "",
    [string]$GuiPath = ""
)

$ErrorActionPreference = "Stop"
$utf8 = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = $utf8
[Console]::OutputEncoding = $utf8

function Resolve-CockpitPaths {
    param([string]$ExplicitCli, [string]$ExplicitGui)

    $cliCandidates = @()
    if ($ExplicitCli) { $cliCandidates += $ExplicitCli }
    if ($env:COCKPIT_CLI_PATH) { $cliCandidates += $env:COCKPIT_CLI_PATH }

    $cmd = Get-Command "cockpit-cli-bundled.exe" -ErrorAction SilentlyContinue
    if ($cmd) { $cliCandidates += $cmd.Source }

    foreach ($dir in @(
        (Join-Path $env:LOCALAPPDATA "Programs\Cockpit Tools"),
        (Join-Path $env:ProgramFiles "Cockpit Tools"),
        "D:\Cockpit Tools",
        "C:\Cockpit Tools"
    )) {
        if ($dir) { $cliCandidates += (Join-Path $dir "cockpit-cli-bundled.exe") }
    }

    $resolvedCli = $null
    foreach ($c in $cliCandidates) {
        if ($c -and (Test-Path -LiteralPath $c)) {
            $resolvedCli = $c
            break
        }
    }
    if (-not $resolvedCli) {
        throw "Cockpit Tools CLI (cockpit-cli-bundled.exe) not found. Set COCKPIT_CLI_PATH or pass -CliPath."
    }

    $guiCandidates = @()
    if ($ExplicitGui) { $guiCandidates += $ExplicitGui }
    if ($env:COCKPIT_GUI_PATH) { $guiCandidates += $env:COCKPIT_GUI_PATH }
    $guiCandidates += (Join-Path (Split-Path -Parent $resolvedCli) "cockpit-tools.exe")

    $resolvedGui = $null
    foreach ($g in $guiCandidates) {
        if ($g -and (Test-Path -LiteralPath $g)) {
            $resolvedGui = $g
            break
        }
    }

    return [PSCustomObject]@{ Cli = $resolvedCli; Gui = $resolvedGui }
}

$Paths = Resolve-CockpitPaths -ExplicitCli $CliPath -ExplicitGui $GuiPath

function Ensure-CockpitRunning {
    $proc = Get-Process -Name "cockpit-tools" -ErrorAction SilentlyContinue
    if (-not $proc) {
        if (-not $Paths.Gui) {
            throw "Cockpit Tools GUI (cockpit-tools.exe) is not running and could not be located. Start it manually or set COCKPIT_GUI_PATH."
        }
        Start-Process -FilePath $Paths.Gui
        Start-Sleep -Seconds 5
    }
}

function Invoke-CockpitJson {
    param([string[]]$CliArgs)
    Ensure-CockpitRunning
    $raw = & $Paths.Cli @CliArgs 2>&1
    $code = $LASTEXITCODE
    $text = ($raw | Out-String).Trim()
    if ($code -ne 0) {
        if ($text -match "10061" -and $Paths.Gui) {
            Start-Process -FilePath $Paths.Gui
            Start-Sleep -Seconds 5
            $raw = & $Paths.Cli @CliArgs 2>&1
            $code = $LASTEXITCODE
            $text = ($raw | Out-String).Trim()
        }
        if ($code -ne 0) {
            return [PSCustomObject]@{ ok = $false; error = $text; data = $null }
        }
    }
    $clean = $text.TrimStart([char]0xFEFF)
    try {
        return [PSCustomObject]@{ ok = $true; error = ""; data = ($clean | ConvertFrom-Json) }
    } catch {
        return [PSCustomObject]@{ ok = $false; error = "Invalid JSON: $clean"; data = $null }
    }
}

# Build forbidden tag list (configurable via -ForbiddenTags or $env:CODEX_FORBIDDEN_TAGS).
# Defaults use Unicode codepoints so the script works under any Windows PowerShell codepage.
$tagSource = if ($ForbiddenTags) { $ForbiddenTags } elseif ($env:CODEX_FORBIDDEN_TAGS) { $env:CODEX_FORBIDDEN_TAGS } else { "" }
if ($tagSource) {
    $ForbiddenTagPatterns = @($tagSource -split "[,;]+" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
} else {
    $ForbiddenTagPatterns = @(
        ([string]::new([char[]]@(0x6536, 0x56DE))),             # reclaimed
        ([string]::new([char[]]@(0x98CE, 0x63A7))),             # risk-flagged
        ([string]::new([char[]]@(0x76F4, 0x51B2))),             # direct-sub
        ([string]::new([char[]]@(0x534A, 0x4EF7, 0x76F4, 0x51B2))) # half-price direct-sub
    )
}

$ExcludeSet = @{}
if ($Exclude) {
    foreach ($item in ($Exclude -split "[,;\s]+")) {
        $trimmed = $item.Trim()
        if ($trimmed) { $ExcludeSet[$trimmed] = $true }
    }
}

function Is-AllowedAccount {
    param($Acc)
    $id = [string]$Acc.id
    $email = [string]$Acc.email
    if (-not $id) { return $false }
    if ($id -match "apikey" -or $email -match "^api-key-") { return $false }
    if ($ExcludeSet.ContainsKey($id) -or ($email -and $ExcludeSet.ContainsKey($email))) { return $false }
    $tags = @()
    if ($Acc.tags) { $tags = @($Acc.tags) }
    foreach ($t in $tags) {
        $ts = [string]$t
        foreach ($bad in $ForbiddenTagPatterns) {
            if ($ts -like "*$bad*") { return $false }
        }
    }
    return $true
}

if ($Action -eq "quota") {
    if (-not $AccountId) { throw "-AccountId is required for -Action quota" }
    $res = Invoke-CockpitJson -CliArgs @("account", "quota", "codex", $AccountId, "--refresh", "--json")
    if (-not $res.ok) {
        Write-Output ("ERROR: {0}" -f $res.error)
        exit 1
    }
    $q = $res.data.quota.data
    [PSCustomObject]@{
        accountId = $AccountId
        hourly    = $q.hourly.remainingPercent
        weekly    = $q.weekly.remainingPercent
        status    = $res.data.quota.status
    } | ConvertTo-Json -Compress
    exit 0
}

$listRes = Invoke-CockpitJson -CliArgs @("account", "list", "codex", "--json")
if (-not $listRes.ok) {
    Write-Output ("ERROR listing accounts: {0}" -f $listRes.error)
    exit 1
}

$accounts = if ($listRes.data -is [System.Array]) { $listRes.data } else { @($listRes.data.accounts) }
$allowed = @($accounts | Where-Object { Is-AllowedAccount $_ })

if ($Action -eq "list") {
    $summary = foreach ($a in $accounts) {
        $tagsText = if ($a.tags) { ($a.tags -join ",") } else { "" }
        [PSCustomObject]@{
            id      = $a.id
            email   = $a.email
            tags    = $tagsText
            allowed = (Is-AllowedAccount $a)
        }
    }
    $summary | Format-Table -AutoSize
    Write-Output ("Allowed: {0} / Total: {1}" -f $allowed.Count, $accounts.Count)
    exit 0
}

if ($Action -eq "rotate") {
    foreach ($a in $allowed) {
        $qRes = Invoke-CockpitJson -CliArgs @("account", "quota", "codex", $a.id, "--refresh", "--json")
        if (-not $qRes.ok) {
            Write-Output ("SKIP {0} ({1}): {2}" -f $a.id, $a.email, $qRes.error)
            continue
        }
        $hourly = [int]$qRes.data.quota.data.hourly.remainingPercent
        $weekly = [int]$qRes.data.quota.data.weekly.remainingPercent
        Write-Output ("CHECK {0} ({1}) hourly={2}% weekly={3}%" -f $a.id, $a.email, $hourly, $weekly)
        if ($hourly -ge $MinHourly) {
            $swRes = Invoke-CockpitJson -CliArgs @("switch", "codex", $a.id, "--json")
            if ($swRes.ok) {
                Write-Output ("SWITCHED {0} ({1}) hourly={2}% weekly={3}%" -f $a.id, $a.email, $hourly, $weekly)
                exit 0
            } else {
                Write-Output ("SWITCH_FAILED {0}: {1}" -f $a.id, $swRes.error)
            }
        }
    }
    Write-Output ("ERROR: No allowed account found with hourly >= {0}%" -f $MinHourly)
    exit 2
}
