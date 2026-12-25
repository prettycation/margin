#Requires -Version 7.0
param([Parameter(Mandatory)][string]$ScoopSource)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP) { throw 'Run on a disposable GitHub Actions runner only.' }
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'The test requires an elevated runner.' }
$root = Join-Path $env:RUNNER_TEMP ('margin-argus-' + [guid]::NewGuid().ToString('N'))
$env:SCOOP = "$root\scoop"
$env:SCOOP_GLOBAL = "$root\global"
$env:SCOOP_CACHE = "$root\cache"
$env:XDG_CONFIG_HOME = "$root\config"
$bucket = "$env:SCOOP\buckets\margin"
$app = 'Ray-lea.Argus'
$manifestPath = "$bucket\bucket\r\Ray-lea\$app.json"
$repo = Split-Path -Parent $PSScriptRoot
$current = "$env:SCOOP\apps\$app\current"
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$protected = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Argus Privileged'
$serviceExe = "$protected\argus-service.exe"
$owner = "$protected\owner.sid"
$adminDir = "$protected\runtime\dev.argus.taskmanager\$sid"
$grant = "$adminDir\grant.json"
$adminExe = "$adminDir\argus-admin.exe"
$taskName = "Argus.dev.argus.taskmanager.$sid"
$pawnKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\PawnIO'
$ifeoKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\taskmgr.exe'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$configDir = "$env:APPDATA\dev.argus.taskmanager"
$localDir = "$env:LOCALAPPDATA\dev.argus.taskmanager"
$settings = "$configDir\settings.json"
$configData = "$configDir\margin-test.txt"
$localData = "$localDir\margin-test.txt"
if ((Get-Service ArgusPrivileged -ErrorAction SilentlyContinue) -or (Test-Path $protected) -or (Test-Path $pawnKey) -or (Test-Path $configDir) -or (Test-Path $localDir) -or
    (Get-ItemProperty -LiteralPath $ifeoKey -Name Debugger -ErrorAction SilentlyContinue).Debugger -or
    (Get-ItemProperty -LiteralPath $runKey -Name Argus -ErrorAction SilentlyContinue).Argus) { throw 'The test requires a clean Argus and PawnIO state.' }
