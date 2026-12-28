#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ('margin-util-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$link = Join-Path $root 'junction'
$target = Join-Path $root 'data'
try {
    # Parse every runtime file, including scripts not exercised by this smoke test.
    Get-ChildItem "$PSScriptRoot\..\util" -Recurse -Filter '*.ps1' | ForEach-Object {
        $tokens = $null
        $parseErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors) { throw ($parseErrors | Out-String) }
    }
    # Parse every manifest lifecycle script without executing third-party installers.
    Get-ChildItem "$PSScriptRoot\..\bucket" -Recurse -Filter '*.json' | ForEach-Object {
        $manifestPath = $_.FullName
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($hook in @('pre_install', 'post_install', 'pre_uninstall', 'post_uninstall')) {
            if ($manifest.$hook) {
                $tokens = $null
                $parseErrors = $null
                $null = [System.Management.Automation.Language.Parser]::ParseInput(($manifest.$hook -join "`n"), [ref]$tokens, [ref]$parseErrors)
                if ($parseErrors) { throw "${manifestPath} ${hook}: $($parseErrors | Out-String)" }
            }
        }
    }
    . "$PSScriptRoot\..\util\lib\file.ps1"
    . "$PSScriptRoot\..\util\lib\core.ps1"
    if (!(A-Test-PathPrefix "$root\data\x" $root)) { throw 'Path prefix failed' }
    if (A-Test-PathPrefix "$root-other\x" $root) { throw 'False path prefix' }
    A-Ensure-Directory $target
    [IO.File]::WriteAllText("$target\sentinel.txt", 'user-data')
    New-Item -ItemType Junction -Path $link -Target $target -ErrorAction Stop | Out-Null
    if (!(A-Test-LinkPointsTo $link $target)) { throw 'Wrong junction target' }
    if ((Get-Content -LiteralPath "$link\sentinel.txt" -Raw) -ne 'user-data') { throw 'Junction unreadable' }
    A-Remove-LinkItem $link
    if ((Get-Content -LiteralPath "$target\sentinel.txt" -Raw) -ne 'user-data') { throw 'Unlink removed data' }
    if (Test-Path -LiteralPath $link) { throw 'Junction not removed' }
    # An unset Scoop configuration may be returned as an empty string.
    # Shared-link ownership must still be found, including after a no_junction install.
    & {
        $scoopdir = Join-Path $root 'scoop'
        $globaldir = $null
        $dir = Join-Path $scoopdir 'apps\Self\1.0'
        $appDir = Join-Path $scoopdir 'apps\Other'
        $current = Join-Path $appDir 'current'
        $version = Join-Path $appDir '1.0'
        $shared = Join-Path $root 'shared'
        $abgox_abyss = @{ path = @{ LinkFile = 'file.json'; LinkDirectory = 'directory.json' } }
        New-Item -ItemType Directory -Path $dir, $current, $version -Force | Out-Null
        '{}' | Set-Content -LiteralPath "$version\install.json"
        foreach ($path in @($current, $version)) {
            @{ LinkPaths = @($shared) } | ConvertTo-Json | Set-Content -LiteralPath "$path\directory.json"
        }
        function get_config($name, $default) { return $noJunctionConfig }
        foreach ($noJunctionConfig in @($null, '', $false, $true)) {
            $expected = if ($noJunctionConfig) { $version } else { $current }
            if ((A-Get-AppCurrentDir $appDir) -ne $expected) { throw 'Wrong active app directory' }
            if (!(A-Test-LinkInUse $shared)) { throw 'Shared link ownership was lost' }
        }
    }
    Write-Host 'Native utility smoke test passed.'
} finally {
    if (A-Test-SoftLink $link) { A-Remove-LinkItem $link }
    Remove-Item -LiteralPath $root -Recurse -Force
}


