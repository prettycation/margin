function Get-AbyssInstallDir {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Location,
        [object[]]$KnownFolders
    )
    if ($Location) {
        return (Expand-AbyssSpecialPath -Path $Location -KnownFolders $KnownFolders)
    }
    return [System.IO.Path]::Combine($Dir, 'app')
}

function Find-AbyssFilePatternMatch {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Pattern,
        [Parameter(Mandatory = $true)]
        [string]$BaseDir
    )
    if (!$Pattern -or $Pattern.IndexOfAny([char[]]@('*', '?')) -lt 0) { return $null }
    $isRelative = ![System.IO.Path]::IsPathRooted($Pattern)
    $matchByLeafName = $isRelative -and $Pattern.IndexOfAny([char[]]@('\', '/')) -lt 0
    $fullPattern = if ($isRelative) { [System.IO.Path]::Combine($BaseDir, $Pattern) } else { $Pattern }
    $wildcardIndex = $fullPattern.IndexOfAny([char[]]@('*', '?'))
    if ($wildcardIndex -lt 0) { return $null }
    $prefix = $fullPattern.Substring(0, $wildcardIndex)
    $searchRoot = [System.IO.Path]::GetDirectoryName($prefix + '__abyss__')
    if (!$searchRoot) {
        if ($prefix -match '^[A-Za-z]:[\\/]?$') {
            $searchRoot = $prefix.Substring(0, 2) + '\'
        }
        else {
            return $null
        }
    }
    if (![System.IO.Directory]::Exists($searchRoot)) { return $null }
    $matches = @(Get-ChildItem -LiteralPath $searchRoot -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object {
            if ($matchByLeafName) { $_.Name -like $Pattern }
            else { $_.FullName -like $fullPattern }
        } |
        Sort-Object @{ Expression = { $_.LastWriteTimeUtc }; Descending = $true }, @{ Expression = { $_.FullName }; Descending = $false })
    if ($matches.Count -eq 0) { return $null }
    return $matches[0].FullName
}

function Find-AbyssFileByLeafName {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Leaf,
        [string[]]$Roots
    )
    if (!$Leaf) { return $null }
    $matches = @()
    foreach ($root in @($Roots | Where-Object { $_ } | Sort-Object -Unique)) {
        if (![System.IO.Directory]::Exists($root)) { continue }
        $matches += @(Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -eq $Leaf })
    }
    if ($matches.Count -eq 0) { return $null }
    $sorted = @($matches |
        Sort-Object @{ Expression = { $_.LastWriteTimeUtc }; Descending = $true }, @{ Expression = { $_.FullName }; Descending = $false })
    return $sorted[0].FullName
}

function Get-AbyssInstallerFile {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Installer,
        [array]$DefaultFileNames,
        [object[]]$KnownFolders
    )
    if ($Installer) {
        $expanded = Expand-AbyssSpecialPath -Path $Installer -KnownFolders $KnownFolders
        $path = Get-AbyssAbsolutePath -Path $expanded -Parent $Dir -Dir $Dir
        if ([System.IO.File]::Exists($path)) {
            return [System.IO.Path]::GetFullPath($path)
        }
        $match = Find-AbyssFilePatternMatch -Pattern $expanded -BaseDir $Dir
        if ($match) {
            return [System.IO.Path]::GetFullPath($match)
        }
        throw (Get-AbyssMessage -Name 'installer.notFound' -Arguments @{ path = $path })
    }

    $firstName = @($DefaultFileNames | Where-Object { $_ })[0]
    if (!$firstName) {
        throw (Get-AbyssMessage -Name 'installer.noDownloadedFile')
    }
    $defaultPath = [System.IO.Path]::Combine($Dir, [string]$firstName)
    if (![System.IO.File]::Exists($defaultPath)) {
        throw (Get-AbyssMessage -Name 'installer.notFound' -Arguments @{ path = $defaultPath })
    }
    return [System.IO.Path]::GetFullPath($defaultPath)
}

function Resolve-AbyssUninstallerPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Uninstaller,
        [string]$Location,
        [object[]]$KnownFolders
    )
    if (!$Uninstaller) { return $null }

    $expanded = Expand-AbyssSpecialPath -Path $Uninstaller -KnownFolders $KnownFolders
    $baseDir = if ($Location) { Expand-AbyssSpecialPath -Path $Location -KnownFolders $KnownFolders } else { $Dir }
    $candidate = Get-AbyssAbsolutePath -Path $expanded -Parent $baseDir -Dir $Dir
    if ([System.IO.File]::Exists($candidate)) {
        return [System.IO.Path]::GetFullPath($candidate)
    }
    if ($candidate.IndexOfAny([char[]]@('*', '?')) -ge 0) {
        $match = Find-AbyssFilePatternMatch -Pattern $expanded -BaseDir $baseDir
        if ($match) {
            return [System.IO.Path]::GetFullPath($match)
        }
        return $candidate
    }
    $leaf = [System.IO.Path]::GetFileName($candidate)
    $fallbackRoots = @($Dir)
    if ($Location) { $fallbackRoots += $baseDir }
    $fallback = Find-AbyssFileByLeafName -Leaf $leaf -Roots $fallbackRoots
    if ($fallback) {
        return [System.IO.Path]::GetFullPath($fallback)
    }
    return [System.IO.Path]::GetFullPath($candidate)
}

