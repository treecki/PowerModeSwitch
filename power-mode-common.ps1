$PowerModeRoot = $PSScriptRoot

function Get-PowerModeSettings {
    $settingsPath = Join-Path $PowerModeRoot "power-mode-settings.psd1"
    if (-not (Test-Path $settingsPath)) {
        throw "Settings file not found at '$settingsPath'."
    }

    Import-PowerShellDataFile -Path $settingsPath
}
