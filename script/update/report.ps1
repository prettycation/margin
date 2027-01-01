function ConvertTo-CheckverMarkdownCell {
    param([AllowNull()]$Value)
    if ($null -eq $Value) { return '' }
    return ([string]$Value).
        Replace("`r`n", "`n").
        Replace("`r", "`n").
        Replace('<', '&lt;').
        Replace('>', '&gt;').
        Replace('|', '\|').
        Replace("`n", '<br>').
        Trim()
}

function ConvertTo-CheckverReadableErrorMessage {
    param([AllowNull()][string]$Message)
    if ($null -eq $Message) { return '' }
    $text = [string]$Message
    $wrapperPatterns = @(
        '^Exception calling "GetResult"[^:]*:\s*"(?<inner>.*)"\s*$',
        '^Exception calling "GetResult"[^:]*:\s*(?<inner>.*)$',
        '^调用“GetResult”[^：]*：\s*“(?<inner>.*)”\s*$',
        '^调用“GetResult”[^：]*：\s*(?<inner>.*)$'
    )
    foreach ($pattern in $wrapperPatterns) {
        $match = [regex]::Match($text, $pattern, [System.Text.RegularExpressions.RegexOptions]::Singleline)
        if ($match.Success) {
            $inner = $match.Groups['inner'].Value.Trim()
            if ($inner.Length -gt 0) { $text = $inner }
            break
        }
    }
    $text = [regex]::Replace($text, '\s+', ' ').Trim()
    $htmlPattern = 'Response:\s*(?:&lt;|<)(?:!DOCTYPE\b|html\b).*$'
    if ([regex]::IsMatch($text, $htmlPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
        $text = [regex]::Replace($text, $htmlPattern, 'Response: [HTML 响应已省略]', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    return $text
}

function Get-CheckverErrorClassification {
    param([AllowNull()][string]$Message, [string]$Stage = '')

    $text = ConvertTo-CheckverReadableErrorMessage -Message $Message
    $isCheckver = $Stage -ieq 'checkver'
    $statusMatch = [regex]::Match($text, 'HTTP request failed \((\d{3})\)')
    $statusCode = if ($statusMatch.Success) { [int]$statusMatch.Groups[1].Value } else { 0 }
    $isAllArchitectureError = $text -match '^All architectures are unavailable'
    $hasArchitectureDetails = $text -match 'Details:'

    $priority = 'P4'
    $category = '未知错误'

    if ($isAllArchitectureError -and -not $hasArchitectureDetails) {
        $priority = 'P4'
        $category = '旧版通用错误'
    }
    elseif ($text -match '(?i)rate limit|too many requests' -or $statusCode -eq 429) {
        $priority = 'P3'
        $category = '触发限流'
    }
    elseif ($statusCode -in @(401, 403, 407)) {
        $priority = 'P3'
        $category = '访问受限'
    }
    elseif ($statusCode -ge 500) {
        $priority = 'P3'
        $category = '上游服务异常'
    }
    elseif ($statusCode -in @(408, 425) -or $text -match '(?i)request timed out|timed out after|operation timed out|\btimeout\b|task was canceled') {
        $priority = 'P3'
        $category = '网络超时'
    }
    elseif ($text -match '(?i)SSL|TLS|remote certificate') {
        $priority = 'P3'
        $category = 'TLS/SSL 连接失败'
    }
    elseif ($text -match '(?i)No such host|Name or service not known|Connection refused|Connection reset|network is unreachable|error occurred while sending the request') {
        $priority = 'P3'
        $category = '网络连接失败'
    }
    elseif ($statusCode -in @(404, 410)) {
        if ($isCheckver) {
            $priority = 'P2'
            if ($text -match 'api\.github\.com/repos/.+/contents/manifests') {
                $category = 'WinGet 清单不存在'
            }
            elseif ($text -match 'api\.github\.com/repos/.+/releases') {
                $category = 'GitHub 来源不存在'
            }
            else {
                $category = '上游来源不存在'
            }
        }
        else {
            $priority = 'P1'
            $category = '资源 URL 不可用'
        }
    }
    elseif ($text -match "missing asset '|missing winget resource") {
        $priority = 'P1'
        $category = '资源选择器未匹配'
    }
    elseif ($text -match 'Asset is unavailable \((404|410)\)') {
        $priority = 'P1'
        $category = '资源 URL 不可用'
    }
    elseif ($text -match '(?i)looks like an HTML error page|not a valid .+ archive|Downloaded file is empty') {
        $priority = 'P2'
        $category = '下载内容异常'
    }
    elseif ($text -match '(?i)Could not extract a version from the installer file') {
        $priority = 'P2'
        $category = if ($text -match 'HTTP request failed \(404\)') { '安装器地址不可用' } else { '安装器版本提取失败' }
    }
    elseif ($text -match '(?i)No version candidate was selected|extract did not produce any version candidate|matched multiple assets|Template rendering failed|Variable .+ (?:failed|requires|must)|Unsupported (?:checkver|autoupdate|source|select)|contains a reserved field|is required|must be |cannot be used|rendered URL/hash is still a placeholder|autoupdate\.') {
        $priority = 'P1'
        $category = '配置/模板/提取错误'
    }
    elseif ($text -match '(?i)HTTP request failed for ') {
        $priority = 'P3'
        $category = '网络请求失败'
    }
    elseif ($isAllArchitectureError) {
        $priority = 'P1'
        $category = '更新资源不可用'
    }

    $summary = $text
    if ($isAllArchitectureError -and $hasArchitectureDetails) {
        $summary = [regex]::Replace($summary, '^All architectures are unavailable for the new version; manifest was not updated\. Details:\s*', '')
    }

    return [pscustomobject]@{
        Priority = $priority
        Category = $category
        Summary  = $summary
    }
}

function Write-CheckverReport {
    param(
        [Parameter(Mandatory = $true)][string]$LogDir,
        [Parameter(Mandatory = $true)][DateTimeOffset]$StartedAt,
        [Parameter(Mandatory = $true)][TimeSpan]$Duration,
        [System.Collections.IDictionary]$Options = @{},
        [int]$Scanned = 0,
        [int]$Checked = 0,
        [int]$Updated = 0,
        [int]$Added = 0,
        [int]$Committed = 0,
        [int]$PendingRestored = 0,
        [int]$UpdateAvailable = 0,
        [int]$UpToDate = 0,
        [int]$Skipped = 0,
        [array]$Changes = @(),
        [array]$Errors = @(),
        [array]$Warnings = @(),
        [string]$StartingRevision = '',
        [string]$EndingRevision = '',
        [double]$RetentionHours = 24
    )

    $changeItems = @($Changes | Where-Object { $null -ne $_ })
    $errorItems = @($Errors | Where-Object { $null -ne $_ })
    $warningItems = @($Warnings | Where-Object { $null -ne $_ })
    $errorCount = $errorItems.Count
    $warningCount = $warningItems.Count

    $priorityDefinitions = @(
        [pscustomobject]@{ Id = 'P1'; Label = '立即修复'; Description = '清单配置或资源定位明确失败，修复 checkver / autoupdate 后可恢复自动更新。' }
        [pscustomobject]@{ Id = 'P2'; Label = '先确认上游'; Description = '上游来源或下载内容异常，先确认是否迁移、改名或废弃；不要机械沿用旧来源。' }
        [pscustomobject]@{ Id = 'P3'; Label = '暂不修复'; Description = '网络、超时、限流或上游临时限制，通常无需修改清单，等待后续运行重试。' }
        [pscustomobject]@{ Id = 'P4'; Label = '待复现'; Description = '信息不足或未知错误，先查看完整错误并在后续运行确认，不要仅凭通用错误修改清单。' }
    )

    $classifiedErrors = @($errorItems | ForEach-Object {
        $classification = Get-CheckverErrorClassification -Message ([string]$_.Message) -Stage ([string]$_.Stage)
        [pscustomobject]@{
            App      = [string]$_.App
            Stage    = [string]$_.Stage
            Version  = [string]$_.Version
            Message  = [string]$_.Message
            Priority = $classification.Priority
            Category = $classification.Category
            Summary  = $classification.Summary
        }
    })

    $status = if ($errorCount -gt 0 -and $warningCount -gt 0) {
        "完成，$errorCount 个错误，$warningCount 个警告"
    }
    elseif ($errorCount -gt 0) {
        "完成，$errorCount 个错误"
    }
    elseif ($warningCount -gt 0) {
        "完成，$warningCount 个警告"
    }
    else {
        '完成'
    }

    $startedText = $StartedAt.ToString('yyyy-MM-dd HH:mm:ss zzz', [System.Globalization.CultureInfo]::InvariantCulture)
    $durationHours = [int][Math]::Floor($Duration.TotalHours)
    $durationText = '{0:00}:{1:00}:{2:00}' -f $durationHours, $Duration.Minutes, $Duration.Seconds
    $revisionText = if ($StartingRevision -or $EndingRevision) {
        "$(if ($StartingRevision) { $StartingRevision } else { '?' }) → $(if ($EndingRevision) { $EndingRevision } else { '?' })"
    }
    else {
        '-'
    }

    [void][System.IO.Directory]::CreateDirectory($LogDir)
    $stamp = $StartedAt.ToString('yyyy-MM-dd_HH-mm-ss', [System.Globalization.CultureInfo]::InvariantCulture)
    $baseName = "checkver-$stamp"
    $reportName = "$baseName.md"
    $suffix = 1
    while ([System.IO.File]::Exists([System.IO.Path]::Combine($LogDir, $reportName))) {
        $reportName = "$baseName-$suffix.md"
        $suffix++
    }

    $sb = [System.Text.StringBuilder]::new()
    [void]$sb.Append("# abyss checkver 运行报告`n`n")
    [void]$sb.Append("| 项目 | 内容 |`n")
    [void]$sb.Append("| --- | --- |`n")
    [void]$sb.Append("| 开始时间 | $(ConvertTo-CheckverMarkdownCell $startedText) |`n")
    [void]$sb.Append("| 耗时 | $durationText |`n")
    [void]$sb.Append("| 状态 | $(ConvertTo-CheckverMarkdownCell $status) |`n")
    [void]$sb.Append("| 提交 | $(ConvertTo-CheckverMarkdownCell $revisionText) |`n")
    if ($null -ne $Options) {
        foreach ($key in $Options.Keys) {
            [void]$sb.Append("| $(ConvertTo-CheckverMarkdownCell $key) | $(ConvertTo-CheckverMarkdownCell $Options[$key]) |`n")
        }
    }

    [void]$sb.Append("`n## 统计`n`n")
    [void]$sb.Append("| 指标 | 数量 |`n")
    [void]$sb.Append("| --- | ---: |`n")
    [void]$sb.Append("| 扫描清单 | $Scanned |`n")
    [void]$sb.Append("| 执行检查 | $Checked |`n")
    [void]$sb.Append("| 更新 | $Updated |`n")
    [void]$sb.Append("| 新增 | $Added |`n")
    [void]$sb.Append("| 仅提交（版本未变） | $Committed |`n")
    [void]$sb.Append("| pending 架构恢复 | $PendingRestored |`n")
    [void]$sb.Append("| 有可用更新（未应用） | $UpdateAvailable |`n")
    [void]$sb.Append("| 保持最新 | $UpToDate |`n")
    [void]$sb.Append("| 跳过 | $Skipped |`n")
    [void]$sb.Append("| 警告 | $warningCount |`n")
    [void]$sb.Append("| 错误 | $errorCount |`n")

    [void]$sb.Append("`n## 错误分级`n`n")
    if ($errorCount -eq 0) {
        [void]$sb.Append("_没有错误。_`n")
    }
    else {
        [void]$sb.Append("> 建议先处理 P1；P2 先确认上游是否迁移或废弃；P3 通常无需修改清单；P4 等下一次运行再确认。`n`n")
        [void]$sb.Append("| 级别 | 建议 | 含义 | 数量 |`n")
        [void]$sb.Append("| --- | --- | --- | ---: |`n")
        foreach ($definition in $priorityDefinitions) {
            $count = @($classifiedErrors | Where-Object { $_.Priority -eq $definition.Id }).Count
            [void]$sb.Append("| $($definition.Id) | $($definition.Label) | $(ConvertTo-CheckverMarkdownCell $definition.Description) | $count |`n")
        }

        foreach ($definition in $priorityDefinitions) {
            $sectionItems = @($classifiedErrors | Where-Object { $_.Priority -eq $definition.Id } | Sort-Object Category, App, Stage)
            [void]$sb.Append("`n### $($definition.Id) $($definition.Label)（$($sectionItems.Count)）`n`n")
            [void]$sb.Append("$($definition.Description)`n`n")
            if ($sectionItems.Count -eq 0) {
                [void]$sb.Append("_无。_`n")
                continue
            }
            [void]$sb.Append("| 应用 | 阶段 | 当前版本 | 问题类型 | 关键信息 |`n")
            [void]$sb.Append("| --- | --- | --- | --- | --- |`n")
            foreach ($item in $sectionItems) {
                [void]$sb.Append("| $(ConvertTo-CheckverMarkdownCell $item.App) | $(ConvertTo-CheckverMarkdownCell $item.Stage) | $(ConvertTo-CheckverMarkdownCell $item.Version) | $(ConvertTo-CheckverMarkdownCell $item.Category) | $(ConvertTo-CheckverMarkdownCell $item.Summary) |`n")
            }
        }
    }

    [void]$sb.Append("`n## 变更`n`n")
    if ($changeItems.Count -eq 0) {
        [void]$sb.Append("_本次运行没有清单变更。_`n")
    }
    else {
        [void]$sb.Append("| 应用 | 动作 | 旧版本 | 新版本 | 备注 |`n")
        [void]$sb.Append("| --- | --- | --- | --- | --- |`n")
        foreach ($item in @($changeItems | Sort-Object App, Action)) {
            $actionText = switch ([string]$item.Action) {
                'added' { '新增' }
                'updated' { '更新' }
                'pending-restored' { 'pending 恢复' }
                'committed' { '仅提交' }
                default { [string]$item.Action }
            }
            [void]$sb.Append("| $(ConvertTo-CheckverMarkdownCell $item.App) | $(ConvertTo-CheckverMarkdownCell $actionText) | $(ConvertTo-CheckverMarkdownCell $item.OldVersion) | $(ConvertTo-CheckverMarkdownCell $item.NewVersion) | $(ConvertTo-CheckverMarkdownCell $item.Notes) |`n")
        }
    }

    [void]$sb.Append("`n## 警告`n`n")
    if ($warningCount -eq 0) {
        [void]$sb.Append("_没有警告。_`n")
    }
    else {
        [void]$sb.Append("| 应用 | 阶段 | 警告 |`n")
        [void]$sb.Append("| --- | --- | --- |`n")
        foreach ($item in @($warningItems | Sort-Object App, Stage)) {
            [void]$sb.Append("| $(ConvertTo-CheckverMarkdownCell $item.App) | $(ConvertTo-CheckverMarkdownCell $item.Stage) | $(ConvertTo-CheckverMarkdownCell $item.Message) |`n")
        }
    }

    if ($errorCount -gt 0) {
        [void]$sb.Append("`n<details>`n<summary>完整错误信息（$errorCount）</summary>`n`n")
        [void]$sb.Append("| 应用 | 阶段 | 清单版本 | 完整错误 |`n")
        [void]$sb.Append("| --- | --- | --- | --- |`n")
        foreach ($item in @($classifiedErrors | Sort-Object App, Stage)) {
            [void]$sb.Append("| $(ConvertTo-CheckverMarkdownCell $item.App) | $(ConvertTo-CheckverMarkdownCell $item.Stage) | $(ConvertTo-CheckverMarkdownCell $item.Version) | $(ConvertTo-CheckverMarkdownCell $item.Message) |`n")
        }
        [void]$sb.Append("`n</details>`n")
    }

    $markdown = $sb.ToString()
    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $reportPath = [System.IO.Path]::Combine($LogDir, $reportName)
    [System.IO.File]::WriteAllText($reportPath, $markdown, $utf8)
    [System.IO.File]::WriteAllText([System.IO.Path]::Combine($LogDir, 'latest.md'), $markdown, $utf8)

    if ($RetentionHours -gt 0) {
        $cutoff = [DateTime]::UtcNow.AddHours(-$RetentionHours)
        foreach ($existingPath in [System.IO.Directory]::EnumerateFiles($LogDir, 'checkver-*.md')) {
            try {
                if ([System.IO.File]::GetLastWriteTimeUtc($existingPath) -lt $cutoff) {
                    [System.IO.File]::Delete($existingPath)
                }
            }
            catch { }
        }
    }

    $indexPath = [System.IO.Path]::Combine($LogDir, 'index.md')
    $indexHeader = @(
        '# abyss checkver 运行记录'
        ''
        '| 时间 | 状态 | 扫描 | 更新 | 新增 | pending 恢复 | 警告 | 错误 | 报告 |'
        '| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |'
    )
    $indexLines = [System.Collections.Generic.List[string]]::new()
    if ([System.IO.File]::Exists($indexPath)) {
        foreach ($line in [System.IO.File]::ReadAllLines($indexPath, $utf8)) {
            $linkMatch = [regex]::Match($line, '\[[^\]]+\]\(([^)]+)\)')
            if ($linkMatch.Success) {
                $linkedPath = [System.IO.Path]::Combine($LogDir, $linkMatch.Groups[1].Value)
                if (![System.IO.File]::Exists($linkedPath)) { continue }
            }
            $indexLines.Add($line)
        }
    }
    if ($indexLines.Count -eq 0) {
        foreach ($line in $indexHeader) { $indexLines.Add($line) }
    }
    $indexRow = "| $(ConvertTo-CheckverMarkdownCell $startedText) | $(ConvertTo-CheckverMarkdownCell $status) | $Scanned | $Updated | $Added | $PendingRestored | $warningCount | $errorCount | [$reportName]($reportName) |"
    $indexLines.Add($indexRow)
    [System.IO.File]::WriteAllText($indexPath, (($indexLines -join "`n").TrimEnd("`n") + "`n"), $utf8)

    return $reportPath
}
