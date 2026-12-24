#Requires -Version 7.0
param([Parameter(Mandatory)][string]$ScoopSource)
$ErrorActionPreference = 'Stop'
$bucketRoot = (Resolve-Path "$PSScriptRoot\..").Path
$root = Join-Path $env:RUNNER_TEMP ('margin-excavator-' + [guid]::NewGuid().ToString('N'))
$env:SCOOP_HOME = (Resolve-Path $ScoopSource).Path
$env:SCOOP = Join-Path $root 'scoop'
$env:SCOOP_GLOBAL = Join-Path $root 'global'
$env:SCOOP_CACHE = Join-Path $root 'cache'
$env:XDG_CONFIG_HOME = Join-Path $root 'config'
foreach ($dir in @($env:SCOOP, $env:SCOOP_GLOBAL, $env:SCOOP_CACHE, "$env:XDG_CONFIG_HOME\scoop", "$env:SCOOP\shims", "$env:SCOOP\buckets", "$env:SCOOP\apps", "$env:SCOOP\persist", "$env:SCOOP\modules", "$env:SCOOP\workspace")) {
    [void][IO.Directory]::CreateDirectory($dir)
}
@{ root_path = $env:SCOOP; global_path = $env:SCOOP_GLOBAL; aria2_enabled = $false; last_update = (Get-Date).ToString('o') } |
    ConvertTo-Json | Set-Content "$env:XDG_CONFIG_HOME\scoop\config.json" -Encoding utf8
# Reproduce the installed Scoop layout: get_shim_path resolves binaries
# through apps\scoop\current, independently of SCOOP_HOME.
$current = Join-Path $env:SCOOP 'apps\scoop\current'
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $current))
New-Item -ItemType Junction -Path $current -Target $env:SCOOP_HOME | Out-Null
if (!(Test-Path -LiteralPath "$current\supporting\shims\kiennq\shim.exe" -PathType Leaf)) {
    throw 'The isolated official Scoop installation is missing its shim executable'
}
# Use the checked-out official Scoop command for the isolated test.
Set-Alias -Name scoop -Value (Join-Path $env:SCOOP_HOME 'bin\scoop.ps1')
$env:Path = "$(Join-Path $env:SCOOP 'shims');$env:Path"
if (!(Get-Command hub -CommandType Application -ErrorAction SilentlyContinue)) {
    scoop bucket add main
    if ($LASTEXITCODE -ne 0) { throw 'Unable to add the official main bucket for hub' }
}
function Invoke-GitChecked {
    & git @args
    if ($LASTEXITCODE -ne 0) { throw "git failed: $args ($LASTEXITCODE)" }
}
$headers = @{ Accept = 'application/vnd.github+json' }
if ($env:GITHUB_TOKEN) { $headers.Authorization = "Bearer $env:GITHUB_TOKEN" }
$release = Invoke-RestMethod 'https://api.github.com/repos/vi/websocat/releases/latest' -Headers $headers -TimeoutSec 30
$expectedVersion = $release.tag_name -replace '^v', ''
if ($expectedVersion -notmatch '^\d+(\.\d+)+$') { throw "Unexpected websocat tag: $($release.tag_name)" }

# Check redirect reuse, API fallback and raw mode without depending on
# whether the runner's network permits an unauthenticated HEAD request.
& {
    . "$bucketRoot\script\checkver.ps1"
    $json = [pscustomobject]@{ checkver = @{ github = @{ repo = 'vi/websocat' } } }
    $script:githubLatestTags['VI/Websocat'] = 'v1.2.3'
    function A-Invoke-GitHubAPI { param($Uri, [switch]$Raw)
        if ($Uri -ne 'https://api.github.com/repos/vi/websocat/releases/latest') { throw "Wrong URI: $Uri" }
        if ($Raw) { return 'raw' }
        return @{ tag_name = 'v2.3.4' }
    }
    if ((A-Get-VersionFromGitHub) -ne '1.2.3') { throw 'Latest tag cache was ignored' }
    if ((A-Get-GitHubReleasePage) -ne 'raw') { throw 'Raw release mode used a cached tag' }
    function A-Get-GitHubLatestTagFromRedirect { return $null }
    if ((A-Get-VersionFromGitHub) -ne '2.3.4') { throw 'Latest release API fallback failed' }
}

# First exercise every existing traditional GitHub selector without updating the real bucket.
$liveDir = Join-Path $root 'live-checks'
[void][IO.Directory]::CreateDirectory($liveDir)
$legacyCount = 0
foreach ($file in Get-ChildItem "$bucketRoot\bucket" -Recurse -Filter '*.json') {
    $manifest = Get-Content $file.FullName -Raw | ConvertFrom-Json
    if (($manifest.checkver -is [string] -and $manifest.checkver -eq 'github') -or $manifest.checkver.github -is [string]) {
        Copy-Item -LiteralPath $file.FullName -Destination $liveDir
        $legacyCount++
    }
}
if ($legacyCount) {
    & "$bucketRoot\bin\checkver.ps1" -Dir $liveDir -ThrowError
    Write-Host "Live GitHub checks passed: $legacyCount manifest(s)."
}

