function Get-AbyssStringArray {
    param($Value)
    if ($null -eq $Value) { return @() }
    if ($Value -is [string]) {
        if ($Value -eq '') { return @() }
        return @($Value)
    }
    return @($Value | Where-Object { $null -ne $_ })
}

function Get-AbyssSharedEnvData {
    param($Manifest)
    $raw = Get-AbyssField -Manifest $Manifest -Path 'abyss.env.shared'
    $result = @{}
    if ($null -eq $raw) { return $result }
    if ($raw -is [System.Collections.IDictionary]) {
        foreach ($key in $raw.Keys) { $result[$key] = $raw[$key] }
    }
    else {
        foreach ($prop in $raw.PSObject.Properties) { $result[$prop.Name] = $prop.Value }
    }
    return $result
}

function Get-AbyssEntryProperty {
    param($Entry, [string]$Name)
    if ($null -eq $Entry) { return $null }
    if ($Entry -is [System.Collections.IDictionary]) {
        if ($Entry.Contains($Name)) { return $Entry[$Name] }
        return $null
    }
    $prop = $Entry.PSObject.Properties[$Name]
    if ($prop) { return $prop.Value }
    return $null
}

function Set-AbyssEnvironmentVariable {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [AllowNull()]
        [string]$Value,
        [bool]$Global
    )
    $target = if ($Global) { 'Machine' } else { 'User' }
    [Environment]::SetEnvironmentVariable($Name, $Value, $target)
    if ($null -eq $Value) {
        Remove-Item -LiteralPath "env:\$Name" -ErrorAction SilentlyContinue
    }
    else {
        [Environment]::SetEnvironmentVariable($Name, $Value, 'Process')
    }
}

function Set-AbyssSharedEnv {
    param(
        $Manifest,
        [bool]$Global,
        [object[]]$KnownFolders
    )
    $entries = Get-AbyssSharedEnvData -Manifest $Manifest
    foreach ($name in $entries.Keys) {
        $entry = $entries[$name]
        $rawValue = Get-AbyssEntryProperty -Entry $entry -Name 'value'
        if ($null -eq $rawValue) { continue }
        $location = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.location')
        $value = Expand-AbyssSpecialPath -Path ([string]$rawValue) -KnownFolders $KnownFolders -Location $location
        $messageName = if ($Global) { 'env.setting.system' } else { 'env.setting.user' }
        Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name $messageName -Arguments @{ name = $name; value = $value })
        Set-AbyssEnvironmentVariable -Name $name -Value $value -Global $Global
    }
}

