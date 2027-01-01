Test-Case 'Get-AbyssUninstallActionLevel uses default 123 for null or invalid values' {
    Assert-Equal '123' (Get-AbyssUninstallActionLevel -ConfigValue $null)
    Assert-Equal '123' (Get-AbyssUninstallActionLevel -ConfigValue '')
    Assert-Equal '123' (Get-AbyssUninstallActionLevel -ConfigValue '0')
    Assert-Equal '123' (Get-AbyssUninstallActionLevel -ConfigValue 'abc')
    Assert-Equal '123' (Get-AbyssUninstallActionLevel -ConfigValue '1234')
    Assert-Equal '123' (Get-AbyssUninstallActionLevel -ConfigValue '13a')
}

Test-Case 'Get-AbyssUninstallActionLevel accepts valid 1/2/3 combinations as strings' {
    Assert-Equal '1' (Get-AbyssUninstallActionLevel -ConfigValue '1')
    Assert-Equal '23' (Get-AbyssUninstallActionLevel -ConfigValue '23')
    Assert-Equal '123' (Get-AbyssUninstallActionLevel -ConfigValue 123)
    Assert-Equal '12' (Get-AbyssUninstallActionLevel -ConfigValue 12)
}

Test-Case 'Get-AbyssSearchRoots deduplicates global root' {
    $roots = @(Get-AbyssSearchRoots -ScoopDir 'C:\scoop' -GlobalDir 'C:\scoop')
    Assert-Equal 1 $roots.Count
    Assert-Equal 'C:\scoop' $roots[0]

    $roots2 = @(Get-AbyssSearchRoots -ScoopDir 'C:\scoop' -GlobalDir 'C:\global')
    Assert-Equal 2 $roots2.Count
    Assert-Equal 'C:\scoop' $roots2[0]
    Assert-Equal 'C:\global' $roots2[1]
}

Test-Case 'Runtime context initializes expected fields' {
    Assert-True ($__abgox_abyss.isAdmin -is [bool])
    Assert-True ($__abgox_abyss.isDevMode -is [bool])
    Assert-Equal '123' $__abgox_abyss.uninstallActionLevel
    Assert-True ($__abgox_abyss.knownFolders -is [array])
}

Test-Case 'A-Get-UninstallEntry returns null when no registry entry matches' {
    $entry = A-Get-UninstallEntry -DisplayNamePattern '^AbyssNoSuchUninstallEntryForTest$'
    Assert-Null $entry
}

Test-Case 'Service helpers tolerate missing service names' {
    Assert-Null (Stop-AbyssService -Name 'AbyssNoSuchServiceForTest')
    Assert-Null (Stop-AbyssService -Name '')
    Remove-AbyssService -Name 'AbyssNoSuchServiceForTest'
    Remove-AbyssService -Name ''
}

Test-Case 'Get-AbyssDeclaredServiceNames accepts single value and deduplicates' {
    $single = @(Get-AbyssDeclaredServiceNames -Manifest @{ abyss = @{ service = 'VendorService' } })
    Assert-Equal 1 $single.Count
    Assert-Equal 'VendorService' $single[0]

    $many = @(Get-AbyssDeclaredServiceNames -Manifest @{ abyss = @{ service = @('VendorService', 'VendorService', 'VendorHelper') } })
    Assert-Equal 2 $many.Count
    Assert-Equal 'VendorService' $many[0]
    Assert-Equal 'VendorHelper' $many[1]
}


