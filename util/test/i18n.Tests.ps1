function Read-TestLocaleCatalog {
    param([string]$Path)
    $json = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop
    $map = @{}
    foreach ($property in $json.PSObject.Properties) {
        $map[$property.Name] = [string]$property.Value
    }
    return $map
}

$i18nLocaleRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'version\2\locale'
$i18nRuntimeRoot = Join-Path (Split-Path $PSScriptRoot -Parent) 'version\2'

Test-Case 'Locale catalogs share the same keys and placeholders' {
    $en = Read-TestLocaleCatalog -Path (Join-Path $i18nLocaleRoot 'en-US.json')
    $zh = Read-TestLocaleCatalog -Path (Join-Path $i18nLocaleRoot 'zh-CN.json')

    $missingInZh = @($en.Keys | Where-Object { !$zh.ContainsKey($_) })
    $missingInEn = @($zh.Keys | Where-Object { !$en.ContainsKey($_) })
    Assert-Equal 0 $missingInZh.Count ('Keys missing in zh-CN: ' + ($missingInZh -join ', '))
    Assert-Equal 0 $missingInEn.Count ('Keys missing in en: ' + ($missingInEn -join ', '))

    $placeholderPattern = '\{([A-Za-z0-9_]+)\}'
    foreach ($key in $en.Keys) {
        $enNames = @([regex]::Matches($en[$key], $placeholderPattern) | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        $zhNames = @([regex]::Matches($zh[$key], $placeholderPattern) | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
        Assert-Equal ($enNames -join ',') ($zhNames -join ',') "Placeholder mismatch for '$key'"
        Assert-False ($en[$key] -match '\{\d+\}') "English message '$key' uses positional placeholder"
        Assert-False ($zh[$key] -match '\{\d+\}') "Chinese message '$key' uses positional placeholder"
    }
}

Test-Case 'Locale catalogs do not contain unused messages' {
    $en = Read-TestLocaleCatalog -Path (Join-Path $i18nLocaleRoot 'en-US.json')
    $runtimeFiles = @(Get-ChildItem -LiteralPath $i18nRuntimeRoot -Recurse -File -Filter '*.ps1')
    $runtimeText = (@($runtimeFiles | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) })) -join "`n"
    $unused = @($en.Keys | Where-Object { !$runtimeText.Contains("'$_'") })
    Assert-Equal 0 $unused.Count ('Unused locale keys: ' + ($unused -join ', '))
}

Test-Case 'Get-AbyssMessage formats named placeholders in both locales' {
    $en = Read-TestLocaleCatalog -Path (Join-Path $i18nLocaleRoot 'en-US.json')
    $zh = Read-TestLocaleCatalog -Path (Join-Path $i18nLocaleRoot 'zh-CN.json')
    $args = @{ app = 'Vendor.App'; other = 'Vendor.Other' }

    $enExpected = $en['conflict'].Replace('{app}', $args['app']).Replace('{other}', $args['other'])
    $zhExpected = $zh['conflict'].Replace('{app}', $args['app']).Replace('{other}', $args['other'])
    Assert-Equal $enExpected (Get-AbyssMessage -Name 'conflict' -Arguments $args -Locale 'en-US')
    Assert-Equal $zhExpected (Get-AbyssMessage -Name 'conflict' -Arguments $args -Locale 'zh-CN')
    Assert-True ($enExpected -ne $zhExpected) 'Expected Chinese and English messages to differ'
}

Test-Case 'Get-AbyssMessage appends localized documentation links' {
    $en = Read-TestLocaleCatalog -Path (Join-Path $i18nLocaleRoot 'en-US.json')
    $zh = Read-TestLocaleCatalog -Path (Join-Path $i18nLocaleRoot 'zh-CN.json')
    $args = @{ bucket = 'other' }

    $enUrl = Get-AbyssDocUrl -Path 'tips/bucket-name' -Culture 'en-US'
    $zhUrl = Get-AbyssDocUrl -Path 'tips/bucket-name' -Culture 'zh-CN'
    $enMessage = Get-AbyssMessage -Name 'bucket.name' -Arguments $args -Locale 'en-US' -DocsPath 'tips/bucket-name'
    $zhMessage = Get-AbyssMessage -Name 'bucket.name' -Arguments $args -Locale 'zh-CN' -DocsPath 'tips/bucket-name'

    $enExpected = $en['bucket.name'].Replace('{bucket}', $args['bucket']) + "`n" + $en['docs.refer'].Replace('{url}', $enUrl)
    $zhExpected = $zh['bucket.name'].Replace('{bucket}', $args['bucket']) + "`n" + $zh['docs.refer'].Replace('{url}', $zhUrl)
    Assert-Equal $enExpected $enMessage
    Assert-Equal $zhExpected $zhMessage
}

Test-Case 'Runtime output calls bypass scoop-i18n cmdlet hooks' {
    $pattern = '(?m)(^|[;{])\s*Write-(Host|Output|Warning|Error|Verbose|Debug)\s'
    $violations = @()
    foreach ($file in @(Get-ChildItem -LiteralPath $i18nRuntimeRoot -Recurse -File -Filter '*.ps1')) {
        $text = [System.IO.File]::ReadAllText($file.FullName)
        if ($text -match $pattern) {
            $violations += $file.FullName.Substring($i18nRuntimeRoot.Length + 1)
        }
    }
    Assert-Equal 0 $violations.Count ('Unqualified output calls: ' + ($violations -join ', '))
}
