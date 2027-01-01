# abyss public API: utility

function A-Deny-Update {
    if ($cmd -ne 'update') { return }
    throw (Get-AbyssMessage -Name 'update.denied' -Arguments @{ app = $app } -DocsPath 'tips/update-denied')
}


function A-Ensure-Directory {
    param([string]$Path = $persist_dir)
    if (!$Path) { return }
    Ensure-AbyssDirectory $Path
}


function A-New-File {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [array]$Content,
        [string]$Encoding = 'utf8'
    )
    if ([System.IO.File]::Exists($Path)) { return }
    if ([System.IO.Directory]::Exists($Path)) {
        Remove-AbyssTree -Path $Path
    }
    else {
        Ensure-AbyssDirectory ([System.IO.Path]::GetDirectoryName($Path))
    }

    if ($PSBoundParameters.ContainsKey('Content')) {
        if ($Encoding -in @('utf8', 'utf8NoBom')) {
            $text = if ($null -eq $Content) { '' } else { (@($Content) -join "`r`n") + "`r`n" }
            [System.IO.File]::WriteAllText($Path, $text, [System.Text.UTF8Encoding]::new($false))
        }
        else {
            Set-Content -LiteralPath $Path -Value $Content -Encoding $Encoding -Force
        }
    }
    else {
        [System.IO.File]::WriteAllText($Path, '', [System.Text.UTF8Encoding]::new($false))
    }
}


function A-Stop-Process {
    param(
        [string[]]$Extra,
        [int]$TimeoutSec = 5
    )
    $timeoutMs = $TimeoutSec * 1000
    $stopValue = Get-AbyssField -Manifest $manifest -Path 'abyss.uninstall.stop_process'
    if ($Extra -and $Extra.Count -gt 0) {
        $tempManifest = @{
            abyss = @{
                uninstall = @{ stop_process = @($Extra) }
            }
        }
        $loc = Get-AbyssField -Manifest $manifest -Path 'abyss.location'
        if ($loc) { $tempManifest['abyss']['location'] = $loc }
        Stop-AbyssProcess -Manifest $tempManifest -Dir $dir -StatePath $__abgox_abyss.statePath -Global:([bool]$global) -KnownFolders $__abgox_abyss.knownFolders -UninstallActionLevel $__abgox_abyss.uninstallActionLevel -TimeoutMs $timeoutMs
        return
    }
    if ($null -eq $stopValue) {
        $tempManifest = @{ abyss = @{ uninstall = @{ stop_process = $true } } }
        $loc = Get-AbyssField -Manifest $manifest -Path 'abyss.location'
        if ($loc) { $tempManifest['abyss']['location'] = $loc }
        Stop-AbyssProcess -Manifest $tempManifest -Dir $dir -StatePath $__abgox_abyss.statePath -Global:([bool]$global) -KnownFolders $__abgox_abyss.knownFolders -UninstallActionLevel $__abgox_abyss.uninstallActionLevel -TimeoutMs $timeoutMs
        return
    }
    Stop-AbyssProcess -Manifest $manifest -Dir $dir -StatePath $__abgox_abyss.statePath -Global:([bool]$global) -KnownFolders $__abgox_abyss.knownFolders -UninstallActionLevel $__abgox_abyss.uninstallActionLevel -TimeoutMs $timeoutMs
}


function A-Hold-App {
    Start-AbyssHoldJob -Dir $dir
}


function A-Get-UninstallEntry {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$DisplayNamePattern,
        [string[]]$RequiredProperties = @()
    )
    $registryPaths = @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
    )
    foreach ($path in $registryPaths) {
        $items = Get-ChildItem -LiteralPath $path -ErrorAction SilentlyContinue | Get-ItemProperty -ErrorAction SilentlyContinue
        foreach ($item in $items) {
            if ($null -eq $item.DisplayName -or $item.DisplayName -notmatch $DisplayNamePattern) { continue }
            $valid = $true
            foreach ($property in @($RequiredProperties)) {
                if ([string]::IsNullOrWhiteSpace($property)) { continue }
                $value = $item.$property
                if ($null -eq $value -or [string]::IsNullOrWhiteSpace([string]$value)) {
                    $valid = $false
                    break
                }
            }
            if ($valid) { return $item }
        }
    }
    return $null
}