function Test-AbyssSharedEnvKeep {
    param(
        [string[]]$Owners,
        [string]$App,
        [string[]]$Roots
    )
    if ($null -eq $Owners) { return $false }
    foreach ($owner in @($Owners)) {
        if ([string]::IsNullOrWhiteSpace($owner)) { continue }
        if ([string]::Equals($owner, $App, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        foreach ($root in @($Roots)) {
            if (!$root) { continue }
            $appDir = [System.IO.Path]::Combine($root, 'apps', $owner)
            if (![System.IO.Directory]::Exists($appDir)) { continue }
            $currentDir = Get-AbyssAppCurrentDir -AppDir $appDir
            if (!$currentDir) { continue }
            if ([System.IO.File]::Exists([System.IO.Path]::Combine($currentDir, 'scoop-manifest.json')) -or
                [System.IO.File]::Exists([System.IO.Path]::Combine($currentDir, 'manifest.json'))) {
                return $true
            }
        }
    }
    return $false
}

function Remove-AbyssSharedEnv {
    param(
        $Manifest,
        [bool]$Global,
        [string[]]$Roots,
        [string]$App
    )
    $entries = Get-AbyssSharedEnvData -Manifest $Manifest
    foreach ($name in $entries.Keys) {
        $entry = $entries[$name]
        $owners = @(Get-AbyssEntryProperty -Entry $entry -Name 'owner')
        if (Test-AbyssSharedEnvKeep -Owners $owners -App $App -Roots $Roots) {
            continue
        }
        $messageName = if ($Global) { 'env.removing.system' } else { 'env.removing.user' }
        Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name $messageName -Arguments @{ name = $name })
        Set-AbyssEnvironmentVariable -Name $name -Value $null -Global $Global
    }
}

function Set-AbyssProcessEnvFromManifest {
    param(
        $Manifest,
        [object[]]$KnownFolders
    )
    $raw = Get-AbyssField -Manifest $Manifest -Path 'env_set'
    if ($null -eq $raw) { return }
    $entries = @{}
    if ($raw -is [System.Collections.IDictionary]) {
        foreach ($key in $raw.Keys) { $entries[$key] = $raw[$key] }
    }
    else {
        foreach ($prop in $raw.PSObject.Properties) { $entries[$prop.Name] = $prop.Value }
    }
    foreach ($name in $entries.Keys) {
        $value = Expand-AbyssSpecialPath -Path ([string]$entries[$name]) -KnownFolders $KnownFolders
        [Environment]::SetEnvironmentVariable($name, $value, 'Process')
    }
}

function Resolve-AbyssPathEnvVarName {
    param(
        $ConfigValue,
        [string]$Fallback = 'PATH'
    )
    if ($ConfigValue -is [string] -and $ConfigValue) {
        return $ConfigValue.ToUpperInvariant()
    }
    if ($ConfigValue -eq $true) {
        return 'SCOOP_PATH'
    }
    if ($Fallback) { return $Fallback }
    return 'PATH'
}

function Get-AbyssScoopConfigSetting {
    param([string]$Name)
    $result = @{ Found = $false; Value = $null }
    if (Get-Command get_config -ErrorAction SilentlyContinue) {
        try {
            $result.Value = get_config $Name
            $result.Found = $true
            return $result
        }
        catch { }
    }
    $config = Get-Variable -Name scoopConfig -ValueOnly -ErrorAction SilentlyContinue
    if ($null -ne $config) {
        if ($config -is [System.Collections.IDictionary]) {
            foreach ($key in $config.Keys) {
                if ([string]::Equals([string]$key, $Name, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $result.Value = $config[$key]
                    $result.Found = $true
                    return $result
                }
            }
        }
        else {
            $prop = $config.PSObject.Properties[$Name]
            if ($prop) {
                $result.Value = $prop.Value
                $result.Found = $true
                return $result
            }
        }
    }
    return $result
}

function Get-AbyssPathEnvVarName {
    $fallback = 'PATH'
    $scoopPathVar = Get-Variable -Name scoopPathEnvVar -ValueOnly -ErrorAction SilentlyContinue
    if ($scoopPathVar) { $fallback = [string]$scoopPathVar }

    $setting = Get-AbyssScoopConfigSetting -Name 'USE_ISOLATED_PATH'
    if ($setting.Found) {
        return (Resolve-AbyssPathEnvVarName -ConfigValue $setting.Value -Fallback $fallback)
    }
    return $fallback
}

function Get-AbyssPathVariableValue {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [bool]$Global
    )
    $target = if ($Global) { 'Machine' } else { 'User' }
    $value = [Environment]::GetEnvironmentVariable($Name, $target)
    if ($null -eq $value) { return '' }
    return [string]$value
}

function Set-AbyssPathVariableValue {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [AllowNull()]
        [string]$Value,
        [bool]$Global
    )
    if (Get-Command Set-EnvVar -ErrorAction SilentlyContinue) {
        Set-EnvVar -Name $Name -Value $Value -Global:$Global -Quiet
        return
    }
    $target = if ($Global) { 'Machine' } else { 'User' }
    [Environment]::SetEnvironmentVariable($Name, $Value, $target)
}

function Get-AbyssSystemPathEntries {
    param(
        [bool]$Global,
        [string]$Name = 'PATH'
    )
    $raw = Get-AbyssPathVariableValue -Name $Name -Global $Global
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    return @($raw -split ';' | Where-Object { $_ -and $_.Trim() -ne '' })
}

function Set-AbyssSystemPathEntries {
    param(
        [string[]]$Entries,
        [bool]$Global,
        [string]$Name = 'PATH'
    )
    $value = (@($Entries | Where-Object { $_ }) -join ';')
    Set-AbyssPathVariableValue -Name $Name -Value $value -Global $Global
}

function Get-AbyssProcessPathEntries {
    $raw = [Environment]::GetEnvironmentVariable('PATH', 'Process')
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    return @($raw -split ';' | Where-Object { $_ -and $_.Trim() -ne '' })
}

function Set-AbyssProcessPathEntries {
    param([string[]]$Entries)
    $value = (@($Entries | Where-Object { $_ }) -join ';')
    [Environment]::SetEnvironmentVariable('PATH', $value, 'Process')
}

