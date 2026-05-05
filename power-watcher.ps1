#Requires -RunAsAdministrator

<#
.SYNOPSIS
    Polls AC power status every 10 seconds and switches power modes accordingly.

.DESCRIPTION
    On unplug : shows a Yes/No dialog - "Yes" runs battery-mode.ps1.
    On plug-in: automatically runs performance-mode.ps1 and shows a toast.
    Designed to run as a scheduled task at login (see install.ps1).
#>

Add-Type -AssemblyName System.Windows.Forms

. (Join-Path $PSScriptRoot "power-mode-common.ps1")

$ScriptDir    = $PSScriptRoot
$LogFile      = Join-Path $ScriptDir "power-mode.log"
$BatteryScript = Join-Path $ScriptDir "battery-mode.ps1"
$PerfScript    = Join-Path $ScriptDir "performance-mode.ps1"
$Settings = Get-PowerModeSettings
$BatterySettings = $Settings.BatteryMode
$PerformanceSettings = $Settings.PerformanceMode
$SynapseSettings = $Settings.Synapse

function Write-Log {
    param($Message)
    $entry = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  [Watcher] $Message"
    Add-Content -Path $LogFile -Value $entry
    Write-Host $entry
}

# ---------------------------------------------------------------------------
# AC status - returns $true when running on mains power.
# Win32_Battery.BatteryStatus: 1/4/5 = discharging; anything else = AC present.
# When no battery object exists (desktop) we assume AC.
# ---------------------------------------------------------------------------
function Get-IsOnAC {
    $bat = Get-WmiObject -Class Win32_Battery -ErrorAction SilentlyContinue
    if (-not $bat) { return $true }
    return $bat.BatteryStatus -notin @(1, 4, 5)
}

# ---------------------------------------------------------------------------
# WinRT toast notification (informational, no action buttons).
# App ID uses the built-in PowerShell AUMID so Windows accepts it without
# a registered Start-menu entry.
# ---------------------------------------------------------------------------
function Show-Toast {
    param([string]$Title, [string]$Body)
    try {
        $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]

        $appId = "{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe"
        $esc   = { param($s) [System.Security.SecurityElement]::Escape($s) }

        $xml = [Windows.Data.Xml.Dom.XmlDocument]::new()
        $xml.LoadXml(@"
<toast>
  <visual>
    <binding template="ToastGeneric">
      <text>$(& $esc $Title)</text>
      <text>$(& $esc $Body)</text>
    </binding>
  </visual>
</toast>
"@)
        $toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
    } catch {
        Write-Log "Toast unavailable ($_)"
    }
}

# ---------------------------------------------------------------------------
# Interactive prompt shown when AC is unplugged.
# Uses MessageBoxOptions.ServiceNotification so it appears on top even when
# the task runs without a visible window.
# ---------------------------------------------------------------------------
function Ask-SwitchToBattery {
    $synapseText = if ($SynapseSettings.Enabled) { "  - Razer Synapse suspended" } else { "  - Synapse unchanged" }
    $result = [System.Windows.Forms.MessageBox]::Show(
        "AC power disconnected.`n`nSwitch to Battery Mode?`n`n" +
        "  - CPU limited to $($BatterySettings.CpuMaxPercent)% max`n" +
        "  - Display: $($BatterySettings.DisplayWidth)x$($BatterySettings.DisplayHeight) @ $($BatterySettings.RefreshRate) Hz`n" +
        "  - Brightness: $($BatterySettings.BrightnessPercent)%`n" +
        $synapseText,
        "Power Mode Switch",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question,
        [System.Windows.Forms.MessageBoxDefaultButton]::Button1,
        [System.Windows.Forms.MessageBoxOptions]::ServiceNotification
    )
    return $result -eq [System.Windows.Forms.DialogResult]::Yes
}

# ---------------------------------------------------------------------------
# Apply modes - call the mode scripts in-process so no extra UAC prompt is
# needed (this watcher already runs elevated via the scheduled task).
# ---------------------------------------------------------------------------
function Switch-ToBatteryMode {
    Write-Log "Switching to Battery Mode..."
    try {
        & $BatteryScript -Silent -ErrorAction Stop
        Show-Toast "Battery Mode Active" "CPU capped, $($BatterySettings.DisplayWidth)x$($BatterySettings.DisplayHeight) @ $($BatterySettings.RefreshRate) Hz, brightness $($BatterySettings.BrightnessPercent)%."
        Write-Log "Battery Mode applied."
    } catch {
        Write-Log "Battery Mode failed: $_"
    }
}

function Switch-ToPerformanceMode {
    Write-Log "Switching to Performance Mode..."
    try {
        & $PerfScript -Silent -ErrorAction Stop
        Show-Toast "Performance Mode Active" "Full CPU, $($PerformanceSettings.DisplayWidth)x$($PerformanceSettings.DisplayHeight) @ $($PerformanceSettings.PreferredRefreshRate) Hz preferred, brightness $($PerformanceSettings.BrightnessPercent)%."
        Write-Log "Performance Mode applied."
    } catch {
        Write-Log "Performance Mode failed: $_"
    }
}

# ---------------------------------------------------------------------------
# Main loop
# ---------------------------------------------------------------------------
Write-Log "Watcher started. Polling every 10 s."

$wasOnAC = Get-IsOnAC
Write-Log "Initial state: $(if ($wasOnAC) { 'on AC' } else { 'on battery' })"

if (-not $wasOnAC) {
    Write-Log "Started on battery - prompting user."
    if (Ask-SwitchToBattery) {
        Switch-ToBatteryMode
    } else {
        Write-Log "User declined Battery Mode."
    }
}

while ($true) {
    Start-Sleep -Seconds 10

    $isOnAC = Get-IsOnAC

    if ($wasOnAC -and -not $isOnAC) {
        # AC just disconnected
        Write-Log "AC disconnected - prompting user."
        if (Ask-SwitchToBattery) {
            Switch-ToBatteryMode
        } else {
            Write-Log "User declined Battery Mode."
        }
    } elseif (-not $wasOnAC -and $isOnAC) {
        # AC just reconnected - switch back automatically
        Write-Log "AC reconnected - restoring Performance Mode."
        Switch-ToPerformanceMode
    }

    $wasOnAC = $isOnAC
}
