#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\..\util\version\1.ps1"

function Assert-True([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}
$root = Join-Path ([IO.Path]::GetTempPath()) ('margin-util-' + [guid]::NewGuid().ToString())
M-Ensure-Directory $root
$link = Join-Path $root 'link'
$target = Join-Path $root 'data'
try {
    Assert-True (M-Test-PathPrefix "$root\data\x" $root) 'Path prefix failed'
    Assert-True (!(M-Test-PathPrefix "$root-other\x" $root)) 'False path prefix'
    M-New-File "$target\settings.json" '{}'
    M-New-File "$target\settings.json" 'changed'
    Assert-True (([IO.File]::ReadAllText("$target\settings.json")) -eq '{}') 'Existing file changed'
    M-New-PersistLink -Path $link -Target $target
    M-New-PersistLink -Path $link -Target $target
    Assert-True (M-Test-LinkPointsTo $link $target) 'Junction target mismatch'
    Assert-True (Test-Path -LiteralPath "$link\settings.json") 'Junction inaccessible'
    $rejected = $false
    try { M-New-PersistLink -Path "$target\settings.json" -Target "$root\other" -Type File } catch { $rejected = $true }
    Assert-True $rejected 'Existing data was not protected'
    $rejected = $false
    try { M-Remove-PersistLink -Path $link -Target "$root\other" } catch { $rejected = $true }
    Assert-True $rejected 'Unrelated link was not protected'
    M-Remove-PersistLink -Path $link -Target $target
    Assert-True (!(Test-Path -LiteralPath $link)) 'Junction still exists'
    Assert-True (Test-Path -LiteralPath "$target\settings.json") 'Persisted data was deleted'
    M-Invoke-InstallerProcess -FilePath $env:ComSpec -ArgumentList @('/d', '/c', 'exit 0')
    $rejected = $false
    try { M-Invoke-InstallerProcess -FilePath $env:ComSpec -ArgumentList @('/d', '/c', 'exit 7') } catch { $rejected = $true }
    Assert-True $rejected 'Unexpected exit code accepted'
    Write-Host 'All margin utility smoke tests passed.'
} finally {
    if (M-Test-LinkPointsTo $link $target) { M-Remove-PersistLink -Path $link -Target $target }
    Remove-Item -LiteralPath $root -Recurse -Force
}
