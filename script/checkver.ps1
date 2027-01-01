#Requires -Version 7.7

param(
    [String] $App = '*',
    [String] $Dir,
    [String] $Segment,
    [Switch] $Update,
    [Switch] $ForceUpdate,
    [Switch] $SkipUpdated,
    [String] $Version = '',
    [Switch] $ThrowError,
    [Switch] $Commit,
    [int] $MaxConcurrency = 100,
    [int] $TimeoutSec = 30,
    [String] $LogDir = '',
    [double] $LogRetentionHours = 24
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'update' 'load.ps1')
. (Join-Path $PSScriptRoot 'update' 'report.ps1')

if (-not $Dir) {
    $Dir = [System.IO.Path]::Combine($PSScriptRoot, '..', 'bucket')
}

if ($App -ne '*' -and (Test-Path -LiteralPath $App -PathType Leaf)) {
    $Dir = [System.IO.Path]::GetDirectoryName((Resolve-Path -LiteralPath $App).Path)
    $files = @(Get-ChildItem -LiteralPath $Dir -File -Filter ([System.IO.Path]::GetFileName($App)))
}
elseif ($Dir) {
    $Dir = (Resolve-Path -LiteralPath $Dir).Path
    $files = @(Get-ChildItem -LiteralPath $Dir -File -Filter "$App.json" -Recurse)
}
else {
    throw "'-Dir' parameter required if '-App' is not a filepath."
}

if ($Segment) {
    $start, $end = $Segment.Split('-', 2)
    if ([string]::IsNullOrEmpty($end)) { $end = $start }
    $files = @($files.Where({
                $letter = [System.IO.Path]::GetFileNameWithoutExtension($_.Name).ToLower()[0]
                $letter -ge $start -and $letter -le $end
            }))
}

if ($App -eq '*' -and $Version -ne '') {
    throw "Don't use '-Version' with '-App *'!"
}

$repoRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($PSScriptRoot, '..'))
$useJj = (Test-Path -LiteralPath (Join-Path $repoRoot '.jj')) -and [bool](Get-Command jj -ErrorAction SilentlyContinue)

function Test-CheckverManifestChanged {
    param([string]$File)
    $relativeFile = [System.IO.Path]::GetRelativePath($repoRoot, $File)
    if ($useJj) {
        $output = @(& jj --repository $repoRoot diff --name-only -- $relativeFile 2>$null)
        return [bool](($output -join "`n").Trim())
    }
    $output = @(& git -C $repoRoot status --porcelain=v1 -- $File 2>$null)
    return [bool](($output -join "`n").Trim())
}

