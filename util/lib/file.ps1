# Adapted from abgox/abyss; see ../LICENSE.
function M-Ensure-Directory {
    param([Parameter(Mandatory)][string]$Path)
    [void][IO.Directory]::CreateDirectory((M-Get-AbsolutePath $Path))
}

function M-New-File {
    param([Parameter(Mandatory)][string]$Path, [string]$Content = '')
    $path = M-Get-AbsolutePath $Path
    M-Ensure-Directory (Split-Path $path -Parent)
    # CreateNew never truncates an existing file.
    if ([IO.File]::Exists($path)) { return }
    $stream = [IO.File]::Open($path, [IO.FileMode]::CreateNew)
    try {
        $bytes = [Text.UTF8Encoding]::new($false).GetBytes($Content)
        $stream.Write($bytes, 0, $bytes.Length)
    } finally { $stream.Dispose() }
}

function M-Get-LinkTarget {
    param([Parameter(Mandatory)][string]$Path)
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if (!$item -or $item.LinkType -notin @('SymbolicLink', 'Junction')) { return }
    $destination = @($item.Target)[0]
    if (!$destination) { return }
    M-Get-AbsolutePath $destination (Split-Path $item.FullName -Parent)
}

function M-Test-LinkPointsTo {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Target)
    $resolved = M-Get-LinkTarget $Path
    if (!$resolved) { return $false }
    $resolved.TrimEnd('\', '/') -ieq (M-Get-AbsolutePath $Target).TrimEnd('\', '/')
}

function M-New-PersistLink {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Target,
        [ValidateSet('Directory', 'File')][string]$Type = 'Directory'
    )
    $path = M-Get-AbsolutePath $Path
    $target = M-Get-AbsolutePath $Target
    if ($path -ieq $target -or (M-Test-PathPrefix $path $target) -or (M-Test-PathPrefix $target $path)) {
        throw 'Link and target must not overlap.'
    }
    if (M-Test-LinkPointsTo $path $target) { return }
    if (Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue) {
        throw "Refusing to replace existing data or a different link: $path"
    }
    if ($Type -eq 'Directory') {
        M-Ensure-Directory $target
        $itemType = 'Junction'
    } else {
        M-New-File $target
        $itemType = 'SymbolicLink'
    }
    M-Ensure-Directory (Split-Path $path -Parent)
    New-Item -ItemType $itemType -Path $path -Target $target -ErrorAction Stop | Out-Null
}

function M-Remove-PersistLink {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Target
    )
    $path = M-Get-AbsolutePath $Path
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if (!$item) { return }
    if (!(M-Test-LinkPointsTo $path $Target)) {
        throw "Refusing to remove unrelated path: $path"
    }
    # Non-recursive .NET deletion removes the reparse point, not its target.
    if ($item.PSIsContainer -or $item.LinkType -eq 'Junction') {
        [IO.Directory]::Delete($path, $false)
    } else {
        [IO.File]::Delete($path)
    }
}
