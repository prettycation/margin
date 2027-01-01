function Set-AbyssInstallInfoHold {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )
    if (![System.IO.File]::Exists($Path)) {
        throw (Get-AbyssMessage -Name 'installInfo.notFound' -Arguments @{ path = $Path })
    }
    $item = Get-Item -LiteralPath $Path -Force
    $stamp = $item.LastWriteTimeUtc
    $data = Read-AbyssJsonFile -Path $Path
    if ($null -eq $data) {
        throw (Get-AbyssMessage -Name 'installInfo.empty' -Arguments @{ path = $Path })
    }
    $data['hold'] = $true
    Write-AbyssJsonFile -Path $Path -Object $data
    (Get-Item -LiteralPath $Path -Force).LastWriteTimeUtc = $stamp
}

function Wait-AbyssInstallInfoHold {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [int]$TimeoutMs = 300000,
        [int]$IntervalMs = 100
    )
    $deadline = [DateTime]::UtcNow.AddMilliseconds($TimeoutMs)
    while ([DateTime]::UtcNow -lt $deadline) {
        $candidate = [System.IO.Path]::Combine($Dir, 'scoop-install.json')
        if ([System.IO.File]::Exists($candidate)) {
            try {
                Set-AbyssInstallInfoHold -Path $candidate
                return $true
            }
            catch {
                Start-Sleep -Milliseconds $IntervalMs
            }
        }
        else {
            Start-Sleep -Milliseconds $IntervalMs
        }
    }
    return $false
}

function Start-AbyssHoldJob {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir
    )
    $scriptBlock = {
        param($TargetDir)
        $deadline = [DateTime]::UtcNow.AddSeconds(300)
        $candidate = $null
        while ([DateTime]::UtcNow -lt $deadline) {
            $p = [System.IO.Path]::Combine($TargetDir, 'scoop-install.json')
            if ([System.IO.File]::Exists($p)) { $candidate = $p; break }
            Start-Sleep -Milliseconds 100
        }
        if (!$candidate) { return }

        for ($i = 0; $i -lt 5; $i++) {
            try {
                $item = Get-Item -LiteralPath $candidate -Force
                $stamp = $item.LastWriteTimeUtc
                $data = [System.IO.File]::ReadAllText($candidate, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
                if ($data.PSObject.Properties['hold']) {
                    $data.hold = $true
                }
                else {
                    $data | Add-Member -NotePropertyName hold -NotePropertyValue $true
                }
                $json = $data | ConvertTo-Json -Depth 20
                [System.IO.File]::WriteAllText($candidate, $json, [System.Text.UTF8Encoding]::new($false))
                (Get-Item -LiteralPath $candidate -Force).LastWriteTimeUtc = $stamp
                return
            }
            catch {
                Start-Sleep -Milliseconds 100
            }
        }
    }
    Start-Job -ScriptBlock $scriptBlock -ArgumentList $Dir | Out-Null
}
