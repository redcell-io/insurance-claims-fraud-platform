<#
.SYNOPSIS
  Local, Windows-only watchdog for this repo's cloud deploys. Checks
  whether any of OCI/Azure/AWS still have live Terraform-managed
  resources and, if so, escalates: a toast notification at 60 minutes,
  a final toast + automatic `terraform destroy` at 90 minutes if
  nothing's acknowledged it in between.

  PowerShell, not bash, unlike every other script in this repo  -  toast
  notifications are a native Windows API, not something Git Bash can
  trigger, and this script is purely local dev-machine tooling (never
  runs in CI/CD, never touches the cloud deploy pipeline itself).

  Reads/writes credentials nowhere new: `terraform state list` against
  local state needs no cloud credentials at all (pure local file read),
  and the eventual `terraform destroy` call reuses whatever AWS/OCI/
  Azure auth is already configured on this machine today (the same
  profile/config/login already used for every manual deploy this
  session)  -  nothing new is created or stored for this script to run.

.NOTES
  Run manually to test, or register via Windows Task Scheduler
  (separate step) on a recurring interval  -  e.g. every 15 minutes.
  Task Scheduler must run it "only when user is logged on," not
  "whether user is logged on or not"  -  toast notifications need an
  interactive desktop session to actually display.

  PREREQUISITE, confirmed by hand, not just a theoretical risk: Windows'
  "Do not disturb" (Focus Assist) silently swallows this script's toast
  notifications  -  the WinRT API call itself succeeds without throwing
  any error, so the script's own log looks completely normal even
  though nothing was ever actually shown to you. There's no in-script
  way to detect or work around this. Confirmed on this machine that
  "Windows PowerShell"/"PowerShell" does not appear as an option in
  Settings > System > Notifications > Focus Assist's priority-apps
  list, so adding it as a do-not-disturb-bypass exception isn't
  available as a fix here either. The only reliable mitigation:
  **keep Do Not Disturb turned off** on whatever machine runs this,
  and don't treat a quiet log as proof a notification actually
  reached you  -  if DND was ever on during a real 60/90-minute
  escalation window, you would not have seen anything, and the script
  would still have gone on to destroy resources at 90 minutes exactly
  as if you had been notified and ignored it.
#>

# Hard fail, not just a comment  -  PowerShell itself is cross-platform
# (pwsh runs fine on macOS/Linux), but this script's toast notifications
# are a Windows-only WinRT/BurntToast API. $IsWindows is $true on
# Windows PowerShell 5.1 too (not just pwsh 7+), so this check works
# regardless of which PowerShell this ends up invoked with.
if (-not $IsWindows -and $PSVersionTable.PSVersion.Major -ge 6) {
    Write-Error "watchdog-check.ps1 is Windows-only (toast notifications need a Windows-native API) - it will not work on macOS/Linux, even under PowerShell Core."
    exit 1
}

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$WatchdogStateRoot = Join-Path $RepoRoot ".watchdog"
$LogFile = Join-Path $WatchdogStateRoot "watchdog.log"

# One entry per cloud this repo deploys to. Each is a single,
# non-multi-environment Terraform directory today  -  if/when the
# planned dev/staging/prod split lands under
# infra/terraform/aws/environments/{dev,staging,prod}/, this list needs
# updating to match (deliberately not built ahead of that work).
$Clouds = @("aws", "oci", "azure")

$PromptAfterMinutes = 60
$DestroyAfterMinutes = 90

function Write-WatchdogLog {
    param([string]$Message)
    New-Item -ItemType Directory -Path $WatchdogStateRoot -Force | Out-Null
    $line = "{0:yyyy-MM-dd HH:mm:ss} {1}" -f (Get-Date), $Message
    Add-Content -Path $LogFile -Value $line -Encoding utf8
    Write-Output $line
}

function Send-WatchdogToast {
    param([string]$Title, [string]$Message)
    # Plain PowerShell has no properly registered AppUserModelID of its
    # own, so the native WinRT toast API silently no-ops on a stock
    # system (no error, no toast  -  confirmed by hand on this machine,
    # even with Do Not Disturb off). BurntToast handles that
    # registration itself, which is why it's a real dependency here,
    # not avoidable the way it first looked  -  see
    # [[burnttoast-module-install-onedrive-gotcha]] for the one-time
    # `Install-Module` step this requires on any machine running this
    # script, done by the user themselves, not part of this repo.
    #
    # Resolve Documents via the OS API rather than assuming
    # $HOME\Documents  -  OneDrive's Known Folder Move can redirect it
    # (confirmed on this machine), which silently breaks normal module
    # discovery (Import-Module/Get-Module -ListAvailable) even though
    # Install-Module itself correctly installed to the real, redirected
    # location.
    $documentsPath = [Environment]::GetFolderPath("MyDocuments")
    # The Modules *root* (PSModulePath entries contain one folder per
    # module name, e.g. ...\Modules\BurntToast\1.1.0\...)  -  not
    # BurntToast's own folder, which is one level too deep for
    # PowerShell's module-resolution to find it under.
    $modulesRoot = Join-Path $documentsPath "WindowsPowerShell\Modules"
    if ((Get-Module -ListAvailable -Name BurntToast | Measure-Object).Count -eq 0 -and (Test-Path (Join-Path $modulesRoot "BurntToast"))) {
        $env:PSModulePath = "$modulesRoot;$env:PSModulePath"
    }

    if (-not (Get-Module -ListAvailable -Name BurntToast)) {
        Write-WatchdogLog "WARNING: BurntToast module not found  -  toast notification NOT sent. Run: Install-Module -Name BurntToast -Scope CurrentUser -Force"
        return
    }

    Import-Module BurntToast -ErrorAction Stop
    New-BurntToastNotification -Text $Title, $Message
}