function Resolve-AbyssUninstallerPathWithWait {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Uninstaller,
        [string]$Location,
        [object[]]$KnownFolders,
        [int]$TimeoutMs = 5000
    )
    if (!$Uninstaller) { return $null }
    $elapsed = 0
    while ($true) {
        $resolved = Resolve-AbyssUninstallerPath -Dir $Dir -Uninstaller $Uninstaller -Location $Location -KnownFolders $KnownFolders
        if ($resolved -and [System.IO.File]::Exists($resolved)) {
            return [System.IO.Path]::GetFullPath($resolved)
        }
        if ($elapsed -ge $TimeoutMs) {
            return $resolved
        }
        Start-Sleep -Milliseconds 100
        $elapsed += 100
    }
}

function Test-AbyssLogArguments {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Method,
        [array]$ArgumentList
    )

    $methodLower = $Method.ToLowerInvariant()
    foreach ($item in @($ArgumentList)) {
        if ($null -eq $item) { continue }
        $arg = ([string]$item).Trim()
        if (!$arg) { continue }
        switch ($methodLower) {
            'inno' { if ($arg -match '(?i)^/LOG(?:=.*)?$') { return $true } }
            'burn' { if ($arg -match '(?i)^/LOG(?:=.*)?$') { return $true } }
            'msi' { if ($arg -match '(?i)^/L(?:\*?[A-Za-z*]*)?(?:=.*)?$') { return $true } }
        }
    }
    return $false
}

