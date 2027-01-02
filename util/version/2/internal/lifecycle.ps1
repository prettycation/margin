function ConvertTo-AbyssArgumentArray {
    param($Value)
    if ($null -eq $Value) { return @() }
    if ($Value -is [string]) {
        if ($Value -eq '') { return @() }
        return @($Value)
    }
    return @($Value)
}

function Assert-AbyssNoConflicts {
    param(
        [string[]]$Apps,
        [string]$App,
        [string[]]$Roots
    )
    if ($null -eq $Apps) { return }
    foreach ($other in @($Apps)) {
        if ([string]::IsNullOrWhiteSpace($other)) { continue }
        if ([string]::Equals($other, $App, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        foreach ($root in @($Roots)) {
            if (!$root) { continue }
            $appDir = [System.IO.Path]::Combine($root, 'apps', $other)
            if ([System.IO.Directory]::Exists($appDir)) {
                throw (Get-AbyssMessage -Name 'conflict' -Arguments @{ app = $App; other = $other } -DocsPath 'tips/conflict')
            }
        }
    }
}

function Assert-AbyssAdminRequirement {
    param($Manifest)
    $admin = Get-AbyssField -Manifest $Manifest -Path 'abyss.admin'
    if ($admin -eq $true -and !(Test-AbyssAdmin)) {
        throw (Get-AbyssMessage -Name 'admin.required' -DocsPath 'tips/admin')
    }
}

function Move-AbyssPersistence {
    param(
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [string[]]$OldNames
    )
    if ($null -eq $OldNames -or $OldNames.Count -eq 0) { return }
    $parent = [System.IO.Path]::GetDirectoryName($PersistDir)
    if (!$parent) { return }
    foreach ($old in @($OldNames)) {
        if ([string]::IsNullOrWhiteSpace($old)) { continue }
        if ([string]::Equals($old, $App, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $oldPath = [System.IO.Path]::Combine($parent, $old)
        if (![System.IO.Directory]::Exists($oldPath)) { continue }
        $hasContent = $false
        try { $hasContent = [bool]([System.IO.Directory]::GetFileSystemEntries($oldPath).Length -gt 0) } catch { }
        if (!$hasContent) { continue }
        $newPath = [System.IO.Path]::Combine($parent, $App)
        if ([System.IO.Directory]::Exists($newPath)) {
            try {
                if ([System.IO.Directory]::GetFileSystemEntries($newPath).Length -gt 0) { break }
                Remove-AbyssTree -Path $newPath
            }
            catch { break }
        }
        Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'persist.migrate' -Arguments @{ old_path = $oldPath; new_path = $newPath })
        Rename-Item -LiteralPath $oldPath -NewName $App -Force -ErrorAction Stop
        break
    }
}

function Get-AbyssInstallMethod {
    param($Manifest)
    $method = Get-AbyssField -Manifest $Manifest -Path 'abyss.install.method'
    if ($null -eq $method) { return $null }
    return ([string]$method).ToLowerInvariant()
}

function Move-AbyssSingleFileExtractTargets {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Manifest,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [array]$Fname
    )

    $extractTo = Get-AbyssField -Manifest $Manifest -Path 'extract_to'
    if ($null -eq $extractTo) { return }
    if ($null -eq $Fname -or @($Fname).Count -eq 0) { return }
    if ((Get-AbyssField -Manifest $Manifest -Path 'innosetup') -eq $true) { return }

    $targets = @($extractTo)
    if ($targets.Count -eq 0) { return }
    $method = Get-AbyssInstallMethod -Manifest $Manifest
    $hasLegacyInstall = $false
    foreach ($line in @(Get-AbyssField -Manifest $Manifest -Path 'pre_install')) {
        if ([string]$line -match '(?<!#.*)A-Install-') {
            $hasLegacyInstall = $true
            break
        }
    }

    $names = @($Fname)
    for ($i = 0; $i -lt $names.Count; $i++) {
        $name = [string]$names[$i]
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        $sourcePath = [System.IO.Path]::Combine($Dir, $name)
        if (![System.IO.File]::Exists($sourcePath)) { continue }

        $extension = [System.IO.Path]::GetExtension($sourcePath).ToLowerInvariant()
        $shouldMove = $false
        if ($extension -in @('.ps1', '.bat', '.cmd')) {
            $shouldMove = $true
        }
        elseif ($extension -eq '.exe' -and !$method -and !$hasLegacyInstall) {
            $shouldMove = $true
        }
        if (!$shouldMove) { continue }

        $relativeTarget = if ($i -lt $targets.Count) { [string]$targets[$i] } else { [string]$targets[$targets.Count - 1] }
        if ([string]::IsNullOrWhiteSpace($relativeTarget)) { continue }
        $destinationDir = [System.IO.Path]::Combine($Dir, $relativeTarget)
        Ensure-AbyssDirectory -Path $destinationDir
        $destinationPath = [System.IO.Path]::Combine($destinationDir, $name)

        Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'path.moving.file' -Arguments @{ path = $sourcePath; destination = $destinationPath })

        $moved = $false
        $lastError = $null
        for ($retry = 0; $retry -lt 5; $retry++) {
            try {
                Move-Item -LiteralPath $sourcePath -Destination $destinationPath -Force -ErrorAction Stop
                $moved = $true
                break
            }
            catch {
                $lastError = $_
                Start-Sleep -Milliseconds 500
            }
        }
        if (!$moved) {
            $errorMessage = if ($lastError) { $lastError.Exception.Message } else { '' }
            throw (Get-AbyssMessage -Name 'path.moveFailed' -Arguments @{ path = $sourcePath; destination = $destinationPath; error = $errorMessage })
        }
    }
}

function Get-AbyssDefaultArgumentParts {
    param(
        [string]$Action,
        [string]$Method,
        [bool]$HasLocation
    )
    $parts = @{
        Silent = @()
        Dir    = @()
    }
    if (!$Method) { return $parts }
    $methodLower = $Method.ToLowerInvariant()
    switch ($Action) {
        'install' {
            switch ($methodLower) {
                'app' {
                    $parts.Silent = @('/S', '/CurrentUser')
                    if (!$HasLocation) { $parts.Dir = @('/D=$dir\app') }
                }
                'inno' {
                    $parts.Silent = @('/SP-', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CurrentUser')
                    $parts.Dir = if ($HasLocation) { @('/Dir="$location"') } else { @('/Dir="$dir\app"') }
                }
                'msi' { $parts.Silent = @('/quiet', '/norestart') }
                'burn' { $parts.Silent = @('/quiet', '/norestart') }
            }
        }
        'uninstall' {
            switch ($methodLower) {
                'app' { $parts.Silent = @('/S') }
                'inno' { $parts.Silent = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') }
                'msi' { $parts.Silent = @('/quiet', '/norestart') }
                'burn' { $parts.Silent = @('/quiet', '/norestart') }
            }
        }
    }
    return $parts
}

function Get-AbyssDeclaredArgumentParts {
    param(
        [object]$Manifest,
        [string]$Path,
        [string]$Action
    )
    $method = Get-AbyssInstallMethod -Manifest $Manifest
    $location = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.location')
    $hasLocation = ![string]::IsNullOrWhiteSpace($location)
    $value = Get-AbyssField -Manifest $Manifest -Path $Path
    $parts = @{
        Silent = @()
        Append = @()
        Dir    = @()
        Method = $method
    }

    if ($null -eq $value) {
        $defaults = Get-AbyssDefaultArgumentParts -Action $Action -Method $method -HasLocation $hasLocation
        $parts.Silent = @($defaults.Silent)
        $parts.Dir = @($defaults.Dir)
        return $parts
    }

    if ($value -is [string]) {
        # [compat] 旧清单格式：argument 为字符串时表示单个字面参数（仅已安装的冻结清单会出现；移除条件：确认不再需要兼容旧安装清单）
        if ($value -ne '') { $parts.Silent = @($value) }
        return $parts
    }

    if ($value -is [System.Collections.IList]) {
        $parts.Silent = @($value)
        return $parts
    }

    # 对象修饰符：scope / append
    $scope = $null
    $appendValue = $null
    if ($value -is [System.Collections.IDictionary]) {
        if ($value.Contains('scope')) { $scope = $value['scope'] }
        if ($value.Contains('append')) { $appendValue = $value['append'] }
    }
    else {
        $scopeProp = $value.PSObject.Properties['scope']
        if ($scopeProp) { $scope = $scopeProp.Value }
        $appendProp = $value.PSObject.Properties['append']
        if ($appendProp) { $appendValue = $appendProp.Value }
    }

    $defaults = Get-AbyssDefaultArgumentParts -Action $Action -Method $method -HasLocation $hasLocation
    $parts.Silent = @($defaults.Silent)
    $parts.Dir = @($defaults.Dir)

    if ($null -ne $scope) {
        $scopeText = [string]$scope
        if ($scopeText -ne 'machine' -or $method -notin @('app', 'inno')) {
            $methodName = if ($method) { $method } else { 'unknown' }
            throw (Get-AbyssMessage -Name 'argument.scopeUnsupported' -Arguments @{ method = $methodName })
        }
        # machine：不追加 /CurrentUser，使用安装器默认作用域
        $parts.Silent = @($parts.Silent | Where-Object { $_ -ne '/CurrentUser' })
    }

    if ($null -ne $appendValue) {
        if ($appendValue -is [string]) {
            if ($appendValue -ne '') { $parts.Append = @($appendValue) }
        }
        elseif ($appendValue -is [System.Collections.IList]) {
            $parts.Append = @($appendValue)
        }
    }

    return $parts
}

function Expand-AbyssDeclaredArguments {
    param(
        [object]$Manifest,
        [string]$Path,
        [ValidateSet('install', 'uninstall')]
        [string]$Action,
        [string]$Dir,
        [string]$App,
        [string]$Version,
        [string]$PersistDir,
        [string]$Installer,
        [object[]]$KnownFolders
    )
    $parts = Get-AbyssDeclaredArgumentParts -Manifest $Manifest -Path $Path -Action $Action
    $silentArgs = @($parts.Silent)
    $appendArgs = @($parts.Append)
    $dirArgs = @($parts.Dir)
    $rawArgs = @($silentArgs) + @($appendArgs) + @($dirArgs)
    if ($rawArgs.Count -eq 0) { return @() }

    $method = $parts.Method
    if ($method -and $method -in @('inno', 'msi', 'burn')) {
        if (!(Test-AbyssLogArguments -Method $method -ArgumentList $rawArgs)) {
            $silentArgs = @(Add-AbyssLogArguments -Method $method -Action $Action -ArgumentList $silentArgs -App $App -Version $Version)
            $rawArgs = @($silentArgs) + @($appendArgs) + @($dirArgs)
        }
    }

    $location = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.location')
    return @(Expand-AbyssArgumentList -ArgumentList $rawArgs -Dir $Dir -App $App -Version $Version -PersistDir $PersistDir -Location $location -Installer $Installer -KnownFolders $KnownFolders)
}

function Initialize-AbyssPersistSeeds {
    param(
        [object]$Manifest,
        [string]$Dir,
        [string]$PersistDir,
        [string]$ExtraDir,
        [string]$HomeDir = $HOME
    )
    if ($null -eq $Manifest) { return }
    $persist = $null
    if ($Manifest -is [System.Collections.IDictionary]) {
        if ($Manifest.Contains('persist')) { $persist = $Manifest['persist'] }
    }
    else {
        $prop = $Manifest.PSObject.Properties['persist']
        if ($prop) { $persist = $prop.Value }
    }
    if ($null -eq $persist) { return }
    foreach ($item in @($persist)) {
        if ($null -eq $item) { continue }
        $source = $null
        $target = $null
        if ($item -is [string]) {
            $source = $item
            $target = $item
        }
        elseif ($item -is [System.Collections.IList]) {
            if ($item.Count -gt 0) { $source = [string]$item[0] }
            if ($item.Count -gt 1) { $target = [string]$item[1] } else { $target = $source }
        }
        if ([string]::IsNullOrWhiteSpace($source) -or [string]::IsNullOrWhiteSpace($target)) { continue }

        $targetPath = [System.IO.Path]::Combine($PersistDir, $target)
        if (Test-AbyssPath -Path $targetPath) { continue }

        $userDataPath = $null
        if ($target -match '(?i)^AppData\\(Roaming|Local|LocalLow)\\') {
            $candidate = [System.IO.Path]::Combine($HomeDir, $target)
            if ((Test-AbyssPath -Path $candidate) -and !(Test-AbyssSoftLink -Path $candidate)) {
                $userDataPath = $candidate
            }
        }
        $sourcePath = [System.IO.Path]::Combine($Dir, $source)
        $extraPath = if ($ExtraDir) { [System.IO.Path]::Combine($ExtraDir, $target) } else { $null }

        if ($userDataPath) {
            Copy-AbyssItem -Path $userDataPath -Destination $targetPath
        }
        elseif (Test-AbyssPath -Path $sourcePath) {
            Copy-AbyssItem -Path $sourcePath -Destination $targetPath
        }
        elseif ($extraPath -and (Test-AbyssPath -Path $extraPath)) {
            Copy-AbyssItem -Path $extraPath -Destination $targetPath
        }
    }
}

function Invoke-AbyssInstallMethod {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Manifest,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [string]$Version,
        [array]$Fname,
        [string]$StatePath,
        [object[]]$KnownFolders
    )

    $method = Get-AbyssInstallMethod -Manifest $Manifest
    if (!$method) { return }

    $installer = Get-AbyssField -Manifest $Manifest -Path 'abyss.install.installer'
    $timeoutValue = Get-AbyssField -Manifest $Manifest -Path 'abyss.install.timeout'
    $timeout = if ($null -ne $timeoutValue) { [int]$timeoutValue } else { 600 }
    $location = Get-AbyssField -Manifest $Manifest -Path 'abyss.location'
    $uninstaller = Get-AbyssField -Manifest $Manifest -Path 'abyss.uninstall.uninstaller'
    $installerForArgs = $null
    try { $installerForArgs = Get-AbyssInstallerFile -Dir $Dir -Installer $installer -DefaultFileNames $Fname -KnownFolders $KnownFolders } catch { }
    $argsArray = Expand-AbyssDeclaredArguments -Manifest $Manifest -Path 'abyss.install.argument' -Action 'install' -Dir $Dir -App $App -Version $Version -PersistDir $PersistDir -Installer $installerForArgs -KnownFolders $KnownFolders

    switch ($method) {
        'app' {
            Install-AbyssApp -Dir $Dir -Installer $installer -Uninstaller $uninstaller -ArgumentList $argsArray -TimeoutSec $timeout -Location $location -DefaultFileNames $Fname -StatePath $StatePath -KnownFolders $KnownFolders | Out-Null
        }
        'inno' {
            Install-AbyssInno -Dir $Dir -Installer $installer -Uninstaller $uninstaller -ArgumentList $argsArray -TimeoutSec $timeout -Location $location -DefaultFileNames $Fname -StatePath $StatePath -KnownFolders $KnownFolders | Out-Null
        }
        'burn' {
            Install-AbyssBurn -Dir $Dir -Installer $installer -ArgumentList $argsArray -TimeoutSec $timeout -DefaultFileNames $Fname -StatePath $StatePath -App $App -Version $Version -KnownFolders $KnownFolders | Out-Null
        }
        'msi' {
            Install-AbyssMsi -Dir $Dir -Installer $installer -ArgumentList $argsArray -TimeoutSec $timeout -DefaultFileNames $Fname -StatePath $StatePath -KnownFolders $KnownFolders | Out-Null
        }
        'msix' {
            $packageFamily = Get-AbyssField -Manifest $Manifest -Path 'abyss.install.package_family_name'
            Install-AbyssMsixPackage -Dir $Dir -Installer $installer -DefaultFileNames $Fname -PackageFamilyName $packageFamily -StatePath $StatePath -KnownFolders $KnownFolders
        }
        'font' {
            # Font installation runs in post_install / Complete-AbyssInstall.
        }
        default {
            throw (Get-AbyssMessage -Name 'install.method.unsupported' -Arguments @{ method = $method } -DocsPath 'features/installation')
        }
    }
}

function Invoke-AbyssInstallRollback {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Manifest,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [bool]$Global,
        [string]$StatePath,
        [string[]]$SearchRoots,
        [object[]]$KnownFolders
    )
    if (!$StatePath) { $StatePath = Get-AbyssStatePath -Dir $Dir }
    try {
        if ([System.IO.File]::Exists($StatePath)) {
            $font = Get-AbyssStateSection -Path $StatePath -Name 'font'
            if ($null -ne $font) {
                try { Uninstall-AbyssFont -Dir $Dir -Global:$Global -StatePath $StatePath -App $App -Cmd 'update' } catch { }
            }
            try {
                Remove-AbyssLinks -Dir $Dir -PersistDir $PersistDir -App $App -StatePath $StatePath -SearchRoots $SearchRoots
            }
            catch { }
            try {
                Remove-AbyssSharedEnv -Manifest $Manifest -Global $Global -Roots $SearchRoots -App $App
            }
            catch { }
            try {
                Remove-AbyssPath -StatePath $StatePath -Global $Global
            }
            catch { }
        }
    }
    catch { }
}

function Start-AbyssInstall {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Manifest,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [string]$Version,
        [array]$Fname,
        [string]$Cmd = 'install',
        [bool]$Global,
        [string]$StatePath,
        [string]$ExtraDir,
        [string]$BucketRoot,
        [string[]]$SearchRoots,
        [object[]]$KnownFolders,
        [string]$HomeDir = $HOME,
        [bool]$Purge
    )

    if (!$StatePath) { $StatePath = Get-AbyssStatePath -Dir $Dir }
    if (!$Version) { $Version = [string](Get-AbyssField -Manifest $Manifest -Path 'version') }

    $versionValue = [string](Get-AbyssField -Manifest $Manifest -Path 'version')
    if ($versionValue -eq 'pending') {
        throw (Get-AbyssMessage -Name 'manifest.pending' -Arguments @{ app = $App } -DocsPath 'tips/manifest-denied')
    }
    if ($versionValue -eq 'deprecated') {
        $deprecatedTarget = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.deprecated.new')
        if ($deprecatedTarget) {
            throw (Get-AbyssMessage -Name 'manifest.deprecated.new' -Arguments @{ app = $App; target = $deprecatedTarget } -DocsPath 'tips/manifest-denied')
        }
        throw (Get-AbyssMessage -Name 'manifest.deprecated' -Arguments @{ app = $App } -DocsPath 'tips/manifest-denied')
    }
    if ($versionValue -eq 'renamed') {
        $target = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.renamed.new')
        if ($target) {
            throw (Get-AbyssMessage -Name 'manifest.renamed' -Arguments @{ app = $App; target = $target } -DocsPath 'tips/manifest-denied')
        }
        throw (Get-AbyssMessage -Name 'manifest.renamed.noTarget' -Arguments @{ app = $App } -DocsPath 'tips/manifest-denied')
    }
    $currentArchitecture = [string]$architecture
    if ($currentArchitecture -and (Test-AbyssArchitecturePending -Manifest $Manifest -Architecture $currentArchitecture)) {
        throw (Get-AbyssArchitecturePendingMessage -Manifest $Manifest -App $App -Architecture $currentArchitecture -BucketRoot $BucketRoot)
    }

    Assert-AbyssAdminRequirement -Manifest $Manifest

    $conflicts = Get-AbyssField -Manifest $Manifest -Path 'abyss.conflict'
    if ($conflicts) {
        Assert-AbyssNoConflicts -Apps @($conflicts) -App $App -Roots $SearchRoots
    }

    $renamedOld = Get-AbyssField -Manifest $Manifest -Path 'abyss.renamed.old'
    if ($renamedOld) {
        $renamedOldNames = @($renamedOld)
        Assert-AbyssNoConflicts -Apps $renamedOldNames -App $App -Roots $SearchRoots
        Move-AbyssPersistence -PersistDir $PersistDir -App $App -OldNames $renamedOldNames
        Merge-AbyssRenamedLinkMetadata -PersistDir $PersistDir -App $App -OldNames $renamedOldNames
    }

    Update-AbyssState -Path $StatePath -Update { param($s) return $s } | Out-Null

    Move-AbyssSingleFileExtractTargets -Manifest $Manifest -Dir $Dir -Fname $Fname

    Initialize-AbyssPersistSeeds -Manifest $Manifest -Dir $Dir -PersistDir $PersistDir -ExtraDir $ExtraDir -HomeDir $HomeDir
    Set-AbyssProcessEnvFromManifest -Manifest $Manifest -KnownFolders $KnownFolders
    Set-AbyssSharedEnv -Manifest $Manifest -Global $Global -KnownFolders $KnownFolders
    Add-AbyssPath -Manifest $Manifest -Global $Global -StatePath $StatePath -KnownFolders $KnownFolders

    $linkValue = Get-AbyssField -Manifest $Manifest -Path 'abyss.link'
    if ($linkValue) {
        $linkPaths = @($linkValue)
        Add-AbyssLinks -LinkPaths $linkPaths -Dir $Dir -PersistDir $PersistDir -App $App -ExtraDir $ExtraDir -StatePath $StatePath -HomeDir $HomeDir -KnownFolders $KnownFolders
    }

    Invoke-AbyssInstallMethod -Manifest $Manifest -Dir $Dir -PersistDir $PersistDir -App $App -Version $Version -Fname $Fname -StatePath $StatePath -KnownFolders $KnownFolders

    $method = Get-AbyssInstallMethod -Manifest $Manifest
    if ($linkValue -and $method) {
        Add-AbyssLinks -LinkPaths @($linkValue) -Dir $Dir -PersistDir $PersistDir -App $App -ExtraDir $ExtraDir -StatePath $StatePath -HomeDir $HomeDir -KnownFolders $KnownFolders
    }
}

