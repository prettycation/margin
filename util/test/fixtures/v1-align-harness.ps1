param(
    [Parameter(Mandatory = $true)]
    [string]$UtilRoot,
    [Parameter(Mandatory = $true)]
    [string]$Root,
    [string]$App = 'Vendor.App',
    [switch]$RemoveLinks,
    [switch]$Purge,
    [switch]$SkipComplete
)

$ErrorActionPreference = 'Stop'

$scoopdir = $Root
$globaldir = $Root
$global = $false
$app = $App
$version = '1.0.0'
$dir = [System.IO.Path]::Combine($Root, 'apps', $App, '1.0.0')
$persist_dir = [System.IO.Path]::Combine($Root, 'persist', $App)
$bucket = 'margin'
$cmd = 'update'
$purge = [bool]$Purge
$manifest = '{"version":"1.0.0"}' | ConvertFrom-Json
$scoopConfig = @{
    'abgox-abyss-app-uninstall-action' = '123'
    root_path                           = $Root
    global_path                         = $Root
    NO_JUNCTION                         = $false
}

function global:get_config {
    param([string]$Name)
    if ($Name -eq 'NO_JUNCTION') { return $false }
    return $null
}

function global:warn {
    param([string]$Message)
    Microsoft.PowerShell.Utility\Write-Warning $Message
}

. (Join-Path $UtilRoot 'version\1\load.ps1')

A-Start-Uninstall
if ($RemoveLinks) {
    A-Remove-Link
}
if (!$SkipComplete) {
    A-Complete-Uninstall
}
