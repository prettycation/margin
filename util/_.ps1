$__abgox_abyss_util_state_path = "$dir\@abgox.abyss.json"
$__abgox_abyss_util_version = $null

if ($HookType -eq 'pre_uninstall') {
    if (![System.IO.File]::Exists($__abgox_abyss_util_state_path) -and [System.IO.File]::Exists("$dir\abgox-abyss.json")) {
        $__abgox_abyss_util_state_path = "$dir\abgox-abyss.json"
    }
    if ([System.IO.File]::Exists($__abgox_abyss_util_state_path)) {
        try {
            $__abgox_abyss_util_version = (Get-Content -LiteralPath $__abgox_abyss_util_state_path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop).version
        }
        catch { }
    }
    # pre_uninstall and post_uninstall run in separate hook scopes, and $dir is
    # removed before post_uninstall, so pass the util version through process env.
    [Environment]::SetEnvironmentVariable('__abgox_abyss_util_version', [string]$__abgox_abyss_util_version, 'Process')
}
elseif ($HookType -eq 'post_uninstall') {
    $__abgox_abyss_util_version = [Environment]::GetEnvironmentVariable('__abgox_abyss_util_version', 'Process')
    Remove-Item Env:\__abgox_abyss_util_version -ErrorAction SilentlyContinue
}
elseif ([System.IO.File]::Exists($__abgox_abyss_util_state_path)) {
    try {
        $__abgox_abyss_util_version = (Get-Content -LiteralPath $__abgox_abyss_util_state_path -Raw -Encoding UTF8 | ConvertFrom-Json -ErrorAction Stop).version
    }
    catch { }
}

if ("$__abgox_abyss_util_version" -notmatch '^\d+$') {
    $__abgox_abyss_util_version = 2
}

. "$PSScriptRoot\version\$__abgox_abyss_util_version\load.ps1"
