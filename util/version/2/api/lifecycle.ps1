# abyss public API: lifecycle

function A-Start-Install {
    Microsoft.PowerShell.Utility\Write-Host
    Assert-AbyssBucketName -Bucket $bucket
    $statePath = $__abgox_abyss.statePath
    $extraDir = "$bucketsdir\$bucket\extra\$app"
    $bucketRoot = "$bucketsdir\$bucket\bucket"
    $searchRoots = @(Get-AbyssSearchRoots -ScoopDir $scoopdir -GlobalDir $globaldir)
    $knownFolders = $__abgox_abyss.knownFolders
    try {
        Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist_dir -App $app -Version $version -Fname $fname -Cmd $cmd -Global:([bool]$global) -StatePath $statePath -ExtraDir $extraDir -BucketRoot $bucketRoot -SearchRoots $searchRoots -KnownFolders $knownFolders -Purge:([bool]$purge)
    }
    catch {
        Invoke-AbyssInstallRollback -Manifest $manifest -Dir $dir -PersistDir $persist_dir -App $app -Global:([bool]$global) -StatePath $statePath -SearchRoots $searchRoots -KnownFolders $knownFolders
        Microsoft.PowerShell.Utility\Write-Host $_.Exception.Message -ForegroundColor DarkRed
        Exit-Abyss
    }
}


function A-Complete-Install {
    Microsoft.PowerShell.Utility\Write-Host
    $statePath = $__abgox_abyss.statePath
    $searchRoots = @(Get-AbyssSearchRoots -ScoopDir $scoopdir -GlobalDir $globaldir)
    $knownFolders = $__abgox_abyss.knownFolders
    try {
        Complete-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist_dir -App $app -Version $version -Global:([bool]$global) -StatePath $statePath -KnownFolders $knownFolders
    }
    catch {
        Invoke-AbyssInstallRollback -Manifest $manifest -Dir $dir -PersistDir $persist_dir -App $app -Global:([bool]$global) -StatePath $statePath -SearchRoots $searchRoots -KnownFolders $knownFolders
        Microsoft.PowerShell.Utility\Write-Host $_.Exception.Message -ForegroundColor DarkRed
        Exit-Abyss
    }
}


function A-Start-Uninstall {
    Microsoft.PowerShell.Utility\Write-Host
    Assert-AbyssBucketName -Bucket $bucket
    Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir $persist_dir -App $app -Version $version -Cmd $cmd -Global:([bool]$global) -StatePath $__abgox_abyss.statePath -SearchRoots (Get-AbyssSearchRoots -ScoopDir $scoopdir -GlobalDir $globaldir) -BucketRoot "$bucketsdir\$bucket\bucket" -KnownFolders $__abgox_abyss.knownFolders -UninstallActionLevel $__abgox_abyss.uninstallActionLevel -Purge:([bool]$purge)
}


function A-Complete-Uninstall {
    Microsoft.PowerShell.Utility\Write-Host
    Complete-AbyssUninstall -Manifest $manifest -PersistDir $persist_dir -Cmd $cmd -UninstallActionLevel $__abgox_abyss.uninstallActionLevel -KnownFolders $__abgox_abyss.knownFolders -SearchRoots (Get-AbyssSearchRoots -ScoopDir $scoopdir -GlobalDir $globaldir) -Dir $dir -Purge:([bool]$purge)
}
