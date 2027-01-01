$script:__abgox_abyss_locale_root = [System.IO.Path]::Combine((Split-Path -Parent $PSScriptRoot), 'locale')
$script:__abgox_abyss_locale = if ($PSUICulture -like 'zh*') { 'zh-CN' } else { 'en-US' }
$script:__abgox_abyss_locale_catalogs = @{}

function script:Get-AbyssMessage {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name,
        [hashtable]$Arguments,
        [string]$Locale,
        [string]$DocsPath
    )

    $targetLocale = if ([string]::IsNullOrWhiteSpace($Locale)) {
        $script:__abgox_abyss_locale
    }
    else {
        $Locale
    }
    if ([string]::IsNullOrWhiteSpace($targetLocale)) {
        $targetLocale = 'en-US'
    }

    $catalogs = $script:__abgox_abyss_locale_catalogs
    if ($null -eq $catalogs) {
        $catalogs = @{}
        $script:__abgox_abyss_locale_catalogs = $catalogs
    }
    if (!$catalogs.ContainsKey($targetLocale)) {
        $catalog = @{}
        $localePath = [System.IO.Path]::Combine($script:__abgox_abyss_locale_root, "$targetLocale.json")
        if ([System.IO.File]::Exists($localePath)) {
            try {
                $raw = [System.IO.File]::ReadAllText($localePath, [System.Text.Encoding]::UTF8)
                $json = $raw | ConvertFrom-Json -ErrorAction Stop
                foreach ($property in $json.PSObject.Properties) {
                    $catalog[$property.Name] = [string]$property.Value
                }
            }
            catch { }
        }
        $catalogs[$targetLocale] = $catalog
    }

    $catalog = $catalogs[$targetLocale]
    if ($catalog.Count -eq 0 -and $targetLocale -ne 'en-US') {
        return (Get-AbyssMessage -Name $Name -Arguments $Arguments -Locale 'en-US' -DocsPath $DocsPath)
    }
    if (!$catalog.ContainsKey($Name)) {
        return $Name
    }

    $template = [string]$catalog[$Name]
    if ([string]::IsNullOrEmpty($template)) {
        return $Name
    }
    if ($null -ne $Arguments) {
        $template = [regex]::Replace($template, '\{([A-Za-z0-9_]+)\}', {
                param($match)
                $key = $match.Groups[1].Value
                if ($Arguments.ContainsKey($key)) {
                    return [string]$Arguments[$key]
                }
                return $match.Value
            })
    }
    if ($DocsPath) {
        $culture = if ($targetLocale -like 'zh*') { 'zh-CN' } else { $targetLocale }
        $url = Get-AbyssDocUrl -Path $DocsPath -Culture $culture
        $referTemplate = if ($catalog.ContainsKey('docs.refer')) { [string]$catalog['docs.refer'] } else { 'Refer to: {url}' }
        $template = $template + "`n" + $referTemplate.Replace('{url}', $url)
    }
    return $template
}
