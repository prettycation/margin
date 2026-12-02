# Adapted from abgox/abyss; see ../LICENSE.
function M-Get-AbsolutePath {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string]$Parent = (Get-Location).Path
    )
    if (![IO.Path]::IsPathRooted($Path)) { $Path = [IO.Path]::Combine($Parent, $Path) }
    [IO.Path]::GetFullPath($Path)
}

function M-Test-PathPrefix {
    param([string]$Path, [string]$Prefix)
    if (!$Path -or !$Prefix) { return $false }
    $parent = (M-Get-AbsolutePath $Prefix).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    (M-Get-AbsolutePath $Path).StartsWith($parent, [StringComparison]::OrdinalIgnoreCase)
}

function M-Test-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function M-Require-Admin {
    if (!(M-Test-Admin)) { throw 'This operation requires an elevated PowerShell session.' }
}
