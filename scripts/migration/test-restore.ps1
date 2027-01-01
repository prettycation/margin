#Requires -Version 7.0
# Exercise the CLI against a throwaway Scoop tree. No network or Scoop required.
param([switch]$Worker)

$ErrorActionPreference = 'Stop'
if (!$Worker) {
    & "$PSHOME\pwsh.exe" -NoProfile -File $PSCommandPath -Worker
    if ($LASTEXITCODE) { throw "Restore tests failed ($LASTEXITCODE)" }
    return
}

$restore = Resolve-Path "$PSScriptRoot\..\..\bin\scoop-restore.ps1"
$base = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$lab = Join-Path $base ("margin-restore-" + [guid]::NewGuid().ToString('N'))
$env:SCOOP = Join-Path $lab 'scoop'
$env:SCOOP_GLOBAL = Join-Path $lab 'global'
$env:XDG_CONFIG_HOME = Join-Path $lab 'config'
Set-Variable HOME -Value (Join-Path $lab 'user') -Force
$env:USERPROFILE = $HOME
$env:APPDATA = "$HOME\AppData\Roaming"
$env:LOCALAPPDATA = "$HOME\AppData\Local"
$env:ProgramData = "$lab\ProgramData"
$apps = Join-Path $env:SCOOP 'apps'
$persist = Join-Path $env:SCOOP 'persist'
$shared = Join-Path $persist '@abgox.abyss'
$index = Join-Path $persist '@abgox.abyss.targets'

function Assert-Result($Valid, $Reason) {
    if (!$Valid) { throw $Reason }
}
function Write-Fixture($Path, $Data) {
    [void][IO.Directory]::CreateDirectory((Split-Path $Path -Parent))
    [IO.File]::WriteAllText($Path, ($Data | ConvertTo-Json -Depth 8))
}
function Add-Fixture($Name, $Leaf, [switch]$V2, [switch]$Missing) {
    $dir = "$apps\$Name\1"
    $source = "$HOME\.config\$Leaf"
    $target = "$shared\.config\$Leaf"
    $declared = '$home\.config\' + $Leaf
    [void][IO.Directory]::CreateDirectory($target)
    Write-Fixture "$dir\scoop-install.json" @{ bucket = 'margin' }
    $manifest = @{ version = '1'; pre_install = 'throw "Unexpected install hook"' }
    if ($V2) {
        $manifest.abyss = @{ link = $declared }
        Write-Fixture "$dir\@abgox.abyss.json" @{
            version = 2
            links   = @{ directories = @(@{ path = $source; target = $target }); files = @() }
        }
    } else {
        $manifest.link = $declared
        [IO.File]::WriteAllText("$dir\abgox-abyss.json", '{"version":1}', [Text.Encoding]::Unicode)
        Write-Fixture "$dir\abgox-abyss-A-New-LinkDirectory.json" @{ LinkPaths = @($source); LinkTargets = @($target) }
    }
    Write-Fixture "$dir\scoop-manifest.json" $manifest
    if (!$Missing) { New-Item -ItemType Junction -Path $source -Target $target | Out-Null }
    return $dir
}
function Invoke-RestoreCheck($Expected, [string[]]$Options) {
    $output = & $restore --root $env:SCOOP @Options *>&1 | Out-String
    if ($LASTEXITCODE -ne $Expected) { throw "Unexpected exit code $LASTEXITCODE for $Options $output" }
    return $output
}

