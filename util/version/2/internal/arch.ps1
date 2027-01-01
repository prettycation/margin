#Requires -Version 5.1

function Test-AbyssPlaceholderNode {
    param(
        $Node,
        [string]$Expected
    )

    if ($null -eq $Node) { return $false }
    if ($Node -is [string]) { return [string]::Equals($Node, $Expected, [System.StringComparison]::Ordinal) }
    if ($Node -is [System.Collections.IEnumerable] -and $Node -isnot [string]) {
        $count = 0
        foreach ($item in $Node) {
            $count++
            if ($item -isnot [string] -or -not [string]::Equals($item, $Expected, [System.StringComparison]::Ordinal)) {
                return $false
            }
        }
        return $count -gt 0
    }
    return $false
}

function Test-AbyssPlaceholderPair {
    param(
        $Url,
        $Hash
    )

    return (Test-AbyssPlaceholderNode -Node $Url -Expected 'https://www.rfc-editor.org/rfc/rfc2606.txt') -and
    (Test-AbyssPlaceholderNode -Node $Hash -Expected 'b6869c8984701701bc2e6973b6ffc750d497f845cc1a65a106e9301590a13ab0')
}

function Test-AbyssArchitecturePending {
    param(
        $Manifest,
        [string]$Architecture
    )

    if ([string]::IsNullOrWhiteSpace($Architecture)) { return $false }
    $url = Get-AbyssField -Manifest $Manifest -Path "architecture.${Architecture}.url"
    $hash = Get-AbyssField -Manifest $Manifest -Path "architecture.${Architecture}.hash"
    return (Test-AbyssPlaceholderPair -Url $url -Hash $hash)
}

function Test-AbyssGitHistoryEnabled {
    try {
        if (Get-Command get_config -ErrorAction SilentlyContinue) {
            $value = get_config USE_GIT_HISTORY $true
            if ($null -ne $value) {
                if ($value -is [bool]) { return $value }
                $text = ([string]$value).Trim().ToLowerInvariant()
                if ($text -in @('false', '0', 'no', 'off')) { return $false }
                if ($text -in @('true', '1', 'yes', 'on')) { return $true }
            }
        }
    }
    catch {
    }
    return $true
}

function Invoke-AbyssGitCapture {
    param(
        [string]$GitRoot,
        [string[]]$Arguments
    )

    $quote = {
        param([string]$Value)
        return '"' + $Value.Replace('\', '\\').Replace('"', '\"') + '"'
    }
    $parts = @('-C', (& $quote $GitRoot)) + @($Arguments | ForEach-Object { & $quote $_ })

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = 'git'
    $psi.Arguments = $parts -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $psi.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)

    $process = [System.Diagnostics.Process]::Start($psi)
    if ($null -eq $process) { return $null }
    try {
        $errorTask = $process.StandardError.ReadToEndAsync()
        $output = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            Output   = $output
            Error    = $errorTask.GetAwaiter().GetResult()
        }
    }
    finally {
        $process.Dispose()
    }
}

function Get-AbyssLastSupportedArchitectureVersion {
    param(
        [string]$App,
        [string]$BucketRoot,
        [string]$Architecture
    )

    if ([string]::IsNullOrWhiteSpace($BucketRoot) -or [string]::IsNullOrWhiteSpace($App) -or [string]::IsNullOrWhiteSpace($Architecture)) {
        return $null
    }
    try {
        $gitRoot = $BucketRoot
        if (-not (Test-Path -LiteralPath (Join-Path $gitRoot '.git'))) {
            $parentRoot = Split-Path -Parent $BucketRoot
            if ($parentRoot -and (Test-Path -LiteralPath (Join-Path $parentRoot '.git'))) {
                $gitRoot = $parentRoot
            }
        }
        if (-not (Test-Path -LiteralPath (Join-Path $gitRoot '.git'))) { return $null }
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return $null }

        $manifestPath = Get-AbyssManifestPath -App $App -BucketRoot $BucketRoot
        if (-not $manifestPath) { return $null }
        $gitFull = [System.IO.Path]::GetFullPath($gitRoot).TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
        $manifestFull = [System.IO.Path]::GetFullPath($manifestPath)
        if (-not $manifestFull.StartsWith($gitFull, [System.StringComparison]::OrdinalIgnoreCase)) { return $null }
        $relativePath = $manifestFull.Substring($gitFull.Length).TrimStart([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar).Replace('\', '/')

        $logResult = Invoke-AbyssGitCapture -GitRoot $gitFull -Arguments @('log', '--follow', '--format=%H', '--', $relativePath)
        if ($null -eq $logResult -or $logResult.ExitCode -ne 0) { return $null }
        $commits = @($logResult.Output -split "`r?`n")
        $stateVersions = @('nightly', 'pending', 'renamed', 'deprecated', 'virtual')
        foreach ($commit in $commits) {
            $commit = ([string]$commit).Trim()
            if ([string]::IsNullOrWhiteSpace($commit)) { continue }
            try {
                $showResult = Invoke-AbyssGitCapture -GitRoot $gitFull -Arguments @('show', "${commit}:${relativePath}")
                if ($null -eq $showResult -or $showResult.ExitCode -ne 0 -or [string]::IsNullOrWhiteSpace($showResult.Output)) { continue }
                $text = $showResult.Output.TrimStart([char]0xFEFF)
                $json = $text | ConvertFrom-Json -ErrorAction Stop
                $version = [string]$json.version
                if ([string]::IsNullOrWhiteSpace($version) -or $version -in $stateVersions) { continue }
                $arch = $json.architecture.$Architecture
                if ($null -eq $arch) { continue }
                if (Test-AbyssPlaceholderPair -Url $arch.url -Hash $arch.hash) { continue }
                return $version
            }
            catch {
                continue
            }
        }
    }
    catch {
    }
    return $null
}

function Get-AbyssArchitecturePendingMessage {
    param(
        $Manifest,
        [string]$App,
        [string]$Architecture,
        [string]$BucketRoot
    )

    $message = Get-AbyssMessage -Name 'manifest.architecture.pending' -Arguments @{ app = $App; architecture = $Architecture }
    $lastVersion = Get-AbyssLastSupportedArchitectureVersion -App $App -BucketRoot $BucketRoot -Architecture $Architecture
    if ($lastVersion) {
        $message += ' ' + (Get-AbyssMessage -Name 'manifest.architecture.pending.history' -Arguments @{ app = $App; architecture = $Architecture; version = $lastVersion })
        if (-not (Test-AbyssGitHistoryEnabled)) {
            $message += ' ' + (Get-AbyssMessage -Name 'manifest.architecture.pending.config')
        }
    }
    $docsUrl = Get-AbyssDocUrl -Path 'tips/architecture-pending'
    $message += "`n" + (Get-AbyssMessage -Name 'docs.refer' -Arguments @{ url = $docsUrl })
    return $message
}
