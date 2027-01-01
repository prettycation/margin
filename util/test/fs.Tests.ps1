$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-fs-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

try {
    Test-Case 'Copy-AbyssItem preserves nested links without following them' {
        $caseRoot = Join-Path $tempRoot 'copy-links'
        $source = Join-Path $caseRoot 'source'
        $destination = Join-Path $caseRoot 'destination'
        $external = Join-Path $caseRoot 'external'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $source 'sub'))
        [void][System.IO.Directory]::CreateDirectory($external)
        [System.IO.File]::WriteAllText((Join-Path $source 'a.txt'), 'a')
        [System.IO.File]::WriteAllText((Join-Path $source 'sub\inner.txt'), 'inner')
        [System.IO.File]::WriteAllText((Join-Path $external 'outside.txt'), 'outside')
        New-Item -ItemType Junction -Path (Join-Path $source 'linked') -Target $external | Out-Null

        Copy-AbyssItem -Path $source -Destination $destination

        Assert-True ([System.IO.File]::Exists((Join-Path $destination 'a.txt'))) 'Regular file should be copied'
        Assert-True ([System.IO.File]::Exists((Join-Path $destination 'sub\inner.txt'))) 'Nested file should be copied'
        Assert-True (Test-AbyssSoftLink -Path (Join-Path $destination 'linked')) 'Nested junction should be preserved as a link'
        Assert-True (Test-AbyssLinkPointsTo -Path (Join-Path $destination 'linked') -Target $external) 'Preserved junction target should match'
    }

    Test-Case 'Copy-AbyssItem keeps existing non-empty destination data' {
        $caseRoot = Join-Path $tempRoot 'copy-skip'
        $source = Join-Path $caseRoot 'source'
        $destination = Join-Path $caseRoot 'destination'
        [void][System.IO.Directory]::CreateDirectory($source)
        [void][System.IO.Directory]::CreateDirectory($destination)
        [System.IO.File]::WriteAllText((Join-Path $source 'file.txt'), 'source')
        [System.IO.File]::WriteAllText((Join-Path $destination 'file.txt'), 'destination')

        Copy-AbyssItem -Path $source -Destination $destination

        Assert-Equal 'destination' ([System.IO.File]::ReadAllText((Join-Path $destination 'file.txt')))
    }

    Test-Case 'Move-AbyssItem merges directories with newer-wins semantics' {
        $caseRoot = Join-Path $tempRoot 'move-merge'
        $source = Join-Path $caseRoot 'source'
        $destination = Join-Path $caseRoot 'destination'
        [void][System.IO.Directory]::CreateDirectory($source)
        [void][System.IO.Directory]::CreateDirectory($destination)

        $sourceNew = Join-Path $source 'new.txt'
        $destNew = Join-Path $destination 'new.txt'
        [System.IO.File]::WriteAllText($sourceNew, 'source-new')
        [System.IO.File]::WriteAllText($destNew, 'destination-new')
        [System.IO.File]::SetLastWriteTimeUtc($sourceNew, [datetime]::utcNow.AddMinutes(-1))
        [System.IO.File]::SetLastWriteTimeUtc($destNew, [datetime]::utcNow.AddMinutes(-10))

        $sourceOld = Join-Path $source 'old.txt'
        $destOld = Join-Path $destination 'old.txt'
        [System.IO.File]::WriteAllText($sourceOld, 'source-old')
        [System.IO.File]::WriteAllText($destOld, 'destination-old')
        [System.IO.File]::SetLastWriteTimeUtc($sourceOld, [datetime]::utcNow.AddMinutes(-10))
        [System.IO.File]::SetLastWriteTimeUtc($destOld, [datetime]::utcNow.AddMinutes(-1))

        Move-AbyssItem -Path $source -Destination $destination

        Assert-Equal 'source-new' ([System.IO.File]::ReadAllText($destNew))
        Assert-Equal 'destination-old' ([System.IO.File]::ReadAllText($destOld))
        Assert-False ([System.IO.Directory]::Exists($source)) 'Merged source directory should be removed'
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-AbyssTree -Path $tempRoot
    }
}