# Then use the actual official auto-pr pipeline with real GitHub releases, but
# a local bare origin. No remote GitHub branch or manifest may be written.
$origin = Join-Path $root 'origin.git'
$work = Join-Path $root 'work'
Invoke-GitChecked init --bare --initial-branch=master $origin
Invoke-GitChecked clone $origin $work
foreach ($dir in @('bucket','bin','script')) {
    [void][IO.Directory]::CreateDirectory((Join-Path $work $dir))
}
Copy-Item "$bucketRoot\bin\checkver.ps1" "$work\bin\checkver.ps1"
Copy-Item "$bucketRoot\script\checkver.ps1" "$work\script\checkver.ps1"
Copy-Item "$bucketRoot\script\assert-update-scope.ps1" "$work\script\assert-update-scope.ps1"
$selectors = [ordered]@{
    'github-short' = 'github'
    'github-url' = @{ github = 'https://github.com/vi/websocat' }
    'Fixture.Websocat' = @{ github = @{ repo = 'vi/websocat'; channel = 'latest' } }
}
$fixturePaths = @{}
$template = Get-Content "$bucketRoot\bucket\v\vi\vi.websocat.json" -Raw
foreach ($name in $selectors.Keys) {
    $m = $template | ConvertFrom-Json
    $m.PSObject.Properties.Remove('renamed')
    $m.version = '0.0.0'
    $m.checkver = $selectors[$name]
    foreach ($arch in $m.architecture.PSObject.Properties) {
        $arch.Value.url = $arch.Value.url -replace '/download/[^/]+/', '/download/v0.0.0/'
        $arch.Value.hash = '0' * 64
    }
    $relativePath = if ($name -eq 'Fixture.Websocat') { "bucket/f/Fixture/$name.json" } else { "bucket/$name.json" }
    $fixturePaths[$name] = $relativePath
    $manifestPath = Join-Path $work $relativePath
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $manifestPath))
    $m | ConvertTo-Json -Depth 30 | Set-Content -LiteralPath $manifestPath -Encoding utf8
}
Push-Location $work
try {
    Invoke-GitChecked config user.name 'Excavator fixture'
    Invoke-GitChecked config user.email 'fixture@example.invalid'
    Invoke-GitChecked add .
    Invoke-GitChecked commit -m 'test: seed old fixture manifests'
    Invoke-GitChecked push origin master
    $before = (Invoke-GitChecked rev-parse HEAD).Trim()
    $pushUrl = (Invoke-GitChecked remote get-url --push origin).Trim()
    if ($pushUrl -match '^(https?|ssh|git)://' -or $pushUrl -match '^git@') {
        throw "Refusing nonlocal fixture origin: $pushUrl"
    }
    # A tracked non-manifest edit must stop auto-pr, staged or unstaged.
    $guard = "$work\script\assert-update-scope.ps1"
    Add-Content -LiteralPath "$work\script\checkver.ps1" -Value '# unrelated change'
    foreach ($staged in $false, $true) {
        if ($staged) { Invoke-GitChecked add -- script/checkver.ps1 }
        $blocked = $false
        try { & $guard } catch { $blocked = $true }
        if (!$blocked) { throw "Unrelated change accepted (staged=$staged)" }
    }
    Invoke-GitChecked restore --staged --worktree -- script/checkver.ps1
    $env:GITHUB_WORKSPACE = $work
    & "$bucketRoot\script\use-bucket-checkver.ps1" -ScoopHome $env:SCOOP_HOME
    & "$env:SCOOP_HOME\bin\auto-pr.ps1" -Dir "$work\bucket" -Upstream 'fixture/local:master' -OriginBranch master -Push -SkipUpdated -ThrowError
    if ($LASTEXITCODE -ne 0) { throw "Official auto-pr failed: $LASTEXITCODE" }
    $after = (Invoke-GitChecked -C $origin rev-parse refs/heads/master).Trim()
    if ($before -eq $after) { throw 'Excavator did not push any updates to the fixture origin' }
    foreach ($name in $selectors.Keys) {
        $updated = (Invoke-GitChecked -C $origin show "master:$($fixturePaths[$name])" | Out-String) | ConvertFrom-Json
        if ($updated.version -ne $expectedVersion) { throw "$name version was not updated to $expectedVersion" }
        $expectedCheckver = $selectors[$name] | ConvertTo-Json -Depth 10 -Compress
        $actualCheckver = $updated.checkver | ConvertTo-Json -Depth 10 -Compress
        if ($expectedCheckver -cne $actualCheckver) { throw "$name checkver declaration was unexpectedly changed" }
        foreach ($arch in $updated.architecture.PSObject.Properties) {
            $assetUrl = ($arch.Value.url -split '#',2)[0]
            $asset = $release.assets | Where-Object browser_download_url -eq $assetUrl | Select-Object -First 1
            if (!$asset) { throw "$name has unexpected release URL: $assetUrl" }
            $digest = $asset.digest -replace '^sha256:', ''
            if (!$digest -or $arch.Value.hash -ne $digest) { throw "$name has incorrect $($arch.Name) SHA256" }
        }
        Write-Host "Verified committed update: $name -> $expectedVersion (URLs, SHA256, checkver preserved)."
    }
    $commits = [int](Invoke-GitChecked -C $origin rev-list --count "$before..$after")
    if ($commits -ne $selectors.Count) { throw "Expected $($selectors.Count) update commits, got $commits" }
    foreach ($revision in (Invoke-GitChecked -C $origin rev-list "$before..$after")) {
        $paths = @(Invoke-GitChecked -C $origin diff-tree --no-commit-id --name-only -r $revision)
        if ($paths.Count -ne 1 -or $paths[0] -notin $fixturePaths.Values) { throw "Unexpected commit scope: $paths" }
    }
    Write-Host "Official auto-pr pushed $commits real release update commits to the isolated local origin."
}
finally {
    Pop-Location
}