function Scoop-Test {
    & pwsh -NoProfile -File "$ScoopSource\bin\scoop.ps1" @args
    if ($LASTEXITCODE -ne 0) { throw "Scoop failed: $args" }
}
# Task Scheduler launches the actual filtered token of the same Windows
# account. Do not mistake the elevated CI process for a normal user.
# Hosted runners auto-consent to RunAs; cancellation is fault injection
# of ERROR_CANCELLED (1223) at the Start-Process boundary, not a UI click.
function Scoop-Limited([bool]$Cancel, [string[]]$ScoopArgs, [bool]$ExpectFailure = $false) {
    $job = 'Margin.Argus.Limited.' + [guid]::NewGuid().ToString('N')
    $work = Join-Path $root $job
    [void][IO.Directory]::CreateDirectory($work)
    @{
        Cancel = $Cancel
        Args = $ScoopArgs
        Scoop = "$ScoopSource\bin\scoop.ps1"
        Env = @{ SCOOP = $env:SCOOP; SCOOP_GLOBAL = $env:SCOOP_GLOBAL; SCOOP_CACHE = $env:SCOOP_CACHE; XDG_CONFIG_HOME = $env:XDG_CONFIG_HOME }
    } | ConvertTo-Json -Depth 5 | Set-Content "$work\request.json"
    @'
$ErrorActionPreference = 'Stop'
$r = Get-Content "$PSScriptRoot\request.json" -Raw | ConvertFrom-Json
foreach ($property in $r.Env.PSObject.Properties) { Set-Item "Env:$($property.Name)" $property.Value }
$result = @{ elevated = $false; exitCode = -1; canceled = $false; error = '' }
$global:MarginTestCanceled = $false
Start-Transcript "$PSScriptRoot\output.log" | Out-Null
try {
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    $result.elevated = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($result.elevated) { throw 'Task Scheduler did not supply a limited token.' }
    Write-Host 'Scoop process has a genuine non-elevated Windows token.'
    if ($r.Cancel) {
        $metadata = [System.Management.Automation.CommandMetadata]::new((Get-Command Microsoft.PowerShell.Management\Start-Process))
        $proxy = [System.Management.Automation.ProxyCommand]::Create($metadata)
        $begin = 'begin {' + [Environment]::NewLine + 'if ($PSBoundParameters[''Verb''] -eq ''RunAs'') { $global:MarginTestCanceled = $true; throw [ComponentModel.Win32Exception]::new(1223) }'
        if (!$proxy.Contains('begin {')) { throw 'Cannot create cancellation proxy.' }
        $proxy = $proxy.Replace('begin {', $begin)
        Set-Item -Path function:global:Start-Process -Value ([scriptblock]::Create($proxy))
    }
    $arguments = @($r.Args)
    $global:LASTEXITCODE = 0
    & $r.Scoop @arguments
    $result.exitCode = $LASTEXITCODE
} catch {
    $result.error = $_.Exception.Message
    Write-Host "Scoop invocation failed: $($result.error)"
} finally {
    $result.canceled = $global:MarginTestCanceled
    Stop-Transcript | Out-Null
    $result | ConvertTo-Json -Depth 4 | Set-Content "$PSScriptRoot\result.tmp"
    Move-Item "$PSScriptRoot\result.tmp" "$PSScriptRoot\result.json"
}
'@ | Set-Content "$work\invoke.ps1"
    $pwsh = (Get-Command pwsh).Source
    $action = New-ScheduledTaskAction -Execute $pwsh -Argument ('-NoProfile -NonInteractive -File "' + "$work\invoke.ps1" + '"')
    $limited = New-ScheduledTaskPrincipal -UserId $sid -LogonType Interactive -RunLevel Limited
    try {
        Register-ScheduledTask -TaskName $job -Action $action -Principal $limited -Force | Out-Null
        Start-ScheduledTask -TaskName $job
        $deadline = (Get-Date).AddMinutes(2)
        while (!(Test-Path "$work\result.json") -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1 }
        if (Test-Path "$work\output.log") { Get-Content "$work\output.log" | Write-Host }
        if (!(Test-Path "$work\result.json")) {
            throw "Limited task did not finish. LastTaskResult=$((Get-ScheduledTaskInfo -TaskName $job).LastTaskResult)"
        }
        $result = Get-Content "$work\result.json" -Raw | ConvertFrom-Json
        Write-Host "Limited Scoop $ScoopArgs result: $($result | ConvertTo-Json -Compress)"
        if ($result.elevated) { throw 'Limited test did not run with a non-elevated token.' }
        if ($Cancel -ne $result.canceled) { throw 'Expected RunAs cancellation path was not exercised.' }
        $failed = ($result.exitCode -ne 0 -or $result.error)
        if ($ExpectFailure -ne [bool]$failed) { throw "Unexpected Scoop result: $($result | ConvertTo-Json -Compress)" }
    } finally {
        if (Get-ScheduledTask -TaskName $job -ErrorAction SilentlyContinue) {
            Stop-ScheduledTask -TaskName $job -ErrorAction SilentlyContinue
            Unregister-ScheduledTask -TaskName $job -Confirm:$false
        }
    }
}
function Invoke-Argus([string[]]$Flags) {
    $p = Start-Process -FilePath "$current\app\argus.exe" -ArgumentList $Flags -Wait -PassThru
    Write-Host "Argus $($Flags[0]) exited $($p.ExitCode)"
    if ($p.ExitCode -ne 0) { throw "Argus helper failed: $Flags ($($p.ExitCode))" }
}
function Assert-Data($path, $expected) {
    if (!(Test-Path -LiteralPath $path) -or [IO.File]::ReadAllText($path) -cne $expected) { throw "Missing/changed data: $path" }
}
function Pawn-Snapshot {
    $p = Get-ItemProperty -LiteralPath $pawnKey
    $file = $p.ImagePath -replace '^\\SystemRoot', $env:SystemRoot -replace '^\\\?\?\\', ''
    if ($file -match '^system32\\') { $file = Join-Path $env:SystemRoot $file }
    if (!(Test-Path -LiteralPath $file)) { throw "PawnIO driver not found: $file" }
    $driver = Get-CimInstance Win32_SystemDriver -Filter "Name='PawnIO'"
    if (!$driver) { throw 'PawnIO not registered as a real system driver.' }
    [ordered]@{ ImagePath = $p.ImagePath; Start = $p.Start; Type = $p.Type; Hash = (Get-FileHash -LiteralPath $file).Hash; State = $driver.State } | ConvertTo-Json -Compress
}
function Assert-Enabled {
    if ((Get-Service ArgusPrivileged).Status -ne 'Running') { throw 'Argus service is not running.' }
    if (!(Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) -or !(Test-Path $grant) -or !(Test-Path $adminExe)) { throw 'Administrator startup authorization missing.' }
    if ((Get-ItemProperty -LiteralPath $ifeoKey -Name Debugger).Debugger -notmatch 'argus-taskmgr-launcher\.exe') { throw 'Task Manager replacement missing.' }
}
$caller = $null
try {
    foreach ($path in @((Split-Path -Parent $manifestPath), "$bucket\extra\$app", "$env:SCOOP\shims", "$env:XDG_CONFIG_HOME\scoop", $env:SCOOP_GLOBAL)) {
        [void][IO.Directory]::CreateDirectory($path)
    }
    $scoopCurrent = "$env:SCOOP\apps\scoop\current"
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $scoopCurrent))
    New-Item -ItemType Junction -Path $scoopCurrent -Target $ScoopSource | Out-Null
    Copy-Item "$repo\util" -Destination $bucket -Recurse
    Copy-Item "$repo\extra\$app\argus-maintenance.ps1" "$bucket\extra\$app"
    $manifest = Get-Content "$repo\bucket\r\Ray-lea\$app.json" -Raw | ConvertFrom-Json
    $old = Get-Content "$repo\bucket\r\Ray-lea\$app.json" -Raw | ConvertFrom-Json
    $old.version = '0.9.1'
    $old.architecture.'64bit'.url = 'https://github.com/Ray-lea/Argus/releases/download/v0.9.1/Argus_0.9.1_x64.exe#/argus.exe'
    $old.architecture.'64bit'.hash = '5a31d747612d70aaa94b4ea3822defb1ca948f0c1aa236446dc56589cd53d541'
    $old | ConvertTo-Json -Depth 30 | Set-Content $manifestPath
    @{ root_path = $env:SCOOP; global_path = $env:SCOOP_GLOBAL; last_update = (Get-Date).ToString('o'); aria2_enabled = $false } |
        ConvertTo-Json | Set-Content "$env:XDG_CONFIG_HOME\scoop\config.json"
    Scoop-Test install "margin/$app"
    if ((Get-FileHash "$current\app\argus.exe").Hash -ne $old.architecture.'64bit'.hash) { throw 'Old release hash mismatch.' }
    if ((Get-Service ArgusPrivileged -ErrorAction SilentlyContinue) -or (Test-Path $grant) -or (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue)) { throw 'System components unexpectedly enabled on install.' }
    [IO.File]::WriteAllText($configData, 'settings retained')
    [IO.File]::WriteAllText($localData, 'history retained')
    Invoke-Argus @('--argus-service-manage', 'install', $sid)
    $originalOwner = [IO.File]::ReadAllText($owner)
    Invoke-Argus @('--argus-sensor-driver-manage')
    $pawn = Pawn-Snapshot
    Write-Host "Real PawnIO installed: $pawn"
    # Trigger the same driver preparation command as the UI, then record the
    # opted-in setting (no GUI automation or assumption about physical sensors).
    '{"kernelSensors":true,"history":true}' | Set-Content $settings
    $caller = Start-Process -FilePath "$current\app\argus.exe" -ArgumentList @('--hidden','--stop-after','240') -PassThru
    Start-Sleep -Seconds 8
    $caller.Refresh()
    if ($caller.HasExited) { throw "Argus GUI exited early: $($caller.ExitCode)" }
    Invoke-Argus @('--argus-taskmgr-manage','enable',$sid,[string]$caller.Id,[string]$caller.StartTime.ToFileTimeUtc())
    Stop-Process -Id $caller.Id -Force -ErrorAction SilentlyContinue
    $caller = $null
    Invoke-Argus @('--argus-admin-manage','enable',$sid)
    Assert-Enabled
    $originalGrant = Get-Content $grant -Raw | ConvertFrom-Json
    $originalLaunch = Get-Content "$adminDir\launch.json" -Raw | ConvertFrom-Json
    if ($originalGrant.source -ne "$current\app\argus.exe") { throw 'Original grant does not use the stable Scoop current path.' }
    if ((Get-FileHash $adminExe).Hash -ne $old.architecture.'64bit'.hash) { throw 'Original administrator copy hash mismatch.' }
    Write-Host "All four components enabled, original grant: $(Get-Content $grant -Raw)"
    Stop-Service ArgusPrivileged -ErrorAction Stop
    (Get-Service ArgusPrivileged).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(30))
    Copy-Item "$repo\bucket\r\Ray-lea\$app.json" $manifestPath -Force
    $uac = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    Write-Host "UAC policies: EnableLUA=$($uac.EnableLUA), ConsentPromptBehaviorAdmin=$($uac.ConsentPromptBehaviorAdmin), PromptOnSecureDesktop=$($uac.PromptOnSecureDesktop)"
    if ($uac.EnableLUA -ne 1 -or $uac.ConsentPromptBehaviorAdmin -ne 0) {
        throw 'Hosted runner does not have split tokens / automatic administrator consent enabled.'
    }
    # Decline elevation during an actual 0.9.1 -> 0.9.2 update.
    Scoop-Limited -Cancel $true -ScoopArgs @('update',"margin/$app")
    if ((Get-FileHash "$current\app\argus.exe").Hash -ne $manifest.architecture.'64bit'.hash) { throw 'Canceled elevation prevented ordinary app update.' }
    if ((Get-FileHash $adminExe).Hash -ne $old.architecture.'64bit'.hash -or (Get-FileHash $serviceExe).Hash -ne $old.architecture.'64bit'.hash) { throw 'Canceled elevation altered protected system images.' }
    Assert-Data $configData 'settings retained'
    Assert-Data $localData 'history retained'
    if ((Pawn-Snapshot) -cne $pawn) { throw 'PawnIO changed after canceled update.' }
    Write-Host 'Cancellation during update retained data and old protected components; ordinary executable updated.'
    # Retry the actual new release using the real ShellExecute RunAs path.
    Scoop-Limited -Cancel $false -ScoopArgs @('update','--force',"margin/$app")
    Assert-Enabled
    Assert-Data $owner $originalOwner
    Assert-Data $configData 'settings retained'
    Assert-Data $localData 'history retained'
    if (!(Get-Content $settings -Raw | ConvertFrom-Json).kernelSensors) { throw 'Kernel sensor setting was lost.' }
    if ((Get-FileHash $serviceExe).Hash -ne $manifest.architecture.'64bit'.hash) { throw 'Updated service hash mismatch.' }
    if ((Get-FileHash "$protected\argus-taskmgr-ui.exe").Hash -ne $manifest.architecture.'64bit'.hash) { throw 'Updated Task Manager UI hash mismatch.' }
    if ((Get-FileHash $adminExe).Hash -ne $manifest.architecture.'64bit'.hash) { throw 'Administrator copy was not updated to the new official release.' }
    $newGrant = Get-Content $grant -Raw | ConvertFrom-Json
    $newLaunch = Get-Content "$adminDir\launch.json" -Raw | ConvertFrom-Json
    if ($newGrant.source -ne $originalGrant.source -or $newLaunch.source -ne $originalLaunch.source) { throw 'Original administrator source was changed.' }
    $scheduled = Get-ScheduledTask -TaskName $taskName
    if ($scheduled.Actions.Execute.Trim('"') -ne $adminExe -or $scheduled.Principal.RunLevel -ne 'Highest') { throw 'Elevated scheduled task changed unexpectedly.' }
    if (Get-ChildItem -LiteralPath $adminDir -Filter 'argus-admin-*.exe') { throw 'Temporary administrator copy was not removed.' }
    Write-Host "Administrator copy after update: $((Get-FileHash $adminExe).Hash); grant: $(Get-Content $grant -Raw); task points to protected updated image."
    if ((Pawn-Snapshot) -cne $pawn) { throw 'PawnIO changed during update.' }
    if (!(Test-Path $runKey)) { New-Item -Path $runKey -Force | Out-Null }
    New-ItemProperty -Path $runKey -Name Argus -Value ('"' + "$current\app\argus.exe" + '" --hidden') -PropertyType String -Force | Out-Null
    Scoop-Limited -Cancel $true -ScoopArgs @('uninstall',$app) -ExpectFailure $true
    Assert-Enabled
    if ((Get-FileHash "$current\app\argus.exe").Hash -ne $manifest.architecture.'64bit'.hash) { throw 'Canceled uninstall removed the installed executable.' }
    Assert-Data $configData 'settings retained'
    Assert-Data $localData 'history retained'
    if ((Pawn-Snapshot) -cne $pawn) { throw 'PawnIO changed after canceled uninstall.' }
    Write-Host 'Cancellation during uninstall stopped removal and retained the app, components and data.'
    Scoop-Limited -Cancel $false -ScoopArgs @('uninstall',$app)
    if (Get-Service ArgusPrivileged -ErrorAction SilentlyContinue) { throw 'Service still registered after uninstall.' }
    if (Test-Path $serviceExe) { throw 'Service binary still present after uninstall.' }
    if ((Get-ItemProperty -LiteralPath $ifeoKey -Name Debugger -ErrorAction SilentlyContinue).Debugger) { throw 'Task Manager still redirected.' }
    if ((Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) -or (Test-Path $grant) -or (Test-Path $adminExe)) { throw 'Administrator startup authorization still present.' }
    if ((Get-ItemProperty -LiteralPath $runKey -Name Argus -ErrorAction SilentlyContinue).Argus) { throw 'Sign-in startup entry still present.' }
    if ((Pawn-Snapshot) -cne $pawn) { throw 'PawnIO changed during uninstall.' }
    $shared = "$env:SCOOP\persist\@abgox.abyss"
    $sentinels = @(Get-ChildItem -LiteralPath $shared -Recurse -Filter margin-test.txt)
    if ($sentinels.Count -ne 2) { throw 'Persisted Argus data missing.' }
    if (@($sentinels | ForEach-Object { [IO.File]::ReadAllText($_.FullName) } | Sort-Object) -join ',' -ne 'history retained,settings retained') { throw 'Persisted Argus data changed.' }
    $savedSettings = @(Get-ChildItem -LiteralPath $shared -Recurse -Filter settings.json)
    if ($savedSettings.Count -ne 1 -or !(Get-Content $savedSettings[0].FullName -Raw | ConvertFrom-Json).kernelSensors) { throw 'Persisted kernel sensor settings missing.' }
    Write-Host "Real Argus $($old.version) -> $($manifest.version): system components removed, actual PawnIO unchanged, data preserved."
} finally {
    if ($caller -and !$caller.HasExited) { Stop-Process -Id $caller.Id -Force -ErrorAction SilentlyContinue }
    # The runner is discarded. Do not remove the shared driver, even on failure.
    if ((Test-Path $protected) -and (Test-Path "$current\app\argus.exe")) {
        & "$repo\extra\$app\argus-maintenance.ps1" -Operation Remove -Executable "$current\app\argus.exe" -ExpectedHash (Get-FileHash "$current\app\argus.exe").Hash -AppRoot "$env:SCOOP\apps\$app"
    }
}
