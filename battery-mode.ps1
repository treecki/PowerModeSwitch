#Requires -RunAsAdministrator

param([switch]$Silent)

. (Join-Path $PSScriptRoot "power-mode-common.ps1")

$Settings = Get-PowerModeSettings
$BatterySettings = $Settings.BatteryMode
$SynapseSettings = $Settings.Synapse
$LogFile = Join-Path $PSScriptRoot "power-mode.log"

function Write-Log {
    param($Message)
    $entry = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  [Battery] $Message"
    Add-Content -Path $LogFile -Value $entry
    if (-not $Silent) { Write-Host $entry }
}

# ---------------------------------------------------------------------------
# 1. Power Plan - create "Battery Mode" (clone of Power Saver) if needed,
#    then set CPU throttle limits and activate it.
# ---------------------------------------------------------------------------
function Set-BatteryPowerPlan {
    param(
        [string]$PlanName,
        [string]$PlanDescription,
        [int]$CpuMinPercent,
        [int]$CpuMaxPercent
    )

    $powerSaverGuid = "a1841308-3541-4fab-bc81-f71556f20b4a"

    $existing = powercfg /list | Select-String ([regex]::Escape($PlanName)) | Select-Object -First 1
    if ($existing -and $existing -match '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})') {
        $planGuid = $Matches[1]
    } else {
        $out = powercfg /duplicatescheme $powerSaverGuid 2>&1
        if ($out -match '([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})') {
            $planGuid = $Matches[1]
            powercfg /changename $planGuid $PlanName $PlanDescription | Out-Null
            Write-Log "Created power plan '$PlanName' ($planGuid)"
        }
    }

    if ($planGuid) {
        powercfg /setacvalueindex $planGuid SUB_PROCESSOR PROCTHROTTLEMIN $CpuMinPercent
        powercfg /setacvalueindex $planGuid SUB_PROCESSOR PROCTHROTTLEMAX $CpuMaxPercent
        powercfg /setdcvalueindex $planGuid SUB_PROCESSOR PROCTHROTTLEMIN $CpuMinPercent
        powercfg /setdcvalueindex $planGuid SUB_PROCESSOR PROCTHROTTLEMAX $CpuMaxPercent
        powercfg /setactive $planGuid
        Write-Log "Power plan: '$PlanName' active (CPU ${CpuMinPercent}%-${CpuMaxPercent}%)"
    } else {
        # Fallback to built-in Power Saver
        powercfg /setactive $powerSaverGuid
        Write-Log "Power plan: Power Saver (fallback - could not create custom plan)"
    }
}

# ---------------------------------------------------------------------------
# 2. Sleep + display-off timeouts - set on the now-active plan via SCHEME_CURRENT.
#    DisplayOff  = 3 min  (screen goes dark but machine stays awake)
#    Sleep       = 5 min  (suspend-to-RAM)
#    Applied to both AC and DC legs so behaviour is consistent regardless of
#    whether the lid is open on a desk charger vs. truly unplugged.
# ---------------------------------------------------------------------------
function Set-SleepTimeouts {
    param([int]$DisplayOffSec = 180, [int]$SleepSec = 300)
    powercfg /setacvalueindex SCHEME_CURRENT SUB_VIDEO   VIDEOIDLE   $DisplayOffSec
    powercfg /setdcvalueindex SCHEME_CURRENT SUB_VIDEO   VIDEOIDLE   $DisplayOffSec
    powercfg /setacvalueindex SCHEME_CURRENT SUB_SLEEP   STANDBYIDLE $SleepSec
    powercfg /setdcvalueindex SCHEME_CURRENT SUB_SLEEP   STANDBYIDLE $SleepSec
    powercfg /setactive SCHEME_CURRENT
    Write-Log "Timeouts: display off ${DisplayOffSec}s, sleep ${SleepSec}s"
}

