<#
.SYNOPSIS
    Windows + WSL2 wrapper around build.sh for Meshtastic Kid-Lock firmware.

.PARAMETER Board
    One or more PlatformIO board environments (default: "muzi-base"; use "all" for the 11-board matrix).

.PARAMETER MeshtasticTag
    Upstream Meshtastic firmware git tag (default: v2.7.26.54e0d8d).

.PARAMETER WslDistro
    WSL2 distribution name (default: Ubuntu-24.04).

.PARAMETER SkipSim
    Skip native Linux Unity simulation tests (test_kidlock + test_default).

.PARAMETER CheckOnly
    Verify patch cleanliness and audit existing output binaries without recompiling.

.PARAMETER CheckPatch
    Fetch MeshtasticTag if needed and run git apply --check only (no out/ audit).

.PARAMETER ListBoards
    Print the curated 11-board matrix and exit.
#>
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string[]]$Board = @("muzi-base"),
    [ValidateNotNullOrEmpty()]
    [string]$MeshtasticTag = "v2.7.26.54e0d8d",
    [ValidateNotNullOrEmpty()]
    [string]$WslDistro = "Ubuntu-24.04",
    [switch]$SkipSim,
    [switch]$CheckOnly,
    [switch]$CheckPatch,
    [switch]$ListBoards
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$scriptRoot = (Resolve-Path -LiteralPath $PSScriptRoot).ProviderPath
$buildShWin = Join-Path $scriptRoot "build.sh"
if (-not (Test-Path -LiteralPath $buildShWin)) {
    throw "build.sh not found at: $buildShWin"
}

function ConvertTo-WslPath([string]$WinPath) {
    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($WinPath)
    if ($resolved -match '^([A-Za-z]):\\(.*)$') {
        $drive = $Matches[1].ToLowerInvariant()
        $rest  = ($Matches[2] -replace '\\', '/')
        return "/mnt/$drive/$rest"
    }
    throw "Unsupported path for WSL conversion: $resolved"
}

$buildShWsl = ConvertTo-WslPath $buildShWin
$patchWsl   = ConvertTo-WslPath (Join-Path $scriptRoot "patches\meshtastic-kidlock-v2.7.26.patch")
$outWsl     = ConvertTo-WslPath (Join-Path $scriptRoot "out")

$argsList = @("-d", $WslDistro, "--exec", "bash", $buildShWsl)
if ($ListBoards) {
    $argsList += "--list-boards"
} else {
    $boardCsv = ($Board -join ",")
    $argsList += @("--board", $boardCsv, "--tag", $MeshtasticTag, "--patch", $patchWsl, "--out", $outWsl)
    if ($SkipSim)    { $argsList += "--skip-sim" }
    if ($CheckOnly)  { $argsList += "--check-only" }
    if ($CheckPatch) { $argsList += "--check-patch" }
}

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = "wsl.exe"
$escaped = $argsList | ForEach-Object {
    if ($_ -eq '' -or $_ -match '[\s"]') {
        $inner = ($_ -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1'
        '"' + $inner + '"'
    } else {
        $_
    }
}
$psi.Arguments = ($escaped -join " ")
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true

$proc = [System.Diagnostics.Process]::Start($psi)
try {
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    $proc.WaitForExit()
    if ($outTask.Result) { Write-Host $outTask.Result.TrimEnd() }
    if ($errTask.Result) { Write-Warning $errTask.Result.TrimEnd() }
    if ($proc.ExitCode -ne 0) {
        throw "WSL build.sh failed with exit code $($proc.ExitCode)"
    }
} finally {
    $proc.Dispose()
}
