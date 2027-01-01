#Requires -Version 7.7
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Source,
    [switch]$Update,
    [ValidatePattern('^[0-9a-f]{40}$')][string]$Revision
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$source = (Resolve-Path $Source).Path
$lock = "$PSScriptRoot/revision"
$base = (Get-Content -LiteralPath $lock -Raw).Trim()
if ($base -cnotmatch '^[a-f0-9]{40}$') { throw 'Invalid Abyss revision' }
if ($Revision -and !$Update) { throw 'Use -Update to import a new revision.' }
$paths = @(
    'util', 'schema', 'design', 'script/check/check-bucket.ps1', 'script/check/check-manifest.ps1', 'script/check/check-schema.ps1',
    'script/update', 'script/tools', 'script/manifest', 'script/checkver.ps1',
    'bin/auto-pr.ps1', 'bin/checkhashes.ps1', 'bin/checkurls.ps1', 'bin/formatjson.ps1',
    'bin/missing-checkver.ps1', '.vscode/scoop-manifest.code-snippets'
)
$license = 'scripts/abyss/LICENSE'
$encoding = [Text.UTF8Encoding]::new($false, $true)

function Read-Text([string]$File) {
    # Preserve any BOM, which matters to Windows PowerShell 5.1.
    $encoding.GetString([IO.File]::ReadAllBytes($File)).Replace("`r`n", "`n")
}

function Export-Abyss([string]$Commit, [string]$Dest) {
    $files = @()
    foreach ($row in git -C $Source ls-tree -r $Commit -- @paths LICENSE) {
        if ($row -cnotmatch '^100644 blob [a-f0-9]{40}\t([A-Za-z0-9._/-]+)$') {
            throw "Review unexpected upstream file or mode: $row"
        }
        $path = $Matches[1]
        if ($path -match '(^|/)\.{1,2}(/|$)|/\.git|/\.gitattributes|/\.gitignore' -or
            ($path -like 'design/*' -and $path -cnotlike '*.md') -or
            $path -notmatch '(^LICENSE$|\.(ps1|cs|json|code-snippets|md)$)') {
            throw "Review unexpected upstream path: $path"
        }
        $files += $path
    }
    if (($files | Sort-Object -Unique).Count -ne $files.Count) { throw 'Duplicate upstream paths on Windows' }
    git -C $Source archive --format=zip "--output=$Dest.zip" $Commit -- @paths LICENSE
    [IO.Compression.ZipFile]::ExtractToDirectory("$Dest.zip", $Dest)
    foreach ($file in $files) {
        $path = Join-Path $Dest $file
        [IO.File]::WriteAllText($path, (Read-Text $path), $encoding)
    }
    [void][IO.Directory]::CreateDirectory("$Dest/scripts/abyss")
    Move-Item -LiteralPath "$Dest/LICENSE" -Destination "$Dest/$license"
    & "$PSScriptRoot/adapt.ps1" -Root $Dest
    git -C $Dest -c core.autocrlf=false apply --whitespace=nowarn "$PSScriptRoot/compat.patch"
    pwsh -NoProfile -File "$Dest/schema/build.ps1" | Out-Host
    return @($files | Where-Object { $_ -cne 'LICENSE' }) + $license
}

$temp = [IO.Directory]::CreateTempSubdirectory('margin-sync-').FullName
try {
    $managed = @($paths) + $license
    $dirty = git -C $root status --porcelain --untracked-files=all -- @managed scripts/abyss/revision
    if ($dirty) { throw "Commit or stash edits to managed files first: $dirty" }
    $current = @(Export-Abyss $base "$temp/base")
    $tracked = @(git -C $root ls-files -- @managed)
    if (Compare-Object $tracked $current -CaseSensitive) { throw 'Managed file list drifted from pinned Abyss.' }
    foreach ($file in $current) {
        if (![string]::Equals((Read-Text "$root/$file"), (Read-Text "$temp/base/$file"), [StringComparison]::Ordinal)) {
            throw "Local drift in $file. Update the adaptation or compatibility patch first."
        }
    }
    Write-Host "Verified $($current.Count) files at $base."
    if (!$Update) { return }
    if (!$Revision) { $Revision = git -C $Source rev-parse HEAD }
    if ($Revision -ceq $base) { return }
    git -C $Source merge-base --is-ancestor $base $Revision
    if (!(git -C $Source diff --name-only $base $Revision -- @paths LICENSE)) {
        Write-Host 'No managed upstream files changed.'
        return
    }
    $next = @(Export-Abyss $Revision "$temp/next")
    foreach ($file in $next) {
        if ($file -cnotin $current -and (Test-Path -LiteralPath "$root/$file")) {
            throw "Refusing to replace untracked path: $file"
        }
    }
    foreach ($file in $next) {
        $body = Read-Text "$temp/next/$file"
        if ($file -cin $current -and $body.Equals((Read-Text "$root/$file"), [StringComparison]::Ordinal)) { continue }
        if ($file -ne 'script/update/tests/run-tests.ps1') { $body = $body.Replace("`n", "`r`n") }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName("$root/$file"))
        [IO.File]::WriteAllText("$root/$file", $body, $encoding)
    }
    foreach ($file in $current) {
        if ($file -cnotin $next) { Remove-Item -LiteralPath "$root/$file" }
    }
    [IO.File]::WriteAllText($lock, "$Revision`r`n", $encoding)
    Write-Host "Updated $base -> $Revision. Review the diff before committing."
}
finally {
    Remove-Item -LiteralPath $temp -Recurse -Force
}
