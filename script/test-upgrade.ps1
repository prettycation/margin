#Requires -Version 5.1
param([Parameter(Mandatory)][string]$ScoopSource)
$ErrorActionPreference = 'Stop'
$root = Join-Path $env:RUNNER_TEMP ('margin-upgrade-' + [guid]::NewGuid().ToString('N'))
$scoopRoot = Join-Path $root 'scoop'
$env:SCOOP = $scoopRoot
$env:SCOOP_GLOBAL = Join-Path $root 'global'
$env:SCOOP_CACHE = Join-Path $root 'cache'
$env:XDG_CONFIG_HOME = Join-Path $root 'config'
$env:APPDATA = Join-Path $root 'profile\AppData\Roaming'
$env:LOCALAPPDATA = Join-Path $root 'profile\AppData\Local'
$env:USERPROFILE = Join-Path $root 'profile'
$bucketRoot = Join-Path $scoopRoot 'buckets\margin'
$serve = Join-Path $root 'downloads'
$profileData = Join-Path $env:APPDATA 'MarginFixture'
$shared = Join-Path $scoopRoot 'persist\@abgox.abyss'
$exe = (Get-Process -Id $PID).Path
# Derive fixture paths from the HOME observed by the actual Scoop child shell.
$fixtureHome = (& $exe -NoProfile -Command '$HOME' | Select-Object -Last 1).Trim()
if (!$fixtureHome) { throw 'Unable to determine fixture HOME' }
$relativeRoaming = $env:APPDATA.Replace("$fixtureHome\", '') -replace '^[a-zA-Z]:', ''
$relativeRoaming = $relativeRoaming.TrimStart('\', '/')
$server = $null
function Assert-True([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}
function Assert-Content([string]$Path, [string]$Expected) {
    Assert-True ([IO.File]::Exists($Path)) "Missing file: $Path"
    Assert-True ([IO.File]::ReadAllText($Path) -ceq $Expected) "Data changed: $Path"
}
function Invoke-ScoopFixture {
    & $exe -NoProfile -ExecutionPolicy Bypass -File "$ScoopSource\bin\scoop.ps1" @args
    if ($LASTEXITCODE -ne 0) { throw "Scoop failed: $args ($LASTEXITCODE)" }
}
function Write-Package([string]$Name, [string]$Version, [bool]$Native) {
    $zip = "$serve\$Name-$Version.zip"
    $payload = Join-Path $root "payload-$Name-$Version"
    [void][IO.Directory]::CreateDirectory("$payload\data")
    [IO.File]::WriteAllText("$payload\data\sentinel.txt", "default-$Version")
    [IO.File]::WriteAllText("$payload\config.ini", "default-$Version")
    Compress-Archive -Path "$payload\*" -DestinationPath $zip
    $m = [ordered]@{
        version = $Version; description = 'Isolated test fixture'; homepage = 'https://example.com'
        license = 'MIT'; url = "http://127.0.0.1:$port/$Name-$Version.zip"
        hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        persist = @('data', 'config.ini')
    }
    if ($Native) {
        # Native app/ source paths must still target the original private data.
        $m.extract_to = 'app'
        $m.persist = @(@('app\data', 'data'), @('app\config.ini', 'config.ini'))
        $m.link = @('$env:AppData\MarginFixture', '$env:AppData\MarginFixtureFile.ini')
        $load = @('if (!$bucket) { $bucket = ''margin'' }', '. $bucketsdir\$bucket\util\_.ps1')
        $m.pre_install = $load + @('A-Start-Install')
        $m.post_install = $load + @('A-Complete-Install')
        $m.pre_uninstall = $load + @('A-Start-Uninstall', 'A-Remove-Link')
        $m.post_uninstall = $load + @('A-Complete-Uninstall')
        # The file must be identifiable even after an uninstall removes its link.
        $extra = Join-Path "$bucketRoot\extra\$Name" $relativeRoaming
        [void][IO.Directory]::CreateDirectory($extra)
        [IO.File]::WriteAllText("$extra\MarginFixtureFile.ini", 'default-external')
    }
    $manifestPath = "$bucketRoot\bucket\$Name.json"
    if ($Name -eq 'Margin.FixtureB') {
        $manifestPath = "$bucketRoot\bucket\m\Margin\$Name.json"
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $manifestPath))
    }
    [IO.File]::WriteAllText($manifestPath, ($m | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
}
try {
    foreach ($p in @("$bucketRoot\bucket", "$scoopRoot\shims", $serve, "$env:XDG_CONFIG_HOME\scoop", $profileData, $env:LOCALAPPDATA, $env:SCOOP_GLOBAL)) {
        [void][IO.Directory]::CreateDirectory($p)
    }
    Copy-Item -LiteralPath "$PSScriptRoot\..\util" -Destination $bucketRoot -Recurse
    $config = @{ root_path = $scoopRoot; global_path = $env:SCOOP_GLOBAL; last_update = (Get-Date).ToString('o'); no_junction = $false; aria2_enabled = $false }
    [IO.File]::WriteAllText("$env:XDG_CONFIG_HOME\scoop\config.json", ($config | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()
    $server = Start-Process -FilePath (Get-Command python).Source -ArgumentList @('-m','http.server',"$port",'--bind','127.0.0.1','--directory',('"' + $serve + '"')) -PassThru -NoNewWindow
    $ready = $false
    for ($i = 0; $i -lt 30; $i++) {
        try { $null = Invoke-WebRequest -Uri "http://127.0.0.1:$port/" -UseBasicParsing -TimeoutSec 2; $ready = $true; break } catch { Start-Sleep -Milliseconds 500 }
    }
    Assert-True $ready 'Fixture server not ready'
    Write-Package 'margin-fixture-a' '1.0' $false
    Invoke-ScoopFixture install margin/margin-fixture-a
    $current = "$scoopRoot\apps\margin-fixture-a\current"
    $private = "$scoopRoot\persist\margin-fixture-a"
    Assert-True (Test-Path "$current\data\sentinel.txt") 'Legacy installation failed'
    [IO.File]::WriteAllText("$current\data\sentinel.txt", 'old-user-dir')
    [IO.File]::WriteAllText("$current\config.ini", 'old-user-file')
    [IO.File]::WriteAllText("$profileData\sentinel.txt", 'external-user-dir')
    [IO.File]::WriteAllText("$env:APPDATA\MarginFixtureFile.ini", 'external-user-file')
    # Seed legacy private external persistence for the original migration rule.
    $legacy = Join-Path (Join-Path $private $relativeRoaming) "MarginFixture"
    [void][IO.Directory]::CreateDirectory($legacy)
    [IO.File]::WriteAllText("$legacy\sentinel.txt", 'external-user-dir')
    [IO.File]::WriteAllText("$legacy\legacy-only.txt", 'private-persist-data')
    Write-Package 'margin-fixture-a' '2.0' $true
    Invoke-ScoopFixture update margin-fixture-a
    Assert-Content "$current\app\data\sentinel.txt" 'old-user-dir'
    Assert-Content "$current\app\config.ini" 'old-user-file'
    Assert-Content "$private\config.ini" 'old-user-file'
    Assert-Content "$profileData\sentinel.txt" 'external-user-dir'
    Assert-Content "$env:APPDATA\MarginFixtureFile.ini" 'external-user-file'
    Assert-True ((Get-Item -LiteralPath $profileData -Force).LinkType -eq 'Junction') 'External junction missing'
    Assert-True ((Get-Item -LiteralPath "$env:APPDATA\MarginFixtureFile.ini" -Force).LinkType -eq 'SymbolicLink') 'External file symlink missing'
    Assert-True (Test-Path "$current\abgox-abyss-A-New-LinkDirectory.json") 'Native lifecycle did not run'
    $actualShared = @( (Get-Item -LiteralPath $profileData -Force).Target )[0]
    Assert-True ($actualShared.StartsWith($shared + '\', [StringComparison]::OrdinalIgnoreCase)) 'Wrong shared root'
    Assert-Content "$actualShared\sentinel.txt" 'external-user-dir'
    Assert-Content "$actualShared\legacy-only.txt" 'private-persist-data'
    Assert-True (!(Test-Path -LiteralPath $legacy)) 'Legacy data was not moved to shared persistence'
    Write-Package 'Margin.FixtureB' '1.0' $true
    Invoke-ScoopFixture install margin/Margin.FixtureB
    Invoke-ScoopFixture uninstall margin-fixture-a
    Assert-Content "$profileData\sentinel.txt" 'external-user-dir'
    Assert-Content "$private\config.ini" 'old-user-file'
    # Simulate an installer deleting the directory link; repair through the next real update.
    [IO.Directory]::Delete($profileData, $false)
    Write-Package 'Margin.FixtureB' '2.0' $true
    Invoke-ScoopFixture update Margin.FixtureB
    Assert-Content "$profileData\sentinel.txt" 'external-user-dir'
    Invoke-ScoopFixture uninstall Margin.FixtureB
    Assert-True (!(Test-Path -LiteralPath $profileData)) 'Last owner did not unlink'
    Assert-Content "$actualShared\sentinel.txt" 'external-user-dir'
    # Exercise the native app/ layout on both an archive and a raw script.
    $layoutLoad = @('if (!$bucket) { $bucket = ''margin'' }', '. $bucketsdir\$bucket\util\_.ps1')
    $layoutHooks = @{
        pre_install = $layoutLoad + @('A-Start-Install')
        post_install = $layoutLoad + @('A-Complete-Install')
        pre_uninstall = $layoutLoad + @('A-Start-Uninstall')
        post_uninstall = $layoutLoad + @('A-Complete-Uninstall')
    }
    $layoutPayload = Join-Path $root 'layout-payload'
    [void][IO.Directory]::CreateDirectory($layoutPayload)
    [IO.File]::WriteAllText("$layoutPayload\fixture.txt", 'archive-layout')
    $archive = "$serve\layout-fixture.zip"
    Compress-Archive -Path "$layoutPayload\*" -DestinationPath $archive
    $rawScript = "$serve\layout-fixture.ps1"
    [IO.File]::WriteAllText($rawScript, 'Write-Output "raw-layout"')
    foreach ($fixture in @(
        @{ Name = 'margin-layout-zip'; File = $archive; Expected = 'fixture.txt'; Content = 'archive-layout' },
        @{ Name = 'margin-layout-raw'; File = $rawScript; Expected = 'layout-fixture.ps1'; Content = 'Write-Output "raw-layout"' }
    )) {
        $fileName = Split-Path $fixture.File -Leaf
        $m = [ordered]@{
            version = '1.0'; description = 'Native layout fixture'; homepage = 'https://example.com'
            license = 'MIT'; url = "http://127.0.0.1:$port/$fileName"
            hash = (Get-FileHash -LiteralPath $fixture.File -Algorithm SHA256).Hash.ToLowerInvariant()
            extract_to = 'app'
        }
        if ($fixture.Name -eq 'margin-layout-zip') { $m['persist'] = ,@('app\data', 'data') }
        foreach ($key in $layoutHooks.Keys) { $m[$key] = $layoutHooks[$key] }
        [IO.File]::WriteAllText("$bucketRoot\bucket\$($fixture.Name).json", ($m | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
        Invoke-ScoopFixture install "margin/$($fixture.Name)"
        $layoutCurrent = "$scoopRoot\apps\$($fixture.Name)\current"
        Assert-Content "$layoutCurrent\app\$($fixture.Expected)" $fixture.Content
        Assert-True (!(Test-Path -LiteralPath "$layoutCurrent\$($fixture.Expected)")) 'Payload was left outside app/'
        if ($fixture.Name -eq 'margin-layout-zip') {
            [IO.File]::WriteAllText("$layoutCurrent\app\data\sentinel.txt", 'preserved')
        }
        Invoke-ScoopFixture uninstall $fixture.Name
    }

    # A normal uninstall leaves the private data for the renamed package.
    $oldData = "$scoopRoot\persist\margin-layout-zip\data"
    Assert-Content "$oldData\sentinel.txt" 'preserved'
    $renamed = Get-Content "$bucketRoot\bucket\margin-layout-zip.json" -Raw | ConvertFrom-Json
    $renamed | Add-Member -NotePropertyName renamed -NotePropertyValue @{ old = 'margin-layout-zip'; new = 'Margin.Layout' }
    $publisher = "$bucketRoot\bucket\m\Margin"
    [void][IO.Directory]::CreateDirectory($publisher)
    [IO.File]::WriteAllText("$publisher\Margin.Layout.json", ($renamed | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
    Remove-Item -LiteralPath "$bucketRoot\bucket\margin-layout-zip.json"
    Invoke-ScoopFixture install margin/Margin.Layout
    Assert-Content "$scoopRoot\apps\Margin.Layout\current\app\data\sentinel.txt" 'preserved'
    Assert-True (!(Test-Path -LiteralPath $oldData)) 'Old persistence path still exists'
    Invoke-ScoopFixture uninstall Margin.Layout
    Assert-Content "$scoopRoot\persist\Margin.Layout\data\sentinel.txt" 'preserved'
    if ($PSVersionTable.PSEdition -eq 'Core') {
        # Exercise the original extended checkver engine and the legacy dispatch
        # without relying on upstream release availability.
        $env:SCOOP_HOME = $ScoopSource
        $fixtureDir = Join-Path $root 'checkver'
        [void][IO.Directory]::CreateDirectory($fixtureDir)
        foreach ($name in @('legacy-checkver', 'native-checkver')) {
            $m = [ordered]@{
                version = '1.0'; description = 'Checkver fixture'
                homepage = 'https://example.com'; license = 'MIT'
                url = "http://127.0.0.1:$port/layout-fixture.zip"
                hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
                checkver = @{ script = @('Write-Output "version=2.0"'); regex = 'version=([\d.]+)' }
                autoupdate = @{ url = "http://127.0.0.1:$port/layout-fixture.zip" }
            }
            if ($name -eq 'native-checkver') { $m.checkver.max = '2.0' }
            $path = Join-Path $fixtureDir "$name.json"
            [IO.File]::WriteAllText($path, ($m | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
            & $exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\..\bin\checkver.ps1" -App $name -Dir $fixtureDir -Update -ThrowError
            Assert-True ($LASTEXITCODE -eq 0) "Version check failed: $name"
            $updated = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
            Assert-True ($updated.version -eq '2.0') "Version not updated: $name"
            Assert-True ($updated.hash -eq $m.hash) "Hash changed incorrectly: $name"
            if ($name -eq 'native-checkver') { Assert-True ($updated.checkver.max -eq '2.0') 'Native checkver metadata lost' }
        }
        Write-Host 'Native and legacy checkver autoupdate passed.'
        $indexDir = Join-Path $root 'index'
        [void][IO.Directory]::CreateDirectory($indexDir)
        & "$PSScriptRoot\update-content.ps1" -IndexDir $indexDir
        $index = Get-Content -LiteralPath "$indexDir\manifests.json" -Raw | ConvertFrom-Json
        $actualCount = @(Get-ChildItem "$PSScriptRoot\..\bucket" -Recurse -File -Filter '*.json').Count
        Assert-True ($index.count -eq $actualCount) 'Wrong Abyss index count'
        $uu = $index.manifests | Where-Object id -eq 'NetEase.UUYC'
        Assert-True (($uu.tags -contains 'Admin') -and ($uu.tags -contains 'Link')) 'Abyss index tags missing'
        Write-Host 'Native Abyss index generation passed.'

    }
    Write-Host 'Native archive and raw-script app layout passed.'
    Write-Host 'Real Scoop legacy upgrade, shared links, repair and uninstall passed.'
} finally {
    if ($server -and !$server.HasExited) { Stop-Process -Id $server.Id -Force }
    # Runner is disposable. Keep fixture files for inspection if a test fails.
}
