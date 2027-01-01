function Write-TestManifest {
    param(
        [string]$BucketRoot,
        [string]$App,
        [hashtable]$Data
    )
    $path = Get-AbyssManifestPath -App $App -BucketRoot $BucketRoot
    $parent = [System.IO.Path]::GetDirectoryName($path)
    if (![System.IO.Directory]::Exists($parent)) {
        [void][System.IO.Directory]::CreateDirectory($parent)
    }
    $json = $Data | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText($path, $json, [System.Text.UTF8Encoding]::new($false))
    return $path
}

$tempBucket = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-bucket-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempBucket)

try {
    Test-Case 'Get-AbyssManifestPath handles normal and no-dot app names' {
        $normal = Get-AbyssManifestPath -App 'Vendor.App' -BucketRoot $tempBucket
        $expected = [System.IO.Path]::Combine($tempBucket, 'v', 'Vendor', 'Vendor.App.json')
        Assert-Equal $expected $normal

        $noDot = Get-AbyssManifestPath -App 'plainapp' -BucketRoot $tempBucket
        $expectedNoDot = [System.IO.Path]::Combine($tempBucket, '#', 'plainapp.json')
        Assert-Equal $expectedNoDot $noDot
    }

    Test-Case 'Get-AbyssDocUrl builds localized official documentation URLs' {
        Assert-Equal 'https://abyss.abgox.com/docs/tips/conflict' (Get-AbyssDocUrl -Path 'tips/conflict' -Culture 'zh-CN')
        Assert-Equal 'https://abyss.abgox.com/docs/tips/conflict' (Get-AbyssDocUrl -Path '/tips/conflict' -Culture 'zh-TW')
        Assert-Equal 'https://abyss.abgox.com/en/docs/tips/conflict' (Get-AbyssDocUrl -Path 'tips/conflict' -Culture 'en-US')
        Assert-Equal 'https://abyss.abgox.com/en/docs/features/installation' (Get-AbyssDocUrl -Path '/features/installation' -Culture 'ja-JP')
        $expectedDefault = if ($PSUICulture -like 'zh*') { 'https://abyss.abgox.com/docs/tips/conflict' } else { 'https://abyss.abgox.com/en/docs/tips/conflict' }
        Assert-Equal $expectedDefault (Get-AbyssDocUrl -Path 'tips/conflict')
    }

    Test-Case 'Assert-AbyssBucketName rejects other bucket names with docs link' {
        Assert-AbyssBucketName -Bucket 'margin'
        $expectedUrl = Get-AbyssDocUrl -Path 'tips/bucket-name'
        $threw = $false
        try {
            Assert-AbyssBucketName -Bucket 'other'
        }
        catch {
            $threw = $true
            $expectedMessage = Get-AbyssMessage -Name 'bucket.name' -Arguments @{ bucket = 'other' }
            $expectedRefer = Get-AbyssMessage -Name 'docs.refer' -Arguments @{ url = $expectedUrl }
            Assert-True ($_.Exception.Message.Contains($expectedMessage)) 'Expected bucket name in error'
            Assert-True ($_.Exception.Message.Contains($expectedRefer)) 'Expected bucket name docs link'
        }
        Assert-True $threw 'Non-abyss bucket name should throw'
    }

    Test-Case 'Read-AbyssManifest reads manifest as hashtable' {
        $path = Write-TestManifest -BucketRoot $tempBucket -App 'Vendor.App' -Data @{
            version = '1.0.0'
            abyss   = @{ admin = $true }
        }
        $manifest = Read-AbyssManifest -Path $path
        Assert-Equal '1.0.0' $manifest['version']
        Assert-Equal $true $manifest['abyss']['admin']
    }

    Test-Case 'Resolve-AbyssRenamedTarget follows multi-hop chain' {
        Write-TestManifest -BucketRoot $tempBucket -App 'Vendor.OldA' -Data @{
            version = 'renamed'
            abyss   = @{ renamed = @{ new = 'Vendor.OldB'; old = @('Vendor.OldA') } }
        } | Out-Null
        Write-TestManifest -BucketRoot $tempBucket -App 'Vendor.OldB' -Data @{
            version = 'renamed'
            abyss   = @{ renamed = @{ new = 'Vendor.NewC'; old = @('Vendor.OldB') } }
        } | Out-Null
        Write-TestManifest -BucketRoot $tempBucket -App 'Vendor.NewC' -Data @{
            version = '2.0.0'
            abyss   = @{ renamed = @{ new = 'Vendor.NewC'; old = @('Vendor.OldA', 'Vendor.OldB') } }
        } | Out-Null

        $resolved = Resolve-AbyssRenamedTarget -App 'Vendor.OldA' -BucketRoot $tempBucket
        Assert-Equal 'Vendor.NewC' $resolved.Target
        Assert-Equal 3 $resolved.Chain.Count
        Assert-Equal 'Vendor.OldA' $resolved.Chain[0]
        Assert-Equal 'Vendor.OldB' $resolved.Chain[1]
        Assert-Equal 'Vendor.NewC' $resolved.Chain[2]
        Assert-Equal '2.0.0' $resolved.Manifest['version']
    }

    Test-Case 'Resolve-AbyssRenamedTarget returns active manifest directly' {
        $resolved = Resolve-AbyssRenamedTarget -App 'Vendor.NewC' -BucketRoot $tempBucket
        Assert-Equal 'Vendor.NewC' $resolved.Target
        Assert-Equal 1 $resolved.Chain.Count
    }

    Test-Case 'Resolve-AbyssRenamedTarget detects cycles' {
        Write-TestManifest -BucketRoot $tempBucket -App 'Vendor.CycleA' -Data @{
            version = 'renamed'
            abyss   = @{ renamed = @{ new = 'Vendor.CycleB'; old = @('Vendor.CycleA') } }
        } | Out-Null
        Write-TestManifest -BucketRoot $tempBucket -App 'Vendor.CycleB' -Data @{
            version = 'renamed'
            abyss   = @{ renamed = @{ new = 'Vendor.CycleA'; old = @('Vendor.CycleB') } }
        } | Out-Null

        $threw = $false
        try {
            Resolve-AbyssRenamedTarget -App 'Vendor.CycleA' -BucketRoot $tempBucket | Out-Null
        }
        catch {
            $threw = $true
            Assert-True ($_.Exception.Message -match 'Vendor\.CycleA') 'Expected cycle app in error'
            Assert-True ($_.Exception.Message -match 'Vendor\.CycleB') 'Expected cycle chain in error'
        }
        Assert-True $threw 'Expected cycle detection to throw'
    }

    Test-Case 'Resolve-AbyssRenamedTarget detects missing target' {
        Write-TestManifest -BucketRoot $tempBucket -App 'Vendor.Missing' -Data @{
            version = 'renamed'
            abyss   = @{ renamed = @{ new = 'Vendor.NotExist'; old = @('Vendor.Missing') } }
        } | Out-Null

        $threw = $false
        try {
            Resolve-AbyssRenamedTarget -App 'Vendor.Missing' -BucketRoot $tempBucket | Out-Null
        }
        catch {
            $threw = $true
            Assert-True ($_.Exception.Message -match 'Vendor\.NotExist') 'Expected manifest not found error'
        }
        Assert-True $threw 'Expected missing target to throw'
    }

    Test-Case 'Get-AbyssAbsolutePath resolves relative and rooted paths' {
        $base = [System.IO.Path]::Combine($tempBucket, 'dir')
        $sub = [System.IO.Path]::Combine($tempBucket, 'sub')
        Assert-Equal '' (Get-AbyssAbsolutePath -Path '' -Parent $base -Dir $base)
        Assert-Equal ([System.IO.Path]::Combine($base, 'x.exe')) (Get-AbyssAbsolutePath -Path 'x.exe' -Parent $base -Dir $base)
        $rooted = [System.IO.Path]::Combine($tempBucket, 'other.exe')
        Assert-Equal $rooted (Get-AbyssAbsolutePath -Path $rooted -Parent $base -Dir $base)
    }

    Test-Case 'Expand-AbyssSpecialPath expands variables' {
        $oldValue = $env:ABYSS_TEST_PATH
        try {
            $env:ABYSS_TEST_PATH = $tempBucket
            $expanded = Expand-AbyssSpecialPath -Path '$env:ABYSS_TEST_PATH\bin' -KnownFolders @()
            Assert-Equal ([System.IO.Path]::Combine($tempBucket, 'bin')) $expanded
        }
        finally {
            if ($null -eq $oldValue) { Remove-Item Env:\ABYSS_TEST_PATH -ErrorAction SilentlyContinue }
            else { $env:ABYSS_TEST_PATH = $oldValue }
        }
    }

    Test-Case 'Expand-AbyssSpecialPath maps known folders' {
        $fakeHome = [System.IO.Path]::Combine($tempBucket, 'home')
        $defaultDocs = [System.IO.Path]::Combine($fakeHome, 'Documents')
        $realDocs = [System.IO.Path]::Combine($tempBucket, 'RealDocuments')
        $known = @(@{
                Name          = 'Documents'
                DefaultPrefix = $defaultDocs
                Folder        = $realDocs
            })
        $result = Expand-AbyssSpecialPath -Path ([System.IO.Path]::Combine($defaultDocs, 'books')) -KnownFolders @($known)
        Assert-Equal ([System.IO.Path]::Combine($realDocs, 'books')) $result
    }

    Test-Case 'ConvertTo-AbyssRelativePath strips home and drive letter' {
        $fakeHome = [System.IO.Path]::Combine($tempBucket, 'home')
        $underHome = [System.IO.Path]::Combine($fakeHome, '.vscode')
        Assert-Equal '.vscode' (ConvertTo-AbyssRelativePath -Path $underHome -HomeDir $fakeHome -KnownFolders @())

        $drivePath = 'C:\ProgramData\Vendor\app'
        Assert-Equal 'ProgramData\Vendor\app' (ConvertTo-AbyssRelativePath -Path $drivePath -HomeDir $fakeHome -KnownFolders @())

        $combined = ConvertTo-AbyssRelativePath -Path $underHome -Replacement '$root' -HomeDir $fakeHome -KnownFolders @()
        Assert-Equal ([System.IO.Path]::Combine('$root', '.vscode')) $combined
    }

    Test-Case 'Expand-AbyssArgumentList expands dir, app, version, env and location' {
        $argDir = Join-Path $tempBucket 'arg-dir'
        $result = Expand-AbyssArgumentList -ArgumentList @(
            '/D=$dir\app',
            '/LOG="$env:TEMP\Scoop_${app}@${version}.log"',
            '/Dir="$location"'
        ) -Dir $argDir -App 'Vendor.App' -Version '1.2.3' -PersistDir (Join-Path $tempBucket 'persist') -Location '$env:LOCALAPPDATA\Vendor' -Installer '' -KnownFolders @()
        Assert-Equal 3 $result.Count
        Assert-Equal "/D=$argDir\app" $result[0]
        Assert-Equal "/LOG=`"$env:TEMP\Scoop_Vendor.App@1.2.3.log`"" $result[1]
        Assert-Equal "/Dir=`"$env:LOCALAPPDATA\Vendor`"" $result[2]

        $wrapped = @(Expand-AbyssArgumentList -ArgumentList @('/quiet', '/norestart') -Dir $argDir -App 'Vendor.App' -Version '1.2.3' -PersistDir (Join-Path $tempBucket 'persist') -Installer '' -KnownFolders @())
        Assert-Equal 2 $wrapped.Count
        Assert-Equal 'System.String' $wrapped[0].GetType().FullName
        Assert-Equal '/quiet' $wrapped[0]
        Assert-Equal '/norestart' $wrapped[1]
    }

    Test-Case 'ConvertTo-AbyssRelativePath maps known folder name' {
        $fakeHome = [System.IO.Path]::Combine($tempBucket, 'home')
        $defaultDocs = [System.IO.Path]::Combine($fakeHome, 'Documents')
        $realDocs = [System.IO.Path]::Combine($tempBucket, 'RealDocuments')
        $known = @(@{
                Name          = 'Documents'
                DefaultPrefix = $defaultDocs
                Folder        = $realDocs
            })
        $file = [System.IO.Path]::Combine($realDocs, 'notes.txt')
        Assert-Equal 'Documents\notes.txt' (ConvertTo-AbyssRelativePath -Path $file -HomeDir $fakeHome -KnownFolders @($known))

        $withRoot = ConvertTo-AbyssRelativePath -Path $file -Replacement 'R' -HomeDir $fakeHome -KnownFolders @($known)
        Assert-Equal ([System.IO.Path]::Combine('R', 'Documents\notes.txt')) $withRoot
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempBucket)) {
        Remove-Item -LiteralPath $tempBucket -Recurse -Force -ErrorAction SilentlyContinue
    }
}
