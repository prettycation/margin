#Requires -Version 7.7

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..' 'load.ps1')
if (-not ('Abyss.Checkver.Tests.StubHttpHandler' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'StubHttpHandler.cs')
}

$script:failures = [System.Collections.Generic.List[string]]::new()
$script:passed = 0

function Assert-Equal($expected, $actual, [string]$message) {
    if ($expected -cne $actual) {
        $script:failures.Add("$message`n  expected: $expected`n  actual:   $actual")
    }
    else {
        $script:passed++
    }
}

function Assert-True($condition, [string]$message) {
    if (-not $condition) {
        $script:failures.Add($message)
    }
    else {
        $script:passed++
    }
}

function Get-JsonKeys($Node, [string]$Path = '') {
    $current = $Node
    if ($Path) {
        foreach ($part in $Path.Split('.')) {
            $current = $current[$part]
        }
    }
    return (@($current.Properties | ForEach-Object { $_.Key }) -join ',')
}

# TemplateEngine
$vars = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
$vars['version'] = '1.2.3'
$vars['match.tag'] = 'v1.2.3'
$vars['empty'] = ''
Assert-Equal 'https://x/v1.2.3/v1.2.3' ([Abyss.Checkver.Core.TemplateEngine]::Render('https://x/v{{ version }}/{{match.tag}}', $vars)) 'template standard/spaceless forms'
Assert-Equal 'a-b' ([Abyss.Checkver.Core.TemplateEngine]::Render('a-{{ empty }}b', $vars)) 'template empty known value'
Assert-Equal '{literal}' ([Abyss.Checkver.Core.TemplateEngine]::Render('{literal}', $vars)) 'template single braces preserved'
Assert-Equal '{{nope}' ([Abyss.Checkver.Core.TemplateEngine]::Render('{{nope}', $vars)) 'template unmatched preserved'
$threw = $false
try { [Abyss.Checkver.Core.TemplateEngine]::Render('{{ missing }}', $vars) | Out-Null } catch { $threw = $true }
Assert-True $threw 'template unknown variable throws'

# VersionHelper
$views = [Abyss.Checkver.Core.VersionHelper]::CreateVersionViews('3.7.1.2-rc.1')
Assert-Equal '3.7.1.2-rc.1' $views['version'] 'version view full'
Assert-Equal '3' $views['version.major'] 'version view major'
Assert-Equal '2' $views['version.build'] 'version view build'
Assert-Equal 'rc.1' $views['version.pre'] 'version view pre'
Assert-Equal '3.7.1.2.rc.1' $views['version.dot'] 'version view dot'
Assert-Equal '3712rc1' $views['version.clean'] 'version view clean'
Assert-Equal '3.7.1' $views['version.head'] 'version view head'
Assert-True ([Abyss.Checkver.Core.VersionHelper]::Compare('1.2.3', '1.2.3-beta') -gt 0) 'version compare release > prerelease'
Assert-True ([Abyss.Checkver.Core.VersionHelper]::Compare('1.10.0', '1.9.0') -gt 0) 'version compare numeric segments'
Assert-True ([Abyss.Checkver.Core.VersionHelper]::IsLessOrEqualMax('25.9.1', '25')) 'max precision allows prefix'
Assert-True (-not [Abyss.Checkver.Core.VersionHelper]::IsLessOrEqualMax('25.9.1', '25.6')) 'max precision filters higher minor'
Assert-True (-not [Abyss.Checkver.Core.VersionHelper]::IsLessOrEqualMax('26.0.0', '25.6')) 'max precision filters higher major'
Assert-True ([Abyss.Checkver.Core.VersionHelper]::IsLessOrEqualMax('25.6.7', '25.6.8')) 'max precision exact within'

# JSON model / formatter
$json = @'
{
    "z": 1,
    "a": ["x"],
    "nested": {"k": "\u4e2d\u6587", "b": true},
    "emptyArray": []
}
'@
$node = [Abyss.Checkver.Json.JsonParser]::Parse($json)
$output = [Abyss.Checkver.Json.PrettyJsonWriter]::Write($node, $false)
$unicode = [string][char]0x4E2D + [string][char]0x6587
$expected = @'
{
  "z": 1,
  "a": [
    "x"
  ],
  "nested": {
    "k": "__UNICODE__",
    "b": true
  },
  "emptyArray": []
}
'@.Replace('__UNICODE__', $unicode)
Assert-Equal $expected $output 'json pretty writer 2-space/order/no-flatten'
Assert-True (-not $output.Contains("`r")) 'json pretty writer LF only'

# ManifestJson sorting
$manifestUnsorted = @'
{
  "post_install": [
    "if (!$bucket) { $bucket = 'abyss' }",
    ". $bucketsdir\\$bucket\\util\\_.ps1",
    "A-Complete-Install"
  ],
  "unknown": {"z": 1, "a": 2},
  "abyss": {"update": {"hold": true, "deny": true}, "admin": true, "command": "x"},
  "license": {"url": "u", "identifier": "MIT"},
  "version": "1.0.0"
}
'@
$manifestSorted = [Abyss.Checkver.Json.ManifestJson]::Write([Abyss.Checkver.Json.JsonParser]::Parse($manifestUnsorted), $false)
$expectedManifestSorted = @'
{
  "version": "1.0.0",
  "license": {
    "identifier": "MIT",
    "url": "u"
  },
  "abyss": {
    "command": "x",
    "admin": true,
    "update": {
      "deny": true,
      "hold": true
    }
  },
  "post_install": [
    "if (!$bucket) { $bucket = 'abyss' }",
    ". $bucketsdir\\$bucket\\util\\_.ps1",
    "A-Complete-Install"
  ],
  "unknown": {
    "z": 1,
    "a": 2
  }
}
'@
Assert-Equal $expectedManifestSorted $manifestSorted 'manifest json sorting/formatting'

# ManifestJson nested official fields and free-form maps
$nestedManifest = '{"env_set":{"Z":"2","A":"1"},"suggest":{"Z":"Vendor.Z","A":"Vendor.A"},"abyss":{"env":{"shared":{"Z_VAR":{"owner":["A","B"],"value":"z"},"A_VAR":{"owner":["A","B"],"value":"a"}},"path":"p"}},"checkver":{"source":{"headers":{"X-B":"2","X-A":"1"},"userAgent":"ua","target":"finalUrl","render":"browser","url":"u","locale":"en-US","ext":"msi","id":"Vendor.App","type":"winget"},"assets":{"Z":{"url":"u","name":"n"},"A":"n"},"variables":{"Z":{"transforms":[{"replace":"r","regex":"x"}],"replace":"r","regex":"x","from":"f"}}},"autoupdate":{"abyss":{"update":{"hold":true,"deny":true}},"notes":"n","persist":"p","env_set":{"Z":"2","A":"1"},"architecture":{"64bit":{"shortcuts":"s","env_add_path":"p","extract_dir":"e","bin":"b","url":"u"}}}}'
$nestedSorted = [Abyss.Checkver.Json.ManifestJson]::Sort([Abyss.Checkver.Json.JsonParser]::Parse($nestedManifest))
Assert-Equal 'Z,A' (Get-JsonKeys $nestedSorted 'env_set') 'manifest sort keeps free-form env_set keys'
Assert-Equal 'Z,A' (Get-JsonKeys $nestedSorted 'suggest') 'manifest sort keeps free-form suggest keys'
Assert-Equal 'shared,path' (Get-JsonKeys $nestedSorted 'abyss.env') 'manifest sort orders abyss.env fields'
Assert-Equal 'Z_VAR,A_VAR' (Get-JsonKeys $nestedSorted 'abyss.env.shared') 'manifest sort keeps free-form shared variable keys'
Assert-Equal 'value,owner' (Get-JsonKeys $nestedSorted 'abyss.env.shared.Z_VAR') 'manifest sort orders shared variable fields'
Assert-Equal 'type,id,ext,locale,url,target,render,userAgent,headers' (Get-JsonKeys $nestedSorted 'checkver.source') 'manifest sort orders all checkver source fields'
Assert-Equal 'X-B,X-A' (Get-JsonKeys $nestedSorted 'checkver.source.headers') 'manifest sort keeps free-form http headers'
Assert-Equal 'Z,A' (Get-JsonKeys $nestedSorted 'checkver.assets') 'manifest sort keeps free-form asset names'
Assert-Equal 'name,url' (Get-JsonKeys $nestedSorted 'checkver.assets.Z') 'manifest sort orders asset entry fields'
Assert-Equal 'Z' (Get-JsonKeys $nestedSorted 'checkver.variables') 'manifest sort keeps free-form variable names'
Assert-Equal 'from,regex,replace,transforms' (Get-JsonKeys $nestedSorted 'checkver.variables.Z') 'manifest sort orders variable definition fields'
$transformEntry = $nestedSorted['checkver']['variables']['Z']['transforms'][0]
Assert-Equal 'regex,replace' (Get-JsonKeys $transformEntry) 'manifest sort orders transform entry fields'

# Git hosts normalization/auth
$handler = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handler.Add('https://api.github.com/repos/acme/app/releases/latest', @'
{
  "tag_name": "v1.2.3",
  "name": "App 1.2.3",
  "draft": false,
  "prerelease": false,
  "published_at": "2026-01-02T03:04:05Z",
  "assets": [
    { "name": "app-1.2.3-x64.zip", "browser_download_url": "https://github.com/acme/app/releases/download/v1.2.3/app-1.2.3-x64.zip", "size": 123, "digest": "sha256:abcd" }
  ]
}
'@)
$handler.Add('https://api.github.com/repos/acme/app/commits?per_page=100&sha=main&path=README.md', @'
[
  {
    "sha": "abcdef1234567890",
    "commit": {
      "message": "docs: update",
      "author": { "name": "Alice", "date": "2026-01-02T03:04:05Z" },
      "committer": { "name": "Alice", "date": "2026-01-02T03:05:06Z" }
    }
  }
]
'@)
$env:GITHUB_TOKEN = 'ghp_test'
try {
    $fetcher = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handler)
    $github = [Abyss.Checkver.Sources.Git.Hosts.GitHubHost]::new($fetcher)
    $releases = $github.GetReleasesAsync('acme/app', [Abyss.Checkver.Sources.Git.GitChannel]::Latest).GetAwaiter().GetResult()
    Assert-Equal 1 $releases.Count 'github latest release count'
    Assert-Equal 'v1.2.3' $releases[0].Tag 'github release tag'
    Assert-Equal 1 $releases[0].Assets.Count 'github release asset count'
    Assert-Equal 'sha256:abcd' $releases[0].Assets[0].Digest 'github asset digest'
    Assert-Equal 'Bearer ghp_test' $handler.Requests[0].Authorization 'github auth header'
    Assert-Equal '2022-11-28' $handler.Requests[0].GitHubApiVersion 'github api version header'
    $commits = $github.GetCommitsAsync('acme/app', 'main', [string[]]@('README.md')).GetAwaiter().GetResult()
    Assert-Equal 1 $commits.Count 'github commit count'
    Assert-Equal 'abcdef1' $commits[0].ShortSha 'github short sha'
    Assert-Equal 'Alice' $commits[0].Author 'github commit author'
    $fetcher.Dispose()
}
finally {
    Remove-Item Env:GITHUB_TOKEN -ErrorAction SilentlyContinue
}

# GitSource config + SourceResult
$fetcherSource = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handler)
try {
    $configNode = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"git","host":"github","repo":"acme/app","mode":"release","channel":"latest"}')
    $configObj = $configNode -as [Abyss.Checkver.Json.JObject]
    $gitSource = [Abyss.Checkver.Sources.Git.GitSource]::Create($configObj, $fetcherSource)
    $sourceResult = $gitSource.FetchAsync($configObj).GetAwaiter().GetResult()
    Assert-Equal 1 $sourceResult.Items.Count 'git source release item count'
    $releaseItem = $sourceResult.Items[0]
    Assert-Equal 'v1.2.3' $releaseItem.Value 'git source release value'
    Assert-Equal 'v1.2.3' $releaseItem.Data.GetString('tag') 'git source release data tag'
    Assert-Equal 1 $releaseItem.Data.GetArray('assets').Count 'git source asset count'
    Assert-Equal 'acme/app' $releaseItem.Variables['git.repo'] 'git source repo variable'
    Assert-Equal 'v1.2.3' $releaseItem.Variables['git.tag'] 'git source tag variable'
    Assert-Equal 'https://github.com/acme/app/releases/download/v1.2.3' $releaseItem.Variables['git.releaseBase'] 'git source release base variable'

    $commitConfigNode = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"git","host":"github","repo":"acme/app","mode":"commit","branch":"main","path":["README.md"]}')
    $commitConfig = $commitConfigNode -as [Abyss.Checkver.Json.JObject]
    $commitResult = $gitSource.FetchAsync($commitConfig).GetAwaiter().GetResult()
    Assert-Equal 1 $commitResult.Items.Count 'git source commit count'
    $commitItem = $commitResult.Items[0]
    Assert-Equal '2026.01.02.030506' $commitItem.Value 'git source commit formatted value'
    Assert-Equal 'abcdef1234567890' $commitItem.Variables['git.sha'] 'git source commit sha variable'
    Assert-Equal 'abcdef1' $commitItem.Variables['git.shortSha'] 'git source commit short sha variable'

    $invalidConfigNode = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"git","repo":"acme/app","mode":"release"}')
    $invalidConfig = $invalidConfigNode -as [Abyss.Checkver.Json.JObject]
    $sourceInvalid = $false
    try { $gitSource.FetchAsync($invalidConfig).GetAwaiter().GetResult() | Out-Null } catch { $sourceInvalid = $true }
    Assert-True $sourceInvalid 'git source rejects positive release without channel/tag'
}
finally {
    $fetcherSource.Dispose()
}

