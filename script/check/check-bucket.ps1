#Requires -Version 7.7

param(
    [string]$Root
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($Root)) {
    $Root = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetDirectoryName($PSScriptRoot))
}
$bucketDir = [System.IO.Path]::Combine($Root, 'bucket')
$extraDir = [System.IO.Path]::Combine($Root, 'extra')

$errors = [System.Collections.Generic.List[string]]::new()
$warnings = [System.Collections.Generic.List[string]]::new()

function Add-ValidationError {
    param([Parameter(Mandatory = $true)][string]$Message)
    $errors.Add($Message)
}

function Add-ValidationWarning {
    param([Parameter(Mandatory = $true)][string]$Message)
    $warnings.Add($Message)
}

function Get-ManifestStatus {
    param($Manifest)
    $version = [string]$Manifest['version']
    if ($version -in @('pending', 'deprecated', 'renamed', 'virtual', 'nightly')) {
        return $version
    }
    return 'active'
}

function Test-ActiveStatus {
    param([string]$Status)
    return $Status -notin @('pending', 'deprecated', 'renamed', 'virtual')
}

function ConvertTo-NormalizedRelativePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $normalized = $Path.Trim() -replace '\\', '/'
    while ($normalized.StartsWith('./', [System.StringComparison]::Ordinal)) {
        $normalized = $normalized.Substring(2)
    }
    return $normalized.Trim('/')
}

function Get-LinkExtraRelativePath {
    param(
        [Parameter(Mandatory = $true)][string]$LinkPath
    )

    $path = $LinkPath.Trim()

    if ($path -match '^(?i)\$dir[\\/](?:app[\\/])?(.+)$') {
        return ConvertTo-NormalizedRelativePath $Matches[1]
    }

    if ($path -match '^(?i)\$HOME(?:[\\/](.*))?$') {
        return ConvertTo-NormalizedRelativePath ([string]$Matches[1])
    }

    if ($path -match '^(?i)\$env:USERPROFILE(?:[\\/](.*))?$') {
        return ConvertTo-NormalizedRelativePath ([string]$Matches[1])
    }

    if ($path -match '^(?i)\$env:APPDATA(?:[\\/](.*))?$') {
        $rest = [string]$Matches[1]
        return ConvertTo-NormalizedRelativePath ("AppData\Roaming\$rest")
    }

    if ($path -match '^(?i)\$env:LOCALAPPDATA(?:[\\/](.*))?$') {
        $rest = [string]$Matches[1]
        return ConvertTo-NormalizedRelativePath ("AppData\Local\$rest")
    }

    if ($path -match '^(?i)\$env:PROGRAMDATA(?:[\\/](.*))?$') {
        $rest = [string]$Matches[1]
        return ConvertTo-NormalizedRelativePath ("ProgramData\$rest")
    }

    return ConvertTo-NormalizedRelativePath $path
}