function Get-TerraformStateIsLive {
    param([string]$CloudDir)
    if (-not (Test-Path (Join-Path $CloudDir "terraform.tfstate"))) {
        return $false
    }
    Push-Location $CloudDir
    try {
        # Local state only  -  no -var-file, no provider credentials
        # needed for a plain state list.
        $resources = terraform state list 2>$null
        return ($LASTEXITCODE -eq 0) -and ($resources | Where-Object { $_.Trim() -ne "" } | Measure-Object).Count -gt 0
    } finally {
        Pop-Location
    }
}

foreach ($cloud in $Clouds) {
    $cloudDir = Join-Path $RepoRoot "infra/terraform/$cloud"
    $stateDir = Join-Path $WatchdogStateRoot $cloud
    $firstSeenFile = Join-Path $stateDir "first_seen.txt"
    $promptSentFile = Join-Path $stateDir "prompt1_sent.txt"
    $protectFile = Join-Path $stateDir "protect.flag"

    $isLive = Get-TerraformStateIsLive -CloudDir $cloudDir

    if (-not $isLive) {
        if (Test-Path $stateDir) {
            Write-WatchdogLog "${cloud}: no resources live, clearing any stale watchdog state."
            Remove-Item -Path $stateDir -Recurse -Force
        }
        continue
    }

    New-Item -ItemType Directory -Path $stateDir -Force | Out-Null

    if (Test-Path $protectFile) {
        Write-WatchdogLog "${cloud}: resources live, but protect.flag is set  -  skipping all prompts/destroy."
        continue
    }

    if (-not (Test-Path $firstSeenFile)) {
        Get-Date -Format "o" | Set-Content -Path $firstSeenFile -Encoding utf8
        Write-WatchdogLog "${cloud}: resources detected live for the first time  -  starting the clock."
        continue
    }

    $firstSeen = Get-Date (Get-Content $firstSeenFile -Raw)
    $elapsedMinutes = (New-TimeSpan -Start $firstSeen -End (Get-Date)).TotalMinutes

    if ($elapsedMinutes -ge $DestroyAfterMinutes -and (Test-Path $promptSentFile)) {
        Write-WatchdogLog "${cloud}: $([math]::Round($elapsedMinutes))min elapsed, no acknowledgment since the 60-minute prompt  -  destroying now."
        Send-WatchdogToast -Title "claim-fraud-platform: destroying $cloud" `
            -Message "No response after the 60-minute warning. Running terraform destroy now."
        Push-Location $cloudDir
        # Native commands writing to stderr (even just terraform's own
        # ordinary progress output, not necessarily a real failure) get
        # wrapped as a terminating PowerShell error under
        # $ErrorActionPreference = "Stop" when piped through 2>&1  -
        # confirmed by hand: this aborted the whole block before
        # terraform's actual exit code was ever checked. Scope
        # ErrorActionPreference down to "Continue" for just this one
        # native-command invocation, and trust $LASTEXITCODE (terraform's
        # own, authoritative signal) instead of try/catch to decide
        # success vs. failure.
        $previousEAP = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            if (Test-Path "../shared.tfvars") {
                terraform destroy -auto-approve -var-file="../shared.tfvars" -var-file="terraform.tfvars" 2>&1 |
                    Tee-Object -FilePath $LogFile -Append | Out-Null
            } else {
                terraform destroy -auto-approve 2>&1 | Tee-Object -FilePath $LogFile -Append | Out-Null
            }
            $destroyExitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $previousEAP
            Pop-Location
        }

        if ($destroyExitCode -eq 0) {
            Write-WatchdogLog "${cloud}: destroy completed successfully."
            Remove-Item -Path $stateDir -Recurse -Force
        } else {
            # Deliberately NOT clearing $stateDir here - losing
            # first_seen/prompt1_sent on a failed destroy would make the
            # next run think this is a brand-new detection, resetting
            # the whole 60/90-minute clock instead of retrying
            # immediately on an already-overdue destroy.
            Write-WatchdogLog "${cloud}: destroy FAILED (exit code $destroyExitCode). Resources may still be live - check manually. Watchdog state preserved; next run will retry the destroy immediately."
        }
        continue
    }

    if ($elapsedMinutes -ge $PromptAfterMinutes -and -not (Test-Path $promptSentFile)) {
        Write-WatchdogLog "${cloud}: $([math]::Round($elapsedMinutes))min elapsed  -  sending first prompt."
        Send-WatchdogToast -Title "claim-fraud-platform: $cloud still running" `
            -Message "Been up for an hour. Run scripts/watchdog-keep-alive.ps1 $cloud within 30 minutes, or it gets destroyed automatically."
        Get-Date -Format "o" | Set-Content -Path $promptSentFile -Encoding utf8
        continue
    }

    Write-WatchdogLog "${cloud}: resources live, $([math]::Round($elapsedMinutes))min elapsed, no action needed yet."
}