function Complete-AbyssInstall {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Manifest,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [string]$Version,
        [bool]$Global,
        [string]$StatePath,
        [object[]]$KnownFolders
    )
    if (!$StatePath) { $StatePath = Get-AbyssStatePath -Dir $Dir }

    $method = Get-AbyssInstallMethod -Manifest $Manifest
    if ($method -eq 'font') {
        $fontType = Get-AbyssField -Manifest $Manifest -Path 'abyss.install.font_type'
        Install-AbyssFont -Dir $Dir -FontType $fontType -Global:$Global -StatePath $StatePath
    }

    $location = Get-AbyssField -Manifest $Manifest -Path 'abyss.location'
    if ($location) {
        $resolved = Expand-AbyssSpecialPath -Path ([string]$location) -KnownFolders $KnownFolders
        if (!(Test-AbyssPath -Path $resolved)) {
            throw (Get-AbyssMessage -Name 'location.notFound' -Arguments @{ path = $resolved } -DocsPath 'tips/location')
        }
        Update-AbyssState -Path $StatePath -Update {
            param($s)
            $s['location'] = $resolved
            return $s
        } | Out-Null
        Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'location.info' -Arguments @{ path = $resolved })
    }

    $hold = Get-AbyssField -Manifest $Manifest -Path 'abyss.update.hold'
    if ($hold -eq $true) {
        Start-AbyssHoldJob -Dir $Dir
    }
}

