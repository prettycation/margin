param(
    [Parameter(Mandatory)][ValidateSet('Refresh','Remove')][string]$Operation,
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$ExpectedHash
)
$ErrorActionPreference = 'Stop'
$appRoot = Split-Path -Parent (Split-Path -Parent $Executable)
$current = Join-Path $appRoot 'current\arke.exe'
# Scoop's current junction keeps COM paths stable across versions. Do not resolve
# it to a version directory: Arke's official helper registers its own launch path.
if (Test-Path -LiteralPath $current -PathType Leaf) { $Executable = $current }
$clsid = '{8F3B6C21-4E7A-4D2B-9C5E-A1D04F7E3340}'
$class = "HKLM:\SOFTWARE\Classes\CLSID\$clsid"
$userClass = "HKCU:\Software\Classes\CLSID\$clsid"
function Get-ServerPath([string]$Key) {
    $item = Get-Item -LiteralPath "$Key\LocalServer32" -ErrorAction SilentlyContinue
    if ($item) { return ([string]$item.GetValue('')).Trim('"') }
    return ''
}
function Test-AppServer([string]$Path) {
    if (!$Path) { return $false }
    # Only a direct Scoop version/current child, never another Arke installation.
    return (Split-Path -Leaf $Path) -ieq 'arke.exe' -and
        (Split-Path -Parent (Split-Path -Parent $Path)) -ieq $appRoot
}
function Get-OwnedMachineServer {
    $marker = Get-ItemPropertyValue -LiteralPath $class -Name RegisteredBy -ErrorAction SilentlyContinue
    $server = Get-ServerPath $class
    if ($marker -eq 'Open folders in Arke' -and (Test-AppServer $server)) { return $server }
    return ''
}
function Invoke-ArkeHelper([string]$Flag) {
    if ((Get-FileHash -LiteralPath $Executable -Algorithm SHA256).Hash -ine $ExpectedHash) {
        throw 'Arke executable does not match its manifest hash.'
    }
    $p = Start-Process -FilePath $Executable -Verb RunAs -ArgumentList @($Flag, ('"' + $Executable + '"')) -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Arke $Flag failed (exit $($p.ExitCode))." }
}
$machine = Get-OwnedMachineServer
if ($Operation -eq 'Refresh') {
    if ($machine -and $machine -ine $Executable) {
        try {
            Invoke-ArkeHelper '--register-elevated'
            if ((Get-OwnedMachineServer) -ine $Executable) { throw 'The COM registration did not move.' }
        } catch {
            Write-Warning "Arke COM registration could not be refreshed. Reopen Arke and use Settings > Integration > Fix, or retry the Scoop update with --force. $_"
        }
    }
    $userServer = Get-ServerPath $userClass
    if ((Test-AppServer $userServer) -and $userServer -ine $Executable) {
        # Arke re-registers the already-enabled per-user handler at startup.
        $background = $null
        try {
            $background = Start-Process -FilePath $Executable -ArgumentList '--background' -PassThru
            $deadline = (Get-Date).AddSeconds(15)
            do {
                Start-Sleep -Milliseconds 300
            } until ((Get-ServerPath $userClass) -ieq $Executable -or (Get-Date) -ge $deadline)
            if ((Get-ServerPath $userClass) -ine $Executable) { throw 'The user COM registration did not move.' }
        } catch {
            Write-Warning "Arke user COM registration could not be refreshed. Open Arke using its Scoop shortcut. $_"
        } finally {
            if ($background) {
                try {
                    $quit = Start-Process -FilePath $Executable -ArgumentList '--quit' -PassThru
                    if (!$quit.WaitForExit(20000) -or $quit.ExitCode -ne 0) { throw 'Arke did not quit.' }
                    [void]$background.WaitForExit(10000)
                } catch { Write-Warning "Arke may still be running: $_" }
            }
        }
    }
    return
}
$links = @()
try {
    # The native uninstaller ignores refusal to remove the machine COM class.
    # Obtain consent before it restores user settings or deletes anything.
    if ($machine) {
        Invoke-ArkeHelper '--unregister-elevated'
        if (Get-OwnedMachineServer) {
            # An older version can still exist in Scoop's version cache. The
            # official helper won't remove another live executable's class.
            Invoke-ArkeHelper '--register-elevated'
            if ((Get-OwnedMachineServer) -ine $Executable) { throw 'The COM registration did not move.' }
            Invoke-ArkeHelper '--unregister-elevated'
        }
        if (Get-OwnedMachineServer) { throw 'Arke machine COM registration remains.' }
    }
    # The native uninstaller can continue removing data links after a search
    # service elevation is declined. Scoop owns persistence and purge; keep
    # settings until native cleanup succeeds, and restore any removed links
    # on failure so the installed application can still access its data.
    foreach ($path in @("$env:AppData\Arke", "$env:LocalAppData\Arke")) {
        $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($item -and $item.LinkType -in @('Junction','SymbolicLink') -and $item.Target) {
            $links += @{ Path = $path; Target = [string]($item.Target | Select-Object -First 1); Type = $item.LinkType }
        }
    }
    $p = Start-Process -FilePath $Executable -ArgumentList @('--uninstall','--quiet','--keep-settings') -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Arke cleanup failed (exit $($p.ExitCode))." }
    if (Get-OwnedMachineServer) { throw 'Arke machine COM registration remains.' }
    if (Test-AppServer (Get-ServerPath $userClass)) { throw 'Arke user COM registration remains.' }
} catch {
    foreach ($link in $links) {
        if (!(Test-Path -LiteralPath $link.Path) -and (Test-Path -LiteralPath $link.Target)) {
            try {
                New-Item -ItemType $link.Type -Path $link.Path -Target $link.Target | Out-Null
            } catch {
                Write-Warning "Could not restore Arke data link: $($link.Path). Data remains in $($link.Target). $_"
            }
        }
    }
    throw "Arke cleanup did not finish. Retry uninstall after granting permission or complete cleanup in Arke settings. $_"
}
