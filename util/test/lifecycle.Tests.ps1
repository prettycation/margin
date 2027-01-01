$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-lifecycle-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)
$linkPathsToClean = @()

try {
    Test-Case 'Get-AbyssField reads nested hashtable and PSCustomObject' {
        $hashtable = @{ abyss = @{ install = @{ method = 'app' } } }
        Assert-Equal 'app' (Get-AbyssField -Manifest $hashtable -Path 'abyss.install.method')
        Assert-Null (Get-AbyssField -Manifest $hashtable -Path 'abyss.missing.value')

        $obj = '{"abyss":{"location":"$env:PROGRAMFILES\\Git"}}' | ConvertFrom-Json
        Assert-Equal '$env:PROGRAMFILES\Git' (Get-AbyssField -Manifest $obj -Path 'abyss.location')
    }

    Test-Case 'Assert-AbyssNoConflicts detects installed conflicting app and ignores self' {
        $root = Join-Path $tempRoot 'conflicts'
        $appDir = Join-Path $root 'apps\Vendor.Other'
        [void][System.IO.Directory]::CreateDirectory($appDir)
        $threw = $false
        try {
            Assert-AbyssNoConflicts -Apps @('Vendor.Current', 'Vendor.Other') -App 'Vendor.Current' -Roots @($root)
        }
        catch {
            $threw = $true
            $expectedMessage = Get-AbyssMessage -Name 'conflict' -Arguments @{ app = 'Vendor.Current'; other = 'Vendor.Other' }
            $expectedUrl = Get-AbyssDocUrl -Path 'tips/conflict'
            $expectedRefer = Get-AbyssMessage -Name 'docs.refer' -Arguments @{ url = $expectedUrl }
            Assert-True ($_.Exception.Message.Contains($expectedMessage)) 'Expected conflict message'
            Assert-True ($_.Exception.Message.Contains($expectedRefer)) 'Expected conflict docs link'
        }
        Assert-True $threw 'Conflict should throw'

        Assert-AbyssNoConflicts -Apps @('Vendor.Current') -App 'Vendor.Current' -Roots @($root)
    }

    Test-Case 'Start-AbyssInstall denies deprecated manifest with successor target' {
        $caseRoot = Join-Path $tempRoot 'deprecated-successor-install'
        $dir = Join-Path $caseRoot 'apps\Vendor.Old\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.Old'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [void][System.IO.Directory]::CreateDirectory($persist)
        [System.IO.File]::WriteAllText((Join-Path $persist 'data.txt'), 'keep')
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = 'deprecated'
            abyss   = @{ deprecated = @{ new = 'Vendor.Next' } }
        }
        $threw = $false
        try {
            Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.Old' -Version '1.0.0' -StatePath $statePath
        }
        catch {
            $threw = $true
            $expectedMessage = Get-AbyssMessage -Name 'manifest.deprecated.new' -Arguments @{ app = 'Vendor.Old'; target = 'Vendor.Next' }
            Assert-True ($_.Exception.Message.Contains($expectedMessage)) 'Expected deprecated successor message'
        }
        Assert-True $threw 'Deprecated install should throw'
        Assert-True ([System.IO.File]::Exists((Join-Path $persist 'data.txt'))) 'Deprecated install must not migrate persist data'
    }

    Test-Case 'Start-AbyssUninstall denies update of deprecated manifest with successor target' {
        $caseRoot = Join-Path $tempRoot 'deprecated-successor-update'
        $dir = Join-Path $caseRoot 'apps\Vendor.Old\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.Old'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = 'deprecated'
            abyss   = @{ deprecated = @{ new = 'Vendor.Next' } }
        }
        $threw = $false
        try {
            Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.Old' -Cmd 'update' -StatePath $statePath
        }
        catch {
            $threw = $true
            $expectedMessage = Get-AbyssMessage -Name 'manifest.deprecated.new' -Arguments @{ app = 'Vendor.Old'; target = 'Vendor.Next' }
            Assert-True ($_.Exception.Message.Contains($expectedMessage)) 'Expected deprecated successor message'
        }
        Assert-True $threw 'Deprecated update should throw'
    }

    Test-Case 'Move-AbyssPersistence migrates old persist directory to new name' {
        $root = Join-Path $tempRoot 'persist-move'
        $persistRoot = Join-Path $root 'persist'
        $oldPersist = Join-Path $persistRoot 'Vendor.Old'
        $newPersist = Join-Path $persistRoot 'Vendor.New'
        [void][System.IO.Directory]::CreateDirectory($oldPersist)
        [System.IO.File]::WriteAllText((Join-Path $oldPersist 'data.txt'), 'keep')
        Move-AbyssPersistence -PersistDir $newPersist -App 'Vendor.New' -OldNames @('Vendor.Old')
        Assert-True ([System.IO.File]::Exists((Join-Path $newPersist 'data.txt'))) 'Persist directory should be moved'
        Assert-False ([System.IO.Directory]::Exists($oldPersist)) 'Old persist directory should no longer exist'
    }

    Test-Case 'Move-AbyssPersistence skips when new persist directory is non-empty' {
        $root = Join-Path $tempRoot 'persist-skip'
        $persistRoot = Join-Path $root 'persist'
        $oldPersist = Join-Path $persistRoot 'Vendor.Old2'
        $newPersist = Join-Path $persistRoot 'Vendor.New2'
        [void][System.IO.Directory]::CreateDirectory($oldPersist)
        [void][System.IO.Directory]::CreateDirectory($newPersist)
        [System.IO.File]::WriteAllText((Join-Path $oldPersist 'old.txt'), 'old')
        [System.IO.File]::WriteAllText((Join-Path $newPersist 'new.txt'), 'new')
        Move-AbyssPersistence -PersistDir $newPersist -App 'Vendor.New2' -OldNames @('Vendor.Old2')
        Assert-True ([System.IO.File]::Exists((Join-Path $oldPersist 'old.txt'))) 'Old dir should remain'
        Assert-True ([System.IO.File]::Exists((Join-Path $newPersist 'new.txt'))) 'New dir should remain'
    }

    Test-Case 'Move-AbyssPersistence replaces an empty target directory' {
        $root = Join-Path $tempRoot 'persist-empty-target'
        $persistRoot = Join-Path $root 'persist'
        $oldPersist = Join-Path $persistRoot 'Vendor.Old3'
        $newPersist = Join-Path $persistRoot 'Vendor.New3'
        [void][System.IO.Directory]::CreateDirectory($oldPersist)
        [void][System.IO.Directory]::CreateDirectory($newPersist)
        [System.IO.File]::WriteAllText((Join-Path $oldPersist 'data.txt'), 'keep')
        Move-AbyssPersistence -PersistDir $newPersist -App 'Vendor.New3' -OldNames @('Vendor.Old3')
        Assert-True ([System.IO.File]::Exists((Join-Path $newPersist 'data.txt'))) 'Data should move into empty target'
        Assert-False ([System.IO.Directory]::Exists($oldPersist)) 'Old persist directory should be renamed'
    }

    Test-Case 'Start-AbyssInstall merges renamed app link metadata' {
        $caseRoot = Join-Path $tempRoot 'rename-metadata'
        $dir = Join-Path $caseRoot 'apps\Vendor.New\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.New'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $statePath = Get-AbyssStatePath -Dir $dir
        $oldMeta = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.Old'
        Merge-AbyssLinkMetadata -Path $oldMeta -App 'Vendor.Old' -Entries @(
            @{ path = '$HOME\.old-data'; resolved = (Join-Path $caseRoot 'home\.old-data'); target = '.old-data' }
        ) | Out-Null
        $manifest = @{
            version = '1.0.0'
            abyss   = @{ renamed = @{ new = 'Vendor.New'; old = @('Vendor.Old') } }
        }

        Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.New' -Version '1.0.0' -StatePath $statePath

        $newMeta = Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.New'
        Assert-True ([System.IO.File]::Exists($newMeta)) 'New metadata should be created'
        Assert-False ([System.IO.File]::Exists($oldMeta)) 'Old metadata should be removed after merge'
        $meta = Read-AbyssLinkMetadata -Path $newMeta
        Assert-Equal 'Vendor.New' $meta['app']
        Assert-Equal 1 @($meta['targets']).Count
        Assert-Equal '.old-data' $meta['targets'][0]['target']
    }

    Test-Case 'Start-AbyssInstall creates link and state; Start-AbyssUninstall removes link' {
        $caseRoot = Join-Path $tempRoot 'install-link'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $linkPath = Join-Path $homeDir 'data'
        $linkPathsToClean += $linkPath
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = '1.0.0'
            abyss   = @{
                link = @($linkPath)
            }
        }

        Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Version '1.0.0' -StatePath $statePath -HomeDir $homeDir
        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Link should exist after install'
        $state = Read-AbyssState -Path $statePath
        Assert-Equal 2 $state['version']

        Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Version '1.0.0' -Cmd 'uninstall' -StatePath $statePath
        Assert-False (Test-AbyssSoftLink -Path $linkPath) 'Link should be removed after uninstall'
    }

    Test-Case 'Start-AbyssInstall migrates legacy persist data into shared link target' {
        $caseRoot = Join-Path $tempRoot 'persist-to-link'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $extra = Join-Path $caseRoot 'extra\Vendor.App'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $legacyPersist = Join-Path $persist 'AppData\Roaming\VendorApp'
        $extraSeed = Join-Path $extra 'AppData\Roaming\VendorApp'
        [void][System.IO.Directory]::CreateDirectory($legacyPersist)
        [void][System.IO.Directory]::CreateDirectory($extraSeed)
        [System.IO.File]::WriteAllText((Join-Path $legacyPersist 'data.txt'), 'legacy')
        [System.IO.File]::WriteAllText((Join-Path $extraSeed 'data.txt'), 'seed')
        $linkPath = Join-Path $homeDir 'AppData\Roaming\VendorApp'
        $linkPathsToClean += $linkPath
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = '1.0.0'
            abyss   = @{ link = @($linkPath) }
        }

        Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Version '1.0.0' -StatePath $statePath -ExtraDir $extra -HomeDir $homeDir

        $targetDir = Join-Path $caseRoot 'persist\@abgox.abyss\AppData\Roaming\VendorApp'
        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Shared link should be created after persist migration'
        Assert-Equal $targetDir (Get-AbyssLinkTargetPath -Path $linkPath) 'Shared link should point to migrated target'
        Assert-Equal 'legacy' ([System.IO.File]::ReadAllText((Join-Path $targetDir 'data.txt'))) 'Legacy persist data should take precedence over extra seed'
        Assert-False (Test-AbyssPath -Path $legacyPersist) 'Legacy persist target should be removed after migration'
        $metadata = Read-AbyssLinkMetadata -Path (Get-AbyssLinkMetadataPath -PersistDir $persist -App 'Vendor.App')
        Assert-Equal 'AppData\Roaming\VendorApp' $metadata['targets'][0]['target'] 'Migrated shared target should be recorded in metadata'
    }

    Test-Case 'Start-AbyssInstall dispatches app installer and Complete-AbyssInstall records location' {
        $caseRoot = Join-Path $tempRoot 'install-app'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $location = Join-Path $caseRoot 'external'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $dir 'app'))
        [void][System.IO.Directory]::CreateDirectory($location)
        $installer = Join-Path $dir 'setup.exe'
        Copy-Item -LiteralPath $env:ComSpec -Destination $installer -Force
        [void][System.IO.Directory]::CreateDirectory((Join-Path $location 'app'))
        $uninstaller = Join-Path $location 'app\uninstall.exe'
        Copy-Item -LiteralPath $env:ComSpec -Destination $uninstaller -Force
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = '1.0.0'
            abyss   = @{
                location = $location
                install  = @{
                    method    = 'app'
                    installer = 'setup.exe'
                    argument  = @('/c', 'exit 0')
                }
                uninstall = @{
                    uninstaller = 'app\uninstall.exe'
                }
            }
        }

        Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Version '1.0.0' -StatePath $statePath
        $state = Read-AbyssState -Path $statePath
        Assert-Equal 'app' $state['install']['method']
        Assert-False ([System.IO.File]::Exists($installer)) 'Installer file should be removed'

        Complete-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath
        $state = Read-AbyssState -Path $statePath
        Assert-Equal $location $state['location']
    }

    Test-Case 'Complete-AbyssInstall throws when location does not exist' {
        $caseRoot = Join-Path $tempRoot 'missing-location'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = '1.0.0'
            abyss   = @{ location = (Join-Path $caseRoot 'not-there') }
        }
        $threw = $false
        try {
            Complete-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir (Join-Path $caseRoot 'persist') -App 'Vendor.App' -StatePath $statePath
        }
        catch {
            $threw = $true
            $expectedUrl = Get-AbyssDocUrl -Path 'tips/location'
            $expectedRefer = Get-AbyssMessage -Name 'docs.refer' -Arguments @{ url = $expectedUrl }
            Assert-True ($_.Exception.Message.Contains($expectedRefer)) 'Expected location docs link'
        }
        Assert-True $threw 'Missing location should throw'
    }

    Test-Case 'Start-AbyssUninstall removes inno links before running uninstaller' {
        $caseRoot = Join-Path $tempRoot 'inno-link'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.Inno\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.Inno'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $linkPath = Join-Path $homeDir 'inno-data'
        $linkPathsToClean += $linkPath
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = '1.0.0'
            abyss   = @{
                link = @($linkPath)
            }
        }

        Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.Inno' -Version '1.0.0' -StatePath $statePath -HomeDir $homeDir
        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Link should exist after install'

        $manifest.abyss['install'] = @{ method = 'inno' }
        $manifest.abyss['uninstall'] = @{ argument = @() }
        $script:innoLinkSeenByUninstaller = $null
        function Uninstall-AbyssInno {
            param($Dir, $Uninstaller, $ArgumentList, $TimeoutSec, $StatePath, [switch]$Purge)
            $script:innoLinkSeenByUninstaller = Test-AbyssSoftLink -Path $linkPath
        }
        Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.Inno' -Version '1.0.0' -Cmd 'uninstall' -StatePath $statePath

        Assert-False $script:innoLinkSeenByUninstaller 'Link should be removed before the Inno uninstaller runs'
        Assert-False (Test-AbyssSoftLink -Path $linkPath) 'Link should remain removed after uninstall'
    }

    Test-Case 'Start-AbyssUninstall removes app links before running uninstaller' {
        $caseRoot = Join-Path $tempRoot 'app-link'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $linkPath = Join-Path $homeDir 'app-data'
        $linkPathsToClean += $linkPath
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = '1.0.0'
            abyss   = @{
                link = @($linkPath)
            }
        }

        Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Version '1.0.0' -StatePath $statePath -HomeDir $homeDir
        Assert-True (Test-AbyssSoftLink -Path $linkPath) 'Link should exist after install'

        $manifest.abyss['install'] = @{ method = 'app' }
        $manifest.abyss['uninstall'] = @{ argument = @() }
        $script:appLinkSeenByUninstaller = $null
        function Uninstall-AbyssApp {
            param($Dir, $Uninstaller, $ArgumentList, $TimeoutSec, $Location, $StatePath, $KnownFolders, [switch]$Purge)
            $script:appLinkSeenByUninstaller = Test-AbyssSoftLink -Path $linkPath
        }
        Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Version '1.0.0' -Cmd 'uninstall' -StatePath $statePath

        Assert-False $script:appLinkSeenByUninstaller 'Link should be removed before the App uninstaller runs'
        Assert-False (Test-AbyssSoftLink -Path $linkPath) 'Link should remain removed after uninstall'
    }

    Test-Case 'Start-AbyssUninstall manual rejects non-empty target and removes empty target' {
        $caseRoot = Join-Path $tempRoot 'manual'
        $dir = Join-Path $caseRoot 'current'
        $appDir = Join-Path $dir 'app'
        [void][System.IO.Directory]::CreateDirectory($appDir)
        $persist = Join-Path $caseRoot 'persist'
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = '1.0.0'
            abyss   = @{ uninstall = @{ manual = $true } }
        }
        [System.IO.File]::WriteAllText((Join-Path $appDir 'file.txt'), 'x')
        $threw = $false
        try {
            Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Cmd 'uninstall' -StatePath $statePath
        }
        catch {
            $threw = $true
            $expectedUrl = Get-AbyssDocUrl -Path 'tips/manual-uninstall'
            $expectedRefer = Get-AbyssMessage -Name 'docs.refer' -Arguments @{ url = $expectedUrl }
            Assert-True ($_.Exception.Message.Contains($expectedRefer)) 'Expected manual uninstall docs link'
        }
        Assert-True $threw 'Non-empty manual target should throw'

        Remove-Item -LiteralPath (Join-Path $appDir 'file.txt') -Force
        Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Cmd 'uninstall' -StatePath $statePath
        Assert-False ([System.IO.Directory]::Exists($appDir)) 'Empty manual target should be removed'
    }

    Test-Case 'Invoke-AbyssInstallRollback removes links but keeps data' {
        $caseRoot = Join-Path $tempRoot 'rollback-link'
        $homeDir = Join-Path $caseRoot 'home'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $linkPath = Join-Path $homeDir 'rb-data'
        $linkPathsToClean += $linkPath
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{ version = '1.0.0'; abyss = @{ link = @($linkPath) } }

        Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Version '1.0.0' -StatePath $statePath -HomeDir $homeDir
        [System.IO.File]::WriteAllText((Join-Path (Join-Path $caseRoot 'persist\@abgox.abyss\rb-data') 'keep.txt'), 'keep')
        Invoke-AbyssInstallRollback -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -StatePath $statePath

        Assert-False (Test-AbyssSoftLink -Path $linkPath) 'Link should be removed by rollback'
        Assert-True ([System.IO.File]::Exists((Join-Path $caseRoot 'persist\@abgox.abyss\rb-data\keep.txt'))) 'Persistent data should be kept'
    }

    Test-Case 'Initialize-AbyssPersistSeeds uses user data, source and extra seeds in order' {
        $caseRoot = Join-Path $tempRoot 'persist-seed'
        $dir = Join-Path $caseRoot 'dir'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $extra = Join-Path $caseRoot 'extra\Vendor.App'
        $homeDir = Join-Path $caseRoot 'home'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $dir 'app'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $extra 'AppData\Roaming\VendorApp'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $extra 'config'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $extra 'only-extra'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $homeDir 'AppData\Roaming\VendorApp'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $homeDir 'AppData\LocalLow\VendorApp'))

        [System.IO.File]::WriteAllText((Join-Path $dir 'app\data.txt'), 'source-data')
        [System.IO.File]::WriteAllText((Join-Path $extra 'AppData\Roaming\VendorApp\data.txt'), 'extra-data')
        [System.IO.File]::WriteAllText((Join-Path $homeDir 'AppData\Roaming\VendorApp\data.txt'), 'user-data')
        [System.IO.File]::WriteAllText((Join-Path $homeDir 'AppData\LocalLow\VendorApp\data.txt'), 'user-data-low')
        [System.IO.File]::WriteAllText((Join-Path $dir 'app\config'), 'source-config')
        [System.IO.File]::WriteAllText((Join-Path $extra 'config\config'), 'extra-config')
        [System.IO.File]::WriteAllText((Join-Path $extra 'only-extra\seed.txt'), 'extra-only')

        $manifest = @{
            version = '1.0.0'
            persist = @(
                @('app\data.txt', 'AppData\Roaming\VendorApp'),
                @('app\missing', 'AppData\LocalLow\VendorApp'),
                @('app\config', 'config'),
                @('app\missing', 'only-extra')
            )
        }
        Initialize-AbyssPersistSeeds -Manifest $manifest -Dir $dir -PersistDir $persist -ExtraDir $extra -HomeDir $homeDir

        Assert-Equal 'user-data' ([System.IO.File]::ReadAllText((Join-Path $persist 'AppData\Roaming\VendorApp\data.txt')))
        Assert-Equal 'user-data-low' ([System.IO.File]::ReadAllText((Join-Path $persist 'AppData\LocalLow\VendorApp\data.txt')))
        Assert-Equal 'source-config' ([System.IO.File]::ReadAllText((Join-Path $persist 'config')))
        Assert-Equal 'extra-only' ([System.IO.File]::ReadAllText((Join-Path $persist 'only-extra\seed.txt')))
    }

    Test-Case 'Initialize-AbyssPersistSeeds preserves a single persist pair and prefers source over extra' {
        $caseRoot = Join-Path $tempRoot 'persist-single-pair'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $extra = Join-Path $caseRoot 'extra\Vendor.App'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $dir 'app'))
        [void][System.IO.Directory]::CreateDirectory($extra)
        [System.IO.File]::WriteAllText((Join-Path $dir 'app\settings.ini'), 'from-app')
        [System.IO.File]::WriteAllText((Join-Path $extra 'settings.ini'), 'from-extra')
        $manifest = '{"persist":[["app\\settings.ini","settings.ini"]]}' | ConvertFrom-Json

        Initialize-AbyssPersistSeeds -Manifest $manifest -Dir $dir -PersistDir $persist -ExtraDir $extra

        Assert-Equal 'from-app' ([System.IO.File]::ReadAllText((Join-Path $persist 'settings.ini')))
        Assert-False (Test-AbyssPath -Path (Join-Path $persist 'app\settings.ini')) 'Single persist pair must not be split into two string entries'
    }

    Test-Case 'Initialize-AbyssPersistSeeds uses extra seed for a single persist pair when source is missing' {
        $caseRoot = Join-Path $tempRoot 'persist-single-pair-extra'
        $dir = Join-Path $caseRoot 'apps\Vendor.App\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.App'
        $extra = Join-Path $caseRoot 'extra\Vendor.App'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [void][System.IO.Directory]::CreateDirectory($extra)
        [System.IO.File]::WriteAllText((Join-Path $extra 'settings.ini'), 'from-extra')
        $manifest = '{"persist":[["app\\settings.ini","settings.ini"]]}' | ConvertFrom-Json

        Initialize-AbyssPersistSeeds -Manifest $manifest -Dir $dir -PersistDir $persist -ExtraDir $extra

        Assert-Equal 'from-extra' ([System.IO.File]::ReadAllText((Join-Path $persist 'settings.ini')))
        Assert-False (Test-AbyssPath -Path (Join-Path $persist 'app\settings.ini')) 'Single persist pair must not be split into two string entries'
    }

    Test-Case 'Start-AbyssUninstall rejects update when update.deny is true' {
        $caseRoot = Join-Path $tempRoot 'deny'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $manifest = @{
            version = '1.0.0'
            abyss   = @{ update = @{ deny = $true } }
        }
        $threw = $false
        try {
            Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir (Join-Path $caseRoot 'persist') -App 'Vendor.App' -Cmd 'update'
        }
        catch {
            $threw = $true
            $expectedMessage = Get-AbyssMessage -Name 'update.denied' -Arguments @{ app = 'Vendor.App' }
            $expectedUrl = Get-AbyssDocUrl -Path 'tips/update-denied'
            $expectedRefer = Get-AbyssMessage -Name 'docs.refer' -Arguments @{ url = $expectedUrl }
            Assert-True ($_.Exception.Message.Contains($expectedMessage)) 'Expected deny update message'
            Assert-True ($_.Exception.Message.Contains($expectedRefer)) 'Expected update denied docs link'
        }
        Assert-True $threw 'Update deny should throw'
    }

    Test-Case 'Start-AbyssUninstall prefers the uninstaller path recorded in state' {
        $caseRoot = Join-Path $tempRoot 'uninstaller-state'
        $dir = Join-Path $caseRoot 'current'
        $persist = Join-Path $caseRoot 'persist'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $statePath = Get-AbyssStatePath -Dir $dir
        $uninstaller = Join-Path $caseRoot 'stored-uninstaller.exe'
        Copy-Item -LiteralPath $env:ComSpec -Destination $uninstaller -Force
        $marker = Join-Path $caseRoot 'marker.txt'
        Set-AbyssInstallState -StatePath $statePath -Values @{
            method      = 'app'
            uninstaller = $uninstaller
        }
        $manifest = @{
            version = '1.0.0'
            abyss   = @{
                install   = @{ method = 'app' }
                uninstall = @{
                    uninstaller = 'missing-*.exe'
                    argument    = @('/c', "echo ok > `"$marker`"")
                }
            }
        }
        Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.App' -Cmd 'uninstall' -StatePath $statePath
        Assert-True ([System.IO.File]::Exists($marker)) 'Stored uninstaller from state should be executed'
    }

    Test-Case 'Start-AbyssUninstall stops services on update and removes them on uninstall' {
        $caseRoot = Join-Path $tempRoot 'services'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version = '1.0.0'
            abyss   = @{
                service = @('VendorService', 'VendorHelper')
            }
        }
        $script:serviceCalls = @()
        function Stop-AbyssService {
            param([string]$Name)
            $script:serviceCalls += "stop:$Name"
        }
        function Remove-AbyssService {
            param([string]$Name)
            $script:serviceCalls += "remove:$Name"
        }
        try {
            Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir (Join-Path $caseRoot 'persist') -App 'Vendor.App' -Cmd 'update' -StatePath $statePath -UninstallActionLevel '123'
            Assert-Equal 'stop:VendorService,stop:VendorHelper' ($script:serviceCalls -join ',')

            $script:serviceCalls = @()
            Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir (Join-Path $caseRoot 'persist') -App 'Vendor.App' -Cmd 'uninstall' -StatePath $statePath -UninstallActionLevel '123'
            Assert-Equal 'stop:VendorService,stop:VendorHelper,remove:VendorService,remove:VendorHelper' ($script:serviceCalls -join ',')

            $script:serviceCalls = @()
            Start-AbyssUninstall -Manifest $manifest -Dir $dir -PersistDir (Join-Path $caseRoot 'persist') -App 'Vendor.App' -Cmd 'uninstall' -StatePath $statePath -UninstallActionLevel '23'
            Assert-Equal 0 @($script:serviceCalls).Count
        }
        finally {
            Remove-Item Function:\Stop-AbyssService -ErrorAction SilentlyContinue
            Remove-Item Function:\Remove-AbyssService -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'Complete-AbyssUninstall removes cleanup paths only when action level includes 3 or purge' {
        $caseRoot = Join-Path $tempRoot 'cleanup'
        $tempPath = Join-Path $caseRoot 'tempdata'
        [void][System.IO.Directory]::CreateDirectory($tempPath)
        [System.IO.File]::WriteAllText((Join-Path $tempPath 'log.txt'), 'x')
        $manifest = @{
            version = '1.0.0'
            abyss   = @{ uninstall = @{ cleanup = $tempPath } }
        }
        Complete-AbyssUninstall -Manifest $manifest -PersistDir (Join-Path $caseRoot 'persist') -Cmd 'uninstall' -UninstallActionLevel '12'
        Assert-True (Test-AbyssPath -Path $tempPath) 'Cleanup should not run without 3'

        Complete-AbyssUninstall -Manifest $manifest -PersistDir (Join-Path $caseRoot 'persist') -Cmd 'uninstall' -UninstallActionLevel '123'
        Assert-False (Test-AbyssPath -Path $tempPath) 'Cleanup should run with action level 3'
    }

    Test-Case 'Complete-AbyssUninstall skips cleanup during update' {
        $caseRoot = Join-Path $tempRoot 'cleanup-update'
        $tempPath = Join-Path $caseRoot 'tempdata'
        [void][System.IO.Directory]::CreateDirectory($tempPath)
        [System.IO.File]::WriteAllText((Join-Path $tempPath 'log.txt'), 'x')
        $manifest = @{
            version = '1.0.0'
            abyss   = @{ uninstall = @{ cleanup = $tempPath } }
        }
        Complete-AbyssUninstall -Manifest $manifest -PersistDir (Join-Path $caseRoot 'persist') -Cmd 'update' -UninstallActionLevel '123'
        Assert-True (Test-AbyssPath -Path $tempPath) 'Cleanup must be skipped during update even with action level 3'

        Complete-AbyssUninstall -Manifest $manifest -PersistDir (Join-Path $caseRoot 'persist') -Cmd 'update' -UninstallActionLevel '123' -Purge:$true
        Assert-True (Test-AbyssPath -Path $tempPath) 'Cleanup must also be skipped during update with purge'
    }

    Test-Case 'Complete-AbyssUninstall preserves cleanup path used by another installed app link even with purge' {
        $caseRoot = Join-Path $tempRoot 'cleanup-link-ref'
        $root = Join-Path $caseRoot 'root'
        $tempPath = Join-Path $caseRoot 'tempdata'
        [void][System.IO.Directory]::CreateDirectory($tempPath)
        [System.IO.File]::WriteAllText((Join-Path $tempPath 'log.txt'), 'x')

        $otherStatePath = Join-Path $root 'apps\Vendor.Other\current\@abgox.abyss.json'
        Write-AbyssJsonFile -Path $otherStatePath -Object @{
            version = 2
            links   = @{
                files       = @()
                directories = @(@{ path = $tempPath; target = (Join-Path $root 'persist\@abgox.abyss\tempdata') })
            }
        }

        $manifest = @{
            version = '1.0.0'
            abyss   = @{ uninstall = @{ cleanup = $tempPath } }
        }
        $selfDir = Join-Path $root 'apps\Vendor.App\current'
        Complete-AbyssUninstall -Manifest $manifest -PersistDir (Join-Path $root 'persist\Vendor.App') -Cmd 'uninstall' -UninstallActionLevel '123' -SearchRoots @($root) -Dir $selfDir
        Assert-True (Test-AbyssPath -Path $tempPath) 'Cleanup must not remove path referenced by another app link'

        Complete-AbyssUninstall -Manifest $manifest -PersistDir (Join-Path $root 'persist\Vendor.App') -Cmd 'uninstall' -UninstallActionLevel '123' -SearchRoots @($root) -Dir $selfDir -Purge:$true
        Assert-True (Test-AbyssPath -Path $tempPath) 'Purge must also preserve path referenced by another app link'
    }

    Test-Case 'Complete-AbyssUninstall preserves cleanup path declared by another installed app cleanup' {
        $caseRoot = Join-Path $tempRoot 'cleanup-declared-ref'
        $root = Join-Path $caseRoot 'root'
        $tempPath = Join-Path $caseRoot 'tempdata'
        [void][System.IO.Directory]::CreateDirectory($tempPath)
        [System.IO.File]::WriteAllText((Join-Path $tempPath 'log.txt'), 'x')

        $otherManifestPath = Join-Path $root 'apps\Vendor.Other\current\scoop-manifest.json'
        Write-AbyssJsonFile -Path $otherManifestPath -Object @{
            version = '1.0.0'
            abyss   = @{
                uninstall = @{
                    cleanup = @($tempPath)
                }
            }
        }

        $manifest = @{
            version = '1.0.0'
            abyss   = @{ uninstall = @{ cleanup = $tempPath } }
        }
        $selfDir = Join-Path $root 'apps\Vendor.App\current'
        Complete-AbyssUninstall -Manifest $manifest -PersistDir (Join-Path $root 'persist\Vendor.App') -Cmd 'uninstall' -UninstallActionLevel '123' -SearchRoots @($root) -Dir $selfDir
        Assert-True (Test-AbyssPath -Path $tempPath) 'Cleanup must not remove path declared by another app cleanup'

        Complete-AbyssUninstall -Manifest $manifest -PersistDir (Join-Path $root 'persist\Vendor.App') -Cmd 'uninstall' -UninstallActionLevel '123'
        Assert-False (Test-AbyssPath -Path $tempPath) 'Cleanup should run when no other app references the path'
    }

    Test-Case 'Start-AbyssInstall moves single ps1 into extract_to directory' {
        $caseRoot = Join-Path $tempRoot 'extract-ps1'
        $dir = Join-Path $caseRoot 'apps\Vendor.Ps1\current'
        $persist = Join-Path $caseRoot 'persist\Vendor.Ps1'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'tool.ps1'), 'Write-Host ok')
        $statePath = Get-AbyssStatePath -Dir $dir
        $manifest = @{
            version    = '1.0.0'
            extract_to = 'app'
        }

        Start-AbyssInstall -Manifest $manifest -Dir $dir -PersistDir $persist -App 'Vendor.Ps1' -Version '1.0.0' -Fname @('tool.ps1') -StatePath $statePath

        Assert-True ([System.IO.File]::Exists((Join-Path $dir 'app\tool.ps1'))) 'Single ps1 should be moved into app'
        Assert-False ([System.IO.File]::Exists((Join-Path $dir 'tool.ps1'))) 'Single ps1 source should no longer exist'
    }

    Test-Case 'Move-AbyssSingleFileExtractTargets moves exe only when no installer is declared' {
        $caseRoot = Join-Path $tempRoot 'extract-exe'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'cli.exe'), 'cli')
        [System.IO.File]::WriteAllText((Join-Path $dir 'setup.exe'), 'setup')

        $manifest = @{
            version    = '1.0.0'
            extract_to = 'app'
        }
        Move-AbyssSingleFileExtractTargets -Manifest $manifest -Dir $dir -Fname @('cli.exe')
        Assert-True ([System.IO.File]::Exists((Join-Path $dir 'app\cli.exe'))) 'Single exe should move without abyss.install'

        $manifestWithInstall = @{
            version    = '1.0.0'
            extract_to = 'app'
            abyss      = @{ install = @{ method = 'app' } }
        }
        Move-AbyssSingleFileExtractTargets -Manifest $manifestWithInstall -Dir $dir -Fname @('setup.exe')
        Assert-True ([System.IO.File]::Exists((Join-Path $dir 'setup.exe'))) 'Installer exe should remain in app root'
        Assert-False ([System.IO.File]::Exists((Join-Path $dir 'app\setup.exe'))) 'Installer exe should not be moved into app'
    }

    Test-Case 'Move-AbyssSingleFileExtractTargets maps extract_to arrays per file' {
        $caseRoot = Join-Path $tempRoot 'extract-array'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'a.ps1'), 'a')
        [System.IO.File]::WriteAllText((Join-Path $dir 'b.bat'), 'b')
        $manifest = @{
            version    = '1.0.0'
            extract_to = @('app\scripts', 'app\bin')
        }

        Move-AbyssSingleFileExtractTargets -Manifest $manifest -Dir $dir -Fname @('a.ps1', 'b.bat')

        Assert-True ([System.IO.File]::Exists((Join-Path $dir 'app\scripts\a.ps1'))) 'First file should use first extract_to'
        Assert-True ([System.IO.File]::Exists((Join-Path $dir 'app\bin\b.bat'))) 'Second file should use second extract_to'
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
