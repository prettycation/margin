function Get-AbyssStopProcessSpec {
    param(
        $Value,
        [object[]]$KnownFolders
    )
    # 省略 = 默认开启（自动检测）；false = 显式关闭；字符串 / 数组 = 在自动检测之上追加
    $spec = @{
        Enabled = $true
        Paths   = @()
        Names   = @()
    }
    if ($null -eq $Value) { return $spec }
    if ($Value -is [bool]) {
        if (!$Value) { $spec.Enabled = $false }
        return $spec
    }

    foreach ($item in (Get-AbyssStringArray -Value $Value)) {
        if ([string]::IsNullOrWhiteSpace($item)) { continue }
        $expanded = Expand-AbyssSpecialPath -Path $item -KnownFolders $KnownFolders
        if ([System.IO.Path]::IsPathRooted($expanded)) {
            $spec.Paths += $expanded
        }
        else {
            $spec.Names += $item
        }
    }
    return $spec
}

function Get-AbyssStopProcessPaths {
    param(
        $Manifest,
        [string]$Dir,
        [string]$StatePath,
        [object[]]$KnownFolders,
        [string[]]$ExtraPaths
    )
    $paths = @()
    $location = Get-AbyssField -Manifest $Manifest -Path 'abyss.location'
    if ($location) {
        $paths += (Expand-AbyssSpecialPath -Path ([string]$location) -KnownFolders $KnownFolders)
    }
    else {
        $paths += $Dir
        $parentCurrent = "$([System.IO.Path]::GetDirectoryName($Dir))\current"
        $paths += $parentCurrent
    }
    if ($StatePath) {
        $state = Read-AbyssState -Path $StatePath
        if ($null -ne $state) {
            if ($state.ContainsKey('location') -and $state['location']) {
                $paths += [string]$state['location']
            }
            if ($state.ContainsKey('env') -and $state['env'] -is [System.Collections.IDictionary] -and $state['env'].ContainsKey('paths')) {
                $protected = @(Get-AbyssDefaultPathProtectionEntries)
                foreach ($p in @($state['env']['paths'])) {
                    if ($p -and $p -notin $protected) { $paths += [string]$p }
                }
            }
        }
    }
    foreach ($extra in @($ExtraPaths)) {
        if ($extra) { $paths += $extra }
    }
    return @($paths | Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\', '/') } | Sort-Object -Unique)
}

function Stop-AbyssProcess {
    param(
        $Manifest,
        [string]$Dir,
        [string]$StatePath,
        [bool]$Global,
        [object[]]$KnownFolders,
        [string]$UninstallActionLevel = '123',
        [int]$TimeoutMs = 5000,
        [string]$Cmd = 'uninstall'
    )
    if (!$Cmd) { $Cmd = 'uninstall' }
    # manual 表示用户自己手动卸载：scoop uninstall 时不自动停止进程（update 仍会自动停止）
    $manual = Get-AbyssField -Manifest $Manifest -Path 'abyss.uninstall.manual'
    if ($Cmd -eq 'uninstall' -and $null -ne $manual -and $manual -ne $false) { return }

    $raw = Get-AbyssField -Manifest $Manifest -Path 'abyss.uninstall.stop_process'
    $spec = Get-AbyssStopProcessSpec -Value $raw -KnownFolders $KnownFolders
    if (!$spec.Enabled) { return }

    if ($UninstallActionLevel -and !([string]$UninstallActionLevel).Contains('1')) { return }
    $method = Get-AbyssInstallMethod -Manifest $Manifest
    if ($method -eq 'font') { return }
    if ($method -eq 'msix' -and @($spec.Paths).Count -eq 0 -and @($spec.Names).Count -eq 0) { return }

    $paths = @(Get-AbyssStopProcessPaths -Manifest $Manifest -Dir $Dir -StatePath $StatePath -KnownFolders $KnownFolders -ExtraPaths $spec.Paths)
    $names = @($spec.Names | ForEach-Object { $_ -replace '\.exe$', '' })

    $getMatched = {
        $matched = @()
        foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue)) {
            $procPath = $null
            try { $procPath = $proc.Path } catch { $procPath = $null }
            if ($procPath) {
                foreach ($dirPath in $paths) {
                    $prefix = $dirPath.TrimEnd('\', '/')
                    if ([string]::Equals($procPath, $prefix, [System.StringComparison]::OrdinalIgnoreCase) -or
                        $procPath.StartsWith($prefix + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
                        $matched += $proc
                        break
                    }
                }
            }
        }
        foreach ($name in $names) {
            foreach ($proc in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
                $matched += $proc
            }
        }
        return @($matched | Sort-Object Id -Unique)
    }

    $matched = @(& $getMatched)
    $elapsed = 0
    $interval = 100
    # 优雅关闭优先：对带主窗口的进程请求关闭并等待，再强制结束剩余进程
    $gracefulCount = 0
    foreach ($proc in $matched) {
        try {
            if ($proc.MainWindowHandle -ne 0 -and $proc.CloseMainWindow()) {
                Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'process.closing' -Arguments @{ name = $proc.Name; pid = $proc.Id })
                $gracefulCount++
            }
        }
        catch { }
    }
    if ($gracefulCount -gt 0) {
        $gracefulMs = [Math]::Min(2000, $TimeoutMs)
        while ($elapsed -lt $gracefulMs) {
            $remaining = @(& $getMatched)
            if ($remaining.Count -eq 0) { return }
            Start-Sleep -Milliseconds $interval
            $elapsed += $interval
        }
    }

    $remaining = @(& $getMatched)
    foreach ($proc in $remaining) {
        try {
            Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'process.stopping' -Arguments @{ name = $proc.Name; pid = $proc.Id })
            Stop-Process -Id $proc.Id -Force -ErrorAction Stop
        }
        catch { }
    }

    while ($elapsed -lt $TimeoutMs) {
        $remaining = @(& $getMatched)
        if ($remaining.Count -eq 0) { return }
        Start-Sleep -Milliseconds $interval
        $elapsed += $interval
    }

    $remaining = @(& $getMatched)
    if ($remaining.Count -gt 0) {
        throw (Get-AbyssMessage -Name 'process.stillRunning' -Arguments @{ names = ($remaining.Name -join ', ') })
    }
}

