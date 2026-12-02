#Requires -Version 7.0
# Use the original upstream PR handler with the bucket's active Abyss schema.
# This adapter runs only on the disposable CI runner, not on user installations.
$ErrorActionPreference = 'Stop'
$revision = '5bceeda181721d9d10a18fdcc3ddca6f33467ae6'
$actionRoot = Join-Path $env:RUNNER_TEMP ('margin-githubactions-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $actionRoot | Out-Null
git -C $actionRoot init --quiet
if ($LASTEXITCODE -ne 0) { throw 'Could not initialize upstream action repository' }
git -C $actionRoot fetch --quiet --depth=1 https://github.com/ScoopInstaller/GithubActions.git $revision
if ($LASTEXITCODE -ne 0) { throw 'Could not fetch pinned upstream action' }
git -C $actionRoot checkout --quiet --detach FETCH_HEAD
if ($LASTEXITCODE -ne 0) { throw 'Could not check out pinned upstream action' }
$actual = (git -C $actionRoot rev-parse HEAD).Trim()
if ($actual -ne $revision) { throw "Unexpected upstream action revision: $actual" }
$variables = Join-Path $actionRoot 'src\Variables.psm1'
$source = Get-Content -LiteralPath $variables -Raw
$old = '$MANIFESTS_SCHEMA = Join-Path $env:SCOOP_HOME ''schema.json'''
$new = '$MANIFESTS_SCHEMA = Join-Path $BUCKET_ROOT ''schema\scoop-manifest.en-US.json'''
if ([regex]::Matches($source, [regex]::Escape($old)).Count -ne 1) {
    throw 'Upstream action schema assignment changed; review the adapter'
}
# Keep all upstream lint, hash, version and autoupdate checks enabled.
[IO.File]::WriteAllText($variables, $source.Replace($old, $new), [Text.UTF8Encoding]::new($false))
# Route PR version checks through the restored bucket entrypoint.
$prModule = Join-Path $actionRoot 'src\Action\PR.psm1'
$prSource = Get-Content -LiteralPath $prModule -Raw
$oldCheckver = '(Join-Path $BINARIES_FOLDER ''checkver.ps1'')'
$newCheckver = '(Join-Path $BUCKET_ROOT ''bin\checkver.ps1'')'
if ([regex]::Matches($prSource, [regex]::Escape($oldCheckver)).Count -ne 1) {
    throw 'Upstream PR checkver invocation changed; review the adapter'
}
[IO.File]::WriteAllText($prModule, $prSource.Replace($oldCheckver, $newCheckver), [Text.UTF8Encoding]::new($false))
$schema = Join-Path $env:GITHUB_WORKSPACE 'schema\scoop-manifest.en-US.json'
if (!(Test-Path -LiteralPath $schema -PathType Leaf)) { throw "Missing Abyss schema: $schema" }
Write-Host "Using Abyss-compatible manifest schema: $schema"
# Use the original upstream auto-pr commit/push pipeline but replace its
# checkver call on the disposable runner with the restored bucket entrypoint.
if ($env:GITHUB_EVENT_NAME -in @('schedule', 'workflow_dispatch', 'repository_dispatch')) {
    $entry = Join-Path $actionRoot 'action.ps1'
    $entrySource = Get-Content -LiteralPath $entry -Raw
    $needle = 'Install-Scoop'
    $hook = @'
Install-Scoop
$autoPrPath = Join-Path $env:SCOOP_HOME 'bin\auto-pr.ps1'
$autoPr = Get-Content -LiteralPath $autoPrPath -Raw
$from = '. "$PSScriptRoot\checkver.ps1"'
$to = '& "$env:GITHUB_WORKSPACE\bin\checkver.ps1"'
if ([regex]::Matches($autoPr, [regex]::Escape($from)).Count -ne 2) {
    throw 'Upstream auto-pr checkver invocation changed; review the adapter'
}
[IO.File]::WriteAllText($autoPrPath, $autoPr.Replace($from, $to), [Text.UTF8Encoding]::new($false))
'@
    if ([regex]::Matches($entrySource, '(?m)^Install-Scoop\r?$').Count -ne 1) { throw 'Upstream action setup changed' }
    [IO.File]::WriteAllText($entry, $entrySource.Replace($needle, $hook), [Text.UTF8Encoding]::new($false))
}
$env:GITHUB_ACTION_PATH = $actionRoot
& (Join-Path $actionRoot 'action.ps1')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
