$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-scoop-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

try {
    Test-Case 'show_notes selects notes by UI culture and falls back to unmarked notes' {
        function global:substitute($entity, [hashtable]$params) {
            if ($entity -is [string]) {
                $result = $entity
                foreach ($key in $params.Keys) { $result = $result.Replace($key, $params[$key]) }
                return $result
            }
            return $entity
        }
        $dir = Join-Path $tempRoot 'app-localized'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $notes = @(
            '<!-- abyss:zh -->',
            'Chinese line 1',
            '<!-- abyss:en -->',
            'English line 1',
            'English line 2'
        )
        $manifest = [pscustomobject]@{
            notes   = $notes
            version = '1.0.0'
        }
        $expected = if ($PSUICulture -like 'zh*') { 'Chinese line 1' } else { 'English line 1' }
        $unexpected = if ($PSUICulture -like 'zh*') { 'English line 1' } else { 'Chinese line 1' }
        $text = (& show_notes $manifest $dir $dir (Join-Path $tempRoot 'persist') | Out-String)
        Assert-True ($text -match [regex]::Escape($expected)) "Expected localized note: $expected"
        Assert-False ($text -match [regex]::Escape($unexpected)) "Unexpected note from another language: $unexpected"

        $fallbackManifest = [pscustomobject]@{
            notes   = @('Default note line')
            version = '1.0.0'
        }
        $fallbackText = (& show_notes $fallbackManifest $dir $dir (Join-Path $tempRoot 'persist') | Out-String)
        Assert-True ($fallbackText -match 'Default note line') 'Expected unmarked notes fallback'
    }

    Test-Case 'show_notes outputs notes, commands and font names from state' {
        function global:substitute($entity, [hashtable]$params) {
            if ($entity -is [string]) {
                $result = $entity
                foreach ($key in $params.Keys) { $result = $result.Replace($key, $params[$key]) }
                return $result
            }
            return $entity
        }
        $dir = Join-Path $tempRoot 'app'
        [void][System.IO.Directory]::CreateDirectory($dir)
        Write-AbyssJsonFile -Path (Join-Path $dir '@abgox.abyss.json') -Object @{
            version = 2
            font    = @{ type = 'ttf'; names = @('Abyss Test Font') }
        }
        $manifest = [pscustomobject]@{
            notes   = @('<!-- abyss:zh -->', 'Chinese note', '<!-- abyss:en -->', 'English note')
            version = '1.0.0'
            bin     = 'app\mytool.exe'
            abyss   = [pscustomobject]@{
                command = 'mycmd'
            }
        }
        $oldCulture = $PSUICulture
        $output = & show_notes $manifest $dir $dir (Join-Path $tempRoot 'persist')
        $text = ($output -join "`n")
        Assert-True ($text.Contains((Get-AbyssMessage -Name 'section.notes'))) 'Expected Notes section'
        Assert-True ($text -match 'note') 'Expected localized note'
        Assert-True ($text.Contains((Get-AbyssMessage -Name 'section.commands'))) 'Expected Commands section'
        Assert-True ($text -match 'mycmd') 'Expected command name'
        Assert-True ($text -match 'mytool') 'Expected bin command name'
        Assert-False ($text -match 'mycmdtool') 'Commands must not be concatenated'
        Assert-True ($text.Contains((Get-AbyssMessage -Name 'section.fonts'))) 'Expected Fonts section'
        Assert-True ($text -match 'Abyss Test Font') 'Expected font name from state'
    }

    Test-Case 'startmenu_shortcut returns early when shortcut action is 0' {
        $scoopConfig = @{ 'abgox-abyss-app-shortcuts-action' = '0' }
        $target = [System.IO.FileInfo]::new((Join-Path $tempRoot 'tool.exe'))
        $result = startmenu_shortcut -target $target -shortcutName 'Test' -arguments '' -icon $null -global $false
        Assert-Null $result
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-AbyssTree -Path $tempRoot
    }
}
