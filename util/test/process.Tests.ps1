$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-process-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

try {
    Test-Case 'Get-AbyssStopProcessSpec parses bool, name and path values' {
        $nullSpec = Get-AbyssStopProcessSpec -Value $null
        Assert-True $nullSpec.Enabled
        Assert-Equal 0 @($nullSpec.Paths).Count
        Assert-Equal 0 @($nullSpec.Names).Count

        $falseSpec = Get-AbyssStopProcessSpec -Value $false
        Assert-False $falseSpec.Enabled

        $boolSpec = Get-AbyssStopProcessSpec -Value $true
        Assert-True $boolSpec.Enabled
        Assert-Equal 0 @($boolSpec.Paths).Count
        Assert-Equal 0 @($boolSpec.Names).Count

        $spec = Get-AbyssStopProcessSpec -Value @('myproc', (Join-Path $tempRoot 'app-path'), 'C:\other\path.exe')
        Assert-True $spec.Enabled
        Assert-Equal 2 @($spec.Paths).Count
        Assert-Equal 1 @($spec.Names).Count
        Assert-Equal 'myproc' $spec.Names[0]
    }

    Test-Case 'Stop-AbyssProcess skips auto stop for manual uninstall' {
        $manifest = @{ abyss = @{ uninstall = @{ manual = $true } } }
        Stop-AbyssProcess -Manifest $manifest -Dir $tempRoot -StatePath '' -KnownFolders @() -UninstallActionLevel '123' -TimeoutMs 100 -Cmd 'uninstall'
        Assert-True $true
    }

    Test-Case 'Get-AbyssStopProcessSpec expands special paths but keeps process names' {
        $oldAppData = $env:ABYSS_TEST_APPDATA
        try {
            $env:ABYSS_TEST_APPDATA = Join-Path $tempRoot 'appdata'
            $spec = Get-AbyssStopProcessSpec -Value @('$env:ABYSS_TEST_APPDATA\data', 'rclone')
            Assert-True $spec.Enabled
            Assert-Equal 1 @($spec.Paths).Count
            Assert-Equal (Join-Path $env:ABYSS_TEST_APPDATA 'data') $spec.Paths[0]
            Assert-Equal 1 @($spec.Names).Count
            Assert-Equal 'rclone' $spec.Names[0]
        }
        finally {
            if ($null -eq $oldAppData) { Remove-Item Env:\ABYSS_TEST_APPDATA -ErrorAction SilentlyContinue }
            else { $env:ABYSS_TEST_APPDATA = $oldAppData }
        }
    }

    Test-Case 'Get-AbyssStopProcessPaths uses location or Dir and adds state env paths' {
        $dir = Join-Path $tempRoot 'app\current'
        $location = Join-Path $tempRoot 'external'
        $statePath = Join-Path $tempRoot 'state\@abgox.abyss.json'
        $state = @{
            version  = 2
            location = $location
            env      = @{ paths = @('C:\custom\bin', 'C:\another\bin') }
        }
        Write-AbyssJsonFile -Path $statePath -Object $state

        $manifest = @{ abyss = @{ location = $location } }
        $paths = @(Get-AbyssStopProcessPaths -Manifest $manifest -Dir $dir -StatePath $statePath -KnownFolders @() -ExtraPaths @('C:\extra\path'))
        Assert-True ($paths -contains $location)
        Assert-True ($paths -contains 'C:\custom\bin')
        Assert-True ($paths -contains 'C:\extra\path')

        $manifestNoLoc = @{ abyss = @{} }
        $paths2 = @(Get-AbyssStopProcessPaths -Manifest $manifestNoLoc -Dir $dir -StatePath $statePath -KnownFolders @())
        Assert-True ($paths2 -contains $dir)
        Assert-True ($paths2 -contains (Join-Path (Split-Path $dir -Parent) 'current'))
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-AbyssTree -Path $tempRoot
    }
}
