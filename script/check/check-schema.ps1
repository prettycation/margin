#Requires -Version 7.7

param(
    # The manifests to validate: a manifest file path, an app name (e.g. 'abgox.PSCompletions'), or a directory.
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)]
    [string[]]$Path,

    # Validate all manifests under the bucket directory.
    [switch]$All
)

$ErrorActionPreference = 'Continue'
$root = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetDirectoryName($PSScriptRoot))
$schema_file = [System.IO.Path]::Combine($root, 'schema', 'scoop-manifest.zh-CN.schema.json')
$bucketDir = [System.IO.Path]::Combine($root, 'bucket')

if (![System.IO.File]::Exists($schema_file)) {
    Write-Error "Schema file is not found: $schema_file"
    exit 1
}

function Find-BucketFile {
    param([Parameter(Mandatory = $true)][string]$Pattern)

    foreach ($candidate in [System.IO.Directory]::EnumerateFiles($bucketDir, $Pattern, [System.IO.SearchOption]::AllDirectories)) {
        return $candidate
    }
    return $null
}

function Resolve-Manifests {
    param([string[]]$Inputs)

    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $resolved = [System.Collections.Generic.List[string]]::new()

    foreach ($item in $Inputs) {
        if ([System.IO.Directory]::Exists($item)) {
            foreach ($file in [System.IO.Directory]::GetFiles($item, '*.json', [System.IO.SearchOption]::AllDirectories)) {
                $fullPath = [System.IO.Path]::GetFullPath($file)
                if ($seen.Add($fullPath)) { $resolved.Add($fullPath) }
            }
        }
        elseif ([System.IO.File]::Exists($item)) {
            $fullPath = [System.IO.Path]::GetFullPath($item)
            if ($seen.Add($fullPath)) { $resolved.Add($fullPath) }
        }
        elseif ($item -match '\.json$') {
            # A '.json' name like 'abgox.PSCompletions.json' that does not exist as a direct path
            $matched = Find-BucketFile -Pattern $item
            if ($matched) {
                $fullPath = [System.IO.Path]::GetFullPath($matched)
                if ($seen.Add($fullPath)) { $resolved.Add($fullPath) }
            }
            else {
                Write-Warning "Not found: $item"
            }
        }
        else {
            # An app name like 'abgox.PSCompletions'
            $matched = Find-BucketFile -Pattern "$item.json"
            if ($matched) {
                $fullPath = [System.IO.Path]::GetFullPath($matched)
                if ($seen.Add($fullPath)) { $resolved.Add($fullPath) }
            }
            else {
                Write-Warning "App not found: $item"
            }
        }
    }

    $result = $resolved.ToArray()
    [Array]::Sort($result, [System.StringComparer]::OrdinalIgnoreCase)
    return $result
}

function Get-ChangedManifests {
    # Detect recently changed + uncommitted manifests
    $guid = [guid]::NewGuid()
    $seen = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $result = [System.Collections.Generic.List[string]]::new()

    $add = {
        param([string]$Line)
        if ([string]::IsNullOrWhiteSpace($Line) -or $Line -notmatch '\.json$') { return }
        $fullPath = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($root, $Line))
        if ([System.IO.File]::Exists($fullPath) -and $seen.Add($fullPath)) {
            $result.Add($fullPath)
        }
    }

    $logLines = & git -C $root -c core.safecrlf=false log --since="1 day ago" --name-only --pretty=format:"$guid%n" -- 'bucket/'
    foreach ($line in @($logLines)) {
        if ($line -eq $guid) { continue }
        & $add $line
    }
    foreach ($line in @(& git -C $root -c core.safecrlf=false diff --name-only HEAD -- 'bucket/')) {
        & $add $line
    }
    foreach ($line in @(& git -C $root -c core.safecrlf=false ls-files --others --exclude-standard -- 'bucket/')) {
        & $add $line
    }

    $paths = $result.ToArray()
    [Array]::Sort($paths, [System.StringComparer]::OrdinalIgnoreCase)
    return $paths
}

# ===== Resolve targets =====
if ($All) {
    $manifests = [string[]][System.IO.Directory]::GetFiles($bucketDir, '*.json', [System.IO.SearchOption]::AllDirectories)
    [Array]::Sort($manifests, [System.StringComparer]::OrdinalIgnoreCase)
}
elseif ($Path) {
    $manifests = [string[]]@(Resolve-Manifests $Path)
}
else {
    $manifests = [string[]]@(Get-ChangedManifests)
}

