# Summary: Restore Abyss/Margin persistence without reinstalling apps.
# Usage: scoop restore [app ... | *] [--dry-run] [--global] [--system-links]
#Requires -Version 5.1

$ErrorActionPreference = 'Stop'
$dryRun = $false
$globalScope = $false
$systemLinks = $false
$names = @()
$rootOverride = $null
for ($i = 0; $i -lt $args.Count; $i++) {
    switch ($args[$i]) {
        '--dry-run' { $dryRun = $true }
        '--global' { $globalScope = $true }
        '--system-links' { $systemLinks = $true }
        '--root' {
            $i++
            if ($i -ge $args.Count) { throw '--root needs a path' }
            $rootOverride = $args[$i]
        }
        { $_ -in '-h', '--help', '/?' } {
            Write-Host 'Usage: scoop restore [app ... | *] [--dry-run] [--global] [--system-links]'
            return
        }
        default {
            if ($_ -like '-*' -or ($_ -ne '*' -and $_ -notmatch '^[\w.+-]+$')) { throw "Invalid app or option: $_" }
            $names += $_
        }
    }
}
if (!$names.Count) { $names = @('*') }

$configHome = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
$configPath = Join-Path $configHome 'scoop\config.json'
$config = if (Test-Path -LiteralPath $configPath -PathType Leaf) {
    Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
} else { [pscustomobject]@{} }
$bucketRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
$localRoot = @($env:SCOOP, $config.root_path, $bucketRoot) | Where-Object { $_ } | Select-Object -First 1
$globalRoot = @($env:SCOOP_GLOBAL, $config.global_path, (Join-Path $env:ProgramData 'scoop')) | Where-Object { $_ } | Select-Object -First 1
$root = if ($rootOverride) { $rootOverride } elseif ($globalScope) { $globalRoot } else { $localRoot }
$root = [IO.Path]::GetFullPath($root).TrimEnd('\')
if ($rootOverride -and !$globalScope) { $localRoot = $root }
if ($rootOverride -and $globalScope) { $globalRoot = $root }
$appsRoot = Join-Path $root 'apps'
if (!(Test-Path -LiteralPath $appsRoot -PathType Container)) { throw "Scoop apps directory not found: $appsRoot" }
if ($globalScope -and !$dryRun) {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw '--global requires administrator rights' }
}
. "$PSScriptRoot\..\util\lib\core.ps1"
. "$PSScriptRoot\..\util\lib\file.ps1"
. "$PSScriptRoot\..\util\lib\system.ps1"
$abgox_abyss = @{ knownFolders = @(A-Get-KnownFolders); isAdmin = (A-Test-Admin) }
$persistRoot = Join-Path $root 'persist'
$sharedRoot = Join-Path $persistRoot '@abgox.abyss'
$issues = New-Object System.Collections.Generic.List[string]
$links = @{}
$variables = @{}
$paths = @{}

