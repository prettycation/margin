function ConvertTo-AbyssHashtable {
    <#
    .SYNOPSIS
        将 ConvertFrom-Json 产物递归转换为 hashtable，兼容 PowerShell 5.1 / 7。
    #>
    param(
        $InputObject
    )

    if ($null -eq $InputObject) {
        return $null
    }

    if ($InputObject -is [System.Collections.IDictionary]) {
        $result = @{}
        foreach ($key in $InputObject.Keys) {
            $result[$key] = ConvertTo-AbyssHashtable $InputObject[$key]
        }
        return $result
    }

    if ($InputObject -is [System.Management.Automation.PSCustomObject]) {
        $result = @{}
        foreach ($property in $InputObject.PSObject.Properties) {
            $result[$property.Name] = ConvertTo-AbyssHashtable $property.Value
        }
        return $result
    }

    if ($InputObject -is [System.Collections.IEnumerable] -and
        $InputObject -isnot [string] -and
        $InputObject -isnot [byte[]]) {
        $list = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $InputObject) {
            $list.Add((ConvertTo-AbyssHashtable $item))
        }
        return , $list.ToArray()
    }

    return $InputObject
}

function Get-AbyssStatePath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Dir
    )
    return [System.IO.Path]::Combine($Dir, '@abgox.abyss.json')
}

function Read-AbyssJsonFile {
    <#
    .SYNOPSIS
        读取 abyss JSON 文件；文件不存在时返回 $null，解析失败时重试。
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [int]$RetryCount = 5
    )

    if (![System.IO.File]::Exists($Path)) {
        return $null
    }

    $lastError = $null
    for ($i = 0; $i -lt $RetryCount; $i++) {
        try {
            $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
            if ([string]::IsNullOrWhiteSpace($raw)) {
                return $null
            }
            $json = $raw | ConvertFrom-Json -ErrorAction Stop
            return (ConvertTo-AbyssHashtable $json)
        }
        catch {
            $lastError = $_
            Start-Sleep -Milliseconds 50
        }
    }

    throw (Get-AbyssMessage -Name 'json.readFailed' -Arguments @{ path = $Path; error = $lastError.Exception.Message })
}

function Write-AbyssJsonFile {
    <#
    .SYNOPSIS
        原子写入 JSON 文件（同目录临时文件 + 替换），UTF-8 无 BOM。
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        $Object,
        [int]$Depth = 20,
        [int]$RetryCount = 5
    )

    $parent = [System.IO.Path]::GetDirectoryName($Path)
    if ($parent -and ![System.IO.Directory]::Exists($parent)) {
        [void][System.IO.Directory]::CreateDirectory($parent)
    }

    $json = $Object | ConvertTo-Json -Depth $Depth
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
    $tempPath = "$Path.tmp.$([guid]::NewGuid().ToString('N'))"

    try {
        [System.IO.File]::WriteAllText($tempPath, $json, $utf8NoBom)

        $lastError = $null
        for ($i = 0; $i -lt $RetryCount; $i++) {
            try {
                if ([System.IO.File]::Exists($Path)) {
                    [System.IO.File]::Replace($tempPath, $Path, [NullString]::Value)
                }
                else {
                    [System.IO.File]::Move($tempPath, $Path)
                }
                return
            }
            catch {
                $lastError = $_
                Start-Sleep -Milliseconds 50
            }
        }
        throw (Get-AbyssMessage -Name 'json.writeFailed' -Arguments @{ path = $Path; error = $lastError.Exception.Message })
    }
    finally {
        if ([System.IO.File]::Exists($tempPath)) {
            try { [System.IO.File]::Delete($tempPath) } catch { }
        }
    }
}

function Read-AbyssState {
    <#
    .SYNOPSIS
        读取 abyss 统一状态文件；文件不存在时返回 $null。
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [int]$RetryCount = 5
    )

    return (Read-AbyssJsonFile -Path $Path -RetryCount $RetryCount)
}

function Write-AbyssState {
    <#
    .SYNOPSIS
        原子写入 abyss 统一状态文件（同目录临时文件 + 替换），UTF-8 无 BOM。
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [System.Collections.IDictionary]$State,
        [int]$RetryCount = 5
    )

    if (!$State.Contains('version')) {
        $State['version'] = 2
    }

    Write-AbyssJsonFile -Path $Path -Object $State -Depth 20 -RetryCount $RetryCount
}

function Initialize-AbyssState {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $state = Read-AbyssState -Path $Path
    if ($null -eq $state) {
        $state = @{ version = 2 }
    }
    elseif (!$state.ContainsKey('version')) {
        $state['version'] = 2
    }
    return $state
}

function Update-AbyssState {
    <#
    .SYNOPSIS
        读-合并-写 abyss 状态文件。传入脚本块修改状态对象。
    .EXAMPLE
        Update-AbyssState -Path $p -Update { param($s) $s['location'] = '...' }
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [scriptblock]$Update,
        [int]$RetryCount = 5
    )

    $lastError = $null
    for ($i = 0; $i -lt $RetryCount; $i++) {
        try {
            $state = Initialize-AbyssState -Path $Path
            $returned = & $Update $state
            if ($null -ne $returned -and $returned -is [System.Collections.IDictionary]) {
                $state = $returned
            }
            if (!$state.Contains('version')) {
                $state['version'] = 2
            }
            Write-AbyssState -Path $Path -State $state
            return $state
        }
        catch {
            $lastError = $_
            Start-Sleep -Milliseconds 50
        }
    }
    throw (Get-AbyssMessage -Name 'state.updateFailed' -Arguments @{ path = $Path; error = $lastError.Exception.Message })
}

function Get-AbyssStateSection {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    $state = Read-AbyssState -Path $Path
    if ($null -eq $state -or !$state.ContainsKey($Name)) {
        return $null
    }
    return $state[$Name]
}

function Set-AbyssStateSection {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Name,
        $Value
    )

    $state = Update-AbyssState -Path $Path -Update {
        param($s)
        $s[$Name] = $Value
        return $s
    }
    return $state
}
