$abgox_abyss = @{
    isAdmin      = A-Test-Admin
    isDevMode    = A-Test-DeveloperMode
    path         = @{
        LinkFile           = "$dir\abgox-abyss-A-New-LinkFile.json"
        LinkDirectory      = "$dir\abgox-abyss-A-New-LinkDirectory.json"
        InstallApp         = "$dir\abgox-abyss-A-Install-App.json"
        InstallInno        = "$dir\abgox-abyss-A-Install-Inno.json"
        InstallBurn        = "$dir\abgox-abyss-A-Install-Burn.json"
        InstallMsi         = "$dir\abgox-abyss-A-Install-Msi.json"
        Font               = "$dir\abgox-abyss-A-Install-Font.json"
        PowerToysRunPlugin = "$dir\abgox-abyss-A-Install-PowerToysRunPlugin.json"
        EnvPath            = "$dir\abgox-abyss-A-Add-Path.json"
        Info               = "$dir\abgox-abyss-Info.json"
    }
    knownFolders = @(A-Get-KnownFolders $home)
}

if ($env:GITHUB_ACTIONS) { $VerbosePreference = 'SilentlyContinue' } else { Microsoft.PowerShell.Utility\Write-Host }
# Keep the configured Scoop roots unchanged when importing the runtime.

# https://abyss.abgox.com/docs/features/extra-features#abgox-abyss-app-uninstall-action
$_ = $scoopConfig.'abgox-abyss-app-uninstall-action'
$abgox_abyss.uninstallActionLevel = if ($_ -match '[123]+') { $_ } else { '123' }

