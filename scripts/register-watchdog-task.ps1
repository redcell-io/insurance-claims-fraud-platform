<#
.SYNOPSIS
  One-time setup: registers scripts/watchdog-check.ps1 as a recurring
  Windows Task Scheduler job, so it actually runs on its own instead of
  needing to be triggered by hand every time.

.NOTES
  Run this yourself, once, in your own PowerShell terminal (not
  something to automate further  -  registering a scheduled task is a
  real, standing change to this machine, same category of action as
  installing BurntToast). Re-run it any time to update the registration
  (it replaces any existing task with this same name).

  Prerequisites (see RUNBOOK.md section 8): BurntToast installed, Do
  Not Disturb turned off. This script does not check for either  -  it
  only registers the schedule; the prerequisites are on you.
#>

if (-not $IsWindows -and $PSVersionTable.PSVersion.Major -ge 6) {
    Write-Error "This registers a Windows Task Scheduler job - it will not work on macOS/Linux."
    exit 1
}

$ErrorActionPreference = "Stop"

$TaskName = "ClaimFraudPlatform-CloudWatchdog"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$WatchdogScript = Join-Path $RepoRoot "scripts\watchdog-check.ps1"

if (-not (Test-Path $WatchdogScript)) {
    Write-Error "Could not find $WatchdogScript - is this being run from inside the repo's scripts/ folder?"
    exit 1
}

$action = New-ScheduledTaskAction -Execute "powershell.exe" `
    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$WatchdogScript`""

# Two triggers: one that fires immediately at each logon (so you see a
# fresh check as soon as you log in - the original ask behind this
# whole feature), and one that repeats every 15 minutes indefinitely
# after that. 15 minutes is tight enough to catch the 60/90-minute
# escalation windows reasonably precisely without checking constantly.
$logonTrigger = New-ScheduledTaskTrigger -AtLogOn
# [TimeSpan]::MaxValue (~29,000 years) overflows Task Scheduler's own
# XML schema for a duration field - confirmed by hand:
# Register-ScheduledTask rejected it outright ("incorrectly formatted
# or out of range"), and the registration silently failed completely
# (not partially) even though the script's own (buggy, now fixed)
# lack of error-action handling printed a false success message
# anyway. 10 years is comfortably within the schema's valid range and
# "indefinite" for any practical purpose here.
$repeatingTrigger = New-ScheduledTaskTrigger -Once -At (Get-Date) `
    -RepetitionInterval (New-TimeSpan -Minutes 15) `
    -RepetitionDuration (New-TimeSpan -Days 3650)

# LogonType Interactive, tied to the current user specifically, is what
# makes this "only run when logged on" rather than "whether logged on
# or not" - the latter runs in a non-interactive session where toast
# notifications can't display at all (RUNBOOK.md section 8).
#
# A bare $env:USERNAME (no machine/domain qualifier) confirmed by hand
# to register with an empty UserId in the task's own XML, which
# Register-ScheduledTask then rejects outright ("The parameter is
# incorrect") - Task Scheduler needs a fully-qualified local account
# name (MACHINE\user) to resolve it, not just the bare username.
$qualifiedUserId = "$env:COMPUTERNAME\$env:USERNAME"
$principal = New-ScheduledTaskPrincipal -UserId $qualifiedUserId -LogonType Interactive -RunLevel Limited

$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 10)

Register-ScheduledTask -TaskName $TaskName `
    -Action $action `
    -Trigger @($logonTrigger, $repeatingTrigger) `
    -Principal $principal `
    -Settings $settings `
    -Description "claim-fraud-platform: checks OCI/Azure/AWS for stale live deploys every 15 min; see RUNBOOK.md section 8." `
    -Force | Out-Null

# Verify independently rather than trust the cmdlet call completed
# silently - $ErrorActionPreference = "Stop" above should already turn
# a real failure into a terminating error that halts the script before
# reaching here, but this is cheap insurance against exactly the kind
# of silent-failure/false-success bug this script already had once.
$registered = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if (-not $registered) {
    Write-Error "Registration appears to have failed - '$TaskName' is not listed by Get-ScheduledTask after the call. Check the error output above."
    exit 1
}

$triggerCount = $registered.Triggers.Count
Write-Output "Registered scheduled task '$TaskName' with $triggerCount trigger(s) - confirmed present via Get-ScheduledTask."
Write-Output "Will run every 15 minutes while you're logged on, plus once at each logon."
Write-Output "Verify any time with: Get-ScheduledTask -TaskName '$TaskName' | Get-ScheduledTaskInfo"
Write-Output "Remove it with: scripts/unregister-watchdog-task.ps1"
