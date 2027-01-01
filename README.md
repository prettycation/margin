# margin

[![CI](https://github.com/prettycation/margin/actions/workflows/ci.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/ci.yml)
[![Test](https://github.com/prettycation/margin/actions/workflows/test.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/test.yml)
[![Check Manifest](https://github.com/prettycation/margin/actions/workflows/check-manifest.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/check-manifest.yml)
[![Checkver](https://github.com/prettycation/margin/actions/workflows/checkver.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/checkver.yml)

A personal [Scoop](https://scoop.sh) bucket that uses the conventions and runtime of [Abyss](https://gitlab.com/abgox/abyss) with official Scoop. No custom Scoop fork is required.

## Installation

```powershell
scoop bucket add margin https://github.com/prettycation/margin
scoop install margin/astral-sh.uv.Portable-CN
```

Browse the [application manifests](bucket/) or the [generated manifest index](https://github.com/prettycation/margin/blob/index/manifests.json) for available package IDs.

## Package conventions

- Manifest IDs follow `Publisher.Product[.Variant]`, with files organized under `bucket/<first-letter>/<Publisher>/`.
- Native downloads target x64 or ARM64. Check the manifest's `architecture` before upgrading an existing 32-bit installation.
- Portable apps use the `app/` layout. Scoop's `persist` manages private application data. The Abyss v2 runtime uses `abyss.link` for additional paths and stores shared external data under `persist/@abgox.abyss`.
- Each manifest loads `util/_.ps1` in all four installation and uninstallation hooks. See the [runtime entry point](util/_.ps1) and [manifest schemas](schema/).
- Descriptions use `中文 | English`. Bilingual `notes` arrays mark each language with `<!-- abyss:zh -->` or `<!-- abyss:en -->`.
- Packages that require administrator rights declare `abyss.admin`. Optional system integrations may request elevation separately.

See the [contribution guide](CONTRIBUTING.md) for example manifests, local checks and what to include in a pull request.

## Repository layout

| Path | Purpose |
| --- | --- |
| `bucket/` | Application manifests |
| `extra/` | Application-specific maintenance scripts and resources |
| `bin/` | Scoop helpers and the restore command |
| [`script/`](script/README.md) | Version checks, updates, validation, index generation and regression tests |
| `util/` | Versioned Abyss A-* runtime for official Scoop |
| [`design/`](design/README.md) | Upstream Abyss design notes in Chinese for manifest authors |
| `scripts/abyss/` | Upstream pin, bucket adaptation and compatibility patch |
| `scripts/migration/` | Validation and tests for existing link records |
| `schema/` | Schema source, translations and generated bilingual schemas |
| `.github/workflows/` | CI, automatic updates, and maintenance |
| [`index` branch](https://github.com/prettycation/margin/tree/index) | Generated `manifests.json` |

## Upgrading an existing installation

Update the bucket normally with `scoop update`. Keep your existing Scoop root and back up important app data before upgrading packages. The bucket update leaves installed manifests, links and settings alone. On a subsequent app upgrade Scoop runs the installed v1 uninstall hooks, then installs the new v2 manifest. Apps with no new release can stay on v1. Both generations share the same storage paths.

The x86 downloads for `astral-sh.uv.Portable-CN`, `EmmyLuaLs.emmylua-ls`, `qjfoidnh.BaiduPCS-Go`, `rime.librime.MSVC` and `vi.websocat` have been removed. HMCL, UUYC, FreeTex and CapsLayer now declare their existing downloads under `64bit`. Existing copies keep running. Check architecture compatibility before reinstalling or updating, especially if you explicitly selected 32-bit or rely on an ARM fallback.

The retired `capslayer` package no longer blocks `prettycation.CapsLayer`. If you still have the old package, check for a duplicate `capslayer` command or Start menu shortcut before installing the new one.

If you still have a v1 `srbbj.SharpInput` installation, exit the app and open `shell:startup` before upgrading or uninstalling it. If `SharpInput (Scoop).lnk` points to that installation's `current\app\速录宝.exe`, move the shortcut out of Startup. The installed v1 hook calls a retired helper when the shortcut exists. If the shortcut belongs to another installation, leave it in place and resolve the name conflict first. A v2 install recreates its own shortcut.

If a tool such as chezmoi needs the unified link record now, close the affected app and preview the optional [metadata migration](scripts/migration/README.md) from this bucket's root.

```powershell
& .\bin\scoop-restore.ps1 ecstra.win-kitty --align-v1 --dry-run
```

If the preview lists only the expected files and reports zero issues, repeat without `--dry-run`. This adds missing metadata for verified links, including `@abgox.abyss.json` with `version: 1`. The installed hooks keep their original version. Review missing links and conflicting paths before proceeding. Use [ordinary restore](#restore-after-reinstalling-windows) to preview missing links.

## Maintenance

- [Sync Abyss](.github/workflows/sync-abyss.yml) checks GitLab main daily and on request. It proposes changes to the [pinned runtime, tools and design notes](scripts/abyss/README.md) for review. Margin owns its manifests, app resources, restore command and workflows.
- [CI](.github/workflows/ci.yml) checks schemas, bucket rules, the update engine and index generation. After a successful check on `master`, it formats manifests and publishes the [index](https://github.com/prettycation/margin/blob/index/manifests.json). PR checks are read-only.
- [Test](.github/workflows/test.yml) exercises the runtime, restore and official Scoop upgrades on Windows. The upgrade fixtures run in Windows PowerShell 5.1 and PowerShell 7.
- [Check Manifest](.github/workflows/check-manifest.yml) keeps one [Abyss report](CONTRIBUTING.md#schema-and-bucket-checks) per PR and updates review labels as the manifests change.
- [Issues](.github/workflows/issues.yml) checks new package reports. For a confirmed hash mismatch the handler tries to push the fix to the default branch, then falls back to a pull request if the push fails.
- [Sync Issue Handler](.github/workflows/sync-issue-handler.yml) checks the [Abyss branch](https://github.com/prettycation/ScoopInstaller-GithubActions/tree/abyss) daily and proposes [commit pin updates](scripts/abyss/README.md#issue-handler-updates) for review.
- [Checkver](.github/workflows/checkver.yml) checks releases every four hours and publishes one commit per updated app. A successful run starts CI to refresh the index.
- [Abyss overlap](.github/workflows/abyss-overlap.yml) reports matching package IDs for review. Removing a package or changing its bucket requires a separate decision.

## Restore after reinstalling Windows

Keep the original Scoop root (including `apps`, `buckets` and `persist`) and restore its drive letter and user profile path. Run the official `scoop reset '*'` first to rebuild native shims, persist links, shortcuts and variables. Close the affected apps before restoring.

The independent restore tool can be run directly, even without a Scoop alias:

```powershell
$scoopRoot = 'F:\software\Scoop' # Set your existing Scoop root
& "$scoopRoot\buckets\margin\bin\scoop-restore.ps1" '*' --dry-run
& "$scoopRoot\buckets\margin\bin\scoop-restore.ps1" '*'
```

Or register an optional native Scoop alias once (no proxy or profile changes):

```powershell
scoop alias add restore '& "$scoopdir\buckets\margin\bin\scoop-restore.ps1" @args' 'Restore Abyss and Margin persistence'
scoop restore '*' --dry-run
scoop restore '*'
scoop restore AmN.yasb.Dev
```

For missing manifest-declared ProgramData links (such as UUYC), pass `--system-links` from the same user’s elevated shell. Use `--global` separately for global installations (administrator rights required for writes). `--root PATH` overrides the selected Scoop root. The tool reads installed manifests and existing Abyss link snapshots for both buckets, restores missing links only when the persisted target exists, fills missing shared environment variables and appends declared expanded PATH entries. Existing conflicting files, links or variables are reported and never replaced. Run with `--dry-run` first; a nonzero exit code indicates unresolved issues. Existing correct links are skipped. If file symlink creation fails, enable Windows Developer Mode or rerun with the same user's elevated shell.

The tool deliberately does not execute arbitrary hooks, reinstall apps, register drivers/services/COM, or recover data that was never persisted. Other links outside the current profile/current app and snapshots pointing to a different Scoop root are reported for manual review; it does not guess old drive letters or usernames. Font/MSIX/external installations and custom install hooks may need separate recovery. Open a fresh terminal after restoring environment variables.

## Local development

Run these checks from the repository root with PowerShell 7.7 or later. The updater tests use simulated HTTP responses.

```powershell
pwsh -NoProfile -File schema/build.ps1 -Check
pwsh -NoProfile -File script/check/check-schema.ps1 -All
pwsh -NoProfile -File script/check/check-bucket.ps1
pwsh -NoProfile -File script/update/tests/run-tests.ps1
pwsh -NoProfile -File util/test/run.ps1
```

For the Windows upgrade test, use local checkouts of [official Scoop](https://github.com/ScoopInstaller/Scoop) and [margin before migration](https://github.com/prettycation/margin/tree/bcd0f505534fdc62a7573aabfa7663d8209455f4). Replace the example paths with those checkout directories. The test creates an isolated Scoop tree with directory junctions and file symlinks. The test uses `RUNNER_TEMP` or the system temporary directory. On non-elevated Windows PowerShell 5.1 the legacy external file symlink test is skipped locally. The Test workflow requires it.

```powershell
pwsh -NoProfile -File script/test-upgrade.ps1 -ScoopSource C:\src\Scoop -LegacyBucketSource C:\src\margin-v1
```

See [Downloads and updates](CONTRIBUTING.md#downloads-and-updates) for a live release check and [Scoop App Manifests](https://github.com/ScoopInstaller/Scoop/wiki/App-Manifests) for native fields.

## License

[MIT](LICENSE). The imported code retains the [Abyss copyright notice](scripts/abyss/LICENSE) and [legacy schema notice](scripts/abyss/legacy-schema.LICENSE).
