#Requires -Version 7.7

# Loads the embedded C# core used by script/checkver.ps1.
# Source files live under src/ and are compiled in-process; no dotnet SDK or build step is required.
if ('Abyss.Checkver.Core.TemplateEngine' -as [type]) {
    return
}

try {
    Add-Type -AssemblyName System.Text.Json -ErrorAction Stop
}
catch {
    # System.Text.Json is part of the runtime used by PowerShell 7.7; Add-Type may fail when the assembly is already loaded.
    if (-not ('System.Text.Json.JsonDocument' -as [type])) {
        throw
    }
}

$srcRoot = Join-Path $PSScriptRoot 'src'
$sourceFiles = Get-ChildItem -LiteralPath $srcRoot -Recurse -File -Filter '*.cs' | Sort-Object FullName
if (!$sourceFiles -or $sourceFiles.Count -eq 0) {
    throw "No C# source files found under '$srcRoot'."
}

Add-Type -Path $sourceFiles.FullName
