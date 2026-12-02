# Adapted from abgox/abyss; see ../LICENSE.
function M-Stop-AppProcess {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$InstallDir,
        [ValidateRange(1, 120)][int]$TimeoutSec = 5
    )
    $root = M-Get-AbsolutePath $InstallDir
    if ($root.TrimEnd('\', '/') -ieq [IO.Path]::GetPathRoot($root).TrimEnd('\', '/')) {
        throw 'Refusing to stop processes under a drive root.'
    }
    foreach ($process in Get-Process) {
        if ($process.Id -eq $PID) { continue }
        try { $exe = $process.Path } catch { continue }
        if (!$exe -or !(M-Test-PathPrefix $exe $root)) { continue }
        if ($PSCmdlet.ShouldProcess("$($process.Name) ($($process.Id))", 'Stop process')) {
            try {
                Stop-Process -Id $process.Id -Force -ErrorAction Stop
            } catch {
                if (Get-Process -Id $process.Id -ErrorAction SilentlyContinue) { throw }
            }
            if (!$process.WaitForExit($TimeoutSec * 1000)) { throw "Process still running: $($process.Id)" }
        }
    }
}
