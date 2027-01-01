# Summary: Restore Abyss/Margin persistence without reinstalling apps.
# Usage: scoop restore [app ... | *] [--align-v1] [--dry-run] [--global] [--system-links] [--root PATH]
#Requires -Version 5.1

$ErrorActionPreference = 'Stop'
$dryRun = $false
$alignV1 = $false
$globalScope = $false
$systemLinks = $false
$names = @()
$rootOverride = $null
for ($i = 0; $i -lt $args.Count; $i++) {
    switch ($args[$i]) {
        '--align-v1' { $alignV1 = $true }
        '--dry-run' { $dryRun = $true }
        '--global' { $globalScope = $true }
        '--system-links' { $systemLinks = $true }
        '--root' {
            $i++
            if ($i -ge $args.Count) { throw '--root needs a path' }
            $rootOverride = $args[$i]
        }
        { $_ -in '-h', '--help', '/?' } {
            Write-Host 'Usage: scoop restore [app ... | *] [--align-v1] [--dry-run] [--global] [--system-links] [--root PATH]'
            Write-Host '--align-v1 only adds missing v1 link metadata for verified legacy installs.'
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
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if ($globalScope -and !$dryRun -and !$isAdmin) { throw '--global requires administrator rights' }
$internal = "$PSScriptRoot\..\util\version\2\internal"
. "$internal\core.ps1"
. "$internal\fs.ps1"
. "$internal\link.ps1"
. "$internal\state.ps1"
. "$PSScriptRoot\..\scripts\migration\links.ps1"
# Supply just the setting used by Get-AbyssAppCurrentDir outside Scoop.
function get_config($Key) { if ($Key -eq 'no_junction') { return $config.no_junction } }
$knownFolders = @(Get-AbyssKnownFolderEntries)
$persistRoot = Join-Path $root 'persist'
$sharedRoot = Join-Path $persistRoot '@abgox.abyss'
$legacyRoot = Join-Path $persistRoot 'abgox.abyss'
$issues = New-Object System.Collections.Generic.List[string]
$links = @{}
$variables = @{}
$paths = @{}

function Report-Issue([string]$Message) {
    $issues.Add($Message)
    Write-Warning $Message
}
function Full-Path([string]$Path) {
    if (!$Path -or $Path -notmatch '^[A-Za-z]:\\' -or $Path.Substring(2) -match '[:*?]|(^|[\\/])\.{1,2}([\\/]|$)') {
        throw "Not an absolute local path or contains traversal: $Path"
    }
    [IO.Path]::GetFullPath($Path).TrimEnd('\')
}
function Read-Json([string]$Path) {
    Assert-PlainAncestors $Path
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ($raw -notmatch '^\s*\{') { throw "Expected a JSON object: $Path" }
    $raw | ConvertFrom-Json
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
    foreach ($folder in $knownFolders) {
        if (Test-AbyssPathPrefix $result $folder.DefaultPrefix) {
            return $folder.Folder + $result.Substring($folder.DefaultPrefix.Length)
        }
    }
    return $result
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

function Assert-PlainAncestors([string]$Path) {
    for ($ancestor = $Path; $ancestor; $ancestor = Split-Path $ancestor -Parent) {
        try { $node = Get-Item -LiteralPath $ancestor -Force -ErrorAction Stop }
        catch [System.Management.Automation.ItemNotFoundException] { continue }
        if ($node -and ($node.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Reparse point left untouched: $ancestor" }
    }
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
    try {
        $current = Get-AbyssAppCurrentDir $entry.FullName
        if (!$current) { if ($names -notcontains '*') { Report-Issue "No current install for $app" }; continue }
        $targetDir = Get-AbyssLinkTargetPath $current
        $versionDir = if ($targetDir) { Full-Path $targetDir } else { $current }
        if ((Split-Path $versionDir -Parent) -ne $entry.FullName) { throw "Unexpected current target: $versionDir" }
        Assert-PlainAncestors $versionDir
        $manifestPath = @('scoop-manifest.json', 'manifest.json') | ForEach-Object { Join-Path $versionDir $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if (!$manifestPath) { if ($names -notcontains '*') { Report-Issue "No current manifest for $app" }; continue }
        $installPath = @('scoop-install.json', 'install.json') | ForEach-Object { Join-Path $versionDir $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        $install = if ($installPath) { Read-Json $installPath } else { [pscustomobject]@{} }
        $snapshots = @(Get-ChildItem -LiteralPath $versionDir -File -Filter 'abgox-abyss-A-New-Link*.json')
        $statePath = Get-AbyssStatePath -Dir $versionDir
        $marker = Join-Path $versionDir 'abgox-abyss.json'
        $hasState = Test-Path -LiteralPath $statePath
        if ($install.bucket -notin 'margin', 'abyss') {
            if ($alignV1 -or (!$hasState -and !$snapshots.Count -and !(Test-Path -LiteralPath $marker))) {
                if ($names -notcontains '*') { Write-Host "Skipping non-Abyss app: $app" }
                continue
            }
        }
        $state = if ($hasState) { Read-Json $statePath }
        if ($hasState -and [string]$state.version -notin '1', '2') { throw "Unknown state version: $statePath" }
        if ($alignV1 -and $state.version -eq 2) { Write-Host "Keeping existing v2 state for $app"; continue }
        $manifest = Read-Json $manifestPath
        if ($alignV1) {
            if (!$snapshots.Count -and !$manifest.link) { continue }
            if ($manifest.abyss -or [string](Read-Json $marker).version -ne '1') { throw "Expected a v1 installation: $versionDir" }
        }
        Write-Host "Inspecting $app"
        $privateRoot = Join-Path $persistRoot $app
        $context = @{
            home = $HOME; dir = $versionDir; original_dir = $versionDir; persist_dir = $privateRoot
            scoopdir = $localRoot; globaldir = $globalRoot; app = $app; version = $manifest.version
            architecture = $install.architecture; bucket = $install.bucket; bucketsdir = (Join-Path $localRoot 'buckets')
        }
        if ($state.version -eq 1 -and $manifest.abyss) { throw 'Version 1 state with a v2 manifest' }
        $v2 = $state.version -eq 2 -or $manifest.abyss
        $linkValues = if ($v2) { $manifest.abyss.link } else { $manifest.link }
        $declared = @(foreach ($value in $linkValues) { Full-Path (Resolve-Value $value $context) })
        $records = @(Get-RestoreLinks $state $snapshots)
        if ($alignV1 -and $hasState) {
            $original = @(Get-RestoreLinks $null $snapshots)
            if (!$original.Count -or $records.Count -ne $original.Count -or
                (Compare-Object $original $records -Property Section, Source, Target)) {
                throw "Existing v1 state and snapshots disagree: $statePath"
            }
        }
        if ($declared.Count -and !$records.Count) { throw 'No saved link records; review installed manifest manually' }
        foreach ($record in $records) {
            $source = Full-Path $record.Source
            $target = Full-Path $record.Target
            if (Test-AbyssPathPrefix $source $current) { $source = $versionDir + $source.Substring($current.Length) }
            if ($source -in $HOME, $versionDir, $root, $env:ProgramData) { throw "Unsafe link source: $source" }
            $inApp = Test-AbyssPathPrefix $source $versionDir
            $system = !$inApp -and !(Test-AbyssPathPrefix $source $HOME)
            if ($system -and (!(Test-AbyssPathPrefix $source $env:ProgramData) -or $source -notin $declared)) { throw "Undeclared or unsupported link outside current profile/app: $source" }
            if ((Test-AbyssPathPrefix $source $root) -and !$inApp) { throw "Link source inside another Scoop directory: $source" }
            if ($target -in $privateRoot, $sharedRoot, $legacyRoot -or
                (!(Test-AbyssPathPrefix $target $privateRoot) -and !(Test-AbyssPathPrefix $target $sharedRoot) -and !(Test-AbyssPathPrefix $target $legacyRoot))) {
                throw "Link target outside expected persist directories: $target"
            }
            if ($v2 -and $source -notin $declared) { throw "Undeclared v2 link: $source" }
            if ($alignV1 -or $system -or $v2) {
                if ($inApp) {
                    $leaf = $source.Substring($versionDir.Length + 1) -replace '^app\\', ''
                    $expected = @(Join-Path $privateRoot $leaf)
                } else {
                    $leaf = ConvertTo-AbyssRelativePath -Path $source -KnownFolders $knownFolders
                    $expected = @((Join-Path $sharedRoot $leaf), (Join-Path $legacyRoot $leaf))
                    if (!$system) { $expected += Join-Path $privateRoot $leaf }
                }
                if ($target -notin $expected) { throw "Unexpected link target for $source -> $target" }
            }
            $record.Source = $source
            $record.Target = $target
        }
        if ($alignV1) {
            if (!$records.Count) { throw 'No usable v1 link snapshots' }
            Add-LegacyLinkState $records $declared $statePath $privateRoot $app $hasState
            continue
        }
        foreach ($record in $records) {
            $kind = if ($record.Section -eq 'directories') { 'Junction' } else { 'SymbolicLink' }
            Add-Plan $links $record.Source $record.Target $app $kind
        }
        $shared = if ($v2) { $manifest.abyss.env.shared } else { $manifest.env_set_shared }
        if ($shared) {
            foreach ($property in $shared.PSObject.Properties) {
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
        $manifestPaths = if ($v2) { $manifest.abyss.env.path } else { $manifest.env_add_path_expand }
        foreach ($value in $manifestPaths) {
            if (!$value) { continue }
            try { $declaredPaths += Full-Path (Resolve-Value $value $context) }
            catch { Report-Issue "$app - $($_.Exception.Message)" }
        }
        $pathsToRestore = $declaredPaths
        $pathSnapshot = Join-Path $versionDir 'abgox-abyss-A-Add-Path.json'
        $savedPaths = if ($v2) { $state.env.paths } elseif (Test-Path -LiteralPath $pathSnapshot -PathType Leaf) { (Read-Json $pathSnapshot).Paths }
        if ($savedPaths) {
            $validPaths = @()
            $invalidPath = $false
            foreach ($saved in $savedPaths) {
                $saved = Full-Path $saved
                if ($saved -notin $declaredPaths) { Report-Issue "$app - saved PATH differs from installed declaration: $saved"; $invalidPath = $true; continue }
                $validPaths += $saved
            }
            $pathsToRestore = if ($invalidPath) { @() } else { @($validPaths + $declaredPaths) }
        }
        foreach ($path in $pathsToRestore) {
            # Scoop removes installer-added version-directory entries from ordinary PATH
            # before linking current. Native env_add_path is restored by scoop reset.
            if (!$config.use_isolated_path -and ($path -eq $versionDir -or (Test-AbyssPathPrefix $path $versionDir))) { continue }
            $paths[$path] = $app
        }
        if ($manifest.font -or $manifest.msix -or $manifest.location -or $manifest.abyss.install.method -or $manifest.abyss.location) { Write-Host "Manual review: $app (font/MSIX/external installation)" }
        $customHooks = @($manifest.pre_install) + @($manifest.post_install) | Where-Object {
            $_ -and $_ -notmatch '^\s*(A-Start-Install|A-Complete-Install|A-New-Link|Start-AbyssInstall|Complete-AbyssInstall|\. \$bucketsdir\\.*\\util\\_\.ps1|if \(!\$bucket\) \{.*\})\s*$'
        }
        if ($customHooks) { Write-Host "Manual review: $app (custom install hooks; not executed)" }
    } catch { Report-Issue "$app - $($_.Exception.Message)" }
}

if ($alignV1) {
    Write-Host "Link metadata $(if ($dryRun) { 'preview' } else { 'finished' }): $($issues.Count) issue(s)."
    if ($issues.Count) { exit 1 }
    exit 0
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
        $actual = Resolve-AbyssPathViaLinks $source $verifiedLinks
        if ($actual -eq $target) { continue }
        if ($actual -ne $source) { throw "Nested link conflicts with parent: $source" }
        $parent = Split-Path $source -Parent
        Assert-PlainAncestors $parent
        try { $existing = Get-Item -LiteralPath $source -Force -ErrorAction Stop }
        catch [System.Management.Automation.ItemNotFoundException] { $existing = $null }
        if ($existing) {
            if ($existing.LinkType -eq $item.Kind -and (Test-AbyssLinkPointsTo $source $target)) {
                if ($item.Kind -eq 'Junction') { $verifiedLinks += @{ Path = $source; Target = $target } }
                continue
            }
            throw "Existing path left untouched: $source"
        }
        if ((Test-AbyssPathPrefix $source $env:ProgramData) -and !(Test-AbyssPathPrefix $source $appsRoot) -and !(Test-AbyssPathPrefix $source $persistRoot)) {
            if (!$systemLinks) { throw "System link requires --system-links: $source" }
            if (!$dryRun -and !$isAdmin) { throw "System link requires same-user elevation: $source" }
        }
        Write-Host "$(if ($dryRun) { 'Would create' } else { 'Creating' }) $($item.Kind): $source -> $target"
        if (!$dryRun) {
            Ensure-AbyssDirectory $parent
            New-Item -ItemType $item.Kind -Path $source -Target $target | Out-Null
        }
        if ($item.Kind -eq 'Junction') { $verifiedLinks += @{ Path = $source; Target = $target } }
    } catch { Report-Issue "$($item.Owner) - $($_.Exception.Message)" }
}
# Use Scoop's registry helpers to preserve expandable PATH entries and broadcast changes.
if ($variables.Count -or $paths.Count) {
    $scoopCore = Get-AbyssAppCurrentDir (Join-Path $localRoot 'apps\scoop')
    $systemLib = if ($scoopCore) { Join-Path $scoopCore 'lib\system.ps1' }
    if (!$systemLib -or !(Test-Path -LiteralPath $systemLib -PathType Leaf)) {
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