function Get-AbyssDeclaredServiceNames {
    param($Manifest)
    $value = Get-AbyssField -Manifest $Manifest -Path 'abyss.service'
    $names = @()
    if (!$value) { return @() }
    foreach ($item in @($value)) {
        if ($null -eq $item) { continue }
        $name = [string]$item
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        $names += $name
    }
    return @($names | Select-Object -Unique)
}

function Stop-AbyssService {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $null }
    $service = Get-Service -Name $Name -ErrorAction SilentlyContinue
    if (!$service) { return $null }
    if ($service.Status -ne 'Stopped') {
        Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'service.stopping' -Arguments @{ name = $service.Name })
        try {
            $null = $service | Stop-Service -ErrorAction Stop -Force
        }
        catch {
            throw (Get-AbyssMessage -Name 'service.stopFailed' -Arguments @{ name = $service.Name; error = $_.Exception.Message })
        }
    }
    return $service
}

function Remove-AbyssService {
    param([string]$Name)
    $service = Stop-AbyssService -Name $Name
    if (!$service) { return }
    Microsoft.PowerShell.Utility\Write-Host (Get-AbyssMessage -Name 'service.removing' -Arguments @{ name = $service.Name })
    try {
        if (Get-Command Remove-Service -ErrorAction SilentlyContinue) {
            $null = $service | Remove-Service -ErrorAction Stop
        }
        else {
            $null = & sc.exe delete $service.Name 2>&1
            if ($LASTEXITCODE -ne 0) {
                throw (Get-AbyssMessage -Name 'service.scDeleteFailed' -Arguments @{ code = $LASTEXITCODE })
            }
        }
    }
    catch {
        throw (Get-AbyssMessage -Name 'service.removeFailed' -Arguments @{ name = $service.Name; error = $_.Exception.Message })
    }
}
