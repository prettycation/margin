#!/usr/bin/env pwsh
#Requires -Version 7.7

param(
    # Directory holding the generated index files.
    [Parameter(Mandatory)]
    [string]$IndexDir
)

$root = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetDirectoryName($PSScriptRoot))
$bucketDir = [System.IO.Path]::Combine($root, 'bucket')
$extraDir = [System.IO.Path]::Combine($root, 'extra')
$manifests = [System.IO.Directory]::GetFiles($bucketDir, '*.json', [System.IO.SearchOption]::AllDirectories)
$manifestKeys = [string[]]::new($manifests.Count)
for ($i = 0; $i -lt $manifests.Count; $i++) {
    $manifestKeys[$i] = [System.IO.Path]::GetFileNameWithoutExtension($manifests[$i])
}
[Array]::Sort($manifestKeys, $manifests, [System.StringComparer]::OrdinalIgnoreCase)

$scriptSections = @('pre_install', 'post_install', 'pre_uninstall', 'post_uninstall')
$scriptProperties = @('installer', 'uninstaller')

function Add-ScriptParts {
    param(
        $Object,
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.List[string]]$Parts
    )

    if ($Object -isnot [System.Collections.IDictionary]) { return }

    foreach ($section in $scriptSections) {
        $value = $Object[$section]
        if ($null -eq $value) { continue }
        if ($value -is [string]) {
            $Parts.Add($value)
            continue
        }
        foreach ($item in $value) {
            if ($null -ne $item) {
                $Parts.Add([string]$item)
            }
        }
    }

    foreach ($property in $scriptProperties) {
        $container = $Object[$property]
        if ($container -isnot [System.Collections.IDictionary]) { continue }
        $value = $container['script']
        if ($null -eq $value) { continue }
        if ($value -is [string]) {
            $Parts.Add($value)
            continue
        }
        foreach ($item in $value) {
            if ($null -ne $item) {
                $Parts.Add([string]$item)
            }
        }
    }
}

function Get-ManifestScriptText {
    param($Manifest)

    $parts = [System.Collections.Generic.List[string]]::new()
    Add-ScriptParts -Object $Manifest -Parts $parts

    $architecture = $Manifest['architecture']
    if ($architecture -is [System.Collections.IDictionary]) {
        foreach ($archKey in @('64bit', '32bit', 'arm64')) {
            $archObject = $architecture[$archKey]
            if ($null -ne $archObject) {
                Add-ScriptParts -Object $archObject -Parts $parts
            }
        }
    }

    return ($parts -join "`n")
}

function Get-AbyssLinkExtraRelativePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$LinkPath
    )

    if ($LinkPath -match '^(?i)\$dir[\\/](?:app[\\/])?(.+)$') {
        return $Matches[1]
    }

    $expanded = $ExecutionContext.InvokeCommand.ExpandString($LinkPath)
    $knownFolders = @(
        @{ Name = 'Documents'; Folder = [Environment]::GetFolderPath('MyDocuments') }
        @{ Name = 'Desktop'; Folder = [Environment]::GetFolderPath('Desktop') }
        @{ Name = 'Pictures'; Folder = [Environment]::GetFolderPath('MyPictures') }
        @{ Name = 'Music'; Folder = [Environment]::GetFolderPath('MyMusic') }
        @{ Name = 'Videos'; Folder = [Environment]::GetFolderPath('MyVideos') }
    )
    foreach ($entry in $knownFolders) {
        if ($entry.Folder -and $expanded.StartsWith($entry.Folder + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
            return $entry.Name + $expanded.Substring($entry.Folder.Length)
        }
    }
    $homePrefix = $HOME.TrimEnd('\', '/') + '\'
    if ($expanded.StartsWith($homePrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $expanded.Substring($homePrefix.Length)
    }
    return ($expanded -replace '^[a-zA-Z]:', '').TrimStart('\', '/')
}

$jsonManifests = [System.Collections.Generic.List[object]]::new()
$utf8 = [System.Text.Encoding]::UTF8

foreach ($manifestPath in $manifests) {
    $raw = [System.IO.File]::ReadAllText($manifestPath, $utf8)
    $json = ConvertFrom-Json -InputObject $raw -AsHashtable

    $app = [System.IO.Path]::GetFileNameWithoutExtension($manifestPath)
    $abyss = $json['abyss']
    if ($abyss -isnot [System.Collections.IDictionary]) { $abyss = @{} }
    $install = $abyss['install']
    if ($install -isnot [System.Collections.IDictionary]) { $install = @{} }
    $uninstall = $abyss['uninstall']
    if ($uninstall -isnot [System.Collections.IDictionary]) { $uninstall = @{} }
    $update = $abyss['update']
    if ($update -isnot [System.Collections.IDictionary]) { $update = @{} }

    $version = $json['version']
    $status = if ($version -in 'pending', 'renamed', 'deprecated', 'virtual') { $version } else { 'active' }
    $scriptText = Get-ManifestScriptText -Manifest $json

    $tags = [System.Collections.Generic.List[string]]::new()

    ## Persist
    if ($json['persist']) {
        $tags.Add('Persist')
    }

    ## Link
    $isLink = $abyss['link'] -or ($scriptText -match '(?<!#.*)A-New-Link(Directory|File)')
    if ($isLink) {
        $tags.Add('Link')
    }

    ## RequireAdmin
    $requireAdmin = ($abyss['admin'] -eq $true) -or ($scriptText -match '(?<!#.*)A-Require-Admin')
    if ($requireAdmin) {
        $tags.Add('Admin')
    }
    else {
        ## RequireAdminOrDevMode
        $requireAdminOrDevMode = $scriptText -match '(?<!#.*)A-New-LinkFile'
        if (!$requireAdminOrDevMode) {
            foreach ($link in @($abyss['link'])) {
                if (!$link) { continue }
                try {
                    $relative = Get-AbyssLinkExtraRelativePath -LinkPath ([string]$link)
                }
                catch {
                    continue
                }
                if ($relative -and [System.IO.File]::Exists([System.IO.Path]::Combine($extraDir, $app, $relative))) {
                    $requireAdminOrDevMode = $true
                    break
                }
            }
        }
        if ($requireAdminOrDevMode) {
            $tags.Add('AdminOrDevMode')
        }
    }

    ## DenyUpdate
    $denyUpdate = ($update['deny'] -eq $true) -or ($scriptText -match '(?<!#.*)A-Deny-Update')
    if ($denyUpdate) {
        $tags.Add('DenyUpdate')
    }

    ## UninstallManually
    $manual = $uninstall['manual']
    $uninstallManually = ($null -ne $manual -and $manual -ne $false -and $manual -ne '') -or ($scriptText -match '(?<!#.*)A-Uninstall-Manually')
    if ($uninstallManually) {
        $tags.Add('UninstallManually')
    }

    ## NoUpdate
    if (!$json['autoupdate'] -and $version -ne 'nightly') {
        $tags.Add('NoUpdate')
    }

    ## Font
    if ($install['method'] -eq 'font' -or $scriptText -match '(?<!#.*)A-Install-Font') {
        $tags.Add('Font')
    }

    ## PSModule
    if ($json['psmodule']) {
        $tags.Add('PSModule')
    }

    ## Msix
    if ($install['method'] -eq 'msix' -or $scriptText -match '(?<!#.*)A-Install-MsixPackage') {
        $tags.Add('Msix')
    }

    $m = [ordered]@{
        id          = $app
        homepage    = $json['homepage']
        description = $json['description']
        status      = $status
        tags        = $tags.ToArray()
    }
    if ($abyss['renamed']) {
        $m.renamed = $abyss['renamed']
    }
    if ($abyss['deprecated']) {
        $m.deprecated = $abyss['deprecated']
    }
    $jsonManifests.Add($m)
}

$output = ConvertTo-Json -InputObject ([ordered]@{
        count     = $manifests.Count
        manifests = $jsonManifests.ToArray()
    }) -Depth 10
[System.IO.File]::WriteAllText(
    [System.IO.Path]::Combine($IndexDir, 'manifests.json'),
    $output + [Environment]::NewLine,
    [System.Text.UTF8Encoding]::new($false))
