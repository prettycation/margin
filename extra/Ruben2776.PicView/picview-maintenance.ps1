#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Register', 'Remove')][string]$Operation,
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$AppRoot
)
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($AppRoot).TrimEnd('\')
$exe = [IO.Path]::GetFullPath($Executable)
$current = Join-Path $root 'current\app\PicView.exe'
if (Test-Path -LiteralPath $current -PathType Leaf) { $exe = $current }
$reg = [Microsoft.Win32.Registry]::CurrentUser
$classes = 'Software\Classes'
$capabilities = 'Software\Margin\PicView\Capabilities'
$registered = 'Software\RegisteredApplications'
$name = 'Margin.PicView'
$progId = 'Margin.PicView.Image'
# Image types from the upstream file-association UI, excluding archive types.
$extensions = 'jpg','jpeg','jpe','jfif','png','bmp','gif','webp','wbmp','avif','ico','svg','svgz','psd','psb','xcf','tif','tiff','heic','heif','jxl','jp2','hdr','qoi','dds','tga','exr','raw','3fr','arw','cr2','cr3','crw','dcr','kdc','dng','erf','mdc','nef','mef','mos','mrw','nrw','orf','pef','srf','x3f','fpx','pcd','wmf','emf','wpg','pcx','xbm','xpm','cut','thm','ppm','pbm','b64'
function Read-Value([string]$Path, [string]$Name = '') {
    $key = $reg.OpenSubKey($Path)
    if (!$key) { return }
    try { $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames) }
    finally { $key.Dispose() }
}
function Write-Value([string]$Path, [string]$Name, $Value, [Microsoft.Win32.RegistryValueKind]$Kind = 'String') {
    $key = $reg.CreateSubKey($Path)
    try { $key.SetValue($Name, $Value, $Kind) }
    finally { $key.Dispose() }
}
function Remove-Value([string]$Path, [string]$Name) {
    $key = $reg.OpenSubKey($Path, $true)
    if (!$key) { return }
    try { $key.DeleteValue($Name, $false) }
    finally { $key.Dispose() }
}
function Test-OwnedCommand([string]$Command) {
    # The native app registers exactly '"<process path>" "%1"'.
    if ($Command -notmatch '^"([^"]+)" "%1"$') { return $false }
    try {
        $path = [IO.Path]::GetFullPath($Matches[1])
        if (!$path.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { return $false }
        return $path.Substring($root.Length + 1) -match '^(current|\d+(?:\.\d+)+)\\app\\PicView\.exe$'
    } catch { return $false }
}
function Set-Command([string]$Id) {
    Write-Value "$classes\$Id\shell\open\command" '' ('"{0}" "%1"' -f $exe)
    Write-Value "$classes\$Id\DefaultIcon" '' ('"{0}",0' -f $exe)
}
$expectedCommand = '"{0}" "%1"' -f $exe
if (!(Test-OwnedCommand $expectedCommand)) { throw "Invalid PicView path: $exe" }
$oldCommand = Read-Value "$classes\$progId\shell\open\command"
$registeredValue = Read-Value $registered $name
$ownRegistration = (!$registeredValue -or $registeredValue -eq $capabilities)
$ownProgId = (!$oldCommand -or (Test-OwnedCommand $oldCommand))
if ($Operation -eq 'Register') {
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "PicView executable missing: $exe" }
    if (!$ownRegistration -or !$ownProgId) { throw 'An unrelated PicView registration already uses the Margin identifier.' }
    Write-Value "$classes\$progId" '' 'PicView image'
    Set-Command $progId
    Write-Value $capabilities 'ApplicationName' 'PicView'
    Write-Value $capabilities 'ApplicationDescription' 'PicView image viewer (Margin)'
    Write-Value $capabilities 'ApplicationIcon' ('"{0}",0' -f $exe)
    foreach ($extension in $extensions) {
        Write-Value "$capabilities\FileAssociations" ".$extension" $progId
        Write-Value "$classes\.$extension\OpenWithProgids" $progId ([byte[]]@()) None
    }
    Write-Value $registered $name $capabilities
} elseif ($ownRegistration -and $ownProgId) {
    # Do not modify UserChoice or replace any other application's default.
    foreach ($extension in $extensions) {
        Remove-Value "$classes\.$extension\OpenWithProgids" $progId
        if ((Read-Value "$classes\.$extension") -eq $progId) { Remove-Value "$classes\.$extension" '' }
    }
    if ($registeredValue -eq $capabilities) { Remove-Value $registered $name }
    $reg.DeleteSubKeyTree('Software\Margin\PicView', $false)
    $reg.DeleteSubKeyTree("$classes\$progId", $false)
}
# Update/remove associations created by PicView itself, only when their open
# command belongs to this Scoop installation. The upstream unregister method
# deletes entire extension keys, which could also remove unrelated handlers.
foreach ($extension in $extensions) {
    $native = "PicView.$extension"
    $command = Read-Value "$classes\$native\shell\open\command"
    if (!(Test-OwnedCommand $command)) { continue }
    if ($Operation -eq 'Register') {
        Set-Command $native
    } else {
        if ((Read-Value "$classes\.$extension") -eq $native) { Remove-Value "$classes\.$extension" '' }
        Remove-Value "$classes\.$extension\OpenWithProgids" $native
        $reg.DeleteSubKeyTree("$classes\$native", $false)
    }
}
# Refresh the shell's association cache without changing UserChoice.
if (!('Margin.PicView.Shell' -as [type])) {
    Add-Type -Namespace Margin.PicView -Name Shell -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("shell32.dll")]
public static extern void SHChangeNotify(uint eventId, uint flags, System.IntPtr item1, System.IntPtr item2);
'@
}
[Margin.PicView.Shell]::SHChangeNotify(0x08000000, 0, [IntPtr]::Zero, [IntPtr]::Zero)