# Regression: restore existing Abyss snapshots without touching persisted data.
$restore = Join-Path $PSScriptRoot '..\bin\scoop-restore.ps1'
$tokens = $null
$parseErrors = $null
$null = [System.Management.Automation.Language.Parser]::ParseFile($restore, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors) { throw ($parseErrors | Out-String) }
$fixture = Join-Path $HOME ('margin-restore-' + [guid]::NewGuid().ToString('N'))
$scoopFixture = Join-Path $fixture 'scoop'
$appDir = Join-Path $scoopFixture 'apps\Fixture.App'
$versionDir = Join-Path $appDir '1.0'
$current = Join-Path $appDir 'current'
$target = Join-Path $scoopFixture 'persist\@abgox.abyss\.config\fixture'
$link = Join-Path $fixture 'profile\fixture'
$conflict = Join-Path $fixture 'profile\conflict'
$missing = Join-Path $fixture 'profile\missing'
$privateTarget = Join-Path $scoopFixture 'persist\Fixture.App\data'
$privateLink = Join-Path $versionDir 'app\data'
$fileLink = Join-Path $fixture 'profile\settings.ini'
$fileTarget = Join-Path $target 'settings.ini'
try {
    New-Item -ItemType Directory -Path $versionDir, $target, $privateTarget -Force | Out-Null
    New-Item -ItemType Junction -Path $current -Target $versionDir | Out-Null
    [IO.File]::WriteAllText("$target\sentinel.txt", 'user-data')
    [IO.File]::WriteAllText("$privateTarget\sentinel.txt", 'private-data')
    @{ version = '1.0'; link = @('$home\.config\fixture') } | ConvertTo-Json | Set-Content "$versionDir\manifest.json" -Encoding UTF8
    @{ bucket = 'abyss'; architecture = '64bit' } | ConvertTo-Json | Set-Content "$versionDir\install.json" -Encoding UTF8
    $snapshot = Join-Path $versionDir 'abgox-abyss-A-New-LinkDirectory.json'
    @{ LinkPaths = @($link, "$current\app\data"); LinkTargets = @($target, $privateTarget) } | ConvertTo-Json | Set-Content $snapshot -Encoding UTF8

    . "$PSScriptRoot\..\util\lib\system.ps1"
    $testFileLink = (A-Test-Admin) -or (A-Test-DeveloperMode)
    if ($testFileLink) {
        [IO.File]::WriteAllText($fileTarget, 'file-data')
        @{ LinkPaths = @($fileLink); LinkTargets = @($fileTarget) } | ConvertTo-Json | Set-Content "$versionDir\abgox-abyss-A-New-LinkFile.json" -Encoding UTF8
    }
    & $restore '*' --root $scoopFixture --dry-run
    if ($LASTEXITCODE -ne 0 -or (Test-Path $link) -or (Test-Path $privateLink) -or (Test-Path $fileLink)) { throw 'Dry-run modified paths or failed' }
    & $restore 'Fixture.App' --root $scoopFixture
    if ($LASTEXITCODE -ne 0) { throw 'Restore failed' }
    if (!(A-Test-LinkPointsTo $link $target) -or !(A-Test-LinkPointsTo $privateLink $privateTarget)) { throw 'Restore created wrong links' }
    if ((Get-Content "$link\sentinel.txt" -Raw) -ne 'user-data' -or (Get-Content "$privateLink\sentinel.txt" -Raw) -ne 'private-data') { throw 'Persisted data changed' }

    if ($testFileLink -and (!(A-Test-LinkPointsTo $fileLink $fileTarget) -or (Get-Content $fileLink -Raw) -ne 'file-data')) { throw 'File link recovery failed' }
    & $restore '*' --root $scoopFixture
    if ($LASTEXITCODE -ne 0) { throw 'Restore not idempotent' }

    [IO.File]::WriteAllText($conflict, 'do-not-touch')
    @{ LinkPaths = @($conflict, $missing); LinkTargets = @($target, "$privateTarget\absent") } | ConvertTo-Json | Set-Content $snapshot -Encoding UTF8
    & $restore '*' --root $scoopFixture
    if ($LASTEXITCODE -ne 1 -or (Get-Content $conflict -Raw) -ne 'do-not-touch' -or (Test-Path $missing)) { throw 'Conflict/missing-target protection failed' }
    if ((Get-Content "$target\sentinel.txt" -Raw) -ne 'user-data') { throw 'Restore modified persisted data' }
    $global:LASTEXITCODE = 0
    Write-Host 'Restore regression passed.'
} finally {
    foreach ($path in @($fileLink, $link, $privateLink, $current)) {
        if (A-Test-SoftLink $path) { A-Remove-LinkItem $path }
    }
    if (Test-Path $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
}