function Assert-AbyssManifestUpdateAllowed {
    param(
        [object]$Manifest,
        [string]$App,
        [string]$BucketRoot,
        [string]$Architecture
    )
    $versionValue = [string](Get-AbyssField -Manifest $Manifest -Path 'version')
    if ($versionValue -eq 'deprecated') {
        $deprecatedTarget = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.deprecated.new')
        if ($deprecatedTarget) {
            throw (Get-AbyssMessage -Name 'manifest.deprecated.new' -Arguments @{ app = $App; target = $deprecatedTarget } -DocsPath 'tips/manifest-denied')
        }
        throw (Get-AbyssMessage -Name 'update.denied' -Arguments @{ app = $App } -DocsPath 'tips/update-denied')
    }
    if ($versionValue -eq 'pending') {
        throw (Get-AbyssMessage -Name 'update.denied' -Arguments @{ app = $App } -DocsPath 'tips/update-denied')
    }
    if ($versionValue -eq 'renamed') {
        $targetName = $null
        if ($BucketRoot) {
            try {
                $resolved = Resolve-AbyssRenamedTarget -App $App -BucketRoot $BucketRoot
                $targetName = $resolved.Target
            }
            catch {
                $targetName = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.renamed.new')
            }
        }
        else {
            $targetName = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.renamed.new')
        }
        if ($targetName) {
            throw (Get-AbyssMessage -Name 'manifest.renamed' -Arguments @{ app = $App; target = $targetName } -DocsPath 'tips/manifest-denied')
        }
        throw (Get-AbyssMessage -Name 'manifest.renamed.noTarget' -Arguments @{ app = $App } -DocsPath 'tips/manifest-denied')
    }
    if ($Architecture -and (Test-AbyssArchitecturePending -Manifest $Manifest -Architecture $Architecture)) {
        throw (Get-AbyssArchitecturePendingMessage -Manifest $Manifest -App $App -Architecture $Architecture -BucketRoot $BucketRoot)
    }
    $denyUpdate = Get-AbyssField -Manifest $Manifest -Path 'abyss.update.deny'
    if ($denyUpdate -eq $true) {
        throw (Get-AbyssMessage -Name 'update.denied' -Arguments @{ app = $App } -DocsPath 'tips/update-denied')
    }
}

