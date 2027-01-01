#Requires -Version 7.7

[CmdletBinding()]
param(
    [switch]$Check
)

$ErrorActionPreference = 'Stop'

$script:MessageLocale = if ($PSUICulture -like 'zh*') { 'zh-CN' } else { 'en-US' }
$script:Messages = @{
    'en-US' = @{
        sourceNotFound     = 'Schema source file not found in: {0}'
        multipleSources    = 'Multiple schema source files found in: {0}'
        localesNotFound    = 'Schema locales directory not found: {0}'
        noLocaleFiles      = 'No locale files found in: {0}'
        invalidLocaleRoot  = 'Locale file must contain a JSON object: {0}'
        invalidLocaleKey   = 'Locale key must be a JSON Pointer: {0} -> {1}'
        duplicateLocaleKey = 'Duplicate locale key: {0} -> {1}'
        missingLocaleText  = 'Missing locale text: {0} -> {1}'
        expectedValue      = 'Locale value must be a string or an array of strings: {0} -> {1}'
        unusedLocaleText   = 'Unused locale text: {0} -> {1}'
        missingGenerated   = 'Generated schema file is missing: {0}'
        outdatedGenerated  = 'Generated schema file is out of date: {0}'
        generated          = 'Generated {0}'
        upToDate           = 'Schema files are up to date: {0}'
    }
    'zh-CN' = @{
        sourceNotFound     = '未找到 Schema 结构文件，目录: {0}'
        multipleSources    = '找到多个 Schema 结构文件，目录: {0}'
        localesNotFound    = '未找到 Schema 语言目录: {0}'
        noLocaleFiles      = '语言目录中没有 locale 文件: {0}'
        invalidLocaleRoot  = '语言文件必须是 JSON 对象: {0}'
        invalidLocaleKey   = '语言键必须是 JSON Pointer: {0} -> {1}'
        duplicateLocaleKey = '语言键重复: {0} -> {1}'
        missingLocaleText  = '缺少语言文本: {0} -> {1}'
        expectedValue      = '语言值必须是字符串或字符串数组: {0} -> {1}'
        unusedLocaleText   = '未使用的语言文本: {0} -> {1}'
        missingGenerated   = '生成的 Schema 文件不存在: {0}'
        outdatedGenerated  = '生成的 Schema 文件已过时: {0}'
        generated          = '已生成 {0}'
        upToDate           = 'Schema 文件已是最新: {0}'
    }
}

function Get-Message {
    param(
        [string]$Key,
        [object[]]$Arguments = @()
    )
    $template = $script:Messages[$script:MessageLocale][$Key]
    if ($Arguments.Count -gt 0) {
        return [string]::Format($template, $Arguments)
    }
    return $template
}

$schemaDir = $PSScriptRoot
$srcDir = [System.IO.Path]::Combine($schemaDir, 'src')
$localesDir = [System.IO.Path]::Combine($schemaDir, 'locale')

if (-not [System.IO.Directory]::Exists($srcDir)) {
    throw (Get-Message 'sourceNotFound' @($srcDir))
}
$sourceFiles = [System.IO.Directory]::GetFiles($srcDir, '*.schema.json', [System.IO.SearchOption]::TopDirectoryOnly)
[Array]::Sort($sourceFiles, [System.StringComparer]::OrdinalIgnoreCase)
if ($sourceFiles.Count -eq 0) {
    throw (Get-Message 'sourceNotFound' @($srcDir))
}
if ($sourceFiles.Count -gt 1) {
    throw (Get-Message 'multipleSources' @($srcDir))
}

$sourceFile = $sourceFiles[0]
$schemaBaseName = [System.IO.Path]::GetFileName($sourceFile)
$schemaBaseName = $schemaBaseName.Substring(0, $schemaBaseName.Length - '.schema.json'.Length)
$sourceText = [System.IO.File]::ReadAllText($sourceFile)
$outputNewLine = if ($sourceText.Contains("`r`n")) { "`r`n" } else { "`n" }

if (-not [System.IO.Directory]::Exists($localesDir)) {
    throw (Get-Message 'localesNotFound' @($localesDir))
}

function ConvertTo-JsonPointer {
    param([string]$Token)
    return $Token.Replace('~', '~0').Replace('/', '~1')
}

function Get-Placeholders {
    param(
        $Node,
        [string]$Pointer,
        [System.Collections.Generic.List[object]]$Result
    )

    if ($Node -is [System.Text.Json.Nodes.JsonObject]) {
        foreach ($property in $Node) {
            $name = [string]$property.Key
            $value = $property.Value
            $childPointer = $Pointer + '/' + (ConvertTo-JsonPointer $name)
            if ($value -is [System.Text.Json.Nodes.JsonValue] -and
                $value.GetValueKind() -eq [System.Text.Json.JsonValueKind]::String -and
                $value.GetValue[string]() -eq '$i18n') {
                $Result.Add([pscustomobject]@{
                    Pointer  = $childPointer
                    Property = $name
                    Object   = $Node
                })
            }
            else {
                Get-Placeholders -Node $value -Pointer $childPointer -Result $Result
            }
        }
    }
    elseif ($Node -is [System.Text.Json.Nodes.JsonArray]) {
        for ($i = 0; $i -lt $Node.Count; $i++) {
            Get-Placeholders -Node $Node[$i] -Pointer ($Pointer + '/' + $i) -Result $Result
        }
    }
}

