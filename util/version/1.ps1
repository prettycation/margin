foreach ($marginLibrary in 'core', 'file', 'installer', 'system') {
    . "$PSScriptRoot\..\lib\$marginLibrary.ps1"
}
Remove-Variable marginLibrary -ErrorAction SilentlyContinue