function Start-AbyssUninstall {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Manifest,
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [Parameter(Mandatory = $true)]
        [string]$App,
        [string]$Version,
        [string]$Cmd = 'uninstall',
        [bool]$Global,
        [string]$StatePath,
        [string]$MetadataPath,
        [string[]]$SearchRoots,
        [string]$BucketRoot,
        [object[]]$KnownFolders,
        [string]$UninstallActionLevel = '123',
        [bool]$Purge
    )
    if (!$StatePath) { $StatePath = Get-AbyssStatePath -Dir $Dir }
    if (!$Version) { $Version = [string](Get-AbyssField -Manifest $Manifest -Path 'version') }

    if ($Cmd -eq 'update') {
        $currentArchitecture = [string]$architecture
        Assert-AbyssManifestUpdateAllowed -Manifest $Manifest -App $App -BucketRoot $BucketRoot -Architecture $currentArchitecture

        # 前移拒绝：在旧清单的 pre_uninstall 阶段提前读取 bucket 中的新清单，
        # 避免旧卸载器已经执行后才在新清单的 pre_install 阶段拒绝。
        if ($BucketRoot) {
            $newManifestPath = Get-AbyssManifestPath -App $App -BucketRoot $BucketRoot
            if ([System.IO.File]::Exists($newManifestPath)) {
                $newManifest = $null
                try { $newManifest = Read-AbyssManifest -Path $newManifestPath } catch { $newManifest = $null }
                if ($null -ne $newManifest) {
                    Assert-AbyssManifestUpdateAllowed -Manifest $newManifest -App $App -BucketRoot $BucketRoot -Architecture $currentArchitecture
                }
            }
        }
    }

    Assert-AbyssAdminRequirement -Manifest $Manifest

    Remove-AbyssSharedEnv -Manifest $Manifest -Global $Global -Roots $SearchRoots -App $App
    Remove-AbyssPath -StatePath $StatePath -Global $Global
    Stop-AbyssProcess -Manifest $Manifest -Dir $Dir -StatePath $StatePath -Global $Global -KnownFolders $KnownFolders -UninstallActionLevel $UninstallActionLevel -Cmd $Cmd

    $serviceNames = @(Get-AbyssDeclaredServiceNames -Manifest $Manifest)
    $serviceEnabled = ($serviceNames.Count -gt 0) -and (!$UninstallActionLevel -or ([string]$UninstallActionLevel).Contains('1'))
    if ($serviceEnabled) {
        foreach ($serviceName in $serviceNames) {
            $null = Stop-AbyssService -Name $serviceName
        }
    }

    $method = Get-AbyssInstallMethod -Manifest $Manifest
    $manual = Get-AbyssField -Manifest $Manifest -Path 'abyss.uninstall.manual'
    $isManual = ($null -ne $manual -and $manual -ne $false)
    $location = Get-AbyssField -Manifest $Manifest -Path 'abyss.location'
    $linksRemoved = $false

    if ($isManual -and $Cmd -eq 'uninstall') {
        $paths = @()
        if ($manual -eq $true) {
            if ($location) {
                $paths += Expand-AbyssSpecialPath -Path ([string]$location) -KnownFolders $KnownFolders
            }
            else {
                $paths += [System.IO.Path]::Combine($Dir, 'app')
            }
        }
        else {
            foreach ($item in @($manual)) {
                $expanded = Expand-AbyssSpecialPath -Path ([string]$item) -KnownFolders $KnownFolders
                $paths += Get-AbyssAbsolutePath -Path $expanded -Parent $Dir -Dir $Dir
            }
        }
        foreach ($p in $paths) {
            if (!(Test-AbyssPath -Path $p)) { continue }
            if ([System.IO.Directory]::Exists($p)) {
                $entries = @([System.IO.Directory]::GetFileSystemEntries($p))
                if ($entries.Count -gt 0) {
                    throw (Get-AbyssMessage -Name 'manual.uninstallRequired' -Arguments @{ path = $p } -DocsPath 'tips/manual-uninstall')
                }
                Remove-AbyssTree -Path $p
            }
            else {
                throw (Get-AbyssMessage -Name 'manual.uninstallRequired' -Arguments @{ path = $p } -DocsPath 'tips/manual-uninstall')
            }
        }
    }
    elseif (!$isManual) {
        $timeoutValue = Get-AbyssField -Manifest $Manifest -Path 'abyss.uninstall.timeout'
        $timeout = if ($null -ne $timeoutValue) { [int]$timeoutValue } else { 600 }
        $uninstaller = [string](Get-AbyssStateInstallValue -StatePath $StatePath -Name 'uninstaller')
        if (!$uninstaller) {
            $uninstaller = Get-AbyssField -Manifest $Manifest -Path 'abyss.uninstall.uninstaller'
        }
        $argsArray = Expand-AbyssDeclaredArguments -Manifest $Manifest -Path 'abyss.uninstall.argument' -Action 'uninstall' -Dir $Dir -App $App -Version $Version -PersistDir $PersistDir -Installer $null -KnownFolders $KnownFolders

        if ($method -in @('inno', 'app') -and [System.IO.File]::Exists($StatePath)) {
            # Unlink before these uninstallers run so they cannot recursively delete
            # persisted data through a link.
            Remove-AbyssLinks -Dir $Dir -PersistDir $PersistDir -App $App -StatePath $StatePath -MetadataPath $MetadataPath -SearchRoots $SearchRoots -Purge:$Purge
            $linksRemoved = $true
        }

        switch ($method) {
            'app' {
                Uninstall-AbyssApp -Dir $Dir -Uninstaller $uninstaller -ArgumentList $argsArray -TimeoutSec $timeout -Location $location -StatePath $StatePath -KnownFolders $KnownFolders -Purge:$Purge
            }
            'inno' {
                Uninstall-AbyssInno -Dir $Dir -Uninstaller $uninstaller -ArgumentList $argsArray -TimeoutSec $timeout -Location $location -StatePath $StatePath -KnownFolders $KnownFolders -Purge:$Purge
            }
            'burn' {
                Uninstall-AbyssBurn -Dir $Dir -Uninstaller $uninstaller -ArgumentList $argsArray -TimeoutSec $timeout -StatePath $StatePath -Purge:$Purge
            }
            'msi' {
                if ($Cmd -ne 'update') {
                    Uninstall-AbyssMsi -Dir $Dir -ProductCode $null -ArgumentList $argsArray -TimeoutSec $timeout -StatePath $StatePath -Purge:$Purge
                }
            }
            'msix' {
                Uninstall-AbyssMsixPackage -PackageFamilyName $null -StatePath $StatePath -Purge:$Purge
            }
            'font' {
                Uninstall-AbyssFont -Dir $Dir -Global:$Global -StatePath $StatePath -App $App -Cmd $Cmd
            }
        }
    }

    if ($serviceEnabled -and $Cmd -eq 'uninstall') {
        foreach ($serviceName in $serviceNames) {
            Remove-AbyssService -Name $serviceName
        }
    }

    $stateExists = [System.IO.File]::Exists($StatePath)
    if ($stateExists -and !$linksRemoved) {
        Remove-AbyssLinks -Dir $Dir -PersistDir $PersistDir -App $App -StatePath $StatePath -MetadataPath $MetadataPath -SearchRoots $SearchRoots -Purge:$Purge
    }
}

