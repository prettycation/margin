function script:startmenu_shortcut([System.IO.FileInfo] $target, $shortcutName, $arguments, [System.IO.FileInfo]$icon, $global) {
    #region abyss extension: shortcut policy
    function Test-AbyssScriptPattern {
        param(
            [Parameter(Mandatory = $true)]
            [PSObject]$InputObject,
            [Parameter(Mandatory = $true)]
            [string]$Pattern,
            [string[]]$ScriptSections = @('pre_install', 'post_install', 'pre_uninstall', 'post_uninstall'),
            [string[]]$ScriptProperties = @('installer', 'uninstaller')
        )

        function Test-AbyssObjectForPattern {
            param([PSObject]$Object, [string]$SearchPattern)
            $found = $false
            foreach ($section in $ScriptSections) {
                if (!$found -and $Object.$section) {
                    $found = ($Object.$section -join "`n") -match $SearchPattern
                }
            }
            foreach ($property in $ScriptProperties) {
                if (!$found -and $Object.$property.script) {
                    $found = ($Object.$property.script -join "`n") -match $SearchPattern
                }
            }
            return $found
        }

        $patternFound = Test-AbyssObjectForPattern -Object $InputObject -SearchPattern $Pattern

        if (!$patternFound -and $InputObject.architecture) {
            if ($InputObject.architecture.'64bit') {
                $patternFound = Test-AbyssObjectForPattern -Object $InputObject.architecture.'64bit' -SearchPattern $Pattern
            }
            if (!$patternFound -and $InputObject.architecture.'32bit') {
                $patternFound = Test-AbyssObjectForPattern -Object $InputObject.architecture.'32bit' -SearchPattern $Pattern
            }
            if (!$patternFound -and $InputObject.architecture.arm64) {
                $patternFound = Test-AbyssObjectForPattern -Object $InputObject.architecture.arm64 -SearchPattern $Pattern
            }
        }
        return $patternFound
    }

    $__abgox_abyss_shortcut = @{}
    $configValue = $scoopConfig.'abgox-abyss-app-shortcuts-action'
    $__abgox_abyss_shortcut.shortcutsActionLevel = if ($configValue) { [string]$configValue } else { '1' }

    if ($__abgox_abyss_shortcut.shortcutsActionLevel -eq '0') {
        return
    }
    if ($__abgox_abyss_shortcut.shortcutsActionLevel -eq '2' -and (Test-AbyssScriptPattern $manifest '(?<!#.*)A-Install-.*')) {
        $__abgox_abyss_shortcut.locations = @(
            "$env:AppData\Microsoft\Windows\Start Menu\Programs",
            "$env:LocalAppData\Microsoft\Windows\Start Menu\Programs",
            "$env:ProgramData\Microsoft\Windows\Start Menu\Programs",
            [Environment]::GetFolderPath('Desktop'),
            "$env:Public\Desktop"
        )
        if ($PSVersionTable.PSVersion.Major -ge 7) {
            $__abgox_abyss_shortcut.found = $__abgox_abyss_shortcut.locations | ForEach-Object -Parallel {
                $result = Get-ChildItem -LiteralPath $_ -Filter "$using:shortcutName.lnk" -Recurse -Depth 5 -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($result) { $result.FullName }
            } | Select-Object -First 1
            if ($__abgox_abyss_shortcut.found) { return }
        }
        else {
            foreach ($loc in $__abgox_abyss_shortcut.locations) {
                $__abgox_abyss_shortcut.found = Get-ChildItem -LiteralPath $loc -Filter "$shortcutName.lnk" -Recurse -Depth 5 -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($__abgox_abyss_shortcut.found) { return }
            }
        }
    }
    #endregion

    $targetName = fname $target
    if (!$target.Exists) {
        Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'shortcut.missingTarget' -Arguments @{
                name = $shortcutName
                target = $targetName
                missing = $target
            }) -ForegroundColor DarkRed
        return
    }
    if ($icon -and !$icon.Exists) {
        Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'shortcut.missingIcon' -Arguments @{
                name = $shortcutName
                target = $targetName
                icon = $icon
            }) -ForegroundColor DarkRed
        return
    }

    $scoop_startmenu_folder = shortcut_folder $global
    $subdirectory = [System.IO.Path]::GetDirectoryName($shortcutName)
    if ($subdirectory) {
        $subdirectory = ensure $([System.IO.Path]::Combine($scoop_startmenu_folder, $subdirectory))
    }

    $wsShellApp = $null
    $wsShell = $null
    try {
        $wsShellApp = New-Object -ComObject WScript.Shell
        $wsShell = $wsShellApp.CreateShortcut("$scoop_startmenu_folder\$shortcutName.lnk")
        $wsShell.TargetPath = $target.FullName
        $wsShell.WorkingDirectory = $target.DirectoryName
        if ($arguments) {
            $wsShell.Arguments = $arguments
        }
        if ($icon -and $icon.Exists) {
            $wsShell.IconLocation = $icon.FullName
        }
        $wsShell.Save()
    }
    finally {
        if ($wsShell) {
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsShell) } catch { }
        }
        if ($wsShellApp) {
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsShellApp) } catch { }
        }
    }
    Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'shortcut.creating' -Arguments @{ name = $shortcutName; target = $targetName })
}

