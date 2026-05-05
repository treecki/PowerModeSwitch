#Requires -RunAsAdministrator

param([switch]$Silent)

. (Join-Path $PSScriptRoot "power-mode-common.ps1")

$Settings = Get-PowerModeSettings
$PerformanceSettings = $Settings.PerformanceMode
$BatterySettings = $Settings.BatteryMode
$SynapseSettings = $Settings.Synapse
$LogFile = Join-Path $PSScriptRoot "power-mode.log"

function Write-Log {
    param($Message)
    $entry = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  [Perf]    $Message"
    Add-Content -Path $LogFile -Value $entry
    if (-not $Silent) { Write-Host $entry }
}

# ---------------------------------------------------------------------------
# 1. Power Plan - activate High Performance and reset CPU limits to defaults.
# ---------------------------------------------------------------------------
function Set-PerformancePowerPlan {
    param(
        [int]$CpuMinPercent,
        [int]$CpuMaxPercent
    )

    $highPerfGuid = "8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c"   # built-in High performance

    # Prefer the built-in High Performance plan; fall back to Balanced.
    $available = powercfg /list
    if ($available | Select-String ([regex]::Escape($highPerfGuid))) {
        $planGuid  = $highPerfGuid
        $planLabel = "High performance"
    } else {
        $planGuid  = "381b4222-f694-41f0-9685-ff5bb260df2e"   # Balanced
        $planLabel = "Balanced (High performance not found)"
    }

    powercfg /setacvalueindex $planGuid SUB_PROCESSOR PROCTHROTTLEMIN $CpuMinPercent
    powercfg /setacvalueindex $planGuid SUB_PROCESSOR PROCTHROTTLEMAX $CpuMaxPercent
    powercfg /setdcvalueindex $planGuid SUB_PROCESSOR PROCTHROTTLEMIN $CpuMinPercent
    powercfg /setdcvalueindex $planGuid SUB_PROCESSOR PROCTHROTTLEMAX $CpuMaxPercent
    powercfg /setactive $planGuid
    Write-Log "Power plan: '$planLabel' active (CPU ${CpuMinPercent}%-${CpuMaxPercent}%)"
}

# ---------------------------------------------------------------------------
# 2. Sleep + display-off timeouts
#    DisplayOff = 15 min, Sleep = 30 min.
#    AC leg set explicitly too - when you're plugged in and doing real work
#    the last thing you want is the screen blanking after 3 minutes.
#    Use 0 for "never" if you prefer the machine to stay awake indefinitely on AC.
# ---------------------------------------------------------------------------
function Set-SleepTimeouts {
    param([int]$DisplayOffSec = 900, [int]$SleepSec = 1800)
    powercfg /setacvalueindex SCHEME_CURRENT SUB_VIDEO   VIDEOIDLE   $DisplayOffSec
    powercfg /setdcvalueindex SCHEME_CURRENT SUB_VIDEO   VIDEOIDLE   $DisplayOffSec
    powercfg /setacvalueindex SCHEME_CURRENT SUB_SLEEP   STANDBYIDLE $SleepSec
    powercfg /setdcvalueindex SCHEME_CURRENT SUB_SLEEP   STANDBYIDLE $SleepSec
    powercfg /setactive SCHEME_CURRENT
    Write-Log "Timeouts: display off ${DisplayOffSec}s, sleep ${SleepSec}s"
}

# ---------------------------------------------------------------------------
# 3. Connectivity + peripheral performance
#    Wi-Fi power saving: 0=max performance, 3=max power saving.
#    USB selective suspend: 1=enabled, 0=disabled.
#    CPU boost restore is tied to $DisableBoostOnBattery to match battery mode.
# ---------------------------------------------------------------------------
function Set-DevicePerformance {
    param(
        [int]$WirelessPowerSaving,
        [int]$UsbSelectiveSuspend,
        [bool]$RestoreCpuBoost,
        [int]$RestoreCpuBoostMode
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

    if ($RestoreCpuBoost) {
        powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR $boostSetting $RestoreCpuBoostMode
        powercfg /setdcvalueindex SCHEME_CURRENT SUB_PROCESSOR $boostSetting $RestoreCpuBoostMode
        Write-Log "CPU boost: restored"
    } else {
        Write-Log "CPU boost: unchanged (DisableCpuBoost=false)"
    }

    powercfg /setactive SCHEME_CURRENT
}

# ---------------------------------------------------------------------------
# 4. Display - restore native resolution and max refresh rate.
# ---------------------------------------------------------------------------
if (-not ([System.Management.Automation.PSTypeName]'PerformanceDisplaySettings').Type) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public class PerformanceDisplaySettings {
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
    public const int DM_BITSPERPEL          = 0x00040000;
    public const int DM_PELSWIDTH           = 0x00080000;
    public const int DM_PELSHEIGHT          = 0x00100000;
    public const int DM_DISPLAYFREQUENCY    = 0x00400000;

    public static string GetRefreshRates(int width, int height) {
        var rates = new SortedSet<int>();
        for (int i = 0; ; i++) {
            var dm = new DEVMODE();
            dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
            if (!EnumDisplaySettings(null, i, ref dm))
                break;
            if (dm.dmPelsWidth == width && dm.dmPelsHeight == height)
                rates.Add(dm.dmDisplayFrequency);
        }
        return string.Join(",", rates);
    }

    public static string ApplyBest(int width, int height, int preferredHz) {
        bool found = false;
        bool exact = false;
        int bestHz = -1;
        var target = new DEVMODE();

        for (int i = 0; ; i++) {
            var dm = new DEVMODE();
            dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
            if (!EnumDisplaySettings(null, i, ref dm))
                break;
            if (dm.dmPelsWidth != width || dm.dmPelsHeight != height)
                continue;

            found = true;
            if (dm.dmDisplayFrequency == preferredHz) {
                target = dm;
                exact = true;
                break;
            }
            if (dm.dmDisplayFrequency > bestHz) {
                bestHz = dm.dmDisplayFrequency;
                target = dm;
            }
        }

        if (!found)
            return "no-modes";

        target.dmFields = DM_BITSPERPEL | DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY;
        int r = ChangeDisplaySettings(ref target, CDS_UPDATEREGISTRY);
        if (r == DISP_CHANGE_SUCCESSFUL)
            return exact ? "OK:" + target.dmDisplayFrequency : "OK:" + target.dmDisplayFrequency + ":fallback";
        return "error:" + r + ":" + target.dmDisplayFrequency;
    }
}
'@
}

