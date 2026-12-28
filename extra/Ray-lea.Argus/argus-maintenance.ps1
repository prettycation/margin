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
$adminTask = "Argus.dev.argus.taskmanager.$sid"
$adminGrant = @("$protected\runtime\dev.argus.taskmanager\$sid\grant.json", "$legacy\dev.argus.taskmanager\$sid\grant.json") |
    Where-Object { Test-Path -LiteralPath $_ }
$needsHelper = if ($Operation -eq 'Refresh') {
    $service -or $adminGrant -or (Get-ScheduledTask -TaskName $adminTask -ErrorAction SilentlyContinue)
}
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
        AppRoot = [IO.Path]::GetFullPath($AppRoot)
        Caller = $PID
    } | ConvertTo-Json -Compress
    $payload = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($request))
    # The elevated process receives only the fixed maintenance code and data.
    # Copy into an admin-only directory before hashing and executing the copy.
    $maintenance = @'
$ErrorActionPreference = 'Stop'
# Use only the system module and executable search paths in the elevated
# process, not user-writable paths inherited from the Scoop shell.
$env:PSModulePath = Join-Path $PSHOME 'Modules'
$env:PATH = [Environment]::SystemDirectory + ';' + [Environment]::GetFolderPath('Windows')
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
    # The account runtime is owned by Argus. Never stage into a writable
    # directory or follow a reparse point; check each component before use.
    function Assert-ArgusProtected([string]$path) {
        $item = Get-Item -LiteralPath $path -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unsafe Argus reparse point: $path" }
        $acl = Get-Acl -LiteralPath $path
        if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted) { throw "Untrusted Argus owner: $path" }
        $rights = [Security.AccessControl.FileSystemRights]'Write, Delete, DeleteSubdirectoriesAndFiles, ChangePermissions, TakeOwnership'
        foreach ($rule in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            if ($rule.AccessControlType -eq 'Allow' -and
                !($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) -and
                $rule.IdentityReference.Value -notin $trusted -and ($rule.FileSystemRights -band $rights)) {
                throw "Unsafe Argus write permission: $path"
            }
        }
    }
    function Update-ArgusAdmin([string]$verifiedExe) {
        if ($r.Sid -notmatch '^S-1-(5-21|12-1)(-\d+)+$') { throw 'Invalid Argus account.' }
        $task = Get-ScheduledTask -TaskName "Argus.dev.argus.taskmanager.$($r.Sid)" -ErrorAction SilentlyContinue
        if (!$task) { return } # Never create a new authorization.
        if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne $r.Sid) {
            throw 'Administrator startup refresh requires elevation of the same Windows account.'
        }
        $id = 'dev.argus.taskmanager'
        $dirs = @("$root\Argus Privileged\runtime\$id\$($r.Sid)", "$root\Argus Runtime\$id\$($r.Sid)")
        $accountDir = $dirs | Where-Object { Test-Path -LiteralPath (Join-Path $_ 'grant.json') } | Select-Object -First 1
        if (!$accountDir) { throw 'Existing Argus grant is missing; repair authorization in Argus.' }
        # Validate ancestors from Program Files down, before inspecting the record.
        $relative = $accountDir.Substring($root.TrimEnd('\').Length + 1)
        $parent = $root
        foreach ($part in $relative.Split('\')) {
            $parent = Join-Path $parent $part
            Assert-ArgusProtected $parent
        }
        $grantPath = Join-Path $accountDir 'grant.json'
        $launchPath = Join-Path $accountDir 'launch.json'
        Assert-ArgusProtected $grantPath
        Assert-ArgusProtected $launchPath
        $grant = Get-Content -LiteralPath $grantPath -Raw | ConvertFrom-Json
        $launch = Get-Content -LiteralPath $launchPath -Raw | ConvertFrom-Json
        $source = Join-Path $r.AppRoot 'current\app\argus.exe'
        if ($grant.source -ne $source -or $launch.source -ne $source) {
            throw 'Existing Argus authorization does not point at this Scoop current path. Leaving it unchanged.'
        }
        # The per-account repair preserves the original source only when
        # Argus recognizes the running image as one of its account copies.
        $newDir = "$root\Argus Privileged\runtime\$id\$($r.Sid)"
        $versionInfo = [Diagnostics.FileVersionInfo]::GetVersionInfo($verifiedExe)
        if ($versionInfo.FileMajorPart -eq 0 -and $versionInfo.FileMinorPart -lt 10) {
            $copy = Join-Path $accountDir ("argus-admin-" + [guid]::NewGuid().ToString() + ".exe")
        } else {
            # Argus 0.10.0 replaced GUID names with numbered .old names
            # and uses only the current protected runtime directory.
            if ($accountDir -ne $newDir) { throw 'Legacy Argus authorization requires repair in Argus settings.' }
            $copy = $null
            foreach ($name in @('argus-admin.old.exe') + @(2..9 | ForEach-Object { "argus-admin.old-$_.exe" })) {
                $candidate = Join-Path $accountDir $name
                if (!(Test-Path -LiteralPath $candidate)) {
                    $copy = $candidate
                    break
                }
            }
            if (!$copy) { throw 'No available protected Argus administrator staging filename.' }
        }
        # CreateNew and an explicit DACL protect the staged image.
        $acl = New-Object Security.AccessControl.FileSecurity
        $acl.SetAccessRuleProtection($true, $false)
        foreach ($trustedSid in @('S-1-5-18','S-1-5-32-544')) {
            $identity = [Security.Principal.SecurityIdentifier]::new($trustedSid)
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($identity, 'FullControl', 'Allow'))
        }
        $acl.SetOwner([Security.Principal.SecurityIdentifier]::new('S-1-5-32-544'))
        $created = $false
        try {
            $output = [IO.FileStream]::new($copy, [IO.FileMode]::CreateNew, [Security.AccessControl.FileSystemRights]::FullControl, [IO.FileShare]::None, 4096, [IO.FileOptions]::None, $acl)
            $created = $true
            try {
                $inputFile = [IO.File]::OpenRead($verifiedExe)
                try { $inputFile.CopyTo($output) } finally { $inputFile.Dispose() }
            } finally { $output.Dispose() }
            if ((Get-FileHash -LiteralPath $copy -Algorithm SHA256).Hash -ne $r.ExpectedHash) { throw 'Argus admin staging hash mismatch.' }
            Assert-ArgusProtected $copy
            $process = Start-Process -FilePath $copy -WorkingDirectory $stage -ArgumentList @('--argus-admin-manage','enable',$r.Sid) -Wait -PassThru
            if ($process.ExitCode -ne 0) { throw "Argus administrator refresh returned $($process.ExitCode)." }
            # Confirm both records still name the original source and the
            # official transaction wrote the new release, not our stage.
            foreach ($record in @('grant.json','launch.json')) {
                $data = Get-Content -LiteralPath (Join-Path $newDir $record) -Raw | ConvertFrom-Json
                if ($data.source -ne $source -or $data.image -ne 'argus-admin.exe') { throw "Unexpected Argus $record after refresh." }
            }
            if ((Get-FileHash -LiteralPath (Join-Path $newDir 'argus-admin.exe')).Hash -ne $r.ExpectedHash) { throw 'Argus administrator copy did not refresh.' }
            Write-Host 'Argus administrator startup refreshed; original authorization source preserved.'
        } finally {
            if ($created -and (Test-Path -LiteralPath $copy)) { Remove-Item -LiteralPath $copy -Force }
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
            $result = Start-Process -FilePath $exe -WorkingDirectory $stage -ArgumentList @('--argus-close-copies') -Wait -PassThru
            if ($result.ExitCode -ne 0) { throw "Argus close-copies returned $($result.ExitCode)." }
            $result = Start-Process -FilePath $exe -WorkingDirectory $stage -ArgumentList @('--argus-service-refresh') -Wait -PassThru
            if ($result.ExitCode -ne 0) { throw "Argus service refresh returned $($result.ExitCode)." }
            Update-ArgusAdmin $exe
            $code = 0
        } elseif ($r.Operation -eq 'Remove') {
            if ($r.Sid -notmatch '^S-1-(5-21|12-1)(-\d+)+$' -or $r.Caller -notmatch '^\d+$') { throw 'Invalid Argus cleanup account.' }
            $arguments = @('--argus-portable-cleanup', 'dev.argus.taskmanager', [string]$r.Caller, $r.Sid)
            $success = @(0,100,101,102)
        } else { throw 'Invalid Argus maintenance operation.' }
        if ($r.Operation -eq 'Remove') {
            $result = Start-Process -FilePath $exe -WorkingDirectory $stage -ArgumentList $arguments -Wait -PassThru
            if ($result.ExitCode -notin $success) { throw "Argus helper returned $($result.ExitCode)." }
            $code = $result.ExitCode
        }
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
    exit $code
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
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
            Write-Warning "Argus system components could not be fully refreshed. Repair them from Argus settings. $_"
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
