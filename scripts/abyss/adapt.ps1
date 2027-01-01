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
Set-Text 'script/check/check-manifest.ps1' 'github.com/abgox/abyss/tree/main/' 'github.com/prettycation/margin/tree/master/'
Set-Text 'script/check/check-manifest.ps1' 'github.com/abgox/abyss/blob/main/' 'github.com/prettycation/margin/blob/master/'
# Accept qualified dependencies from both buckets and unqualified suggestions.
Set-Text 'schema/src/scoop-manifest.schema.json' '^abyss/' '^(?:margin|abyss)/'
Set-Text 'schema/src/scoop-manifest.schema.json' '^(?=abyss/|' '^(?=(?:margin|abyss)/|'
Set-Text 'schema/locale/en-US.json' 'in abyss, such as abyss/xxx.yyy' 'in margin or abyss, such as margin/xxx.yyy'
Set-Text 'schema/locale/en-US.json' 'Only app manifests from abyss or main may be suggested, e.g. abyss/xxx.yyy or xxx' 'Use an unqualified name or a margin/ or abyss/ prefix'
Set-Text 'schema/locale/zh-CN.json' '只能依赖 abyss 中的应用清单，如 abyss/xxx.yyy' '只能依赖 margin 或 abyss 中的应用清单，如 margin/xxx.yyy'
Set-Text 'schema/locale/zh-CN.json' '只能建议 abyss 或 main 中的应用清单，如 abyss/xxx.yyy 或 xxx' '建议项请使用包名，或添加 margin/ 或 abyss/ 前缀'
foreach ($language in 'en-US', 'zh-CN') {
    $file = "schema/locale/$language.json"
    Set-Text $file 'github.com/abgox/abyss/blob/main/schema/' 'github.com/prettycation/margin/blob/master/schema/'
}
