function Test-AbyssPath {
    param([string]$Path)
    if (!$Path) { return $false }
    return ([System.IO.File]::Exists($Path) -or [System.IO.Directory]::Exists($Path))
}

function Test-AbyssPathPrefix {
    param(
        [string]$Path,
        [string]$Prefix
    )
    if (!$Path -or !$Prefix) { return $false }
    $p = $Path.TrimEnd('\', '/')
    $pre = $Prefix.TrimEnd('\', '/')
    if ([string]::Equals($p, $pre, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    return $p.StartsWith($pre + '\', [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-AbyssSoftLink {
    param([string]$Path)
    if (!$Path) { return $false }
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        return ($item.LinkType -in @('SymbolicLink', 'Junction'))
    }
    catch {
        return $false
    }
}

function Get-AbyssItemInfo {
    param([string]$Path)
    if (!$Path) { return $null }
    try {
        return (Get-Item -LiteralPath $Path -Force -ErrorAction Stop)
    }
    catch {
        return $null
    }
}

function Get-AbyssLinkTargetPath {
    param([string]$Path)
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($item.LinkType -notin @('SymbolicLink', 'Junction')) { return $null }
        $target = @($item.Target)[0]
        if (!$target) { return $null }
        if ([System.IO.Path]::IsPathRooted($target)) { return [string]$target }
        $parent = [System.IO.Path]::GetDirectoryName($item.FullName)
        return "$parent\$target"
    }
    catch {
        return $null
    }
}

function Test-AbyssLinkPointsTo {
    param(
        [string]$Path,
        [string]$Target
    )
    $resolved = Get-AbyssLinkTargetPath -Path $Path
    if (!$resolved -or !$Target) { return $false }
    try {
        $a = [System.IO.Path]::GetFullPath($resolved).TrimEnd('\', '/')
        $b = [System.IO.Path]::GetFullPath($Target).TrimEnd('\', '/')
        return [string]::Equals($a, $b, [System.StringComparison]::OrdinalIgnoreCase)
    }
    catch {
        return $false
    }
}

function Ensure-AbyssDirectory {
    param([string]$Path)
    if (!$Path) { return }
    if ([System.IO.Directory]::Exists($Path)) { return }
    [void][System.IO.Directory]::CreateDirectory($Path)
}

function Write-AbyssCopyingPath {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Destination
    )
    $messageName = if ([System.IO.Directory]::Exists($Path)) { 'path.copying.directory' } else { 'path.copying.file' }
    Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name $messageName -Arguments @{ path = $Path; destination = $Destination })
}

function Write-AbyssRemovingPath {
    param([Parameter(Mandatory = $true)][string]$Path)
    $messageName = if ([System.IO.Directory]::Exists($Path)) { 'path.removing.directory' } else { 'path.removing.file' }
    Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name $messageName -Arguments @{ path = $Path })
}

function Clear-AbyssReadOnly {
    param([string]$Path)
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        $item.Attributes = [System.IO.FileAttributes]($item.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly))
    }
    catch { }
}

function Remove-AbyssLinkItem {
    param([string]$Path)
    if (!(Test-AbyssSoftLink -Path $Path)) { return }
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($item.PSIsContainer) {
            Clear-AbyssReadOnly -Path $Path
            [System.IO.Directory]::Delete($Path, $false)
        }
        else {
            Clear-AbyssReadOnly -Path $Path
            [System.IO.File]::Delete($Path)
        }
    }
    catch {
        Microsoft.PowerShell.Utility\Write-Warning (Get-AbyssMessage -Name 'link.unlinkFailed' -Arguments @{ path = $Path; error = $_.Exception.Message })
    }
}

