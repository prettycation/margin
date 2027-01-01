#Requires -Version 7.7

if (-not $env:GITHUB_ACTIONS) {
    throw 'It is a script for workflow'
}

function Add-GitHubLabel {
    param(
        [ValidateNotNullOrEmpty()]
        [String[]]$Label
    )

    Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/issues/$pr/labels" -Headers $headers -Method Post -Body (@{ labels = $Label } | ConvertTo-Json) -ContentType 'application/json'
}

function Remove-GitHubLabel {
    param(
        [ValidateNotNullOrEmpty()]
        [string[]]$Label
    )

    foreach ($name in $Label) {
        $encoded = [uri]::EscapeDataString($name)
        try {
            Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/issues/$pr/labels/$encoded" -Headers $headers -Method Delete
        }
        catch {
            if ($_.Exception.Response.StatusCode -ne [System.Net.HttpStatusCode]::NotFound) {
                throw
            }
        }
    }
}

$repo = $env:REPO
$pr = $env:PR_NUMBER
$marker = $env:MARKER
$headers = @{
    Authorization = "Bearer $env:GITHUB_TOKEN"
    Accept        = 'application/vnd.github.v3+json'
}

$page = 1
$files = [System.Collections.Generic.List[object]]::new()
$api = "https://api.github.com/repos/$repo/pulls/$pr/files?per_page=100"

while ($true) {
    $res = Invoke-RestMethod -Uri "$api&page=$page" -Headers $headers
    if (-not $res) { break }
    foreach ($fileItem in @($res)) { $files.Add($fileItem) }
    if ($res.Count -lt 100) { break }
    $page++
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
$pr_extra_files = [System.Collections.Generic.List[string]]::new()
$pr_extra_files_removed = [System.Collections.Generic.List[string]]::new()

Write-Host '::group::Manifests'

foreach ($file in $files) {
    if ($file.filename -notmatch '^bucket/(?:.*/)?([^/]+)\.json$') {
        if ($file.filename -like 'extra/*') {
            if ($file.status -eq 'removed') {
                $pr_extra_files_removed.Add($file.filename)
            }
            else {
                $pr_extra_files.Add($file.filename)
            }
        }
        continue
    }
    $has_manifest = $true
    $m = $matches[1]
    if ($m -notmatch '^[\w-][\w.-]*$') {
        $labels.'manifest-name-review-needed' = $true
        $results.Add("|$($file.status)|Invalid manifest name|—|—|—|—|—|—|—|")
        continue
    }
    Write-Host $m

    $part = $m.Split('.', 2)
    $publisher = $part[0]
    $id = $part[1]
    $letter = $publisher.ToLower()[0]

    if ($null -eq $id -or ($publisher -eq $id -and $file.status -eq 'added')) {
        $labels.'manifest-name-review-needed' = $true
    }

    # Read the regular JSON file staged from the exact PR head.
    $c = $null
    $raw_manifest = $null
    if ($file.status -ne 'removed') {
        $raw_manifest = [IO.File]::ReadAllText((Join-Path $repoRoot $file.filename))
    }

    # Schema Validation
    $line_schema = 'N/A'
    if ($null -ne $raw_manifest) {
        $line_schema = ''
        try {
            $c = $raw_manifest | ConvertFrom-Json -ErrorAction Stop
            $manifest_node = [System.Text.Json.Nodes.JsonNode]::Parse($raw_manifest)
            if ($schema.Evaluate($manifest_node, $schema_options).IsValid) {
                $line_schema = '✅'
            }
            else {
                $line_schema = '❌'
                $labels.'schema-validation-failed' = $true
            }
            $checkver_manifest_node = [Abyss.Checkver.Json.JsonParser]::Parse($raw_manifest)
            $canonical_manifest = [Abyss.Checkver.Json.ManifestJson]::Write($checkver_manifest_node, $true)
            if ($canonical_manifest -cne $raw_manifest) {
                $labels.'json-sorting-needed' = $true
            }
        }
        catch {
            $line_schema = '❌'
            $labels.'schema-validation-failed' = $true
        }
    }

    $line = [System.Collections.Generic.List[string]]::new()
    $abyss = if ($c -and $c.abyss) { $c.abyss } else { $null }
    $installMethod = if ($abyss -and $abyss.install) { $abyss.install.method } else { $null }

    # Status
    $line.Add([string]$file.status)

    # Manifest
    if ($c.homepage -is [string] -and $c.homepage -match '^https?://[^\s<>\[\]()|\\]+$') { $line.Add("[$m]($($c.homepage))") } else { $line.Add($m) }

    # Type
    $type = [System.Collections.Generic.List[string]]::new()
    if ($c.psmodule) { $type.Add('psmodule') }
    if ($installMethod -eq 'font') { $type.Add('font') }
    $download_url = $c.architecture.'64bit'.url, $c.architecture.'32bit'.url, $c.architecture.arm64.url, $c.url | Select-Object -First 1
    if ($download_url) {
        foreach ($urlItem in @($download_url)) {
            if ($urlItem -isnot [string]) { continue }
            $extension = $urlItem.Split('/')[-1].Split('.')[-1]
            if ($extension -match '^[\w-]+$') { $type.Add($extension.Replace('msi_', 'msi')) }
        }
        $line.Add($type -join ', ')
    }
    else {
        $line.Add('')
    }

    # WinGet
    $path = "$letter/$($m.Replace('.', '/'))"
    $api = "https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/$path"
    $url = "https://github.com/microsoft/winget-pkgs/blob/master/manifests/$path"
    try {
        $res = Invoke-RestMethod -Uri $api -Headers $headers -ErrorAction stop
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
        $location = [Net.WebUtility]::HtmlEncode($location) -replace '[\r\n]', ' ' -replace '([\[\]|\x60@])', '\$1'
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
        $line.Add("[Yes](https://github.com/prettycation/margin/tree/master/extra/$m)")
    }
    else {
        $hasPrExtra = $false
        foreach ($extraFile in $pr_extra_files) {
            if ($extraFile -like "extra/$m/*") {
                $hasPrExtra = $true
                break
            }
        }
        $line.Add($(if ($hasPrExtra) { 'Yes' } else { 'No' }))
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
                '> Run checkver to refresh the manifest, then commit the changes:',
                '>',
                '> ```powershell',
                '> .\script\checkver.ps1 -App <manifest> -ForceUpdate',
                '> ```'
            ))
    }
    else {
        Write-Host 'Manifest JSON field order is canonical.'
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

[System.IO.File]::WriteAllLines(
    [System.IO.Path]::Combine((Get-Location).Path, 'result.md'),
    $outputLines,
    [System.Text.UTF8Encoding]::new($false))

# Labels
$current = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/pulls/$pr" -Headers $headers
if ($current.state -ne 'open' -or $current.head.sha -ne $env:PR_HEAD_SHA) { return }

$add_labels = [System.Collections.Generic.List[string]]::new()
$rm_labels = [System.Collections.Generic.List[string]]::new()

foreach ($labelKey in $labels.Keys) {
    if ($labels[$labelKey]) {
        $add_labels.Add($labelKey)
    }
    else {
        $rm_labels.Add($labelKey)
    }
}

if ($add_labels.Count -gt 0) { Add-GitHubLabel $add_labels.ToArray() }
if ($rm_labels.Count -gt 0) { Remove-GitHubLabel $rm_labels.ToArray() }
