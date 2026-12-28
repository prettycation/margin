#Requires -Version 5.1
param([Parameter(Mandatory)][string]$InstallDir)

$ErrorActionPreference = 'Stop'
$daemonPaths = @("$InstallDir\app\wiri.exe", "$(Split-Path $InstallDir -Parent)\current\app\wiri.exe")
$daemons = @(Get-Process -Name wiri -ErrorAction SilentlyContinue | Where-Object { $_.Path -in $daemonPaths })
if (!$daemons) { return }
$failure = 'Wiri did not exit normally. Exit Wiri manually and retry.'
$session = (Get-Process -Id $PID).SessionId
if ($daemons.Count -ne 1 -or $daemons[0].SessionId -ne $session) { throw $failure }
$daemon = $daemons[0]

try {
    $pipePath = "$env:WIRI_PIPE".Trim()
    if (!$pipePath) {
        # Wiri uses a per-user, per-session pipe and replaces unsupported username characters.
        $userName = [Environment]::UserName -creplace '[\uD800-\uDBFF][\uDC00-\uDFFF]|[^a-zA-Z0-9_.-]', '_'
        if (!$userName) { $userName = 'user' }
        $pipePath = "\\.\pipe\wiri_control_${userName}_$session"
    }
    $localPipePrefix = '\\.\pipe\'
    if (!$pipePath.StartsWith($localPipePrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Wiri IPC must be a local named pipe.'
    }

    if (!('Margin.WiriPipe' -as [type])) {
        Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Margin
{
    public static class WiriPipe
    {
        [DllImport("kernel32.dll", SetLastError = true)]
        public static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out uint processId);
    }
}
'@
    }
    $pipeName = $pipePath.Substring($localPipePrefix.Length)
    $pipe = [IO.Pipes.NamedPipeClientStream]::new('.', $pipeName, [IO.Pipes.PipeDirection]::InOut)
    try {
        $pipe.Connect(3000)
        [uint32]$serverId = 0
        # An override or another installation can point wiri-ctl at a different daemon.
        if (![Margin.WiriPipe]::GetNamedPipeServerProcessId($pipe.SafePipeHandle, [ref]$serverId) -or $serverId -ne $daemon.Id) {
            throw 'The Wiri IPC endpoint belongs to a different process.'
        }
    } finally {
        $pipe.Dispose()
    }

    if ($daemon.HasExited) { return }
    $client = Start-Process -FilePath "$InstallDir\app\wiri-ctl.exe" -ArgumentList '--timeout', '3', 'quit' -NoNewWindow -PassThru
    try {
        if (!$client.WaitForExit(5000)) {
            Stop-Process -InputObject $client -ErrorAction SilentlyContinue
            throw 'wiri-ctl quit timed out.'
        }
        if ($client.ExitCode -ne 0) { throw "wiri-ctl quit returned exit code $($client.ExitCode)." }
    } finally {
        $client.Dispose()
    }
} catch {
    $failure = "$failure $($_.Exception.Message)"
}

# A concurrent normal exit can close the pipe before the client gets a reply.
if (!$daemon.WaitForExit(15000)) { throw $failure }
$remaining = Get-Process -Name wiri -ErrorAction SilentlyContinue | Where-Object { $_.Path -in $daemonPaths }
if ($remaining) { throw $failure }