function Add-AbyssLogArguments {
    param(
        [string]$Method,
        [ValidateSet('install', 'uninstall')]
        [string]$Action,
        [array]$ArgumentList,
        [string]$App,
        [string]$Version
    )

    $list = @($ArgumentList)
    if (!$App -or !$Version -or !$Method) {
        return $list
    }
    $methodLower = $Method.ToLowerInvariant()
    if ($methodLower -notin @('inno', 'msi', 'burn')) {
        return $list
    }
    if (Test-AbyssLogArguments -Method $methodLower -ArgumentList $list) {
        return $list
    }

    $tempDir = if ($env:TEMP) { $env:TEMP } else { [System.IO.Path]::GetTempPath() }
    $logPath = [System.IO.Path]::Combine($tempDir, "Scoop_${App}@${Version}_${Action}.log")
    $logArgs = switch ($methodLower) {
        'inno' { @("/Log=`"$logPath`"") }
        'msi' { @('/lvx*', "`"$logPath`"") }
        'burn' { @('/log', "`"$logPath`"") }
    }
    if ($logArgs.Count -eq 0) {
        return $list
    }

    $insertAt = $list.Count
    if ($list.Count -gt 0 -and ([string]$list[$list.Count - 1]) -match '^(?i)/(?:D|Dir)=') {
        $insertAt = $list.Count - 1
    }
    $result = @()
    for ($i = 0; $i -lt $list.Count; $i++) {
        if ($i -eq $insertAt) { $result += $logArgs }
        $result += $list[$i]
    }
    if ($insertAt -eq $list.Count) {
        $result += $logArgs
    }
    return $result
}

function New-AbyssProcessJob {
    try {
        $type = 'AbyssProcessJob' -as [type]
        if ($null -eq $type) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public sealed class AbyssProcessJob : IDisposable
{
    [StructLayout(LayoutKind.Sequential)]
    private struct JOBOBJECT_BASIC_ACCOUNTING_INFORMATION
    {
        public long TotalUserTime;
        public long TotalKernelTime;
        public long ThisPeriodTotalUserTime;
        public long ThisPeriodTotalKernelTime;
        public uint TotalPageFaultCount;
        public uint TotalProcesses;
        public uint ActiveProcesses;
        public uint TotalTerminatedProcesses;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr CreateJobObject(IntPtr lpJobAttributes, string lpName);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool AssignProcessToJobObject(IntPtr hJob, IntPtr hProcess);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool QueryInformationJobObject(IntPtr hJob, int infoClass, out JOBOBJECT_BASIC_ACCOUNTING_INFORMATION info, uint infoLength, out uint returnLength);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool TerminateJobObject(IntPtr hJob, uint exitCode);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    private IntPtr handle;

    public AbyssProcessJob()
    {
        handle = CreateJobObject(IntPtr.Zero, null);
    }

    public bool IsValid
    {
        get { return handle != IntPtr.Zero; }
    }

    public bool Assign(IntPtr processHandle)
    {
        return handle != IntPtr.Zero && AssignProcessToJobObject(handle, processHandle);
    }

    public int ActiveProcessCount()
    {
        if (handle == IntPtr.Zero) { return -1; }
        JOBOBJECT_BASIC_ACCOUNTING_INFORMATION info;
        uint returned;
        uint length = (uint)Marshal.SizeOf(typeof(JOBOBJECT_BASIC_ACCOUNTING_INFORMATION));
        if (!QueryInformationJobObject(handle, 1, out info, length, out returned)) { return -1; }
        return (int)info.ActiveProcesses;
    }

    public void Terminate()
    {
        if (handle != IntPtr.Zero) { TerminateJobObject(handle, 1); }
    }

    public void Dispose()
    {
        if (handle != IntPtr.Zero)
        {
            CloseHandle(handle);
            handle = IntPtr.Zero;
        }
    }
}
'@ -Language CSharp -ErrorAction Stop
            $type = 'AbyssProcessJob' -as [type]
        }
        if ($null -eq $type) { return $null }
        return [System.Activator]::CreateInstance($type)
    }
    catch {
        return $null
    }
}

function Get-AbyssProcessInvocationText {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [array]$ArgumentList,
        [ValidateSet('process', 'installer', 'uninstaller')]
        [string]$Role = 'process'
    )

    $runningName = switch ($Role) {
        'installer' { 'process.running.installer' }
        'uninstaller' { 'process.running.uninstaller' }
        default { 'process.running.process' }
    }
    $fileName = [System.IO.Path]::GetFileName($FilePath)
    $flatArgs = @($ArgumentList | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
    if ($flatArgs.Count -eq 0) {
        return (Get-AbyssMessage -Name $runningName -Arguments @{ path = $fileName; args = '' })
    }

    $joinedArgs = $flatArgs -join ' '
    if ($flatArgs.Count -le 3 -and $joinedArgs.Length -le 100) {
        return (Get-AbyssMessage -Name $runningName -Arguments @{ path = $fileName; args = ' ' + $joinedArgs })
    }

    $lines = @(Get-AbyssMessage -Name $runningName -Arguments @{ path = $fileName; args = '' })
    $lines += '  ' + (Get-AbyssMessage -Name 'process.arguments' -Arguments @{})
    foreach ($arg in $flatArgs) {
        $lines += '    ' + $arg
    }
    return ($lines -join "`n")
}

function Invoke-AbyssProcess {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600,
        [int[]]$AllowedExitCodes = @(0),
        [switch]$WaitForDescendants,
        [ValidateSet('process', 'installer', 'uninstaller')]
        [string]$Role = 'process'
    )

    if (![System.IO.File]::Exists($FilePath)) {
        throw (Get-AbyssMessage -Name 'process.fileNotFound' -Arguments @{ path = $FilePath })
    }

    $flatArgs = @()
    foreach ($item in @($ArgumentList)) {
        if ($null -eq $item) { continue }
        if ($item -is [System.Collections.IEnumerable] -and $item -isnot [string]) {
            foreach ($sub in @($item)) {
                if ($null -ne $sub) { $flatArgs += [string]$sub }
            }
        }
        else {
            $flatArgs += [string]$item
        }
    }

    Microsoft.PowerShell.Utility\Write-Host (Get-AbyssProcessInvocationText -FilePath $FilePath -ArgumentList $flatArgs -Role $Role)
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    $psi.Arguments = if ($flatArgs.Count -gt 0) { $flatArgs -join ' ' } else { '' }
    $psi.WorkingDirectory = [System.IO.Path]::GetDirectoryName($FilePath)
    $psi.UseShellExecute = $false

    $process = $null
    $job = $null
    if ($WaitForDescendants) {
        $job = New-AbyssProcessJob
    }
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $process = [System.Diagnostics.Process]::Start($psi)
        if ($null -eq $process) {
            throw (Get-AbyssMessage -Name 'process.startFailed' -Arguments @{ path = $FilePath })
        }

        if ($job -and $job.IsValid) {
            $assigned = $false
            try {
                $assigned = $job.Assign($process.Handle)
            }
            catch {
                $assigned = $false
            }
            if (!$assigned) {
                $job.Dispose()
                $job = $null
            }
        }

        $timeoutMs = [Math]::Max(0, $TimeoutSec * 1000)
        if (!$process.WaitForExit($timeoutMs)) {
            if ($job) {
                $job.Terminate()
            }
            else {
                try { $process.Kill() } catch { }
            }
            throw (Get-AbyssMessage -Name 'process.timedOut' -Arguments @{ timeout = $TimeoutSec; path = $FilePath })
        }

        $exitCode = $process.ExitCode
        if ($job) {
            while ($true) {
                $activeCount = $job.ActiveProcessCount()
                if ($activeCount -le 0) { break }
                if ($stopwatch.ElapsedMilliseconds -ge $TimeoutSec * 1000) {
                    $job.Terminate()
                    throw (Get-AbyssMessage -Name 'process.timedOut' -Arguments @{ timeout = $TimeoutSec; path = $FilePath })
                }
                Start-Sleep -Milliseconds 100
            }
        }

        if ($exitCode -notin $AllowedExitCodes) {
            throw (Get-AbyssMessage -Name 'process.exitCode' -Arguments @{ code = $exitCode; path = $FilePath })
        }
    }
    finally {
        if ($job) { $job.Dispose() }
        if ($process) { $process.Dispose() }
    }
}

function Invoke-AbyssInstallerProcess {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    Invoke-AbyssProcess -FilePath $FilePath -ArgumentList $ArgumentList -TimeoutSec $TimeoutSec -AllowedExitCodes @(0, 1641, 3010) -Role 'installer'
}

function Invoke-AbyssUninstallerProcess {
    param(
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600
    )
    if (![System.IO.File]::Exists($FilePath)) {
        Microsoft.PowerShell.Utility\Write-Warning (Get-AbyssMessage -Name 'uninstaller.notFound.path' -Arguments @{ path = $FilePath })
        return
    }
    Invoke-AbyssProcess -FilePath $FilePath -ArgumentList $ArgumentList -TimeoutSec $TimeoutSec -AllowedExitCodes @(0, 1605, 1641, 3010) -WaitForDescendants -Role 'uninstaller'
}

function Set-AbyssInstallState {
    param(
        [string]$StatePath,
        [System.Collections.IDictionary]$Values
    )
    if (!$StatePath) { return }
    Update-AbyssState -Path $StatePath -Update {
        param($s)
        if (!$s.ContainsKey('install') -or $s['install'] -isnot [System.Collections.IDictionary]) {
            $s['install'] = @{}
        }
        foreach ($key in $Values.Keys) {
            $s['install'][$key] = $Values[$key]
        }
        return $s
    } | Out-Null
}

function Get-AbyssStateInstallValue {
    param(
        [string]$StatePath,
        [string]$Name
    )
    if (!$StatePath) { return $null }
    $state = Read-AbyssState -Path $StatePath
    if ($null -eq $state -or !$state.ContainsKey('install') -or $state['install'] -isnot [System.Collections.IDictionary]) {
        return $null
    }
    if (!$state['install'].ContainsKey($Name)) { return $null }
    return $state['install'][$Name]
}

function Install-AbyssApp {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Installer,
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600,
        [string]$Location,
        [array]$DefaultFileNames,
        [string]$StatePath,
        [object[]]$KnownFolders
    )

    $installerPath = Get-AbyssInstallerFile -Dir $Dir -Installer $Installer -DefaultFileNames $DefaultFileNames -KnownFolders $KnownFolders

    Invoke-AbyssInstallerProcess -FilePath $installerPath -ArgumentList $ArgumentList -TimeoutSec $TimeoutSec

    $uninstallerPath = $null
    if ($Uninstaller) {
        $uninstallerPath = Resolve-AbyssUninstallerPathWithWait -Dir $Dir -Uninstaller $Uninstaller -Location $Location -KnownFolders $KnownFolders
        if (!$uninstallerPath -or ![System.IO.File]::Exists($uninstallerPath)) {
            throw (Get-AbyssMessage -Name 'uninstaller.notFound.path' -Arguments @{ path = $uninstallerPath })
        }
    }

    $sameAsUninstaller = $false
    if ($uninstallerPath) {
        $sameAsUninstaller = [string]::Equals($installerPath, $uninstallerPath, [System.StringComparison]::OrdinalIgnoreCase)
    }
    if (!$sameAsUninstaller -and [System.IO.File]::Exists($installerPath)) {
        Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
    }

    Set-AbyssInstallState -StatePath $StatePath -Values @{
        method      = 'app'
        installer   = $installerPath
        uninstaller = $uninstallerPath
        args        = @($ArgumentList)
    }

    return @{
        Installer   = $installerPath
        Uninstaller = $uninstallerPath
    }
}

function Uninstall-AbyssApp {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600,
        [string]$Location,
        [string]$StatePath,
        [object[]]$KnownFolders,
        [switch]$Purge
    )

    if (!$Uninstaller -and $StatePath) {
        $Uninstaller = [string](Get-AbyssStateInstallValue -StatePath $StatePath -Name 'uninstaller')
    }
    if (!$Uninstaller) { return }

    $uninstallerPath = Resolve-AbyssUninstallerPath -Dir $Dir -Uninstaller $Uninstaller -Location $Location -KnownFolders $KnownFolders
    if (!$uninstallerPath -or ![System.IO.File]::Exists($uninstallerPath)) {
        Microsoft.PowerShell.Utility\Write-Warning (Get-AbyssMessage -Name 'uninstaller.notFound.path' -Arguments @{ path = $uninstallerPath })
        return
    }

    $argsArray = if ($null -eq $ArgumentList) { @() } else { @($ArgumentList) }
    Invoke-AbyssUninstallerProcess -FilePath $uninstallerPath -ArgumentList $argsArray -TimeoutSec $TimeoutSec
    Remove-AbyssRecreatedLinkPaths -StatePath $StatePath -Purge:$Purge
}

function Install-AbyssInno {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Installer,
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600,
        [string]$Location,
        [array]$DefaultFileNames,
        [string]$StatePath,
        [object[]]$KnownFolders
    )

    $installerPath = Get-AbyssInstallerFile -Dir $Dir -Installer $Installer -DefaultFileNames $DefaultFileNames -KnownFolders $KnownFolders
    $installDir = Get-AbyssInstallDir -Dir $Dir -Location $Location -KnownFolders $KnownFolders

    Invoke-AbyssInstallerProcess -FilePath $installerPath -ArgumentList $ArgumentList -TimeoutSec $TimeoutSec

    $uninstallerPath = $null
    if ($Uninstaller) {
        $uninstallerPath = Resolve-AbyssUninstallerPathWithWait -Dir $Dir -Uninstaller $Uninstaller -Location $Location -KnownFolders $KnownFolders
        if (!$uninstallerPath -or ![System.IO.File]::Exists($uninstallerPath)) {
            throw (Get-AbyssMessage -Name 'uninstaller.notFound.path' -Arguments @{ path = $uninstallerPath })
        }
    }
    else {
        $found = Get-ChildItem -LiteralPath $installDir -Filter 'unins*.exe' -Recurse -File -Force -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($found) { $uninstallerPath = $found.FullName }
    }
    if ([System.IO.File]::Exists($installerPath)) {
        $same = $uninstallerPath -and [string]::Equals($installerPath, $uninstallerPath, [System.StringComparison]::OrdinalIgnoreCase)
        if (!$same) {
            Remove-Item -LiteralPath $installerPath -Force -ErrorAction SilentlyContinue
        }
    }

    Set-AbyssInstallState -StatePath $StatePath -Values @{
        method      = 'inno'
        installer   = $installerPath
        uninstaller = $uninstallerPath
        args        = @($ArgumentList)
    }

    return @{
        Installer   = $installerPath
        Uninstaller = $uninstallerPath
    }
}

