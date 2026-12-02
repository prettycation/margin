#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ('margin-util-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$link = Join-Path $root 'junction'
$target = Join-Path $root 'data'
try {
    # Parse every runtime file, including scripts not exercised by this smoke test.
    Get-ChildItem "$PSScriptRoot\..\util" -Recurse -Filter '*.ps1' | ForEach-Object {
        $tokens = $null
        $parseErrors = $null
        $null = [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$parseErrors)
        if ($parseErrors) { throw ($parseErrors | Out-String) }
    }
    # Parse every manifest lifecycle script without executing third-party installers.
    Get-ChildItem "$PSScriptRoot\..\bucket" -Recurse -Filter '*.json' | ForEach-Object {
        $manifestPath = $_.FullName
        $manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($hook in @('pre_install', 'post_install', 'pre_uninstall', 'post_uninstall')) {
            if ($manifest.$hook) {
                $tokens = $null
                $parseErrors = $null
                $null = [System.Management.Automation.Language.Parser]::ParseInput(($manifest.$hook -join "`n"), [ref]$tokens, [ref]$parseErrors)
                if ($parseErrors) { throw "${manifestPath} ${hook}: $($parseErrors | Out-String)" }
            }
        }
    }
    . "$PSScriptRoot\..\util\lib\file.ps1"
    . "$PSScriptRoot\..\util\lib\core.ps1"
    if (!(A-Test-PathPrefix "$root\data\x" $root)) { throw 'Path prefix failed' }
    if (A-Test-PathPrefix "$root-other\x" $root) { throw 'False path prefix' }
    A-Ensure-Directory $target
    [IO.File]::WriteAllText("$target\sentinel.txt", 'user-data')
    New-Item -ItemType Junction -Path $link -Target $target -ErrorAction Stop | Out-Null
    if (!(A-Test-LinkPointsTo $link $target)) { throw 'Wrong junction target' }
    if ((Get-Content -LiteralPath "$link\sentinel.txt" -Raw) -ne 'user-data') { throw 'Junction unreadable' }
    A-Remove-LinkItem $link
    if ((Get-Content -LiteralPath "$target\sentinel.txt" -Raw) -ne 'user-data') { throw 'Unlink removed data' }
    if (Test-Path -LiteralPath $link) { throw 'Junction not removed' }
    Write-Host 'Native utility smoke test passed.'
} finally {
    if (A-Test-SoftLink $link) { A-Remove-LinkItem $link }
    Remove-Item -LiteralPath $root -Recurse -Force
}
