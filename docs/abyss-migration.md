# Abyss layout migration

The native layout places portable application files in app/ inside each installed version. Layout-only migrations do not change version numbers. Ordinary Scoop updates apply a changed manifest when a new package version is installed. For a same-version migration, back up important data and reinstall the affected package.

## Before purging

Close all relevant programs, Python tools and Windows Sandbox. Scoop uninstall -p permanently removes persisted data; do not use it without a verified independent backup.

In Nushell, while both packages are still installed:

    let root = (scoop prefix uv-portable-cn | str trim | path dirname | path dirname | path dirname)
    let backup = ($env.USERPROFILE | path join $"margin-backup-(date now | format date '%Y%m%d-%H%M%S')")
    mkdir $backup
    for app in [uv-portable-cn tencent-sandbox] {
        robocopy ($root | path join persist $app) ($backup | path join $app) /E /SL /SJ /R:2 /W:1
        if $env.LAST_EXIT_CODE >= 8 { error make {msg: $"Backup failed: ($app)"} }
    }
    uv tool list | save ($backup | path join uv-tools.txt)
    uv python list --only-installed | save ($backup | path join uv-python.txt)
    let desktop = (scoop prefix tencent-sandbox | str trim | path join Desktop)
    if ($desktop | path exists) {
        robocopy $desktop ($backup | path join sandbox-desktop) /E /SL /SJ /R:2 /W:1
        if $env.LAST_EXIT_CODE >= 8 { error make {msg: 'Desktop backup failed'} }
    }

Inspect the backup, including junctions and symlinks. /SL and /SJ preserve links, not their targets. A backup pointing back into the old Scoop root is NOT independent; copy those targets separately. Back up any pre-existing %APPDATA%\uv, %LOCALAPPDATA%\uv and %USERPROFILE%\.local\bin that contain important or conflicting data. Keep all backups until verified.

After the migration PR is merged:

    scoop update
    scoop uninstall uv-portable-cn tencent-sandbox -p
    scoop install margin/uv-portable-cn margin/tencent-sandbox

Skip uninstall for packages already removed.

## Tencent Sandbox

The private persist/tencent-sandbox/App and Data destinations remain unchanged. The new app/App and app/Data link to those destinations. Desktop is now also persisted. The original WSB relative mappings are preserved.

With Sandbox closed, restore the private persist directories:

    let backup = 'C:\path\to\your\margin-backup'
    let root = (scoop prefix tencent-sandbox | str trim | path dirname | path dirname | path dirname)
    let target = ($root | path join persist tencent-sandbox)
    for folder in [App Data] {
        robocopy ($backup | path join tencent-sandbox $folder) ($target | path join $folder) /E /XJ /SL /R:2 /W:1
        if $env.LAST_EXIT_CODE >= 8 { error make {msg: $"Restore failed: ($folder)"} }
    }
    if (($backup | path join sandbox-desktop) | path exists) {
        robocopy ($backup | path join sandbox-desktop) ($target | path join Desktop) /E /XJ /SL /R:2 /W:1
        if $env.LAST_EXIT_CODE >= 8 { error make {msg: 'Desktop restore failed'} }
    }

Restore separately backed-up link targets as appropriate. Start Sandbox and verify mapped folders and applications.

## uv-portable-cn

The native shared-data layout uses AppData junctions. The China mirror remains unchanged.

| Old backup under uv-portable-cn/data | New logical path |
| --- | --- |
| python | %APPDATA%\uv\python |
| cache | %LOCALAPPDATA%\uv\cache |
| tool | %APPDATA%\uv\tools |
| bin | %USERPROFILE%\.local\bin |

The AppData paths link into persist/@abgox.abyss. Use those logical paths rather than assuming a non-redirected profile.

Do not blindly copy tool virtual environments or old executable launchers: they may embed absolute paths. Restore verified independent Python installations and cache files only into empty destinations, or reinstall the recorded Python versions.

After reinstalling and opening a fresh shell:

    let backup = 'C:\path\to\your\margin-backup'
    let source = ($backup | path join uv-portable-cn data)
    robocopy ($source | path join python) ($env.APPDATA | path join uv python) /E /XJ /SL /R:2 /W:1
    if $env.LAST_EXIT_CODE >= 8 { error make {msg: 'Python restore failed'} }
    robocopy ($source | path join cache) ($env.LOCALAPPDATA | path join uv cache) /E /XJ /SL /R:2 /W:1
    if $env.LAST_EXIT_CODE >= 8 { error make {msg: 'Cache restore failed'} }
    uv python list --only-installed
    uv tool list

Reinstall each tool with its original version, extras, source and options recorded in uv-tools.txt and the backed-up data/tool/<tool>/uv-receipt.toml (when available). Recreate invalid managed Python installations and project virtual environments. Do not overwrite existing tools or launchers without inspecting conflicts.

If updated without purging, the old private uv data remains under persist/uv-portable-cn/data, but the new environment points to shared AppData. Restore from that directory or an independent backup; retain the old directory until verification.