function Uninstall-AbyssInno {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600,
        [string]$Location,
        [string]$StatePath,
        [object[]]$KnownFolders,
        [switch]$Purge
    )

    if (!$Uninstaller -and $StatePath) {
        $Uninstaller = [string](Get-AbyssStateInstallValue -StatePath $StatePath -Name 'uninstaller')
    }
    $uninstallerPath = $null
    if ($Uninstaller) {
        $uninstallerPath = Resolve-AbyssUninstallerPath -Dir $Dir -Uninstaller $Uninstaller -Location $Location -KnownFolders $KnownFolders
    }
    else {
        $installDir = Get-AbyssInstallDir -Dir $Dir -Location $Location -KnownFolders $KnownFolders
        $found = Get-ChildItem -LiteralPath $installDir -Filter 'unins*.exe' -Recurse -File -Force -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($found) { $uninstallerPath = $found.FullName }
    }
    if (!$uninstallerPath) {
        Microsoft.PowerShell.Utility\Write-Warning (Get-AbyssMessage -Name 'uninstaller.notFound')
        return
    }

    $argsArray = if ($null -eq $ArgumentList) { @() } else { @($ArgumentList) }
    Invoke-AbyssUninstallerProcess -FilePath $uninstallerPath -ArgumentList $argsArray -TimeoutSec $TimeoutSec
    Remove-AbyssRecreatedLinkPaths -StatePath $StatePath -Purge:$Purge
}

