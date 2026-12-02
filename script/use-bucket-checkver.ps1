#Requires -Version 7.0
param([Parameter(Mandatory)][string]$ScoopHome)
$ErrorActionPreference = 'Stop'
# Adapt only the two version-check calls in the recovered original auto-pr.
$autoPrPath = Join-Path $ScoopHome 'bin\auto-pr.ps1'
$autoPr = Get-Content -LiteralPath $autoPrPath -Raw
$from = '. "$PSScriptRoot\checkver.ps1"'
$to = '& "$env:GITHUB_WORKSPACE\bin\checkver.ps1"'
if ([regex]::Matches($autoPr, [regex]::Escape($from)).Count -ne 2) {
    throw 'Recovered auto-pr checkver invocation changed; review the adapter'
}
[IO.File]::WriteAllText($autoPrPath, $autoPr.Replace($from, $to), [Text.UTF8Encoding]::new($false))
Write-Host 'Recovered auto-pr is using the Abyss bucket checkver.'
