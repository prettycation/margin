function Get-AbyssSharedPersistRoot {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PersistDir
    )
    $parent = [System.IO.Path]::GetDirectoryName($PersistDir)
    if (!$parent) { $parent = $PersistDir }
    return [System.IO.Path]::Combine($parent, '@abgox.abyss')
}

function Get-AbyssLinkMetadataRoot {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PersistDir
    )
    $parent = [System.IO.Path]::GetDirectoryName($PersistDir)
    if (!$parent) { $parent = $PersistDir }
    return [System.IO.Path]::Combine($parent, '@abgox.abyss.targets')
}

function Get-AbyssLinkMetadataPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App
    )
    return [System.IO.Path]::Combine((Get-AbyssLinkMetadataRoot -PersistDir $PersistDir), "$App.json")
}

function Resolve-AbyssPathViaLinks {
    param(
        [string]$Path,
        [array]$Links
    )
    $result = [System.IO.Path]::GetFullPath($Path)
    if (!$Links -or $Links.Count -eq 0) { return $result }

    $changed = $true
    while ($changed) {
        $changed = $false
        foreach ($link in $Links) {
            if ($null -eq $link) { continue }
            $linkPath = [System.IO.Path]::GetFullPath([string]$link['Path'])
            $linkTarget = [System.IO.Path]::GetFullPath([string]$link['Target'])
            if ($linkPath.Length -lt $result.Length -and
                $result.StartsWith($linkPath + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
                $result = $linkTarget + $result.Substring($linkPath.Length)
                $changed = $true
            }
        }
    }
    return $result
}

function Resolve-AbyssLinkPath {
    <#
    .SYNOPSIS
        解析单条 link 路径的展开后路径、共享/私有目标路径、额外默认数据路径。
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$LinkPath,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [string]$ExtraDir,
        [string]$HomeDir = $HOME,
        [object[]]$KnownFolders
    )

    $expanded = Expand-AbyssSpecialPath -Path $LinkPath -KnownFolders $KnownFolders
    $dirNorm = $Dir.TrimEnd('\', '/')
    $dirPrefix = $dirNorm + '\'

    if ($expanded.Equals($dirNorm, [System.StringComparison]::OrdinalIgnoreCase) -or
        $expanded.StartsWith($dirPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        $leaf = $expanded.Substring($dirNorm.Length).TrimStart('\', '/')
        $leaf = $leaf -replace '(?i)^app\\', ''
        $target = [System.IO.Path]::Combine($PersistDir, $leaf)
        $extraPath = if ($ExtraDir) { [System.IO.Path]::Combine($ExtraDir, $leaf) } else { $null }
        return @{
            Path      = $expanded
            Target    = $target
            Relative  = $leaf
            IsPrivate = $true
            ExtraPath = $extraPath
        }
    }

    $relative = ConvertTo-AbyssRelativePath -Path $expanded -HomeDir $HomeDir -KnownFolders $KnownFolders
    $target = [System.IO.Path]::Combine((Get-AbyssSharedPersistRoot -PersistDir $PersistDir), $relative)
    $extraPath = if ($ExtraDir) { [System.IO.Path]::Combine($ExtraDir, $relative) } else { $null }
    return @{
        Path      = $expanded
        Target    = $target
        Relative  = $relative
        IsPrivate = $false
        ExtraPath = $extraPath
    }
}

function Get-AbyssLinkType {
    <#
    .SYNOPSIS
        判定 link 应使用 file（SymbolicLink）还是 directory（Junction）。
    #>
    param(
        [string]$Path,
        [string]$ExtraPath,
        [string]$TargetPath,
        [string]$LegacyPersistPath
    )

    if ([System.IO.File]::Exists($Path)) {
        return 'file'
    }
    if ([System.IO.Directory]::Exists($Path)) {
        return 'directory'
    }
    if ($ExtraPath -and [System.IO.File]::Exists($ExtraPath)) {
        return 'file'
    }
    if ($TargetPath -and [System.IO.File]::Exists($TargetPath)) {
        return 'file'
    }
    if ($TargetPath -and [System.IO.Directory]::Exists($TargetPath)) {
        return 'directory'
    }
    # [compat] 旧数据布局：参考 Scoop 原生 persist 中遗留的旧数据推断链接类型（移除条件：确认不再需要从 Scoop 原生 persist 迁移旧数据）
    if ($LegacyPersistPath -and [System.IO.File]::Exists($LegacyPersistPath)) {
        return 'file'
    }
    if ($LegacyPersistPath -and [System.IO.Directory]::Exists($LegacyPersistPath)) {
        return 'directory'
    }
    return 'directory'
}

# [compat] 旧数据布局：从 Scoop 原生 persist（$persist_dir\<相对路径>）迁移到共享 Link 目标（移除条件：确认不再需要从 Scoop 原生 persist 迁移旧数据）
function Restore-AbyssLegacyPersistToLink {
    param(
        [string]$PersistDir,
        [string]$Relative,
        [string]$TargetPath
    )
    if (!$PersistDir -or !$Relative -or !$TargetPath) { return $false }
    $legacyPath = [System.IO.Path]::Combine($PersistDir, $Relative)
    try {
        $legacyFull = [System.IO.Path]::GetFullPath($legacyPath).TrimEnd('\', '/')
        $targetFull = [System.IO.Path]::GetFullPath($TargetPath).TrimEnd('\', '/')
        if ([string]::Equals($legacyFull, $targetFull, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $false
        }
    }
    catch { }
    if (!(Test-AbyssPath -Path $legacyPath)) { return $false }

    Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'persist.migrate' -Arguments @{ old_path = $legacyPath; new_path = $TargetPath })
    Copy-AbyssItem -Path $legacyPath -Destination $TargetPath
    if (Test-AbyssPath -Path $legacyPath) {
        Remove-AbyssTree -Path $legacyPath
        Remove-AbyssEmptyParentDirectories -Path $legacyPath -StopAt $PersistDir
        if (Test-AbyssPath -Path $legacyPath) {
            Microsoft.PowerShell.Utility\Write-Warning (Get-AbyssMessage -Name 'persist.linkOldRemoveFailed' -Arguments @{ path = $legacyPath })
        }
    }
    return (Test-AbyssPath -Path $TargetPath)
}

function Get-AbyssPathDepth {
    param([string]$Path)
    if (!$Path) { return 0 }
    return @($Path.TrimEnd('\', '/') -split '[\\/]').Count
}

function Invoke-AbyssLinkJobs {
    param(
        [array]$Jobs,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [string]$StatePath,
        [string]$MetadataPath,
        [object[]]$KnownFolders
    )

    if ($null -eq $Jobs -or @($Jobs).Count -eq 0) { return }
    if (!$StatePath) { $StatePath = Get-AbyssStatePath -Dir $Dir }
    if (!$MetadataPath) { $MetadataPath = Get-AbyssLinkMetadataPath -PersistDir $PersistDir -App $App }

    $stateEntriesFiles = @()
    $stateEntriesDirs = @()
    $metadataEntries = @()
    $linked = @()

    foreach ($job in @($Jobs)) {
        $raw = [string]$job['Raw']
        $resolved = $job['Resolved']
        $type = [string]$job['Type']
        $linkPath = [string]$resolved['Path']
        $targetPath = [string]$resolved['Target']
        $relative = [string]$resolved['Relative']
        $extraPath = $resolved['ExtraPath']
        $isPrivate = [bool]$resolved['IsPrivate']

        $physicalLinkPath = [System.IO.Path]::GetFullPath($linkPath)
        $expectedTarget = [System.IO.Path]::GetFullPath($targetPath)
        $resolvedViaLinks = Resolve-AbyssPathViaLinks -Path $physicalLinkPath -Links $linked
        $isNested = [string]::Equals(
            $resolvedViaLinks.TrimEnd('\', '/'),
            $expectedTarget.TrimEnd('\', '/'),
            [System.StringComparison]::OrdinalIgnoreCase
        )

        $skipCreate = $false
        if ($isNested) {
            $skipCreate = $true
        }
        elseif (Test-AbyssSoftLink -Path $linkPath) {
            if ((Test-AbyssLinkPointsTo -Path $linkPath -Target $targetPath) -and (Test-AbyssPath -Path $targetPath)) {
                $skipCreate = $true
            }
            else {
                Remove-AbyssLinkItem -Path $linkPath
            }
        }
        elseif (Test-AbyssPath -Path $linkPath) {
            if (!(Test-AbyssPath -Path $targetPath)) {
                Copy-AbyssItem -Path $linkPath -Destination $targetPath
            }
            Remove-AbyssToRecycleBin -Path $linkPath
        }

        if (!$skipCreate) {
            if (!(Test-AbyssPath -Path $targetPath)) {
                # [compat] 旧数据布局：共享 Link 目标不存在时尝试从 Scoop 原生 persist 迁移旧数据
                if (!$isPrivate -and $relative) {
                    $null = Restore-AbyssLegacyPersistToLink -PersistDir $PersistDir -Relative $relative -TargetPath $targetPath
                }
            }
            if (!(Test-AbyssPath -Path $targetPath)) {
                if ($extraPath -and (Test-AbyssPath -Path $extraPath)) {
                    Copy-AbyssItem -Path $extraPath -Destination $targetPath
                }
                elseif ($type -eq 'directory') {
                    Ensure-AbyssDirectory -Path $targetPath
                }
            }
            if ($type -eq 'file') {
                if (!(Test-AbyssPath -Path $targetPath)) {
                    Ensure-AbyssDirectory ([System.IO.Path]::GetDirectoryName($targetPath))
                    [System.IO.File]::WriteAllText($targetPath, '', [System.Text.UTF8Encoding]::new($false))
                }
            }
            else {
                Ensure-AbyssDirectory -Path $targetPath
            }

            if (Test-AbyssSoftLink -Path $linkPath) { Remove-AbyssLinkItem -Path $linkPath }
            elseif (Test-AbyssPath -Path $linkPath) { Remove-AbyssToRecycleBin -Path $linkPath }
            New-AbyssLinkItem -Path $linkPath -Target $targetPath -Type $type
        }

        $linked += @{ Path = $linkPath; Target = $targetPath }
        if ($type -eq 'file') {
            $stateEntriesFiles += @{ path = $linkPath; target = $targetPath }
        }
        else {
            $stateEntriesDirs += @{ path = $linkPath; target = $targetPath }
        }
        if (!$isPrivate -and $relative) {
            $metadataEntries += @{
                path     = $raw
                resolved = $linkPath
                target   = $relative
            }
        }
    }

    Update-AbyssState -Path $StatePath -Update {
        param($s)
        if (!$s.ContainsKey('links') -or $s['links'] -isnot [System.Collections.IDictionary]) {
            $s['links'] = @{ files = @(); directories = @() }
        }
        $links = $s['links']
        if (!$links.ContainsKey('files')) { $links['files'] = @() }
        if (!$links.ContainsKey('directories')) { $links['directories'] = @() }

        $merge = {
            param($existing, $newItems)
            $result = @($existing)
            foreach ($item in @($newItems)) {
                $found = $false
                foreach ($old in $result) {
                    if ([string]::Equals([string]$old['path'], [string]$item['path'], [System.StringComparison]::OrdinalIgnoreCase)) {
                        $old['target'] = [string]$item['target']
                        $found = $true
                        break
                    }
                }
                if (!$found) { $result += $item }
            }
            return , $result
        }

        $links['files'] = & $merge $links['files'] $stateEntriesFiles
        $links['directories'] = & $merge $links['directories'] $stateEntriesDirs
        return $s
    } | Out-Null

    if ($metadataEntries.Count -gt 0) {
        Merge-AbyssLinkMetadata -Path $MetadataPath -App $App -Entries $metadataEntries | Out-Null
    }
}

function Add-AbyssLinks {
    <#
    .SYNOPSIS
        按 abyss.link 声明创建链接、准备默认数据、记录状态快照与历史 metadata。
    #>
    param(
        [string[]]$LinkPaths,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [string]$ExtraDir,
        [string]$StatePath,
        [string]$MetadataPath,
        [string]$HomeDir = $HOME,
        [object[]]$KnownFolders
    )

    if ($null -eq $LinkPaths) { return }
    $rawPaths = @($LinkPaths | Where-Object { $_ })
    if ($rawPaths.Count -eq 0) { return }

    $jobs = @()
    foreach ($raw in $rawPaths) {
        $resolved = Resolve-AbyssLinkPath -LinkPath $raw -Dir $Dir -PersistDir $PersistDir -ExtraDir $ExtraDir -HomeDir $HomeDir -KnownFolders $KnownFolders
        # [compat] 旧数据布局：计算 Scoop 原生 persist 中的遗留路径，用于迁移与类型推断
        $legacyPersistPath = $null
        if (!$resolved['IsPrivate'] -and $resolved['Relative']) {
            $legacyPersistPath = [System.IO.Path]::Combine($PersistDir, [string]$resolved['Relative'])
        }
        $type = Get-AbyssLinkType -Path $resolved['Path'] -ExtraPath $resolved['ExtraPath'] -TargetPath $resolved['Target'] -LegacyPersistPath $legacyPersistPath
        $jobs += @{
            Raw      = [string]$raw
            Resolved = $resolved
            Type     = $type
        }
    }
    $jobs = @($jobs | Sort-Object { Get-AbyssPathDepth -Path $_['Resolved']['Path'] })

    Invoke-AbyssLinkJobs -Jobs $jobs -Dir $Dir -PersistDir $PersistDir -App $App -StatePath $StatePath -MetadataPath $MetadataPath -KnownFolders $KnownFolders
}

function Add-AbyssManualLink {
    param(
        [string[]]$LinkPaths,
        [Parameter(Mandatory = $true)]
        [ValidateSet('file', 'directory')]
        [string]$Type,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [string]$App,
        [string]$ExtraDir,
        [string]$StatePath,
        [string]$MetadataPath,
        [string]$HomeDir = $HOME,
        [object[]]$KnownFolders
    )
    if ($null -eq $LinkPaths) { return }

    $jobs = @()
    foreach ($rawValue in @($LinkPaths)) {
        if ($null -eq $rawValue) { continue }
        $raw = [string]$rawValue
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        $resolved = Resolve-AbyssLinkPath -LinkPath $raw -Dir $Dir -PersistDir $PersistDir -ExtraDir $ExtraDir -HomeDir $HomeDir -KnownFolders $KnownFolders
        $jobs += @{
            Raw      = $raw
            Resolved = $resolved
            Type     = $Type
        }
    }
    if ($jobs.Count -eq 0) { return }
    $jobs = @($jobs | Sort-Object { Get-AbyssPathDepth -Path $_['Resolved']['Path'] })

    Invoke-AbyssLinkJobs -Jobs $jobs -Dir $Dir -PersistDir $PersistDir -App $App -StatePath $StatePath -MetadataPath $MetadataPath -KnownFolders $KnownFolders
}

function Get-AbyssAppStateFilePath {
    param([string]$AppDir)
    if (!$AppDir -or ![System.IO.Directory]::Exists($AppDir)) { return $null }

    $noJunction = $false
    if (Get-Command get_config -ErrorAction SilentlyContinue) {
        try { $noJunction = [bool](get_config NO_JUNCTION) } catch { }
    }

    if (!$noJunction) {
        $current = [System.IO.Path]::Combine($AppDir, 'current', '@abgox.abyss.json')
        if ([System.IO.File]::Exists($current)) {
            return $current
        }
    }

    $candidates = @()
    try {
        $candidates = @(Get-ChildItem -LiteralPath $AppDir -Directory -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'current' -and $_.Name -notlike '_*.old*' } |
            ForEach-Object {
                $stateFile = [System.IO.Path]::Combine($_.FullName, '@abgox.abyss.json')
                if (![System.IO.File]::Exists($stateFile)) { return }
                $stampSource = [System.IO.Path]::Combine($_.FullName, 'scoop-install.json')
                if (![System.IO.File]::Exists($stampSource)) { $stampSource = $stateFile }
                [pscustomobject]@{
                    StateFile = $stateFile
                    Stamp     = (Get-Item -LiteralPath $stampSource -Force).LastWriteTimeUtc
                }
            } | Sort-Object -Property Stamp)
    }
    catch { }
    if ($candidates.Count -gt 0) {
        return $candidates[-1].StateFile
    }
    return $null
}

function Test-AbyssPathInSet {
    param(
        [string]$Path,
        [System.Collections.Generic.HashSet[string]]$Set
    )
    if (!$Path -or $null -eq $Set -or $Set.Count -eq 0) { return $false }
    if ($Set.Contains($Path)) { return $true }
    $normalized = $Path.TrimEnd('\', '/')
    foreach ($item in $Set) {
        if (!$item) { continue }
        if (Test-AbyssPathPrefix -Path $normalized -Prefix $item) { return $true }
        if (Test-AbyssPathPrefix -Path $item -Prefix $normalized) { return $true }
    }
    return $false
}

function Get-AbyssLinksInUse {
    <#
    .SYNOPSIS
        收集其他已安装应用当前状态文件中的链接路径与目标路径。
    #>
    param(
        [string[]]$SearchRoots,
        [string]$SelfDir
    )

    $linkPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $targetPaths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $selfAppDir = if ($SelfDir) { [System.IO.Path]::GetDirectoryName($SelfDir) } else { $null }

    foreach ($root in @($SearchRoots)) {
        if (!$root) { continue }
        $appsRoot = [System.IO.Path]::Combine($root, 'apps')
        if (![System.IO.Directory]::Exists($appsRoot)) { continue }

        $appDirs = @()
        try { $appDirs = [System.IO.Directory]::GetDirectories($appsRoot) } catch { continue }
        foreach ($appDir in $appDirs) {
            if ($selfAppDir -and [string]::Equals($appDir.TrimEnd('\', '/'), $selfAppDir.TrimEnd('\', '/'), [System.StringComparison]::OrdinalIgnoreCase)) {
                continue
            }
            # Unmodified v1 installations only have split snapshots.
            $active = Get-AbyssAppCurrentDir -AppDir $appDir
            if ($active) {
                foreach ($kind in 'File', 'Directory') {
                    $legacy = Read-AbyssJsonFile -Path ([IO.Path]::Combine($active, "abgox-abyss-A-New-Link$kind.json"))
                    if (!$legacy) { continue }
                    foreach ($p in @($legacy.LinkPaths)) { if ($p) { [void]$linkPaths.Add($p) } }
                    foreach ($t in @($legacy.LinkTargets)) { if ($t) { [void]$targetPaths.Add($t) } }
                }
            }
            $stateFile = Get-AbyssAppStateFilePath -AppDir $appDir
            if (!$stateFile) { continue }
            try {
                $state = Read-AbyssState -Path $stateFile
            }
            catch {
                continue
            }
            if ($null -eq $state -or !$state.ContainsKey('links') -or $state['links'] -isnot [System.Collections.IDictionary]) { continue }
            $links = $state['links']
            foreach ($section in @('files', 'directories')) {
                foreach ($entry in @($links[$section])) {
                    if ($null -eq $entry) { continue }
                    $p = [string]$entry['path']
                    $t = [string]$entry['target']
                    if ($p) { [void]$linkPaths.Add($p) }
                    if ($t) { [void]$targetPaths.Add($t) }
                }
            }
        }
    }

    return @{
        LinkPaths   = $linkPaths
        TargetPaths = $targetPaths
    }
}

function Remove-AbyssLinks {
    <#
    .SYNOPSIS
        按状态快照移除链接；处理共享引用、--purge 目标清理与 metadata。
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [string]$StatePath,
        [string]$MetadataPath,
        [string[]]$SearchRoots,
        [switch]$Purge
    )

    if (!$StatePath) { $StatePath = Get-AbyssStatePath -Dir $Dir }
    if (!$MetadataPath) { $MetadataPath = Get-AbyssLinkMetadataPath -PersistDir $PersistDir -App $App }
    $state = Read-AbyssState -Path $StatePath
    if ($null -eq $state) { return }

    $inUse = Get-AbyssLinksInUse -SearchRoots $SearchRoots -SelfDir $Dir

    $entries = @()
    $links = $state['links']
    if ($links -is [System.Collections.IDictionary]) {
        foreach ($section in @('files', 'directories')) {
            foreach ($entry in @($links[$section])) {
                if ($null -eq $entry) { continue }
                $entries += @{
                    Path   = [string]$entry['path']
                    Target = [string]$entry['target']
                }
            }
        }
    }
    $entries = @($entries | Sort-Object { Get-AbyssPathDepth -Path $_['Path'] } -Descending)

    $sharedRoot = Get-AbyssSharedPersistRoot -PersistDir $PersistDir
    foreach ($entry in $entries) {
        $p = $entry['Path']
        $t = $entry['Target']
        if (!$p) { continue }

        $isPrivate = Test-AbyssPathPrefix -Path $p -Prefix $Dir
        if (!$isPrivate) {
            if (Test-AbyssPathInSet -Path $p -Set $inUse.LinkPaths) {
                if ($t) { [void]$inUse.TargetPaths.Add($t) }
                continue
            }
        }

        if (Test-AbyssSoftLink -Path $p) {
            if (!$t -or !(Test-AbyssLinkPointsTo -Path $p -Target $t)) {
                if ($t) { [void]$inUse.TargetPaths.Add($t) }
                continue
            }
            Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'link.unlinking' -Arguments @{ path = $p })
            Remove-AbyssLinkItem -Path $p
            Remove-AbyssEmptyParentDirectories -Path $p -StopAt ([System.IO.Path]::GetPathRoot($p))
        }

        if (!$Purge -or !$t) { continue }
        if (Test-AbyssPathInSet -Path $t -Set $inUse.TargetPaths) { continue }
        if (Test-AbyssPath -Path $t) {
            Write-AbyssRemovingPath -Path $t
            Remove-AbyssTree -Path $t
            $targetStop = if ($isPrivate) { $PersistDir } else { $sharedRoot }
            Remove-AbyssEmptyParentDirectories -Path $t -StopAt $targetStop
        }
    }

    if ($Purge) {
        $meta = Read-AbyssLinkMetadata -Path $MetadataPath
        if ($null -ne $meta) {
            foreach ($item in @($meta['targets'])) {
                if ($null -eq $item) { continue }
                $rel = [string]$item['target']
                if ([string]::IsNullOrWhiteSpace($rel)) { continue }
                $targetPath = [System.IO.Path]::Combine($sharedRoot, $rel)
                if (Test-AbyssPathInSet -Path $targetPath -Set $inUse.TargetPaths) { continue }
                if (Test-AbyssPath -Path $targetPath) {
                    Write-AbyssRemovingPath -Path $targetPath
                    Remove-AbyssTree -Path $targetPath
                    Remove-AbyssEmptyParentDirectories -Path $targetPath -StopAt $sharedRoot
                }
            }
        }
        if ([System.IO.File]::Exists($MetadataPath)) {
            Remove-Item -LiteralPath $MetadataPath -Force -ErrorAction SilentlyContinue
            $metadataRoot = [System.IO.Path]::GetDirectoryName($MetadataPath)
            $stopAt = if ($metadataRoot) { [System.IO.Path]::GetDirectoryName($metadataRoot) } else { $null }
            if ($stopAt) {
                Remove-AbyssEmptyParentDirectories -Path $MetadataPath -StopAt $stopAt
            }
        }
    }
}

function Remove-AbyssRecreatedLinkPaths {
    # After an uninstaller runs, it may recreate an ordinary directory or file at a
    # path that was previously managed as a link. Remove those leftovers only when
    # the persisted target still has data, or when --purge was explicitly requested.
    param(
        [string]$StatePath,
        [switch]$Purge
    )
    if (!$StatePath) { return }
    $state = Read-AbyssState -Path $StatePath
    if ($null -eq $state -or !$state.ContainsKey('links') -or $state['links'] -isnot [System.Collections.IDictionary]) {
        return
    }

    $entries = @()
    foreach ($section in @('files', 'directories')) {
        foreach ($entry in @($state['links'][$section])) {
            if ($null -eq $entry) { continue }
            $entries += @{
                Path   = [string]$entry['path']
                Target = [string]$entry['target']
            }
        }
    }
    $entries = @($entries | Sort-Object { Get-AbyssPathDepth -Path $_['Path'] } -Descending)
    foreach ($entry in $entries) {
        $path = $entry['Path']
        if (!$path) { continue }
        if (!(Test-AbyssPath -Path $path)) { continue }
        if (Test-AbyssSoftLink -Path $path) { continue }

        $hasPersistData = $false
        $target = $entry['Target']
        if ($target) {
            if ([System.IO.File]::Exists($target)) {
                $file = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
                $hasPersistData = ($null -ne $file -and $file.Length -gt 0)
            }
            elseif ([System.IO.Directory]::Exists($target)) {
                $first = Get-ChildItem -LiteralPath $target -Force -ErrorAction SilentlyContinue | Select-Object -First 1
                $hasPersistData = ($null -ne $first)
            }
        }
        if (!$Purge -and !$hasPersistData) { continue }

        Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'link.recreated.removing' -Arguments @{ path = $path })
        Remove-AbyssTree -Path $path
    }
}

function Read-AbyssLinkMetadata {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $data = Read-AbyssJsonFile -Path $Path
    if ($null -eq $data) {
        return $null
    }
    if (!$data.ContainsKey('targets') -or $null -eq $data['targets']) {
        $data['targets'] = @()
    }
    return $data
}

function Merge-AbyssLinkMetadata {
    <#
    .SYNOPSIS
        将当前 link 条目合并进 metadata targets（按 target 去重，保留历史）。
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [array]$Entries
    )

    $meta = Read-AbyssLinkMetadata -Path $Path
    if ($null -eq $meta) {
        $meta = @{
            app     = $App
            targets = @()
        }
    }
    if (!$meta.ContainsKey('app') -or !$meta['app']) {
        $meta['app'] = $App
    }
    $existing = @($meta['targets'] | Where-Object { $null -ne $_ })

    foreach ($entry in @($Entries)) {
        if ($null -eq $entry) { continue }
        $target = [string]$entry['target']
        if ([string]::IsNullOrWhiteSpace($target)) { continue }

        $found = $false
        foreach ($item in $existing) {
            if ([string]::Equals([string]$item['target'], $target, [System.StringComparison]::OrdinalIgnoreCase)) {
                if ($entry.ContainsKey('path')) { $item['path'] = [string]$entry['path'] }
                if ($entry.ContainsKey('resolved')) { $item['resolved'] = [string]$entry['resolved'] }
                $found = $true
                break
            }
        }

        if (!$found) {
            $existing += @{
                path     = [string]$entry['path']
                resolved = [string]$entry['resolved']
                target   = $target
            }
        }
    }

    $meta['targets'] = @($existing)
    Write-AbyssJsonFile -Path $Path -Object $meta
    return $meta
}

function Merge-AbyssRenamedLinkMetadata {
    <#
    .SYNOPSIS
        Merge historical shared Link metadata from old app names into the new app.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [string[]]$OldNames
    )

    if (!$OldNames -or $OldNames.Count -eq 0) { return }
    $newPath = Get-AbyssLinkMetadataPath -PersistDir $PersistDir -App $App
    foreach ($oldName in @($OldNames)) {
        if ([string]::IsNullOrWhiteSpace($oldName)) { continue }
        if ([string]::Equals($oldName, $App, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $oldPath = Get-AbyssLinkMetadataPath -PersistDir $PersistDir -App $oldName
        if (![System.IO.File]::Exists($oldPath)) { continue }
        $oldMeta = Read-AbyssLinkMetadata -Path $oldPath
        if ($null -eq $oldMeta) { continue }
        $entries = @($oldMeta['targets'] | Where-Object { $null -ne $_ })
        if ($entries.Count -gt 0) {
            Merge-AbyssLinkMetadata -Path $newPath -App $App -Entries $entries | Out-Null
        }
        Remove-Item -LiteralPath $oldPath -Force -ErrorAction SilentlyContinue
        $metadataRoot = [System.IO.Path]::GetDirectoryName($oldPath)
        $stopAt = [System.IO.Path]::GetDirectoryName($metadataRoot)
        Remove-AbyssEmptyParentDirectories -Path $oldPath -StopAt $stopAt
    }
}