# ---------------------------------------------------------------------------
# 3. Connectivity + peripheral power savings
#    Wi-Fi power saving: 0=max performance, 3=max power saving.
#    USB selective suspend: 1=enabled, 0=disabled.
#    CPU boost is intentionally opt-in via $DisableBoostOnBattery.
# ---------------------------------------------------------------------------
function Set-DevicePowerSavings {
    param(
        [int]$WirelessPowerSaving,
        [int]$UsbSelectiveSuspend,
        [bool]$DisableCpuBoost
    )

    $wirelessSubGroup = "19cbb8fa-5279-450e-9fac-8a3d5fedd0c1"
    $wirelessSetting  = "12bbebe6-58d6-4636-95bb-3217ef867c1a"
    $usbSubGroup      = "2a737441-1930-4402-8d77-b2bebba308a3"
    $usbSetting       = "48e6b7a6-50f5-4782-a5d4-53bb8f07e226"
    $boostSetting     = "be337238-0d82-4146-a960-4f3749d470c7"

    powercfg /setacvalueindex SCHEME_CURRENT $wirelessSubGroup $wirelessSetting $WirelessPowerSaving
    powercfg /setdcvalueindex SCHEME_CURRENT $wirelessSubGroup $wirelessSetting $WirelessPowerSaving
    Write-Log "Wi-Fi power saving: $WirelessPowerSaving"

    powercfg /setacvalueindex SCHEME_CURRENT $usbSubGroup $usbSetting $UsbSelectiveSuspend
    powercfg /setdcvalueindex SCHEME_CURRENT $usbSubGroup $usbSetting $UsbSelectiveSuspend
    $usbLabel = if ($UsbSelectiveSuspend -eq 1) { "enabled" } else { "disabled" }
    Write-Log "USB selective suspend: $usbLabel"

    if ($DisableCpuBoost) {
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR $boostSetting 0
        powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR $boostSetting 0
        Write-Log "CPU boost: disabled"
    } else {
        Write-Log "CPU boost: unchanged (DisableCpuBoost=false)"
    }

    powercfg /setactive SCHEME_CURRENT
}

# ---------------------------------------------------------------------------
# 4. Display - resolution and refresh rate via ChangeDisplaySettings Win32 API
# ---------------------------------------------------------------------------
if (-not ([System.Management.Automation.PSTypeName]'DisplaySettings').Type) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public class DisplaySettings {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int   dmFields;
        public int   dmPositionX, dmPositionY;
        public int   dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int   dmBitsPerPel, dmPelsWidth, dmPelsHeight;
        public int   dmDisplayFlags, dmDisplayFrequency;
        public int   dmICMMethod, dmICMIntent, dmMediaType, dmDitherType;
        public int   dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }

    [DllImport("user32.dll")] public static extern int  ChangeDisplaySettings(ref DEVMODE dm, int flags);
    [DllImport("user32.dll")] public static extern bool EnumDisplaySettings(string device, int mode, ref DEVMODE dm);

    public const int ENUM_CURRENT_SETTINGS  = -1;
    public const int CDS_UPDATEREGISTRY     = 0x01;
    public const int DISP_CHANGE_SUCCESSFUL = 0;
    public const int DM_PELSWIDTH           = 0x00080000;
    public const int DM_PELSHEIGHT          = 0x00100000;
    public const int DM_DISPLAYFREQUENCY    = 0x00400000;

    public static string Apply(int width, int height, int hz) {
        var dm = new DEVMODE();
        dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        if (!EnumDisplaySettings(null, ENUM_CURRENT_SETTINGS, ref dm))
            return "EnumDisplaySettings failed";
        dm.dmPelsWidth = width; dm.dmPelsHeight = height; dm.dmDisplayFrequency = hz;
        dm.dmFields    = DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY;
        int r = ChangeDisplaySettings(ref dm, CDS_UPDATEREGISTRY);
        return r == DISP_CHANGE_SUCCESSFUL ? "OK" : "error:" + r;
    }
}
'@
}

