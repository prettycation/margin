foreach ($_ in 'core', 'file', 'installer', 'lifecycle', 'scoop', 'system', 'var') { . $PSScriptRoot\$_.ps1 }

function script:A-Load-UnicodeShortcut {
    if (-not ('Margin.UnicodeShortcut' -as [type])) {
        Add-Type -Path "$PSScriptRoot\..\..\..\extra\srbbj.SharpInput\UnicodeShortcut.cs" -ErrorAction Stop
    }
}
