if (!('Margin.UnicodeShortcut' -as [type])) {
    Add-Type -Path "$PSScriptRoot\UnicodeShortcut.cs" -ErrorAction Stop
}