function Set-DisplayMode {
    param([int]$Width = 1920, [int]$Height = 1200, [int]$Hz = 60)
    $result = [DisplaySettings]::Apply($Width, $Height, $Hz)
    if ($result -eq "OK") {
        Write-Log "Display: ${Width}x${Height} @ ${Hz}Hz"
    } else {
        Write-Log "Display warning ($result) - ${Width}x${Height}@${Hz}Hz may not be supported by this panel"
    }
}

# ---------------------------------------------------------------------------
# 5. Screen brightness - WMI (internal panel only; external monitors ignored)
# ---------------------------------------------------------------------------
function Set-Brightness {
    param([int]$Level = 40)
    try {
        $m = Get-WmiObject -Namespace root/WMI -Class WmiMonitorBrightnessMethods -ErrorAction Stop
        if ($m) { $m.WmiSetBrightness(1, $Level); Write-Log "Brightness: $Level%" }
        else     { Write-Log "Brightness: WMI returned no monitor object" }
    } catch {
        Write-Log "Brightness: WMI unavailable ($_)"
    }
}

# ---------------------------------------------------------------------------
# 6. GPU preference + VRR - Windows 11 global graphics settings registry key.
#    VRROptimizeEnable=0 disables adaptive sync; without an explicit dGPU
#    preference set the OS defaults to the power-saving (iGPU) path for
#    apps that haven't been pinned to a specific GPU.
# ---------------------------------------------------------------------------
function Set-GpuAndVrr {
    param([bool]$VrrEnabled = $false)
    $key = "HKCU:\SOFTWARE\Microsoft\DirectX\UserGpuPreferences"
    if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
    $VRR = if ($VrrEnabled) { "1" } else { "0" }
    Set-ItemProperty -Path $key -Name "DirectXUserGlobalSettings" `
        -Value "VRROptimizeEnable=$VRR;" -Type String
    $vrLabel = if ($VRR -eq "0") { "OFF" } else { "ON" }
    Write-Log "GPU global pref: power-saving path  |  VRR: $vrLabel"
}

# ---------------------------------------------------------------------------
# 7. Razer Synapse - kill UI and helper processes to free CPU/RAM/GPU.
#    Services are left running so Synapse restarts cleanly later.
# ---------------------------------------------------------------------------
function Stop-Synapse {
    param($Synapse)

    if (-not $Synapse.Enabled) {
        Write-Log "Synapse: skipped (disabled in settings)"
        return
    }

    $targets = @($Synapse.ProcessNames)
    $stopped = @()
    foreach ($name in $targets) {
        $p = Get-Process -Name $name -ErrorAction SilentlyContinue
        if ($p) { $p | Stop-Process -Force -ErrorAction SilentlyContinue; $stopped += $name }
    }
    if ($stopped) { Write-Log "Synapse: stopped ($($stopped -join ', '))" }
    else          { Write-Log "Synapse: no processes found (already stopped)" }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
Write-Log "=== Battery Mode: applying ==="
Set-BatteryPowerPlan `
    -PlanName $BatterySettings.PowerPlanName `
    -PlanDescription $BatterySettings.PowerPlanDescription `
    -CpuMinPercent $BatterySettings.CpuMinPercent `
    -CpuMaxPercent $BatterySettings.CpuMaxPercent
Set-SleepTimeouts `
    -DisplayOffSec $BatterySettings.DisplayOffSeconds `
    -SleepSec $BatterySettings.SleepSeconds
Set-DevicePowerSavings `
    -WirelessPowerSaving $BatterySettings.WirelessPowerSaving `
    -UsbSelectiveSuspend $BatterySettings.UsbSelectiveSuspend `
    -DisableCpuBoost $BatterySettings.DisableCpuBoost
Set-DisplayMode `
    -Width $BatterySettings.DisplayWidth `
    -Height $BatterySettings.DisplayHeight `
    -Hz $BatterySettings.RefreshRate
Set-Brightness -Level $BatterySettings.BrightnessPercent
Set-GpuAndVrr -VrrEnabled $BatterySettings.VrrEnabled
Stop-Synapse -Synapse $SynapseSettings
Write-Log "=== Battery Mode: done ==="
