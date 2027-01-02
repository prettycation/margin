function Exit-Abyss {
    param([int]$Code = 1)
    if ($cmd -eq 'install') {
        try { & scoop uninstall $app } catch { }
    }
    exit $Code
}

function script:Get-AbyssDocUrl {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [string]$Culture = $PSUICulture
    )
    $localePrefix = if ($Culture -like 'zh*') { '' } else { '/en' }
    return "https://abyss.abgox.com$localePrefix/docs/$($Path.TrimStart('/'))"
}

function Assert-AbyssBucketName {
    param(
        [string]$Bucket
    )
    if ($Bucket -eq 'margin') { return }
    throw (Get-AbyssMessage -Name 'bucket.name' -Arguments @{ bucket = $Bucket } -DocsPath 'tips/bucket-name')
}

function Get-AbyssField {
    param(
        $Manifest,
        [Parameter(Mandatory = $true)]
        [string]$Path
    )
    $current = $Manifest
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $current) { return $null }
        if ($current -is [System.Collections.IDictionary]) {
            if (!$current.Contains($part)) { return $null }
            $current = $current[$part]
        }
        else {
            $prop = $current.PSObject.Properties[$part]
            if (!$prop) { return $null }
            $current = $prop.Value
        }
    }
    return $current
}

function Get-AbyssManifestPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$App,
        [Parameter(Mandatory = $true)]
        [string]$BucketRoot
    )

    if ($App -match '\.') {
        $publisher = ($App -split '\.', 2)[0]
        $letter = $publisher.Substring(0, 1).ToLowerInvariant()
        return [System.IO.Path]::Combine($BucketRoot, $letter, $publisher, "$App.json")
    }

    return [System.IO.Path]::Combine($BucketRoot, '#', "$App.json")
}

function Read-AbyssManifest {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    if (![System.IO.File]::Exists($Path)) {
        throw (Get-AbyssMessage -Name 'manifest.notFound' -Arguments @{ path = $Path })
    }

    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    $json = $raw | ConvertFrom-Json -ErrorAction Stop
    return (ConvertTo-AbyssHashtable $json)
}

function Resolve-AbyssRenamedTarget {
    <#
    .SYNOPSIS
        沿 abyss.renamed.new 链解析到最终 active 清单。
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$App,
        [Parameter(Mandatory = $true)]
        [string]$BucketRoot,
        [int]$MaxDepth = 32
    )

    $visited = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $chain = [System.Collections.Generic.List[string]]::new()
    $current = $App

    while ($true) {
        if (!$visited.Add($current)) {
            $pathText = (@($chain) + $current) -join ' -> '
            throw (Get-AbyssMessage -Name 'manifest.renamed.cycle' -Arguments @{ chain = $pathText })
        }

        $chain.Add($current)
        if ($chain.Count -gt $MaxDepth) {
            throw (Get-AbyssMessage -Name 'manifest.renamed.maxDepth' -Arguments @{ max_depth = $MaxDepth; app = $App })
        }

        $manifestPath = Get-AbyssManifestPath -App $current -BucketRoot $BucketRoot
        if (![System.IO.File]::Exists($manifestPath)) {
            throw (Get-AbyssMessage -Name 'manifest.renamed.notFound' -Arguments @{ app = $current; path = $manifestPath })
        }

        $manifest = Read-AbyssManifest -Path $manifestPath
        if ([string]$manifest['version'] -ne 'renamed') {
            return @{
                Target   = $current
                Chain    = $chain.ToArray()
                Manifest = $manifest
            }
        }

        $abyss = $manifest['abyss']
        $renamed = $null
        if ($abyss -is [System.Collections.IDictionary] -and $abyss.ContainsKey('renamed')) {
            $renamed = $abyss['renamed']
        }

        if ($renamed -isnot [System.Collections.IDictionary] -or !$renamed.ContainsKey('new')) {
            throw (Get-AbyssMessage -Name 'manifest.renamed.missingNew' -Arguments @{ app = $current })
        }

        $next = [string]$renamed['new']
        if ([string]::IsNullOrWhiteSpace($next)) {
            throw (Get-AbyssMessage -Name 'manifest.renamed.emptyNew' -Arguments @{ app = $current })
        }

        $current = $next
    }
}

function Get-AbyssAbsolutePath {
    param(
        [string]$Path,
        [string]$Parent = $dir,
        [string]$Dir = $dir
    )

    if (!$Path) {
        return ''
    }
    if ([System.IO.Path]::IsPathRooted($Path)) {
        return $Path
    }

    $newPath = $Parent
    if ($newPath) {
        $newPath = [System.IO.Path]::Combine($newPath, $Path)
        if ([System.IO.Path]::IsPathRooted($newPath)) {
            return $newPath
        }
    }

    if ($Dir) {
        return [System.IO.Path]::Combine($Dir, $newPath)
    }
    return $newPath
}

