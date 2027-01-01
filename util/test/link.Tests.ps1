$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-link-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

try {
    Test-Case 'Get-Abyss shared root and metadata paths' {
        $persistApp = Join-Path $tempRoot 'persist\Vendor.App'
        $shared = Get-AbyssSharedPersistRoot -PersistDir $persistApp
        Assert-Equal (Join-Path $tempRoot 'persist\@abgox.abyss') $shared

        $metaDir = Get-AbyssLinkMetadataRoot -PersistDir $persistApp
        Assert-Equal (Join-Path $tempRoot 'persist\@abgox.abyss.targets') $metaDir

        $metaPath = Get-AbyssLinkMetadataPath -PersistDir $persistApp -App 'Vendor.App'
        Assert-Equal (Join-Path $metaDir 'Vendor.App.json') $metaPath
    }

    Test-Case 'Resolve-AbyssLinkPath maps env path under HOME to shared root' {
        $dir = Join-Path $tempRoot 'apps\Vendor.App\current'
        $persist = Join-Path $tempRoot 'persist\Vendor.App'
        $extra = Join-Path $tempRoot 'extra\Vendor.App'
        $linkPath = '$HOME\.abyss-test-dir'
        $result = Resolve-AbyssLinkPath -LinkPath $linkPath -Dir $dir -PersistDir $persist -ExtraDir $extra

        Assert-Equal (Join-Path $HOME '.abyss-test-dir') $result.Path
        Assert-Equal '.abyss-test-dir' $result.Relative
        Assert-Equal (Join-Path $tempRoot 'persist\@abgox.abyss\.abyss-test-dir') $result.Target
        Assert-Equal $false $result.IsPrivate
        Assert-Equal (Join-Path $extra '.abyss-test-dir') $result.ExtraPath
    }

    Test-Case 'Resolve-AbyssLinkPath maps APPDATA path to AppData relative path' {
        $dir = Join-Path $tempRoot 'apps\Vendor.App\current'
        $persist = Join-Path $tempRoot 'persist\Vendor.App'
        $result = Resolve-AbyssLinkPath -LinkPath '$env:APPDATA\AbyssTest\Data' -Dir $dir -PersistDir $persist

        Assert-Equal 'AppData\Roaming\AbyssTest\Data' $result.Relative
        Assert-Equal (Join-Path $tempRoot 'persist\@abgox.abyss\AppData\Roaming\AbyssTest\Data') $result.Target
        Assert-Equal $false $result.IsPrivate
    }

    Test-Case 'Resolve-AbyssLinkPath maps path inside Dir to private persist dir' {
        $dir = Join-Path $tempRoot 'apps\Vendor.App\current'
        $persist = Join-Path $tempRoot 'persist\Vendor.App'
        $linkPath = Join-Path $dir 'app\config.ini'
        $result = Resolve-AbyssLinkPath -LinkPath $linkPath -Dir $dir -PersistDir $persist

        Assert-Equal 'config.ini' $result.Relative
        Assert-Equal (Join-Path $persist 'config.ini') $result.Target
        Assert-Equal $true $result.IsPrivate
    }

    Test-Case 'Get-AbyssLinkType detects file and directory from source and extra' {
        $dirPath = Join-Path $tempRoot 'type-dir'
        [void][System.IO.Directory]::CreateDirectory($dirPath)
        $filePath = Join-Path $tempRoot 'type-file.txt'
        [System.IO.File]::WriteAllText($filePath, 'x')
        $extraFile = Join-Path $tempRoot 'extra-file'
        [System.IO.File]::WriteAllText($extraFile, 'x')

        Assert-Equal 'directory' (Get-AbyssLinkType -Path $dirPath)
        Assert-Equal 'file' (Get-AbyssLinkType -Path $filePath)
        Assert-Equal 'file' (Get-AbyssLinkType -Path (Join-Path $tempRoot 'missing') -ExtraPath $extraFile)
        Assert-Equal 'directory' (Get-AbyssLinkType -Path (Join-Path $tempRoot 'missing'))
    }

    Test-Case 'Merge-AbyssLinkMetadata merges entries, preserves history and updates display fields' {
        $metaPath = Join-Path $tempRoot 'meta\Vendor.App.json'
        $entries = @(
            @{ path = '$HOME\.a'; resolved = (Join-Path $HOME '.a'); target = '.a' }
            @{ path = '$env:APPDATA\X'; resolved = (Join-Path $env:APPDATA 'X'); target = 'AppData\Roaming\X' }
        )
        $meta = Merge-AbyssLinkMetadata -Path $metaPath -App 'Vendor.App' -Entries $entries | Out-Null
        $read = Read-AbyssLinkMetadata -Path $metaPath
        Assert-Equal 'Vendor.App' $read['app']
        Assert-Equal 2 $read['targets'].Count

        $newEntries = @(
            @{ path = '$HOME\.a-new'; resolved = (Join-Path $HOME '.a'); target = '.a' }
            @{ path = '$HOME\.b'; resolved = (Join-Path $HOME '.b'); target = '.b' }
        )
        Merge-AbyssLinkMetadata -Path $metaPath -App 'Vendor.App' -Entries $newEntries | Out-Null
        $read2 = Read-AbyssLinkMetadata -Path $metaPath
        Assert-Equal 3 $read2['targets'].Count
        $entryA = @($read2['targets'] | Where-Object { $_['target'] -eq '.a' })[0]
        Assert-Equal '$HOME\.a-new' $entryA['path']
        Assert-Equal (Join-Path $HOME '.a') $entryA['resolved']
    }

    Test-Case 'Get-AbyssAppStateFilePath prefers current when present' {
        $caseRoot = Join-Path $tempRoot 'state-current'
        $appDir = Join-Path $caseRoot 'apps\Vendor.App'
        $currentState = Join-Path $appDir 'current\@abgox.abyss.json'
        Write-AbyssJsonFile -Path $currentState -Object @{ version = 2 }
        $oldState = Join-Path $appDir '1.0.0\@abgox.abyss.json'
        Write-AbyssJsonFile -Path $oldState -Object @{ version = 2 }
        Assert-Equal $currentState (Get-AbyssAppStateFilePath -AppDir $appDir)
    }

    Test-Case 'Get-AbyssAppStateFilePath falls back to newest install record without current' {
        $caseRoot = Join-Path $tempRoot 'state-nojunction'
        $appDir = Join-Path $caseRoot 'apps\Vendor.App'
        $v1 = Join-Path $appDir '1.0.0'
        $v2 = Join-Path $appDir '2.0.0'
        [void][System.IO.Directory]::CreateDirectory($v1)
        [void][System.IO.Directory]::CreateDirectory($v2)
        $state1 = Join-Path $v1 '@abgox.abyss.json'
        $state2 = Join-Path $v2 '@abgox.abyss.json'
        $record1 = Join-Path $v1 'scoop-install.json'
        $record2 = Join-Path $v2 'scoop-install.json'
        Write-AbyssJsonFile -Path $state1 -Object @{ version = 2 }
        Write-AbyssJsonFile -Path $state2 -Object @{ version = 2 }
        Write-AbyssJsonFile -Path $record1 -Object @{ architecture = '64bit' }
        Write-AbyssJsonFile -Path $record2 -Object @{ architecture = '64bit' }

        (Get-Item -LiteralPath $record1).LastWriteTimeUtc = [datetime]'2024-01-01T00:00:00Z'
        (Get-Item -LiteralPath $record2).LastWriteTimeUtc = [datetime]'2024-06-01T00:00:00Z'
        (Get-Item -LiteralPath $state1).LastWriteTimeUtc = [datetime]'2025-01-01T00:00:00Z'
        (Get-Item -LiteralPath $state2).LastWriteTimeUtc = [datetime]'2024-01-01T00:00:00Z'

        Assert-Equal $state2 (Get-AbyssAppStateFilePath -AppDir $appDir)
    }

    Test-Case 'Read-AbyssLinkMetadata returns null for missing file' {
        Assert-Null (Read-AbyssLinkMetadata -Path (Join-Path $tempRoot 'missing.json'))
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
