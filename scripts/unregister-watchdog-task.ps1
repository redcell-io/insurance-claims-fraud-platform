<#
.SYNOPSIS
  Removes the scheduled task registered by register-watchdog-task.ps1.
  Run this yourself if you want to stop the watchdog from running
  automatically (it won't touch anything currently deployed - this
  only removes the schedule, not any live cloud resources).
#>

$TaskName = "ClaimFraudPlatform-CloudWatchdog"

$existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if (-not $existing) {
    Write-Output "No scheduled task named '$TaskName' found - nothing to remove."
    exit 0
}

Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
Write-Output "Removed scheduled task '$TaskName'."