function Get-AbyssKnownFolderEntries {
    param(
        [string]$HomeDir = $HOME
    )

    $map = @(
        @{ Name = 'Documents'; Folder = [Environment]::GetFolderPath('MyDocuments') }
        @{ Name = 'Desktop'; Folder = [Environment]::GetFolderPath('Desktop') }
        @{ Name = 'Pictures'; Folder = [Environment]::GetFolderPath('MyPictures') }
        @{ Name = 'Music'; Folder = [Environment]::GetFolderPath('MyMusic') }
        @{ Name = 'Videos'; Folder = [Environment]::GetFolderPath('MyVideos') }
    )

    $entries = @()
    foreach ($item in $map) {
        if ([string]::IsNullOrEmpty($item.Folder)) { continue }
        $entries += @{
            Name          = $item.Name
            DefaultPrefix = [System.IO.Path]::Combine($HomeDir, $item.Name)
            Folder        = $item.Folder
        }
    }
    return $entries
}

function Expand-AbyssSpecialPath {
    param(
        [string]$Path,
        [object[]]$KnownFolders,
        [string]$Location = ''
    )

    if ($null -eq $Path) {
        return ''
    }

    $resolvedLocation = ''
    if ($Location) {
        $resolvedLocation = Expand-AbyssSpecialPath -Path $Location -KnownFolders $KnownFolders
    }
    $location = $resolvedLocation

    $result = $ExecutionContext.InvokeCommand.ExpandString([string]$Path)

    $folders = if ($null -ne $KnownFolders) { $KnownFolders } else { Get-AbyssKnownFolderEntries }
    foreach ($entry in $folders) {
        $prefix = [string]$entry.DefaultPrefix
        if (!$prefix) { continue }
        if ($result.StartsWith($prefix + '\', [System.StringComparison]::OrdinalIgnoreCase) -or
            $result.Equals($prefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            return [string]$entry.Folder + $result.Substring($prefix.Length)
        }
    }

    return $result
}

function Expand-AbyssArgumentList {
    param(
        [array]$ArgumentList,
        [string]$Dir,
        [string]$App,
        [string]$Version,
        [string]$PersistDir,
        [string]$Location,
        [string]$Installer,
        [object[]]$KnownFolders
    )
    if ($null -eq $ArgumentList) { return @() }
    $dir = $Dir
    $app = $App
    $version = $Version
    $persist_dir = $PersistDir
    $location = if ($Location) { Expand-AbyssSpecialPath -Path $Location -KnownFolders $KnownFolders } else { '' }
    $installer = $Installer
    $result = @()
    foreach ($arg in @($ArgumentList)) {
        if ($null -eq $arg) { continue }
        $result += $ExecutionContext.InvokeCommand.ExpandString([string]$arg)
    }
    return $result
}

function Get-AbyssAppCurrentDir {
    param([string]$AppDir)
    if (!$AppDir -or ![System.IO.Directory]::Exists($AppDir)) { return $null }

    $noJunction = $false
    if (Get-Command get_config -ErrorAction SilentlyContinue) {
        try { $noJunction = [bool](get_config NO_JUNCTION) } catch { }
    }

    $current = [System.IO.Path]::Combine($AppDir, 'current')
    if (!$noJunction -and (Test-AbyssPath -Path $current)) {
        return $current
    }

    $candidates = @()
    try {
        $candidates = @(Get-ChildItem -LiteralPath $AppDir -Directory -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -ne 'current' -and $_.Name -notlike '_*.old*' } |
            ForEach-Object {
                $stampSource = [System.IO.Path]::Combine($_.FullName, 'scoop-install.json')
                if (![System.IO.File]::Exists($stampSource)) { $stampSource = [System.IO.Path]::Combine($_.FullName, 'manifest.json') }
                if (![System.IO.File]::Exists($stampSource)) { $stampSource = [System.IO.Path]::Combine($_.FullName, 'scoop-manifest.json') }
                if (![System.IO.File]::Exists($stampSource)) { return }
                [pscustomobject]@{
                    Dir   = $_.FullName
                    Stamp = (Get-Item -LiteralPath $stampSource -Force).LastWriteTimeUtc
                }
            } | Sort-Object -Property Stamp)
    }
    catch { }

    if ($candidates.Count -gt 0) {
        return $candidates[-1].Dir
    }
    if (Test-AbyssPath -Path $current) {
        return $current
    }
    return $null
}

function ConvertTo-AbyssRelativePath {
    param(
        [string]$Path,
        [string]$Replacement = '',
        [string]$HomeDir = $HOME,
        [object[]]$KnownFolders
    )

    if ($null -eq $Path) {
        return ''
    }

    $folders = if ($null -ne $KnownFolders) { $KnownFolders } else { Get-AbyssKnownFolderEntries -HomeDir $HomeDir }
    foreach ($entry in $folders) {
        $folder = [string]$entry.Folder
        if (!$folder) { continue }
        if ($Path.StartsWith($folder + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
            $relative = [string]$entry.Name + $Path.Substring($folder.Length)
            $relative = $relative.TrimStart('\', '/')
            if (!$Replacement) { return $relative }
            return [System.IO.Path]::Combine($Replacement, $relative)
        }
    }

    $relative = $Path
    $homePrefix = $HomeDir.TrimEnd('\', '/') + '\'
    if ($relative.StartsWith($homePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        $relative = $relative.Substring($homePrefix.Length)
    }
    else {
        $relative = $relative -replace '^[a-zA-Z]:', ''
    }
    $relative = $relative.TrimStart('\', '/')
    if (!$Replacement) { return $relative }
    return [System.IO.Path]::Combine($Replacement, $relative)
}
