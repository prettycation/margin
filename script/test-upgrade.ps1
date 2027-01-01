#Requires -Version 5.1
param(
    [Parameter(Mandatory)][string]$ScoopSource,
    [Parameter(Mandatory)][string]$LegacyBucketSource
)
$ErrorActionPreference = 'Stop'
$tempRoot = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { [IO.Path]::GetTempPath() }
$root = Join-Path $tempRoot ([IO.Path]::GetRandomFileName())
$scoopRoot = Join-Path $root 'scoop'
$bucketRoot = Join-Path $scoopRoot 'buckets\margin'
$fixtures = Join-Path $root 'fixtures'
$shared = Join-Path $scoopRoot 'persist\@abgox.abyss'
$exe = (Get-Process -Id $PID).Path
# The legacy runtime explicitly requires elevation for file symlinks on PS 5.1.
$principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
$fileLinks = $PSEdition -ne 'Desktop' -or $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (!$fileLinks) {
    if ($env:GITHUB_ACTIONS) { throw 'CI must exercise file symlinks with an elevated Windows PowerShell runner' }
    Write-Warning 'Skipping external file symlinks on non-elevated Windows PowerShell. Directory links and native persist files are still tested.'
}
$load = @('if (!$bucket) { $bucket = ''margin'' }', '. $bucketsdir\$bucket\util\_.ps1')
$hooks = @{
    pre_install = $load + @('A-Start-Install')
    post_install = $load + @('A-Complete-Install')
    pre_uninstall = $load + @('A-Start-Uninstall')
    post_uninstall = $load + @('A-Complete-Uninstall')
}
function Assert-True([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}
function Assert-Content([string]$Path, [string]$Expected) {
    Assert-True ([IO.File]::Exists($Path)) "Missing file: $Path"
    Assert-True ([IO.File]::ReadAllText($Path) -ceq $Expected) "Data changed: $Path"
}
function Invoke-ScoopFixture {
    & $exe -NoProfile -ExecutionPolicy Bypass -File "$scoopCopy\bin\scoop.ps1" @args
    if ($LASTEXITCODE -ne 0) { throw "Scoop failed: $args ($LASTEXITCODE)" }
}
function Assert-SharedLinks {
    Assert-Content "$profileData\sentinel.txt" 'external-user-dir'
    Assert-Content "$profileData\legacy-only.txt" 'private-persist-data'
    Assert-True ((Get-Item -LiteralPath $profileData -Force).LinkType -eq 'Junction') 'External junction missing'
    Assert-True (@((Get-Item -LiteralPath $profileData -Force).Target)[0] -eq $actualShared) 'Shared directory target changed'
    if ($fileLinks) {
        Assert-Content $profileFile 'external-user-file'
        Assert-True ((Get-Item -LiteralPath $profileFile -Force).LinkType -eq 'SymbolicLink') 'External file symlink missing'
        Assert-True (@((Get-Item -LiteralPath $profileFile -Force).Target)[0] -eq $sharedFile) 'Shared file target changed'
    }
}
function Assert-V2State([string]$Current) {
    $state = Get-Content -LiteralPath "$Current\@abgox.abyss.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($state.version -eq 2) 'Expected v2 state'
    Assert-True ($state.links.directories[0].path -eq $profileData -and $state.links.directories[0].target -eq $actualShared) 'Wrong v2 directory record'
    if ($fileLinks) { Assert-True ($state.links.files[0].path -eq $profileFile -and $state.links.files[0].target -eq $sharedFile) 'Wrong v2 file record' }
}
function Write-Package([string]$Name, [string]$Version, [ValidateSet('Plain', 'V1', 'V2')][string]$Format) {
    $zip = "$fixtures\$Name-$Version.zip"
    $payload = Join-Path $root "payload-$Name-$Version"
    [void][IO.Directory]::CreateDirectory("$payload\data")
    [IO.File]::WriteAllText("$payload\data\sentinel.txt", "default-$Version")
    [IO.File]::WriteAllText("$payload\config.ini", "default-$Version")
    Compress-Archive -Path "$payload\*" -DestinationPath $zip
    $m = [ordered]@{
        version = $Version; description = 'Isolated test fixture'; homepage = 'https://example.com'
        license = 'MIT'; url = ([uri]$zip).AbsoluteUri
        hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        persist = @('data', 'config.ini')
    }
    if ($Format -ne 'Plain') {
        # Native app/ source paths must still target the original private data.
        $m.extract_to = 'app'
        $m.persist = @(@('app\data', 'data'), @('app\config.ini', 'config.ini'))
        foreach ($key in $hooks.Keys) { $m[$key] = $hooks[$key] }
        $links = @('$env:AppData\MarginFixture')
        if ($fileLinks) { $links += '$env:AppData\MarginFixtureFile.ini' }
        if ($Format -eq 'V1') {
            $m.link = $links
            $m.pre_uninstall += 'A-Remove-Link'
        } else {
            $m.abyss = @{ link = $links }
        }
        if ($fileLinks) {
            # The file must be identifiable even after an uninstall removes its link.
            $extra = Join-Path "$bucketRoot\extra\$Name" $relativeRoaming
            [void][IO.Directory]::CreateDirectory($extra)
            [IO.File]::WriteAllText("$extra\MarginFixtureFile.ini", 'default-external')
        }
    }
    $manifestPath = "$bucketRoot\bucket\$Name.json"
    if ($Name -eq 'Margin.FixtureB') {
        $manifestPath = "$bucketRoot\bucket\m\Margin\$Name.json"
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $manifestPath))
    }
    [IO.File]::WriteAllText($manifestPath, ($m | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
}

# Keep all generated payloads and state in a disposable directory. Local file
# URIs exercise Scoop's normal downloader and SHA-256 checks without a server.
$originalEnv = @{}
foreach ($key in 'SCOOP', 'SCOOP_GLOBAL', 'SCOOP_CACHE', 'XDG_CONFIG_HOME', 'APPDATA', 'LOCALAPPDATA', 'USERPROFILE', 'TEMP', 'TMP', 'PSModulePath') {
    $originalEnv[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
}
try {
    # Use only the shell's built-in modules, including Expand-Archive.
    $env:PSModulePath = Join-Path $PSHOME 'Modules'
    $env:TEMP = Join-Path $root 'temp'
    $env:TMP = $env:TEMP
    $env:SCOOP = $scoopRoot
    $env:SCOOP_GLOBAL = Join-Path $root 'global'
    $env:SCOOP_CACHE = Join-Path $root 'cache'
    $env:XDG_CONFIG_HOME = Join-Path $root 'config'
    $env:USERPROFILE = Join-Path $root 'profile'
    $env:APPDATA = Join-Path $env:USERPROFILE 'AppData\Roaming'
    $env:LOCALAPPDATA = Join-Path $env:USERPROFILE 'AppData\Local'
    $profileData = Join-Path $env:APPDATA 'MarginFixture'
    $profileFile = Join-Path $env:APPDATA 'MarginFixtureFile.ini'
    foreach ($p in @("$bucketRoot\bucket", "$scoopRoot\shims", $fixtures, "$env:XDG_CONFIG_HOME\scoop", $profileData, $env:LOCALAPPDATA, $env:SCOOP_GLOBAL, $env:TEMP)) {
        [void][IO.Directory]::CreateDirectory($p)
    }
    # A portable Scoop checkout may pick up config.json from its real root.
    $scoopCopy = Join-Path $root 'scoop-source'
    [void][IO.Directory]::CreateDirectory($scoopCopy)
    foreach ($item in 'bin', 'lib', 'libexec', 'buckets.json', 'schema.json') {
        Copy-Item -LiteralPath "$ScoopSource\$item" -Destination $scoopCopy -Recurse
    }
    Copy-Item -LiteralPath "$LegacyBucketSource\util" -Destination $bucketRoot -Recurse
    $config = @{ root_path = $scoopRoot; global_path = $env:SCOOP_GLOBAL; last_update = (Get-Date).ToString('o'); no_junction = $false; aria2_enabled = $false }
    [IO.File]::WriteAllText("$env:XDG_CONFIG_HOME\scoop\config.json", ($config | ConvertTo-Json), [Text.UTF8Encoding]::new($false))
    # Derive fixture paths from the HOME observed by the actual Scoop child shell.
    $fixtureHome = (& $exe -NoProfile -Command '$HOME' | Select-Object -Last 1).Trim()
    if (!$fixtureHome) { throw 'Unable to determine fixture HOME' }
    $relativeRoaming = $env:APPDATA.Replace("$fixtureHome\", '') -replace '^[a-zA-Z]:', ''
    $relativeRoaming = $relativeRoaming.TrimStart('\', '/')
    $actualShared = Join-Path (Join-Path $shared $relativeRoaming) 'MarginFixture'
    $sharedFile = Join-Path (Join-Path $shared $relativeRoaming) 'MarginFixtureFile.ini'

    Write-Package 'margin-fixture-a' '1.0' Plain
    Invoke-ScoopFixture install margin/margin-fixture-a
    $current = "$scoopRoot\apps\margin-fixture-a\current"
    $private = "$scoopRoot\persist\margin-fixture-a"
    Assert-True (Test-Path "$current\data\sentinel.txt") 'Legacy installation failed'
    [IO.File]::WriteAllText("$current\data\sentinel.txt", 'old-user-dir')
    [IO.File]::WriteAllText("$current\config.ini", 'old-user-file')
    [IO.File]::WriteAllText("$profileData\sentinel.txt", 'external-user-dir')
    if ($fileLinks) { [IO.File]::WriteAllText($profileFile, 'external-user-file') }
    # Seed legacy private external persistence for the original migration rule.
    $legacy = Join-Path (Join-Path $private $relativeRoaming) "MarginFixture"
    [void][IO.Directory]::CreateDirectory($legacy)
    [IO.File]::WriteAllText("$legacy\sentinel.txt", 'external-user-dir')
    [IO.File]::WriteAllText("$legacy\legacy-only.txt", 'private-persist-data')
    Write-Package 'margin-fixture-a' '2.0' V1
    Invoke-ScoopFixture update margin-fixture-a
    Assert-Content "$current\app\data\sentinel.txt" 'old-user-dir'
    Assert-Content "$current\app\config.ini" 'old-user-file'
    Assert-Content "$private\config.ini" 'old-user-file'
    Assert-SharedLinks
    Assert-True (!(Test-Path -LiteralPath $legacy)) 'Legacy data was not moved to shared persistence'
    $v1 = Get-Content -LiteralPath "$current\abgox-abyss.json" -Raw | ConvertFrom-Json
    Assert-True ($v1.version -eq 1) 'Initial upgrade did not use the legacy runtime'
    # Cleanup uses each version's own manifest. Uninstall alone would try
    # the new app/ paths against the pre-migration directory junction.
    Invoke-ScoopFixture cleanup margin-fixture-a
    Assert-True (!(Test-Path -LiteralPath "$scoopRoot\apps\margin-fixture-a\1.0")) 'Plain version cleanup failed'
    Write-Package 'Margin.FixtureB' '1.0' V1
    Invoke-ScoopFixture install margin/Margin.FixtureB
    $other = "$scoopRoot\apps\Margin.FixtureB\current"
    Assert-SharedLinks

    # Replace only the bucket's runtime. Scoop must dispatch the installed v1
    # hooks before creating the new v2 state in the next version directory.
    Rename-Item -LiteralPath "$bucketRoot\util" -NewName 'legacy-util'
    Copy-Item -LiteralPath "$PSScriptRoot\..\util" -Destination $bucketRoot -Recurse
    Write-Package 'margin-fixture-a' '3.0' V2
    Invoke-ScoopFixture update margin-fixture-a
    Assert-V2State $current
    Assert-Content "$current\app\data\sentinel.txt" 'old-user-dir'
    Assert-Content "$current\app\config.ini" 'old-user-file'
    Assert-SharedLinks
    Assert-True (Test-Path -LiteralPath "$other\abgox-abyss-A-New-LinkDirectory.json") 'Missing v1 directory snapshot'
    if ($fileLinks) { Assert-True (Test-Path -LiteralPath "$other\abgox-abyss-A-New-LinkFile.json") 'Missing v1 file snapshot' }
    Assert-True (!(Test-Path -LiteralPath "$other\@abgox.abyss.json")) 'Upgrade rewrote an unrelated v1 install'

    # Each generation must honor a remaining owner using the other format.
    Invoke-ScoopFixture uninstall margin-fixture-a
    Assert-True (!(Test-Path -LiteralPath $current)) 'V2 uninstall failed'
    Assert-SharedLinks
    Assert-Content "$private\config.ini" 'old-user-file'
    Invoke-ScoopFixture install margin/margin-fixture-a
    Assert-V2State $current
    Invoke-ScoopFixture uninstall Margin.FixtureB
    Assert-True (!(Test-Path -LiteralPath $other)) 'V1 uninstall failed'
    Assert-SharedLinks

    # Simulate a missing directory link and repair it on a normal v2 update.
    [IO.Directory]::Delete($profileData, $false)
    Write-Package 'margin-fixture-a' '4.0' V2
    Invoke-ScoopFixture update margin-fixture-a
    Assert-V2State $current
    Assert-SharedLinks
    Invoke-ScoopFixture uninstall margin-fixture-a
    Assert-True (!(Test-Path -LiteralPath $profileData)) 'Last owner left directory link'
    Assert-True (!(Test-Path -LiteralPath $profileFile)) 'Last owner left file link'
    Assert-Content "$actualShared\sentinel.txt" 'external-user-dir'
    if ($fileLinks) { Assert-Content $sharedFile 'external-user-file' }
    Write-Host 'Scoop upgrades, mixed v1/v2 ownership, repair and uninstall passed.'

    # Exercise the native app/ layout on both an archive and a raw script.
    $layoutPayload = Join-Path $root 'layout-payload'
    [void][IO.Directory]::CreateDirectory($layoutPayload)
    [IO.File]::WriteAllText("$layoutPayload\fixture.txt", 'archive-layout')
    $archive = "$fixtures\layout-fixture.zip"
    Compress-Archive -Path "$layoutPayload\*" -DestinationPath $archive
    $rawScript = "$fixtures\layout-fixture.ps1"
    [IO.File]::WriteAllText($rawScript, '# raw-layout')
    foreach ($fixture in @(
        @{ Name = 'margin-layout-zip'; File = $archive; Expected = 'fixture.txt'; Content = 'archive-layout' },
        @{ Name = 'margin-layout-raw'; File = $rawScript; Expected = 'layout-fixture.ps1'; Content = '# raw-layout' }
    )) {
        $m = [ordered]@{
            version = '1.0'; description = 'Native layout fixture'; homepage = 'https://example.com'
            license = 'MIT'; url = ([uri]$fixture.File).AbsoluteUri
            hash = (Get-FileHash -LiteralPath $fixture.File -Algorithm SHA256).Hash.ToLowerInvariant()
            extract_to = 'app'
        }
        if ($fixture.Name -eq 'margin-layout-zip') { $m['persist'] = ,@('app\data', 'data') }
        foreach ($key in $hooks.Keys) { $m[$key] = $hooks[$key] }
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
    $renamed | Add-Member -NotePropertyName abyss -NotePropertyValue @{ renamed = @{ old = 'margin-layout-zip' } }
    $publisher = "$bucketRoot\bucket\m\Margin"
    [void][IO.Directory]::CreateDirectory($publisher)
    [IO.File]::WriteAllText("$publisher\Margin.Layout.json", ($renamed | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new($false))
    Remove-Item -LiteralPath "$bucketRoot\bucket\margin-layout-zip.json"
    Invoke-ScoopFixture install margin/Margin.Layout
    Assert-Content "$scoopRoot\apps\Margin.Layout\current\app\data\sentinel.txt" 'preserved'
    Assert-True (!(Test-Path -LiteralPath $oldData)) 'Old persistence path still exists'
    Invoke-ScoopFixture uninstall Margin.Layout
    Assert-Content "$scoopRoot\persist\Margin.Layout\data\sentinel.txt" 'preserved'
    Write-Host 'V2 archive, raw-script layout and rename passed.'
} finally {
    foreach ($key in $originalEnv.Keys) {
        [Environment]::SetEnvironmentVariable($key, $originalEnv[$key], 'Process')
    }
}