function Remove-AbyssTree {
    param([string]$Path)
    if (!$Path) { return }
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    }
    catch {
        return
    }

    if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
        if ($item.PSIsContainer) {
            Clear-AbyssReadOnly -Path $item.FullName
            [System.IO.Directory]::Delete($item.FullName, $false)
        }
        else {
            Clear-AbyssReadOnly -Path $item.FullName
            [System.IO.File]::Delete($item.FullName)
        }
        return
    }

    if ($item.PSIsContainer) {
        $dir = [System.IO.DirectoryInfo]::new($item.FullName)
        $subDirs = @()
        $files = @()
        try { $subDirs = @($dir.EnumerateDirectories()) } catch { }
        try { $files = @($dir.EnumerateFiles()) } catch { }
        foreach ($sub in $subDirs) { Remove-AbyssTree -Path $sub.FullName }
        foreach ($file in $files) {
            try {
                Clear-AbyssReadOnly -Path $file.FullName
                $file.Attributes = [System.IO.FileAttributes]($file.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly))
                [System.IO.File]::Delete($file.FullName)
            }
            catch { }
        }
        try {
            Clear-AbyssReadOnly -Path $item.FullName
            [System.IO.Directory]::Delete($item.FullName, $false)
        }
        catch { }
    }
    else {
        try {
            Clear-AbyssReadOnly -Path $item.FullName
            [System.IO.File]::Delete($item.FullName)
        }
        catch { }
    }
}