# JSONPath / Extractor / Selector
$jsonPathRoot = [Abyss.Checkver.Json.JsonParser]::Parse('{"data":{"windows-amd64-default":{"versionName":"1.2.3"},"list":[{"lts":false,"version":"1.0"},{"lts":"x","version":"1.1"}]},"assets":[{"name":"a.zip","updated_at":"2026-01-01"},{"name":"b.zip","updated_at":"2026-02-02"}]}')
$jp1 = [Abyss.Checkver.Extract.JsonPathEvaluator]::EvaluateTextValues($jsonPathRoot, '$.data.windows-amd64-default.versionName')
Assert-Equal '1.2.3' $jp1[0] 'jsonpath hyphen key'
$jp2 = [Abyss.Checkver.Extract.JsonPathEvaluator]::EvaluateTextValues($jsonPathRoot, '$..[?(@.lts != false)].version')
Assert-Equal '1.1' $jp2[0] 'jsonpath recursive filter'
$jp3 = [Abyss.Checkver.Extract.JsonPathEvaluator]::EvaluateTextValues($jsonPathRoot, '$.assets[?(@.name == ''b.zip'')].updated_at')
Assert-Equal '2026-02-02' $jp3[0] 'jsonpath array filter'

$extractItem = [Abyss.Checkver.Core.SourceItem]::new()
$extractItem.Value = 'desktop-v1.2.3'
$extractConfigNode = [Abyss.Checkver.Json.JsonParser]::Parse('{"regex":"desktop-(?<version>.+)"}')
$extractConfig = [Abyss.Checkver.Extract.ExtractConfig]::Parse(($extractConfigNode -as [Abyss.Checkver.Json.JObject]))
$extracted = [Abyss.Checkver.Extract.Extractor]::Extract($extractItem, $extractConfig)
Assert-Equal 1 $extracted.Count 'extract regex candidate count'
Assert-Equal '1.2.3' $extracted[0].Version 'extract regex normalized version'
Assert-Equal 'v1.2.3' $extracted[0].Variables['match.version'] 'extract regex match.version'

$selectionCandidates = [System.Collections.Generic.List[Abyss.Checkver.Core.Candidate]]::new()
foreach ($v in '1.0.0', '2.0.0', '3.0.0') {
    $c = [Abyss.Checkver.Core.Candidate]::new()
    $c.Version = $v
    $selectionCandidates.Add($c)
}
Assert-True ([Abyss.Checkver.Core.VersionHelper]::IsVersionLike('1.2.3')) 'version like accepts numeric version'
Assert-True ([Abyss.Checkver.Core.VersionHelper]::IsVersionLike('v1.2.3')) 'version like accepts v-prefixed numeric version'
Assert-True (-not [Abyss.Checkver.Core.VersionHelper]::IsVersionLike('releases-xxx')) 'version like rejects non-numeric tag'
Assert-True (-not [Abyss.Checkver.Core.VersionHelper]::IsVersionLike('release-1.2.3')) 'version like rejects prefixed tag'
Assert-True (-not [Abyss.Checkver.Core.VersionHelper]::IsVersionLike('r42')) 'version like rejects non-numeric legacy version'
Assert-True ([Abyss.Checkver.Core.VersionHelper]::HasValidVersionChars('r42')) 'version chars allow letters and digits'
Assert-True (-not [Abyss.Checkver.Core.VersionHelper]::HasValidVersionChars('release 1')) 'version chars reject spaces'

# PeVersionInfo / installer source
$peStringsBytes = [Convert]::FromBase64String('TVoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABQRQAATAEBAAAAAAAAAAAAAAAAAOAAAgALAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAHABAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAC5yc3JjAAAAcAEAAAAQAABwAQAAAAIAAAAAAAAAAAAAAAAAAEAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAEAAAABgAAIAAAAAAAAAAAAAAAAAAAAEAAQAAADAAAIAAAAAAAAAAAAAAAAAAAAEACQQAAEgAAIAAAAAAAAAAAAAAAAAAAAEACQQAAGAAAABwEAAAAAEAAAAAAAAAAAAAAAE0AAAAVgBTAF8AVgBFAFIAUwBJAE8ATgBfAEkATgBGAE8AAAAAAL0E7/4AAAEACAAJAAYABwAIAAkABgAHAD8AAAAAAAAABAAEAAAAAAAAAAAAAAAAAAAAAACkAAAAAQBTAHQAcgBpAG4AZwBGAGkAbABlAEkAbgBmAG8AAACAAAAAAQAwADQAMAA5ADAANABiADAAAAAsAAYAAQBGAGkAbABlAFYAZQByAHMAaQBvAG4AAAAAADEALgAyAC4AMwAAADwACwABAFAAcgBvAGQAdQBjAHQAVgBlAHIAcwBpAG8AbgAAADEALgAyAC4AMwAtAGIAZQB0AGEAAAAAAA==')
$peFixedBytes = [Convert]::FromBase64String('TVoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABQRQAATAEBAAAAAAAAAAAAAAAAAOAAAgALAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAAAAAABAAAMwAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAC5yc3JjAAAAzAAAAAAQAADMAAAAAAIAAAAAAAAAAAAAAAAAAEAAAEAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAEAEAAAABgAAIAAAAAAAAAAAAAAAAAAAAEAAQAAADAAAIAAAAAAAAAAAAAAAAAAAAEACQQAAEgAAIAAAAAAAAAAAAAAAAAAAAEACQQAAGAAAABwEAAAXAAAAAAAAAAAAAAAXAA0AAAAVgBTAF8AVgBFAFIAUwBJAE8ATgBfAEkATgBGAE8AAAAAAL0E7/4AAAEACAAJAAYABwAIAAkABgAHAD8AAAAAAAAABAAEAAAAAAAAAAAAAAAAAAAAAAA=')
$peStringsInfo = [Abyss.Checkver.Sources.PeVersionInfo]::Read($peStringsBytes)
Assert-Equal '1.2.3' $peStringsInfo.FileVersion 'pe version info reads FileVersion string'
Assert-Equal '1.2.3-beta' $peStringsInfo.ProductVersion 'pe version info reads ProductVersion string'
$peFixedInfo = [Abyss.Checkver.Sources.PeVersionInfo]::Read($peFixedBytes)
Assert-Equal '9.8.7.6' $peFixedInfo.FileVersion 'pe version info falls back to fixed FileVersion'
Assert-Equal '9.8.7.6' $peFixedInfo.ProductVersion 'pe version info falls back to fixed ProductVersion'
Assert-True ($null -eq [Abyss.Checkver.Sources.PeVersionInfo]::Read([byte[]]@(1, 2, 3))) 'pe version info rejects invalid payload'

$handlerInstaller = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handlerInstaller.AddBytes('https://example.com/app.exe', $peStringsBytes)
$fetcherInstaller = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handlerInstaller)
try {
    $installerSource = [Abyss.Checkver.Sources.InstallerSource]::new($fetcherInstaller)
    $installerConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"installer","url":"https://example.com/app.exe"}')
    $installerResult = $installerSource.FetchAsync(($installerConfig -as [Abyss.Checkver.Json.JObject]), [System.Threading.CancellationToken]::None).GetAwaiter().GetResult()
    Assert-Equal '1.2.3' $installerResult.Items[0].Value 'installer source uses cross-platform version parser'
    Assert-Equal '1.2.3' $installerResult.Items[0].Variables['installer.fileVersion'] 'installer source records file version variable'
    Assert-Equal '1.2.3-beta' $installerResult.Items[0].Variables['installer.productVersion'] 'installer source records product version variable'
}
finally {
    $fetcherInstaller.Dispose()
}

$selectConfigNode = [Abyss.Checkver.Json.JsonParser]::Parse('{"max":"2","pick":"last"}')
$selectConfig = [Abyss.Checkver.Extract.SelectConfig]::Parse(($selectConfigNode -as [Abyss.Checkver.Json.JObject]))
$selectedOutcome = [Abyss.Checkver.Extract.CandidateSelector]::Select($selectionCandidates, $selectConfig, $false)
Assert-Equal '1.0.0' $selectedOutcome.Candidate.Version 'select max filter + pick last'
$filteredConfigNode = [Abyss.Checkver.Json.JsonParser]::Parse('{"max":"0.5"}')
$filteredOutcome = [Abyss.Checkver.Extract.CandidateSelector]::Select($selectionCandidates, [Abyss.Checkver.Extract.SelectConfig]::Parse(($filteredConfigNode -as [Abyss.Checkver.Json.JObject])), $false)
Assert-True $filteredOutcome.FilteredByMax 'select max filters all'