function Get-AbyssMsiexecPath {
    $candidates = @(
        'C:\Windows\SysWOW64\msiexec.exe',
        'C:\Windows\System32\msiexec.exe'
    )
    foreach ($candidate in $candidates) {
        if ([System.IO.File]::Exists($candidate)) { return $candidate }
    }
    throw (Get-AbyssMessage -Name 'msiexec.notFound')
}

function Get-AbyssMsiInstallArgs {
    param(
        [Parameter(Mandatory = $true)]
        [string]$MsiPath,
        [array]$ArgumentList
    )
    $result = @('/i', "`"$MsiPath`"")
    foreach ($arg in @($ArgumentList)) {
        if ($null -ne $arg) { $result += [string]$arg }
    }
    return $result
}

function Get-AbyssMsiUninstallArgs {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ProductCode,
        [array]$ArgumentList
    )
    $result = @('/x', "`"$ProductCode`"")
    foreach ($arg in @($ArgumentList)) {
        if ($null -ne $arg) { $result += [string]$arg }
    }
    return $result
}

function Install-AbyssBurn {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Installer,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600,
        [array]$DefaultFileNames,
        [string]$StatePath,
        [string]$App,
        [string]$Version,
        [object[]]$KnownFolders
    )

    $installerPath = Get-AbyssInstallerFile -Dir $Dir -Installer $Installer -DefaultFileNames $DefaultFileNames -KnownFolders $KnownFolders
    Invoke-AbyssInstallerProcess -FilePath $installerPath -ArgumentList $ArgumentList -TimeoutSec $TimeoutSec

    $uninstallerPath = $null
    if ($App -and $Version) {
        $logPath = [System.IO.Path]::Combine($env:TEMP, "Scoop_${App}@${Version}_install_burn.log")
        if ([System.IO.File]::Exists($logPath)) {
            try {
                $log = Get-Content -LiteralPath $logPath -ErrorAction SilentlyContinue
                $guid = $log | Select-String 'WixBundleProviderKey = ([0-9A-Fa-f\-]{36})' | ForEach-Object { $_.Matches.Groups[1].Value } | Select-Object -First 1
                if (!$guid) {
                    $guid = $log | Select-String 'SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\\{([0-9A-Fa-f\-]{36})\}' | ForEach-Object { $_.Matches.Groups[1].Value } | Select-Object -First 1
                }
                if ($guid) {
                    $candidate = Get-ChildItem -LiteralPath "$env:ProgramData\Package Cache\{$guid}" -File -Filter '*.exe' -Force -ErrorAction SilentlyContinue | Select-Object -First 1
                    if ($candidate) { $uninstallerPath = $candidate.FullName }
                }
            }
            catch { }
        }
    }
    if (!$uninstallerPath) { $uninstallerPath = $installerPath }

    Set-AbyssInstallState -StatePath $StatePath -Values @{
        method      = 'burn'
        installer   = $installerPath
        uninstaller = $uninstallerPath
        args        = @($ArgumentList)
    }

    return @{
        Installer   = $installerPath
        Uninstaller = $uninstallerPath
    }
}