function Get-AbyssCleanupReferencePaths {
    param(
        [string[]]$SearchRoots,
        [string]$SelfDir,
        [object[]]$KnownFolders
    )

    $paths = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    if ($null -eq $SearchRoots -or @($SearchRoots).Count -eq 0) {
        return @{ Paths = $paths }
    }

    $inUse = Get-AbyssLinksInUse -SearchRoots $SearchRoots -SelfDir $SelfDir
    foreach ($path in @($inUse['LinkPaths'])) {
        if ($path) { [void]$paths.Add([string]$path) }
    }
    foreach ($path in @($inUse['TargetPaths'])) {
        if ($path) { [void]$paths.Add([string]$path) }
    }

    $selfAppDir = if ($SelfDir) { [System.IO.Path]::GetDirectoryName($SelfDir.TrimEnd('\', '/')) } else { $null }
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
            $currentDir = Get-AbyssAppCurrentDir -AppDir $appDir
            if (!$currentDir) { continue }

            $manifest = $null
            foreach ($manifestName in @('scoop-manifest.json', 'manifest.json')) {
                $manifestPath = [System.IO.Path]::Combine($currentDir, $manifestName)
                if (![System.IO.File]::Exists($manifestPath)) { continue }
                try { $manifest = Read-AbyssManifest -Path $manifestPath } catch { $manifest = $null }
                if ($null -ne $manifest) { break }
            }
            if ($null -eq $manifest) { continue }

            $cleanup = Get-AbyssField -Manifest $manifest -Path 'abyss.uninstall.cleanup'
            if ($null -eq $cleanup) { continue }
            foreach ($item in @($cleanup)) {
                if ($null -eq $item) { continue }
                $raw = [string]$item
                if ([string]::IsNullOrWhiteSpace($raw)) { continue }
                try {
                    $location = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.location')
                    $expanded = Expand-AbyssSpecialPath -Path $raw -KnownFolders $KnownFolders -Location $location
                    if ([string]::IsNullOrWhiteSpace($expanded)) { continue }
                    [void]$paths.Add([System.IO.Path]::GetFullPath($expanded))
                }
                catch { }
            }
        }
    }

    return @{ Paths = $paths }
}

function Complete-AbyssUninstall {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Manifest,
        [Parameter(Mandatory = $true)]
        [string]$PersistDir,
        [string]$Cmd = 'uninstall',
        [string]$UninstallActionLevel = '123',
        [object[]]$KnownFolders,
        [string[]]$SearchRoots,
        [string]$Dir,
        [bool]$Purge
    )
    if ($Cmd -eq 'update') { return }
    if (!$UninstallActionLevel) { $UninstallActionLevel = '123' }

    $cleanup = Get-AbyssField -Manifest $Manifest -Path 'abyss.uninstall.cleanup'
    if (!$cleanup) { return }
    if (!($UninstallActionLevel.Contains('3') -or $Purge)) { return }

    $references = (Get-AbyssCleanupReferencePaths -SearchRoots $SearchRoots -SelfDir $Dir -KnownFolders $KnownFolders)['Paths']
    $location = [string](Get-AbyssField -Manifest $Manifest -Path 'abyss.location')
    foreach ($item in @($cleanup)) {
        if (!$item) { continue }
        $p = Expand-AbyssSpecialPath -Path ([string]$item) -KnownFolders $KnownFolders -Location $location
        if (!(Test-AbyssPath -Path $p)) { continue }
        if (Test-AbyssPathInSet -Path $p -Set $references) {
            Microsoft.PowerShell.Utility\Write-Warning (Get-AbyssMessage -Name 'cleanup.referenced' -Arguments @{ path = $p })
            continue
        }
        Write-AbyssRemovingPath -Path $p
        Remove-AbyssTree -Path $p
    }
}
