$__abgox_abyss = @{
    isAdmin              = Test-AbyssAdmin
    isDevMode            = Test-AbyssDeveloperMode
    statePath            = if ($dir) { Get-AbyssStatePath -Dir $dir } else { $null }
    knownFolders         = @(Get-AbyssKnownFolderEntries)
    uninstallActionLevel = Get-AbyssUninstallActionLevel -ConfigValue $(if ($scoopConfig) { $scoopConfig.'abgox-abyss-app-uninstall-action' } else { $null })
}
