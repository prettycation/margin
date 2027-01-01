foreach ($_ in 'core', 'file', 'installer', 'lifecycle', 'scoop', 'system', 'var') { . $PSScriptRoot\$_.ps1 }

# The installed v1 SharpInput manifest still calls this name during uninstall.
if ($app -eq 'srbbj.SharpInput' -and $HookType -eq 'pre_uninstall') {
    Set-Alias -Scope Local -Name A-Load-UnicodeShortcut -Value "$PSScriptRoot\..\..\..\extra\srbbj.SharpInput\load.ps1"
}
