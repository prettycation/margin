#Requires -Version 7.0
param([Parameter(Mandatory)][string]$ScoopSource)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP) { throw 'Disposable GitHub Windows runner required.' }
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Elevated supervisor required.' }
$policy = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Write-Host "UAC policy: EnableLUA=$($policy.EnableLUA); ConsentPromptBehaviorAdmin=$($policy.ConsentPromptBehaviorAdmin)"
if ($policy.EnableLUA -ne 1 -or $policy.ConsentPromptBehaviorAdmin -ne 0) { throw 'Automatic-consent UAC test requires the hosted runner default policy; no policy changes are made.' }
$root = Join-Path $env:RUNNER_TEMP ('margin-uac-' + [guid]::NewGuid().ToString('N'))
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$app = 'Ray-lea.Argus'
$bucket = "$root\scoop\buckets\margin"
$manifestPath = "$bucket\bucket\r\Ray-lea\$app.json"
$current = "$root\scoop\apps\$app\current\app\argus.exe"
$protected = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Argus Privileged'
$serviceExe = "$protected\argus-service.exe"
$pawnKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\PawnIO'
$ifeo = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\taskmgr.exe'
if ((Test-Path $protected) -or (Test-Path $pawnKey) -or (Get-Service ArgusPrivileged -ErrorAction SilentlyContinue)) { throw 'Clean runner required.' }
$account = 'MarginUac' + [guid]::NewGuid().ToString('N').Substring(0,8)
$password = ConvertTo-SecureString ('Aa9!' + [guid]::NewGuid().ToString('N') + '!') -AsPlainText -Force
$created = $false
function Assert-Hash($path, $hash) {
    if (!(Test-Path -LiteralPath $path) -or (Get-FileHash -LiteralPath $path).Hash -ne $hash) { throw "Unexpected image: $path" }
}
function Pawn-Snapshot {
    $p = Get-ItemProperty -LiteralPath $pawnKey
    $file = $p.ImagePath -replace '^\\SystemRoot', $env:SystemRoot -replace '^\\\?\\', ''
    if ($file -match '^system32\\') { $file = Join-Path $env:SystemRoot $file }
    $driver = Get-CimInstance Win32_SystemDriver -Filter "Name='PawnIO'"
    if (!$driver) { throw 'Real PawnIO driver is missing.' }
    [ordered]@{ Path=$p.ImagePath; Start=$p.Start; Type=$p.Type; Hash=(Get-FileHash -LiteralPath $file).Hash; State=$driver.State } | ConvertTo-Json -Compress
}
function Invoke-Limited([string]$Mode, [string[]]$Arguments, [bool]$Cancel = $false, [bool]$ExpectFailure = $false) {
    $work = Join-Path $root ([guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($work)
    @{ Mode=$Mode; Args=$Arguments; Cancel=$Cancel; Root=$root; Sid=$sid; App=$app } | ConvertTo-Json -Depth 5 | Set-Content "$work\request.json"
    $pwsh = (Get-Command pwsh).Source
    $proc = Start-Process -FilePath $pwsh -Credential $credential -LoadUserProfile -WorkingDirectory $root -ArgumentList @('-NoProfile','-NonInteractive','-File',('"' + "$root\worker.ps1" + '"'),('-Work'),('"' + $work + '"')) -PassThru
    if (!$proc.WaitForExit(120000)) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
        if (Test-Path "$work\output.log") { Get-Content "$work\output.log" | Write-Host }
        throw "Limited worker timed out in $Mode ($Arguments)."
    }
    if (Test-Path "$work\output.log") { Get-Content "$work\output.log" | Write-Host }
    if (!(Test-Path "$work\result.json")) { throw "Limited worker did not produce a result, exit $($proc.ExitCode)." }
    $result = Get-Content "$work\result.json" -Raw | ConvertFrom-Json
    Write-Host "Limited worker $Mode $Arguments result: $($result | ConvertTo-Json -Compress)"
    if ($result.elevated -or $result.sid -ne $sid) { throw 'Expected the new account with a genuine limited token.' }
    if ($Cancel -ne $result.canceled) { throw 'Expected cancellation path was not exercised.' }
    if ($ExpectFailure -ne [bool]($result.exitCode -ne 0 -or $result.error)) { throw "Unexpected worker result: $($result.error)" }
    return $result
}
function Invoke-SupervisorArgus([string[]]$Flags, [string]$Hash) {
    Assert-Hash $current $Hash
    $p = Start-Process -FilePath $current -ArgumentList $Flags -PassThru
    if (!$p.WaitForExit(60000)) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; throw "Argus setup timed out: $Flags" }
    if ($p.ExitCode -ne 0) { throw "Argus setup failed: $Flags ($($p.ExitCode))" }
}
try {
    [void][IO.Directory]::CreateDirectory($root)
    $user = New-LocalUser -Name $account -Password $password -Description 'Temporary Argus UAC test account'
    $created = $true
    $sid = $user.SID.Value
    Add-LocalGroupMember -SID 'S-1-5-32-544' -Member $user
    $credential = [pscredential]::new("$env:COMPUTERNAME\$account",$password)
    & icacls.exe $root /grant ("*" + $sid + ':(OI)(CI)M') | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not grant fixture access.' }
    foreach ($dir in @((Split-Path -Parent $manifestPath),"$bucket\extra\$app","$root\scoop\shims","$root\config\scoop","$root\global","$root\scoop\apps\scoop")) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    Copy-Item $ScoopSource "$root\scoop-source" -Recurse
    New-Item -ItemType Junction -Path "$root\scoop\apps\scoop\current" -Target "$root\scoop-source" | Out-Null
    Copy-Item "$repo\util" $bucket -Recurse
    Copy-Item "$repo\extra\$app\argus-maintenance.ps1" "$bucket\extra\$app"
    @{ root_path="$root\scoop";global_path="$root\global";last_update=(Get-Date).ToString('o');aria2_enabled=$false } | ConvertTo-Json | Set-Content "$root\config\scoop\config.json"
    $manifest = Get-Content "$repo\bucket\r\Ray-lea\$app.json" -Raw | ConvertFrom-Json
    $old = Get-Content "$repo\bucket\r\Ray-lea\$app.json" -Raw | ConvertFrom-Json
    $old.version = '0.9.1'
    $old.architecture.'64bit'.url = 'https://github.com/Ray-lea/Argus/releases/download/v0.9.1/Argus_0.9.1_x64.exe#/argus.exe'
    $old.architecture.'64bit'.hash = '5a31d747612d70aaa94b4ea3822defb1ca948f0c1aa236446dc56589cd53d541'
    $old | ConvertTo-Json -Depth 30 | Set-Content $manifestPath
    @'
param([string]$Work)
$ErrorActionPreference = 'Stop'
$r = Get-Content "$Work\request.json" -Raw | ConvertFrom-Json
$result = @{ elevated=$true; sid=''; exitCode=-1; canceled=$false; error=''; roaming=''; local='' }
$global:MarginTestCanceled = $false
Start-Transcript "$Work\output.log" | Out-Null
try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $result.sid = $id.User.Value
    $result.elevated = ([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($result.elevated -or $result.sid -ne $r.Sid) { throw 'Wrong or elevated token supplied by secondary logon.' }
    Write-Host 'Verified new account and non-elevated token.'
    $profileKey = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$($r.Sid)"
    $profilePath = [Environment]::ExpandEnvironmentVariables((Get-ItemProperty -LiteralPath $profileKey).ProfileImagePath)
    $env:USERPROFILE = $profilePath
    $env:APPDATA = Join-Path $profilePath 'AppData\Roaming'
    $env:LOCALAPPDATA = Join-Path $profilePath 'AppData\Local'
    $result.roaming = $env:APPDATA
    $result.local = $env:LOCALAPPDATA
    $env:SCOOP = "$($r.Root)\scoop"
    $env:SCOOP_GLOBAL = "$($r.Root)\global"
    $env:SCOOP_CACHE = "$($r.Root)\cache"
    $env:XDG_CONFIG_HOME = "$($r.Root)\config"
    if ($r.Cancel) {
        $metadata = [System.Management.Automation.CommandMetadata]::new((Get-Command Microsoft.PowerShell.Management\Start-Process))
        $proxy = [System.Management.Automation.ProxyCommand]::Create($metadata)
        $begin = [regex]::Match($proxy, '(?im)^\s*begin\s*\{')
        if (!$begin.Success) { throw 'Cannot create cancellation proxy.' }
        $injection = [Environment]::NewLine + 'if ($PSBoundParameters[''Verb''] -eq ''RunAs'') { $global:MarginTestCanceled = $true; throw [ComponentModel.Win32Exception]::new(1223) }' + [Environment]::NewLine
        Set-Item function:global:Start-Process ([scriptblock]::Create($proxy.Insert($begin.Index + $begin.Length, $injection)))
    }
    if ($r.Mode -eq 'enable') {
        $exe = "$env:SCOOP\apps\$($r.App)\current\app\argus.exe"
        $argus = Start-Process -FilePath $exe -ArgumentList @('--hidden','--stop-after','120') -PassThru
        try {
            Start-Sleep 8
            $argus.Refresh()
            if ($argus.HasExited) { throw 'Argus GUI exited in secondary logon.' }
            $p = Start-Process -FilePath $exe -Verb RunAs -ArgumentList @('--argus-taskmgr-manage','enable',$r.Sid,[string]$argus.Id,[string]$argus.StartTime.ToFileTimeUtc()) -PassThru
            if (!$p.WaitForExit(30000) -or $p.ExitCode -ne 0) { throw 'Task Manager UAC enable failed.' }
        } finally { Stop-Process -Id $argus.Id -Force -ErrorAction SilentlyContinue }
        $p = Start-Process -FilePath $exe -Verb RunAs -ArgumentList @('--argus-admin-manage','enable',$r.Sid) -PassThru
        if (!$p.WaitForExit(30000) -or $p.ExitCode -ne 0) { throw 'Administrator UAC enable failed.' }
        $result.exitCode = 0
    } else {
        $arguments = @($r.Args)
        $global:LASTEXITCODE = 0
        & "$($r.Root)\scoop-source\bin\scoop.ps1" @arguments
        $result.exitCode = $LASTEXITCODE
    }
} catch {
    $result.error = $_.Exception.Message
    Write-Host "Worker failed: $($result.error)"
} finally {
    $result.canceled = $global:MarginTestCanceled
    Stop-Transcript | Out-Null
    $result | ConvertTo-Json | Set-Content "$Work\result.json"
}
'@ | Set-Content "$root\worker.ps1"
    $install = Invoke-Limited 'scoop' @('install',"margin/$app")
    Assert-Hash $current $old.architecture.'64bit'.hash
    $roaming = "$($install.roaming)\dev.argus.taskmanager"
    $local = "$($install.local)\dev.argus.taskmanager"
    [IO.File]::WriteAllText("$roaming\margin-test.txt",'settings retained')
    [IO.File]::WriteAllText("$local\margin-test.txt",'history retained')
    '{"kernelSensors":true,"history":true}' | Set-Content "$roaming\settings.json"
    Invoke-SupervisorArgus @('--argus-service-manage','install',$sid) $old.architecture.'64bit'.hash
    Invoke-SupervisorArgus @('--argus-sensor-driver-manage') $old.architecture.'64bit'.hash
    $pawn = Pawn-Snapshot
    Write-Host "Actual PawnIO: $pawn"
    $enableError = $null
    try { $null = Invoke-Limited 'enable' @() } catch { $enableError = $_; Write-Warning "Optional desktop setup failed: $_. Continuing service cancellation tests." }
    $adminExe = "$protected\runtime\dev.argus.taskmanager\$sid\argus-admin.exe"
    $grant = "$protected\runtime\dev.argus.taskmanager\$sid\grant.json"
    $taskName = "Argus.dev.argus.taskmanager.$sid"
    $adminEnabled = Test-Path $grant
    $replacementEnabled = (Get-ItemProperty -LiteralPath $ifeo -Name Debugger -ErrorAction SilentlyContinue).Debugger -match 'argus-taskmgr-launcher\.exe'
    Write-Host "Enabled components before update: service=$((Get-Service ArgusPrivileged).Status); admin=$adminEnabled; TaskManager=$replacementEnabled"
    $originalGrant = if ($adminEnabled) { Get-Content $grant -Raw | ConvertFrom-Json }
    function Assert-Data {
        if ([IO.File]::ReadAllText("$roaming\margin-test.txt") -cne 'settings retained' -or [IO.File]::ReadAllText("$local\margin-test.txt") -cne 'history retained') { throw 'Data was altered.' }
        if (!(Get-Content "$roaming\settings.json" -Raw | ConvertFrom-Json).kernelSensors) { throw 'Kernel sensors setting lost.' }
        if ((Pawn-Snapshot) -cne $pawn) { throw 'PawnIO changed.' }
    }
    Copy-Item "$repo\bucket\r\Ray-lea\$app.json" $manifestPath -Force
    $null = Invoke-Limited 'scoop' @('update',"margin/$app") $true
    Assert-Hash $current $manifest.architecture.'64bit'.hash
    Assert-Hash $serviceExe $old.architecture.'64bit'.hash
    if ($adminEnabled) { Assert-Hash $adminExe $old.architecture.'64bit'.hash }
    Assert-Data
    Write-Host 'PASS: simulated UAC cancellation during real update preserved protected components, data and PawnIO.'
    $null = Invoke-Limited 'scoop' @('uninstall',$app) $true $true
    Assert-Hash $current $manifest.architecture.'64bit'.hash
    Assert-Hash $serviceExe $old.architecture.'64bit'.hash
    Assert-Data
    Write-Host 'PASS: simulated UAC cancellation during uninstall leaves the install retryable.'
    $null = Invoke-Limited 'scoop' @('update','--force',"margin/$app")
    Assert-Hash $serviceExe $manifest.architecture.'64bit'.hash
    if ((Get-Service ArgusPrivileged).Status -ne 'Running') { throw 'Service not running after authorized update.' }
    if ($adminEnabled) {
        Assert-Hash $adminExe $manifest.architecture.'64bit'.hash
        if ((Get-Content $grant -Raw | ConvertFrom-Json).source -ne $originalGrant.source) { throw 'Admin grant source changed.' }
    }
    if ($replacementEnabled) { Assert-Hash "$protected\argus-taskmgr-ui.exe" $manifest.architecture.'64bit'.hash }
    Assert-Data
    Write-Host 'PASS: genuine limited-token RunAs update refreshed enabled system components.'
    $null = Invoke-Limited 'scoop' @('uninstall',$app)
    if ((Test-Path $current) -or (Get-Service ArgusPrivileged -ErrorAction SilentlyContinue) -or (Test-Path $grant) -or (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)) { throw 'Authorized uninstall left app or components.' }
    if ((Get-ItemProperty -LiteralPath $ifeo -Name Debugger -ErrorAction SilentlyContinue).Debugger -match 'argus-taskmgr-launcher\.exe') { throw 'Task Manager replacement remains.' }
    if ((Pawn-Snapshot) -cne $pawn) { throw 'PawnIO changed on uninstall.' }
    $shared = "$root\scoop\persist\@abgox.abyss"
    $sentinels = @(Get-ChildItem -LiteralPath $shared -Recurse -Filter margin-test.txt)
    if ($sentinels.Count -ne 2 -or (@($sentinels | ForEach-Object { [IO.File]::ReadAllText($_.FullName) } | Sort-Object) -join ',') -ne 'history retained,settings retained') { throw 'Data after uninstall was lost.' }
    Write-Host 'PASS: genuine limited-token RunAs uninstall preserved data and actual PawnIO.'
    if ($enableError -or !$adminEnabled -or !$replacementEnabled) { throw 'Service path tested, but the account desktop could not enable all components; full UAC coverage incomplete.' }
} finally {
    # No indefinite helper wait after test failure. The hosted Windows VM
    # is disposable; successful cleanup is asserted above, not in finally.
    if ($created) { Remove-LocalUser -Name $account -ErrorAction SilentlyContinue }
}
