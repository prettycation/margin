#Requires -Version 7.0
# Use the recovered original Abyss action with the bucket's native checkver and schema.
# This adapter runs only on the disposable CI runner, not on user installations.
$ErrorActionPreference = 'Stop'
$revision = 'a2ff03fa616d0d534b3af1be1081927fa5ebb0c1'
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
# checkurls only opens the response; it does not read and hash the package.
# Keep inconclusive download reports open and request the actual Scoop error.
$issueModule = Join-Path $actionRoot 'src\Action\Issue.psm1'
$issueSource = Get-Content -LiteralPath $issueModule -Raw
$downloadPattern = '(?ms)^function Test-Downloading \{.*?(?=^function Initialize-Issue \{)'
$downloadMatches = [regex]::Matches($issueSource, $downloadPattern)
if ($downloadMatches.Count -ne 1) { throw 'Recovered download issue handler changed; review the adapter' }
$downloadHandler = @'
function Test-Downloading {
    param (
        [Parameter(Mandatory = $true)]
        [String] $Manifest,
        [Int] $IssueID
    )

    $gci, $man = Get-Manifest $Manifest
    try {
        $outputH = @(& (Join-Path $BINARIES_FOLDER 'checkurls.ps1') -App $gci.BaseName -Dir $MANIFESTS_LOCATION *>&1)
    } catch {
        $outputH = @("URL check failed: $($_.Exception.Message)")
    }
    Write-LogInfo 'URL check output' $outputH
    $broken_urls = $outputH -match '^\s*>' -replace '^\s*>', '-'

    if ($broken_urls) {
        Write-LogInfo 'Broken URLs' $broken_urls
        Add-Comment -ID $IssueID -AppendLogLink -Message (@(
            'The runner could not access these URLs:',
            ''
        ) + $broken_urls)
        Add-Label -ID $IssueID -Label 'manifest-fix-needed', 'verified', 'help wanted'
        return
    }

    Add-Comment -ID $IssueID -AppendLogLink -Message @(
        'The URL probe did not report a broken URL. This is not a complete file download or hash verification.',
        '',
        'Please paste the exact Scoop command and complete error output (including HTTP status or aria2 error, if available), your architecture, and whether you use a proxy or aria2. Redact credentials and tokens.',
        '',
        'If aria2 is enabled, you can retry with it disabled using "scoop config aria2-enabled false", then restore your previous setting.',
        '',
        'This issue remains open for further investigation.'
    )
}

'@
$issueSource = $issueSource.Remove($downloadMatches[0].Index, $downloadMatches[0].Length).Insert($downloadMatches[0].Index, $downloadHandler + [Environment]::NewLine)
[IO.File]::WriteAllText($issueModule, $issueSource, [Text.UTF8Encoding]::new($false))
$schema = Join-Path $env:GITHUB_WORKSPACE 'schema\scoop-manifest.en-US.json'
if (!(Test-Path -LiteralPath $schema -PathType Leaf)) { throw "Missing Abyss schema: $schema" }
Write-Host "Using Abyss-compatible manifest schema: $schema"
# The recovered action installs official Scoop by default. Keep only the
# bucket-specific checkver hook for scheduled updates.
if ($env:GITHUB_EVENT_NAME -in @('schedule', 'workflow_dispatch', 'repository_dispatch')) {
    $entry = Join-Path $actionRoot 'action.ps1'
    $entrySource = Get-Content -LiteralPath $entry -Raw
    $hook = @'
Install-Scoop
& "$env:GITHUB_WORKSPACE\script\use-bucket-checkver.ps1" -ScoopHome $env:SCOOP_HOME
'@
    $installMatch = [regex]::Matches($entrySource, '(?m)^Install-Scoop\r?$')
    if ($installMatch.Count -ne 1) { throw 'Recovered action setup changed' }
    [IO.File]::WriteAllText($entry, $entrySource.Replace($installMatch[0].Value, $hook), [Text.UTF8Encoding]::new($false))
}
$env:GITHUB_ACTION_PATH = $actionRoot
& (Join-Path $actionRoot 'action.ps1')
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