function Get-AbyssBurnUninstallArgs {
    param([array]$ArgumentList)
    $result = @('/uninstall')
    foreach ($arg in @($ArgumentList)) {
        if ($null -ne $arg) { $result += [string]$arg }
    }
    return $result
}

function Uninstall-AbyssBurn {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Uninstaller,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600,
        [string]$StatePath,
        [switch]$Purge
    )

    if (!$Uninstaller -and $StatePath) {
        $Uninstaller = [string](Get-AbyssStateInstallValue -StatePath $StatePath -Name 'uninstaller')
    }
    if (!$Uninstaller) {
        Microsoft.PowerShell.Utility\Write-Warning (Get-AbyssMessage -Name 'uninstaller.burnNotFound')
        return
    }
    $uninstallerPath = Get-AbyssAbsolutePath -Path $Uninstaller -Parent $Dir -Dir $Dir
    $argsArray = Get-AbyssBurnUninstallArgs -ArgumentList $ArgumentList
    Invoke-AbyssUninstallerProcess -FilePath $uninstallerPath -ArgumentList $argsArray -TimeoutSec $TimeoutSec
    Remove-AbyssRecreatedLinkPaths -StatePath $StatePath -Purge:$Purge
}

function Install-AbyssMsixPackage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Installer,
        [array]$DefaultFileNames,
        [Parameter(Mandatory = $true)]
        [string]$PackageFamilyName,
        [string]$StatePath,
        [object[]]$KnownFolders
    )

    $installerPath = Get-AbyssInstallerFile -Dir $Dir -Installer $Installer -DefaultFileNames $DefaultFileNames -KnownFolders $KnownFolders
    if ([string]::IsNullOrWhiteSpace($PackageFamilyName)) {
        throw (Get-AbyssMessage -Name 'msix.familyRequired')
    }

    $params = @{
        Path        = $installerPath
        ErrorAction = 'Stop'
    }
    $advancedFeatures = @('ForceApplicationShutdown', 'ForceUpdateFromAnyVersion', 'AllowUnsigned')
    $supportedKeys = (Get-Command Add-AppxPackage -ErrorAction Stop).Parameters.Keys
    foreach ($key in $advancedFeatures) {
        if ($supportedKeys -contains $key) { $params[$key] = $true }
    }
    Add-AppxPackage @params | Out-Null

    Set-AbyssInstallState -StatePath $StatePath -Values @{
        method          = 'msix'
        package_family  = $PackageFamilyName
    }
}

