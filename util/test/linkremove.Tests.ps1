$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-linkremove-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)
$linkPathsToClean = @()

try {
    Test-Case 'Remove-AbyssLinks removes link but keeps data and metadata by default' {
        $caseRoot = Join-Path $tempRoot 'case1'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'data'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $caseRoot 'apps\Vendor.App'))
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'dummy'), 'x')

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath
        $targetPath = Join-Path $caseRoot 'persist\@abgox.abyss\data'
        [System.IO.File]::WriteAllText((Join-Path $targetPath 'keep.txt'), 'keep')

        Remove-AbyssLinks -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath

        Assert-False (Test-AbyssSoftLink -Path $linkPath) 'Link should be removed'
        Assert-True (Test-AbyssPath -Path $targetPath) 'Target data should be kept'
        Assert-True ([System.IO.File]::Exists($metaPath)) 'Metadata should be kept'
    }

    Test-Case 'Remove-AbyssLinks -Purge removes link, target and metadata' {
        $caseRoot = Join-Path $tempRoot 'case2'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'purge-data'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $caseRoot 'apps\Vendor.App'))
        [void][System.IO.Directory]::CreateDirectory($dir)

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath
        $targetPath = Join-Path $caseRoot 'persist\@abgox.abyss\purge-data'
        [System.IO.File]::WriteAllText((Join-Path $targetPath 'purge.txt'), 'gone')

        Remove-AbyssLinks -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -Purge

        Assert-False (Test-AbyssSoftLink -Path $linkPath) 'Link should be removed'
        Assert-False (Test-AbyssPath -Path $targetPath) 'Target data should be removed'
        Assert-False ([System.IO.File]::Exists($metaPath)) 'Metadata should be removed'
    }

    Test-Case 'Remove-AbyssLinks keeps shared link and target when another installed app uses path' {
        $caseRoot = Join-Path $tempRoot 'case3'
        $root = Join-Path $caseRoot 'root'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $root 'apps\Vendor.App\current'
        $persist = Join-Path $root 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'shared'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $root 'apps\Vendor.App'))
        [void][System.IO.Directory]::CreateDirectory($dir)

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath
        $targetPath = Join-Path $root 'persist\@abgox.abyss\shared'

        # Simulate another installed app state snapshot
        $otherState = @{
            version = 2
            links   = @{
                files       = @()
                directories = @(@{ path = $linkPath; target = $targetPath })
            }
        }
        $otherStatePath = Join-Path $root 'apps\Vendor.Other\current\@abgox.abyss.json'
        Write-AbyssJsonFile -Path $otherStatePath -Object $otherState

        Remove-AbyssLinks -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -SearchRoots @($root) -Purge

        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Shared link must be kept'
        Assert-True (Test-AbyssPath -Path $targetPath) 'Shared target must be kept'
    }

    Test-Case 'Remove-AbyssRecreatedLinkPaths removes recreated ordinary path but preserves active link and persist data' {
        $caseRoot = Join-Path $tempRoot 'recreated'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'recreated-data'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $caseRoot 'apps\Vendor.App'))
        [void][System.IO.Directory]::CreateDirectory($dir)

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath
        $targetPath = Join-Path $caseRoot 'persist\@abgox.abyss\recreated-data'
        [System.IO.File]::WriteAllText((Join-Path $targetPath 'keep.txt'), 'keep')

        Remove-AbyssRecreatedLinkPaths -StatePath $statePath
        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Active link must not be removed'

        Remove-AbyssLinks -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath
        [void][System.IO.Directory]::CreateDirectory($linkPath)
        [System.IO.File]::WriteAllText((Join-Path $linkPath 'recreated.txt'), 'recreated')
        Remove-AbyssRecreatedLinkPaths -StatePath $statePath

        Assert-False (Test-AbyssPath -Path $linkPath) 'Recreated ordinary path should be removed'
        Assert-True ([System.IO.File]::Exists((Join-Path $targetPath 'keep.txt'))) 'Persist data should be kept'
    }

    Test-Case 'Remove-AbyssRecreatedLinkPaths requires non-empty persist data or purge' {
        $caseRoot = Join-Path $tempRoot 'recreated-empty'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'empty-data'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $caseRoot 'apps\Vendor.App'))
        [void][System.IO.Directory]::CreateDirectory($dir)

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath

        Remove-AbyssLinks -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath
        [void][System.IO.Directory]::CreateDirectory($linkPath)
        [System.IO.File]::WriteAllText((Join-Path $linkPath 'recreated.txt'), 'recreated')

        Remove-AbyssRecreatedLinkPaths -StatePath $statePath
        Assert-True (Test-AbyssPath -Path $linkPath) 'Empty persist target must not trigger cleanup without purge'

        Remove-AbyssRecreatedLinkPaths -StatePath $statePath -Purge
        Assert-False (Test-AbyssPath -Path $linkPath) 'Purge should allow recreated path cleanup'
    }

    Test-Case 'Remove-AbyssLinks -Purge cleans historical metadata targets not in use' {
        $caseRoot = Join-Path $tempRoot 'case4'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'current'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $caseRoot 'apps\Vendor.App'))
        [void][System.IO.Directory]::CreateDirectory($dir)

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath

        # 添加一条历史 metadata 目标
        $oldTarget = Join-Path $caseRoot 'persist\@abgox.abyss\old-data'
        [void][System.IO.Directory]::CreateDirectory($oldTarget)
        [System.IO.File]::WriteAllText((Join-Path $oldTarget 'old.txt'), 'old')
        Merge-AbyssLinkMetadata -Path $metaPath -App 'Vendor.App' -Entries @(
            @{ path = 'old-path'; resolved = 'old-resolved'; target = 'old-data' }
        ) | Out-Null

        Remove-AbyssLinks -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -Purge

        Assert-False (Test-AbyssPath -Path $oldTarget) 'Historical target should be removed'
        Assert-False ([System.IO.File]::Exists($metaPath)) 'Metadata should be removed'
    }

    Test-Case 'Remove-AbyssLinks -Purge removes private target without touching shared sibling target' {
        $caseRoot = Join-Path $tempRoot 'private-purge'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $dir 'app\private-config'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $caseRoot 'apps\Vendor.App'))
        [void][System.IO.Directory]::CreateDirectory($dir)

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath
        $privateTarget = Join-Path $persist 'private-config'
        [System.IO.File]::WriteAllText((Join-Path $privateTarget 'private.txt'), 'private')

        $sharedTarget = Join-Path $caseRoot 'persist\@abgox.abyss\private-config'
        [void][System.IO.Directory]::CreateDirectory($sharedTarget)
        [System.IO.File]::WriteAllText((Join-Path $sharedTarget 'shared.txt'), 'shared')

        Remove-AbyssLinks -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -Purge

        Assert-False (Test-AbyssSoftLink -Path $linkPath) 'Private link should be removed'
        Assert-False (Test-AbyssPath -Path $privateTarget) 'Private target should be removed by purge'
        Assert-True ([System.IO.File]::Exists((Join-Path $sharedTarget 'shared.txt'))) 'Shared sibling target must not be removed'
    }
}
finally {
    foreach ($lp in $linkPathsToClean) {
        Remove-AbyssLinkItem -Path $lp
    }
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-AbyssTree -Path $tempRoot
    }
}
