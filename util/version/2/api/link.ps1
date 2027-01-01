# abyss public API: link

function A-New-Link {
    $linkValue = Get-AbyssField -Manifest $manifest -Path 'abyss.link'
    if (!$linkValue) { return }
    $extraDir = "$bucketsdir\$bucket\extra\$app"
    Add-AbyssLinks -LinkPaths @($linkValue) -Dir $dir -PersistDir $persist_dir -App $app -ExtraDir $extraDir -StatePath $__abgox_abyss.statePath -KnownFolders $__abgox_abyss.knownFolders
}


function A-Repair-Link {
    A-New-Link
}


function A-Remove-Link {
    $searchRoots = @(Get-AbyssSearchRoots -ScoopDir $scoopdir -GlobalDir $globaldir)
    Remove-AbyssLinks -Dir $dir -PersistDir $persist_dir -App $app -StatePath $__abgox_abyss.statePath -SearchRoots $searchRoots -Purge:([bool]$purge)
}


function A-New-LinkFile {
    param(
        [string[]]$LinkPaths
    )
    $extraDir = "$bucketsdir\$bucket\extra\$app"
    Add-AbyssManualLink -LinkPaths $LinkPaths -Type 'file' -Dir $dir -PersistDir $persist_dir -App $app -ExtraDir $extraDir -StatePath $__abgox_abyss.statePath -KnownFolders $__abgox_abyss.knownFolders
}


function A-New-LinkDirectory {
    param(
        [string[]]$LinkPaths
    )
    $extraDir = "$bucketsdir\$bucket\extra\$app"
    Add-AbyssManualLink -LinkPaths $LinkPaths -Type 'directory' -Dir $dir -PersistDir $persist_dir -App $app -ExtraDir $extraDir -StatePath $__abgox_abyss.statePath -KnownFolders $__abgox_abyss.knownFolders
}