# CheckverPipeline integration
$fetcherPipeline = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handler)
try {
    $pipeline = [Abyss.Checkver.Core.CheckverPipeline]::new($fetcherPipeline)
    $checkverConfig = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "source": { "type": "git", "host": "github", "repo": "acme/app", "mode": "release", "channel": "latest" },
  "extract": { "jsonpath": "$.assets[*].name", "regex": "^app-(?<assetVersion>[\\d.]+)-x64\\.zip$" },
  "assets": {
    "x64": "^app-.*-x64\\.zip$",
    "arm64": "^app-.*-arm64\\.zip$"
  },
  "variables": {
    "shortVersion": { "from": "{{ version }}", "transforms": [ { "regex": "^(\\d+\\.\\d+).*$", "replace": "$1" } ] },
    "assetName": "{{ assets.x64.name }}"
  }
}
'@)
    $pipelineOutcome = $pipeline.ResolveAsync(($checkverConfig -as [Abyss.Checkver.Json.JObject])).GetAwaiter().GetResult()
    Assert-Equal '1.2.3' $pipelineOutcome.Result.Version 'pipeline version'
    Assert-Equal 'https://github.com/acme/app/releases/download/v1.2.3/app-1.2.3-x64.zip' $pipelineOutcome.Result.Variables['assets.x64.url'] 'pipeline asset url'
    Assert-True $pipelineOutcome.Result.MissingAssets.Contains('arm64') 'pipeline records missing asset selector'
    Assert-Equal '1.2' $pipelineOutcome.Result.Variables['shortVersion'] 'pipeline variable transforms'
    Assert-Equal 'app-1.2.3-x64.zip' $pipelineOutcome.Result.Variables['assetName'] 'pipeline variable asset reference'
}
finally {
    $fetcherPipeline.Dispose()
}

$handlerDefaultExtract = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handlerDefaultExtract.Add('https://api.github.com/repos/acme/weird/releases/latest', '{"tag_name":"releases-xxx","name":"Weird","draft":false,"prerelease":false,"published_at":"2026-01-01T00:00:00Z","assets":[]}')
$fetcherDefaultExtract = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handlerDefaultExtract)
try {
    $pipelineDefaultExtract = [Abyss.Checkver.Core.CheckverPipeline]::new($fetcherDefaultExtract)
    $defaultExtractConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"source":{"type":"git","host":"github","repo":"acme/weird","mode":"release","channel":"latest"}}')
    $defaultExtractThrew = $false
    $defaultExtractMessage = ''
    try {
        $null = $pipelineDefaultExtract.ResolveAsync(($defaultExtractConfig -as [Abyss.Checkver.Json.JObject])).GetAwaiter().GetResult()
    }
    catch {
        $defaultExtractThrew = $true
        $defaultExtractMessage = $_.Exception.Message
    }
    Assert-True $defaultExtractThrew 'default extract rejects non-version tag'
    Assert-True ($defaultExtractMessage -match 'Default extraction produced non-version value') 'default extract non-version error message'
    Assert-True ($defaultExtractMessage -match 'checkver\.extract\.regex') 'default extract error suggests explicit extract'
}
finally {
    $fetcherDefaultExtract.Dispose()
}

$handlerDefaultRegex = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handlerDefaultRegex.Add('https://example.com/version.txt', 'v1.2.3')
$fetcherDefaultRegex = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handlerDefaultRegex)
try {
    $pipelineDefaultRegex = [Abyss.Checkver.Core.CheckverPipeline]::new($fetcherDefaultRegex)
    $defaultRegexConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"source":{"type":"http","url":"https://example.com/version.txt"},"extract":{"regex":"(?:[vV]\\.?)?([\\w.+\\-]+\\d[\\w.+\\-]*)"}}')
    $defaultRegexOutcome = $pipelineDefaultRegex.ResolveAsync(($defaultRegexConfig -as [Abyss.Checkver.Json.JObject])).GetAwaiter().GetResult()
    Assert-Equal '1.2.3' $defaultRegexOutcome.Result.Version 'explicit default regex config extracts version'
}
finally {
    $fetcherDefaultRegex.Dispose()
}

$handler2 = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handler2.Add('https://gitlab.com/api/v4/projects/acme%2Fapp/releases?per_page=100', @'
[
  {
    "tag_name": "v2.0.0-rc1",
    "name": "RC",
    "released_at": "2026-02-01T00:00:00Z",
    "assets": { "links": [ { "name": "app.exe", "direct_asset_url": "https://gitlab.com/a/app.exe" } ] }
  },
  {
    "tag_name": "v1.0.0",
    "name": "Stable",
    "released_at": "2026-01-01T00:00:00Z",
    "assets": { "links": [ { "name": "app.zip", "direct_asset_url": "https://gitlab.com/a/app.zip" } ] }
  }
]
'@)
$env:GITLAB_TOKEN = 'glpat_test'
try {
    $fetcher2 = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handler2)
    $gitlab = [Abyss.Checkver.Sources.Git.Hosts.GitLabHost]::new($fetcher2)
    $glReleases = $gitlab.GetReleasesAsync('acme/app', [Abyss.Checkver.Sources.Git.GitChannel]::Stable).GetAwaiter().GetResult()
    Assert-Equal 1 $glReleases.Count 'gitlab stable release count'
    Assert-Equal 'v1.0.0' $glReleases[0].Tag 'gitlab stable tag'
    Assert-Equal 'https://gitlab.com/a/app.zip' $glReleases[0].Assets[0].Url 'gitlab asset url'
    Assert-Equal 'glpat_test' $handler2.Requests[0].PrivateToken 'gitlab private-token header'
    $fetcher2.Dispose()
}
finally {
    Remove-Item Env:GITLAB_TOKEN -ErrorAction SilentlyContinue
}

$handler3 = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handler3.Add('https://codeberg.org/api/v1/repos/acme/app/releases?limit=50', @'
[
  {
    "tag_name": "v1.0.0",
    "name": "Stable",
    "draft": false,
    "prerelease": false,
    "published_at": "2026-01-01T00:00:00Z",
    "assets": [ { "name": "app.zip", "browser_download_url": "https://codeberg.org/a/app.zip", "size": 42 } ]
  }
]
'@)
$handler3.Add('https://gitee.com/api/v5/repos/acme/app/releases?per_page=100', @'
{
  "data": [
    { "tag_name": "v1.0.0", "name": "Stable", "prerelease": false, "created_at": "2026-01-01T00:00:00Z",
      "assets": [ { "name": "app.zip", "browser_download_url": "https://gitee.com/a/app.zip", "size": 42 } ] }
  ]
}
'@)
$handler3.Add('https://api.atomgit.com/api/v5/repos/acme/app/releases?per_page=100', @'
[
  { "tag_name": "v1.0.0", "name": "Stable", "prerelease": false, "created_at": "2026-01-01T00:00:00Z",
    "attach_files": [ { "name": "app.zip", "download_url": "https://atomgit.com/a/app.zip", "size": 42 } ] }
]
'@)
$fetcher3 = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handler3)
try {
    $codeberg = [Abyss.Checkver.Sources.Git.Hosts.CodebergHost]::new($fetcher3)
    $cbRel = $codeberg.GetReleasesAsync('acme/app', [Abyss.Checkver.Sources.Git.GitChannel]::Latest).GetAwaiter().GetResult()
    Assert-Equal 1 $cbRel.Count 'codeberg release count'
    Assert-Equal 'https://codeberg.org/a/app.zip' $cbRel[0].Assets[0].Url 'codeberg asset url'
    Assert-Equal 'https://codeberg.org/acme/app/releases/download/cli/v1.0.0' $codeberg.BuildReleaseDownloadBase('acme/app', 'cli/v1.0.0') 'codeberg release base keeps tag path segments'
    $gitee = [Abyss.Checkver.Sources.Git.Hosts.GiteeHost]::new($fetcher3)
    $geRel = $gitee.GetReleasesAsync('acme/app', [Abyss.Checkver.Sources.Git.GitChannel]::Latest).GetAwaiter().GetResult()
    Assert-Equal 1 $geRel.Count 'gitee release count'
    Assert-Equal 'https://gitee.com/a/app.zip' $geRel[0].Assets[0].Url 'gitee asset url'
    Assert-Equal 'https://gitee.com/acme/app/releases/download/v1.0.0' $gitee.BuildReleaseDownloadBase('acme/app', 'v1.0.0') 'gitee release base'
    $atom = [Abyss.Checkver.Sources.Git.Hosts.AtomGitHost]::new($fetcher3)
    $atRel = $atom.GetReleasesAsync('acme/app', [Abyss.Checkver.Sources.Git.GitChannel]::Latest).GetAwaiter().GetResult()
    Assert-Equal 1 $atRel.Count 'atomgit release count'
    Assert-Equal 'https://atomgit.com/a/app.zip' $atRel[0].Assets[0].Url 'atomgit asset url'
}
finally {
    $fetcher3.Dispose()
}

# HttpSource custom headers
$handlerHttpHeaders = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handlerHttpHeaders.Add('https://api.example.com/version', '{"version":"2.0.0"}')
$fetcherHttpHeaders = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handlerHttpHeaders)
try {
    $httpHeaders = [Abyss.Checkver.Sources.HttpSource]::new($fetcherHttpHeaders)
    $httpConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"http","url":"https://api.example.com/version","headers":{"Referer":"https://www.example.com/"}}') -as [Abyss.Checkver.Json.JObject]
    $httpResult = $httpHeaders.FetchAsync($httpConfig).GetAwaiter().GetResult()
    Assert-Equal '{"version":"2.0.0"}' $httpResult.Items[0].Value 'http source headers body'
    Assert-Equal 'https://www.example.com/' $handlerHttpHeaders.Requests[0].Headers['Referer'] 'http source referer header'
}
finally {
    $fetcherHttpHeaders.Dispose()
}

# WinGet YAML parsing (nested lists, locale preference, ambiguity)
$wingetYaml = @'
PackageIdentifier: Acme.App
PackageVersion: 1.0.0
InstallerType: zip
Installers:
- Architecture: x64
  NestedInstallerFiles:
  - RelativeFilePath: app\app.exe
    PortableCommandAlias: app
  InstallerUrl: https://example.com/app-1.0.0-x64.zip
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
- Architecture: x64
  InstallerUrl: https://example.com/app-1.0.0-x64.zip?p
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
- Architecture: x64
  Scope: user
  InstallerUrl: https://example.com/app-1.0.0-x64-user.zip
  InstallerSha256: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
- Architecture: x64
  Scope: user
  InstallerLocale: zh-CN
  InstallerUrl: https://example.com/app-1.0.0-x64-user-cn.zip
  InstallerSha256: cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc
'@
$handlerWinget = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handlerWinget.Add('https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/a/Acme/App', '[{"name":"1.0.0"}]')
$handlerWinget.Add('https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/a/Acme/App/1.0.0/Acme.App.installer.yaml', $wingetYaml)
$handlerWinget.Add('https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/a/Acme/LeadingV', '[{"name":"v1.0.0"}]')
$handlerWinget.Add('https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/a/Acme/LeadingV/v1.0.0/Acme.LeadingV.installer.yaml', @'
PackageIdentifier: Acme.LeadingV
PackageVersion: v1.0.0
Installers:
- Architecture: x64
  InstallerUrl: https://example.com/leading-v.exe
  InstallerSha256: dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd
'@)
$handlerWinget.Add('https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/a/Acme/Extless', '[{"name":"1.0.0"}]')
$handlerWinget.Add('https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/a/Acme/Extless/1.0.0/Acme.Extless.installer.yaml', @'
PackageIdentifier: Acme.Extless
PackageVersion: 1.0.0
InstallerType: nullsoft
Scope: user
Installers:
- Architecture: x64
  InstallerUrl: https://example.com/download/123
  InstallerSha256: eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee
'@)
$fetcherWinget = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handlerWinget)
try {
    $winget = [Abyss.Checkver.Sources.WingetSource]::new($fetcherWinget)
    $wingetConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"winget","id":"Acme.App","ext":"zip"}') -as [Abyss.Checkver.Json.JObject]
    $wingetResult = $winget.FetchAsync($wingetConfig).GetAwaiter().GetResult()
    $wingetItem = $wingetResult.Items[0]
    Assert-Equal '1.0.0' $wingetItem.Value 'winget version'
    $wingetMachineInstallers = $wingetItem.Data.GetArray('installers')
    Assert-Equal 1 $wingetMachineInstallers.Count 'winget default scope machine selects one installer'
    $wingetMachine = [Abyss.Checkver.Json.JObject]$wingetMachineInstallers.Items[0]
    Assert-Equal 'https://example.com/app-1.0.0-x64.zip?p' $wingetMachine.GetString('url') 'winget duplicate same-hash default selects last'
    Assert-Equal 'zip' $wingetMachine.GetString('type') 'winget installer type stored in selected data'
    $wingetUserConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"winget","id":"Acme.App","ext":"zip","scope":"user"}') -as [Abyss.Checkver.Json.JObject]
    $wingetUserItem = $winget.FetchAsync($wingetUserConfig).GetAwaiter().GetResult().Items[0]
    $wingetUserInstallers = $wingetUserItem.Data.GetArray('installers')
    Assert-Equal 1 $wingetUserInstallers.Count 'winget explicit scope user selects one installer'
    $wingetUser = [Abyss.Checkver.Json.JObject]$wingetUserInstallers.Items[0]
    Assert-Equal 'https://example.com/app-1.0.0-x64-user.zip' $wingetUser.GetString('url') 'winget default locale preferred'
    Assert-Equal ('b' * 64) $wingetUser.GetString('sha256') 'winget default locale hash'
    $wingetLocaleConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"winget","id":"Acme.App","ext":"zip","scope":"user","locale":"zh-CN"}') -as [Abyss.Checkver.Json.JObject]
    $wingetLocaleItem = $winget.FetchAsync($wingetLocaleConfig).GetAwaiter().GetResult().Items[0]
    $wingetLocaleInstaller = [Abyss.Checkver.Json.JObject]$wingetLocaleItem.Data.GetArray('installers').Items[0]
    Assert-Equal 'https://example.com/app-1.0.0-x64-user-cn.zip' $wingetLocaleInstaller.GetString('url') 'winget explicit locale url'
    Assert-Equal ('c' * 64) $wingetLocaleInstaller.GetString('sha256') 'winget explicit locale hash'
    $wingetInvalidScopeConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"winget","id":"Acme.App","ext":"zip","scope":"portable"}') -as [Abyss.Checkver.Json.JObject]
    $wingetInvalidScopeThrew = $false
    try { $winget.FetchAsync($wingetInvalidScopeConfig).GetAwaiter().GetResult() | Out-Null } catch { $wingetInvalidScopeThrew = $_.Exception.ToString().Contains('source.scope') }
    Assert-True $wingetInvalidScopeThrew 'winget invalid scope throws'
    $wingetLeadingVConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"winget","id":"Acme.LeadingV","ext":"exe"}') -as [Abyss.Checkver.Json.JObject]
    $wingetLeadingVItem = $winget.FetchAsync($wingetLeadingVConfig).GetAwaiter().GetResult().Items[0]
    Assert-Equal '1.0.0' $wingetLeadingVItem.Value 'winget leading-v version normalized'
    $wingetExtlessConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"winget","id":"Acme.Extless","ext":"exe","scope":"user"}') -as [Abyss.Checkver.Json.JObject]
    $wingetExtlessItem = $winget.FetchAsync($wingetExtlessConfig).GetAwaiter().GetResult().Items[0]
    $wingetExtlessInstaller = [Abyss.Checkver.Json.JObject]$wingetExtlessItem.Data.GetArray('installers').Items[0]
    Assert-Equal 'https://example.com/download/123' $wingetExtlessInstaller.GetString('url') 'winget installer type fallback for extensionless url'
    Assert-Equal 'exe' $wingetExtlessInstaller.GetString('type') 'winget installer type fallback type value'
}
finally {
    $fetcherWinget.Dispose()
}
$ambiguousYaml = @'
PackageVersion: 1.0.0
Installers:
- Architecture: x64
  Scope: user
  InstallerLocale: zh-CN
  InstallerUrl: https://example.com/app-cn.exe
  InstallerSha256: aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
- Architecture: x64
  Scope: user
  InstallerLocale: en-US
  InstallerUrl: https://example.com/app-en.exe
  InstallerSha256: bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
'@
$handlerWingetAmbiguous = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handlerWingetAmbiguous.Add('https://api.github.com/repos/microsoft/winget-pkgs/contents/manifests/a/Acme/Ambiguous', '[{"name":"1.0.0"}]')
$handlerWingetAmbiguous.Add('https://raw.githubusercontent.com/microsoft/winget-pkgs/master/manifests/a/Acme/Ambiguous/1.0.0/Acme.Ambiguous.installer.yaml', $ambiguousYaml)
$fetcherWingetAmbiguous = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handlerWingetAmbiguous)
try {
    $wingetAmbiguous = [Abyss.Checkver.Sources.WingetSource]::new($fetcherWingetAmbiguous)
    $wingetAmbiguousNoScopeConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"winget","id":"Acme.Ambiguous","ext":"exe"}') -as [Abyss.Checkver.Json.JObject]
    $ambigNoScopeThrew = $false
    $ambigNoScopeMessage = ''
    try { $wingetAmbiguous.FetchAsync($wingetAmbiguousNoScopeConfig).GetAwaiter().GetResult() | Out-Null } catch {
        $ambigNoScopeThrew = $true
        $ambigNoScopeMessage = $_.Exception.ToString()
    }
    Assert-True $ambigNoScopeThrew 'winget default machine scope rejects user-only package'
    Assert-True ($ambigNoScopeMessage.Contains("matches scope 'machine'")) 'winget default machine scope error message'
    $wingetAmbiguousConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"winget","id":"Acme.Ambiguous","ext":"exe","scope":"user"}') -as [Abyss.Checkver.Json.JObject]
    $ambigThrew = $false
    $ambigHasHint = $false
    try { $wingetAmbiguous.FetchAsync($wingetAmbiguousConfig).GetAwaiter().GetResult() | Out-Null } catch {
        $ambigThrew = $_.Exception.ToString().Contains('ambiguous')
        $ambigHasHint = $_.Exception.ToString().Contains('checkver.source.locale')
    }
    Assert-True $ambigThrew 'winget ambiguous locales throw'
    Assert-True $ambigHasHint 'winget ambiguous locales hint source.locale'
    $wingetAmbiguousLocaleConfig = [Abyss.Checkver.Json.JsonParser]::Parse('{"type":"winget","id":"Acme.Ambiguous","ext":"exe","scope":"user","locale":"en-US"}') -as [Abyss.Checkver.Json.JObject]
    $wingetAmbiguousSelected = $wingetAmbiguous.FetchAsync($wingetAmbiguousLocaleConfig).GetAwaiter().GetResult().Items[0]
    $wingetAmbiguousInstaller = [Abyss.Checkver.Json.JObject]$wingetAmbiguousSelected.Data.GetArray('installers').Items[0]
    Assert-Equal 'https://example.com/app-en.exe' $wingetAmbiguousInstaller.GetString('url') 'winget ambiguous resolved by locale'
}
finally {
    $fetcherWingetAmbiguous.Dispose()
}

# GitHub release pagination
$page1Items = (1..100 | ForEach-Object { '{"tag_name":"v1.0.' + $_ + '","name":"","draft":false,"prerelease":false}' }) -join ','
$handlerPaged = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handlerPaged.Add('https://api.github.com/repos/acme/many/releases?per_page=100', '[' + $page1Items + ']')
$handlerPaged.Add('https://api.github.com/repos/acme/many/releases?per_page=100&page=2', '[{"tag_name":"v0.1.0","name":"","draft":false,"prerelease":false}]')
$fetcherPaged = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handlerPaged)
try {
    $githubPaged = [Abyss.Checkver.Sources.Git.Hosts.GitHubHost]::new($fetcherPaged)
    $pagedReleases = $githubPaged.GetReleasesAsync('acme/many', [Abyss.Checkver.Sources.Git.GitChannel]::Stable).GetAwaiter().GetResult()
    Assert-Equal 101 $pagedReleases.Count 'github release pagination count'
    Assert-True ($pagedReleases | Where-Object { $_.Tag -eq 'v0.1.0' }) 'github release pagination includes page 2'
}
finally {
    $fetcherPaged.Dispose()
}

# Redirect auth handling
$handlerRedirect = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$handlerRedirect.Add('https://api.github.com/repos/old/app/releases/latest', '', [System.Net.HttpStatusCode]::MovedPermanently, @{ Location = 'https://api.github.com/repositories/123/releases/latest' })
$handlerRedirect.Add('https://api.github.com/repositories/123/releases/latest', '{"ok":true}')
$handlerRedirect.Add('https://api.github.com/repos/old/cross', '', [System.Net.HttpStatusCode]::Found, @{ Location = 'https://other.example/file' })
$handlerRedirect.Add('https://other.example/file', 'cross')
$fetcherRedirect = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handlerRedirect)
try {
    $redirectOptions = [Abyss.Checkver.Net.HttpFetchOptions]::new()
    $redirectOptions.Headers['Authorization'] = 'Bearer redirect-test'
    $redirectResponse = $fetcherRedirect.GetTextResponseAsync('https://api.github.com/repos/old/app/releases/latest', $redirectOptions).GetAwaiter().GetResult()
    Assert-Equal '{"ok":true}' $redirectResponse.Text 'redirect response body'
    Assert-Equal 'https://api.github.com/repositories/123/releases/latest' $redirectResponse.FinalUrl 'redirect final url'
    Assert-Equal 'Bearer redirect-test' $handlerRedirect.Requests[1].Authorization 'same-host redirect preserves authorization'
    $crossResponse = $fetcherRedirect.GetTextResponseAsync('https://api.github.com/repos/old/cross', $redirectOptions).GetAwaiter().GetResult()
    Assert-Equal 'cross' $crossResponse.Text 'cross-host redirect response body'
    Assert-True ($null -eq $handlerRedirect.Requests[3].Authorization) 'cross-host redirect drops authorization'
}
finally {
    $fetcherRedirect.Dispose()
}

# Rate limit fail-fast
$handler4 = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$reset = [DateTimeOffset]::UtcNow.AddMinutes(10).ToUnixTimeSeconds().ToString()
$handler4.Add('https://api.github.com/repos/acme/rate/releases/latest', '{}', [System.Net.HttpStatusCode]::OK, @{ 'x-ratelimit-remaining' = '0'; 'x-ratelimit-reset' = $reset })
$fetcher4 = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $handler4)
try {
    $options = [Abyss.Checkver.Net.HttpFetchOptions]::new()
    $options.HostKey = 'github'
    $null = $fetcher4.GetStringAsync('https://api.github.com/repos/acme/rate/releases/latest', $options).GetAwaiter().GetResult()
    $rateLimited = $false
    $rateMessage = ''
    try {
        $null = $fetcher4.GetStringAsync('https://api.github.com/repos/acme/rate/releases/latest', $options).GetAwaiter().GetResult()
    }
    catch {
        $rateLimited = $_.Exception.InnerException -is [Abyss.Checkver.Core.RateLimitExceededException] -or $_.Exception -is [Abyss.Checkver.Core.RateLimitExceededException]
        $rateMessage = $_.Exception.ToString()
    }
    Assert-True $rateLimited 'rate limit fail-fast throws RateLimitExceededException'
    Assert-Equal 1 $handler4.Requests.Count 'rate limit does not issue second request'
}
finally {
    $fetcher4.Dispose()
}

