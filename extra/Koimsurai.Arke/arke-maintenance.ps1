param(
    [Parameter(Mandatory)][ValidateSet('Refresh','Remove')][string]$Operation,
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$ExpectedHash
)
$ErrorActionPreference = 'Stop'
# Existing Scoop installations put arke.exe at the version root.
function Get-ArkeVersionDirectory([string]$Path) {
    $parent = Split-Path -Parent $Path
    if ((Split-Path -Leaf $parent) -ieq 'app') { return Split-Path -Parent $parent }
    return $parent
}
$versionDir = Get-ArkeVersionDirectory $Executable
$appRoot = Split-Path -Parent $versionDir
$relativePath = $Executable.Substring($versionDir.Length + 1)
$current = Join-Path (Join-Path $appRoot 'current') $relativePath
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
    if ((Split-Path -Leaf $Path) -ine 'arke.exe') { return $false }
    $versionPath = Get-ArkeVersionDirectory $Path
    return $versionPath -and (Split-Path -Parent $versionPath) -ieq $appRoot
}
function Get-OwnedMachineServer {
    $marker = Get-ItemPropertyValue -LiteralPath $class -Name RegisteredBy -ErrorAction SilentlyContinue
    $server = Get-ServerPath $class
    if ($marker -eq 'Open folders in Arke' -and (Test-AppServer $server)) { return $server }
    return ''
}
function Invoke-ArkeElevated([string[]]$Arguments) {
    if ((Get-FileHash -LiteralPath $Executable -Algorithm SHA256).Hash -ine $ExpectedHash) {
        throw 'Arke executable does not match its manifest hash.'
    }
    $p = Start-Process -FilePath $Executable -Verb RunAs -ArgumentList $Arguments -Wait -PassThru
    if ($p.ExitCode -ne 0) { throw "Arke $($Arguments -join ' ') failed (exit $($p.ExitCode))." }
}
function Invoke-ArkeHelper([string]$Flag) {
    Invoke-ArkeElevated @($Flag, ('"' + $Executable + '"'))
}
# The official installer copies the service into an administrator-only location.
# Never point LocalSystem at the user-writable Scoop directory or edit its ACL.
$serviceKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\ArkeIndex'
$serviceExe = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Arke\arke-indexd.exe'
function Get-ArkeIndexConfig {
    if (!(Test-Path -LiteralPath $serviceKey)) { return }
    $command = [string](Get-ItemPropertyValue -LiteralPath $serviceKey -Name ImagePath)
    $pattern = '^"' + [regex]::Escape($serviceExe) + '"\s+(?:--indexd\s+)?run(?<allow>(?:\s+--allow\s+S-\d+(?:-\d+)+)+)\s*$'
    $match = [regex]::Match($command, $pattern, [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (!$match.Success) { throw 'Unexpected ArkeIndex service configuration; manage it in Arke Settings.' }
    $allowed = @([regex]::Matches($match.Groups['allow'].Value, 'S-\d+(?:-\d+)+') | ForEach-Object { $_.Value })
    return @{ Allowed = $allowed; Command = $command }
}
function Update-ArkeIndex {
    $config = Get-ArkeIndexConfig
    if (!$config) { return }
    if ((Test-Path -LiteralPath $serviceExe -PathType Leaf) -and
        (Get-FileHash -LiteralPath $serviceExe -Algorithm SHA256).Hash -ieq $ExpectedHash) { return }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    # --indexd install preserves existing allowed SIDs, but adds the supplied SID.
    # Only refresh for an already-authorized current user; do not grant access.
    if ($sid -notin $config.Allowed) { throw 'The current user is not authorized for the existing ArkeIndex service.' }
    Invoke-ArkeElevated @('--indexd', 'install', '--user', $sid)
    $updated = Get-ArkeIndexConfig
    if (!$updated -or (Compare-Object @($config.Allowed | Sort-Object) @($updated.Allowed | Sort-Object)) -or
        !(Test-Path -LiteralPath $serviceExe -PathType Leaf) -or
        (Get-FileHash -LiteralPath $serviceExe -Algorithm SHA256).Hash -ine $ExpectedHash) {
        throw 'ArkeIndex service refresh could not be verified.'
    }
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
    try {
        Update-ArkeIndex
    } catch {
        Write-Warning "Arke background search service could not be refreshed. Update it in Arke Settings > Search, or retry the Scoop update with --force. $_"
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
    # Ask for search service removal explicitly before native cleanup touches
    # profile links. If UAC is declined, stop here, leaving the service intact.
    if (Get-ArkeIndexConfig) {
        Invoke-ArkeElevated @('--indexd', 'uninstall')
        if ((Test-Path -LiteralPath $serviceKey) -or (Test-Path -LiteralPath $serviceExe)) {
            throw 'ArkeIndex service or its protected executable remains.'
        }
    }
    # Scoop owns persistence and purge. Restore links if later native cleanup
    # fails so the installed application can still access its data.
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
