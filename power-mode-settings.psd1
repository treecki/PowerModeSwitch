@{
    BatteryMode = @{
        PowerPlanName        = "Battery Mode"
        PowerPlanDescription = "Battery-optimized profile for Razer laptop"

        CpuMinPercent        = 5
        CpuMaxPercent        = 60
        DisableCpuBoost      = $false

        DisplayOffSeconds    = 180
        SleepSeconds         = 300

        DisplayWidth         = 1920
        DisplayHeight        = 1200
        RefreshRate          = 60
        BrightnessPercent    = 40

        WirelessPowerSaving  = 3
        UsbSelectiveSuspend  = 1
        VrrEnabled           = $false
    }

    PerformanceMode = @{
        CpuMinPercent        = 0
        CpuMaxPercent        = 100
        RestoreCpuBoostMode  = 2

        DisplayOffSeconds    = 900
        SleepSeconds         = 1800

        DisplayWidth         = 2560
        DisplayHeight        = 1600
        PreferredRefreshRate = 165
        BrightnessPercent    = 100

        WirelessPowerSaving  = 0
        UsbSelectiveSuspend  = 0
        VrrEnabled           = $true
    }

    Synapse = @{
        Enabled = $true
        ProcessNames = @(
            "RazerSynapse3",
            "RazerCentral",
            "RazerNgc",
            "RazerAppEngine",
            "Axon",
            "RzActionSvc",
            "Cortex",
            "RazerCortex",
            "RazerGameManager"
        )
        ExecutablePaths = @(
            "%LOCALAPPDATA%\Programs\Razer\Razer Synapse 3\Razer Synapse 3.exe",
            "C:\Program Files\Razer\Razer Synapse 3\Razer Synapse 3.exe",
            "C:\Program Files (x86)\Razer\Razer Synapse 3\Razer Synapse 3.exe"
        )
        RegistryInstallPath = "HKLM:\SOFTWARE\WOW6432Node\Razer\Synapse3"
    }
}