function Remove-AbyssToRecycleBin {
    param([string]$Path)
    if (!$Path) { return }
    if (!(Test-AbyssPath -Path $Path) -and $null -eq (Get-AbyssItemInfo -Path $Path)) { return }

    if (Test-AbyssSoftLink -Path $Path) {
        Remove-AbyssLinkItem -Path $Path
        return
    }

    try {
        Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction Stop
        if ([System.IO.Directory]::Exists($Path)) {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory(
                $Path,
                [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
            )
        }
        else {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile(
                $Path,
                [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
            )
        }
        if (!$Path -or (!(Test-AbyssPath -Path $Path) -and $null -eq (Get-AbyssItemInfo -Path $Path))) { return }
    }
    catch { }

    Remove-AbyssTree -Path $Path
}

function Get-AbyssDirectoryIsEmpty {
    param([string]$Path)
    if (!$Path -or ![System.IO.Directory]::Exists($Path)) { return $false }
    try {
        return ([System.IO.Directory]::GetFileSystemEntries($Path).Length -eq 0)
    }
    catch {
        return $false
    }
}

function Copy-AbyssLinkItem {
    param(
        [string]$Path,
        [string]$Destination
    )
    $item = Get-AbyssItemInfo -Path $Path
    if (!$item -or $item.LinkType -notin @('SymbolicLink', 'Junction')) { return $false }
    $target = Get-AbyssLinkTargetPath -Path $Path
    if (!$target) { return $false }
    try {
        Ensure-AbyssDirectory ([System.IO.Path]::GetDirectoryName($Destination))
        $destinationItem = Get-AbyssItemInfo -Path $Destination
        if ($destinationItem) {
            if ($destinationItem.LinkType -in @('SymbolicLink', 'Junction')) { Remove-AbyssLinkItem -Path $Destination }
            else { Remove-AbyssToRecycleBin -Path $Destination }
        }
        New-Item -ItemType $item.LinkType -Path $Destination -Target $target -Force -ErrorAction Stop | Out-Null
        return $true
    }
    catch {
        return $false
    }
}

function Copy-AbyssItemInternal {
    param(
        [string]$Path,
        [string]$Destination
    )
    if ([System.IO.File]::Exists($Path)) {
        Ensure-AbyssDirectory ([System.IO.Path]::GetDirectoryName($Destination))
        [System.IO.File]::Copy($Path, $Destination, $true)
        return
    }
    if ([System.IO.Directory]::Exists($Path)) {
        Ensure-AbyssDirectory $Destination
        $srcDir = [System.IO.DirectoryInfo]::new($Path)
        foreach ($file in $srcDir.EnumerateFiles()) {
            if (Test-AbyssSoftLink -Path $file.FullName) {
                # Preserve nested links instead of following them into external data.
                [void](Copy-AbyssLinkItem -Path $file.FullName -Destination ([System.IO.Path]::Combine($Destination, $file.Name)))
                continue
            }
            [System.IO.File]::Copy($file.FullName, [System.IO.Path]::Combine($Destination, $file.Name), $true)
        }
        foreach ($sub in $srcDir.EnumerateDirectories()) {
            if (Test-AbyssSoftLink -Path $sub.FullName) {
                # Preserve nested links instead of following them into external data.
                [void](Copy-AbyssLinkItem -Path $sub.FullName -Destination ([System.IO.Path]::Combine($Destination, $sub.Name)))
                continue
            }
            Copy-AbyssItemInternal -Path $sub.FullName -Destination ([System.IO.Path]::Combine($Destination, $sub.Name))
        }
    }
}

function Copy-AbyssItem {
    param(
        [string]$Path,
        [string]$Destination
    )
    if (!$Path -or !$Destination) { return }
    $sourceItem = Get-AbyssItemInfo -Path $Path
    if (!$sourceItem) { return }

    if (Test-AbyssSoftLink -Path $Path) {
        $sourceLinkTarget = Get-AbyssLinkTargetPath -Path $Path
        if (!$sourceLinkTarget -or !(Test-AbyssPath -Path $sourceLinkTarget)) {
            throw (Get-AbyssMessage -Name 'copy.sourceDangling' -Arguments @{ path = $Path })
        }
    }
    if ((Test-AbyssLinkPointsTo -Path $Path -Target $Destination) -or (Test-AbyssLinkPointsTo -Path $Destination -Target $Path)) { return }

    $destinationItem = Get-AbyssItemInfo -Path $Destination
    $needCopy = $true
    if ($destinationItem) {
        if ($sourceItem.PSIsContainer -eq $destinationItem.PSIsContainer) {
            $needCopy = $destinationItem.PSIsContainer -and (Get-AbyssDirectoryIsEmpty -Path $Destination)
        }
        else {
            Remove-AbyssToRecycleBin -Path $Destination
        }
    }
    if (!$needCopy) { return }

    try {
        Copy-AbyssItemInternal -Path $Path -Destination $Destination
        Write-AbyssCopyingPath -Path $Path -Destination $Destination
    }
    catch {
        Remove-AbyssTree -Path $Destination
        throw
    }
}

function Copy-AbyssDirectoryNewer {
    param(
        [string]$Source,
        [string]$Destination
    )
    if (![System.IO.Directory]::Exists($Source)) { return }
    Ensure-AbyssDirectory $Destination
    $srcDir = [System.IO.DirectoryInfo]::new($Source)
    foreach ($sub in $srcDir.EnumerateDirectories()) {
        $destSub = [System.IO.Path]::Combine($Destination, $sub.Name)
        if (Test-AbyssSoftLink -Path $sub.FullName) {
            if ($null -eq (Get-AbyssItemInfo -Path $destSub)) {
                [void](Copy-AbyssLinkItem -Path $sub.FullName -Destination $destSub)
            }
            continue
        }
        $destSubInfo = Get-AbyssItemInfo -Path $destSub
        if ($destSubInfo -and !$destSubInfo.PSIsContainer) {
            Remove-AbyssToRecycleBin -Path $destSub
        }
        Copy-AbyssDirectoryNewer -Source $sub.FullName -Destination $destSub
    }
    foreach ($file in $srcDir.EnumerateFiles()) {
        $destFile = [System.IO.Path]::Combine($Destination, $file.Name)
        if (Test-AbyssSoftLink -Path $file.FullName) {
            if ($null -eq (Get-AbyssItemInfo -Path $destFile)) {
                [void](Copy-AbyssLinkItem -Path $file.FullName -Destination $destFile)
            }
            continue
        }
        $destFileInfo = Get-AbyssItemInfo -Path $destFile
        if ($destFileInfo -and $destFileInfo.PSIsContainer) {
            Remove-AbyssToRecycleBin -Path $destFile
            $destFileInfo = $null
        }
        if (!$destFileInfo -or $file.LastWriteTimeUtc -gt $destFileInfo.LastWriteTimeUtc) {
            Ensure-AbyssDirectory ([System.IO.Path]::GetDirectoryName($destFile))
            [System.IO.File]::Copy($file.FullName, $destFile, $true)
        }
    }
}

function Move-AbyssDirectoryMerge {
    param(
        [string]$Source,
        [string]$Destination
    )
    Ensure-AbyssDirectory $Destination
    $srcDir = [System.IO.DirectoryInfo]::new($Source)
    foreach ($sub in $srcDir.EnumerateDirectories()) {
        $destSub = [System.IO.Path]::Combine($Destination, $sub.Name)
        if (Test-AbyssSoftLink -Path $sub.FullName) {
            if ($null -eq (Get-AbyssItemInfo -Path $destSub)) {
                Move-Item -LiteralPath $sub.FullName -Destination $destSub -Force -ErrorAction Stop
            }
            else {
                Remove-AbyssLinkItem -Path $sub.FullName
            }
            continue
        }
        $destSubInfo = Get-AbyssItemInfo -Path $destSub
        if ($null -eq $destSubInfo) {
            Move-Item -LiteralPath $sub.FullName -Destination $destSub -Force -ErrorAction Stop
        }
        elseif ($destSubInfo.PSIsContainer) {
            Move-AbyssDirectoryMerge -Source $sub.FullName -Destination $destSub
        }
        else {
            throw (Get-AbyssMessage -Name 'move.destinationConflict' -Arguments @{ path = $sub.FullName; destination = $destSub })
        }
    }
    foreach ($file in $srcDir.EnumerateFiles()) {
        $destFile = [System.IO.Path]::Combine($Destination, $file.Name)
        if (Test-AbyssSoftLink -Path $file.FullName) {
            if ($null -eq (Get-AbyssItemInfo -Path $destFile)) {
                Move-Item -LiteralPath $file.FullName -Destination $destFile -Force -ErrorAction Stop
            }
            else {
                Remove-AbyssLinkItem -Path $file.FullName
            }
            continue
        }
        $destFileInfo = Get-AbyssItemInfo -Path $destFile
        if ($null -eq $destFileInfo) {
            Move-Item -LiteralPath $file.FullName -Destination $destFile -Force -ErrorAction Stop
        }
        elseif ($destFileInfo.PSIsContainer) {
            throw (Get-AbyssMessage -Name 'move.destinationConflict' -Arguments @{ path = $file.FullName; destination = $destFile })
        }
        elseif ($file.LastWriteTimeUtc -gt $destFileInfo.LastWriteTimeUtc) {
            Move-Item -LiteralPath $file.FullName -Destination $destFile -Force -ErrorAction Stop
        }
        else {
            Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
        }
    }
    if (Get-AbyssDirectoryIsEmpty -Path $Source) {
        Remove-AbyssTree -Path $Source
    }
}

function Move-AbyssItem {
    param(
        [string]$Path,
        [string]$Destination
    )
    if (!$Path -or !$Destination) { return }
    $sourceItem = Get-AbyssItemInfo -Path $Path
    if (!$sourceItem) { return }
    try {
        if ([string]::Equals(
                [System.IO.Path]::GetFullPath($Path).TrimEnd('\', '/'),
                [System.IO.Path]::GetFullPath($Destination).TrimEnd('\', '/'),
                [System.StringComparison]::OrdinalIgnoreCase)) {
            return
        }
    }
    catch { return }

    $sourceIsLink = Test-AbyssSoftLink -Path $Path
    if ($sourceIsLink -and (Test-AbyssLinkPointsTo -Path $Path -Target $Destination)) { return }
    $destinationItem = Get-AbyssItemInfo -Path $Destination

    $moveMessageName = if ($sourceItem.PSIsContainer) { 'path.moving.directory' } else { 'path.moving.file' }
    Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name $moveMessageName -Arguments @{ path = $Path; destination = $Destination })

    if ($null -eq $destinationItem) {
        Ensure-AbyssDirectory ([System.IO.Path]::GetDirectoryName($Destination))
        if ($sourceIsLink) {
            if (!(Copy-AbyssLinkItem -Path $Path -Destination $Destination)) {
                Move-Item -LiteralPath $Path -Destination $Destination -Force -ErrorAction Stop
                return
            }
            Remove-AbyssLinkItem -Path $Path
            return
        }
        Move-Item -LiteralPath $Path -Destination $Destination -Force -ErrorAction Stop
        return
    }

    if ($sourceIsLink) {
        if (!$sourceItem.PSIsContainer) {
            Remove-AbyssLinkItem -Path $Path
            return
        }
        $sourceLinkTarget = Get-AbyssLinkTargetPath -Path $Path
        if ($sourceLinkTarget -and [System.IO.Directory]::Exists($sourceLinkTarget) -and [System.IO.Directory]::Exists($Destination)) {
            Copy-AbyssDirectoryNewer -Source $sourceLinkTarget -Destination $Destination
        }
        Remove-AbyssLinkItem -Path $Path
        return
    }

    if (!$sourceItem.PSIsContainer -and !$destinationItem.PSIsContainer) {
        if ($sourceItem.LastWriteTimeUtc -gt $destinationItem.LastWriteTimeUtc) {
            Move-Item -LiteralPath $Path -Destination $Destination -Force -ErrorAction Stop
        }
        else {
            Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
        }
        return
    }

    if ($sourceItem.PSIsContainer -and $destinationItem.PSIsContainer) {
        Move-AbyssDirectoryMerge -Source $Path -Destination $Destination
        if (Get-AbyssDirectoryIsEmpty -Path $Path) { Remove-AbyssTree -Path $Path }
        return
    }

    throw (Get-AbyssMessage -Name 'move.destinationConflict' -Arguments @{ path = $Path; destination = $Destination })
}

function Remove-AbyssEmptyParentDirectories {
    param(
        [string]$Path,
        [string]$StopAt
    )
    if (!$Path -or !$StopAt) { return }
    $stop = $StopAt.TrimEnd('\', '/')
    $parent = [System.IO.Path]::GetDirectoryName($Path)
    while ($parent) {
        $normalized = $parent.TrimEnd('\', '/')
        if ([string]::Equals($normalized, $stop, [System.StringComparison]::OrdinalIgnoreCase)) { break }
        if (!(Test-AbyssPathPrefix -Path $parent -Prefix $StopAt)) { break }
        if (![System.IO.Directory]::Exists($parent)) {
            $parent = [System.IO.Path]::GetDirectoryName($parent)
            continue
        }
        try {
            $entries = [System.IO.Directory]::GetFileSystemEntries($parent)
            if ($entries.Length -gt 0) { break }
            Write-AbyssRemovingPath -Path $parent
            [System.IO.Directory]::Delete($parent, $false)
        }
        catch {
            break
        }
        $parent = [System.IO.Path]::GetDirectoryName($parent)
    }
}

function New-AbyssLinkItem {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Target,
        [Parameter(Mandatory = $true)]
        [ValidateSet('file', 'directory')]
        [string]$Type
    )

    Ensure-AbyssDirectory ([System.IO.Path]::GetDirectoryName($Path))
    $itemType = if ($Type -eq 'file') { 'SymbolicLink' } else { 'Junction' }
    try {
        New-Item -ItemType $itemType -Path $Path -Target $Target -Force -ErrorAction Stop | Out-Null
    }
    catch {
        $docPath = if ($itemType -eq 'SymbolicLink' -and !(Test-AbyssAdmin) -and !(Test-AbyssDeveloperMode)) { 'tips/admin-or-dev-mode' } else { 'features/data-persistence/link' }
        $messageName = if ($itemType -eq 'SymbolicLink') { 'link.create.symbolicFailed' } else { 'link.create.junctionFailed' }
        throw (Get-AbyssMessage -Name $messageName -Arguments @{ path = $Path; target = $Target; error = $_.Exception.Message } -DocsPath $docPath)
    }

    if (!(Test-AbyssSoftLink -Path $Path)) {
        throw (Get-AbyssMessage -Name 'link.create.failed' -Arguments @{ path = $Path; target = $Target } -DocsPath 'features/data-persistence/link')
    }
    Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'link.creating' -Arguments @{ path = $Path; target = $Target })
}
