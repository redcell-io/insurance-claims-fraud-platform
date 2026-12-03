<#
.SYNOPSIS
  Run this when watchdog-check.ps1's 60-minute toast prompt fires and
  you want to keep an environment running  -  resets its clock for
  another full 60/90-minute cycle instead of letting it get destroyed.

.PARAMETER Cloud
  Which cloud's watchdog state to reset: aws, oci, or azure.

.EXAMPLE
  ./scripts/watchdog-keep-alive.ps1 aws
#>
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("aws", "oci", "azure")]
    [string]$Cloud
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$StateDir = Join-Path $RepoRoot ".watchdog/$Cloud"
$LogFile = Join-Path $RepoRoot ".watchdog/watchdog.log"

if (-not (Test-Path $StateDir)) {
    Write-Output "No active watchdog state for '$Cloud'  -  nothing to reset (either nothing's deployed, or the clock hasn't started yet)."
    exit 0
}

Get-Date -Format "o" | Set-Content -Path (Join-Path $StateDir "first_seen.txt") -Encoding utf8
Remove-Item -Path (Join-Path $StateDir "prompt1_sent.txt") -Force -ErrorAction SilentlyContinue

$line = "{0:yyyy-MM-dd HH:mm:ss} {1}: acknowledged by user  -  clock reset for another full cycle." -f (Get-Date), $Cloud
Add-Content -Path $LogFile -Value $line -Encoding utf8
Write-Output $line
