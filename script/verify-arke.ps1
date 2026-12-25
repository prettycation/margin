#Requires -Version 7.0
param([Parameter(Mandatory)][string]$ScoopSource)
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'Disposable runner required.' }
$policy = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Write-Host "UAC policy: EnableLUA=$($policy.EnableLUA); ConsentPromptBehaviorAdmin=$($policy.ConsentPromptBehaviorAdmin)"
if ($policy.EnableLUA -ne 1 -or $policy.ConsentPromptBehaviorAdmin -ne 0) { throw 'Runner does not have automatic-consent UAC.' }
$root = Join-Path $env:RUNNER_TEMP ('margin-arke-' + [guid]::NewGuid().ToString('N'))
$repo = Split-Path -Parent $PSScriptRoot
$app = 'Koimsurai.Arke'
$bucket = "$root\scoop\buckets\margin"
$manifestPath = "$bucket\bucket\k\Koimsurai\$app.json"
$current = "$root\scoop\apps\$app\current\arke.exe"
$oldExe = "$root\scoop\apps\$app\0.14.2\arke.exe"
$clsid = '{8F3B6C21-4E7A-4D2B-9C5E-A1D04F7E3340}'
$class = "HKLM:\Software\Classes\CLSID\$clsid"
$appId = "HKLM:\Software\Classes\AppID\$clsid"
$svc = 'ArkeIndex'
if ((Test-Path $class) -or (Get-Service $svc -ErrorAction SilentlyContinue)) { throw 'Clean runner required.' }
$account = 'MarginArke' + [guid]::NewGuid().ToString('N').Substring(0,8)
$password = ConvertTo-SecureString ('Aa9!' + [guid]::NewGuid().ToString('N') + '!') -AsPlainText -Force
$created = $false
function Assert-Hash($path,$hash) {
    if (!(Test-Path -LiteralPath $path) -or (Get-FileHash -LiteralPath $path).Hash -ine $hash) { throw "Unexpected executable: $path" }
}
function Assert-Machine([string]$expected) {
    $got = (Get-Item -LiteralPath "$class\LocalServer32").GetValue('')
    $runAs = (Get-ItemProperty $appId).RunAs
    Write-Host "HKLM LocalServer32=$got; RunAs=$runAs"
    if ($got.Trim('"') -ine $expected -or $runAs -ne 'Interactive User' -or (Get-ItemProperty $class).RegisteredBy -ne 'Open folders in Arke') { throw 'Unexpected machine registration.' }
}
function Invoke-Limited([string]$Mode,[string[]]$Arguments=@(),[bool]$Cancel=$false,[bool]$ExpectFailure=$false) {
    $work = Join-Path $root ([guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($work)
    @{Mode=$Mode; Args=$Arguments; Cancel=$Cancel; Root=$root; Sid=$sid; App=$app; Clsid=$clsid} | ConvertTo-Json -Depth 5 | Set-Content "$work\request.json"
    $p = Start-Process -FilePath (Get-Command pwsh).Source -Credential $credential -LoadUserProfile -WorkingDirectory $root -ArgumentList @('-NoProfile','-NonInteractive','-File',('"'+"$root\worker.ps1"+'"'),'-Work',('"' + $work + '"')) -PassThru
    if (!$p.WaitForExit(120000)) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue; if (Test-Path "$work\output.log") { Get-Content "$work\output.log" | Write-Host }; throw "Worker timed out: $Mode" }
    if (Test-Path "$work\output.log") { Get-Content "$work\output.log" | Write-Host }
    $r = Get-Content "$work\result.json" -Raw | ConvertFrom-Json
    Write-Host "Limited worker $Mode $Arguments result: $($r | ConvertTo-Json -Compress)"
    if ($r.elevated -or $r.sid -ne $sid -or $r.canceled -ne $Cancel -or ([bool]($r.exitCode -ne 0 -or $r.error) -ne $ExpectFailure)) { throw "Unexpected worker result: $($r.error)" }
    return $r
}
try {
    [void][IO.Directory]::CreateDirectory($root)
    $user = New-LocalUser -Name $account -Password $password
    $created = $true
    $sid = $user.SID.Value
    Add-LocalGroupMember -SID 'S-1-5-32-544' -Member $user
    $credential = [pscredential]::new("$env:COMPUTERNAME\$account",$password)
    & icacls.exe $root /grant ("*" + $sid + ':(OI)(CI)M') | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not grant fixture access.' }
    foreach ($d in @((Split-Path -Parent $manifestPath),"$bucket\extra\$app","$root\scoop\shims","$root\config\scoop","$root\global","$root\scoop\apps\scoop")) { [void][IO.Directory]::CreateDirectory($d) }
    Copy-Item $ScoopSource "$root\scoop-source" -Recurse
    New-Item -ItemType Junction -Path "$root\scoop\apps\scoop\current" -Target "$root\scoop-source" | Out-Null
    Copy-Item "$repo\util" $bucket -Recurse
    Copy-Item "$repo\extra\$app\arke-maintenance.ps1" "$bucket\extra\$app"
    @{root_path="$root\scoop";global_path="$root\global";last_update=(Get-Date).ToString('o');aria2_enabled=$false;no_junction=$false} | ConvertTo-Json | Set-Content "$root\config\scoop\config.json"
    $new = Get-Content "$repo\bucket\k\Koimsurai\$app.json" -Raw | ConvertFrom-Json
    $old = Get-Content "$repo\bucket\k\Koimsurai\$app.json" -Raw | ConvertFrom-Json
    $old.version = '0.14.2'
    $old.architecture.'64bit'.url = 'https://github.com/Koimsurai/Arke/releases/download/v0.14.2/arke-0.14.2.exe#/arke.exe'
    $old.architecture.'64bit'.hash = '152ecc1b60b11fb12c65608ce736326c32b654d764f1341a57e3e3afab7aa3b3'
    $old | ConvertTo-Json -Depth 30 | Set-Content $manifestPath
    @'
param([string]$Work)
$ErrorActionPreference = 'Stop'
$r = Get-Content "$Work\request.json" -Raw | ConvertFrom-Json
$result = @{elevated=$true;sid='';exitCode=-1;canceled=$false;error='';roaming='';local='';userServer=''}
$global:MarginCanceled = $false
Start-Transcript "$Work\output.log" | Out-Null
try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $result.sid = $id.User.Value
    $result.elevated = ([Security.Principal.WindowsPrincipal]::new($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($result.elevated -or $result.sid -ne $r.Sid) { throw 'Not the intended limited token.' }
    Write-Host 'Verified genuine non-elevated token.'
    $profile = [Environment]::ExpandEnvironmentVariables((Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\$($r.Sid)").ProfileImagePath)
    $env:USERPROFILE = $profile
    $env:APPDATA = "$profile\AppData\Roaming"
    $env:LOCALAPPDATA = "$profile\AppData\Local"
    $result.roaming = "$env:APPDATA\Arke"
    $result.local = "$env:LOCALAPPDATA\Arke"
    $env:SCOOP = "$($r.Root)\scoop"
    $env:SCOOP_GLOBAL = "$($r.Root)\global"
    $env:SCOOP_CACHE = "$($r.Root)\cache"
    $env:XDG_CONFIG_HOME = "$($r.Root)\config"
    $exe = "$env:SCOOP\apps\$($r.App)\current\arke.exe"
    $key = "HKCU:\Software\Classes\CLSID\$($r.Clsid)\LocalServer32"
    function Run-Arke([string]$Path,[string[]]$Flags,[switch]$Elevate) {
        $params = @{FilePath=$Path;ArgumentList=$Flags;PassThru=$true}
        if ($Elevate) { $params.Verb='RunAs' }
        $p = Start-Process @params
        if (!$p.WaitForExit(45000) -or $p.ExitCode -ne 0) { throw "Arke helper failed: $Flags" }
    }
    if ($r.Cancel -or $r.Mode -eq 'native-failure') {
        $md = [System.Management.Automation.CommandMetadata]::new((Get-Command Microsoft.PowerShell.Management\Start-Process))
        $proxy = [System.Management.Automation.ProxyCommand]::Create($md)
        $begin = [regex]::Match($proxy,'(?im)^\s*begin\s*\{')
        if (!$begin.Success) { throw 'Cannot create cancellation proxy.' }
        $inject = [Environment]::NewLine + 'if ($PSBoundParameters[''Verb''] -eq ''RunAs'') { $global:MarginCanceled = $true; throw [ComponentModel.Win32Exception]::new(1223) }' + [Environment]::NewLine
        if ($r.Mode -eq 'native-failure') {
            $inject = [Environment]::NewLine + 'if ($PSBoundParameters[''ArgumentList''] -contains ''--uninstall'') { $native = Microsoft.PowerShell.Management\Start-Process @PSBoundParameters; if ($native.ExitCode -ne 0) { throw "Actual native cleanup failed: $($native.ExitCode)" }; throw "Injected error after actual native cleanup" }' + [Environment]::NewLine
        }
        Set-Item function:global:Start-Process ([scriptblock]::Create($proxy.Insert($begin.Index + $begin.Length,$inject)))
    }
    switch ($r.Mode) {
        'enable' {
            '{"keep_running":true,"open_folders_in_arke":true,"update_auto":false}' | Set-Content "$env:APPDATA\Arke\settings.json"
            $p = Start-Process -FilePath $exe -ArgumentList '--background' -PassThru
            try {
                $until = (Get-Date).AddSeconds(35)
                do {
                    Start-Sleep -Milliseconds 500
                    $item = Get-Item -LiteralPath $key -ErrorAction SilentlyContinue
                    if ($item -and ([string]$item.GetValue('')).Trim('"') -ieq $exe) { break }
                    $p.Refresh()
                    if ($p.HasExited) { throw "Arke background process exited ($($p.ExitCode))." }
                } while ((Get-Date) -lt $until)
                if (!$item -or ([string]$item.GetValue('')).Trim('"') -ine $exe) { throw 'No native user COM registration appeared.' }
                Run-Arke $exe @('--register-elevated',('"' + $exe + '"')) -Elevate
            } finally {
                Run-Arke $exe @('--quit')
            }
            $result.exitCode=0
        }
        'legacy' {
            $old = "$env:SCOOP\apps\$($r.App)\0.14.2\arke.exe"
            $p = Start-Process -FilePath $old -ArgumentList '--background' -PassThru
            try {
                $until = (Get-Date).AddSeconds(35)
                do {
                    Start-Sleep -Milliseconds 500
                    $item = Get-Item -LiteralPath $key -ErrorAction SilentlyContinue
                    if ($item -and ([string]$item.GetValue('')).Trim('"') -ieq $old) { break }
                    $p.Refresh()
                    if ($p.HasExited) { throw "Old Arke exited ($($p.ExitCode))." }
                } while ((Get-Date) -lt $until)
                if (!$item -or ([string]$item.GetValue('')).Trim('"') -ine $old) { throw 'No native legacy user COM registration.' }
                Run-Arke $old @('--register-elevated',('"' + $old + '"')) -Elevate
            } finally { Run-Arke $old @('--quit') }
            $result.exitCode=0
        }
        'repair' {
            $m = Get-Content "$env:SCOOP\buckets\margin\bucket\k\Koimsurai\$($r.App).json" -Raw | ConvertFrom-Json
            & "$env:SCOOP\buckets\margin\extra\$($r.App)\arke-maintenance.ps1" -Operation Refresh -Executable $exe -ExpectedHash $m.architecture.'64bit'.hash
            $result.exitCode=0
        }
        'remove-machine' {
            Run-Arke $exe @('--unregister-elevated',('"' + $exe + '"')) -Elevate
            $result.exitCode=0
        }
        'service' {
            Run-Arke $exe @('--indexd','install','--user',$r.Sid) -Elevate
            $result.exitCode=0
        }
        default {
            $arguments = @($r.Args)
            $global:LASTEXITCODE = 0
            & "$($r.Root)\scoop-source\bin\scoop.ps1" @arguments
            $result.exitCode = $LASTEXITCODE
        }
    }
} catch {
    $result.error = $_.Exception.Message
    Write-Host "Worker failed: $($result.error)"
} finally {
    $result.canceled = $global:MarginCanceled
    if ($key) {
        $item = Get-Item -LiteralPath $key -ErrorAction SilentlyContinue
        if ($item) { $result.userServer = ([string]$item.GetValue('')).Trim('"') }
    }
    Stop-Transcript | Out-Null
    $result | ConvertTo-Json | Set-Content "$Work\result.json"
}
'@ | Set-Content "$root\worker.ps1"
    $install = Invoke-Limited 'scoop' @('install',"margin/$app")
    Assert-Hash $current $old.architecture.'64bit'.hash
    $roaming = $install.roaming
    $local = $install.local
    $enable = Invoke-Limited 'enable'
    if ($enable.userServer -ine $current) { throw 'User COM registration did not use current.' }
    Assert-Machine $current
    [IO.File]::WriteAllText("$roaming\margin-settings.txt",'settings retained')
    [IO.File]::WriteAllText("$local\margin-local.txt",'local retained')
    function Assert-Data {
        if ([IO.File]::ReadAllText("$roaming\margin-settings.txt") -cne 'settings retained' -or [IO.File]::ReadAllText("$local\margin-local.txt") -cne 'local retained') { throw 'Data changed.' }
    }
    Copy-Item "$repo\bucket\k\Koimsurai\$app.json" $manifestPath -Force
    $update = Invoke-Limited 'scoop' @('update',"margin/$app")
    Assert-Hash $current $new.architecture.'64bit'.hash
    Assert-Machine $current
    if ($update.userServer -ine $current) { throw 'User COM path changed.' }
    Assert-Data
    Write-Host 'PASS: real update retained stable HKCU/HKLM COM current paths and data.'
    $legacy = Invoke-Limited 'legacy'
    if ($legacy.userServer -ine $oldExe) { throw 'Legacy user COM was not registered.' }
    Assert-Machine $oldExe
    $update = Invoke-Limited 'repair'
    Assert-Hash $current $new.architecture.'64bit'.hash
    Assert-Machine $current
    if ($update.userServer -ine $current) { throw 'User COM path changed.' }
    Assert-Data
    Write-Host 'PASS: version-specific HKCU and HKLM COM paths corrected using native mechanisms.'
    $null = Invoke-Limited 'scoop' @('cleanup',$app)
    if (Test-Path $oldExe) { throw 'Old release still installed after cleanup.' }
    Assert-Machine $current
    $null = Invoke-Limited 'service'
    if (!(Get-Service $svc -ErrorAction SilentlyContinue)) { throw 'Actual search service was not installed.' }
    $deny = Invoke-Limited 'scoop' @('uninstall',$app) $true $true
    Assert-Hash $current $new.architecture.'64bit'.hash
    Assert-Machine $current
    if ($deny.userServer -ine $current -or !(Get-Service $svc -ErrorAction SilentlyContinue)) { throw 'Cancellation changed system components.' }
    Assert-Data
    Write-Host 'PASS: Win32 cancellation aborted real Scoop uninstall, preserving COM, service, app and data.'
    # The hosted runner cannot interact with the native service UAC prompt.
    # Run the real uninstaller, then inject a failure before Scoop removes
    # the app to exercise restoring its links after partial native cleanup.
    $failed = Invoke-Limited 'native-failure' @('uninstall',$app) $false $true
    if ($failed.error -notmatch 'Injected error after actual native cleanup') { throw 'Expected failure after real native cleanup.' }
    Assert-Hash $current $new.architecture.'64bit'.hash
    Assert-Data
    Write-Host 'PASS: failure after actual native cleanup preserved the application and restored its accessible persistent data.'
    $enable = Invoke-Limited 'enable'
    Assert-Machine $current
    if ($enable.userServer -ine $current) { throw 'User COM registration was not restored for retry.' }
    $null = Invoke-Limited 'service'
    $remove = Invoke-Limited 'scoop' @('uninstall',$app)
    if ((Test-Path $current) -or (Test-Path $class) -or (Test-Path $appId) -or $remove.userServer -or (Get-Service $svc -ErrorAction SilentlyContinue)) { throw 'Authorized uninstall left program or system components.' }
    $shared = "$root\scoop\persist\@abgox.abyss"
    foreach ($name in @('margin-settings.txt','margin-local.txt')) {
        $sentinel = @(Get-ChildItem -LiteralPath $shared -Filter $name -Recurse)
        if ($sentinel.Count -ne 1) { throw "Persistent data missing: $name" }
        Write-Host "Persisted: $($sentinel[0].FullName)"
    }
    Write-Host 'PASS: real authorized uninstall removed both COM registrations and search service, preserving persistent data.'
} finally {
    if ($created) { Remove-LocalUser -Name $account -ErrorAction SilentlyContinue }
}
