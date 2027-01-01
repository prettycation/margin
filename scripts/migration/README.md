# Restore legacy link metadata

Use this when an existing Margin or Abyss installation has working v1 links and
a consumer needs the unified link records. Close the affected app and run the
following from the Margin checkout in PowerShell.

```powershell
& .\bin\scoop-restore.ps1 ecstra.win-kitty --align-v1 --dry-run
& .\bin\scoop-restore.ps1 ecstra.win-kitty --align-v1
```

Use the second command only after reviewing the first. Multiple app names are
accepted. Omitting names or passing `'*'` selects all installations in the chosen
Scoop root. Use `--global` separately for global apps. An error returns exit
code 1 and leaves unrelated apps eligible for processing.

The command checks the installed manifest, version marker, link snapshots,
live links and persisted targets. It can add two missing records.

- `persist/@abgox.abyss.targets/<app>.json` indexes links already under the
  shared `persist/@abgox.abyss` root. Existing private and legacy data stay in
  their original locations.
- `apps/<app>/<version>/@abgox.abyss.json` exposes validated links as
  `links.directories` and `links.files`. Its version remains **1** to keep the
  legacy uninstall hooks until Scoop installs a v2 manifest.

An interrupted run can be repeated. Existing files are never replaced.
Conflicting links or records, undeclared paths, missing targets, and
incomplete snapshots require review. For missing links, preview ordinary
restore first by omitting `--align-v1`. Ordinary restore can also restore missing
shared variables and PATH entries. The metadata command never creates links,
changes variables, moves data or executes install hooks.

Run `pwsh -NoProfile -File scripts/migration/test-restore.ps1` on Windows for
the offline regression tests. The worker uses throwaway junctions, a synthetic
profile and in-memory environment helpers.