# PowerShell Gallery source / psgallery.url
$psFeedUrl = "https://www.powershellgallery.com/api/v2/FindPackagesById()?id='PSCompletions'"
$psFeed = @'
<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom" xmlns:d="http://schemas.microsoft.com/ado/2007/08/dataservices" xmlns:m="http://schemas.microsoft.com/ado/2007/08/dataservices/metadata">
  <entry>
    <title type="text">PSCompletions</title>
    <content type="application/zip" src="https://www.powershellgallery.com/api/v2/package/PSCompletions/8.1.0" />
    <m:properties>
      <d:Version>8.1.0</d:Version>
      <d:IsPrerelease m:type="Edm.Boolean">false</d:IsPrerelease>
    </m:properties>
  </entry>
</feed>
'@
$psHandler = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$psHandler.Add($psFeedUrl, $psFeed)
$psFetcher = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $psHandler)
try {
    $psPipeline = [Abyss.Checkver.Core.CheckverPipeline]::new($psFetcher)
    $psCheckver = [Abyss.Checkver.Json.JsonParser]::Parse('{"source":{"type":"psgallery","channel":"stable"}}') -as [Abyss.Checkver.Json.JObject]
    $psManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"psmodule":{"name":"PSCompletions"}}') -as [Abyss.Checkver.Json.JObject]
    $psOutcome = $psPipeline.ResolveAsync($psCheckver, $psManifest).GetAwaiter().GetResult()
    Assert-Equal '8.1.0' $psOutcome.Result.Version 'psgallery source version'
    Assert-Equal 'PSCompletions' $psOutcome.Result.Variables['psgallery.name'] 'psgallery source name variable'
    Assert-Equal 'https://cdn.powershellgallery.com/packages/pscompletions.8.1.0.nupkg' $psOutcome.Result.Variables['psgallery.url'] 'psgallery source url variable'
}
finally {
    $psFetcher.Dispose()
}
Assert-Equal 'https://cdn.powershellgallery.com/packages/foo.1.2.3.nupkg' ([Abyss.Checkver.Sources.PsGallerySource]::BuildPackageUrl('Foo', '1.2.3')) 'psgallery package url builder lowercases name'

