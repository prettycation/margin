#Requires -Version 7.0
# Use the recovered original Abyss action with the bucket's native checkver and schema.
# This adapter runs only on the disposable CI runner, not on user installations.
$ErrorActionPreference = 'Stop'
$revision = 'a2ff03fa616d0d534b3af1be1081927fa5ebb0c1'
$coreRevision = 'dc51516e134c4308b8e6d9b26f787e3f3b19dc6c'
$env:SCOOP_REPO = 'https://github.com/prettycation/ScoopInstaller-Scoop'
$env:SCOOP_BRANCH = 'abyss'
$actionRoot = Join-Path $env:RUNNER_TEMP ('margin-githubactions-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $actionRoot | Out-Null
git -C $actionRoot init --quiet
if ($LASTEXITCODE -ne 0) { throw 'Could not initialize recovered action repository' }
git -C $actionRoot fetch --quiet --depth=1 https://github.com/prettycation/ScoopInstaller-GithubActions.git $revision
if ($LASTEXITCODE -ne 0) { throw 'Could not fetch pinned recovered action' }
git -C $actionRoot checkout --quiet --detach FETCH_HEAD
if ($LASTEXITCODE -ne 0) { throw 'Could not check out pinned recovered action' }
$actual = (git -C $actionRoot rev-parse HEAD).Trim()
if ($actual -ne $revision) { throw "Unexpected recovered action revision: $actual" }
$variables = Join-Path $actionRoot 'src\Variables.psm1'
$source = Get-Content -LiteralPath $variables -Raw
$old = '$MANIFESTS_SCHEMA = Join-Path $env:SCOOP_HOME ''schema.json'''
$new = '$MANIFESTS_SCHEMA = Join-Path $BUCKET_ROOT ''schema\scoop-manifest.en-US.json'''
if ([regex]::Matches($source, [regex]::Escape($old)).Count -ne 1) {
    throw 'Recovered action schema assignment changed; review the adapter'
}
# Keep all upstream lint, hash, version and autoupdate checks enabled.
[IO.File]::WriteAllText($variables, $source.Replace($old, $new), [Text.UTF8Encoding]::new($false))
# Route PR version checks through the restored bucket entrypoint.
$prModule = Join-Path $actionRoot 'src\Action\PR.psm1'
$prSource = Get-Content -LiteralPath $prModule -Raw
$oldCheckver = '(Join-Path $BINARIES_FOLDER ''checkver.ps1'')'
$newCheckver = '(Join-Path $BUCKET_ROOT ''bin\checkver.ps1'')'
if ([regex]::Matches($prSource, [regex]::Escape($oldCheckver)).Count -ne 1) {
    throw 'Recovered PR checkver invocation changed; review the adapter'
}
$prSource = $prSource.Replace($oldCheckver, $newCheckver)
# The recovered handler only handles opened; preserve the existing workflow's
# reopened/synchronize checks without changing the original dependency repo.
$oldOpened = "        'opened' {"
$newOpened = '        { $_ -in ''opened'', ''reopened'', ''synchronize'' } {'
if ([regex]::Matches($prSource, [regex]::Escape($oldOpened)).Count -ne 1) {
    throw 'Recovered PR event handler changed; review the adapter'
}
[IO.File]::WriteAllText($prModule, $prSource.Replace($oldOpened, $newOpened), [Text.UTF8Encoding]::new($false))
$schema = Join-Path $env:GITHUB_WORKSPACE 'schema\scoop-manifest.en-US.json'
if (!(Test-Path -LiteralPath $schema -PathType Leaf)) { throw "Missing Abyss schema: $schema" }
Write-Host "Using Abyss-compatible manifest schema: $schema"
# Verify the core revision after the original action installs it. Only the
# scheduled handler needs the bucket checkver hook in auto-pr.
$entry = Join-Path $actionRoot 'action.ps1'
$entrySource = Get-Content -LiteralPath $entry -Raw
$hook = @'
Install-Scoop
$actualCore = (git -C $env:SCOOP_HOME rev-parse HEAD)
if ($LASTEXITCODE -ne 0 -or "$actualCore".Trim() -ne '__CORE_REVISION__') {
    throw "Unexpected recovered Scoop revision: $actualCore"
}
'@
$hook = $hook.Replace('__CORE_REVISION__', $coreRevision)
if ($env:GITHUB_EVENT_NAME -in @('schedule', 'workflow_dispatch', 'repository_dispatch')) {
    $hook += [Environment]::NewLine + @'
$autoPrPath = Join-Path $env:SCOOP_HOME 'bin\auto-pr.ps1'
$autoPr = Get-Content -LiteralPath $autoPrPath -Raw
$from = '. "$PSScriptRoot\checkver.ps1"'
$to = '& "$env:GITHUB_WORKSPACE\bin\checkver.ps1"'
if ([regex]::Matches($autoPr, [regex]::Escape($from)).Count -ne 2) {
    throw 'Recovered auto-pr checkver invocation changed; review the adapter'
}
[IO.File]::WriteAllText($autoPrPath, $autoPr.Replace($from, $to), [Text.UTF8Encoding]::new($false))
'@
}
$installMatch = [regex]::Matches($entrySource, '(?m)^Install-Scoop\r?$')
if ($installMatch.Count -ne 1) { throw 'Recovered action setup changed' }
[IO.File]::WriteAllText($entry, $entrySource.Replace($installMatch[0].Value, $hook), [Text.UTF8Encoding]::new($false))
$env:GITHUB_ACTION_PATH = $actionRoot
& (Join-Path $actionRoot 'action.ps1')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
