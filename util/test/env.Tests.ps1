$tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("abyss-env-" + [guid]::NewGuid().ToString('N'))
[void][System.IO.Directory]::CreateDirectory($tempRoot)

try {
    Test-Case 'Get-AbyssSharedEnvData reads hashtable and object manifests' {
        $hashtableManifest = @{
            abyss = @{
                env = @{
                    shared = @{
                        VAR_A = @{ value = '1'; owner = @('App.A', 'App.B') }
                    }
                }
            }
        }
        $data = Get-AbyssSharedEnvData -Manifest $hashtableManifest
        Assert-Equal 1 $data.Count
        Assert-Equal '1' (Get-AbyssEntryProperty -Entry $data['VAR_A'] -Name 'value')

        $objManifest = '{"abyss":{"env":{"shared":{"VAR_B":{"value":"2","owner":["App.A","App.B"]}}}}}' | ConvertFrom-Json
        $data2 = Get-AbyssSharedEnvData -Manifest $objManifest
        Assert-Equal '2' (Get-AbyssEntryProperty -Entry $data2['VAR_B'] -Name 'value')
    }

    Test-Case 'Test-AbyssSharedEnvKeep detects installed other owners' {
        $root = Join-Path $tempRoot 'shared-keep'
        $manifest = @{
            abyss = @{
                env = @{
                    shared = @{
                        VAR = @{ value = '1'; owner = @('App.A', 'App.B') }
                    }
                }
            }
        }
        $data = Get-AbyssSharedEnvData -Manifest $manifest
        $owners = @(Get-AbyssEntryProperty -Entry $data['VAR'] -Name 'owner')

        Assert-False (Test-AbyssSharedEnvKeep -Owners $owners -App 'App.A' -Roots @($root))

        $otherAppDir = Join-Path $root 'apps\App.B'
        [void][System.IO.Directory]::CreateDirectory($otherAppDir)
        Assert-False (Test-AbyssSharedEnvKeep -Owners $owners -App 'App.A' -Roots @($root)) 'Directory without manifest is not an installed app'

        $currentDir = Join-Path $otherAppDir 'current'
        [void][System.IO.Directory]::CreateDirectory($currentDir)
        [System.IO.File]::WriteAllText((Join-Path $currentDir 'scoop-manifest.json'), '{}')
        Assert-True (Test-AbyssSharedEnvKeep -Owners $owners -App 'App.A' -Roots @($root))
    }

    Test-Case 'Get-AbyssPathEntriesToAdd filters existing entries case-insensitively' {
        $added = @(Get-AbyssPathEntriesToAdd -CurrentEntries @('C:\Windows', 'C:\Tools') -Paths @('c:\windows', 'C:\New', 'C:\New'))
        Assert-Equal 1 $added.Count
        Assert-Equal 'C:\New' $added[0]
    }

    Test-Case 'Get-AbyssPathEntriesToRemove removes owned paths but keeps protected ones' {
        $remaining = @(Get-AbyssPathEntriesToRemove -CurrentEntries @('C:\a', 'C:\b', 'C:\keep') -PathsToRemove @('C:\a', 'C:\b', 'C:\keep') -ProtectedEntries @('C:\keep'))
        Assert-Equal 1 $remaining.Count
        Assert-Equal 'C:\keep' $remaining[0]
    }

    Test-Case 'Add-AbyssPath rejects non-absolute expanded paths without modifying environment' {
        $manifest = @{
            abyss = @{
                env = @{ path = @('relative\bin') }
            }
        }
        $threw = $false
        try {
            Add-AbyssPath -Manifest $manifest -Global $false -StatePath (Join-Path $tempRoot 'state.json') -KnownFolders @()
        }
        catch { $threw = $true }
        Assert-True $threw 'Relative path should throw'
    }

    Test-Case 'Set-AbyssProcessEnvFromManifest sets process environment variable' {
        $varName = 'ABYSS_TEST_ENV_' + [guid]::NewGuid().ToString('N')
        $valuePath = Join-Path $tempRoot 'env-value'
        $manifest = @{
            env_set = @{ $varName = $valuePath }
        }
        try {
            Set-AbyssProcessEnvFromManifest -Manifest $manifest -KnownFolders @()
            Assert-Equal $valuePath ([Environment]::GetEnvironmentVariable($varName, 'Process'))
        }
        finally {
            Remove-Item -LiteralPath "env:\$varName" -ErrorAction SilentlyContinue
        }
    }

    Test-Case 'Resolve-AbyssPathEnvVarName maps isolated path configuration' {
        Assert-Equal 'SCOOP_PATH' (Resolve-AbyssPathEnvVarName -ConfigValue $true)
        Assert-Equal 'MY_SCOOP_PATH' (Resolve-AbyssPathEnvVarName -ConfigValue 'my_scoop_path')
        Assert-Equal 'PATH' (Resolve-AbyssPathEnvVarName -ConfigValue $false -Fallback 'PATH')
        Assert-Equal 'SCOOP_PATH' (Resolve-AbyssPathEnvVarName -ConfigValue $null -Fallback 'SCOOP_PATH')
    }

    Test-Case 'Add-AbyssPath respects isolated path and updates current session PATH' {
        $originalPath = [Environment]::GetEnvironmentVariable('PATH', 'Process')
        $originalScoopPath = [Environment]::GetEnvironmentVariable('SCOOP_PATH', 'Process')
        $hadScoopConfig = Test-Path -Path 'variable:script:scoopConfig'
        $oldScoopConfig = if ($hadScoopConfig) { Get-Variable -Name scoopConfig -Scope Script -ValueOnly } else { $null }
        $hadScoopVar = Test-Path -Path 'variable:script:scoopPathEnvVar'
        $oldScoopVar = if ($hadScoopVar) { Get-Variable -Name scoopPathEnvVar -Scope Script -ValueOnly } else { $null }
        $script:abyssMockAddPathCalls = @()
        $script:abyssMockRemovePathCalls = @()

        function script:Add-Path {
            param(
                [string[]]$Path,
                [string]$TargetEnvVar = 'PATH',
                [switch]$Global,
                [switch]$Force,
                [switch]$Quiet
            )
            $script:abyssMockAddPathCalls += @{ Path = @($Path); TargetEnvVar = $TargetEnvVar }
        }
        function script:Remove-Path {
            param(
                [string[]]$Path,
                [string]$TargetEnvVar = 'PATH',
                [switch]$Global,
                [switch]$Quiet,
                [switch]$PassThru
            )
            $script:abyssMockRemovePathCalls += @{ Path = @($Path); TargetEnvVar = $TargetEnvVar }
        }

        try {
            $script:scoopConfig = @{ USE_ISOLATED_PATH = $true }
            $script:scoopPathEnvVar = 'SCOOP_PATH'
            $targetPath = Join-Path $tempRoot 'isolated-bin'
            [void][System.IO.Directory]::CreateDirectory($targetPath)
            $statePath = Join-Path $tempRoot 'isolated-state.json'
            $manifest = @{ abyss = @{ env = @{ path = $targetPath } } }

            Add-AbyssPath -Manifest $manifest -Global $false -StatePath $statePath -KnownFolders @()

            Assert-True (@($script:abyssMockAddPathCalls).Count -ge 2) 'Expected isolated path registration calls'
            $patternCall = @($script:abyssMockAddPathCalls | Where-Object { @($_.Path) -contains '%SCOOP_PATH%' -and $_.TargetEnvVar -eq 'PATH' })
            Assert-True ($patternCall.Count -ge 1) 'Expected %SCOOP_PATH% in actual PATH'
            $appCall = @($script:abyssMockAddPathCalls | Where-Object { @($_.Path) -contains $targetPath -and $_.TargetEnvVar -eq 'SCOOP_PATH' })
            Assert-True ($appCall.Count -ge 1) 'Expected app path to use SCOOP_PATH'
            $state = Read-AbyssState -Path $statePath
            Assert-True (@($state['env']['paths']) -contains $targetPath) 'Expected owned path in state'
            Assert-True ([Environment]::GetEnvironmentVariable('PATH', 'Process').Split(';') -contains $targetPath) 'Expected path in current session PATH'

            Remove-AbyssPath -StatePath $statePath -Global $false

            Assert-False ([Environment]::GetEnvironmentVariable('PATH', 'Process').Split(';') -contains $targetPath) 'Expected path removed from current session PATH'
            $stateAfter = Read-AbyssState -Path $statePath
            Assert-False ($stateAfter.ContainsKey('env') -and $stateAfter['env'].ContainsKey('paths')) 'Expected owned path state removed'
        }
        finally {
            [Environment]::SetEnvironmentVariable('PATH', $originalPath, 'Process')
            [Environment]::SetEnvironmentVariable('SCOOP_PATH', $originalScoopPath, 'Process')
            if ($hadScoopConfig) { $script:scoopConfig = $oldScoopConfig } else { Remove-Item -Path 'variable:script:scoopConfig' -ErrorAction SilentlyContinue }
            if ($hadScoopVar) { $script:scoopPathEnvVar = $oldScoopVar } else { Remove-Item -Path 'variable:script:scoopPathEnvVar' -ErrorAction SilentlyContinue }
            Remove-Item -Path 'function:\Add-Path' -ErrorAction SilentlyContinue
            Remove-Item -Path 'function:\Remove-Path' -ErrorAction SilentlyContinue
            Remove-Item -Path 'variable:script:abyssMockAddPathCalls' -ErrorAction SilentlyContinue
            Remove-Item -Path 'variable:script:abyssMockRemovePathCalls' -ErrorAction SilentlyContinue
        }
    }
}
finally {
    if ([System.IO.Directory]::Exists($tempRoot)) {
        Remove-AbyssTree -Path $tempRoot
    }
}
