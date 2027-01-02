#Requires -Version 7.7

<#
.SYNOPSIS
    一次性迁移脚本：把旧清单的 argument 迁移为最终声明式形态（省略 / 对象 / 数组）。

.DESCRIPTION
    最终契约：
    - 省略 = 该方法默认静默参数（app / inno 默认用户作用域，含 /CurrentUser）
    - 对象 = { "scope": "machine", "append": ... }（scope 仅 machine：不追加 /CurrentUser）
    - 数组 = 完全自定义参数
    - 卸载默认参数：app /S；inno /VERYSILENT /SUPPRESSMSGBOXES /NORESTART；msi / burn /quiet /norestart

    脚本会检测已经迁移到最终格式的清单（存在 argument.scope = machine）并中止，避免重复运行。

    默认只做 dry-run，不写回文件；加 -Apply 才写回。
#>
[CmdletBinding()]
param(
    [switch]$Apply,
    [string]$BucketRoot
)

$ErrorActionPreference = 'Stop'

$repoRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($PSScriptRoot, '..', '..'))
if (!$BucketRoot) { $BucketRoot = [System.IO.Path]::Combine($repoRoot, 'bucket') }
$files = Get-ChildItem -LiteralPath $BucketRoot -Recurse -File -Filter '*.json' | Sort-Object FullName

function Get-StringNodeValue {
    param($Node)
    $text = $Node.GetValue[string]()
    return $text
}

function Split-FragmentTokens {
    param([string]$Fragment)
    $tokens = [System.Collections.Generic.List[string]]::new()
    $sb = [System.Text.StringBuilder]::new()
    $inDouble = $false
    $inSingle = $false
    foreach ($ch in $Fragment.ToCharArray()) {
        if ($ch -eq '"' -and -not $inSingle) { $inDouble = -not $inDouble; [void]$sb.Append($ch) }
        elseif ($ch -eq "'" -and -not $inDouble) { $inSingle = -not $inSingle; [void]$sb.Append($ch) }
        elseif ([char]::IsWhiteSpace($ch) -and -not $inDouble -and -not $inSingle) {
            if ($sb.Length -gt 0) { $tokens.Add($sb.ToString()); [void]$sb.Clear() }
        }
        else { [void]$sb.Append($ch) }
    }
    if ($sb.Length -gt 0) { $tokens.Add($sb.ToString()) }
    return @($tokens.ToArray())
}

function Get-NormalizeToken {
    param([string]$Method)
    if ($Method -eq 'app') { return { param($t) $t } }
    return { param($t) $t.ToLowerInvariant() }
}

