$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-update-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

try {
    Test-Case 'Set-AbyssInstallInfoHold sets hold and preserves timestamp' {
        $infoPath = Join-Path $tempRoot 'scoop-install.json'
        Write-AbyssJsonFile -Path $infoPath -Object @{ architecture = '64bit'; bucket = 'margin' }
        $stamp = [datetime]::SpecifyKind([datetime]'2024-03-01T12:00:00', [System.DateTimeKind]::Utc)
        (Get-Item -LiteralPath $infoPath).LastWriteTimeUtc = $stamp

        Set-AbyssInstallInfoHold -Path $infoPath

        $data = Read-AbyssJsonFile -Path $infoPath
        Assert-Equal $true $data['hold']
        Assert-Equal '64bit' $data['architecture']
        Assert-Equal $stamp (Get-Item -LiteralPath $infoPath).LastWriteTimeUtc
    }

    Test-Case 'Wait-AbyssInstallInfoHold waits for install info and sets hold' {
        $dir = Join-Path $tempRoot 'appdir'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $infoPath = Join-Path $dir 'scoop-install.json'
        Write-AbyssJsonFile -Path $infoPath -Object @{ architecture = '64bit' }
        $result = Wait-AbyssInstallInfoHold -Dir $dir -TimeoutMs 1000 -IntervalMs 50
        Assert-True $result
        $data = Read-AbyssJsonFile -Path $infoPath
        Assert-Equal $true $data['hold']
    }

    Test-Case 'Wait-AbyssInstallInfoHold returns false after timeout without install info' {
        $dir = Join-Path $tempRoot 'empty'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $result = Wait-AbyssInstallInfoHold -Dir $dir -TimeoutMs 200 -IntervalMs 50
        Assert-False $result
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-AbyssTree -Path $tempRoot
    }
}
