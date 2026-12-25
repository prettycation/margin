# Argus v0.9.2 release helpers. Do not elevate an executable in a writable Scoop directory.
param(
    [Parameter(Mandatory)][ValidateSet('Refresh','Remove')][string]$Operation,
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$ExpectedHash,
    [Parameter(Mandatory)][string]$AppRoot
)
$ErrorActionPreference = 'Stop'
$programFiles = [Environment]::GetFolderPath('ProgramFiles')
$protected = Join-Path $programFiles 'Argus Privileged'
$legacy = Join-Path $programFiles 'Argus Runtime'
$legacySetup = Join-Path $programFiles 'Argus Sensor Setup'
$serviceKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\ArgusPrivileged'
$taskmgrKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\taskmgr.exe'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$run = (Get-ItemProperty -LiteralPath $runKey -Name Argus -ErrorAction SilentlyContinue).Argus
$debugger = (Get-ItemProperty -LiteralPath $taskmgrKey -Name Debugger -ErrorAction SilentlyContinue).Debugger
$service = Test-Path -LiteralPath $serviceKey
# A separately installed Argus may be using the same machine-wide components.
$otherInstall = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Argus',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Argus') |
    Where-Object { Test-Path -LiteralPath $_ }
if ($otherInstall) {
    Write-Warning 'Another installed Argus may own the shared system components. Leaving them untouched.'
    return
}
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$needsHelper = if ($Operation -eq 'Refresh') { $service }
else {
    $service -or (Get-Service -Name ArgusPrivileged -ErrorAction SilentlyContinue) -or
    ($debugger -match 'argus-taskmgr-launcher\.exe') -or
    (Test-Path -LiteralPath $protected) -or (Test-Path -LiteralPath $legacy) -or
    (Test-Path -LiteralPath $legacySetup)
}
if ($needsHelper) {
    if ($ExpectedHash -notmatch '^[a-fA-F0-9]{64}$') { throw 'Missing Argus SHA-256 for maintenance.' }
    $request = @{
        Operation = $Operation
        Executable = [IO.Path]::GetFullPath($Executable)
        ExpectedHash = $ExpectedHash
        Sid = $sid
        Caller = $PID
    } | ConvertTo-Json -Compress
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($request))
    # The elevated process receives only the fixed maintenance code and data.
    # Copy into an admin-only directory before hashing and executing the copy.
    $maintenance = @'
$ErrorActionPreference = 'Stop'
try {
    $r = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('__PAYLOAD__')) | ConvertFrom-Json
    $root = [Environment]::GetFolderPath('ProgramFiles')
    $directory = Get-Item -LiteralPath $root
    $trusted = @('S-1-5-18', 'S-1-5-32-544', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    # Check the root and its ancestors against replacement/redirect. Ordinary
    # create-directory permission on a drive root is not a delete-child right.
    for ($parent = $directory; $parent; $parent = $parent.Parent) {
        if ($parent.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Program Files has a reparse-point ancestor.' }
        $acl = Get-Acl -LiteralPath $parent.FullName
        if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted) { throw 'Untrusted owner of Program Files or ancestor.' }
        $rights = [Security.AccessControl.FileSystemRights]'DeleteSubdirectoriesAndFiles, Delete, ChangePermissions, TakeOwnership'
        if ($parent.FullName -eq $root) {
            $rights = $rights -bor [Security.AccessControl.FileSystemRights]'Write, Delete'
        }
        foreach ($rule in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            if ($rule.AccessControlType -eq 'Allow' -and
                !($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -and
                $rule.IdentityReference.Value -notin $trusted -and ($rule.FileSystemRights -band $rights)) {
                throw 'Program Files or an ancestor permits unsafe writes.'
            }
        }
    }
    $stage = Join-Path $root ('Margin.ArgusMaintenance-' + [guid]::NewGuid().ToString('N'))
    $security = New-Object Security.AccessControl.DirectorySecurity
    $security.SetAccessRuleProtection($true, $false)
    foreach ($sid in @('S-1-5-18','S-1-5-32-544')) {
        $identity = [Security.Principal.SecurityIdentifier]::new($sid)
        $rule = [Security.AccessControl.FileSystemAccessRule]::new($identity, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')
        $security.AddAccessRule($rule)
    }
    $security.SetOwner(([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')))
    [void][IO.Directory]::CreateDirectory($stage, $security)
    try {
        $exe = Join-Path $stage 'argus.exe'
        Copy-Item -LiteralPath $r.Executable -Destination $exe
        if ((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash -ne $r.ExpectedHash) {
            throw 'Argus maintenance executable hash mismatch.'
        }
        if ($r.Operation -eq 'Refresh') {
            $arguments = @('--argus-service-refresh')
            $success = @(0)
        } elseif ($r.Operation -eq 'Remove') {
            if ($r.Sid -notmatch '^S-1-(5-21|12-1)(-\d+)+$' -or $r.Caller -notmatch '^\d+$') { throw 'Invalid Argus cleanup account.' }
            $arguments = @('--argus-portable-cleanup', 'dev.argus.taskmanager', [string]$r.Caller, $r.Sid)
            $success = @(0,100,101,102)
        } else { throw 'Invalid Argus maintenance operation.' }
        $result = Start-Process -FilePath $exe -WorkingDirectory $stage -ArgumentList $arguments -Wait -PassThru
        if ($result.ExitCode -notin $success) { throw "Argus helper returned $($result.ExitCode)." }
        $code = $result.ExitCode
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
    exit $code
} catch {
    Write-Error $_ -ErrorAction Continue
    exit 1
}
'@
    $maintenance = $maintenance.Replace('__PAYLOAD__', $payload)
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($maintenance))
    $powershell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    $params = @{
        FilePath = $powershell
        ArgumentList = @('-NoLogo','-NoProfile','-NonInteractive','-EncodedCommand',$encoded)
        WorkingDirectory = [Environment]::SystemDirectory
        Wait = $true
        PassThru = $true
    }
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    try {
        if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            & $powershell @($params.ArgumentList)
            $exitCode = $LASTEXITCODE
        } else {
            $params.Verb = 'RunAs'
            $exitCode = (Start-Process @params).ExitCode
        }
        if ($exitCode -notin @(0,100,101,102)) { throw "Argus maintenance failed (exit $exitCode)." }
        if ($exitCode -ne 0) { Write-Warning 'Argus cleanup will finish after open handles close or Windows restarts.' }
    } catch {
        if ($Operation -eq 'Refresh') {
            Write-Warning "Argus service was not refreshed. Update it from Argus settings. $_"
        } else {
            throw "Argus system cleanup did not finish. Complete cleanup in Argus and retry uninstall. $_"
        }
    }
}
if ($Operation -eq 'Remove' -and $run) {
    # Only delete the sign-in value if it names this Scoop app or Argus's own
    # protected launcher. Leave a separately configured executable alone.
    $program = if ($run -match '^\s*"([^"]+)"') { $Matches[1] }
    elseif ($run -match '^\s*(\S+)') { $Matches[1] }
    foreach ($root in @($AppRoot,$protected,$legacy)) {
        if ($program -and $program.StartsWith($root.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
            Remove-ItemProperty -LiteralPath $runKey -Name Argus -ErrorAction Stop
            break
        }
    }
}