function Get-LegacyDefaultTokens {
    param([string]$Action, [string]$Method, [bool]$HasLocation)
    switch ($Action) {
        'install' {
            switch ($Method) {
                'app' { $list = @('/S'); if (!$HasLocation) { $list += '/D=$dir\app' }; return $list }
                'inno' {
                    $dirArg = if ($HasLocation) { '/Dir="$location"' } else { '/Dir="$dir\app"' }
                    return @('/SP-', '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', $dirArg)
                }
                'msi' { return @('/quiet', '/norestart') }
                'burn' { return @('/quiet', '/norestart') }
            }
        }
        'uninstall' {
            switch ($Method) {
                'app' { return @('/S') }
                'inno' { return @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART') }
                'msi' { return @('/quiet', '/norestart') }
                'burn' { return @('/quiet', '/norestart') }
            }
        }
    }
    return @()
}

function ConvertTo-Key {
    param([string[]]$Tokens, [scriptblock]$Normalize)
    return (@($Tokens | ForEach-Object { & $Normalize $_ } | Sort-Object -CaseSensitive) -join "`u{0001}")
}

function Get-MultisetDiff {
    param([string[]]$Tokens, [string[]]$Base, [scriptblock]$Normalize)
    $baseCount = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
    foreach ($b in $Base) { $k = & $Normalize $b; $baseCount[$k] = 1 + [int]$baseCount[$k] }
    $extras = [System.Collections.Generic.List[string]]::new()
    foreach ($t in $Tokens) {
        $k = & $Normalize $t
        if ($baseCount.ContainsKey($k) -and $baseCount[$k] -gt 0) { $baseCount[$k]-- }
        else { $extras.Add($t) }
    }
    $isSuperset = $true
    foreach ($v in $baseCount.Values) { if ($v -gt 0) { $isSuperset = $false; break } }
    return @{ IsSuperset = $isSuperset; Extras = @($extras.ToArray()) }
}

function New-AppendNode {
    param([string[]]$Tokens)
    if ($Tokens.Count -eq 1) { return [System.Text.Json.Nodes.JsonValue]::Create($Tokens[0]) }
    $arr = [System.Text.Json.Nodes.JsonArray]::new()
    foreach ($t in $Tokens) { [void]$arr.Add([System.Text.Json.Nodes.JsonValue]::Create($t)) }
    return $arr
}

function Get-ArgumentTokens {
    param($Value, [string[]]$Base)
    $tokens = [System.Collections.Generic.List[string]]::new()
    if ($Value -is [System.Text.Json.Nodes.JsonValue]) {
        foreach ($t in (Split-FragmentTokens (Get-StringNodeValue $Value))) { $tokens.Add($t) }
        return @($tokens.ToArray())
    }
    if ($Value -is [System.Text.Json.Nodes.JsonArray]) {
        foreach ($item in $Value) {
            if ($item -is [System.Text.Json.Nodes.JsonValue]) {
                foreach ($t in (Split-FragmentTokens (Get-StringNodeValue $item))) { $tokens.Add($t) }
            }
        }
        return @($tokens.ToArray())
    }
    # 对象（中间格式）：按旧的非用户默认参数还原
    foreach ($b in $Base) { $tokens.Add($b) }
    if ($Value -is [System.Text.Json.Nodes.JsonObject]) {
        $scopeNode = $Value['scope']
        if ($null -ne $scopeNode -and (Get-StringNodeValue $scopeNode) -eq 'user') { $tokens.Add('/CurrentUser') }
        $appendNode = $Value['append']
        if ($null -ne $appendNode) {
            if ($appendNode -is [System.Text.Json.Nodes.JsonValue]) {
                foreach ($t in (Split-FragmentTokens (Get-StringNodeValue $appendNode))) { $tokens.Add($t) }
            }
            else {
                foreach ($item in $appendNode) {
                    if ($item -is [System.Text.Json.Nodes.JsonValue]) {
                        foreach ($t in (Split-FragmentTokens (Get-StringNodeValue $item))) { $tokens.Add($t) }
                    }
                }
            }
        }
    }
    return @($tokens.ToArray())
}

$options = [System.Text.Json.JsonSerializerOptions]::new()
$options.WriteIndented = $true
$options.Encoder = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping

# 防重复运行：已迁移到最终格式的清单包含 argument.scope = machine
foreach ($file in $files) {
    $node = [System.Text.Json.Nodes.JsonNode]::Parse([System.IO.File]::ReadAllText($file.FullName))
    $abyss = $node['abyss']
    if ($null -eq $abyss -or $abyss -isnot [System.Text.Json.Nodes.JsonObject]) { continue }
    $install = $abyss['install']
    if ($null -eq $install -or $install -isnot [System.Text.Json.Nodes.JsonObject]) { continue }
    $arg = $install['argument']
    if ($arg -is [System.Text.Json.Nodes.JsonObject] -and $null -ne $arg['scope'] -and (Get-StringNodeValue $arg['scope']) -eq 'machine') {
        throw "检测到已迁移到最终格式的清单（存在 argument.scope = machine）：$($file.Name)。本脚本仅用于旧格式一次性迁移，已中止。"
    }
}

$stats = @{
    installOmitted = 0; installMachine = 0; installMachineAppend = 0; installAppend = 0; installArray = 0
    uninstallOmitted = 0; uninstallAppend = 0; uninstallArray = 0
    droppedForce = 0; burnUpgrade = 0; changed = 0
}

foreach ($file in $files) {
    $node = [System.Text.Json.Nodes.JsonNode]::Parse([System.IO.File]::ReadAllText($file.FullName))
    $abyss = $node['abyss']
    if ($null -eq $abyss -or $abyss -isnot [System.Text.Json.Nodes.JsonObject]) { continue }
    $install = $abyss['install']
    $uninstall = $abyss['uninstall']
    if ($null -eq $install -or $install -isnot [System.Text.Json.Nodes.JsonObject]) { continue }
    $methodNode = $install['method']
    if ($null -eq $methodNode -or $methodNode -isnot [System.Text.Json.Nodes.JsonValue]) { continue }
    $method = (Get-StringNodeValue $methodNode).ToLowerInvariant()
    if ($method -notin @('app', 'inno', 'msi', 'burn')) { continue }
    $locationNode = $abyss['location']
    $hasLocation = $null -ne $locationNode -and $locationNode -is [System.Text.Json.Nodes.JsonValue] -and (Get-StringNodeValue $locationNode) -ne ''
    $normalize = Get-NormalizeToken -Method $method
    $changed = $false

    # ---- install ----
    if ($install.ContainsKey('argument')) {
        $value = $install['argument']
        $base = @(Get-LegacyDefaultTokens -Action 'install' -Method $method -HasLocation $hasLocation)
        $tokens = @(Get-ArgumentTokens -Value $value -Base $base)
        $target = if ($method -in @('app', 'inno')) { @($base) + @('/CurrentUser') } else { @($base) }
        $targetKey = ConvertTo-Key -Tokens $target -Normalize $normalize
        $tokenKey = ConvertTo-Key -Tokens $tokens -Normalize $normalize
        $newNode = $null
        $kind = 'array'
        if ($tokenKey -ceq $targetKey) { $kind = 'installOmitted' }
        elseif ($tokenKey -ceq (ConvertTo-Key -Tokens $base -Normalize $normalize)) {
            if ($method -in @('app', 'inno')) {
                $obj = [System.Text.Json.Nodes.JsonObject]::new()
                $obj['scope'] = [System.Text.Json.Nodes.JsonValue]::Create('machine')
                $newNode = $obj
                $kind = 'installMachine'
            }
            else { $kind = 'installOmitted' }
        }
        else {
            $diffTarget = Get-MultisetDiff -Tokens $tokens -Base $target -Normalize $normalize
            $diffBase = Get-MultisetDiff -Tokens $tokens -Base $base -Normalize $normalize
            $currentUserKey = & $normalize '/CurrentUser'
            if ($method -in @('app', 'inno') -and $diffBase.IsSuperset) {
                $rest = @()
                $seenUser = $false
                foreach ($t in $diffBase.Extras) {
                    if ((& $normalize $t) -ceq $currentUserKey -and !$seenUser) { $seenUser = $true; continue }
                    $rest += $t
                }
                if ($seenUser) {
                    if ($rest.Count -gt 0) {
                        $obj = [System.Text.Json.Nodes.JsonObject]::new()
                        $obj['append'] = New-AppendNode -Tokens $rest
                        $newNode = $obj
                        $kind = 'installAppend'
                    }
                }
                else {
                    $obj = [System.Text.Json.Nodes.JsonObject]::new()
                    $obj['scope'] = [System.Text.Json.Nodes.JsonValue]::Create('machine')
                    if ($rest.Count -gt 0) { $obj['append'] = New-AppendNode -Tokens $rest }
                    $newNode = $obj
                    $kind = if ($rest.Count -gt 0) { 'installMachineAppend' } else { 'installMachine' }
                }
            }
            elseif ($diffTarget.IsSuperset -and $diffTarget.Extras.Count -gt 0) {
                $obj = [System.Text.Json.Nodes.JsonObject]::new()
                $obj['append'] = New-AppendNode -Tokens $diffTarget.Extras
                $newNode = $obj
                $kind = 'installAppend'
            }
            else {
                $arr = [System.Text.Json.Nodes.JsonArray]::new()
                if ($value -is [System.Text.Json.Nodes.JsonArray]) {
                    foreach ($item in $value) { if ($item -is [System.Text.Json.Nodes.JsonValue]) { [void]$arr.Add([System.Text.Json.Nodes.JsonValue]::Create((Get-StringNodeValue $item))) } }
                }
                else {
                    foreach ($t in $tokens) { [void]$arr.Add([System.Text.Json.Nodes.JsonValue]::Create($t)) }
                }
                $newNode = $arr
                $kind = 'installArray'
            }
        }
        if ($kind -eq 'installOmitted') { [void]$install.Remove('argument') }
        else { $install['argument'] = $newNode }
        $stats[$kind]++
        $changed = $true
    }

    # ---- uninstall ----
    if ($null -ne $uninstall -and $uninstall -is [System.Text.Json.Nodes.JsonObject] -and $uninstall.ContainsKey('argument')) {
        $value = $uninstall['argument']
        $base = @(Get-LegacyDefaultTokens -Action 'uninstall' -Method $method -HasLocation $hasLocation)
        $tokens = @(Get-ArgumentTokens -Value $value -Base $base)
        if ($method -eq 'inno') {
            $filtered = @()
            foreach ($t in $tokens) {
                if ((& $normalize $t) -ceq '/force') { $stats.droppedForce++; continue }
                $filtered += $t
            }
            $tokens = $filtered
        }
        $burnUpgrade = $false
        if ($method -eq 'burn' -and $tokens.Count -eq 1 -and (& $normalize $tokens[0]) -ceq '/quiet') { $burnUpgrade = $true }
        $newNode = $null
        $kind = 'uninstallArray'
        if ($burnUpgrade -or (ConvertTo-Key -Tokens $tokens -Normalize $normalize) -ceq (ConvertTo-Key -Tokens $base -Normalize $normalize)) {
            $kind = 'uninstallOmitted'
        }
        else {
            $diff = Get-MultisetDiff -Tokens $tokens -Base $base -Normalize $normalize
            if ($diff.IsSuperset -and $diff.Extras.Count -gt 0) {
                $obj = [System.Text.Json.Nodes.JsonObject]::new()
                $obj['append'] = New-AppendNode -Tokens $diff.Extras
                $newNode = $obj
                $kind = 'uninstallAppend'
            }
            else {
                $arr = [System.Text.Json.Nodes.JsonArray]::new()
                if ($value -is [System.Text.Json.Nodes.JsonArray]) {
                    foreach ($item in $value) { if ($item -is [System.Text.Json.Nodes.JsonValue]) { [void]$arr.Add([System.Text.Json.Nodes.JsonValue]::Create((Get-StringNodeValue $item))) } }
                }
                else {
                    foreach ($t in $tokens) { [void]$arr.Add([System.Text.Json.Nodes.JsonValue]::Create($t)) }
                }
                $newNode = $arr
                $kind = 'uninstallArray'
            }
        }
        if ($kind -eq 'uninstallOmitted') { [void]$uninstall.Remove('argument') }
        else { $uninstall['argument'] = $newNode }
        if ($burnUpgrade) { $stats.burnUpgrade++ }
        $stats[$kind]++
        $changed = $true
    }

    # uninstall 因移除 argument 变空则整体移除
    if ($null -ne $uninstall -and $uninstall -is [System.Text.Json.Nodes.JsonObject] -and $uninstall.Count -eq 0) {
        [void]$abyss.Remove('uninstall')
        $changed = $true
    }

    if ($changed) {
        $stats.changed++
        if ($Apply) {
            $text = $node.ToJsonString($options).Replace("`r`n", "`n").TrimEnd("`n") + "`n"
            [System.IO.File]::WriteAllText($file.FullName, $text, [System.Text.UTF8Encoding]::new($false))
        }
    }
}

Write-Host ("install: omitted={0} machine={1} machine+append={2} append={3} array={4}" -f $stats.installOmitted, $stats.installMachine, $stats.installMachineAppend, $stats.installAppend, $stats.installArray)
Write-Host ("uninstall: omitted={0} append={1} array={2}" -f $stats.uninstallOmitted, $stats.uninstallAppend, $stats.uninstallArray)
Write-Host ("dropped /Force: {0}; burn upgraded: {1}; changed: {2}" -f $stats.droppedForce, $stats.burnUpgrade, $stats.changed)
if (!$Apply) { Write-Host 'DRY-RUN (use -Apply to write)' }
