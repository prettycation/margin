$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-test-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)
$statePath = Join-Path $tempRoot '@abgox.abyss.json'

try {
    Test-Case 'Read-AbyssState returns null when file does not exist' {
        Assert-Null (Read-AbyssState -Path $statePath)
    }

    Test-Case 'Update-AbyssState creates state with version 2 and section' {
        Update-AbyssState -Path $statePath -Update {
            param($s)
            $s['install'] = @{ method = 'app' }
        } | Out-Null

        $state = Read-AbyssState -Path $statePath
        Assert-Equal 2 $state['version']
        Assert-Equal 'app' $state['install']['method']
    }

    Test-Case 'Update-AbyssState merges sections and preserves unknown fields' {
        Update-AbyssState -Path $statePath -Update {
            param($s)
            $s['links'] = @{ directories = @('C:\\a') }
            $s['custom_unknown'] = 'keep-me'
        } | Out-Null

        Update-AbyssState -Path $statePath -Update {
            param($s)
            $s['location'] = '$env:PROGRAMFILES\\Git'
        } | Out-Null

        $state = Read-AbyssState -Path $statePath
        Assert-Equal 2 $state['version']
        Assert-Equal 'app' $state['install']['method']
        Assert-Equal 'C:\\a' $state['links']['directories'][0]
        Assert-Equal 'keep-me' $state['custom_unknown']
        Assert-Equal '$env:PROGRAMFILES\\Git' $state['location']
    }

    Test-Case 'State file is UTF-8 without BOM' {
        $bytes = [System.IO.File]::ReadAllBytes($statePath)
        Assert-False ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) 'File must not contain BOM'
    }

    Test-Case 'Array values are preserved on read/write' {
        Update-AbyssState -Path $statePath -Update {
            param($s)
            $s['env'] = @{ paths = @('C:\\one\\bin', 'C:\\two\\bin') }
        } | Out-Null

        $state = Read-AbyssState -Path $statePath
        Assert-Equal 2 $state['env']['paths'].Count
        Assert-Equal 'C:\\one\\bin' $state['env']['paths'][0]
        Assert-Equal 'C:\\two\\bin' $state['env']['paths'][1]
    }

    Test-Case 'Single-element arrays are preserved on read/write' {
        Update-AbyssState -Path $statePath -Update {
            param($s)
            $s['single'] = @{ items = @('only-one') }
        } | Out-Null

        $state = Read-AbyssState -Path $statePath
        Assert-True ($state['single']['items'] -is [array]) 'Single item must remain an array'
        Assert-Equal 1 $state['single']['items'].Count
        Assert-Equal 'only-one' $state['single']['items'][0]
    }

    Test-Case 'Get-AbyssStateSection / Set-AbyssStateSection work' {
        Set-AbyssStateSection -Path $statePath -Name 'font' -Value @{ families = @('Test') } | Out-Null
        $font = Get-AbyssStateSection -Path $statePath -Name 'font'
        Assert-Equal 'Test' $font['families'][0]
        Assert-Null (Get-AbyssStateSection -Path $statePath -Name 'missing')
    }

    Test-Case 'No temporary files remain after writes' {
        $tempFiles = @(Get-ChildItem -LiteralPath $tempRoot -Filter '*.tmp.*' -Force -ErrorAction SilentlyContinue)
        Assert-Equal 0 $tempFiles.Count
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}
