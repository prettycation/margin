$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-v1align-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

try {
    Test-Case 'V1 uninstall lifecycle aligns legacy link data and V2 state' {
        $root = Join-Path $tempRoot 'root'
        $utilRoot = Split-Path $PSScriptRoot -Parent
        $harness = Join-Path $PSScriptRoot 'fixtures\v1-align-harness.ps1'
        $appDir = Join-Path $root 'apps\Old.App'
        $versionDir = Join-Path $appDir '1.0.0'
        $currentLink = Join-Path $appDir 'current'
        $persistRoot = Join-Path $root 'persist'
        $oldSharedRoot = Join-Path $persistRoot 'abgox.abyss'
        $newSharedRoot = Join-Path $persistRoot '@abgox.abyss'
        $appPersistDir = Join-Path $persistRoot 'Old.App'
        $homeDir = Join-Path $root 'home'

        [void][System.IO.Directory]::CreateDirectory($versionDir)
        [void][System.IO.Directory]::CreateDirectory($homeDir)
        [System.IO.File]::WriteAllText((Join-Path $versionDir 'scoop-manifest.json'), '{}')
        New-Item -ItemType Junction -Path $currentLink -Target $versionDir | Out-Null

        $legacyPrivateTarget = Join-Path $appPersistDir 'AppData\Local\Data'
        [void][System.IO.Directory]::CreateDirectory($legacyPrivateTarget)
        [System.IO.File]::WriteAllText((Join-Path $legacyPrivateTarget 'legacy.txt'), 'private')
        $privateLink = Join-Path $homeDir 'data'
        New-Item -ItemType Junction -Path $privateLink -Target $legacyPrivateTarget | Out-Null

        $legacySharedTarget = Join-Path $oldSharedRoot 'Shared\Data'
        [void][System.IO.Directory]::CreateDirectory($legacySharedTarget)
        [System.IO.File]::WriteAllText((Join-Path $legacySharedTarget 'shared.txt'), 'shared')
        $sharedLink = Join-Path $homeDir 'shared'
        New-Item -ItemType Junction -Path $sharedLink -Target $legacySharedTarget | Out-Null

        $privateFileTarget = Join-Path $appPersistDir 'config.ini'
        [System.IO.File]::WriteAllText($privateFileTarget, 'config')
        $privateFilePath = Join-Path $versionDir 'app\config.ini'

        $directorySnapshot = @{
            LinkPaths   = @($privateLink, $sharedLink)
            LinkTargets = @($legacyPrivateTarget, $legacySharedTarget)
        }
        Write-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json') -Object $directorySnapshot
        $fileSnapshot = @{
            LinkPaths   = @($privateFilePath)
            LinkTargets = @($privateFileTarget)
        }
        Write-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkFile.json') -Object $fileSnapshot

        $exe = (Get-Process -Id $PID).Path
        $output = & $exe -NoProfile -ExecutionPolicy Bypass -File $harness -UtilRoot $utilRoot -Root $root -App 'Old.App' 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "V1 alignment harness failed: $($output | Out-String)"
        }

        $newPrivateTarget = Join-Path $newSharedRoot 'AppData\Local\Data'
        $newSharedTarget = Join-Path $newSharedRoot 'Shared\Data'
        Assert-False (Test-AbyssPath -Path $legacyPrivateTarget) 'Legacy app-persist shared target should be moved'
        Assert-False (Test-AbyssPath -Path $oldSharedRoot) 'Legacy shared root should be removed after migration'
        Assert-Equal 'private' ([System.IO.File]::ReadAllText((Join-Path $newPrivateTarget 'legacy.txt')))
        Assert-Equal 'shared' ([System.IO.File]::ReadAllText((Join-Path $newSharedTarget 'shared.txt')))
        Assert-True (Test-AbyssLinkPointsTo -Path $privateLink -Target $newPrivateTarget) 'Private shared link should point to migrated target'
        Assert-True (Test-AbyssLinkPointsTo -Path $sharedLink -Target $newSharedTarget) 'Old-root link should point to migrated target'

        $updatedDirSnapshot = Read-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json')
        Assert-Equal $newPrivateTarget ([string]$updatedDirSnapshot['LinkTargets'][0])
        Assert-Equal $newSharedTarget ([string]$updatedDirSnapshot['LinkTargets'][1])
        $updatedFileSnapshot = Read-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkFile.json')
        Assert-Equal $privateFileTarget ([string]$updatedFileSnapshot['LinkTargets'][0])

        $state = Read-AbyssState -Path (Join-Path $versionDir '@abgox.abyss.json')
        Assert-Equal 1 $state['version']
        Assert-Equal 2 @($state['links']['directories']).Count
        Assert-Equal 1 @($state['links']['files']).Count
        Assert-Equal $privateFileTarget ([string]$state['links']['files'][0]['target'])

        $metadata = Read-AbyssLinkMetadata -Path (Join-Path $persistRoot '@abgox.abyss.targets\Old.App.json')
        Assert-Equal 2 @($metadata['targets']).Count
        $targets = @($metadata['targets'] | ForEach-Object { [string]$_['target'] })
        Assert-True ($targets -contains 'AppData\Local\Data') 'Metadata should include migrated private layout target'
        Assert-True ($targets -contains 'Shared\Data') 'Metadata should include migrated old shared root target'
        Assert-False ($targets -contains 'config.ini') 'Private app link must not be recorded in shared metadata'

        $inUse = Get-AbyssLinksInUse -SearchRoots @($root) -SelfDir (Join-Path $root 'apps\Self.App\current')
        Assert-True $inUse.LinkPaths.Contains($privateLink) 'V2 in-use scan should read aligned V1 link path'
        Assert-True $inUse.LinkPaths.Contains($sharedLink) 'V2 in-use scan should read aligned V1 link path'
        Assert-True $inUse.TargetPaths.Contains($newPrivateTarget) 'V2 in-use scan should read aligned migrated target'
        Assert-True $inUse.TargetPaths.Contains($newSharedTarget) 'V2 in-use scan should read aligned migrated target'
    }

    Test-Case 'V1 uninstall lifecycle keeps migrated targets when removing links without purge' {
        $root = Join-Path $tempRoot 'remove-links'
        $utilRoot = Split-Path $PSScriptRoot -Parent
        $harness = Join-Path $PSScriptRoot 'fixtures\v1-align-harness.ps1'
        $versionDir = Join-Path $root 'apps\Old.App\1.0.0'
        $currentLink = Join-Path $root 'apps\Old.App\current'
        $oldTarget = Join-Path $root 'persist\abgox.abyss\Data'
        $newTarget = Join-Path $root 'persist\@abgox.abyss\Data'
        $appLink = Join-Path $root 'home\data'
        [void][System.IO.Directory]::CreateDirectory($versionDir)
        [void][System.IO.Directory]::CreateDirectory($oldTarget)
        [System.IO.File]::WriteAllText((Join-Path $oldTarget 'keep.txt'), 'keep')
        [void][System.IO.Directory]::CreateDirectory((Join-Path $root 'home'))
        New-Item -ItemType Junction -Path $currentLink -Target $versionDir | Out-Null
        New-Item -ItemType Junction -Path $appLink -Target $oldTarget | Out-Null
        $snapshot = @{
            LinkPaths   = @($appLink)
            LinkTargets = @($oldTarget)
        }
        Write-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json') -Object $snapshot

        $exe = (Get-Process -Id $PID).Path
        $output = & $exe -NoProfile -ExecutionPolicy Bypass -File $harness -UtilRoot $utilRoot -Root $root -App 'Old.App' -RemoveLinks 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "V1 uninstall harness failed: $($output | Out-String)"
        }

        Assert-False (Test-AbyssSoftLink -Path $appLink) 'Link should be removed by V1 uninstall'
        Assert-True ([System.IO.File]::Exists((Join-Path $newTarget 'keep.txt'))) 'Migrated target should remain without purge'
        $updatedSnapshot = Read-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json')
        Assert-Equal $newTarget ([string]$updatedSnapshot['LinkTargets'][0])
    }

    Test-Case 'V1 uninstall lifecycle purges migrated target with --purge' {
        $root = Join-Path $tempRoot 'purge-links'
        $utilRoot = Split-Path $PSScriptRoot -Parent
        $harness = Join-Path $PSScriptRoot 'fixtures\v1-align-harness.ps1'
        $versionDir = Join-Path $root 'apps\Old.App\1.0.0'
        $currentLink = Join-Path $root 'apps\Old.App\current'
        $oldTarget = Join-Path $root 'persist\abgox.abyss\Data'
        $newTarget = Join-Path $root 'persist\@abgox.abyss\Data'
        $appLink = Join-Path $root 'home\data'
        [void][System.IO.Directory]::CreateDirectory($versionDir)
        [void][System.IO.Directory]::CreateDirectory($oldTarget)
        [System.IO.File]::WriteAllText((Join-Path $oldTarget 'purge.txt'), 'purge')
        [void][System.IO.Directory]::CreateDirectory((Join-Path $root 'home'))
        New-Item -ItemType Junction -Path $currentLink -Target $versionDir | Out-Null
        New-Item -ItemType Junction -Path $appLink -Target $oldTarget | Out-Null
        $snapshot = @{
            LinkPaths   = @($appLink)
            LinkTargets = @($oldTarget)
        }
        Write-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json') -Object $snapshot

        $exe = (Get-Process -Id $PID).Path
        $output = & $exe -NoProfile -ExecutionPolicy Bypass -File $harness -UtilRoot $utilRoot -Root $root -App 'Old.App' -RemoveLinks -Purge 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "V1 purge harness failed: $($output | Out-String)"
        }

        Assert-False (Test-AbyssSoftLink -Path $appLink) 'Link should be removed by V1 uninstall'
        Assert-False (Test-AbyssPath -Path $newTarget) 'Migrated target should be deleted by purge'
    }

    Test-Case 'V1 uninstall lifecycle migrates only metadata for other legacy apps and tolerates locked data' {
        $root = Join-Path $tempRoot 'other-app-locked'
        $utilRoot = Split-Path $PSScriptRoot -Parent
        $harness = Join-Path $PSScriptRoot 'fixtures\v1-align-harness.ps1'
        $currentVersionDir = Join-Path $root 'apps\Current.App\1.0.0'
        [void][System.IO.Directory]::CreateDirectory($currentVersionDir)
        New-Item -ItemType Junction -Path (Join-Path $root 'apps\Current.App\current') -Target $currentVersionDir | Out-Null

        $otherVersionDir = Join-Path $root 'apps\Old.Other\1.0.0'
        $otherPersistTarget = Join-Path $root 'persist\Old.Other\AppData\Local\Data'
        $oldSharedRoot = Join-Path $root 'persist\abgox.abyss'
        $sharedTarget = Join-Path $oldSharedRoot 'Shared\Data'
        $homeDir = Join-Path $root 'home'
        [void][System.IO.Directory]::CreateDirectory($otherVersionDir)
        New-Item -ItemType Junction -Path (Join-Path $root 'apps\Old.Other\current') -Target $otherVersionDir | Out-Null
        [void][System.IO.Directory]::CreateDirectory($otherPersistTarget)
        [void][System.IO.Directory]::CreateDirectory($sharedTarget)
        [void][System.IO.Directory]::CreateDirectory($homeDir)
        [System.IO.File]::WriteAllText((Join-Path $otherPersistTarget 'locked.txt'), 'locked')
        [System.IO.File]::WriteAllText((Join-Path $sharedTarget 'shared.txt'), 'shared')
        $privateLink = Join-Path $homeDir 'old-data'
        $sharedLink = Join-Path $homeDir 'old-shared'
        New-Item -ItemType Junction -Path $privateLink -Target $otherPersistTarget | Out-Null
        New-Item -ItemType Junction -Path $sharedLink -Target $sharedTarget | Out-Null
        Write-AbyssJsonFile -Path (Join-Path $otherVersionDir 'abgox-abyss-A-New-LinkDirectory.json') -Object @{
            LinkPaths   = @($privateLink, $sharedLink)
            LinkTargets = @($otherPersistTarget, $sharedTarget)
        }

        $lockStream = $null
        try {
            $lockStream = [System.IO.File]::Open((Join-Path $otherPersistTarget 'locked.txt'), 'Open', 'ReadWrite', 'None')
            $exe = (Get-Process -Id $PID).Path
            $output = & $exe -NoProfile -ExecutionPolicy Bypass -File $harness -UtilRoot $utilRoot -Root $root -App 'Current.App' 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "V1 locked-other-app harness failed: $($output | Out-String)"
            }
        }
        finally {
            if ($lockStream) { $lockStream.Dispose() }
        }

        Assert-True (Test-AbyssPath -Path $otherPersistTarget) 'Other app private target should stay in place'
        Assert-True (Test-AbyssPath -Path $sharedTarget) 'Old shared root target should stay in place'
        Assert-False (Test-AbyssPath -Path (Join-Path $root 'persist\@abgox.abyss\AppData\Local\Data')) 'Other app target should not be moved globally'
        Assert-True (Test-AbyssLinkPointsTo -Path $privateLink -Target $otherPersistTarget) 'Other app private link should stay unchanged'
        Assert-True (Test-AbyssLinkPointsTo -Path $sharedLink -Target $sharedTarget) 'Other app shared link should stay unchanged'
        $state = Read-AbyssState -Path (Join-Path $otherVersionDir '@abgox.abyss.json')
        Assert-Equal 1 $state['version'] 'Other app marker state should be aligned without moving data'
        Assert-True (@($state['links']['directories'] | ForEach-Object { [string]$_['target'] }) -contains $otherPersistTarget) 'Other app marker state should keep old private target path'
        Assert-True (@($state['links']['directories'] | ForEach-Object { [string]$_['target'] }) -contains $sharedTarget) 'Other app marker state should keep old shared target path'
        $inUse = Get-AbyssLinksInUse -SearchRoots @($root) -SelfDir (Join-Path $root 'apps\Self.App\current')
        Assert-True $inUse.TargetPaths.Contains($otherPersistTarget) 'V2 in-use scan should see other app old private target'
        Assert-True $inUse.TargetPaths.Contains($sharedTarget) 'V2 in-use scan should see other app old shared target'
        Assert-False ([System.IO.File]::Exists((Join-Path $root 'persist\@abgox.abyss.targets\Old.Other.json'))) 'Other app metadata should not be created before data move'
    }

    Test-Case 'V1 pre_uninstall defers persistent data move until post_uninstall' {
        $root = Join-Path $tempRoot 'defer-current'
        $utilRoot = Split-Path $PSScriptRoot -Parent
        $harness = Join-Path $PSScriptRoot 'fixtures\v1-align-harness.ps1'
        $versionDir = Join-Path $root 'apps\Old.App\1.0.0'
        [void][System.IO.Directory]::CreateDirectory($versionDir)
        New-Item -ItemType Junction -Path (Join-Path $root 'apps\Old.App\current') -Target $versionDir | Out-Null

        $oldTarget = Join-Path $root 'persist\abgox.abyss\Data'
        $newTarget = Join-Path $root 'persist\@abgox.abyss\Data'
        $linkPath = Join-Path $root 'home\data'
        [void][System.IO.Directory]::CreateDirectory($oldTarget)
        [void][System.IO.Directory]::CreateDirectory((Join-Path $root 'home'))
        [System.IO.File]::WriteAllText((Join-Path $oldTarget 'keep.txt'), 'keep')
        New-Item -ItemType Junction -Path $linkPath -Target $oldTarget | Out-Null
        Write-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json') -Object @{
            LinkPaths   = @($linkPath)
            LinkTargets = @($oldTarget)
        }

        $exe = (Get-Process -Id $PID).Path
        $output = & $exe -NoProfile -ExecutionPolicy Bypass -File $harness -UtilRoot $utilRoot -Root $root -App 'Old.App' -SkipComplete 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "V1 deferred migration harness failed: $($output | Out-String)"
        }

        Assert-True (Test-AbyssPath -Path $oldTarget) 'Current app target should stay during pre_uninstall'
        Assert-False (Test-AbyssPath -Path $newTarget) 'Current app target should not move during pre_uninstall'
        Assert-True (Test-AbyssLinkPointsTo -Path $linkPath -Target $oldTarget) 'Current app link should stay unchanged during pre_uninstall'
        $snapshot = Read-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json')
        Assert-Equal $oldTarget ([string]$snapshot['LinkTargets'][0]) 'Current app snapshot should stay unchanged during pre_uninstall'
        $state = Read-AbyssState -Path (Join-Path $versionDir '@abgox.abyss.json')
        Assert-Equal $oldTarget ([string]$state['links']['directories'][0]['target']) 'Current app marker state should keep old target until post_uninstall'
    }

    Test-Case 'V1 post_uninstall copies locked data and tolerates old path deletion failure' {
        $root = Join-Path $tempRoot 'copy-locked-current'
        $utilRoot = Split-Path $PSScriptRoot -Parent
        $harness = Join-Path $PSScriptRoot 'fixtures\v1-align-harness.ps1'
        $versionDir = Join-Path $root 'apps\Old.App\1.0.0'
        [void][System.IO.Directory]::CreateDirectory($versionDir)
        New-Item -ItemType Junction -Path (Join-Path $root 'apps\Old.App\current') -Target $versionDir | Out-Null

        $oldTarget = Join-Path $root 'persist\abgox.abyss\Data'
        $newTarget = Join-Path $root 'persist\@abgox.abyss\Data'
        $linkPath = Join-Path $root 'home\data'
        [void][System.IO.Directory]::CreateDirectory($oldTarget)
        [void][System.IO.Directory]::CreateDirectory((Join-Path $root 'home'))
        $lockedFile = Join-Path $oldTarget 'keep.txt'
        [System.IO.File]::WriteAllText($lockedFile, 'keep')
        New-Item -ItemType Junction -Path $linkPath -Target $oldTarget | Out-Null
        Write-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json') -Object @{
            LinkPaths   = @($linkPath)
            LinkTargets = @($oldTarget)
        }

        $lockStream = $null
        $output = $null
        try {
            $lockStream = [System.IO.File]::Open($lockedFile, 'Open', 'Read', 'Read')
            $exe = (Get-Process -Id $PID).Path
            $output = & $exe -NoProfile -ExecutionPolicy Bypass -File $harness -UtilRoot $utilRoot -Root $root -App 'Old.App' 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw "V1 copy-locked harness failed: $($output | Out-String)"
            }
        }
        finally {
            if ($lockStream) { $lockStream.Dispose() }
        }

        Assert-True (Test-AbyssPath -Path (Join-Path $newTarget 'keep.txt')) 'Locked data should be copied to new target'
        Assert-Equal 'keep' ([System.IO.File]::ReadAllText((Join-Path $newTarget 'keep.txt'))) 'Copied locked data should keep content'
        Assert-True (Test-AbyssPath -Path $oldTarget) 'Old path should remain when deletion fails'
        Assert-True (($output | Out-String) -match 'could not be removed') 'Deletion failure should emit warning'
        $snapshot = Read-AbyssJsonFile -Path (Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json')
        Assert-Equal $newTarget ([string]$snapshot['LinkTargets'][0]) 'Snapshot should point to copied target despite old path remaining'
        $state = Read-AbyssState -Path (Join-Path $versionDir '@abgox.abyss.json')
        Assert-Equal $newTarget ([string]$state['links']['directories'][0]['target']) 'State should point to copied target despite old path remaining'
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-AbyssTree -Path $tempRoot
    }
}
