$publicApi = @{
    'A-Start-Install'           = @()
    'A-Complete-Install'        = @()
    'A-Start-Uninstall'         = @()
    'A-Complete-Uninstall'      = @()
    'A-Install-App'             = @('Installer', 'Uninstaller', 'ArgumentList', 'TimeoutSec')
    'A-Install-Inno'            = @('Installer', 'Uninstaller', 'ArgumentList', 'TimeoutSec')
    'A-Install-Burn'            = @('Installer', 'ArgumentList', 'TimeoutSec')
    'A-Install-Msi'             = @('Installer', 'ArgumentList', 'TimeoutSec')
    'A-Install-MsixPackage'     = @('PackageFamilyName', 'Installer')
    'A-Install-Font'            = @('FontType')
    'A-Uninstall-App'           = @('Uninstaller', 'ArgumentList', 'TimeoutSec')
    'A-Uninstall-Inno'          = @('Uninstaller', 'ArgumentList', 'TimeoutSec')
    'A-Uninstall-Burn'          = @('Uninstaller', 'ArgumentList', 'TimeoutSec')
    'A-Uninstall-Msi'           = @('ProductCode', 'ArgumentList', 'TimeoutSec')
    'A-Uninstall-MsixPackage'   = @('PackageFamilyName')
    'A-Uninstall-Font'          = @()
    'A-Uninstall-Manually'      = @('Paths')
    'A-New-Link'                = @()
    'A-Repair-Link'             = @()
    'A-Remove-Link'             = @()
    'A-New-LinkFile'            = @('LinkPaths')
    'A-New-LinkDirectory'       = @('LinkPaths')
    'A-Ensure-Directory'        = @('Path')
    'A-New-File'                = @('Path', 'Content', 'Encoding')
    'A-Stop-Process'            = @('Extra', 'TimeoutSec')
    'A-Get-UninstallEntry'      = @('DisplayNamePattern', 'RequiredProperties')
    'A-Hold-App'                = @()
    'A-Deny-Update'             = @()
}

foreach ($apiFunction in $publicApi.Keys) {
    $expectedParameters = @($publicApi[$apiFunction])
    Test-Case "Public API contract: $apiFunction" {
        $command = Get-Command -Name $apiFunction -CommandType Function -ErrorAction SilentlyContinue
        Assert-True ($null -ne $command) "Function $apiFunction is missing"
        $paramNames = @($command.Parameters.Keys)
        foreach ($expected in $expectedParameters) {
            Assert-True ($paramNames -contains $expected) "$apiFunction missing parameter -$expected"
        }
    }
}

Test-Case 'Public API file boundary: api defines only documented A-* functions' {
    $utilRoot = Split-Path $PSScriptRoot -Parent
    $apiRoot = Join-Path $utilRoot 'version\2\api'
    $apiFiles = Get-ChildItem -LiteralPath $apiRoot -File -Filter '*.ps1'
    $found = @()
    foreach ($file in $apiFiles) {
        $matches = Select-String -LiteralPath $file.FullName -Pattern '^function\s+([A-Za-z0-9_-]+)'
        foreach ($m in $matches) {
            $fn = $m.Matches[0].Groups[1].Value
            $found += $fn
            Assert-True ($fn -like 'A-*') "Api file $($file.Name) defines non-A function $fn"
            Assert-True ($publicApi.ContainsKey($fn)) "Api file $($file.Name) defines undocumented API $fn"
        }
    }
    Assert-Equal $publicApi.Count @($found | Select-Object -Unique).Count
}

Test-Case 'Internal file boundary: internal defines no A-* public functions' {
    $utilRoot = Split-Path $PSScriptRoot -Parent
    $internalRoot = Join-Path $utilRoot 'version\2\internal'
    $internalFiles = Get-ChildItem -LiteralPath $internalRoot -File -Filter '*.ps1'
    $violations = @()
    foreach ($file in $internalFiles) {
        $matches = Select-String -LiteralPath $file.FullName -Pattern '^function\s+(A-[A-Za-z0-9_-]+)'
        foreach ($m in $matches) {
            $violations += "$($file.Name):$($m.Matches[0].Groups[1].Value)"
        }
    }
    Assert-Equal 0 $violations.Count ("Found A-* functions in internal: " + ($violations -join ', '))
}

Test-Case 'Schema A-* API references match documented public APIs' {
    $schemaRoot = Join-Path (Split-Path $PSScriptRoot -Parent | Split-Path -Parent) 'schema'
    $schemaFiles = Get-ChildItem -LiteralPath $schemaRoot -File -Filter '*.schema.json'
    $pattern = 'A-(?:Start|Complete|Install|Uninstall|New|Repair|Remove|Ensure|Stop|Hold|Deny)(?:-[A-Za-z0-9]+)+'
    foreach ($file in $schemaFiles) {
        $text = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
        $tokens = [regex]::Matches($text, $pattern) | ForEach-Object { $_.Value } | Sort-Object -Unique
        foreach ($token in $tokens) {
            Assert-True ($publicApi.ContainsKey($token)) "Schema $($file.Name) references undocumented API $token"
        }
    }
}
