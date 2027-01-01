foreach ($_ in 'core', 'file', 'installer', 'lifecycle', 'scoop', 'system', 'var') { . $PSScriptRoot\$_.ps1 }