function Add-AbyssProcessPathEntries {
    param([string[]]$PathEntries)
    $expanded = @()
    foreach ($item in @($PathEntries)) {
        if (!$item) { continue }
        $text = [Environment]::ExpandEnvironmentVariables([string]$item)
        foreach ($part in @($text -split ';')) {
            if ($part -and $part.Trim() -ne '') { $expanded += $part }
        }
    }
    if ($expanded.Count -eq 0) { return }
    $current = @(Get-AbyssProcessPathEntries)
    $existing = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $current) { if ($entry) { [void]$existing.Add($entry) } }
    $toAdd = @()
    foreach ($entry in $expanded) {
        if ($existing.Add($entry)) { $toAdd += $entry }
    }
    if ($toAdd.Count -eq 0) { return }
    Set-AbyssProcessPathEntries -Entries (@($toAdd) + @($current))
}

function Remove-AbyssProcessPathEntries {
    param([string[]]$PathEntries)
    $expanded = @()
    foreach ($item in @($PathEntries)) {
        if (!$item) { continue }
        $text = [Environment]::ExpandEnvironmentVariables([string]$item)
        foreach ($part in @($text -split ';')) {
            if ($part -and $part.Trim() -ne '') { $expanded += $part }
        }
    }
    if ($expanded.Count -eq 0) { return }
    $removeSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($entry in $expanded) { [void]$removeSet.Add($entry) }
    $current = @(Get-AbyssProcessPathEntries)
    $remaining = @($current | Where-Object { $_ -and !$removeSet.Contains($_) })
    Set-AbyssProcessPathEntries -Entries $remaining
}

function Add-AbyssPathVariableEntries {
    param(
        [string]$Name,
        [string[]]$Paths,
        [bool]$Global
    )
    $current = @(Get-AbyssSystemPathEntries -Global $Global -Name $Name)
    $toAdd = @(Get-AbyssPathEntriesToAdd -CurrentEntries $current -Paths $Paths)
    if ($toAdd.Count -eq 0) { return @() }
    if (Get-Command Add-Path -ErrorAction SilentlyContinue) {
        Add-Path -Path $toAdd -TargetEnvVar $Name -Global:$Global
    }
    else {
        Set-AbyssSystemPathEntries -Entries (@($toAdd) + @($current)) -Global $Global -Name $Name
    }
    Add-AbyssProcessPathEntries -PathEntries $toAdd
    return $toAdd
}

function Get-AbyssPathEntriesToAdd {
    param(
        [string[]]$CurrentEntries,
        [string[]]$Paths
    )
    $existing = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($item in @($CurrentEntries)) {
        if ($item) { [void]$existing.Add($item) }
    }
    $added = @()
    foreach ($path in @($Paths)) {
        if (!$path) { continue }
        if ($existing.Add($path)) { $added += $path }
    }
    return $added
}

function Get-AbyssDefaultPathProtectionEntries {
    $entries = @()
    $entries += [System.IO.Path]::Combine($HOME, '.local', 'bin')
    if ($env:APPDATA) { $entries += [System.IO.Path]::Combine($env:APPDATA, 'local', 'bin') }
    if ($env:LOCALAPPDATA) {
        $entries += [System.IO.Path]::Combine($env:LOCALAPPDATA, 'bin')
        $entries += [System.IO.Path]::Combine($env:LOCALAPPDATA, 'Microsoft', 'WindowsApps')
    }
    return $entries
}

function Get-AbyssPathEntriesToRemove {
    param(
        [string[]]$CurrentEntries,
        [string[]]$PathsToRemove,
        [string[]]$ProtectedEntries
    )
    $removeSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($p in @($PathsToRemove)) {
        if ($p) { [void]$removeSet.Add($p) }
    }
    foreach ($p in @($ProtectedEntries)) {
        if ($p) { [void]$removeSet.Remove($p) }
    }
    $result = @()
    foreach ($entry in @($CurrentEntries)) {
        if ($entry -and !$removeSet.Contains($entry)) {
            $result += $entry
        }
    }
    return $result
}