function script:show_notes($manifest, $dir, $original_dir, $persist_dir) {
    #region abyss extension: localized notes
    # Keep this logic inside show_notes: Scoop calls it after the hook scope that
    # sourced util has gone away, so helper functions are not available here.
    $sections = @{ default = [System.Collections.Generic.List[string]]::new() }
    $current = 'default'
    $markerPattern = '^\s*<!--\s*abyss:([A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})?)\s*-->\s*$'
    if ($null -ne $manifest.notes) {
        foreach ($item in @($manifest.notes)) {
            if ($null -eq $item) { continue }
            foreach ($part in ([string]$item -split '\r?\n')) {
                if ($part -match $markerPattern) {
                    $language = $Matches[1].ToLowerInvariant()
                    if (!$sections.ContainsKey($language)) {
                        $sections[$language] = [System.Collections.Generic.List[string]]::new()
                    }
                    $current = $language
                    continue
                }
                $sections[$current].Add([string]$part)
            }
        }
    }
    $selected = $null
    if ($PSUICulture) {
        $normalized = $PSUICulture.ToLowerInvariant()
        if ($sections.ContainsKey($normalized) -and $sections[$normalized].Count -gt 0) {
            $selected = $sections[$normalized]
        }
        else {
            $primary = ($normalized -split '-')[0]
            if ($sections.ContainsKey($primary) -and $sections[$primary].Count -gt 0) {
                $selected = $sections[$primary]
            }
            elseif ($normalized -like 'zh*' -and $sections.ContainsKey('zh') -and $sections['zh'].Count -gt 0) {
                $selected = $sections['zh']
            }
        }
    }
    if ($null -eq $selected) {
        if ($sections['default'].Count -gt 0) {
            $selected = $sections['default']
        }
        elseif ($sections.ContainsKey('en') -and $sections['en'].Count -gt 0) {
            $selected = $sections['en']
        }
        else {
            $selected = $sections['default']
        }
    }
    $note = @($selected)
    if ($note.Count -gt 0) {
        Microsoft.PowerShell.Utility\Write-Host
        Microsoft.PowerShell.Utility\Write-Output (Get-AbyssMessage -Name 'section.notes')
        Microsoft.PowerShell.Utility\Write-Output '-----'
        Microsoft.PowerShell.Utility\Write-Output (substitute $note @{
                '$dir'                       = $dir
                '$original_dir'              = $original_dir
                '$persist_dir'               = $persist_dir
                '$app'                       = $app
                '$version'                   = $manifest.version
                '$architecture'              = $architecture
                '$cmd'                       = $cmd
                '$scoopdir'                  = $scoopdir
                '$bucket'                    = $bucket
                '$env:PROGRAMFILES'          = $env:ProgramFiles
                '${env:PROGRAMFILES(X86)}'   = ${env:ProgramFiles(x86)}
                '$env:PROGRAMDATA'           = $env:ProgramData
                '$env:APPDATA'               = $env:AppData
                '$env:LOCALAPPDATA'          = $env:LocalAppData
            })
        Microsoft.PowerShell.Utility\Write-Output '-----'
    }
    #endregion

    #region abyss extension: commands
    $cmds = @()
    if ($manifest.abyss) {
        foreach ($command in @($manifest.abyss.command)) {
            if ($command) { $cmds += [string]$command }
        }
    }
    if ($manifest.psmodule) {
        Remove-Item "$dir\_rels", "$dir\package", "$dir\*Content*.xml" -Recurse -ErrorAction SilentlyContinue
        $psd1 = Import-PowerShellDataFile -LiteralPath "$scoopdir\modules\$($manifest.psmodule.name)\$($manifest.psmodule.name).psd1" -ErrorAction SilentlyContinue
        $cmds += @($psd1.CmdletsToExport) + @($psd1.FunctionsToExport) + @($psd1.AliasesToExport) | Where-Object { $_ -notin '*', $null }
    }
    $bin = $manifest.bin, $manifest.architecture.$architecture.bin | Select-Object -First 1
    if ($bin -is [string]) {
        $cmds += ([System.IO.Path]::GetFileName($bin)) -replace '\.exe$', ''
    }
    elseif ($bin -is [array]) {
        foreach ($b in $bin) {
            if ($b -is [string]) {
                $cmds += ([System.IO.Path]::GetFileName($b)) -replace '\.exe$', ''
            }
            elseif ($b -is [array]) {
                $cmds += $b[1]
            }
        }
    }

    $out = [System.Collections.Generic.HashSet[string]]::new()
    $cmds | ForEach-Object { $_ -and !$out.Contains($_) -and $out.Add($_) } | Out-Null
    if ($out.Count) {
        Microsoft.PowerShell.Utility\Write-Host
        Microsoft.PowerShell.Utility\Write-Output (Get-AbyssMessage -Name 'section.commands')
        Microsoft.PowerShell.Utility\Write-Output '-----'
        Microsoft.PowerShell.Utility\Write-Output $out
        Microsoft.PowerShell.Utility\Write-Output '-----'
    }
    #endregion

    #region abyss extension: fonts
    $fonts = $null
    $statePath = [System.IO.Path]::Combine($dir, '@abgox.abyss.json')
    if ([System.IO.File]::Exists($statePath)) {
        try {
            $state = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if ($state.font -and $state.font.names) {
                $fonts = @($state.font.names)
            }
        }
        catch { }
    }
    if ($fonts -and $fonts.Count -gt 0) {
        Microsoft.PowerShell.Utility\Write-Host
        Microsoft.PowerShell.Utility\Write-Output (Get-AbyssMessage -Name 'section.fonts')
        Microsoft.PowerShell.Utility\Write-Output '-----'
        Microsoft.PowerShell.Utility\Write-Output $fonts
        Microsoft.PowerShell.Utility\Write-Output '-----'
    }
    #endregion
}