function Test-CheckverManifestInHistory {
    param([string]$File)
    $relativeFile = [System.IO.Path]::GetRelativePath($repoRoot, $File)
    if ($useJj) {
        $jjPath = $relativeFile.Replace('\', '/').Replace('"', '\"')
        $revset = "ancestors(@-) & files(`"$jjPath`")"
        $output = @(& jj --repository $repoRoot log -r $revset --no-graph -T 'commit_id.short()' --limit 1 2>$null)
        return [bool](($output -join "`n").Trim())
    }
    $output = @(& git -C $repoRoot rev-list HEAD --max-count=1 -- $relativeFile 2>$null)
    return [bool](($output -join "`n").Trim())
}

function Get-CheckverCommitMessage {
    param(
        [string]$App,
        [string]$File,
        [string]$Version
    )
    if (Test-CheckverManifestInHistory -File $File) {
        return "${App}: Update to version $Version"
    }
    return "${App}: Add version $Version"
}

function Commit-CheckverManifest {
    param(
        [string]$App,
        [string]$File,
        [string]$Message
    )
    if (!$Commit) {
        Write-Host $Message -ForegroundColor Yellow
        return
    }
    if (!(Test-CheckverManifestChanged -File $File)) {
        return
    }
    Write-Host $Message -ForegroundColor Yellow
    $relativeFile = [System.IO.Path]::GetRelativePath($repoRoot, $File)
    if ($useJj) {
        jj --repository $repoRoot commit -m $Message $relativeFile | Out-Host
        if ($LASTEXITCODE -ne 0) {
            throw "jj commit failed for '$App'."
        }
    }
    else {
        git -C $repoRoot -c core.safecrlf=false add -- $File
        if ($LASTEXITCODE -ne 0) {
            throw "git add failed for '$App'."
        }
        git -C $repoRoot -c core.safecrlf=false diff --cached --quiet -- $File
        if ($LASTEXITCODE -ne 0) {
            git -C $repoRoot -c core.safecrlf=false commit -m $Message -- $File
            if ($LASTEXITCODE -ne 0) { throw "git commit failed for '$App'." }
        }
    }
}

$scriptRunner = [Abyss.Checkver.Sources.ScriptRunner] {
    param([string]$scriptText, [System.Threading.CancellationToken]$ct)
    $scriptBlock = [scriptblock]::Create($scriptText)
    $output = & $scriptBlock
    $text = if ($null -eq $output) {
        ''
    }
    elseif ($output -is [array]) {
        ($output | ForEach-Object { [string]$_ }) -join "`n"
    }
    else {
        [string]$output
    }
    return [System.Threading.Tasks.Task[string]]::FromResult($text)
}

$fetcher = [Abyss.Checkver.Net.HttpFetcher]::new($MaxConcurrency, $TimeoutSec, 2, $null, 8)
$pipeline = [Abyss.Checkver.Core.CheckverPipeline]::new($fetcher, $scriptRunner)
$autoUpdateEngine = [Abyss.Checkver.Update.AutoUpdateEngine]::new($fetcher)

$stateVersions = @('nightly', 'pending', 'renamed', 'deprecated', 'virtual')
$entries = [System.Collections.Generic.List[object]]::new()

$startedAt = [DateTimeOffset]::Now
$runTimer = [System.Diagnostics.Stopwatch]::StartNew()
$scannedCount = 0
$checkedCount = 0
$updatedCount = 0
$addedCount = 0
$committedCount = 0
$pendingRestoredCount = 0
$updateAvailableCount = 0
$upToDateCount = 0
$skippedCount = 0
$changes = [System.Collections.Generic.List[object]]::new()
$warnings = [System.Collections.Generic.List[object]]::new()
$errors = [System.Collections.Generic.List[object]]::new()

$flagNames = [System.Collections.Generic.List[string]]::new()
if ($Update) { $flagNames.Add('Update') }
if ($ForceUpdate) { $flagNames.Add('ForceUpdate') }
if ($SkipUpdated) { $flagNames.Add('SkipUpdated') }
if ($ThrowError) { $flagNames.Add('ThrowError') }
if ($Commit) { $flagNames.Add('Commit') }
$reportOptions = [ordered]@{
    '应用'     = $App
    '目录'     = $Dir
    '分段'     = if ($Segment) { $Segment } else { '（全部）' }
    '版本过滤' = if ($Version) { $Version } else { '（无）' }
    '运行参数' = if ($flagNames.Count -gt 0) { $flagNames -join ', ' } else { '（仅检查）' }
}

function Get-CheckverRevision {
    try {
        $revision = @(& git -C $repoRoot rev-parse --short HEAD 2>$null)
        if ($LASTEXITCODE -eq 0 -and $revision) {
            return ($revision -join '').Trim()
        }
    }
    catch { }
    return ''
}

function Add-CheckverWarning {
    param([string]$App, [string]$Stage, [string]$Message)
    $script:warnings.Add([pscustomobject]@{ App = $App; Stage = $Stage; Message = $Message })
}

function Add-CheckverError {
    param([string]$App, [string]$Stage, [string]$Version, [string]$Message)
    $script:errors.Add([pscustomobject]@{ App = $App; Stage = $Stage; Version = $Version; Message = $Message })
}

function Add-CheckverChange {
    param([string]$App, [string]$Action, [string]$OldVersion, [string]$NewVersion, [string]$Notes = '')
    $script:changes.Add([pscustomobject]@{ App = $App; Action = $Action; OldVersion = $OldVersion; NewVersion = $NewVersion; Notes = $Notes })
}

function Invoke-CheckverSameVersionCommit {
    param([string]$App, [string]$File, [string]$Version)
    if (!(Test-CheckverManifestChanged -File $File)) { return }
    $isNew = -not (Test-CheckverManifestInHistory -File $File)
    if ($isNew) { $script:addedCount++ } else { $script:committedCount++ }
    Add-CheckverChange -App $App -Action $(if ($isNew) { 'added' } else { 'committed' }) -OldVersion $Version -NewVersion $Version -Notes ''
    $message = Get-CheckverCommitMessage -App $App -File $File -Version $Version
    Commit-CheckverManifest -App $App -File $File -Message $message
}

$startingRevision = Get-CheckverRevision

try {
    foreach ($file in $files) {
        $scannedCount++
        $appName = [System.IO.Path]::GetFileNameWithoutExtension($file.Name)
        try {
            $manifestNode = [Abyss.Checkver.Json.JsonParser]::ParseFile($file.FullName)
            $manifest = $manifestNode -as [Abyss.Checkver.Json.JObject]
            if ($null -eq $manifest) {
                $skippedCount++
                continue
            }
            $checkverNode = $manifest['checkver']
            if ($null -eq $checkverNode -or $checkverNode -is [Abyss.Checkver.Json.JNull]) {
                $skippedCount++
                continue
            }
            $checkver = $checkverNode -as [Abyss.Checkver.Json.JObject]
            if ($null -eq $checkver) {
                $skippedCount++
                continue
            }

            $currentVersion = $manifest.GetString('version') ?? ''
            if ($currentVersion -in $stateVersions) {
                $skippedCount++
                if (!$SkipUpdated) {
                    Write-Host ''
                    Write-Host "${appName}: " -NoNewline
                    Write-Host $currentVersion -ForegroundColor DarkGreen
                }
                continue
            }

            $checkedCount++
            $task = $pipeline.ResolveAsync($checkver, $manifest)
            $entries.Add([pscustomobject]@{
                    App            = $appName
                    File           = $file.FullName
                    Manifest       = $manifest
                    CurrentVersion = $currentVersion
                    Task           = $task
                })
        }
        catch {
            $message = $_.Exception.Message
            Add-CheckverError -App $appName -Stage 'manifest' -Version '' -Message $message
            if ($ThrowError) { throw }
            Write-Host ''
            Write-Host "${appName}: ${message}" -ForegroundColor Red
        }
    }

    foreach ($entry in $entries) {
        $app = $entry.App
        $expected = $entry.CurrentVersion
        $manifest = $entry.Manifest
        $stage = 'checkver'
        try {
            $outcome = $entry.Task.GetAwaiter().GetResult()
            if ($null -eq $outcome -or $null -eq $outcome.Result) {
                if ($outcome -and $outcome.FilteredByMax) {
                    $warningText = "$($outcome.Warning) Keeping $expected."
                    Write-Warning "${app}: $warningText"
                    Add-CheckverWarning -App $app -Stage 'checkver' -Message $warningText
                }
                $upToDateCount++
                continue
            }
            $result = $outcome.Result
            $ver = $result.Version
            $sameVersion = $ver -eq $expected
            $hasAutoupdate = $null -ne $manifest['autoupdate']
            $recoverPending = $sameVersion -and !$ForceUpdate -and $Update -and $hasAutoupdate -and
            [Abyss.Checkver.Update.ManifestPlaceholders]::HasPendingArchitecture($manifest)

            if ($sameVersion -and !$ForceUpdate -and $SkipUpdated -and !$recoverPending) {
                $upToDateCount++
                if ($Commit) {
                    $stage = 'commit'
                    Invoke-CheckverSameVersionCommit -App $app -File $entry.File -Version $ver
                }
                continue
            }

            if ($recoverPending) {
                $stage = 'update'
                $autoupdate = $manifest['autoupdate'] -as [Abyss.Checkver.Json.JObject]
                if ($null -eq $autoupdate) { throw "manifest.autoupdate must be an object" }
                $recoveryOutcome = $autoUpdateEngine.RecoverPendingAsync($manifest, $autoupdate, $result).GetAwaiter().GetResult()
                if (-not $recoveryOutcome.Changed) {
                    if (!$SkipUpdated) {
                        Write-Host ''
                        Write-Host "${app}: " -NoNewline
                        Write-Host $ver -ForegroundColor DarkGreen
                    }
                    $upToDateCount++
                    continue
                }
                Write-Host ''
                Write-Host "${app}: " -NoNewline
                Write-Host $ver -ForegroundColor DarkGreen -NoNewline
                Write-Host ' (pending architectures restored)' -ForegroundColor Cyan
                foreach ($warning in $recoveryOutcome.Warnings) {
                    Write-Warning "${app}: $warning"
                    Add-CheckverWarning -App $app -Stage 'update' -Message $warning
                }
                [Abyss.Checkver.Json.ManifestJson]::WriteFile($entry.File, $recoveryOutcome.Manifest)
                $pendingRestoredCount++
                Add-CheckverChange -App $app -Action 'pending-restored' -OldVersion $expected -NewVersion $ver -Notes ($recoveryOutcome.Warnings -join '; ')
                $stage = 'commit'
                Commit-CheckverManifest -App $app -File $entry.File -Message "${app}: Restore pending architectures for version $ver"
                continue
            }

            Write-Host ''
            Write-Host "${app}: " -NoNewline
            if ($sameVersion -and !$ForceUpdate) {
                Write-Host $ver -ForegroundColor DarkGreen
                $upToDateCount++
                if ($Commit) {
                    $stage = 'commit'
                    Invoke-CheckverSameVersionCommit -App $app -File $entry.File -Version $ver
                }
                continue
            }

            Write-Host $ver -ForegroundColor DarkRed -NoNewline
            Write-Host " (scoop version is $expected)" -NoNewline
            $updateAvailable = !$sameVersion
            if ($hasAutoupdate -and $updateAvailable) {
                Write-Host ' autoupdate available' -ForegroundColor Cyan
            }
            else {
                Write-Host ''
            }

            $didUpdate = $false
            $shouldUpdate = $Update -or $ForceUpdate
            if ($shouldUpdate -and $hasAutoupdate) {
                $stage = 'update'
                $autoupdate = $manifest['autoupdate'] -as [Abyss.Checkver.Json.JObject]
                if ($null -eq $autoupdate) { throw "manifest.autoupdate must be an object" }
                if ($ForceUpdate) { Write-Host 'Forcing autoupdate!' -ForegroundColor DarkMagenta }
                $updateOutcome = $autoUpdateEngine.ApplyAsync($manifest, $autoupdate, $result).GetAwaiter().GetResult()
                foreach ($warning in $updateOutcome.Warnings) {
                    Write-Warning "${app}: $warning"
                    Add-CheckverWarning -App $app -Stage 'update' -Message $warning
                }
                [Abyss.Checkver.Json.ManifestJson]::WriteFile($entry.File, $updateOutcome.Manifest)

                $isNew = -not (Test-CheckverManifestInHistory -File $entry.File)
                $action = if ($isNew) { 'added' } else { 'updated' }
                if ($isNew) { $addedCount++ } else { $updatedCount++ }
                Add-CheckverChange -App $app -Action $action -OldVersion $expected -NewVersion $ver -Notes ($updateOutcome.Warnings -join '; ')
                $commitMsg = if ($isNew) { "${app}: Add version $ver" } else { "${app}: Update to version $ver" }
                $stage = 'commit'
                Commit-CheckverManifest -App $app -File $entry.File -Message $commitMsg
                $didUpdate = $true
            }
            if (-not $didUpdate) {
                $updateAvailableCount++
            }
        }
        catch {
            $message = ConvertTo-CheckverReadableErrorMessage -Message $_.Exception.Message
            Add-CheckverError -App $app -Stage $stage -Version $expected -Message $message
            if ($ThrowError) { throw }
            Write-Host ''
            Write-Host "${app}: ${message}" -ForegroundColor Red
        }
    }
}
finally {
    $fetcher.Dispose()
    $runTimer.Stop()
    if ($LogDir) {
        try {
            $endingRevision = Get-CheckverRevision
            $reportPath = Write-CheckverReport -LogDir $LogDir -StartedAt $startedAt -Duration $runTimer.Elapsed `
                -Options $reportOptions -Scanned $scannedCount -Checked $checkedCount -Updated $updatedCount -Added $addedCount `
                -Committed $committedCount -PendingRestored $pendingRestoredCount -UpdateAvailable $updateAvailableCount `
                -UpToDate $upToDateCount -Skipped $skippedCount -Changes $changes.ToArray() -Errors $errors.ToArray() `
                -Warnings $warnings.ToArray() -StartingRevision $startingRevision -EndingRevision $endingRevision `
                -RetentionHours $LogRetentionHours
            Write-Host ''
            Write-Host "Report saved: $reportPath" -ForegroundColor Cyan
        }
        catch {
            Write-Warning "Failed to write checkver report: $($_.Exception.Message)"
        }
    }
}