function Add-AbyssPath {
    param(
        $Manifest,
        [bool]$Global,
        [string]$StatePath,
        [object[]]$KnownFolders
    )
    $rawPaths = Get-AbyssField -Manifest $Manifest -Path 'abyss.env.path'
    $items = Get-AbyssStringArray -Value $rawPaths
    if ($items.Count -eq 0) { return }
    $location = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.location')

    $resolvedPaths = @()
    foreach ($item in $items) {
        $p = Expand-AbyssSpecialPath -Path ([string]$item) -KnownFolders $KnownFolders -Location $location
        if (![System.IO.Path]::IsPathRooted($p)) {
            throw (Get-AbyssMessage -Name 'env.path.notAbsolute' -Arguments @{ path = $item } -DocsPath 'features/environment')
        }
        $resolvedPaths += [System.IO.Path]::GetFullPath($p)
    }
    $resolvedPaths = @($resolvedPaths | Select-Object -Unique)

    $envVarName = Get-AbyssPathEnvVarName
    $toAdd = @()
    if ($envVarName -ne 'PATH') {
        $stored = Get-AbyssPathVariableValue -Name $envVarName -Global $Global
        if ($stored) {
            [Environment]::SetEnvironmentVariable($envVarName, $stored, 'Process')
        }
        else {
            [Environment]::SetEnvironmentVariable($envVarName, $null, 'Process')
        }
        if (Get-Command Add-Path -ErrorAction SilentlyContinue) {
            Add-Path -Path ('%' + $envVarName + '%') -Global:$Global
        }
        else {
            $pathEntries = @(Get-AbyssSystemPathEntries -Global $Global -Name 'PATH')
            $pattern = '%' + $envVarName + '%'
            if ($pathEntries -notcontains $pattern) {
                Set-AbyssSystemPathEntries -Entries (@($pattern) + @($pathEntries)) -Global $Global -Name 'PATH'
            }
            Add-AbyssProcessPathEntries -PathEntries @($pattern)
        }
    }

    $toAdd = @(Add-AbyssPathVariableEntries -Name $envVarName -Paths $resolvedPaths -Global $Global)
    if ($toAdd.Count -eq 0) { return }

    if ($StatePath) {
        Update-AbyssState -Path $StatePath -Update {
            param($s)
            if (!$s.ContainsKey('env') -or $s['env'] -isnot [System.Collections.IDictionary]) {
                $s['env'] = @{ paths = @() }
            }
            $existing = @($s['env']['paths'])
            foreach ($p in $toAdd) {
                if ($existing -notcontains $p) { $existing += $p }
            }
            $s['env']['paths'] = @($existing)
            return $s
        } | Out-Null
    }
}

function Remove-AbyssPathVariableEntries {
    param(
        [string]$Name,
        [string[]]$Paths,
        [bool]$Global
    )
    $current = @(Get-AbyssSystemPathEntries -Global $Global -Name $Name)
    $remaining = @(Get-AbyssPathEntriesToRemove -CurrentEntries $current -PathsToRemove $Paths -ProtectedEntries @())
    if (@($remaining).Count -ne @($current).Count) {
        if (Get-Command Remove-Path -ErrorAction SilentlyContinue) {
            Remove-Path -Path $Paths -TargetEnvVar $Name -Global:$Global -Quiet
        }
        else {
            Set-AbyssSystemPathEntries -Entries $remaining -Global $Global -Name $Name
        }
    }
    Remove-AbyssProcessPathEntries -PathEntries $Paths
}

function Remove-AbyssPath {
    param(
        [string]$StatePath,
        [bool]$Global
    )
    if (!$StatePath) { return }
    $state = Read-AbyssState -Path $StatePath
    if ($null -eq $state -or !$state.ContainsKey('env') -or $state['env'] -isnot [System.Collections.IDictionary]) {
        return
    }
    $paths = @($state['env']['paths'])
    if ($paths.Count -eq 0) { return }

    $protected = @(Get-AbyssDefaultPathProtectionEntries)
    $removePaths = @($paths | Where-Object { $_ -and $_ -notin $protected })
    if ($removePaths.Count -gt 0) {
        Remove-AbyssPathVariableEntries -Name 'PATH' -Paths $removePaths -Global $Global
        $envVarName = Get-AbyssPathEnvVarName
        if ($envVarName -ne 'PATH') {
            Remove-AbyssPathVariableEntries -Name $envVarName -Paths $removePaths -Global $Global
        }
    }

    Update-AbyssState -Path $StatePath -Update {
        param($s)
        if ($s.ContainsKey('env')) {
            $s['env'].Remove('paths')
            if ($s['env'].Keys.Count -eq 0) { $s.Remove('env') }
        }
        return $s
    } | Out-Null
}