if (!$manifests -or $manifests.Count -eq 0) {
    Write-Host 'No manifests to validate.' -ForegroundColor Green
    exit 0
}

Write-Host "Validating $($manifests.Count) manifest(s)..."

# ===== Validate =====
$results = [object[]]::new($manifests.Count)
$workerCount = [Math]::Min([Math]::Max(1, [Environment]::ProcessorCount), 16)

if ($manifests.Count -le 8 -or $workerCount -le 1) {
    $schema = [Json.Schema.JsonSchema]::FromFile($schema_file)
    $schema_options = [Json.Schema.EvaluationOptions]::new()
    for ($i = 0; $i -lt $manifests.Count; $i++) {
        $status = 'pass'
        $message = $null
        try {
            $node = [System.Text.Json.Nodes.JsonNode]::Parse([System.IO.File]::ReadAllText($manifests[$i]))
            if (!$schema.Evaluate($node, $schema_options).IsValid) {
                $status = 'schema'
            }
        }
        catch {
            $status = 'parse'
            $message = $_.Exception.Message
        }
        $results[$i] = [pscustomobject]@{ Index = $i; Status = $status; Message = $message }
    }
}
else {
    $chunks = [System.Collections.Generic.List[object]]::new()
    for ($w = 0; $w -lt $workerCount; $w++) {
        $chunks.Add([System.Collections.Generic.List[int]]::new())
    }
    for ($i = 0; $i -lt $manifests.Count; $i++) {
        $chunks[$i % $workerCount].Add($i)
    }

    $parallelResults = $chunks | ForEach-Object -Parallel {
        $schema = [Json.Schema.JsonSchema]::FromFile($using:schema_file)
        $schema_options = [Json.Schema.EvaluationOptions]::new()
        $paths = $using:manifests
        foreach ($index in $_) {
            $status = 'pass'
            $message = $null
            try {
                $node = [System.Text.Json.Nodes.JsonNode]::Parse([System.IO.File]::ReadAllText($paths[$index]))
                if (!$schema.Evaluate($node, $schema_options).IsValid) {
                    $status = 'schema'
                }
            }
            catch {
                $status = 'parse'
                $message = $_.Exception.Message
            }
            [pscustomobject]@{ Index = $index; Status = $status; Message = $message }
        }
    } -ThrottleLimit $workerCount

    foreach ($resultItem in $parallelResults) {
        $results[$resultItem.Index] = $resultItem
    }
}

$pass = 0
$failedFiles = [System.Collections.Generic.List[string]]::new()

foreach ($resultItem in $results) {
    $manifestPath = $manifests[$resultItem.Index]
    # Use a path relative to the repository root so that it can be recognized by editors such as VS Code
    $relativePath = [System.IO.Path]::GetRelativePath($root, $manifestPath)
    if ($resultItem.Status -eq 'pass') {
        $pass++
        Write-Host "PASS  $relativePath" -ForegroundColor Green
        continue
    }

    Write-Host "FAIL  $relativePath" -ForegroundColor Red
    if ($resultItem.Status -eq 'parse') {
        Write-Host "      Parse failed: $($resultItem.Message)" -ForegroundColor DarkRed
    }
    else {
        Write-Host '      Schema validation failed. Open the manifest in VS Code for details.' -ForegroundColor DarkRed
        $details = @(Test-Json -Path $manifestPath -SchemaFile $schema_file -ErrorAction Continue 2>&1)
        foreach ($detail in $details) {
            if ($detail -isnot [bool]) {
                Write-Host "      $detail" -ForegroundColor DarkRed
            }
        }
    }
    $failedFiles.Add($relativePath)
}

# ===== Summary =====
Write-Host ''
if ($failedFiles.Count -eq 0) {
    Write-Host "All $($pass) manifest(s) passed." -ForegroundColor Green
    exit 0
}

Write-Host ('{0}/{1} manifest(s) failed:' -f $failedFiles.Count, ($pass + $failedFiles.Count)) -ForegroundColor Red
foreach ($failedFile in $failedFiles) {
    Write-Host ('  - {0}' -f $failedFile)
}
exit 1
