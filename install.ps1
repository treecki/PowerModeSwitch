#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Registers power-watcher.ps1 as a scheduled task that starts at every login.

.NOTES
    Run this once from an elevated PowerShell prompt:
        cd C:\Scripts\PowerModeSwitch
        .\install.ps1

    To uninstall:
        Unregister-ScheduledTask -TaskName "PowerModeWatcher" -Confirm:$false
#>

$TaskName   = "PowerModeWatcher"
$ScriptPath = Join-Path $PSScriptRoot "power-watcher.ps1"
$SettingsPath = Join-Path $PSScriptRoot "power-mode-settings.psd1"
$CommonPath = Join-Path $PSScriptRoot "power-mode-common.ps1"

if (-not (Test-Path $ScriptPath)) {
    Write-Error "power-watcher.ps1 not found at '$ScriptPath'. Run this script from the PowerModeSwitch folder."
    exit 1
}

if (-not (Test-Path $SettingsPath)) {
    Write-Error "power-mode-settings.psd1 not found at '$SettingsPath'."
    exit 1
}

if (-not (Test-Path $CommonPath)) {
    Write-Error "power-mode-common.ps1 not found at '$CommonPath'."
    exit 1
}

# Argument string for powershell.exe
$psArgs = "-NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$ScriptPath`""

$action = New-ScheduledTaskAction `
    -Execute  "powershell.exe" `
    -Argument $psArgs `
    -WorkingDirectory $PSScriptRoot

# Trigger: at logon for the current user
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERDOMAIN\$env:USERNAME

$settings = New-ScheduledTaskSettingsSet `
    -ExecutionTimeLimit      (New-TimeSpan -Days 365) `
    -RestartCount            3 `
    -RestartInterval         (New-TimeSpan -Minutes 2) `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable

# Interactive + highest privileges so the watcher can:
#   - show dialogs / toasts in the user's desktop session
#   - call powercfg without triggering additional UAC prompts
$principal = New-ScheduledTaskPrincipal `
    -UserId   "$env:USERDOMAIN\$env:USERNAME" `
    -LogonType Interactive `
    -RunLevel Highest

$task = Register-ScheduledTask `
    -TaskName  $TaskName `
    -Action    $action `
    -Trigger   $trigger `
    -Settings  $settings `
    -Principal $principal `
    -Force `
    -ErrorAction Stop

Write-Host ""
Write-Host "Scheduled task '$TaskName' registered successfully." -ForegroundColor Green
Write-Host "It will start automatically at your next login."
Write-Host ""
Write-Host "To start it now without logging out:"
Write-Host "  Start-ScheduledTask -TaskName '$TaskName'"
Write-Host ""
Write-Host "To uninstall:"
Write-Host "  Unregister-ScheduledTask -TaskName '$TaskName' -Confirm:`$false"
Write-Host ""
