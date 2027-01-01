$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-linkop-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

$linkPathsToClean = @()

try {
    Test-Case 'Add-AbyssLinks creates directory junction, state snapshot and metadata' {
        $caseRoot = Join-Path $tempRoot 'case1'
        [void][System.IO.Directory]::CreateDirectory($caseRoot)
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'data'

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath

        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Link should be a soft link'
        Assert-Equal 'Junction' (Get-Item -LiteralPath $linkPath -Force).LinkType
        $expectedTarget = Join-Path $caseRoot 'persist\@abgox.abyss\data'
        Assert-True (Test-AbyssPath -Path $expectedTarget) 'Target directory should exist'
        Assert-True (Test-AbyssLinkPointsTo -Path $linkPath -Target $expectedTarget) 'Link target mismatch'

        $state = Read-AbyssState -Path $statePath
        Assert-Equal 1 @($state['links']['directories']).Count
        Assert-Equal $expectedTarget $state['links']['directories'][0]['target']
        Assert-Equal 0 @($state['links']['files']).Count

        $meta = Read-AbyssLinkMetadata -Path $metaPath
        Assert-Equal 1 @($meta['targets']).Count
        Assert-Equal $linkPath $meta['targets'][0]['path']
        Assert-Equal $linkPath $meta['targets'][0]['resolved']
        Assert-Equal 'data' $meta['targets'][0]['target']
    }

    Test-Case 'Add-AbyssLinks copies existing source data to target before linking' {
        $caseRoot = Join-Path $tempRoot 'case2'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'existing'
        [void][System.IO.Directory]::CreateDirectory($linkPath)
        [System.IO.File]::WriteAllText((Join-Path $linkPath 'user.txt'), 'hello')

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath

        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Link should be a soft link'
        $expectedTarget = Join-Path $caseRoot 'persist\@abgox.abyss\existing'
        Assert-Equal 'hello' ([System.IO.File]::ReadAllText((Join-Path $expectedTarget 'user.txt')))
        Assert-Equal 'hello' ([System.IO.File]::ReadAllText((Join-Path $linkPath 'user.txt')))
    }

    Test-Case 'Add-AbyssLinks seeds target from extra directory' {
        $caseRoot = Join-Path $tempRoot 'case3'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $extra = Join-Path $caseRoot 'extra\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'seeded'

        $seedDir = Join-Path $extra 'seeded'
        [void][System.IO.Directory]::CreateDirectory($seedDir)
        [System.IO.File]::WriteAllText((Join-Path $seedDir 'seed.txt'), 'seed-value')

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -ExtraDir $extra -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath

        $expectedTarget = Join-Path $caseRoot 'persist\@abgox.abyss\seeded'
        Assert-Equal 'seed-value' ([System.IO.File]::ReadAllText((Join-Path $expectedTarget 'seed.txt')))
        Assert-Equal 'seed-value' ([System.IO.File]::ReadAllText((Join-Path $linkPath 'seed.txt')))
    }

    Test-Case 'Add-AbyssLinks is safe to run twice for the same path' {
        $caseRoot = Join-Path $tempRoot 'case4'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'twice'

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath

        $state = Read-AbyssState -Path $statePath
        Assert-Equal 1 @($state['links']['directories']).Count
        $meta = Read-AbyssLinkMetadata -Path $metaPath
        Assert-Equal 1 @($meta['targets']).Count
        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Link should still be a soft link'
    }

    Test-Case 'Add-AbyssLinks maps Dir path to private persist and skips shared metadata' {
        $caseRoot = Join-Path $tempRoot 'private-auto'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $extra = Join-Path $caseRoot 'extra\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $dir 'app\private-data'

        $seedDir = Join-Path $extra 'private-data'
        [void][System.IO.Directory]::CreateDirectory($seedDir)
        [System.IO.File]::WriteAllText((Join-Path $seedDir 'seed.txt'), 'private-seed')

        Add-AbyssLinks -LinkPaths @($linkPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -ExtraDir $extra -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath

        $expectedTarget = Join-Path $persist 'private-data'
        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Private link should be created'
        Assert-True (Test-AbyssLinkPointsTo -Path $linkPath -Target $expectedTarget) 'Private link target mismatch'
        Assert-Equal 'private-seed' ([System.IO.File]::ReadAllText((Join-Path $expectedTarget 'seed.txt')))
        Assert-False ([System.IO.File]::Exists($metaPath)) 'Private links must not create shared target metadata'

        $state = Read-AbyssState -Path $statePath
        Assert-Equal 1 @($state['links']['directories']).Count
        Assert-Equal $expectedTarget $state['links']['directories'][0]['target']
    }

    Test-Case 'Add-AbyssManualLink seeds shared target and records state and metadata' {
        $caseRoot = Join-Path $tempRoot 'manual-shared'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $extra = Join-Path $caseRoot 'extra\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $homeDir 'manual-data'

        $seedDir = Join-Path $extra 'manual-data'
        [void][System.IO.Directory]::CreateDirectory($seedDir)
        [System.IO.File]::WriteAllText((Join-Path $seedDir 'seed.txt'), 'manual-seed')

        Add-AbyssManualLink -LinkPaths @($linkPath) -Type 'directory' -Dir $dir -PersistDir $persist -App 'Vendor.App' -ExtraDir $extra -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath

        $expectedTarget = Join-Path $caseRoot 'persist\@abgox.abyss\manual-data'
        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Manual link should be created'
        Assert-True (Test-AbyssLinkPointsTo -Path $linkPath -Target $expectedTarget) 'Manual link target mismatch'
        Assert-Equal 'manual-seed' ([System.IO.File]::ReadAllText((Join-Path $expectedTarget 'seed.txt')))
        $state = Read-AbyssState -Path $statePath
        Assert-Equal 1 @($state['links']['directories']).Count
        $meta = Read-AbyssLinkMetadata -Path $metaPath
        Assert-Equal 1 @($meta['targets']).Count
        Assert-Equal 'manual-data' $meta['targets'][0]['target']
    }

    Test-Case 'Add-AbyssManualLink maps Dir path to private persist without shared metadata' {
        $caseRoot = Join-Path $tempRoot 'manual-private'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $extra = Join-Path $caseRoot 'extra\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $linkPath = Join-Path $dir 'app\private-manual'

        $seedDir = Join-Path $extra 'private-manual'
        [void][System.IO.Directory]::CreateDirectory($seedDir)
        [System.IO.File]::WriteAllText((Join-Path $seedDir 'seed.txt'), 'manual-private-seed')

        Add-AbyssManualLink -LinkPaths @($linkPath) -Type 'directory' -Dir $dir -PersistDir $persist -App 'Vendor.App' -ExtraDir $extra -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $linkPath

        $expectedTarget = Join-Path $persist 'private-manual'
        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Private manual link should be created'
        Assert-True (Test-AbyssLinkPointsTo -Path $linkPath -Target $expectedTarget) 'Private manual link target mismatch'
        Assert-Equal 'manual-private-seed' ([System.IO.File]::ReadAllText((Join-Path $expectedTarget 'seed.txt')))
        Assert-False ([System.IO.File]::Exists($metaPath)) 'Private manual links must not create shared target metadata'
        $state = Read-AbyssState -Path $statePath
        Assert-Equal 1 @($state['links']['directories']).Count
    }



    Test-Case 'Add-AbyssLinks handles nested parent and child links without deleting target data' {
        $caseRoot = Join-Path $tempRoot 'nested'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $parentPath = Join-Path $homeDir 'data'
        $childPath = Join-Path $parentPath 'sub'
        [void][System.IO.Directory]::CreateDirectory($childPath)
        [System.IO.File]::WriteAllText((Join-Path $childPath 'keep.txt'), 'nested-keep')

        Add-AbyssLinks -LinkPaths @($childPath, $parentPath) -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $parentPath

        $expectedTarget = Join-Path $caseRoot 'persist\@abgox.abyss\data'
        Assert-True (Test-AbyssSoftLink -Path $parentPath) 'Parent link should exist'
        Assert-True (Test-AbyssLinkPointsTo -Path $parentPath -Target $expectedTarget) 'Parent target mismatch'
        Assert-Equal 'nested-keep' ([System.IO.File]::ReadAllText((Join-Path $expectedTarget 'sub\keep.txt'))) 'Nested data must be preserved'
        Assert-Equal 'nested-keep' ([System.IO.File]::ReadAllText((Join-Path $childPath 'keep.txt'))) 'Nested path should resolve through the parent link'
        $state = Read-AbyssState -Path $statePath
        Assert-Equal 2 @($state['links']['directories']).Count 'Both parent and child links should be recorded'
    }

    Test-Case 'Add-AbyssManualLink sorts nested links by depth' {
        $caseRoot = Join-Path $tempRoot 'manual-nested'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $statePath = Get-AbyssStatePath -Dir $dir
        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App'
        $parentPath = Join-Path $homeDir 'data'
        $childPath = Join-Path $parentPath 'sub'
        [void][System.IO.Directory]::CreateDirectory($childPath)
        [System.IO.File]::WriteAllText((Join-Path $childPath 'keep.txt'), 'manual-nested')

        Add-AbyssManualLink -LinkPaths @($childPath, $parentPath) -Type 'directory' -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath -MetadataPath $metaPath -HomeDir $homeDir
        $linkPathsToClean += $parentPath

        $expectedTarget = Join-Path $caseRoot 'persist\@abgox.abyss\data'
        Assert-True (Test-AbyssLinkPointsTo -Path $parentPath -Target $expectedTarget) 'Parent target mismatch'
        Assert-Equal 'manual-nested' ([System.IO.File]::ReadAllText((Join-Path $expectedTarget 'sub\keep.txt')))
        $state = Read-AbyssState -Path $statePath
        Assert-Equal 2 @($state['links']['directories']).Count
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