function Report-Issue([string]$Message) {
    $issues.Add($Message)
    Write-Warning $Message
}
function Full-Path([string]$Path) {
    if (!$Path -or $Path -notmatch '^[A-Za-z]:\\' -or $Path.Substring(2) -match '[:*?]') { throw "Not an absolute local path: $Path" }
    [IO.Path]::GetFullPath($Path).TrimEnd('\')
}
function Read-Json([string]$Path) {
    Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
}
function Resolve-Value([string]$Value, [hashtable]$Context) {
    # Expand plain variable references only, never execute expressions.
    $result = [regex]::Replace($Value, '\$\{([A-Za-z_][\w]*(?::[A-Za-z_][\w()]+)?)\}|\$([A-Za-z_][\w]*(?::[A-Za-z_][\w]*)?)', {
        param($match)
        $key = if ($match.Groups[1].Success) { $match.Groups[1].Value } else { $match.Groups[2].Value }
        if ($Context.ContainsKey($key)) { return [string]$Context[$key] }
        if ($key -like 'env:*') {
            $v = [Environment]::GetEnvironmentVariable($key.Substring(4))
            if ($null -ne $v) { return $v }
        }
        return $match.Value
    })
    if ($result.Contains('$')) { throw "Unsupported variable or expression: $Value" }
    A-Resolve-KnownFolderPath $result
}
function Add-Plan([hashtable]$Plan, [string]$Key, [string]$Value, [string]$Owner, [string]$Kind) {
    if ($Plan.ContainsKey($Key)) {
        if ($Plan[$Key].Value -cne $Value -or $Plan[$Key].Kind -ne $Kind) {
            $Plan[$Key].Conflict = $true
            Report-Issue "Conflicting $Kind declarations for $Key ($Owner)"
        }
        return
    }
    $Plan[$Key] = @{ Value = $Value; Owner = $Owner; Kind = $Kind; Conflict = $false }
}

$installed = @(Get-ChildItem -LiteralPath $appsRoot -Directory | Where-Object { $_.Name -ne 'scoop' })
if ($names -notcontains '*') {
    foreach ($name in $names) {
        if ($name -notin $installed.Name) { Report-Issue "App not installed: $name" }
    }
    $installed = @($installed | Where-Object { $_.Name -in $names })
}
foreach ($entry in $installed) {
    $app = $entry.Name
    $current = A-Get-AppCurrentDir $entry.FullName -NoJunction ([bool]$config.no_junction)
    $manifestPath = @('manifest.json', 'scoop-manifest.json') | ForEach-Object { Join-Path $current $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (!$manifestPath) { if ($names -notcontains '*') { Report-Issue "No current manifest for $app" }; continue }
    try {
        $manifest = Read-Json $manifestPath
        $installPath = @('install.json', 'scoop-install.json') | ForEach-Object { Join-Path $current $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        $install = if ($installPath) { Read-Json $installPath } else { [pscustomobject]@{} }
        $snapshots = @(Get-ChildItem -LiteralPath $current -File -Filter 'abgox-abyss-A-New-Link*.json')
        if ($install.bucket -notin 'margin', 'abyss' -and !$snapshots.Count -and !(Test-Path -LiteralPath (Join-Path $current 'abgox-abyss.json'))) { if ($names -notcontains '*') { Write-Host "Skipping non-Abyss app: $app" }; continue }
        Write-Host "Inspecting $app"
        $privateRoot = Join-Path $persistRoot $app
        $targetDir = A-Get-LinkTarget $current
        $versionDir = $current
        if ($targetDir) {
            if (![IO.Path]::IsPathRooted($targetDir)) { $targetDir = Join-Path $entry.FullName $targetDir }
            $versionDir = Full-Path $targetDir
        }
        if (!(A-Test-PathPrefix $versionDir $entry.FullName)) { throw "Unexpected current target: $versionDir" }
        $context = @{
            home = $HOME; dir = $versionDir; original_dir = $versionDir; persist_dir = $privateRoot
            scoopdir = $localRoot; globaldir = $globalRoot; app = $app; version = $manifest.version
            architecture = $install.architecture; bucket = $install.bucket; bucketsdir = (Join-Path $localRoot 'buckets')
        }
        foreach ($snapshot in $snapshots) {
            $kind = switch ($snapshot.Name) {
                'abgox-abyss-A-New-LinkDirectory.json' { 'Junction' }
                'abgox-abyss-A-New-LinkFile.json' { 'SymbolicLink' }
                default { $null }
            }
            if (!$kind) { continue }
            $record = Read-Json $snapshot.FullName
            $sources = @($record.LinkPaths)
            $targets = @($record.LinkTargets)
            if ($sources.Count -ne $targets.Count) { Report-Issue "Invalid link record: $($snapshot.FullName)"; continue }
            for ($j = 0; $j -lt $sources.Count; $j++) {
                try {
                    $source = Full-Path $sources[$j]
                    $target = Full-Path $targets[$j]
                    if (A-Test-PathPrefix $source $current) { $source = $versionDir + $source.Substring($current.Length) }
                    if (!(A-Test-PathPrefix $source $HOME) -and !(A-Test-PathPrefix $source $versionDir)) {
                        if (!(A-Test-PathPrefix $source $env:ProgramData)) { throw "Link outside current profile/app: $source" }
                        $declared = @($manifest.link | ForEach-Object { try { Full-Path (Resolve-Value $_ $context) } catch {} })
                        if ($source -notin $declared) { throw "Undeclared system link: $source" }
                        $expected = A-Replace-SpecialFolderPrefix $source $sharedRoot
                        $legacy = A-Replace-SpecialFolderPrefix $source (Join-Path $persistRoot 'abgox.abyss')
                        if ($target -notin $expected, $legacy) { throw "Unexpected system link target: $target" }
                    }
                    if (!(A-Test-PathPrefix $target $privateRoot) -and !(A-Test-PathPrefix $target $sharedRoot) -and !(A-Test-PathPrefix $target (Join-Path $persistRoot 'abgox.abyss'))) { throw "Link target outside expected persist directories: $target" }
                    if ((A-Test-PathPrefix $source $root) -and !(A-Test-PathPrefix $source $versionDir)) { throw "Link source inside another Scoop directory: $source" }
                    Add-Plan $links $source $target $app $kind
                } catch { Report-Issue "$app - $($_.Exception.Message)" }
            }
        }
        if ($manifest.link -and !$snapshots.Count) { Report-Issue "$app - no saved link records; review manifest.link manually" }
        if ($manifest.env_set_shared) {
            foreach ($property in $manifest.env_set_shared.PSObject.Properties) {
                try {
                    $name = $property.Name
                    if ($name -notmatch '^[A-Za-z_][A-Za-z0-9_]*$' -or $name -in @('PATH', 'SCOOP_PATH', 'PSModulePath', $config.use_isolated_path)) { throw "Unsupported shared variable: $name" }
                    $value = Resolve-Value $property.Value.value $context
                    if (!$value) { throw "Missing shared variable value: $name" }
                    Add-Plan $variables $name $value $app 'shared variable'
                } catch { Report-Issue "$app - $($_.Exception.Message)" }
            }
        }
        $declaredPaths = @()
        foreach ($value in @($manifest.env_add_path_expand)) {
            if (!$value) { continue }
            try { $declaredPaths += Full-Path (Resolve-Value $value $context) }
            catch { Report-Issue "$app - $($_.Exception.Message)" }
        }
        $pathsToRestore = $declaredPaths
        $pathSnapshot = Join-Path $current 'abgox-abyss-A-Add-Path.json'
        if (Test-Path -LiteralPath $pathSnapshot -PathType Leaf) {
            $validPaths = @()
            $invalidPath = $false
            foreach ($saved in @((Read-Json $pathSnapshot).Paths)) {
                $saved = Full-Path $saved
                if ($saved -notin $declaredPaths) { Report-Issue "$app - saved PATH differs from installed declaration: $saved"; $invalidPath = $true; continue }
                $validPaths += $saved
            }
            $pathsToRestore = if ($invalidPath) { @() } else { @($validPaths + $declaredPaths) }
        }
        foreach ($path in $pathsToRestore) {
            # Scoop removes installer-added version-directory entries from ordinary PATH
            # before linking current. Native env_add_path is restored by scoop reset.
            if (!$config.use_isolated_path -and ($path -eq $versionDir -or (A-Test-PathPrefix $path $versionDir))) { continue }
            $paths[$path] = $app
        }
        if ($manifest.font -or $manifest.msix -or $manifest.location) { Write-Host "Manual review: $app (font/MSIX/external installation)" }
        $customHooks = @($manifest.pre_install) + @($manifest.post_install) | Where-Object {
            $_ -and $_ -notmatch '^\s*(A-Start-Install|A-Complete-Install|A-New-Link|\. \$bucketsdir\\.*\\util\\_\.ps1|if \(!\$bucket\) \{.*\})\s*$'
        }
        if ($customHooks) { Write-Host "Manual review: $app (custom install hooks; not executed)" }
    } catch { Report-Issue "$app - $($_.Exception.Message)" }
}

function Assert-PlainAncestors([string]$Path) {
    for ($ancestor = $Path; $ancestor; $ancestor = Split-Path $ancestor -Parent) {
        $node = Get-Item -LiteralPath $ancestor -Force -ErrorAction SilentlyContinue
        if ($node -and ($node.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Reparse point left untouched: $ancestor" }
    }
}
$verifiedLinks = @()
foreach ($source in @($links.Keys | Sort-Object { $_.Length })) {
    $item = $links[$source]
    if ($item.Conflict) { continue }
    $target = $item.Value
    try {
        $expectedType = if ($item.Kind -eq 'Junction') { 'Container' } else { 'Leaf' }
        if (!(Test-Path -LiteralPath $target -PathType $expectedType)) { throw "Persisted target missing or wrong type: $target" }
        Assert-PlainAncestors $target
        $source = A-Resolve-ViaLinks $source $verifiedLinks
        if ($source -eq $target) { continue }
        $existing = Get-Item -LiteralPath $source -Force -ErrorAction SilentlyContinue
        if ($existing) {
            if ($existing.LinkType -eq $item.Kind -and (A-Test-LinkPointsTo $source $target)) {
                if ($item.Kind -eq 'Junction') { $verifiedLinks += @{ Path = $source; Target = $target } }
                continue
            }
            throw "Existing path left untouched: $source"
        }
        if ((A-Test-PathPrefix $source $env:ProgramData) -and !(A-Test-PathPrefix $source $appsRoot) -and !(A-Test-PathPrefix $source $persistRoot)) {
            if (!$systemLinks) { throw "System link requires --system-links: $source" }
            if (!$dryRun -and !$abgox_abyss.isAdmin) { throw "System link requires same-user elevation: $source" }
        }
        $parent = Split-Path $source -Parent
        Assert-PlainAncestors $parent
        Write-Host "$(if ($dryRun) { 'Would create' } else { 'Creating' }) $($item.Kind): $source -> $target"
        if (!$dryRun) {
            A-Ensure-Directory $parent
            New-Item -ItemType $item.Kind -Path $source -Target $target | Out-Null
        }
        if ($item.Kind -eq 'Junction') { $verifiedLinks += @{ Path = $source; Target = $target } }
    } catch { Report-Issue "$($item.Owner) - $($_.Exception.Message)" }
}
# Use Scoop's registry helpers to preserve expandable PATH entries and broadcast changes.
if ($variables.Count -or $paths.Count) {
    $scoopCore = A-Get-AppCurrentDir (Join-Path $localRoot 'apps\scoop') -NoJunction ([bool]$config.no_junction)
    $systemLib = Join-Path $scoopCore 'lib\system.ps1'
    if (!(Test-Path -LiteralPath $systemLib -PathType Leaf)) {
        Report-Issue 'Official Scoop system.ps1 is missing; environment restoration skipped'
        $variables = @{}
        $paths = @{}
    } else {
        . $systemLib
    }
}
foreach ($name in @($variables.Keys | Sort-Object)) {
    $item = $variables[$name]
    if ($item.Conflict) { continue }
    try {
        $old = (Get-EnvVar -Name $name -Global:$globalScope)
        if ($old -ceq $item.Value) { continue }
        if ($null -ne $old) { throw "Existing environment variable left untouched: $name" }
        Write-Host "$(if ($dryRun) { 'Would set' } else { 'Setting' }) $name"
        if (!$dryRun) { Set-EnvVar -Name $name -Value $item.Value -Global:$globalScope }
    } catch { Report-Issue "$($item.Owner) - $($_.Exception.Message)" }
}
if ($paths.Count) {
    try {
        $pathName = if ($config.use_isolated_path -is [string]) { $config.use_isolated_path.ToUpperInvariant() } elseif ($config.use_isolated_path) { 'SCOOP_PATH' } else { 'PATH' }
        $old = (Get-EnvVar -Name $pathName -Global:$globalScope)
        $parts = @($old -split ';' | Where-Object { $_ })
        $add = @($paths.Keys | Sort-Object | Where-Object { $_ -notin $parts })
        if ($add.Count) {
            foreach ($path in $add) { Write-Host ("{0} {1}: {2}" -f $(if ($dryRun) { 'Would add' } else { 'Adding' }), $pathName, $path) }
            if (!$dryRun) { Set-EnvVar -Name $pathName -Value (($parts + $add) -join ';') -Global:$globalScope }
        }
        if ($pathName -ne 'PATH') {
            $oldPath = (Get-EnvVar -Name 'PATH' -Global:$globalScope)
            $reference = "%$pathName%"
            if ($reference -notin ($oldPath -split ';')) {
                Write-Host "$(if ($dryRun) { 'Would add' } else { 'Adding' }) PATH reference: $reference"
                if (!$dryRun) { Set-EnvVar -Name 'PATH' -Value ((@($oldPath, $reference) | Where-Object { $_ }) -join ';') -Global:$globalScope }
            }
        }
    } catch { Report-Issue "PATH - $($_.Exception.Message)" }
}
Write-Host "Restore $(if ($dryRun) { 'preview' } else { 'finished' }): $($issues.Count) issue(s). Open a new terminal for environment changes."
if ($issues.Count) { exit 1 }
exit 0

