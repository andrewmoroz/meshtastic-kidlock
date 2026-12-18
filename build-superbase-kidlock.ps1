<#
.SYNOPSIS
    Backwards-compatible wrapper for Muzi Works SuperBase (muzi-base).
    Delegates to build.ps1 -Board muzi-base.
#>
[CmdletBinding()]
param(
    [string]$WslDistro = "Ubuntu-24.04",
    [string]$MeshtasticTag = "v2.7.26.54e0d8d",
    [switch]$SkipSim,
    [switch]$CheckOnly,
    [switch]$CheckPatch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$buildPs1 = Join-Path (Resolve-Path -LiteralPath $PSScriptRoot).ProviderPath "build.ps1"
$forward = @{
    Board         = @("muzi-base")
    WslDistro     = $WslDistro
    MeshtasticTag = $MeshtasticTag
    SkipSim       = [bool]$SkipSim
    CheckOnly     = [bool]$CheckOnly
    CheckPatch    = [bool]$CheckPatch
}
& ([System.Management.Automation.WildcardPattern]::Escape($buildPs1)) @forward
