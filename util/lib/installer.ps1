# Adapted from abgox/abyss; see ../LICENSE.
function M-Invoke-InstallerProcess {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [ValidateRange(1, 86400)][int]$TimeoutSec = 600,
        [int[]]$SuccessCodes = @(0, 1641, 3010)
    )
    $exe = M-Get-AbsolutePath $FilePath
    if (![IO.File]::Exists($exe)) { throw "Installer not found: $exe" }
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $exe
    # Caller supplies the intended Windows command-line quoting.
    $info.Arguments = $ArgumentList -join ' '
    $info.WorkingDirectory = Split-Path $exe -Parent
    $info.UseShellExecute = $false
    $process = [Diagnostics.Process]::Start($info)
    try {
        if (!$process.WaitForExit($TimeoutSec * 1000)) {
            try { $process.Kill() } catch { }
            throw "Installer timed out after $TimeoutSec seconds: $exe"
        }
        $code = $process.ExitCode
        if ($code -notin $SuccessCodes) { throw "Installer failed with exit code ${code}: $exe" }
        if ($code -in @(1641, 3010)) { Write-Warning "Installer returned reboot code $code." }
    } finally { $process.Dispose() }
}

function M-Invoke-UninstallerProcess {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [ValidateRange(1, 86400)][int]$TimeoutSec = 600
    )
    M-Invoke-InstallerProcess -FilePath $FilePath -ArgumentList $ArgumentList -TimeoutSec $TimeoutSec -SuccessCodes @(0, 1605, 1641, 3010)
}

function M-Install-Msi {
    param(
        [Parameter(Mandatory)][string]$Path,
        [string[]]$ArgumentList = @(),
        [ValidateRange(1, 86400)][int]$TimeoutSec = 600
    )
    $msi = M-Get-AbsolutePath $Path
    if (![IO.File]::Exists($msi)) { throw "MSI not found: $msi" }
    $quoted = '"' + $msi + '"'
    M-Invoke-InstallerProcess -FilePath "$env:SystemRoot\System32\msiexec.exe" -ArgumentList (@('/i', $quoted, '/quiet', '/norestart') + $ArgumentList) -TimeoutSec $TimeoutSec
}

function M-Uninstall-Msi {
    param(
        [Parameter(Mandatory)][guid]$ProductCode,
        [ValidateRange(1, 86400)][int]$TimeoutSec = 600
    )
    M-Invoke-UninstallerProcess -FilePath "$env:SystemRoot\System32\msiexec.exe" -ArgumentList @('/x', $ProductCode.ToString('B'), '/quiet', '/norestart') -TimeoutSec $TimeoutSec
}
