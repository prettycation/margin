function Test-AbyssAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $admin = [Security.Principal.WindowsBuiltInRole]::Administrator
    return [Security.Principal.WindowsPrincipal]::new($identity).IsInRole($admin)
}

function Test-AbyssDeveloperMode {
    $path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
    try {
        $value = Get-ItemProperty -LiteralPath $path -Name 'AllowDevelopmentWithoutDevLicense' -ErrorAction Stop
        return $value.AllowDevelopmentWithoutDevLicense -eq 1
    }
    catch {
        return $false
    }
}

function Get-AbyssUninstallActionLevel {
    param($ConfigValue)

    if ($null -ne $ConfigValue) {
        $text = [string]$ConfigValue
        if ($text -match '^[123]+$') {
            return $text
        }
    }
    return '123'
}

function Get-AbyssSearchRoots {
    param(
        [string]$ScoopDir,
        [string]$GlobalDir
    )
    $roots = @()
    if ($ScoopDir) { $roots += $ScoopDir }
    if ($GlobalDir -and $GlobalDir -ne $ScoopDir) { $roots += $GlobalDir }
    return $roots
}