function Set-DisplayMode {
    param([int]$Width = 2560, [int]$Height = 1600, [int]$Hz = 165)
    $rates = [PerformanceDisplaySettings]::GetRefreshRates($Width, $Height)
    if ($rates) {
        Write-Log "Display modes for ${Width}x${Height}: ${rates}Hz"
    } else {
        Write-Log "Display warning: no enumerated modes found for ${Width}x${Height}"
    }

    $result = [PerformanceDisplaySettings]::ApplyBest($Width, $Height, $Hz)
    if ($result -match '^OK:(\d+):fallback$') {
        Write-Log "Display: ${Width}x${Height} @ $($Matches[1])Hz (${Hz}Hz not supported)"
    } elseif ($result -match '^OK:(\d+)$') {
        Write-Log "Display: ${Width}x${Height} @ $($Matches[1])Hz"
    } elseif ($result -eq "no-modes") {
        Write-Log "Display warning: cannot apply ${Width}x${Height}; Windows did not enumerate that mode"
    } else {
        Write-Log "Display warning ($result) - ${Width}x${Height}@${Hz}Hz"
    }
}

# ---------------------------------------------------------------------------
# 5. Screen brightness
# ---------------------------------------------------------------------------
function Set-Brightness {
    param([int]$Level = 100)
    try {
        $m = Get-WmiObject -Namespace root/WMI -Class WmiMonitorBrightnessMethods -ErrorAction Stop
        if ($m) { $m.WmiSetBrightness(1, $Level); Write-Log "Brightness: $Level%" }
        else     { Write-Log "Brightness: WMI returned no monitor object" }
    } catch {
        Write-Log "Brightness: WMI unavailable ($_)"
    }
}

# ---------------------------------------------------------------------------
# 6. GPU preference + VRR
# ---------------------------------------------------------------------------
function Set-GpuAndVrr {
    param([bool]$VrrEnabled = $true)
    $key = "HKCU:\SOFTWARE\Microsoft\DirectX\UserGpuPreferences"
    if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
    $VRR = if ($VrrEnabled) { "1" } else { "0" }
    Set-ItemProperty -Path $key -Name "DirectXUserGlobalSettings" `
        -Value "VRROptimizeEnable=$VRR;" -Type String
    $vrLabel = if ($VRR -eq "1") { "ON" } else { "OFF" }
    Write-Log "GPU global pref: high-performance path  |  VRR: $vrLabel"
}

# ---------------------------------------------------------------------------
# 7. Razer Synapse - restart the main UI process.
#    The SDK service stayed running, so Synapse should come back cleanly.
# ---------------------------------------------------------------------------
function Start-Synapse {
    param($Synapse)

    if (-not $Synapse.Enabled) {
        Write-Log "Synapse: skipped (disabled in settings)"
        return
    }

    $candidates = @($Synapse.ExecutablePaths | ForEach-Object {
        [Environment]::ExpandEnvironmentVariables($_)
    })

    # Also check registry for the install location
    $regPath = $Synapse.RegistryInstallPath
    $regInstall = (Get-ItemProperty -Path $regPath -Name "InstallPath" -ErrorAction SilentlyContinue).InstallPath
    if ($regInstall) { $candidates = @("$regInstall\Razer Synapse 3.exe") + $candidates }

    $launched = $false
    foreach ($path in $candidates) {
        if (Test-Path $path) {
            Start-Process $path -ErrorAction SilentlyContinue
            Write-Log "Synapse: launched ($path)"
            $launched = $true
            break
        }
    }
    if (-not $launched) { Write-Log "Synapse: executable not found at known paths (start manually)" }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
Write-Log "=== Performance Mode: applying ==="
Set-PerformancePowerPlan `
    -CpuMinPercent $PerformanceSettings.CpuMinPercent `
    -CpuMaxPercent $PerformanceSettings.CpuMaxPercent
Set-SleepTimeouts `
    -DisplayOffSec $PerformanceSettings.DisplayOffSeconds `
    -SleepSec $PerformanceSettings.SleepSeconds
Set-DevicePerformance `
    -WirelessPowerSaving $PerformanceSettings.WirelessPowerSaving `
    -UsbSelectiveSuspend $PerformanceSettings.UsbSelectiveSuspend `
    -RestoreCpuBoost $BatterySettings.DisableCpuBoost `
    -RestoreCpuBoostMode $PerformanceSettings.RestoreCpuBoostMode
Set-DisplayMode `
    -Width $PerformanceSettings.DisplayWidth `
    -Height $PerformanceSettings.DisplayHeight `
    -Hz $PerformanceSettings.PreferredRefreshRate
Set-Brightness -Level $PerformanceSettings.BrightnessPercent
Set-GpuAndVrr -VrrEnabled $PerformanceSettings.VrrEnabled
Start-Synapse -Synapse $SynapseSettings
Write-Log "=== Performance Mode: done ==="
