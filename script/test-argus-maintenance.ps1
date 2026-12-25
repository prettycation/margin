#Requires -Version 7.0
param([Parameter(Mandatory)][string]$ScoopSource)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or !$env:RUNNER_TEMP) { throw 'Run on a disposable GitHub Actions runner only.' }
$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'The test requires an elevated runner.' }
if (Get-Service ArgusPrivileged -ErrorAction SilentlyContinue) { throw 'The test requires a clean Argus service state.' }
$root = Join-Path $env:RUNNER_TEMP ('margin-argus-' + [guid]::NewGuid().ToString('N'))
$env:SCOOP = "$root\scoop"
$env:SCOOP_GLOBAL = "$root\global"
$env:SCOOP_CACHE = "$root\cache"
$env:XDG_CONFIG_HOME = "$root\config"
$env:APPDATA = "$root\profile\AppData\Roaming"
$env:LOCALAPPDATA = "$root\profile\AppData\Local"
$bucket = "$env:SCOOP\buckets\margin"
$app = 'Ray-lea.Argus'
$manifestPath = "$bucket\bucket\r\Ray-lea\$app.json"
$repo = Split-Path -Parent $PSScriptRoot
$current = "$env:SCOOP\apps\$app\current"
$serviceExe = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'Argus Privileged\argus-service.exe'
$owner = Join-Path (Split-Path -Parent $serviceExe) 'owner.sid'
$pawnKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\PawnIO'
$pawnBefore = Test-Path -LiteralPath $pawnKey
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if ((Get-ItemProperty -LiteralPath $runKey -Name Argus -ErrorAction SilentlyContinue).Argus) { throw 'Unexpected existing Argus sign-in entry.' }
function Scoop-Test {
    & pwsh -NoProfile -File "$ScoopSource\bin\scoop.ps1" @args
    if ($LASTEXITCODE -ne 0) { throw "Scoop failed: $args" }
}
function Assert-Data($path, $expected) {
    if (!(Test-Path -LiteralPath $path) -or [IO.File]::ReadAllText($path) -cne $expected) { throw "Missing/changed data: $path" }
}
try {
    foreach ($path in @((Split-Path -Parent $manifestPath), "$bucket\script", "$env:SCOOP\shims", "$env:XDG_CONFIG_HOME\scoop", $env:APPDATA, $env:LOCALAPPDATA, $env:SCOOP_GLOBAL)) {
        [void][IO.Directory]::CreateDirectory($path)
    }
    $scoopCurrent = "$env:SCOOP\apps\scoop\current"
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $scoopCurrent))
    New-Item -ItemType Junction -Path $scoopCurrent -Target $ScoopSource | Out-Null
    Copy-Item "$repo\util" -Destination $bucket -Recurse
    Copy-Item "$PSScriptRoot\argus-maintenance.ps1" "$bucket\script"
    Copy-Item "$repo\bucket\r\Ray-lea\$app.json" $manifestPath
    @{ root_path = $env:SCOOP; global_path = $env:SCOOP_GLOBAL; last_update = (Get-Date).ToString('o'); aria2_enabled = $false } |
        ConvertTo-Json | Set-Content "$env:XDG_CONFIG_HOME\scoop\config.json"
    Scoop-Test install "margin/$app"
    if (Get-Service ArgusPrivileged -ErrorAction SilentlyContinue) { throw 'Service was unexpectedly enabled by installation.' }
    $exe = "$current\app\argus.exe"
    $manifest = Get-Content $manifestPath -Raw | ConvertFrom-Json
    if ((Get-FileHash $exe).Hash -ne $manifest.architecture.'64bit'.hash) { throw 'Real Argus download hash mismatch.' }
    $configData = "$env:APPDATA\dev.argus.taskmanager\margin-test.txt"
    $localData = "$env:LOCALAPPDATA\dev.argus.taskmanager\margin-test.txt"
    [IO.File]::WriteAllText($configData, 'settings retained')
    [IO.File]::WriteAllText($localData, 'history retained')
    # Explicitly opt in only in the disposable test environment, using the
    # actual verified binary and Argus's official service management helper.
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $process = Start-Process -FilePath $exe -ArgumentList @('--argus-service-manage', 'install', $sid) -Wait -PassThru
    if ($process.ExitCode -ne 0) { throw "Service install failed: $($process.ExitCode)" }
    $originalOwner = [IO.File]::ReadAllText($owner)
    Stop-Service ArgusPrivileged -ErrorAction Stop
    if ((Get-Service ArgusPrivileged).Status -ne 'Stopped') { (Get-Service ArgusPrivileged).WaitForStatus('Stopped',[TimeSpan]::FromSeconds(30)) }
    # Force an actual Scoop update with the same release payload in a new
    # synthetic manifest version, retaining the real executable and hash.
    $manifest.version = "$($manifest.version).1"
    $manifest | ConvertTo-Json -Depth 30 | Set-Content $manifestPath
    Scoop-Test update "margin/$app"
    if ((Get-Service ArgusPrivileged).Status -ne 'Running') { throw 'The update did not refresh/restart the service.' }
    Assert-Data $owner $originalOwner
    Assert-Data $configData 'settings retained'
    Assert-Data $localData 'history retained'
    if ((Get-FileHash $serviceExe).Hash -ne $manifest.architecture.'64bit'.hash) { throw 'Refreshed service hash mismatch.' }
    if (!(Test-Path $runKey)) { New-Item -Path $runKey -Force | Out-Null }
    New-ItemProperty -Path $runKey -Name Argus -Value ('"' + "$current\app\argus.exe" + '" --hidden') -PropertyType String -Force | Out-Null
    Scoop-Test uninstall $app
    if (Get-Service ArgusPrivileged -ErrorAction SilentlyContinue) { throw 'Service still registered after uninstall.' }
    if (Test-Path $serviceExe) { throw 'Service binary still present after uninstall.' }
    if ((Get-ItemProperty -LiteralPath $runKey -Name Argus -ErrorAction SilentlyContinue).Argus) { throw 'Sign-in startup entry still present.' }
    if ($pawnBefore -ne (Test-Path -LiteralPath $pawnKey)) { throw 'PawnIO registration changed.' }
    $shared = "$env:SCOOP\persist\@abgox.abyss"
    $sentinels = @(Get-ChildItem -LiteralPath $shared -Recurse -Filter margin-test.txt)
    if ($sentinels.Count -ne 2) { throw 'Persisted Argus data missing.' }
    if (@($sentinels | ForEach-Object { [IO.File]::ReadAllText($_.FullName) } | Sort-Object) -join ',' -ne 'history retained,settings retained') { throw 'Persisted Argus data changed.' }
    Write-Host 'Real Argus Scoop service refresh and cleanup passed (owner, PawnIO and persisted data preserved).'
} finally {
    # Best effort on failure, without touching the shared PawnIO driver.
    if ((Get-Service ArgusPrivileged -ErrorAction SilentlyContinue) -and (Test-Path "$current\app\argus.exe")) {
        & "$PSScriptRoot\argus-maintenance.ps1" -Operation Remove -Executable "$current\app\argus.exe" -ExpectedHash $manifest.architecture.'64bit'.hash -AppRoot "$env:SCOOP\apps\$app"
    }
}