try {
    [void][IO.Directory]::CreateDirectory("$HOME\.config")
    $kitty = Add-Fixture 'ecstra.win-kitty' 'kitty'
    New-Item -ItemType Junction -Path "$apps\ecstra.win-kitty\current" -Target $kitty | Out-Null
    $snapshot = "$kitty\abgox-abyss-A-New-LinkDirectory.json"
    $before = (Get-FileHash $snapshot).Hash
    $state = "$kitty\@abgox.abyss.json"
    $meta = "$index\ecstra.win-kitty.json"
    $other = Add-Fixture 'demo.other' 'other'

    $output = Invoke-RestoreCheck 0 @('ecstra.win-kitty', '--align-v1', '--dry-run')
    Assert-Result ($output.Contains('Would create') -and !(Test-Path $state) -and !(Test-Path $index)) 'Preview wrote metadata or skipped kitty'
    $config = "$env:XDG_CONFIG_HOME\scoop\config.json"
    Write-Fixture $config @{ no_junction = '' }
    $null = Invoke-RestoreCheck 0 @('ecstra.win-kitty', '--align-v1')
    $saved = Get-Content $state -Raw | ConvertFrom-Json
    $metadata = Get-Content $meta -Raw | ConvertFrom-Json
    Assert-Result ($saved.version -eq 1 -and $saved.links.directories[0].target -eq "$shared\.config\kitty") 'Wrong state or dispatch version'
    Assert-Result ($metadata.targets[0].target -eq '.config\kitty' -and $metadata.targets[0].resolved -eq "$HOME\.config\kitty") 'Wrong shared target metadata'
    Assert-Result ((Get-FileHash $snapshot).Hash -eq $before -and !(Test-Path "$other\@abgox.abyss.json")) 'Changed legacy records or an unselected app'
    $output = Invoke-RestoreCheck 0 @('ecstra.win-kitty', '--align-v1')
    Assert-Result ($output.Contains('Keeping existing')) 'Repeated alignment rewrote state'

    [IO.File]::Delete($meta)
    $null = Invoke-RestoreCheck 0 @('ecstra.win-kitty', '--align-v1')
    Assert-Result (Test-Path $meta) 'Missing index was not repaired'
    New-Item -ItemType Junction -Path "$apps\demo.other\current" -Target $kitty | Out-Null
    Write-Fixture $config @{ no_junction = $true }
    $null = Invoke-RestoreCheck 0 @('demo.other', '--align-v1')
    Assert-Result (Test-Path "$other\@abgox.abyss.json") 'no_junction selection failed'
    Write-Fixture $config @{ no_junction = $false }

    $legacy = Add-Fixture 'demo.legacy' 'legacy' -Missing
    $new = Add-Fixture 'demo.v2' 'v2' -V2 -Missing
    $v2Hash = (Get-FileHash "$new\@abgox.abyss.json").Hash
    $null = Invoke-RestoreCheck 1 @('demo.legacy', '--align-v1')
    Assert-Result (!(Test-Path "$legacy\@abgox.abyss.json")) 'Recorded a missing link'
    $null = Invoke-RestoreCheck 0 @('demo.v2', '--align-v1')
    $null = Invoke-RestoreCheck 0 @('demo.legacy', 'demo.v2', '--dry-run')
    Assert-Result (!(Test-Path "$HOME\.config\legacy") -and !(Test-Path "$HOME\.config\v2")) 'Preview wrote links'
    $null = Invoke-RestoreCheck 0 @('demo.legacy', 'demo.v2')
    foreach ($leaf in 'legacy', 'v2') {
        Assert-Result ((Get-Item "$HOME\.config\$leaf").Target -eq "$shared\.config\$leaf") "Failed to restore $leaf"
    }
    Assert-Result ((Get-FileHash "$new\@abgox.abyss.json").Hash -eq $v2Hash) 'Modified v2 state'
    Assert-Result (!(Test-Path "$legacy\@abgox.abyss.json")) 'Ordinary restore unexpectedly aligned state'

    $bad = Add-Fixture 'demo.conflict' 'conflict' -Missing
    New-Item -ItemType Junction -Path "$HOME\.config\conflict" -Target "$shared\.config\kitty" | Out-Null
    $null = Invoke-RestoreCheck 1 @('demo.conflict', '--align-v1')
    $null = Invoke-RestoreCheck 1 @('demo.conflict')
    Assert-Result ((Get-Item "$HOME\.config\conflict").Target -eq "$shared\.config\kitty") 'Replaced an unrelated junction'
    Assert-Result (!(Test-Path "$bad\@abgox.abyss.json") -and !(Test-Path "$index\demo.conflict.json")) 'Recorded a wrong target'

    $partial = Add-Fixture 'demo.partial' 'partial'
    Write-Fixture "$partial\scoop-manifest.json" @{ link = @('$home\.config\partial', '$home\.config\missing') }
    $null = Invoke-RestoreCheck 1 @('demo.partial', '--align-v1')
    Assert-Result (!(Test-Path "$partial\@abgox.abyss.json")) 'Recorded an incomplete snapshot'
    $collision = Add-Fixture 'demo.collision' 'collision'
    Write-Fixture "$index\demo.collision.json" @{ app = 'another.app'; targets = @() }
    $null = Invoke-RestoreCheck 1 @('demo.collision', '--align-v1')
    Assert-Result (!(Test-Path "$collision\@abgox.abyss.json") -and (Get-Content "$index\demo.collision.json" -Raw).Contains('another.app')) 'Replaced a conflicting index'

    $escaped = Add-Fixture 'demo.escape' 'escape'
    New-Item -ItemType Junction -Path "$apps\demo.escape\current" -Target $partial | Out-Null
    $null = Invoke-RestoreCheck 1 @('demo.escape', '--align-v1')
    Assert-Result (!(Test-Path "$partial\@abgox.abyss.json") -and !(Test-Path "$escaped\@abgox.abyss.json")) 'Followed a current junction outside its app'

    $outside = Add-Fixture 'demo.outside' 'outside' -Missing
    Write-Fixture "$outside\abgox-abyss-A-New-LinkDirectory.json" @{ LinkPaths = @("$HOME\.config\outside"); LinkTargets = @("$lab\user") }
    $null = Invoke-RestoreCheck 1 @('demo.outside')
    $null = Invoke-RestoreCheck 1 @('demo.outside', '--align-v1')
    Assert-Result (!(Test-Path "$HOME\.config\outside") -and !(Test-Path "$outside\@abgox.abyss.json")) 'Accepted an unrelated target'
    $file = Add-Fixture 'demo.file' 'file' -Missing
    [IO.File]::WriteAllText("$HOME\.config\file", 'untouched')
    $null = Invoke-RestoreCheck 1 @('demo.file')
    Assert-Result ([IO.File]::ReadAllText("$HOME\.config\file") -eq 'untouched') 'Overwrote an existing file'

    # Substitute Scoop's registry helpers with in-memory commands scoped to this worker.
    $stub = "$apps\scoop\current\lib"
    [void][IO.Directory]::CreateDirectory($stub)
    [IO.File]::WriteAllLines("$stub\system.ps1", [string[]]@(
        'function Get-EnvVar($Name, [switch]$Global) { return $global:fakeRegistry[$Name] }'
        'function Set-EnvVar($Name, $Value, [switch]$Global) { $global:fakeRegistry[$Name] = $Value }'
    ))
    $global:fakeRegistry = @{ PATH = '%USERPROFILE%\existing' }
    $envDir = "$apps\demo.env\1"
    Write-Fixture "$envDir\scoop-install.json" @{ bucket = 'margin' }
    Write-Fixture "$envDir\scoop-manifest.json" @{
        abyss = @{ env = @{
            path = '$HOME\.local\bin'
            shared = @{ DEMO_TOOL = @{ value = '$HOME\.local' } }
        } }
    }
    Write-Fixture "$envDir\@abgox.abyss.json" @{ version = 2; env = @{ paths = @("$HOME\other") } }
    $output = Invoke-RestoreCheck 1 @('demo.env', '--dry-run')
    Assert-Result ($output.Contains('saved PATH differs') -and $global:fakeRegistry.Count -eq 1) 'Accepted a conflicting PATH snapshot'
    Write-Fixture "$envDir\@abgox.abyss.json" @{ version = 2; env = @{ paths = @("$HOME\.local\bin") } }
    $null = Invoke-RestoreCheck 0 @('demo.env', '--dry-run')
    Assert-Result ($global:fakeRegistry.Count -eq 1 -and $global:fakeRegistry.PATH -eq '%USERPROFILE%\existing') 'Preview changed variables'
    $null = Invoke-RestoreCheck 0 @('demo.env')
    $null = Invoke-RestoreCheck 0 @('demo.env')
    Assert-Result ($global:fakeRegistry.PATH -eq "%USERPROFILE%\existing;$HOME\.local\bin" -and $global:fakeRegistry.DEMO_TOOL -eq "$HOME\.local") 'Failed to preserve or deduplicate PATH'
    $global:fakeRegistry.DEMO_TOOL = 'other'
    $null = Invoke-RestoreCheck 1 @('demo.env')
    Assert-Result ($global:fakeRegistry.DEMO_TOOL -eq 'other') 'Overwrote a conflicting variable'

    Write-Host 'Restore and v1 metadata tests passed.'
} finally {
    $resolved = [IO.Path]::GetFullPath($lab)
    if ((Split-Path $resolved -Parent) -eq $base -and (Split-Path $resolved -Leaf) -match '^margin-restore-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
