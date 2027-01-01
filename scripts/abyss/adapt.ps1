# Apply the bucket identity without renaming the Abyss protocol or shared storage.
param([Parameter(Mandatory)][string]$Root)
$ErrorActionPreference = 'Stop'

function Set-Text([string]$File, [string]$Before, [string]$After) {
    $path = Join-Path $Root $File
    $text = [IO.File]::ReadAllText($path)
    if (!$text.Contains($Before)) { throw "Upstream changed the anchor in $File ($Before)" }
    $bom = [IO.File]::ReadAllBytes($path)[0] -eq 239
    [IO.File]::WriteAllText($path, $text.Replace($Before, $After), [Text.UTF8Encoding]::new($bom))
}

foreach ($file in @(
    'util/version/1/core.ps1', 'util/test/update.Tests.ps1', 'util/test/fixtures/v1-align-harness.ps1',
    'util/version/2/locale/en-US.json', 'util/version/2/locale/zh-CN.json',
    '.vscode/scoop-manifest.code-snippets', 'schema/src/scoop-manifest.schema.json'
)) {
    Set-Text $file "'abyss'" "'margin'"
}
Set-Text 'util/version/2/internal/core.ps1' "if (`$Bucket -eq 'abyss')" "if (`$Bucket -eq 'margin')"
Set-Text 'util/test/core.Tests.ps1' "-Bucket 'abyss'" "-Bucket 'margin'"
Set-Text 'bin/auto-pr.ps1' 'abgox/abyss:main' 'prettycation/margin:master'
foreach ($language in 'en-US', 'zh-CN') {
    $file = "schema/locale/$language.json"
    Set-Text $file 'github.com/abgox/abyss/blob/main/schema/' 'github.com/prettycation/margin/blob/master/schema/'
}