function Get-JsonText {
    param(
        $Node,
        [string]$NewLine
    )
    $options = [System.Text.Json.JsonSerializerOptions]::new()
    $options.WriteIndented = $true
    $options.Encoder = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
    $json = $Node.ToJsonString($options)
    $json = $json.Replace("`r`n", "`n").Replace("`n", $NewLine)
    if (-not $json.EndsWith($NewLine)) {
        $json += $NewLine
    }
    return $json
}

function ConvertTo-NormalizedNewLine {
    param([string]$Text)
    return $Text.Replace("`r`n", "`n").Replace("`r", "`n")
}

function Test-LocaleValue {
    param($Value, [string]$LocaleName, [string]$Pointer)
    if ($Value -is [System.Text.Json.Nodes.JsonValue]) {
        if ($Value.GetValueKind() -eq [System.Text.Json.JsonValueKind]::String) {
            return
        }
    }
    elseif ($Value -is [System.Text.Json.Nodes.JsonArray]) {
        $allStrings = $true
        foreach ($item in $Value) {
            if ($item -isnot [System.Text.Json.Nodes.JsonValue] -or
                $item.GetValueKind() -ne [System.Text.Json.JsonValueKind]::String) {
                $allStrings = $false
                break
            }
        }
        if ($allStrings) {
            return
        }
    }
    throw (Get-Message 'expectedValue' @($LocaleName, $Pointer))
}

$localeFiles = [System.IO.Directory]::GetFiles($localesDir, '*.json', [System.IO.SearchOption]::TopDirectoryOnly)
[Array]::Sort($localeFiles, [System.StringComparer]::OrdinalIgnoreCase)
if ($localeFiles.Count -eq 0) {
    throw (Get-Message 'noLocaleFiles' @($localesDir))
}

$hasDrift = $false
$generated = [System.Collections.Generic.List[string]]::new()

foreach ($localeFile in $localeFiles) {
    $localeName = [System.IO.Path]::GetFileNameWithoutExtension($localeFile)
    $localeNode = [System.Text.Json.Nodes.JsonNode]::Parse([System.IO.File]::ReadAllText($localeFile))
    if ($localeNode -isnot [System.Text.Json.Nodes.JsonObject]) {
        throw (Get-Message 'invalidLocaleRoot' @($localeFile))
    }

    $localeMap = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    foreach ($property in $localeNode) {
        $key = [string]$property.Key
        if (-not $key.StartsWith('/')) {
            throw (Get-Message 'invalidLocaleKey' @($localeName, $key))
        }
        if ($localeMap.ContainsKey($key)) {
            throw (Get-Message 'duplicateLocaleKey' @($localeName, $key))
        }
        $localeMap.Add($key, $property.Value)
    }

    $target = [System.Text.Json.Nodes.JsonNode]::Parse($sourceText)
    $placeholders = [System.Collections.Generic.List[object]]::new()
    Get-Placeholders -Node $target -Pointer '' -Result $placeholders

    $used = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($placeholder in $placeholders) {
        $pointer = $placeholder.Pointer
        if (-not $localeMap.ContainsKey($pointer)) {
            throw (Get-Message 'missingLocaleText' @($localeName, $pointer))
        }
        $value = $localeMap[$pointer]
        Test-LocaleValue -Value $value -LocaleName $localeName -Pointer $pointer
        $placeholder.Object[$placeholder.Property] = $value.DeepClone()
        [void]$used.Add($pointer)
    }

    foreach ($key in $localeMap.Keys) {
        if (-not $used.Contains($key)) {
            throw (Get-Message 'unusedLocaleText' @($localeName, $key))
        }
    }

    $outputFile = [System.IO.Path]::Combine($schemaDir, "$schemaBaseName.$localeName.schema.json")
    $expected = Get-JsonText -Node $target -NewLine $outputNewLine
    $relativeOutput = [System.IO.Path]::GetRelativePath($schemaDir, $outputFile)

    if ($Check) {
        if (-not [System.IO.File]::Exists($outputFile)) {
            Write-Error (Get-Message 'missingGenerated' @($relativeOutput)) -ErrorAction Continue
            $hasDrift = $true
            continue
        }
        $actual = [System.IO.File]::ReadAllText($outputFile)
        if ((ConvertTo-NormalizedNewLine $actual) -ne (ConvertTo-NormalizedNewLine $expected)) {
            Write-Error (Get-Message 'outdatedGenerated' @($relativeOutput)) -ErrorAction Continue
            $hasDrift = $true
            continue
        }
        $generated.Add($relativeOutput)
    }
    else {
        [System.IO.File]::WriteAllText($outputFile, $expected, [System.Text.UTF8Encoding]::new($false))
        $generated.Add($relativeOutput)
        Write-Host (Get-Message 'generated' @($relativeOutput))
    }
}

if ($Check) {
    if ($hasDrift) {
        exit 1
    }
    Write-Host (Get-Message 'upToDate' @(($generated -join ', ')))
}
