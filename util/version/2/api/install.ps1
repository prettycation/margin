# abyss public API: install

function A-Install-App {
    param(
        [string]$Installer,
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    $location = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.location')
    $expandedArgs = @(Expand-AbyssArgumentList -ArgumentList $ArgumentList -Dir $dir -App $app -Version $version -PersistDir $persist_dir -Location $location -Installer $Installer -KnownFolders $__abgox_abyss.knownFolders)
    $expandedArgs = @(Add-AbyssLogArguments -Method 'app' -Action 'install' -ArgumentList $expandedArgs -App $app -Version $version)
    Install-AbyssApp -Dir $dir -Installer $Installer -Uninstaller $Uninstaller -ArgumentList $expandedArgs -TimeoutSec $TimeoutSec -Location $location -DefaultFileNames $fname -StatePath $__abgox_abyss.statePath -KnownFolders $__abgox_abyss.knownFolders | Out-Null
}


function A-Install-Inno {
    param(
        [string]$Installer,
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    $location = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.location')
    $expandedArgs = @(Expand-AbyssArgumentList -ArgumentList $ArgumentList -Dir $dir -App $app -Version $version -PersistDir $persist_dir -Location $location -Installer $Installer -KnownFolders $__abgox_abyss.knownFolders)
    $expandedArgs = @(Add-AbyssLogArguments -Method 'inno' -Action 'install' -ArgumentList $expandedArgs -App $app -Version $version)
    Install-AbyssInno -Dir $dir -Installer $Installer -Uninstaller $Uninstaller -ArgumentList $expandedArgs -TimeoutSec $TimeoutSec -Location $location -DefaultFileNames $fname -StatePath $__abgox_abyss.statePath -KnownFolders $__abgox_abyss.knownFolders | Out-Null
}


function A-Install-Burn {
    param(
        [string]$Installer,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    $location = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.location')
    $expandedArgs = @(Expand-AbyssArgumentList -ArgumentList $ArgumentList -Dir $dir -App $app -Version $version -PersistDir $persist_dir -Location $location -Installer $Installer -KnownFolders $__abgox_abyss.knownFolders)
    $expandedArgs = @(Add-AbyssLogArguments -Method 'burn' -Action 'install' -ArgumentList $expandedArgs -App $app -Version $version)
    Install-AbyssBurn -Dir $dir -Installer $Installer -ArgumentList $expandedArgs -TimeoutSec $TimeoutSec -DefaultFileNames $fname -StatePath $__abgox_abyss.statePath -App $app -Version $version -KnownFolders $__abgox_abyss.knownFolders | Out-Null
}


function A-Install-Msi {
    param(
        [string]$Installer,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    $location = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.location')
    $expandedArgs = @(Expand-AbyssArgumentList -ArgumentList $ArgumentList -Dir $dir -App $app -Version $version -PersistDir $persist_dir -Location $location -Installer $Installer -KnownFolders $__abgox_abyss.knownFolders)
    $expandedArgs = @(Add-AbyssLogArguments -Method 'msi' -Action 'install' -ArgumentList $expandedArgs -App $app -Version $version)
    Install-AbyssMsi -Dir $dir -Installer $Installer -ArgumentList $expandedArgs -TimeoutSec $TimeoutSec -DefaultFileNames $fname -StatePath $__abgox_abyss.statePath -KnownFolders $__abgox_abyss.knownFolders | Out-Null
}


function A-Install-MsixPackage {
    param(
        [string]$PackageFamilyName,
        [string]$Installer
    )
    if (!$PackageFamilyName) {
        $PackageFamilyName = [string](Get-AbyssField -Manifest $manifest -Path 'abyss.install.package_family_name')
    }
    Install-AbyssMsixPackage -Dir $dir -Installer $Installer -DefaultFileNames $fname -PackageFamilyName $PackageFamilyName -StatePath $__abgox_abyss.statePath -KnownFolders $__abgox_abyss.knownFolders
}


function A-Install-Font {
    param([string]$FontType)
    Install-AbyssFont -Dir $dir -FontType $FontType -Global:([bool]$global) -StatePath $__abgox_abyss.statePath
}