# AutoUpdateEngine
$autoHandler = [Abyss.Checkver.Tests.StubHttpHandler]::new()
$autoFetcher = [Abyss.Checkver.Net.HttpFetcher]::new(100, 30, 0, $autoHandler)
try {
    $engine = [Abyss.Checkver.Update.AutoUpdateEngine]::new($autoFetcher)
    $manifestTop = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","url":"https://old/app-1.0.0.zip","hash":"old"}') -as [Abyss.Checkver.Json.JObject]
    $autoTop = [Abyss.Checkver.Json.JsonParser]::Parse('{"url":"{{ assets.x64.url }}"}') -as [Abyss.Checkver.Json.JObject]
    $resultTop = [Abyss.Checkver.Core.CheckResult]::new()
    $resultTop.Version = '1.0.1'
    $resultTop.Variables['version'] = '1.0.1'
    $resultTop.Variables['assets.x64.url'] = 'https://new/app-1.0.1.zip'
    $resultTop.Variables['assets.x64.hash'] = ('a' * 64)
    $topOutcome = $engine.ApplyAsync($manifestTop, $autoTop, $resultTop).GetAwaiter().GetResult()
    Assert-Equal '1.0.1' $topOutcome.Manifest.GetString('version') 'autoupdate top version'
    Assert-Equal 'https://new/app-1.0.1.zip' $topOutcome.Manifest.GetString('url') 'autoupdate top url'
    Assert-Equal ('a' * 64) $topOutcome.Manifest.GetString('hash') 'autoupdate top auto hash'

    # URL fallback with optional v version prefix
    $zipBody = 'PK' + [char]3 + [char]4 + 'fallback'
    $zipHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($zipBody))).ToLowerInvariant()

    $vAddUrl = 'https://example.com/v-add/app-v1.2.0.zip'
    $autoHandler.Add($vAddUrl, $zipBody)
    $vAddManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","url":"https://old/app-1.0.0.zip","hash":"old"}') -as [Abyss.Checkver.Json.JObject]
    $vAddAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"url":"https://example.com/v-add/app-{{ version }}.zip"}') -as [Abyss.Checkver.Json.JObject]
    $vAddResult = [Abyss.Checkver.Core.CheckResult]::new()
    $vAddResult.Version = '1.2.0'
    $vAddResult.Variables['version'] = '1.2.0'
    $vAddOutcome = $engine.ApplyAsync($vAddManifest, $vAddAuto, $vAddResult).GetAwaiter().GetResult()
    Assert-Equal $vAddUrl $vAddOutcome.Manifest.GetString('url') 'autoupdate url fallback adds v prefix'
    Assert-Equal $zipHash $vAddOutcome.Manifest.GetString('hash') 'autoupdate url fallback hash uses resolved url'
    Assert-True ([bool]($autoHandler.Requests | Where-Object { $_.Url -eq 'https://example.com/v-add/app-1.2.0.zip' })) 'autoupdate url fallback tried v-less url first'
    Assert-True ([bool]($autoHandler.Requests | Where-Object { $_.Url -eq $vAddUrl })) 'autoupdate url fallback tried v-prefixed url'

    $vRemoveUrl = 'https://example.com/v-remove/app-3.0.0.zip'
    $autoHandler.Add($vRemoveUrl, $zipBody)
    $vRemoveManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","url":"https://old/app-1.0.0.zip","hash":"old"}') -as [Abyss.Checkver.Json.JObject]
    $vRemoveAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"url":"https://example.com/v-remove/app-v{{ version }}.zip"}') -as [Abyss.Checkver.Json.JObject]
    $vRemoveResult = [Abyss.Checkver.Core.CheckResult]::new()
    $vRemoveResult.Version = '3.0.0'
    $vRemoveResult.Variables['version'] = '3.0.0'
    $vRemoveOutcome = $engine.ApplyAsync($vRemoveManifest, $vRemoveAuto, $vRemoveResult).GetAwaiter().GetResult()
    Assert-Equal $vRemoveUrl $vRemoveOutcome.Manifest.GetString('url') 'autoupdate url fallback removes v prefix'
    Assert-Equal $zipHash $vRemoveOutcome.Manifest.GetString('hash') 'autoupdate url fallback remove-v hash'

    $zeroAddUrl = 'https://example.com/zero-add/app-1.2.0.0.zip'
    $autoHandler.Add($zeroAddUrl, $zipBody)
    $zeroAddManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","url":"https://old/app-1.0.0.zip","hash":"old"}') -as [Abyss.Checkver.Json.JObject]
    $zeroAddAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"url":"https://example.com/zero-add/app-{{ version }}.zip"}') -as [Abyss.Checkver.Json.JObject]
    $zeroAddResult = [Abyss.Checkver.Core.CheckResult]::new()
    $zeroAddResult.Version = '1.2.0'
    $zeroAddResult.Variables['version'] = '1.2.0'
    $zeroAddOutcome = $engine.ApplyAsync($zeroAddManifest, $zeroAddAuto, $zeroAddResult).GetAwaiter().GetResult()
    Assert-Equal $zeroAddUrl $zeroAddOutcome.Manifest.GetString('url') 'autoupdate url fallback adds .0 suffix'
    Assert-Equal $zipHash $zeroAddOutcome.Manifest.GetString('hash') 'autoupdate url fallback add .0 hash'
    Assert-True ([bool]($autoHandler.Requests | Where-Object { $_.Url -eq 'https://example.com/zero-add/app-1.2.0.zip' })) 'autoupdate url fallback tried url without .0 first'
    Assert-True ([bool]($autoHandler.Requests | Where-Object { $_.Url -eq 'https://example.com/zero-add/app-v1.2.0.zip' })) 'autoupdate url fallback tries v variant before .0 suffix variant'

    $zeroRemoveUrl = 'https://example.com/zero-remove/app-3.0.0.zip'
    $autoHandler.Add($zeroRemoveUrl, $zipBody)
    $zeroRemoveManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","url":"https://old/app-1.0.0.zip","hash":"old"}') -as [Abyss.Checkver.Json.JObject]
    $zeroRemoveAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"url":"https://example.com/zero-remove/app-{{ version }}.0.zip"}') -as [Abyss.Checkver.Json.JObject]
    $zeroRemoveResult = [Abyss.Checkver.Core.CheckResult]::new()
    $zeroRemoveResult.Version = '3.0.0'
    $zeroRemoveResult.Variables['version'] = '3.0.0'
    $zeroRemoveOutcome = $engine.ApplyAsync($zeroRemoveManifest, $zeroRemoveAuto, $zeroRemoveResult).GetAwaiter().GetResult()
    Assert-Equal $zeroRemoveUrl $zeroRemoveOutcome.Manifest.GetString('url') 'autoupdate url fallback removes .0 suffix'
    Assert-Equal $zipHash $zeroRemoveOutcome.Manifest.GetString('hash') 'autoupdate url fallback remove .0 hash'
    Assert-True ([bool]($autoHandler.Requests | Where-Object { $_.Url -eq 'https://example.com/zero-remove/app-3.0.0.0.zip' })) 'autoupdate url fallback tried url with .0 first'

    $combinedFallbackUrl = 'https://example.com/combo/app-1.2.0.0.zip'
    $autoHandler.Add($combinedFallbackUrl, $zipBody)
    $combinedFallbackManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","url":"https://old/app-1.0.0.zip","hash":"old"}') -as [Abyss.Checkver.Json.JObject]
    $combinedFallbackAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"url":"https://example.com/combo/app-v{{ version }}.zip"}') -as [Abyss.Checkver.Json.JObject]
    $combinedFallbackResult = [Abyss.Checkver.Core.CheckResult]::new()
    $combinedFallbackResult.Version = '1.2.0'
    $combinedFallbackResult.Variables['version'] = '1.2.0'
    $combinedFallbackOutcome = $engine.ApplyAsync($combinedFallbackManifest, $combinedFallbackAuto, $combinedFallbackResult).GetAwaiter().GetResult()
    Assert-Equal $combinedFallbackUrl $combinedFallbackOutcome.Manifest.GetString('url') 'autoupdate url fallback combines v and .0 variants'
    Assert-Equal $zipHash $combinedFallbackOutcome.Manifest.GetString('hash') 'autoupdate url fallback combined hash'

    $releaseBaseFallbackUrl = 'https://github.com/acme/frame-rust/releases/download/v1.3.0/frame-rust-v1.3.0-win64-portable.zip'
    $autoHandler.Add($releaseBaseFallbackUrl, $zipBody)
    $releaseBaseManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","architecture":{"64bit":{"url":"https://old/frame-rust-1.0.0.zip","hash":"old"}}}') -as [Abyss.Checkver.Json.JObject]
    $releaseBaseAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"architecture":{"64bit":{"url":"{{ git.releaseBase }}/frame-rust-{{ version }}-win64-portable.zip"}}}') -as [Abyss.Checkver.Json.JObject]
    $releaseBaseResult = [Abyss.Checkver.Core.CheckResult]::new()
    $releaseBaseResult.Version = '1.3.0'
    $releaseBaseResult.Variables['version'] = '1.3.0'
    $releaseBaseResult.Variables['git.releaseBase'] = 'https://github.com/acme/frame-rust/releases/download/v1.3.0'
    $releaseBaseOutcome = $engine.ApplyAsync($releaseBaseManifest, $releaseBaseAuto, $releaseBaseResult).GetAwaiter().GetResult()
    $releaseBaseArch = $releaseBaseOutcome.Manifest.GetObject('architecture').GetObject('64bit')
    Assert-Equal $releaseBaseFallbackUrl $releaseBaseArch.GetString('url') 'autoupdate url fallback only toggles version placeholder prefix'
    Assert-True (-not [bool]($autoHandler.Requests | Where-Object { $_.Url -match '/vv1\.3\.0/' })) 'autoupdate url fallback does not modify rendered release tag path'

    $arrayFallbackA = 'https://example.com/arr/a-v2.1.0.zip'
    $arrayFallbackB = 'https://example.com/arr/b-2.1.0.zip'
    $autoHandler.Add($arrayFallbackA, $zipBody)
    $autoHandler.Add($arrayFallbackB, $zipBody)
    $arrayFallbackManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","architecture":{"64bit":{"url":["https://old/a.zip","https://old/b.zip"],"hash":["olda","oldb"]}}}') -as [Abyss.Checkver.Json.JObject]
    $arrayFallbackAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"architecture":{"64bit":{"url":["https://example.com/arr/a-{{ version }}.zip","https://example.com/arr/b-v{{ version }}.zip"]}}}') -as [Abyss.Checkver.Json.JObject]
    $arrayFallbackResult = [Abyss.Checkver.Core.CheckResult]::new()
    $arrayFallbackResult.Version = '2.1.0'
    $arrayFallbackResult.Variables['version'] = '2.1.0'
    $arrayFallbackOutcome = $engine.ApplyAsync($arrayFallbackManifest, $arrayFallbackAuto, $arrayFallbackResult).GetAwaiter().GetResult()
    $arrayFallbackArch = $arrayFallbackOutcome.Manifest.GetObject('architecture').GetObject('64bit')
    Assert-Equal 2 $arrayFallbackArch.GetArray('url').Count 'autoupdate url fallback array count'
    Assert-Equal $arrayFallbackA ([Abyss.Checkver.Json.JString]$arrayFallbackArch.GetArray('url').Items[0]).Value 'autoupdate url fallback array first url'
    Assert-Equal $arrayFallbackB ([Abyss.Checkver.Json.JString]$arrayFallbackArch.GetArray('url').Items[1]).Value 'autoupdate url fallback array second url'
    Assert-Equal $zipHash ([Abyss.Checkver.Json.JString]$arrayFallbackArch.GetArray('hash').Items[0]).Value 'autoupdate url fallback array first hash'
    Assert-Equal $zipHash ([Abyss.Checkver.Json.JString]$arrayFallbackArch.GetArray('hash').Items[1]).Value 'autoupdate url fallback array second hash'

    $noFallbackUrl = 'https://example.com/error-500/app-4.0.0.zip'
    $autoHandler.Add($noFallbackUrl, 'server error', [System.Net.HttpStatusCode]::InternalServerError)
    $autoHandler.Add('https://example.com/error-500/app-v4.0.0.zip', $zipBody)
    $noFallbackManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","url":"https://old/app-1.0.0.zip","hash":"old"}') -as [Abyss.Checkver.Json.JObject]
    $noFallbackAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"url":"https://example.com/error-500/app-{{ version }}.zip"}') -as [Abyss.Checkver.Json.JObject]
    $noFallbackResult = [Abyss.Checkver.Core.CheckResult]::new()
    $noFallbackResult.Version = '4.0.0'
    $noFallbackResult.Variables['version'] = '4.0.0'
    $noFallbackThrew = $false
    try {
        $null = $engine.ApplyAsync($noFallbackManifest, $noFallbackAuto, $noFallbackResult).GetAwaiter().GetResult()
    }
    catch {
        $noFallbackThrew = $true
    }
    Assert-True $noFallbackThrew 'autoupdate url fallback does not hide non-404 errors'
    Assert-True (-not [bool]($autoHandler.Requests | Where-Object { $_.Url -eq 'https://example.com/error-500/app-v4.0.0.zip' })) 'autoupdate url fallback skips v fallback on 500'
    Assert-True (-not [bool]($autoHandler.Requests | Where-Object { $_.Url -eq 'https://example.com/error-500/app-4.0.0.0.zip' })) 'autoupdate url fallback skips .0 fallback on 500'

    $wingetManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","architecture":{"64bit":{"url":"https://old/x.exe","hash":"old64"},"arm64":{"url":"https://old/a.exe","hash":"oldarm"}},"abyss":{"install":{"method":"app"}}}') -as [Abyss.Checkver.Json.JObject]
    $wingetAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"architecture":{"64bit":{"url":"{{ winget.url }}"},"arm64":{"url":"{{ winget.url }}"}}}') -as [Abyss.Checkver.Json.JObject]
    $wingetResult = [Abyss.Checkver.Core.CheckResult]::new()
    $wingetResult.Version = '1.0.1'
    $wingetResult.SourceType = 'winget'
    $wingetSelectedJson = '{"installers":[' +
        '{"architecture":"x64","scope":"machine","type":"exe","url":"https://new/app-1.0.1-x64.exe","sha256":"' + ('a' * 64) + '"},' +
        '{"architecture":"arm64","scope":"machine","type":"exe","url":"https://new/app-1.0.1-arm64.exe","sha256":"' + ('b' * 64) + '"}' +
        ']}'
    $wingetResult.SelectedData = [Abyss.Checkver.Json.JsonParser]::Parse($wingetSelectedJson) -as [Abyss.Checkver.Json.JObject]
    $wingetOutcome = $engine.ApplyAsync($wingetManifest, $wingetAuto, $wingetResult).GetAwaiter().GetResult()
    $wingetArch = $wingetOutcome.Manifest.GetObject('architecture')
    Assert-Equal 'https://new/app-1.0.1-x64.exe' $wingetArch.GetObject('64bit').GetString('url') 'winget.url maps 64bit to x64'
    Assert-Equal 'https://new/app-1.0.1-arm64.exe' $wingetArch.GetObject('arm64').GetString('url') 'winget.url maps arm64 to arm64'
    Assert-Equal ('a' * 64) $wingetArch.GetObject('64bit').GetString('hash') 'winget.url preserves selected x64 hash'
    $wingetFallbackManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","architecture":{"64bit":{"url":"https://old/x.exe","hash":"old64"},"arm64":{"url":"https://old/a.exe","hash":"oldarm"}},"abyss":{"install":{"method":"inno"}}}') -as [Abyss.Checkver.Json.JObject]
    $wingetFallbackResult = [Abyss.Checkver.Core.CheckResult]::new()
    $wingetFallbackResult.Version = '1.1.0'
    $wingetFallbackResult.SourceType = 'winget'
    $wingetFallbackResult.SelectedData = [Abyss.Checkver.Json.JsonParser]::Parse('{"installers":[{"architecture":"x86","scope":"machine","type":"exe","url":"https://new/app-1.1.0-x86.exe","sha256":"' + ('c' * 64) + '"}]}') -as [Abyss.Checkver.Json.JObject]
    $wingetFallbackOutcome = $engine.ApplyAsync($wingetFallbackManifest, $wingetAuto, $wingetFallbackResult).GetAwaiter().GetResult()
    $wingetFallbackArch = $wingetFallbackOutcome.Manifest.GetObject('architecture')
    Assert-Equal 'https://new/app-1.1.0-x86.exe' $wingetFallbackArch.GetObject('64bit').GetString('url') 'winget.url falls back to x86'
    Assert-Equal ([Abyss.Checkver.Update.ManifestPlaceholders]::PlaceholderUrl) $wingetFallbackArch.GetObject('arm64').GetString('url') 'winget.url missing arm64 marks pending'
    Assert-True ($wingetFallbackOutcome.Warnings -contains 'arm64 marked pending (no available asset)') 'winget.url missing arm64 warning'
    $urlCases = @(
        @{ Method='msi'; In='https://example.com/c1/setup.msi'; Out='https://example.com/c1/setup.msi#/dl.msi_'; Name='suffix msi direct adds underscore' }
        @{ Method='msi'; In='https://example.com/c2/download'; Out='https://example.com/c2/download#/dl.msi_'; Name='suffix msi extensionless adds underscore' }
        @{ Method='msi'; In='https://example.com/c3/setup.zip'; Out='https://example.com/c3/setup.zip'; Name='suffix msi zip archive unchanged' }
        @{ Method='app'; In='https://example.com/c4/download/123'; Out='https://example.com/c4/download/123#/dl.exe'; Name='suffix app extensionless adds exe' }
        @{ Method='inno'; In='https://example.com/c5/file_redirect.fcg?file=setup.exe'; Out='https://example.com/c5/file_redirect.fcg?file=setup.exe#/dl.exe'; Name='suffix inno non-exe extension adds exe' }
        @{ Method='burn'; In='https://example.com/c6/setup.exe'; Out='https://example.com/c6/setup.exe'; Name='suffix burn exe unchanged' }
        @{ In='https://example.com/c7/setup.msi'; Out='https://example.com/c7/setup.msi'; Name='suffix extraction msi unchanged' }
        @{ Method='app'; In='https://example.com/c8/file#/nano.exe'; Out='https://example.com/c8/file#/nano.exe'; Name='suffix explicit fragment preserved' }
        @{ Method='msi'; In='https://example.com/c9/setup.msi#/custom.msi_'; Out='https://example.com/c9/setup.msi#/custom.msi_'; Name='suffix explicit msi fragment preserved' }
        @{ In='https://example.com/c10/setup.msi#winget'; Out='https://example.com/c10/setup.msi'; Name='suffix bare fragment stripped for extraction' }
        @{ Method='msi'; In='https://example.com/c11/setup.msi#winget'; Out='https://example.com/c11/setup.msi#/dl.msi_'; Name='suffix bare fragment stripped before msi suffix' }
    )
    $urlCaseIndex = 0
    foreach ($urlCase in $urlCases) {
        $urlCaseIndex++
        $origin = $urlCase.In
        if ($origin.Contains('#')) { $origin = $origin.Substring(0, $origin.IndexOf('#')) }
        $body = "body-$urlCaseIndex"
        $autoHandler.Add($origin, $body)
        $abyssJson = if ($urlCase.Method) { ',"abyss":{"install":{"method":"' + $urlCase.Method + '"}}' } else { '' }
        $caseManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","url":"https://old/x","hash":"old"' + $abyssJson + '}') -as [Abyss.Checkver.Json.JObject]
        $caseAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"url":"{{ assets.url }}"}') -as [Abyss.Checkver.Json.JObject]
        $caseResult = [Abyss.Checkver.Core.CheckResult]::new()
        $caseResult.Version = '2.0.0'
        $caseResult.Variables['assets.url'] = $urlCase.In
        $caseResult.Variables['assets.hash'] = ('e' * 64)
        $caseOutcome = $engine.ApplyAsync($caseManifest, $caseAuto, $caseResult).GetAwaiter().GetResult()
        Assert-Equal $urlCase.Out $caseOutcome.Manifest.GetString('url') $urlCase.Name
    }
    $wingetMsiManifest = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"1.0.0","architecture":{"64bit":{"url":"https://old/x.msi","hash":"old"}},"abyss":{"install":{"method":"msi"}}}') -as [Abyss.Checkver.Json.JObject]
    $wingetMsiAuto = [Abyss.Checkver.Json.JsonParser]::Parse('{"architecture":{"64bit":{"url":"{{ winget.url }}"}}}') -as [Abyss.Checkver.Json.JObject]
    $wingetMsiResult = [Abyss.Checkver.Core.CheckResult]::new()
    $wingetMsiResult.Version = '2.0.0'
    $wingetMsiResult.SourceType = 'winget'
    $wingetMsiResult.SelectedData = [Abyss.Checkver.Json.JsonParser]::Parse('{"installers":[{"architecture":"x64","scope":"machine","type":"msi","url":"https://new/app-2.0.0.msi","sha256":"' + ('d' * 64) + '"}]}') -as [Abyss.Checkver.Json.JObject]
    $wingetMsiOutcome = $engine.ApplyAsync($wingetMsiManifest, $wingetMsiAuto, $wingetMsiResult).GetAwaiter().GetResult()
    $wingetMsiArch = $wingetMsiOutcome.Manifest.GetObject('architecture').GetObject('64bit')
    Assert-Equal 'https://new/app-2.0.0.msi#/dl.msi_' $wingetMsiArch.GetString('url') 'winget.url msi direct appends underscore'
    Assert-Equal ('d' * 64) $wingetMsiArch.GetString('hash') 'winget.url msi preserves source hash'
    $psPackageUrl = 'https://cdn.powershellgallery.com/packages/pscompletions.8.1.0.nupkg'
    $psPackageBody = 'PK' + [char]3 + [char]4 + 'nupkg'
    $autoHandler.Add($psPackageUrl, $psPackageBody)
    $manifestPs = [Abyss.Checkver.Json.JsonParser]::Parse('{"version":"8.0.0","url":"https://cdn.powershellgallery.com/packages/pscompletions.8.0.0.nupkg","hash":"old","psmodule":{"name":"PSCompletions"}}') -as [Abyss.Checkver.Json.JObject]
    $autoPs = [Abyss.Checkver.Json.JsonParser]::Parse('{"url":"{{ psgallery.url }}"}') -as [Abyss.Checkver.Json.JObject]
    $resultPs = [Abyss.Checkver.Core.CheckResult]::new()
    $resultPs.Version = '8.1.0'
    $resultPs.Variables['psgallery.url'] = $psPackageUrl
    $psOutcomeUpdate = $engine.ApplyAsync($manifestPs, $autoPs, $resultPs).GetAwaiter().GetResult()
    $psExpectedHash = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($psPackageBody))).ToLowerInvariant()
    Assert-Equal $psPackageUrl $psOutcomeUpdate.Manifest.GetString('url') 'autoupdate psgallery url template'
    Assert-Equal $psExpectedHash $psOutcomeUpdate.Manifest.GetString('hash') 'autoupdate psgallery auto hash'

    $badArchiveUrl = 'https://example.com/archive/error-page.zip'
    $autoHandler.Add($badArchiveUrl, '<!DOCTYPE html><html><body>download error</body></html>')
    $hashResolver = [Abyss.Checkver.Update.HashResolver]::new($autoFetcher)
    $badHashResult = [Abyss.Checkver.Core.CheckResult]::new()
    $badHashResult.Version = '1.0.0'
    $badHashThrew = $false
    $badHashMessage = ''
    try {
        $hashResolver.ResolveAsync($badArchiveUrl, $badHashResult, [System.Threading.CancellationToken]::None).GetAwaiter().GetResult() | Out-Null
    }
    catch {
        $badHashThrew = $true
        $badHashMessage = $_.Exception.Message
    }
    Assert-True $badHashThrew 'hash resolver rejects HTML error page returned with 200 for archive URL'
    Assert-True ($badHashMessage -match 'HTML error page') 'hash resolver HTML error message'
    Assert-True ($badHashMessage -match 'finalUrl=' -and $badHashMessage -match 'length=' -and $badHashMessage -match 'sha256=[0-9a-f]{64}') 'hash resolver error includes response diagnostics'

    $placeholderUrl = 'https://www.rfc-editor.org/rfc/rfc2606.txt'
    $placeholderHash = 'b6869c8984701701bc2e6973b6ffc750d497f845cc1a65a106e9301590a13ab0'
    $manifestInitial = [Abyss.Checkver.Json.JsonParser]::Parse(@"
{
  "version": "0.0.0",
  "architecture": {
    "64bit": { "url": "$placeholderUrl", "hash": "$placeholderHash" },
    "arm64": { "url": "$placeholderUrl", "hash": "$placeholderHash" }
  }
}
"@) -as [Abyss.Checkver.Json.JObject]
    $autoInitial = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "architecture": {
    "64bit": { "url": "{{ assets.x64.url }}" },
    "arm64": { "url": "{{ assets.arm64.url }}" }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $resultInitial = [Abyss.Checkver.Core.CheckResult]::new()
    $resultInitial.Version = '1.0.0'
    $resultInitial.Variables['assets.x64.url'] = 'https://new/x64-1.0.0.zip'
    $resultInitial.Variables['assets.x64.hash'] = ('a' * 64)
    $resultInitial.Variables['assets.arm64.url'] = 'https://new/arm64-1.0.0.zip'
    $resultInitial.Variables['assets.arm64.hash'] = ('b' * 64)
    Assert-True (-not [Abyss.Checkver.Update.ManifestPlaceholders]::HasPendingArchitecture($manifestInitial)) 'initial placeholder manifest is not pending'
    $initialOutcome = $engine.ApplyAsync($manifestInitial, $autoInitial, $resultInitial).GetAwaiter().GetResult()
    Assert-Equal 0 $initialOutcome.Warnings.Count 'autoupdate initial placeholder manifest has no restored warnings'

    $manifestArch = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "version": "1.0.0",
  "architecture": {
    "64bit": { "url": "https://old/x-1.0.0.exe", "hash": "old64" },
    "arm64": { "url": "https://old/a-1.0.0.exe", "hash": "oldarm", "extract_dir": "a-1.0.0" }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $autoArch = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "architecture": {
    "64bit": { "url": "{{ assets.x64.url }}" },
    "arm64": { "url": "{{ assets.arm64.url }}" }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $resultArch = [Abyss.Checkver.Core.CheckResult]::new()
    $resultArch.Version = '1.1.0'
    $resultArch.Variables['assets.x64.url'] = 'https://new/x-1.1.0.exe'
    $resultArch.Variables['assets.x64.hash'] = ('b' * 64)
    $null = $resultArch.MissingAssets.Add('arm64')
    $archOutcome = $engine.ApplyAsync($manifestArch, $autoArch, $resultArch).GetAwaiter().GetResult()
    Assert-Equal '1.1.0' $archOutcome.Manifest.GetString('version') 'autoupdate arch version'
    $updated64 = $archOutcome.Manifest.GetObject('architecture').GetObject('64bit')
    $updatedArm = $archOutcome.Manifest.GetObject('architecture').GetObject('arm64')
    Assert-Equal 'https://new/x-1.1.0.exe' $updated64.GetString('url') 'autoupdate arch active url'
    Assert-Equal ('b' * 64) $updated64.GetString('hash') 'autoupdate arch active hash'
    Assert-Equal ([Abyss.Checkver.Update.ManifestPlaceholders]::PlaceholderUrl) $updatedArm.GetString('url') 'autoupdate arch pending placeholder url'
    Assert-Equal ([Abyss.Checkver.Update.ManifestPlaceholders]::PlaceholderHash) $updatedArm.GetString('hash') 'autoupdate arch pending placeholder hash'
    Assert-Equal 'a-1.0.0' $updatedArm.GetString('extract_dir') 'autoupdate arch pending preserves static fields'
    Assert-True ($archOutcome.Warnings | Where-Object { $_ -like 'arm64 marked pending*' }) 'autoupdate arch pending warning'

    $restoreManifest = $archOutcome.Manifest
    $resultRestore = [Abyss.Checkver.Core.CheckResult]::new()
    $resultRestore.Version = '1.2.0'
    $resultRestore.Variables['assets.x64.url'] = 'https://new/x-1.2.0.exe'
    $resultRestore.Variables['assets.x64.hash'] = ('c' * 64)
    $resultRestore.Variables['assets.arm64.url'] = 'https://new/a-1.2.0.exe'
    $resultRestore.Variables['assets.arm64.hash'] = ('d' * 64)
    $restoreOutcome = $engine.ApplyAsync($restoreManifest, $autoArch, $resultRestore).GetAwaiter().GetResult()
    $restoredArm = $restoreOutcome.Manifest.GetObject('architecture').GetObject('arm64')
    Assert-Equal 'https://new/a-1.2.0.exe' $restoredArm.GetString('url') 'autoupdate arm restored url'
    Assert-Equal ('d' * 64) $restoredArm.GetString('hash') 'autoupdate arm restored hash'
    Assert-Equal 'a-1.0.0' $restoredArm.GetString('extract_dir') 'autoupdate arm restore preserves static fields'
    Assert-True ($restoreOutcome.Warnings -contains 'arm64 restored') 'autoupdate arm restored warning'

    $manifestArray = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "version": "1.0.0",
  "architecture": {
    "64bit": {
      "url": ["https://old/a-1.0.0.zip", "https://old/b-1.0.0.zip"],
      "hash": ["olda", "oldb"]
    }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $autoArray = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "architecture": {
    "64bit": {
      "url": ["{{ assets.a.url }}", "{{ assets.b.url }}"]
    }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $resultArray = [Abyss.Checkver.Core.CheckResult]::new()
    $resultArray.Version = '1.1.0'
    $resultArray.Variables['assets.a.url'] = 'https://new/a-1.1.0.zip'
    $resultArray.Variables['assets.a.hash'] = ('a' * 64)
    $resultArray.Variables['assets.b.url'] = 'https://new/b-1.1.0.zip'
    $resultArray.Variables['assets.b.hash'] = ('b' * 64)
    $arrayOutcome = $engine.ApplyAsync($manifestArray, $autoArray, $resultArray).GetAwaiter().GetResult()
    $arrayArch = $arrayOutcome.Manifest.GetObject('architecture').GetObject('64bit')
    Assert-Equal 2 $arrayArch.GetArray('url').Count 'autoupdate array url count'
    Assert-Equal 2 $arrayArch.GetArray('hash').Count 'autoupdate array hash count'
    Assert-Equal 'https://new/b-1.1.0.zip' ([Abyss.Checkver.Json.JString]$arrayArch.GetArray('url').Items[1]).Value 'autoupdate array second url'
    Assert-Equal ('b' * 64) ([Abyss.Checkver.Json.JString]$arrayArch.GetArray('hash').Items[1]).Value 'autoupdate array second hash'

    $failManifest = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "version": "1.0.0",
  "architecture": {
    "64bit": { "url": "https://old/x-1.0.0.exe", "hash": "old64" },
    "arm64": { "url": "https://old/a-1.0.0.exe", "hash": "oldarm" }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $failAuto = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "architecture": {
    "64bit": { "url": "{{ assets.x64.url }}" },
    "arm64": { "url": "{{ assets.arm64.url }}" }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $failResult = [Abyss.Checkver.Core.CheckResult]::new()
    $failResult.Version = '1.1.0'
    $failResult.Variables['assets.x64.url'] = 'https://example.com/missing-x64.zip'
    $null = $failResult.MissingAssets.Add('arm64')
    $failThrew = $false
    $failMessage = ''
    try {
        $null = $engine.ApplyAsync($failManifest, $failAuto, $failResult).GetAwaiter().GetResult()
    }
    catch {
        $failThrew = $true
        $failMessage = $_.Exception.Message
    }
    Assert-True $failThrew 'autoupdate all architectures unavailable throws'
    Assert-True ($failMessage -match 'Details:') 'autoupdate all architectures unavailable includes details heading'
    Assert-True ($failMessage -match '64bit: .*missing-x64\.zip') 'autoupdate failure details include failing architecture URL'
    Assert-True ($failMessage -match "arm64: missing asset 'arm64'") 'autoupdate failure details include missing asset id'

    $sameFailUrl = 'https://example.com/missing-both.zip'
    $autoHandler.Add($sameFailUrl, '<!DOCTYPE html><html><body>404</body></html>', [System.Net.HttpStatusCode]::NotFound)
    $sameFailAuto = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "architecture": {
    "64bit": { "url": "{{ sharedUrl }}" },
    "arm64": { "url": "{{ sharedUrl }}" }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $sameFailResult = [Abyss.Checkver.Core.CheckResult]::new()
    $sameFailResult.Version = '1.1.0'
    $sameFailResult.Variables['sharedUrl'] = $sameFailUrl
    $sameFailThrew = $false
    $sameFailMessage = ''
    try {
        $null = $engine.ApplyAsync($failManifest, $sameFailAuto, $sameFailResult).GetAwaiter().GetResult()
    }
    catch {
        $sameFailThrew = $true
        $sameFailMessage = $_.Exception.Message
    }
    Assert-True $sameFailThrew 'autoupdate shared unavailable asset throws'
    Assert-True ($sameFailMessage -match "Details: 64bit, arm64: Asset is unavailable \(404\): $([regex]::Escape($sameFailUrl))") 'autoupdate groups identical architecture failures'
    Assert-True ($sameFailMessage -notmatch '<!DOCTYPE|<html') 'autoupdate excludes HTML response body from details'

    $recoverManifest = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "version": "1.0.0",
  "architecture": {
    "64bit": { "url": "https://keep/x64-1.0.0.zip", "hash": "keep64" },
    "arm64": { "url": "https://www.rfc-editor.org/rfc/rfc2606.txt", "hash": "b6869c8984701701bc2e6973b6ffc750d497f845cc1a65a106e9301590a13ab0" }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $recoverAuto = [Abyss.Checkver.Json.JsonParser]::Parse(@'
{
  "architecture": {
    "64bit": { "url": "{{ assets.x64.url }}" },
    "arm64": { "url": "{{ assets.arm64.url }}" }
  }
}
'@) -as [Abyss.Checkver.Json.JObject]
    $recoverMissing = [Abyss.Checkver.Core.CheckResult]::new()
    $recoverMissing.Version = '1.0.0'
    $null = $recoverMissing.MissingAssets.Add('arm64')
    $recoverMissingOutcome = $engine.RecoverPendingAsync($recoverManifest, $recoverAuto, $recoverMissing).GetAwaiter().GetResult()
    Assert-True (-not $recoverMissingOutcome.Changed) 'recover pending no change while still missing'
    $recoverStillArm = $recoverMissingOutcome.Manifest.GetObject('architecture').GetObject('arm64')
    Assert-Equal ([Abyss.Checkver.Update.ManifestPlaceholders]::PlaceholderUrl) $recoverStillArm.GetString('url') 'recover pending keeps placeholder'

    $recoverReady = [Abyss.Checkver.Core.CheckResult]::new()
    $recoverReady.Version = '1.0.0'
    $recoverReady.Variables['assets.arm64.url'] = 'https://new/arm64-1.0.0.zip'
    $recoverReady.Variables['assets.arm64.hash'] = ('d' * 64)
    $recoverReadyOutcome = $engine.RecoverPendingAsync($recoverManifest, $recoverAuto, $recoverReady).GetAwaiter().GetResult()
    Assert-True $recoverReadyOutcome.Changed 'recover pending changed when asset available'
    Assert-True ($recoverReadyOutcome.Warnings -contains 'arm64 restored') 'recover pending warning'
    $recoverArm = $recoverReadyOutcome.Manifest.GetObject('architecture').GetObject('arm64')
    $recoverX64 = $recoverReadyOutcome.Manifest.GetObject('architecture').GetObject('64bit')
    Assert-Equal 'https://new/arm64-1.0.0.zip' $recoverArm.GetString('url') 'recover pending arm64 url'
    Assert-Equal ('d' * 64) $recoverArm.GetString('hash') 'recover pending arm64 hash'
    Assert-Equal 'https://keep/x64-1.0.0.zip' $recoverX64.GetString('url') 'recover pending leaves active arch untouched'
    Assert-Equal 'keep64' $recoverX64.GetString('hash') 'recover pending leaves active hash untouched'
}
finally {
    $autoFetcher.Dispose()
}

# checkver report
. (Join-Path $PSScriptRoot '..' 'report.ps1')
$reportRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('abyss-report-test-' + [guid]::NewGuid().ToString('N'))
try {
    $reportStarted = [DateTimeOffset]::Parse('2026-12-29T18:23:45+08:00')
    $reportOptions = [ordered]@{ 'App' = '*'; 'Mode' = 'Update' }
    $reportPath = Write-CheckverReport -LogDir $reportRoot -StartedAt $reportStarted -Duration ([TimeSpan]::FromSeconds(125)) `
        -Options $reportOptions -Scanned 10 -Checked 8 -Updated 1 -Added 1 -PendingRestored 1 -UpdateAvailable 2 -UpToDate 3 -Skipped 2 `
        -Changes @([pscustomobject]@{ App = 'Vendor.App'; Action = 'updated'; OldVersion = '1.0.0'; NewVersion = '1.1.0'; Notes = 'arm64 pending' }) `
        -Errors @(
            [pscustomobject]@{ App = 'Vendor.Bad'; Stage = 'update'; Version = '1.2.3'; Message = "Line 1 | <bad>`nLine 2" }
            [pscustomobject]@{ App = 'Vendor.Asset'; Stage = 'update'; Version = '2.0.0'; Message = 'Exception calling "GetResult" with "0" argument(s): "All architectures are unavailable for the new version; manifest was not updated. Details: 64bit: Asset is unavailable (404): https://example.com/app-x64.zip; arm64: Asset is unavailable (404): https://example.com/app-arm64.zip"' }
            [pscustomobject]@{ App = 'Vendor.Source'; Stage = 'checkver'; Version = '1.0.0'; Message = 'Exception calling "GetResult" with "0" argument(s): "HTTP request failed (404) for ''https://api.github.com/repos/acme/app/releases/latest''."' }
            [pscustomobject]@{ App = 'Vendor.Net'; Stage = 'checkver'; Version = '1.0.0'; Message = 'Exception calling "GetResult" with "0" argument(s): "HTTP request failed (403) for ''https://example.com/blocked''. Response: <!DOCTYPE html><html><body>blocked</body></html>"' }
            [pscustomobject]@{ App = 'Vendor.Legacy'; Stage = 'update'; Version = '3.0.0'; Message = 'Exception calling "GetResult" with "0" argument(s): "All architectures are unavailable for the new version; manifest was not updated."' }
        ) `
        -Warnings @([pscustomobject]@{ App = 'Vendor.App'; Stage = 'update'; Message = 'arm64 pending' }) `
        -StartingRevision 'abc1234' -EndingRevision 'def5678'
    Assert-True (Test-Path -LiteralPath $reportPath) 'report file created'
    $reportText = [System.IO.File]::ReadAllText($reportPath, [System.Text.Encoding]::UTF8)
    Assert-True ($reportText.Contains('# abyss checkver')) 'report has title'
    Assert-True ($reportText.Contains('| Vendor.App |')) 'report has change row'
    Assert-True ($reportText.Contains('Line 1 \| &lt;bad&gt;<br>Line 2')) 'report escapes table cell and newline'
    Assert-True ($reportText.Contains('### P1 立即修复（1）')) 'report groups P1 errors'
    Assert-True ($reportText.Contains('### P2 先确认上游（1）')) 'report groups P2 errors'
    Assert-True ($reportText.Contains('### P3 暂不修复（1）')) 'report groups P3 errors'
    Assert-True ($reportText.Contains('### P4 待复现（2）')) 'report groups P4 errors'
    Assert-True ($reportText.Contains('| Vendor.Asset | update | 2.0.0 | 资源 URL 不可用 | 64bit: Asset is unavailable (404): https://example.com/app-x64.zip; arm64: Asset is unavailable (404): https://example.com/app-arm64.zip |')) 'report shows complete readable asset error'
    Assert-True ($reportText.Contains('Response: [HTML 响应已省略]')) 'report omits HTML response body from readable error'
    Assert-True ($reportText.Contains('<summary>完整错误信息（5）</summary>')) 'report includes collapsed full error details'
    Assert-True (Test-Path -LiteralPath (Join-Path $reportRoot 'latest.md')) 'report latest.md created'
    $indexText = [System.IO.File]::ReadAllText((Join-Path $reportRoot 'index.md'), [System.Text.Encoding]::UTF8)
    Assert-True ($indexText.Contains('checkver-2026-12-29_18-23-45.md')) 'report index links detail file'
}
finally {
    if (Test-Path -LiteralPath $reportRoot) {
        Remove-Item -LiteralPath $reportRoot -Recurse -Force
    }
}

$retentionRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('abyss-report-retention-' + [guid]::NewGuid().ToString('N'))
try {
    [void][System.IO.Directory]::CreateDirectory($retentionRoot)
    $oldReport = Join-Path $retentionRoot 'checkver-2020-01-01_00-00-00.md'
    $recentReport = Join-Path $retentionRoot 'checkver-2026-12-29_00-00-00.md'
    [System.IO.File]::WriteAllText($oldReport, 'old', [System.Text.UTF8Encoding]::new($false))
    [System.IO.File]::WriteAllText($recentReport, 'recent', [System.Text.UTF8Encoding]::new($false))
    [System.IO.File]::SetLastWriteTimeUtc($oldReport, [DateTime]::UtcNow.AddHours(-25))
    [System.IO.File]::SetLastWriteTimeUtc($recentReport, [DateTime]::UtcNow.AddHours(-1))
    $indexFile = Join-Path $retentionRoot 'index.md'
    $indexContent = @(
        '# index'
        ''
        '| Time | Report |'
        '| --- | --- |'
        '| old | [old](checkver-2020-01-01_00-00-00.md) |'
        '| recent | [recent](checkver-2026-12-29_00-00-00.md) |'
    ) -join "`n"
    [System.IO.File]::WriteAllText($indexFile, $indexContent + "`n", [System.Text.UTF8Encoding]::new($false))
    $retainedReport = Write-CheckverReport -LogDir $retentionRoot -StartedAt ([DateTimeOffset]::Now) -Duration ([TimeSpan]::FromSeconds(1)) -RetentionHours 24
    Assert-True (-not (Test-Path -LiteralPath $oldReport)) 'expired report removed'
    Assert-True (Test-Path -LiteralPath $recentReport) 'recent report retained'
    $filteredIndex = [System.IO.File]::ReadAllText($indexFile, [System.Text.Encoding]::UTF8)
    Assert-True (-not $filteredIndex.Contains('checkver-2020-01-01_00-00-00.md')) 'expired report index row removed'
    Assert-True ($filteredIndex.Contains('checkver-2026-12-29_00-00-00.md')) 'recent report index row retained'
    Assert-True ($filteredIndex.Contains([System.IO.Path]::GetFileName($retainedReport))) 'new report index row added'
}
finally {
    if (Test-Path -LiteralPath $retentionRoot) {
        Remove-Item -LiteralPath $retentionRoot -Recurse -Force
    }
}

if ($script:failures.Count -gt 0) {
    Write-Host "Failed: $($script:failures.Count), Passed: $script:passed" -ForegroundColor Red
    $script:failures | ForEach-Object { Write-Host $_ -ForegroundColor Red }
    exit 1
}

Write-Host "Passed: $script:passed" -ForegroundColor Green