function Uninstall-AbyssMsixPackage {
    param(
        [string]$PackageFamilyName,
        [string]$StatePath,
        [switch]$Purge
    )

    if (!$PackageFamilyName -and $StatePath) {
        $PackageFamilyName = [string](Get-AbyssStateInstallValue -StatePath $StatePath -Name 'package_family')
    }
    if ([string]::IsNullOrWhiteSpace($PackageFamilyName)) {
        throw (Get-AbyssMessage -Name 'msix.familyMissing')
    }

    $package = Get-AppxPackage -ErrorAction SilentlyContinue | Where-Object { $_.PackageFamilyName -eq $PackageFamilyName } | Select-Object -First 1
    if (!$package) { return }

    if ($package.InstallLocation) {
        $installRoot = [System.IO.Path]::GetFullPath([string]$package.InstallLocation).TrimEnd('\', '/')
        foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue)) {
            $procPath = $null
            try { $procPath = $proc.Path } catch { $procPath = $null }
            if (!$procPath) { continue }
            if ($procPath.StartsWith($installRoot + '\', [System.StringComparison]::OrdinalIgnoreCase) -or
                [string]::Equals($procPath.TrimEnd('\', '/'), $installRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
                try { Stop-Process -Id $proc.Id -Force -ErrorAction Stop } catch { }
            }
        }
    }
    $params = @{ Package = $package }
    $supportedKeys = (Get-Command Remove-AppxPackage -ErrorAction Stop).Parameters.Keys
    if ($supportedKeys -contains 'PreserveRoamableApplicationData') {
        $params['PreserveRoamableApplicationData'] = $true
    }
    Remove-AppxPackage @params
    Remove-AbyssRecreatedLinkPaths -StatePath $StatePath -Purge:$Purge
}

function Get-AbyssFontType {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$FontType
    )

    $valid = @('ttf', 'otf', 'ttc')
    if ($FontType) {
        if ($FontType -notin $valid) { throw (Get-AbyssMessage -Name 'font.typeUnsupported' -Arguments @{ type = $FontType }) }
        return $FontType
    }

    $files = Get-ChildItem -LiteralPath $Dir -Recurse -File -Force -ErrorAction SilentlyContinue
    foreach ($file in $files) {
        $ext = $file.Extension.TrimStart('.').ToLowerInvariant()
        if ($ext -in $valid) { return $ext }
    }
    throw (Get-AbyssMessage -Name 'font.notFound.expected' -Arguments @{ path = $Dir })
}

function Install-AbyssFont {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$FontType,
        [switch]$Global,
        [string]$StatePath
    )

    $type = Get-AbyssFontType -Dir $Dir -FontType $FontType
    $extMap = @{ '.ttf' = 'TrueType'; '.otf' = 'OpenType'; '.ttc' = 'TrueType' }
    $filter = "*.$type"

    if (!$Global) {
        $buildValue = (Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).CurrentBuildNumber
        $build = if ($null -eq $buildValue) { [System.Environment]::OSVersion.Version.Build } else { [int]$buildValue }
        if ($build -lt 17763) {
            throw (Get-AbyssMessage -Name 'font.perUserUnsupported' -DocsPath 'tips/font')
        }
    }

    $fontInstallDir = if ($Global) { "$env:WINDIR\Fonts" } else { "$env:LOCALAPPDATA\Microsoft\Windows\Fonts" }
    if (!$Global) {
        Ensure-AbyssDirectory $fontInstallDir
    }

    $registryRoot = if ($Global) { 'HKLM' } else { 'HKCU' }
    $registryKey = "${registryRoot}:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts"
    $fonts = [System.Drawing.Text.PrivateFontCollection]::new()
    $allFonts = @(Get-ChildItem -LiteralPath $Dir -Filter $filter -Recurse -File -Force -ErrorAction SilentlyContinue)
    if ($allFonts.Count -eq 0) { throw (Get-AbyssMessage -Name 'font.notFound.filtered' -Arguments @{ path = $Dir; filter = $filter }) }

    try {
        foreach ($fontFile in $allFonts) {
            $value = if ($Global) { $fontFile.Name } else { "$fontInstallDir\$($fontFile.Name)" }
            New-ItemProperty -LiteralPath $registryKey -Name $fontFile.Name.Replace($fontFile.Extension, " ($($extMap[$fontFile.Extension]))") -Value $value -Force -ErrorAction Stop | Out-Null
            Copy-Item -LiteralPath $fontFile.FullName -Destination $fontInstallDir -Force -ErrorAction Stop
            $fonts.AddFontFile($fontFile.FullName)
        }
        $names = @($fonts.Families | ForEach-Object { $_.Name })
        if ($StatePath) {
            Update-AbyssState -Path $StatePath -Update {
                param($s)
                $s['font'] = @{ type = $type; names = $names }
                return $s
            } | Out-Null
        }
    }
    finally {
        $fonts.Dispose()
    }
}

