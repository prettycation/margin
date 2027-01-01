# abyss public API: uninstall

function A-Uninstall-App {
    param(
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    $location = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.location')
    $expandedArgs = @(Expand-AbyssArgumentList -ArgumentList $ArgumentList -Dir $dir -App $app -Version $version -PersistDir $persist_dir -Location $location -Installer '' -KnownFolders $__abgox_abyss.knownFolders)
    $expandedArgs = @(Add-AbyssLogArguments -Method 'app' -Action 'uninstall' -ArgumentList $expandedArgs -App $app -Version $version)
    Uninstall-AbyssApp -Dir $dir -Uninstaller $Uninstaller -ArgumentList $expandedArgs -TimeoutSec $TimeoutSec -Location $location -StatePath $__abgox_abyss.statePath -KnownFolders $__abgox_abyss.knownFolders -Purge:([bool]$purge)
}


function A-Uninstall-Inno {
    param(
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    $location = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.location')
    $expandedArgs = @(Expand-AbyssArgumentList -ArgumentList $ArgumentList -Dir $dir -App $app -Version $version -PersistDir $persist_dir -Location $location -Installer '' -KnownFolders $__abgox_abyss.knownFolders)
    $expandedArgs = @(Add-AbyssLogArguments -Method 'inno' -Action 'uninstall' -ArgumentList $expandedArgs -App $app -Version $version)
    Uninstall-AbyssInno -Dir $dir -Uninstaller $Uninstaller -ArgumentList $expandedArgs -TimeoutSec $TimeoutSec -Location $location -StatePath $__abgox_abyss.statePath -KnownFolders $__abgox_abyss.knownFolders -Purge:([bool]$purge)
}


function A-Uninstall-Burn {
    param(
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    $location = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.location')
    $expandedArgs = @(Expand-AbyssArgumentList -ArgumentList $ArgumentList -Dir $dir -App $app -Version $version -PersistDir $persist_dir -Location $location -Installer '' -KnownFolders $__abgox_abyss.knownFolders)
    $expandedArgs = @(Add-AbyssLogArguments -Method 'burn' -Action 'uninstall' -ArgumentList $expandedArgs -App $app -Version $version)
    Uninstall-AbyssBurn -Dir $dir -Uninstaller $Uninstaller -ArgumentList $expandedArgs -TimeoutSec $TimeoutSec -StatePath $__abgox_abyss.statePath -Purge:([bool]$purge)
}


function A-Uninstall-Msi {
    param(
        [string]$ProductCode,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    if ($cmd -eq 'update') { return }
    $location = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.location')
    $expandedArgs = @(Expand-AbyssArgumentList -ArgumentList $ArgumentList -Dir $dir -App $app -Version $version -PersistDir $persist_dir -Location $location -Installer '' -KnownFolders $__abgox_abyss.knownFolders)
    $expandedArgs = @(Add-AbyssLogArguments -Method 'msi' -Action 'uninstall' -ArgumentList $expandedArgs -App $app -Version $version)
    Uninstall-AbyssMsi -Dir $dir -ProductCode $ProductCode -ArgumentList $expandedArgs -TimeoutSec $TimeoutSec -StatePath $__abgox_abyss.statePath -Purge:([bool]$purge)
}


function A-Uninstall-MsixPackage {
    param([string]$PackageFamilyName)
    Uninstall-AbyssMsixPackage -PackageFamilyName $PackageFamilyName -StatePath $__abgox_abyss.statePath -Purge:([bool]$purge)
}


function A-Uninstall-Font {
    Uninstall-AbyssFont -Dir $dir -Global:([bool]$global) -StatePath $__abgox_abyss.statePath -App $app -Cmd $cmd
}


function A-Uninstall-Manually {
    param([string[]]$Paths)
    if (!$Paths -or $Paths.Count -eq 0) {
        $manual = Get-AbyssField -Manifest $manifest -Path 'abyss.uninstall.manual'
        if ($manual -eq $true) {
            $location = Get-AbyssField -Manifest $manifest -Path 'abyss.location'
            if ($location) {
                $Paths = @(Expand-AbyssSpecialPath -Path ([string]$location) -KnownFolders $__abgox_abyss.knownFolders)
            }
            else {
                $Paths = @([System.IO.Path]::Combine($dir, 'app'))
            }
        }
        elseif ($manual) {
            $Paths = @(ConvertTo-AbyssArgumentArray $manual)
        }
    }
    foreach ($p in @($Paths)) {
        if (!$p) { continue }
        $expanded = Expand-AbyssSpecialPath -Path ([string]$p) -KnownFolders $__abgox_abyss.knownFolders
        $full = Get-AbyssAbsolutePath -Path $expanded -Parent $dir -Dir $dir
        if (!(Test-AbyssPath -Path $full)) { continue }
        if ([System.IO.Directory]::Exists($full)) {
            $entries = @([System.IO.Directory]::GetFileSystemEntries($full))
            if ($entries.Count -gt 0) {
                throw (Get-AbyssMessage -Name 'manual.uninstallRequired' -Arguments @{ path = $full } -DocsPath 'tips/manual-uninstall')
            }
            Remove-AbyssTree -Path $full
        }
        else {
            throw (Get-AbyssMessage -Name 'manual.uninstallRequired' -Arguments @{ path = $full } -DocsPath 'tips/manual-uninstall')
        }
    }
}
