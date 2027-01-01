$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-installer-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)
$cmdExe = $env:ComSpec

try {
    Test-Case 'Get-AbyssInstallDir uses Location or Dir\app' {
        $dir = Join-Path $tempRoot 'appcur'
        Assert-Equal (Join-Path $dir 'app') (Get-AbyssInstallDir -Dir $dir)
        $loc = Join-Path $tempRoot 'loc'
        Assert-Equal $loc (Get-AbyssInstallDir -Dir $dir -Location $loc)
    }

    Test-Case 'Get-AbyssInstallerFile resolves explicit path and default file name' {
        $dir = Join-Path $tempRoot 'inst1'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $explicit = Join-Path $dir 'setup.exe'
        [System.IO.File]::WriteAllText($explicit, 'x')
        Assert-Equal ([System.IO.Path]::GetFullPath($explicit)) (Get-AbyssInstallerFile -Dir $dir -Installer 'setup.exe' -DefaultFileNames @())

        $default = Join-Path $dir 'dl.exe'
        [System.IO.File]::WriteAllText($default, 'x')
        Assert-Equal ([System.IO.Path]::GetFullPath($default)) (Get-AbyssInstallerFile -Dir $dir -DefaultFileNames @('dl.exe'))

        $threw = $false
        try { Get-AbyssInstallerFile -Dir $dir -Installer 'missing.exe' -DefaultFileNames @() | Out-Null } catch { $threw = $true }
        Assert-True $threw 'Missing installer should throw'
    }

    Test-Case 'Get-AbyssInstallerFile expands KnownFolders for explicit installer' {
        $dir = Join-Path $tempRoot 'inst-known-folder'
        $docs = Join-Path $tempRoot 'real-documents'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [void][System.IO.Directory]::CreateDirectory($docs)
        $setup = Join-Path $docs 'setup.exe'
        [System.IO.File]::WriteAllText($setup, 'x')
        $known = @(@{ Name = 'Documents'; DefaultPrefix = (Join-Path $HOME 'Documents'); Folder = $docs })
        $result = Get-AbyssInstallerFile -Dir $dir -Installer '$HOME\Documents\setup.exe' -DefaultFileNames @() -KnownFolders $known
        Assert-Equal ([System.IO.Path]::GetFullPath($setup)) $result
    }

    Test-Case 'Resolve-AbyssUninstallerPath prefers Location as relative base' {
        $dir = Join-Path $tempRoot 'udir'
        $loc = Join-Path $tempRoot 'uloc'
        Assert-Equal ([System.IO.Path]::GetFullPath((Join-Path $loc 'unins000.exe'))) (Resolve-AbyssUninstallerPath -Dir $dir -Uninstaller 'unins000.exe' -Location $loc)
        Assert-Equal ([System.IO.Path]::GetFullPath((Join-Path $dir 'app\uninstall.exe'))) (Resolve-AbyssUninstallerPath -Dir $dir -Uninstaller 'app\uninstall.exe')
    }

    Test-Case 'Get-AbyssInstallerFile supports recursive wildcard matching and picks newest' {
        $dir = Join-Path $tempRoot 'inst-wildcard'
        $nested = Join-Path $dir 'app'
        [void][System.IO.Directory]::CreateDirectory($nested)
        $old = Join-Path $dir 'setup-old.exe'
        $new = Join-Path $nested 'setup-new.exe'
        [System.IO.File]::WriteAllText($old, 'x')
        [System.IO.File]::WriteAllText($new, 'x')
        (Get-Item -LiteralPath $old).LastWriteTimeUtc = [datetime]'2024-01-01T00:00:00Z'
        (Get-Item -LiteralPath $new).LastWriteTimeUtc = [datetime]'2025-01-01T00:00:00Z'
        Assert-Equal ([System.IO.Path]::GetFullPath($new)) (Get-AbyssInstallerFile -Dir $dir -Installer 'setup-*.exe' -DefaultFileNames @())
    }

    Test-Case 'Resolve-AbyssUninstallerPath supports wildcard matching and recursive leaf fallback' {
        $dir = Join-Path $tempRoot 'udir-wildcard'
        $loc = Join-Path $tempRoot 'uloc-wildcard'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $loc 'weasel-1'))
        [void][System.IO.Directory]::CreateDirectory((Join-Path $loc 'weasel-2'))
        $old = Join-Path $loc 'weasel-1\uninstall.exe'
        $new = Join-Path $loc 'weasel-2\uninstall.exe'
        [System.IO.File]::WriteAllText($old, 'x')
        [System.IO.File]::WriteAllText($new, 'x')
        (Get-Item -LiteralPath $old).LastWriteTimeUtc = [datetime]'2024-01-01T00:00:00Z'
        (Get-Item -LiteralPath $new).LastWriteTimeUtc = [datetime]'2025-01-01T00:00:00Z'
        Assert-Equal ([System.IO.Path]::GetFullPath($new)) (Resolve-AbyssUninstallerPath -Dir $dir -Uninstaller 'weasel-*\uninstall.exe' -Location $loc)

        $leaf = Join-Path $loc 'nested\WeMeetUninstall.exe'
        [void][System.IO.Directory]::CreateDirectory((Split-Path $leaf -Parent))
        [System.IO.File]::WriteAllText($leaf, 'x')
        Assert-Equal ([System.IO.Path]::GetFullPath($leaf)) (Resolve-AbyssUninstallerPath -Dir $dir -Uninstaller 'WeMeetUninstall.exe' -Location $loc)
    }

    Test-Case 'Resolve-AbyssUninstallerPath expands Dir variable in explicit path' {
        $dir = Join-Path $tempRoot 'udir-var'
        $loc = Join-Path $tempRoot 'uloc-var'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [void][System.IO.Directory]::CreateDirectory($loc)
        $setup = Join-Path $dir 'PawnIO_setup.exe'
        [System.IO.File]::WriteAllText($setup, 'x')
        Assert-Equal ([System.IO.Path]::GetFullPath($setup)) (Resolve-AbyssUninstallerPath -Dir $dir -Uninstaller '$dir\PawnIO_setup.exe' -Location $loc)
    }

    Test-Case 'Install-AbyssApp resolves wildcard uninstaller and records actual path' {
        $caseRoot = Join-Path $tempRoot 'case-wildcard'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $dir 'app'))
        $installer = Join-Path $dir 'setup.exe'
        Copy-Item -LiteralPath $cmdExe -Destination $installer -Force
        $uninstaller = Join-Path $dir 'app\uninstall-final.exe'
        Copy-Item -LiteralPath $cmdExe -Destination $uninstaller -Force
        $statePath = Get-AbyssStatePath -Dir $dir

        $result = Install-AbyssApp -Dir $dir -Installer 'setup.exe' -Uninstaller 'app\uninstall*.exe' -ArgumentList @('/c', 'exit 0') -StatePath $statePath
        Assert-Equal ([System.IO.Path]::GetFullPath($uninstaller)) $result.Uninstaller
        $state = Read-AbyssState -Path $statePath
        Assert-Equal ([System.IO.Path]::GetFullPath($uninstaller)) $state['install']['uninstaller']
    }

    Test-Case 'Add-AbyssLogArguments auto-appends logs for standard installer methods' {
        $tempDir = if ($env:TEMP) { $env:TEMP } else { [System.IO.Path]::GetTempPath() }
        $installLog = [System.IO.Path]::Combine($tempDir, 'Scoop_Vendor.App@1.2.3_install.log')
        $uninstallLog = [System.IO.Path]::Combine($tempDir, 'Scoop_Vendor.App@1.2.3_uninstall.log')

        $appArgs = @(Add-AbyssLogArguments -Method 'app' -Action 'install' -ArgumentList @('/S', '/D=$dir\app') -App 'Vendor.App' -Version '1.2.3')
        Assert-Equal 2 $appArgs.Count
        Assert-Equal '/S' $appArgs[0]
        Assert-Equal '/D=$dir\app' $appArgs[1]

        $innoArgs = @(Add-AbyssLogArguments -Method 'inno' -Action 'install' -ArgumentList @('/VerySilent', '/Dir="$dir\app"') -App 'Vendor.App' -Version '1.2.3')
        Assert-Equal 3 $innoArgs.Count
        Assert-Equal ('/Log="' + $installLog + '"') $innoArgs[1]
        Assert-Equal '/Dir="$dir\app"' $innoArgs[2]

        $msiArgs = @(Add-AbyssLogArguments -Method 'msi' -Action 'install' -ArgumentList @('/quiet', '/norestart') -App 'Vendor.App' -Version '1.2.3')
        Assert-Equal 4 $msiArgs.Count
        Assert-Equal '/lvx*' $msiArgs[2]
        Assert-Equal ('"' + $installLog + '"') $msiArgs[3]

        $burnArgs = @(Add-AbyssLogArguments -Method 'burn' -Action 'uninstall' -ArgumentList @('/quiet') -App 'Vendor.App' -Version '1.2.3')
        Assert-Equal 3 $burnArgs.Count
        Assert-Equal '/log' $burnArgs[1]
        Assert-Equal ('"' + $uninstallLog + '"') $burnArgs[2]
    }

    Test-Case 'Add-AbyssLogArguments respects explicit custom log arguments' {
        $innoArgs = @('/VerySilent', '/LOG="custom.log"')
        Assert-Equal ($innoArgs -join '|') (@(Add-AbyssLogArguments -Method 'inno' -Action 'install' -ArgumentList $innoArgs -App 'Vendor.App' -Version '1.2.3') -join '|')
        $msiArgs = @('/quiet', '/lvx*', 'custom.log')
        Assert-Equal ($msiArgs -join '|') (@(Add-AbyssLogArguments -Method 'msi' -Action 'install' -ArgumentList $msiArgs -App 'Vendor.App' -Version '1.2.3') -join '|')
        $burnArgs = @('/quiet', '/log', 'custom.log')
        Assert-Equal ($burnArgs -join '|') (@(Add-AbyssLogArguments -Method 'burn' -Action 'uninstall' -ArgumentList $burnArgs -App 'Vendor.App' -Version '1.2.3') -join '|')
    }

    Test-Case 'Get-AbyssProcessInvocationText formats short and long argument lists' {
        $noArgs = Get-AbyssProcessInvocationText -FilePath 'C:\temp\setup.exe' -ArgumentList @() -Role 'process'
        Assert-True (-not $noArgs.Contains("`n")) 'No-argument invocation should be single-line'
        Assert-True ($noArgs.Contains('setup.exe')) 'No-argument invocation should include the file name'

        $short = Get-AbyssProcessInvocationText -FilePath 'C:\temp\setup.exe' -ArgumentList @('/S', '/D=$dir\app') -Role 'installer'
        Assert-True (-not $short.Contains("`n")) 'Short argument list should stay on one line'
        Assert-True ($short.Contains('setup.exe /S /D=$dir\app')) 'Short invocation should include the file name and joined arguments'

        $longArgs = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/DIR="C:\Program Files\App"')
        $long = Get-AbyssProcessInvocationText -FilePath 'C:\temp\uninstall.exe' -ArgumentList $longArgs -Role 'uninstaller'
        $lines = @($long -split "`n")
        Assert-Equal 6 $lines.Count 'Long invocation should use one line per argument'
        Assert-True ($lines[0].Contains('uninstall.exe')) 'Long invocation header should include the file name'
        Assert-True ($lines[1].Contains((Get-AbyssMessage -Name 'process.arguments'))) 'Long invocation should include the localized arguments label'
        for ($i = 0; $i -lt $longArgs.Count; $i++) {
            Assert-Equal ('    ' + $longArgs[$i]) $lines[$i + 2] "Long invocation argument $i should be indented and preserved"
        }

        $lengthTriggered = Get-AbyssProcessInvocationText -FilePath 'C:\temp\setup.exe' -ArgumentList @('/S', ('x' * 101)) -Role 'installer'
        Assert-True ($lengthTriggered.Contains("`n")) 'Long single-line invocation should switch to multi-line output'
    }

    Test-Case 'Invoke-AbyssProcess succeeds and reports nonzero exit code' {
        Invoke-AbyssProcess -FilePath $cmdExe -ArgumentList @('/c', 'exit 0') -AllowedExitCodes @(0)

        $threw = $false
        try {
            Invoke-AbyssProcess -FilePath $cmdExe -ArgumentList @('/c', 'exit 5') -AllowedExitCodes @(0) | Out-Null
        }
        catch {
            $threw = $true
            $expectedMessage = Get-AbyssMessage -Name 'process.exitCode' -Arguments @{ code = 5; path = $cmdExe }
            Assert-True ($_.Exception.Message.Contains($expectedMessage)) 'Expected exit code in error'
        }
        Assert-True $threw 'Nonzero exit should throw'
    }

    Test-Case 'Invoke-AbyssProcess flattens nested argument arrays' {
        Invoke-AbyssProcess -FilePath $cmdExe -ArgumentList @(@('/c', 'exit 0')) -AllowedExitCodes @(0)
        Assert-True $true
    }

    Test-Case 'Invoke-AbyssProcess waits for spawned child processes' {
        $caseRoot = Join-Path $tempRoot 'process-tree'
        [void][System.IO.Directory]::CreateDirectory($caseRoot)
        $marker = Join-Path $caseRoot 'child-finished.txt'
        $childScript = Join-Path $caseRoot 'child.ps1'
        $childCode = "Start-Sleep -Milliseconds 600`r`n[System.IO.File]::WriteAllText('$($marker.Replace("'", "''"))', 'done')`r`n"
        [System.IO.File]::WriteAllText($childScript, $childCode, [System.Text.UTF8Encoding]::new($false))
        $windowsPowerShell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $command = "start `"`" /b `"$windowsPowerShell`" -NoProfile -ExecutionPolicy Bypass -File `"$childScript`""

        Invoke-AbyssProcess -FilePath $cmdExe -ArgumentList @('/c', $command) -TimeoutSec 10 -AllowedExitCodes @(0) -WaitForDescendants

        Assert-True ([System.IO.File]::Exists($marker)) 'Child process should finish before Invoke-AbyssProcess returns'
    }

    Test-Case 'Invoke-AbyssInstallerProcess does not wait for spawned resident processes' {
        $caseRoot = Join-Path $tempRoot 'installer-child'
        [void][System.IO.Directory]::CreateDirectory($caseRoot)
        $marker = Join-Path $caseRoot 'child-finished.txt'
        $childScript = Join-Path $caseRoot 'child.ps1'
        $childCode = "Start-Sleep -Milliseconds 1500`r`nif (Test-Path -LiteralPath '$($caseRoot.Replace("'", "''"))') { [System.IO.File]::WriteAllText('$($marker.Replace("'", "''"))', 'done') }`r`n"
        [System.IO.File]::WriteAllText($childScript, $childCode, [System.Text.UTF8Encoding]::new($false))
        $windowsPowerShell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $command = "start `"`" /b `"$windowsPowerShell`" -NoProfile -ExecutionPolicy Bypass -File `"$childScript`""

        Invoke-AbyssInstallerProcess -FilePath $cmdExe -ArgumentList @('/c', $command) -TimeoutSec 1

        Assert-False ([System.IO.File]::Exists($marker)) 'Installer should not wait for spawned resident processes'
    }

    Test-Case 'Get-AbyssMsiInstallArgs and UninstallArgs prepend fixed msiexec commands' {
        $installArgs = @(Get-AbyssMsiInstallArgs -MsiPath 'C:\x\a.msi' -ArgumentList @('/quiet', '/norestart'))
        Assert-Equal '/i' $installArgs[0]
        Assert-Equal '"C:\x\a.msi"' $installArgs[1]
        Assert-Equal '/quiet' $installArgs[2]
        Assert-Equal '/norestart' $installArgs[3]

        $uninstallArgs = @(Get-AbyssMsiUninstallArgs -ProductCode '{ABC}' -ArgumentList @('/quiet'))
        Assert-Equal '/x' $uninstallArgs[0]
        Assert-Equal '"{ABC}"' $uninstallArgs[1]
        Assert-Equal '/quiet' $uninstallArgs[2]
    }

    Test-Case 'Install-AbyssApp invokes installer, keeps uninstaller and records state' {
        $caseRoot = Join-Path $tempRoot 'case-app'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $dir 'app'))
        $installer = Join-Path $dir 'setup.exe'
        Copy-Item -LiteralPath $cmdExe -Destination $installer -Force
        $uninstaller = Join-Path $dir 'app\uninstall.exe'
        Copy-Item -LiteralPath $cmdExe -Destination $uninstaller -Force
        $statePath = Get-AbyssStatePath -Dir $dir

        $result = Install-AbyssApp -Dir $dir -Installer 'setup.exe' -Uninstaller 'app\uninstall.exe' -ArgumentList @('/c', 'exit 0') -StatePath $statePath
        Assert-Equal ([System.IO.Path]::GetFullPath($uninstaller)) $result.Uninstaller
        Assert-False ([System.IO.File]::Exists($installer)) 'Installer should be removed after install'
        $state = Read-AbyssState -Path $statePath
        Assert-Equal 'app' $state['install']['method']
        Assert-Equal ([System.IO.Path]::GetFullPath($uninstaller)) $state['install']['uninstaller']
    }

    Test-Case 'Install-AbyssApp keeps installer when it is also the uninstaller' {
        $caseRoot = Join-Path $tempRoot 'case-self'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $installer = Join-Path $dir 'setup.exe'
        Copy-Item -LiteralPath $cmdExe -Destination $installer -Force
        $statePath = Get-AbyssStatePath -Dir $dir

        $result = Install-AbyssApp -Dir $dir -Installer 'setup.exe' -Uninstaller 'setup.exe' -ArgumentList @('/c', 'exit 0') -StatePath $statePath
        Assert-True ([System.IO.File]::Exists($installer)) 'Self-uninstaller installer must be kept'
        Assert-Equal ([System.IO.Path]::GetFullPath($installer)) $result.Uninstaller
    }

    Test-Case 'Uninstall-AbyssApp invokes stored uninstaller' {
        $caseRoot = Join-Path $tempRoot 'case-uninst'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $uninstaller = Join-Path $dir 'uninstall.exe'
        Copy-Item -LiteralPath $cmdExe -Destination $uninstaller -Force
        $statePath = Get-AbyssStatePath -Dir $dir
        Set-AbyssInstallState -StatePath $statePath -Values @{ method = 'app'; uninstaller = $uninstaller }

        Uninstall-AbyssApp -Dir $dir -ArgumentList @('/c', 'exit 0') -StatePath $statePath
        Assert-True $true
    }

    Test-Case 'Uninstall-AbyssApp resolves relative uninstaller from Location' {
        $caseRoot = Join-Path $tempRoot 'case-uninst-loc'
        $dir = Join-Path $caseRoot 'current'
        $loc = Join-Path $caseRoot 'installed'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [void][System.IO.Directory]::CreateDirectory($loc)
        $uninstaller = Join-Path $loc 'bin\uninstall.exe'
        [void][System.IO.Directory]::CreateDirectory((Split-Path $uninstaller -Parent))
        Copy-Item -LiteralPath $cmdExe -Destination $uninstaller -Force
        $statePath = Get-AbyssStatePath -Dir $dir
        Set-AbyssInstallState -StatePath $statePath -Values @{ method = 'app'; uninstaller = $uninstaller }

        Uninstall-AbyssApp -Dir $dir -Uninstaller 'bin\uninstall.exe' -Location $loc -ArgumentList @('/c', 'exit 0') -StatePath $statePath
        Assert-True $true
    }

    Test-Case 'Get-AbyssBurnUninstallArgs prepends fixed /uninstall' {
        $args = @(Get-AbyssBurnUninstallArgs -ArgumentList @('/quiet'))
        Assert-Equal '/uninstall' $args[0]
        Assert-Equal '/quiet' $args[1]
        $empty = @(Get-AbyssBurnUninstallArgs)
        Assert-Equal 1 $empty.Count
        Assert-Equal '/uninstall' $empty[0]
    }

    Test-Case 'Get-AbyssFontType detects extension and validates explicit type' {
        $dir = Join-Path $tempRoot 'fonts'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'a.otf'), 'x')
        Assert-Equal 'otf' (Get-AbyssFontType -Dir $dir)
        Assert-Equal 'ttc' (Get-AbyssFontType -Dir $dir -FontType 'ttc')

        $threw = $false
        try { Get-AbyssFontType -Dir $dir -FontType 'woff' | Out-Null } catch { $threw = $true }
        Assert-True $threw 'Invalid explicit font type should throw'

        $emptyDir = Join-Path $tempRoot 'nofonts'
        [void][System.IO.Directory]::CreateDirectory($emptyDir)
        $threw2 = $false
        try { Get-AbyssFontType -Dir $emptyDir | Out-Null } catch { $threw2 = $true }
        Assert-True $threw2 'Missing font files should throw'
    }

    Test-Case 'Install-AbyssMsixPackage requires package family' {
        $dir = Join-Path $tempRoot 'msix'
        [void][System.IO.Directory]::CreateDirectory($dir)
        [System.IO.File]::WriteAllText((Join-Path $dir 'pkg.msix'), 'x')
        $threw = $false
        try {
            Install-AbyssMsixPackage -Dir $dir -Installer 'pkg.msix' -PackageFamilyName '' -StatePath (Get-AbyssStatePath -Dir $dir)
        }
        catch { $threw = $true }
        Assert-True $threw 'Missing package family should throw'
    }

    Test-Case 'Install-AbyssBurn uses installer as fallback uninstaller and records state' {
        $caseRoot = Join-Path $tempRoot 'case-burn'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory($dir)
        $installer = Join-Path $dir 'bundle.exe'
        Copy-Item -LiteralPath $cmdExe -Destination $installer -Force
        $statePath = Get-AbyssStatePath -Dir $dir

        $result = Install-AbyssBurn -Dir $dir -Installer 'bundle.exe' -ArgumentList @('/c', 'exit 0') -StatePath $statePath -App 'Vendor.Burn' -Version '1.0'
        Assert-Equal ([System.IO.Path]::GetFullPath($installer)) $result.Uninstaller
        $state = Read-AbyssState -Path $statePath
        Assert-Equal 'burn' $state['install']['method']
    }

    Test-Case 'Install-AbyssInno finds unins executable and records state' {
        $caseRoot = Join-Path $tempRoot 'case-inno'
        $dir = Join-Path $caseRoot 'current'
        [void][System.IO.Directory]::CreateDirectory((Join-Path $dir 'app'))
        $installer = Join-Path $dir 'dl.exe'
        Copy-Item -LiteralPath $cmdExe -Destination $installer -Force
        $unins = Join-Path $dir 'app\unins000.exe'
        Copy-Item -LiteralPath $cmdExe -Destination $unins -Force
        $statePath = Get-AbyssStatePath -Dir $dir

        $result = Install-AbyssInno -Dir $dir -Installer 'dl.exe' -ArgumentList @('/c', 'exit 0') -StatePath $statePath
        Assert-Equal ([System.IO.Path]::GetFullPath($unins)) $result.Uninstaller
        Assert-False ([System.IO.File]::Exists($installer)) 'Installer should be removed after inno install'
        $state = Read-AbyssState -Path $statePath
        Assert-Equal 'inno' $state['install']['method']
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-AbyssTree -Path $tempRoot
    }
}
