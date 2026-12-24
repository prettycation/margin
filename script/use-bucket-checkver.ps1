#Requires -Version 7.0
param([Parameter(Mandatory)][string]$ScoopHome)
$ErrorActionPreference = 'Stop'
# Official Scoop's auto-pr uses hub. Install it only when it is not on PATH.
if (!(Get-Command hub -CommandType Application -ErrorAction SilentlyContinue)) {
    scoop install hub
    if ($LASTEXITCODE -ne 0) { throw 'Unable to install hub for official Scoop auto-pr' }
}
if (!(Get-Command hub -CommandType Application -ErrorAction SilentlyContinue)) {
    throw 'Official Scoop auto-pr requires hub on PATH'
}
# Keep official auto-pr in charge of per-app commits and pushes.
$autoPrPath = Join-Path $ScoopHome 'bin\auto-pr.ps1'
$autoPr = Get-Content -LiteralPath $autoPrPath -Raw
$from = '. "$PSScriptRoot\checkver.ps1"'
$to = '& "$env:GITHUB_WORKSPACE\bin\checkver.ps1"'
if ([regex]::Matches($autoPr, [regex]::Escape($from)).Count -ne 2) {
    throw 'Official Scoop auto-pr checkver invocation changed; review the adapter'
}
$loop = 'hub diff --name-only | ForEach-Object {'
if ([regex]::Matches($autoPr, [regex]::Escape($loop)).Count -ne 1) {
    throw 'Official Scoop auto-pr commit loop changed; review the adapter'
}
$guardedLoop = @'
& "$env:GITHUB_WORKSPACE\script\assert-update-scope.ps1"
hub diff --name-only -- bucket/ | ForEach-Object {
'@
$autoPr = $autoPr.Replace($from, $to).Replace($loop, $guardedLoop)
[IO.File]::WriteAllText($autoPrPath, $autoPr, [Text.UTF8Encoding]::new($false))
Write-Host 'Official Scoop auto-pr is using the Abyss bucket checkver.'
