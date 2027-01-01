# Shared by the two restore modes. The caller has loaded the versioned Abyss
# helpers, not util/_.ps1, so no install or uninstall hooks run.
function Get-RestoreLinks($State, $Snapshots) {
    foreach ($section in 'directories', 'files') {
        if ($State) {
            $entries = $State.links.$section
            if ($null -ne $entries -and $entries -isnot [array]) { throw "Invalid state: links.$section must be an array" }
            foreach ($entry in $entries) {
                if ($entry.path -isnot [string] -or $entry.target -isnot [string]) { throw "Invalid entry in links.$section" }
                [pscustomobject]@{ Section = $section; Source = $entry.path; Target = $entry.target }
            }
            continue
        }

        $file = if ($section -eq 'files') { 'LinkFile' } else { 'LinkDirectory' }
        $snapshot = $Snapshots | Where-Object Name -eq "abgox-abyss-A-New-$file.json"
        if (!$snapshot) { continue }
        $record = Read-Json $snapshot.FullName
        $sources = @($record.LinkPaths)
        $targets = @($record.LinkTargets)
        if (!$sources.Count -or $sources.Count -ne $targets.Count) { throw "Invalid snapshot: $($snapshot.FullName)" }
        for ($i = 0; $i -lt $sources.Count; $i++) {
            if ($sources[$i] -isnot [string] -or $targets[$i] -isnot [string]) { throw "Invalid snapshot: $($snapshot.FullName)" }
            [pscustomobject]@{ Section = $section; Source = $sources[$i]; Target = $targets[$i] }
        }
    }
}

function Write-NewJson([string]$Path, $Data) {
    Write-Host "$(if ($dryRun) { 'Would create' } else { 'Creating' }) $Path"
    if ($dryRun) { return }
    $parent = Split-Path $Path -Parent
    Ensure-AbyssDirectory $parent
    Assert-PlainAncestors $parent
    # Unlike a normal runtime state update, never replace an existing file.
    $temp = Join-Path $parent ([IO.Path]::GetRandomFileName())
    $stream = [IO.File]::Open($temp, 'CreateNew', 'Write', 'None')
    try {
        try {
            $bytes = [Text.Encoding]::UTF8.GetBytes(($Data | ConvertTo-Json -Depth 8))
            $stream.Write($bytes, 0, $bytes.Length)
        } finally { $stream.Dispose() }
        [IO.File]::Move($temp, $Path)
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Add-LegacyLinkState($Records, $Declared, $StatePath, $PrivateRoot, $App, $HasState) {
    $saved = @{ files = @(); directories = @() }
    $targets = @()
    $seen = @{}
    $verified = @()
    foreach ($record in ($Records | Sort-Object { $_.Source.Length })) {
        $source = $record.Source
        $target = $record.Target
        if ($seen.ContainsKey($source) -or $source -notin $Declared) { throw "Duplicate or undeclared v1 link: $source" }
        $seen[$source] = $true
        $isDir = $record.Section -eq 'directories'
        $kind = if ($isDir) { 'Junction' } else { 'SymbolicLink' }
        $type = if ($isDir) { 'Container' } else { 'Leaf' }
        Assert-PlainAncestors $target
        if (!(Test-Path -LiteralPath $target -PathType $type)) { throw "Missing or invalid $type target: $target" }

        $actual = Resolve-AbyssPathViaLinks -Path $source -Links $verified
        if ($actual -ne $target) {
            if ($actual -ne $source) { throw "Nested link conflicts with parent: $source" }
            Assert-PlainAncestors (Split-Path $actual -Parent)
            $item = Get-Item -LiteralPath $actual -Force -ErrorAction Stop
            if (!$item -or $item.LinkType -ne $kind -or !(Test-AbyssLinkPointsTo $actual $target)) {
                throw "Missing or mismatched $kind left untouched: $source"
            }
            if ($isDir) { $verified += @{ Path = $actual; Target = $target } }
        }
        $saved[$record.Section] += @{ path = $source; target = $target }
        if (Test-AbyssPathPrefix $target $sharedRoot) {
            $relative = $target.Substring($sharedRoot.Length + 1)
            $targets += @{ path = $source; resolved = $source; target = $relative }
        }
    }
    foreach ($source in $Declared) {
        if (!$seen.ContainsKey($source)) { throw "Incomplete v1 snapshot for $source" }
    }
    # Publish the index first so interrupted runs can safely resume. Preserve
    # historical entries, accepting an existing index only if it covers this app.
    if ($targets.Count) {
        $index = Get-AbyssLinkMetadataPath -PersistDir $PrivateRoot -App $App
        Assert-PlainAncestors $index
        if (Test-Path -LiteralPath $index) {
            $old = Read-Json $index
            foreach ($entry in $targets) {
                $found = @($old.targets | Where-Object target -eq $entry.target)
                if ($old.app -ne $App -or $found.Count -ne 1 -or $found[0].resolved -ne $entry.resolved) {
                    throw "Conflicting target index left untouched: $index"
                }
            }
        } else {
            Write-NewJson $index @{ app = $App; targets = $targets }
        }
    }
    # Keep legacy uninstall dispatch until Scoop installs a v2 manifest.
    if ($HasState) { Write-Host "Keeping existing v1 state for $App" }
    else { Write-NewJson $StatePath @{ version = 1; links = $saved } }
}
