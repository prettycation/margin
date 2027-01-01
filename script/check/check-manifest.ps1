#Requires -Version 7.7

if (-not $env:GITHUB_ACTIONS) {
    throw 'It is a script for workflow'
}

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$marker = '## Changed manifests'
$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept        = 'application/vnd.github.v3+json'
}

# Compare the checked-out PR merge with its base. No PR API access is needed.
$statuses = @{ A = 'added'; M = 'modified'; R = 'renamed'; D = 'removed'; T = 'changed' }
$files = foreach ($row in git -c core.quotePath=false diff --name-status --find-renames 'HEAD^1' HEAD -- bucket) {
    $fields = $row.Split("`t")
    [pscustomobject]@{ status = $statuses[$fields[0].Substring(0, 1)]; filename = $fields[-1] }
}

$results = [System.Collections.Generic.List[string]]::new()
$labels = @{
    'manifest-name-review-needed'    = $false
    'data-persistence-review-needed' = $false
    'json-sorting-needed'            = $false
    'schema-validation-failed'       = $false
}
$has_manifest = $false

$repoRoot = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetDirectoryName($PSScriptRoot))
. (Join-Path $repoRoot 'script' 'update' 'load.ps1')
$schema_file = [System.IO.Path]::Combine($repoRoot, 'schema', 'scoop-manifest.zh-CN.schema.json')
$schema = [Json.Schema.JsonSchema]::FromFile($schema_file)
$schema_options = [Json.Schema.EvaluationOptions]::new()

$extra_dir = [System.IO.Path]::Combine($repoRoot, 'extra')

Write-Host '::group::Manifests'

foreach ($file in $files) {
    if ($file.filename -notmatch '^bucket/(?:.*/)?([^/]+)\.json$') { continue }
    $has_manifest = $true
    $m = $matches[1]
    if ($m -notmatch '^[\w-][\w.-]*$') {
        $labels.'manifest-name-review-needed' = $true
        $results.Add("|$($file.status)|Invalid manifest name|—|—|—|—|—|—|—|")
        continue
    }
    Write-Host $m
    if ($file.status -eq 'removed') {
        $results.Add("|removed|$m|—|—|—|—|—|—|—|")
        continue
    }

    $part = $m.Split('.', 2)
    $publisher = $part[0]
    $id = $part[1]
    $letter = $publisher.ToLowerInvariant()[0]

    if ($null -eq $id -or ($publisher -eq $id -and $file.status -eq 'added')) {
        $labels.'manifest-name-review-needed' = $true
    }

    $raw_manifest = [IO.File]::ReadAllText((Join-Path $repoRoot $file.filename)).ReplaceLineEndings("`n")
    $line_schema = '❌'
    if ($raw_manifest.Trim()) {
        try {
            $c = $raw_manifest | ConvertFrom-Json -ErrorAction Stop
            $manifest_node = [System.Text.Json.Nodes.JsonNode]::Parse($raw_manifest)
            if ($schema.Evaluate($manifest_node, $schema_options).IsValid) {
                $line_schema = '✅'
            }
            $checkver_manifest_node = [Abyss.Checkver.Json.JsonParser]::Parse($raw_manifest)
            $canonical_manifest = [Abyss.Checkver.Json.ManifestJson]::Write($checkver_manifest_node, $true)
            if ($canonical_manifest -cne $raw_manifest) {
                $labels.'json-sorting-needed' = $true
            }
        }
        catch {
            $line_schema = '❌'
        }
    }
    if ($line_schema -eq '❌') {
        $labels.'schema-validation-failed' = $true
        $results.Add("|$($file.status)|$m|—|—|—|—|—|—|❌|")
        continue
    }

    $line = [System.Collections.Generic.List[string]]::new()
    $abyss = if ($c -and $c.abyss) { $c.abyss } else { $null }
    $installMethod = if ($abyss -and $abyss.install) { $abyss.install.method } else { $null }

    # Status
    $line.Add([string]$file.status)

    # Manifest
    if ($c.homepage -match '^https?://[^\s<>\[\]()|\\]+$') { $line.Add("[$m]($($c.homepage))") } else { $line.Add($m) }

    # Type
    $type = [System.Collections.Generic.List[string]]::new()
    if ($c.psmodule) { $type.Add('psmodule') }
    if ($installMethod -eq 'font') { $type.Add('font') }
    $download_url = $c.architecture.'64bit'.url, $c.architecture.'32bit'.url, $c.architecture.arm64.url, $c.url | Where-Object { $_ } | Select-Object -First 1
    if ($download_url) {
        foreach ($urlItem in @($download_url)) {
            $extension = $urlItem.Split('/')[-1].Split('.')[-1]
            if ($extension -match '^[\w-]+$') { $type.Add($extension.Replace('msi_', 'msi')) }
        }
    }
    $line.Add($type -join ', ')

    # WinGet
    $path = "$letter/$($m.Replace('.', '/'))"
    $api = "https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/$path"
    $url = "https://github.com/microsoft/winget-pkgs/tree/master/manifests/$path"
    try {
        [void](Invoke-RestMethod -Uri $api -Headers $headers -ErrorAction stop -ConnectionTimeoutSeconds 8 -OperationTimeoutSeconds 8)
        $line.Add("[Yes]($url)")
    }
    catch {
        $statusCode = $null
        if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
            $statusCode = [int]$_.Exception.Response.StatusCode
        }
        if ($statusCode -eq 404) {
            if ($file.status -eq 'added') {
                $line[1] = $line[1] + '📝'
                $line.Add("[No]($url)")
                $labels.'manifest-name-review-needed' = $true
            }
            else {
                $line.Add("[No]($url)")
            }
        }
        else {
            Write-Warning "WinGet lookup failed for '$m': $($_.Exception.Message)"
            $line.Add('N/A')
        }
    }

    # Location
    $location = if ($abyss) { $abyss.location } else { $null }
    if ($location) {
        $location = [Net.WebUtility]::HtmlEncode($location) -replace '[\r\n]', ' ' -replace '([\[\]|`])', '\$1'
        $line.Add("[$($location)](https://abyss.abgox.com/docs/tips/location)")
    }
    else {
        $line.Add('')
    }

    # Admin
    $scriptText = (@($c.pre_install) + @($c.pre_uninstall)) -join "`n"
    $admin = 'No'
    if (($abyss -and $abyss.admin -eq $true) -or $scriptText -match '(?<!#.*)A-Require-Admin') {
        $admin = 'Yes'
    }
    $line.Add("[$admin](https://abyss.abgox.com/docs/tips/admin)")

    # Persistence
    $persistence = [System.Collections.Generic.List[string]]::new()
    $linkValue = if ($abyss) { $abyss.link } else { $null }
    if ($linkValue -or $scriptText -match '(?<!#.*)A-New-Link(File|Directory)') {
        $persistence.Add('[link](https://abyss.abgox.com/docs/features/data-persistence/link)')
    }
    if ($c.persist) {
        if ($file.status -eq 'added') {
            $persistence.Add('[persist](https://abyss.abgox.com/docs/features/data-persistence/persist) 📝')
            $labels.'data-persistence-review-needed' = $true
        }
        else {
            $persistence.Add('[persist](https://abyss.abgox.com/docs/features/data-persistence/persist)')
        }
    }
    if ($persistence.Count -gt 0) {
        $line.Add($persistence -join ', ')
    }
    else {
        $line.Add('')
    }

    # Extra
    $extraPath = [System.IO.Path]::Combine($extra_dir, $m)
    if ([System.IO.Directory]::Exists($extraPath) -or [System.IO.File]::Exists($extraPath)) {
        $line.Add("[Yes](https://github.com/$env:GITHUB_REPOSITORY/tree/$env:GITHUB_SHA/extra/$m)")
    }
    else {
        $line.Add('No')
    }

    # Schema
    $line.Add($line_schema)

    $results.Add('|' + ($line -join '|') + '|')
}

