# Margin installation helpers

Adapted from the MIT-licensed [abyss util library](https://github.com/prettycation/abyss/tree/main/util). The original copyright and license are in [LICENSE](LICENSE).

These are opt-in Windows PowerShell 5.1 / PowerShell 7 helpers, not a replacement for Scoop internals. Importing them does not install anything, modify Scoop configuration, or override its commands. Use explicit arguments and standard manifest hooks; existing manifests do not automatically use these helpers.

## API v1

- Core: M-Get-AbsolutePath, M-Test-PathPrefix, M-Test-Admin, M-Require-Admin.
- File: M-Ensure-Directory, M-New-File, M-Get-LinkTarget, M-Test-LinkPointsTo, M-New-PersistLink, M-Remove-PersistLink.
- Installer: M-Invoke-InstallerProcess, M-Invoke-UninstallerProcess, M-Install-Msi, M-Uninstall-Msi.
- System: M-Stop-AppProcess (supports -WhatIf).

### Example manifest hook

For a directory outside the install tree that should link to Scoop's persist directory:

```json
"post_install": [
    ". $bucketsdir\\margin\\util\\version\\1.ps1",
    "M-New-PersistLink -Path \"$env:APPDATA\\Example\" -Target \"$persist_dir\\data\""
],
"pre_uninstall": [
    ". $bucketsdir\\margin\\util\\version\\1.ps1",
    "M-Remove-PersistLink -Path \"$env:APPDATA\\Example\" -Target \"$persist_dir\\data\""
]
```

The example assumes the bucket is registered as margin. Import the versioned entrypoint to keep the API stable. A file link requires Windows symlink permission (elevation or suitable Developer Mode support). Directory junctions do not require elevation on normal NTFS locations. Existing real data or a link to a different target is never automatically replaced; migrate it explicitly after backing it up. Uninstall removes only the verified link, not persisted data.

For installer arguments, supply correctly quoted Windows command-line tokens; do not include secrets. Installer exit codes 0, 1641 and 3010 are accepted by default. Uninstall also accepts 1605. Use explicit MSI product codes, not fuzzy registry matches. Package-specific installers, shortcuts, registry keys, services and external paths remain the manifest author's responsibility.

No abyss-specific manifest fields, automatic lifecycle interception, or runtime patching of Scoop are enabled.