function Uninstall-AbyssFont {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [switch]$Global,
        [string]$StatePath,
        [string]$App,
        [string]$Cmd = 'uninstall'
    )

    if (!$StatePath) { return }
    $font = Get-AbyssStateSection -Path $StatePath -Name 'font'
    if ($null -eq $font -or !$font.ContainsKey('type') -or !$font['type']) { return }
    $type = [string]$font['type']
    $extMap = @{ '.ttf' = 'TrueType'; '.otf' = 'OpenType'; '.ttc' = 'TrueType' }
    $fontInstallDir = if ($Global) { "$env:WINDIR\Fonts" } else { "$env:LOCALAPPDATA\Microsoft\Windows\Fonts" }
    $registryRoot = if ($Global) { 'HKLM' } else { 'HKCU' }
    $registryKey = "${registryRoot}:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts"

    $allFonts = @(Get-ChildItem -LiteralPath $Dir -Filter "*.$type" -Recurse -File -Force -ErrorAction SilentlyContinue)
    foreach ($fontFile in $allFonts) {
        Remove-ItemProperty -LiteralPath $registryKey -Name $fontFile.Name.Replace($fontFile.Extension, " ($($extMap[$fontFile.Extension]))") -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath "$fontInstallDir\$($fontFile.Name)" -Force -ErrorAction SilentlyContinue
    }

    Update-AbyssState -Path $StatePath -Update {
        param($s)
        if ($s.ContainsKey('font')) { $s.Remove('font') }
        return $s
    } | Out-Null

    if ($Cmd -eq 'uninstall') {
        Microsoft.PowerShell.Utility\Write-Warning (Get-AbyssMessage -Name 'font.uninstalled.cache' -Arguments @{ app = $App })
    }
}

function Get-AbyssMsiProductInfo {
    param(
        [Parameter(Mandatory = $true)]
        [string]$MsiPath
    )
    $info = @{}
    $installer = $null
    $database = $null
    try {
        $installer = New-Object -ComObject WindowsInstaller.Installer
        $database = $installer.OpenDatabase($MsiPath, 0)
        $names = @{
            product_code    = 'ProductCode'
            product_name    = 'ProductName'
            product_version = 'ProductVersion'
            manufacturer    = 'Manufacturer'
        }
        foreach ($key in $names.Keys) {
            $view = $null
            $record = $null
            try {
                $view = $database.OpenView("SELECT Value FROM Property WHERE Property='$($names[$key])'")
                $null = $view.Execute()
                $record = $view.Fetch()
                if ($record) {
                    $info[$key] = [string]$record.StringData(1)
                }
            }
            catch { }
            finally {
                if ($view) {
                    try { $null = $view.Close() } catch { }
                    try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($view) } catch { }
                }
                if ($record) {
                    try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($record) } catch { }
                }
            }
        }
    }
    catch { }
    finally {
        if ($database) {
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($database) } catch { }
        }
        if ($installer) {
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($installer) } catch { }
        }
    }
    return $info
}

function Install-AbyssMsi {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$Installer,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600,
        [array]$DefaultFileNames,
        [string]$StatePath,
        [object[]]$KnownFolders
    )

    $msiPath = Get-AbyssInstallerFile -Dir $Dir -Installer $Installer -DefaultFileNames $DefaultFileNames -KnownFolders $KnownFolders
    $msiexec = Get-AbyssMsiexecPath
    $argsArray = Get-AbyssMsiInstallArgs -MsiPath $msiPath -ArgumentList $ArgumentList

    Invoke-AbyssInstallerProcess -FilePath $msiexec -ArgumentList $argsArray -TimeoutSec $TimeoutSec

    $productInfo = Get-AbyssMsiProductInfo -MsiPath $msiPath
    $values = @{
        method = 'msi'
        args   = @($ArgumentList)
    }
    foreach ($key in @('product_code', 'product_name', 'product_version', 'manufacturer')) {
        if ($productInfo.ContainsKey($key)) { $values[$key] = $productInfo[$key] }
    }
    Set-AbyssInstallState -StatePath $StatePath -Values $values

    if ([System.IO.File]::Exists($msiPath)) {
        Remove-Item -LiteralPath $msiPath -Force -ErrorAction SilentlyContinue
    }
    return $productInfo
}

function Uninstall-AbyssMsi {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir,
        [string]$ProductCode,
        [array]$ArgumentList,
        [int]$TimeoutSec = 600,
        [string]$StatePath,
        [switch]$Purge
    )

    if (!$ProductCode -and $StatePath) {
        $ProductCode = [string](Get-AbyssStateInstallValue -StatePath $StatePath -Name 'product_code')
    }
    if (!$ProductCode) {
        throw (Get-AbyssMessage -Name 'msi.productCodeMissing')
    }

    $msiexec = Get-AbyssMsiexecPath
    $argsArray = Get-AbyssMsiUninstallArgs -ProductCode $ProductCode -ArgumentList $ArgumentList
    Invoke-AbyssUninstallerProcess -FilePath $msiexec -ArgumentList $argsArray -TimeoutSec $TimeoutSec
    Remove-AbyssRecreatedLinkPaths -StatePath $StatePath -Purge:$Purge
}