Write-Host '::endgroup::'

$guide = @'

<details>

<summary>Guide</summary>

<br />

- **Status**: The status of the manifest in the PR.
- **Manifest**: The manifest name.
- **Type**: The manifest type.
- **WinGet**: Whether the app already exists in the [winget-pkgs](https://github.com/microsoft/winget-pkgs) repository.
- **Location**: The external installation location of the app.
- **Admin**: Whether the app requires admin permission to install or uninstall.
- **Persistence**: The persistence method used for app data.
- **Extra**: Whether extra files or directories exist for persistence in the [extra](https://github.com/prettycation/margin/tree/master/extra) directory.
- **Schema**: Whether the manifest complies with the [JSON Schema](https://github.com/prettycation/margin/blob/master/schema/scoop-manifest.en-US.schema.json).

</details>

'@

$outputLines = [System.Collections.Generic.List[string]]::new()
if ($has_manifest) {
    if ($labels.'json-sorting-needed') {
        $results.AddRange([string[]]@(
                '',
                '> [!WARNING]',
                '>',
                '> Manifest JSON field order does not match the canonical order.',
                '>',
                '> Maintenance normalizes manifests after merge.'
            ))
    }
    else {
        Write-Host 'No manifest ordering changes detected.'
    }

    $outputLines.AddRange([string[]]@(
            $marker,
            $guide,
            '',
            '| Status | Manifest | Type | WinGet | Location | Admin | Persistence | Extra | Schema |',
            '| :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: | :-: |'
        ))
    $outputLines.AddRange($results)
}
else {
    $outputLines.AddRange([string[]]@(
            $marker,
            '',
            'No manifests in PR.'
        ))
}

# Report the upstream review flags without modifying PR labels or comments.
$outputLines.Add('')
foreach ($key in $labels.Keys | Sort-Object) {
    if ($labels[$key]) { $outputLines.Add("- ``$key``") }
}
[IO.File]::AppendAllLines($env:GITHUB_STEP_SUMMARY, $outputLines, [Text.UTF8Encoding]::new($false))