function Test-RelativePathCovered {
    param(
        [string]$EntryPath,
        [string[]]$Targets
    )

    if (!$EntryPath) { return $false }

    foreach ($normalizedTarget in $Targets) {
        if (!$normalizedTarget) { continue }
        if ([string]::Equals($EntryPath, $normalizedTarget, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
        if ($EntryPath.StartsWith($normalizedTarget + '/', [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }
    return $false
}

function Get-ManifestScriptText {
    param($Manifest)
    $parts = [System.Collections.Generic.List[string]]::new()
    foreach ($section in @('pre_install', 'post_install', 'pre_uninstall', 'post_uninstall')) {
        $value = $Manifest[$section]
        if ($null -eq $value) { continue }
        if ($value -is [string]) {
            $parts.Add($value)
            continue
        }
        foreach ($item in $value) {
            if ($null -ne $item) {
                $parts.Add([string]$item)
            }
        }
    }
    return ($parts -join "`n")
}

if (![System.IO.Directory]::Exists($bucketDir)) {
    Write-Error "Bucket directory not found: $bucketDir"
    exit 1
}

$manifests = @{}
$utf8 = [System.Text.Encoding]::UTF8
$manifestFiles = [System.IO.Directory]::GetFiles($bucketDir, '*.json', [System.IO.SearchOption]::AllDirectories)
[Array]::Sort($manifestFiles, [System.StringComparer]::OrdinalIgnoreCase)

foreach ($file in $manifestFiles) {
    $app = [System.IO.Path]::GetFileNameWithoutExtension($file)
    if ($manifests.ContainsKey($app)) {
        Add-ValidationError "[manifest] duplicate manifest name: $app"
        continue
    }
    try {
        $raw = [System.IO.File]::ReadAllText($file, $utf8)
        $json = ConvertFrom-Json -InputObject $raw -AsHashtable -ErrorAction Stop
    }
    catch {
        Add-ValidationError "[manifest] failed to parse $($file): $($_.Exception.Message)"
        continue
    }
    $manifests[$app] = $json
}

$manifestNames = [string[]]@($manifests.Keys)
[Array]::Sort($manifestNames, [System.StringComparer]::OrdinalIgnoreCase)

# Explicit legacy conflicts provided by other buckets. Local IDs still require symmetry.
$external = @{
    'AmN.yasb.Dev' = @('yasb', 'yasb2', 'yasb-dev', 'yasb-preview', 'AmN.yasb', 'AmN.yasb.Preview')
    'HMCL-dev.HMCL' = @('hmcl')
    'jcardama.LeopardWM' = @('leopardwm')
    'jolionlands.wiri' = @('wiri')
}

# Conflict rules
foreach ($app in $manifestNames) {
    $manifest = $manifests[$app]
    $abyss = $manifest['abyss']
    if ($abyss -isnot [System.Collections.IDictionary]) { continue }
    $conflict = $abyss['conflict']
    if ($null -eq $conflict) { continue }

    $names = @($conflict)
    $selfFound = $false
    foreach ($name in $names) {
        if ([string]::Equals([string]$name, $app, [System.StringComparison]::OrdinalIgnoreCase)) {
            $selfFound = $true
            break
        }
    }
    if (!$selfFound) {
        Add-ValidationError "[conflict] $app must include itself in abyss.conflict"
    }

    $isActive = Test-ActiveStatus (Get-ManifestStatus $manifest)
    foreach ($name in $names) {
        $targetName = [string]$name
        if ([string]::IsNullOrWhiteSpace($targetName)) { continue }
        if (!$manifests.ContainsKey($targetName)) {
            if ($targetName -in $external[$app]) { continue }
            Add-ValidationError "[conflict] $app references missing manifest '$targetName'"
            continue
        }
        if (!$isActive) { continue }
        $targetManifest = $manifests[$targetName]
        if (!(Test-ActiveStatus (Get-ManifestStatus $targetManifest))) { continue }

        $targetAbyss = $targetManifest['abyss']
        $targetConflict = if ($targetAbyss -is [System.Collections.IDictionary]) { $targetAbyss['conflict'] } else { $null }
        $targetListsSelf = $false
        if ($null -ne $targetConflict) {
            foreach ($targetItem in @($targetConflict)) {
                if ([string]::Equals([string]$targetItem, $app, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $targetListsSelf = $true
                    break
                }
            }
        }
        if (!$targetListsSelf) {
            Add-ValidationError "[conflict] $app lists '$targetName', but '$targetName' does not list '$app'"
        }
    }
}

# Env shared rules
foreach ($app in $manifestNames) {
    $manifest = $manifests[$app]
    $abyss = $manifest['abyss']
    if ($abyss -isnot [System.Collections.IDictionary]) { continue }
    $envConfig = $abyss['env']
    if ($envConfig -isnot [System.Collections.IDictionary]) { continue }
    $shared = $envConfig['shared']
    if ($shared -isnot [System.Collections.IDictionary]) { continue }

    foreach ($varName in $shared.Keys) {
        $cfg = $shared[$varName]
        if ($cfg -isnot [System.Collections.IDictionary]) { continue }
        $ownerRaw = $cfg['owner']
        if ($null -eq $ownerRaw) { continue }

        $owners = if ($ownerRaw -is [string]) { @($ownerRaw) } else { @($ownerRaw) }
        $selfFound = $false
        foreach ($owner in $owners) {
            $ownerName = [string]$owner
            if ([string]::IsNullOrWhiteSpace($ownerName)) { continue }
            if ([string]::Equals($ownerName, $app, [System.StringComparison]::OrdinalIgnoreCase)) {
                $selfFound = $true
                continue
            }
            if (!$manifests.ContainsKey($ownerName)) {
                Add-ValidationError "[env] ${app}: abyss.env.shared.${varName} references missing manifest '$ownerName'"
                continue
            }
            $ownerManifest = $manifests[$ownerName]
            $ownerAbyss = $ownerManifest['abyss']
            $ownerShared = $null
            if ($ownerAbyss -is [System.Collections.IDictionary]) {
                $ownerEnv = $ownerAbyss['env']
                if ($ownerEnv -is [System.Collections.IDictionary]) { $ownerShared = $ownerEnv['shared'] }
            }
            $ownerCfg = $null
            if ($ownerShared -is [System.Collections.IDictionary] -and $ownerShared.ContainsKey($varName)) {
                $ownerCfg = $ownerShared[$varName]
            }
            if ($ownerCfg -isnot [System.Collections.IDictionary]) {
                Add-ValidationError "[env] ${app}: abyss.env.shared.${varName} lists '$ownerName', but '$ownerName' does not declare the same shared variable"
                continue
            }
            $ownerOwnersRaw = $ownerCfg['owner']
            $ownerListsSelf = $false
            if ($null -ne $ownerOwnersRaw) {
                foreach ($ownerItem in @($ownerOwnersRaw)) {
                    if ([string]::Equals([string]$ownerItem, $app, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $ownerListsSelf = $true
                        break
                    }
                }
            }
            if (!$ownerListsSelf) {
                Add-ValidationError "[env] ${app}: abyss.env.shared.${varName} lists '$ownerName', but '$ownerName' does not list '$app'"
            }
        }
        if (!$selfFound) {
            Add-ValidationError "[env] ${app}: abyss.env.shared.${varName}.owner must include itself"
        }
    }
}

# Renamed rules
$renamedInfo = @{}
foreach ($app in $manifestNames) {
    $manifest = $manifests[$app]
    $abyss = $manifest['abyss']
    if ($abyss -isnot [System.Collections.IDictionary]) { continue }
    $renamed = $abyss['renamed']
    if ($null -eq $renamed) { continue }
    if ($renamed -isnot [System.Collections.IDictionary]) { $renamed = @{} }

    $newName = [string]$renamed['new']
    $oldRaw = $renamed['old']
    $oldNames = [System.Collections.Generic.List[string]]::new()
    if ($oldRaw -is [string]) {
        if (![string]::IsNullOrWhiteSpace($oldRaw)) {
            $oldNames.Add($oldRaw)
        }
    }
    elseif ($null -ne $oldRaw -and $oldRaw -is [System.Collections.IEnumerable]) {
        foreach ($item in $oldRaw) {
            if ($null -eq $item) { continue }
            $value = [string]$item
            if (![string]::IsNullOrWhiteSpace($value)) {
                $oldNames.Add($value)
            }
        }
    }
    $status = Get-ManifestStatus $manifest

    if ([string]::IsNullOrWhiteSpace($newName)) {
        Add-ValidationError "[renamed] $app has an empty abyss.renamed.new"
    }
    if ($oldNames.Count -eq 0) {
        Add-ValidationError "[renamed] $app has no abyss.renamed.old entries"
    }

    $newInOld = $false
    $selfInOld = $false
    foreach ($oldName in $oldNames) {
        if ([string]::Equals($oldName, $newName, [System.StringComparison]::OrdinalIgnoreCase)) {
            $newInOld = $true
        }
        if ([string]::Equals($oldName, $app, [System.StringComparison]::OrdinalIgnoreCase)) {
            $selfInOld = $true
        }
    }
    if ($newInOld) {
        Add-ValidationError "[renamed] ${app}: abyss.renamed.new '$newName' must not equal any abyss.renamed.old entry"
    }

    if ($status -eq 'renamed') {
        if (!$selfInOld) {
            Add-ValidationError "[renamed] $app must include itself in abyss.renamed.old"
        }
    }
    else {
        if (![string]::Equals($newName, $app, [System.StringComparison]::OrdinalIgnoreCase)) {
            Add-ValidationError "[renamed] ${app}: abyss.renamed.new must equal the manifest name '$app'"
        }
    }

    $oldSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($oldName in $oldNames) {
        [void]$oldSet.Add($oldName)
        if (!$manifests.ContainsKey($oldName)) {
            Add-ValidationError "[renamed] $app references missing old manifest '$oldName'"
            continue
        }
        if ((Get-ManifestStatus $manifests[$oldName]) -ne 'renamed') {
            Add-ValidationError "[renamed] ${app}: old manifest '$oldName' must have version 'renamed'"
        }
    }

    $renamedInfo[$app] = @{
        New    = $newName
        Old    = $oldNames.ToArray()
        OldSet = $oldSet
        Status = $status
    }
}

foreach ($app in $manifestNames) {
    if (!$renamedInfo.ContainsKey($app)) { continue }
    if ($renamedInfo[$app].Status -ne 'renamed') { continue }

    $visited = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $chain = [System.Collections.Generic.List[string]]::new()
    $current = $app
    $chainValid = $true

    while ($true) {
        if (!$visited.Add($current)) {
            $cycle = ($chain -join ' -> ') + ' -> ' + $current
            Add-ValidationError "[renamed] $app has a cycle: $cycle"
            $chainValid = $false
            break
        }
        $chain.Add($current)
        if (!$manifests.ContainsKey($current)) {
            Add-ValidationError "[renamed] ${app}: chain target '$current' does not exist"
            $chainValid = $false
            break
        }
        if (!$renamedInfo.ContainsKey($current)) {
            Add-ValidationError "[renamed] ${app}: chain target '$current' has no abyss.renamed declaration"
            $chainValid = $false
            break
        }
        if ($renamedInfo[$current].Status -ne 'renamed') {
            break
        }
        $current = $renamedInfo[$current].New
    }

    if (!$chainValid) { continue }

    $finalName = $chain[$chain.Count - 1]
    $finalStatus = Get-ManifestStatus $manifests[$finalName]
    if ($finalStatus -ne 'active') {
        Add-ValidationError "[renamed] ${app}: final manifest '$finalName' must be active, got '$finalStatus'"
    }
    if (!$renamedInfo.ContainsKey($finalName)) {
        Add-ValidationError "[renamed] ${app}: final manifest '$finalName' has no abyss.renamed declaration"
        continue
    }

    $requiredOld = [System.Collections.Generic.List[string]]::new()
    $requiredSeen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    for ($i = 0; $i -lt $chain.Count - 1; $i++) {
        $name = $chain[$i]
        if ($requiredSeen.Add($name)) {
            $requiredOld.Add($name)
        }
        if ($renamedInfo.ContainsKey($name)) {
            foreach ($oldName in $renamedInfo[$name].Old) {
                if ($requiredSeen.Add($oldName)) {
                    $requiredOld.Add($oldName)
                }
            }
        }
    }
    $requiredArray = $requiredOld.ToArray()
    [Array]::Sort($requiredArray, [System.StringComparer]::OrdinalIgnoreCase)
    $finalOldSet = $renamedInfo[$finalName].OldSet
    foreach ($required in $requiredArray) {
        if ([string]::Equals($required, $finalName, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        if (!$finalOldSet.Contains($required)) {
            Add-ValidationError "[renamed] ${app}: final manifest '$finalName' abyss.renamed.old is missing '$required'"
        }
    }
}

# Deprecated rules
foreach ($app in $manifestNames) {
    $manifest = $manifests[$app]
    $abyss = $manifest['abyss']
    if ($abyss -isnot [System.Collections.IDictionary]) { continue }
    $deprecated = $abyss['deprecated']
    if ($null -eq $deprecated) { continue }

    $status = Get-ManifestStatus $manifest
    if ($status -ne 'deprecated') {
        Add-ValidationError "[deprecated] $app must have version 'deprecated' when abyss.deprecated is set"
    }
    if ($abyss.ContainsKey('renamed') -and $null -ne $abyss['renamed']) {
        Add-ValidationError "[deprecated] $app must not declare both abyss.renamed and abyss.deprecated"
    }
    if ($deprecated -isnot [System.Collections.IDictionary]) {
        Add-ValidationError "[deprecated] $app abyss.deprecated must be an object"
        continue
    }

    $newName = [string]$deprecated['new']
    if ([string]::IsNullOrWhiteSpace($newName)) {
        Add-ValidationError "[deprecated] $app has an empty abyss.deprecated.new"
        continue
    }
    if ([string]::Equals($newName, $app, [System.StringComparison]::OrdinalIgnoreCase)) {
        Add-ValidationError "[deprecated] ${app}: abyss.deprecated.new must not equal the manifest name"
        continue
    }
    if (!$manifests.ContainsKey($newName)) {
        Add-ValidationError "[deprecated] $app references missing successor manifest '$newName'"
        continue
    }
    if ((Get-ManifestStatus $manifests[$newName]) -ne 'active') {
        Add-ValidationError "[deprecated] ${app}: abyss.deprecated.new '$newName' must be an active manifest"
    }
}

# Extra directory rules
if ([System.IO.Directory]::Exists($extraDir)) {
    $canonicalNames = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($name in $manifestNames) {
        $canonicalNames[$name] = $name
    }

    $extraDirs = [System.IO.Directory]::GetDirectories($extraDir)
    $extraDirNames = [string[]]::new($extraDirs.Count)
    for ($i = 0; $i -lt $extraDirs.Count; $i++) {
        $extraDirNames[$i] = [System.IO.Path]::GetFileName($extraDirs[$i])
    }
    [Array]::Sort($extraDirNames, $extraDirs, [System.StringComparer]::OrdinalIgnoreCase)

    for ($d = 0; $d -lt $extraDirs.Count; $d++) {
        $dirPath = $extraDirs[$d]
        $dirName = $extraDirNames[$d]
        $canonicalName = $null
        if (!$canonicalNames.TryGetValue($dirName, [ref]$canonicalName)) {
            Add-ValidationError "[extra] directory '$dirName' has no matching manifest"
            continue
        }
        if (![string]::Equals($canonicalName, $dirName, [System.StringComparison]::Ordinal)) {
            Add-ValidationError "[extra] directory '$dirName' differs in casing from manifest '$canonicalName'"
        }

        $manifest = $manifests[$canonicalName]
        $expectedTargets = [System.Collections.Generic.List[string]]::new()
        $targetSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        $persist = $manifest['persist']
        if ($null -ne $persist) {
            foreach ($item in @($persist)) {
                $target = $null
                if ($item -is [string]) {
                    $target = $item
                }
                elseif ($item -is [System.Collections.IEnumerable]) {
                    $values = @($item)
                    if ($values.Count -ge 2) {
                        $target = [string]$values[1]
                    }
                    elseif ($values.Count -eq 1) {
                        $target = [string]$values[0]
                    }
                }
                if (![string]::IsNullOrWhiteSpace($target)) {
                    $normalized = ConvertTo-NormalizedRelativePath $target
                    if ($normalized -and $targetSet.Add($normalized)) {
                        $expectedTargets.Add($normalized)
                    }
                }
            }
        }

        $abyss = $manifest['abyss']
        if ($abyss -is [System.Collections.IDictionary]) {
            $links = $abyss['link']
            if ($null -ne $links) {
                foreach ($link in @($links)) {
                    if ([string]::IsNullOrWhiteSpace([string]$link)) { continue }
                    $relative = Get-LinkExtraRelativePath -LinkPath ([string]$link)
                    if ($relative -and $targetSet.Add($relative)) {
                        $expectedTargets.Add($relative)
                    }
                }
            }
        }
        $targetArray = $expectedTargets.ToArray()

        $scriptText = Get-ManifestScriptText $manifest
        $extraDirReferenced = $scriptText -match ('(?i)extra[\\/](?:\$app\b|' + [regex]::Escape($canonicalName) + '\b)')

        $extraFiles = [System.IO.Directory]::GetFiles($dirPath, '*', [System.IO.SearchOption]::AllDirectories)
        [Array]::Sort($extraFiles, [System.StringComparer]::OrdinalIgnoreCase)

        foreach ($file in $extraFiles) {
            $relativePath = ConvertTo-NormalizedRelativePath ([System.IO.Path]::GetRelativePath($dirPath, $file))
            if (!$relativePath) { continue }

            if (Test-RelativePathCovered -EntryPath $relativePath -Targets $targetArray) { continue }

            $referencedByScript = $false
            if ($extraDirReferenced) {
                $referencedByScript = $true
            }
            elseif ($scriptText.Length -gt 0) {
                $backslashPath = $relativePath -replace '/', '\'
                $leafName = [System.IO.Path]::GetFileName($relativePath)
                if ($scriptText.IndexOf($relativePath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                    $scriptText.IndexOf($backslashPath, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                    $scriptText.IndexOf($leafName, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $referencedByScript = $true
                }
            }

            if (!$referencedByScript) {
                Add-ValidationWarning "[extra] $canonicalName/$relativePath is not covered by persist/link and is not referenced by manifest scripts"
            }
        }
    }
}

# Redundant stop_process rules: true is equivalent to omitting (default enabled)
foreach ($app in $manifestNames) {
    $manifest = $manifests[$app]
    $abyss = $manifest['abyss']
    if ($abyss -isnot [System.Collections.IDictionary]) { continue }
    $uninstall = $abyss['uninstall']
    if ($uninstall -isnot [System.Collections.IDictionary]) { continue }
    if ($uninstall.ContainsKey('stop_process') -and $uninstall['stop_process'] -is [bool] -and $uninstall['stop_process']) {
        Add-ValidationWarning "[uninstall] ${app}: stop_process: true is redundant because process stopping is enabled by default"
    }
}

foreach ($warning in $warnings) {
    Write-Host "WARN  $warning" -ForegroundColor Yellow
}
foreach ($errorItem in $errors) {
    Write-Host "ERROR $errorItem" -ForegroundColor Red
}

if ($errors.Count -gt 0) {
    Write-Host ''
    Write-Host "Bucket validation failed: $($errors.Count) error(s), $($warnings.Count) warning(s)." -ForegroundColor Red
    exit 1
}

Write-Host "Bucket validation passed ($($manifests.Count) manifest(s), $($warnings.Count) warning(s))." -ForegroundColor Green
exit 0
