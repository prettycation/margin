# margin

[![CI](https://github.com/prettycation/margin/actions/workflows/ci.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/ci.yml)
[![Check Manifest](https://github.com/prettycation/margin/actions/workflows/check-manifest.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/check-manifest.yml)
[![Excavator](https://github.com/prettycation/margin/actions/workflows/excavator.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/excavator.yml)

A personal bucket for [Scoop](https://scoop.sh), compatible with the official Scoop installer.

## Installation

```powershell
scoop bucket add margin https://github.com/prettycation/margin
scoop install margin/<manifest>
```

Portable application payloads use the Abyss `app/` layout.

## Repository layout

| Path | Purpose |
| --- | --- |
| `bucket/` | Application manifests |
| `deprecated/` | Retired manifests |
| `bin/` | Version checking and maintenance command entrypoints |
| `script/` | Manifest formatting, validation reports, and index generation |
| `util/` | Original versioned Abyss A-* runtime |
| `schema/` | Bilingual Abyss-compatible schemas and upstream snapshots |
| `.github/workflows/` | CI, automatic updates, and maintenance |
| [`index` branch](https://github.com/prettycation/margin/tree/index) | Generated `manifests.json` (created by the first maintenance run) |

## Manifest conventions

Packages follow the original Abyss naming convention: `Publisher.Product[.Variant]`, in `bucket/<first-letter>/<Publisher>/<Publisher.Product[.Variant]>.json` (for example, `bucket/a/AmN/AmN.yasb.Dev.json`). Use a bilingual `description` in the form `中文 | English`, and `notes_cn` with `notes` when installation notes are necessary.

## Maintenance

Restores the original [Abyss runtime](util/README.md) from [prettycation/abyss](https://github.com/prettycation/abyss) (original project: abgox/abyss), with compatibility adaptations for official Scoop. Packages use the four-stage A-* lifecycle, native `persist` for private data, and `link` for shared data under `persist/@abgox.abyss`. The original public forks have been recovered from their historical Git objects. The recovered [GithubActions](https://github.com/prettycation/ScoopInstaller-GithubActions/tree/a2ff03fa616d0d534b3af1be1081927fa5ebb0c1) action is the only active recovered dependency; both CI and user installations use official [Scoop](https://github.com/ScoopInstaller/Scoop). The recovered Scoop fork is retained as a historical archive, not a runtime dependency. A small runner-only adapter selects the bucket's Abyss schema and extended `bin/checkver.ps1` for PR validation and scheduled updates, while preserving the official Scoop checkver for traditional syntax and the original official auto-pr commit/push pipeline. Official auto-pr requires `hub`.

- **CI:** real Scoop lifecycle fixtures and runtime checks with Windows PowerShell and PowerShell 7 against official Scoop, including an isolated real-release auto-pr push test.
- **Check Manifest:** schema validation, formatting feedback, and a GitHub Actions summary; does not execute manifest scripts.
- **Pull Requests:** Abyss-aware version, hash, and autoupdate checks for trusted same-repository PRs; runs on new commits and supports `/verify` for trusted collaborators.
- **Excavator:** automatic version updates every four hours through the restored Abyss checkver entrypoint (stock syntax remains supported). Optional TOKEN_POOL secrets enable authenticated GitHub release queries.
- **Maintenance:** deterministic JSON formatting and the native Abyss index on the separate `index` branch after default-branch changes and successful Excavator runs.

The default branch remains `master`. External-fork PRs use read-only CI and schema checks; write-capable verification is limited to trusted same-repository PRs.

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

Python 3.10+ is required for the standalone maintenance scripts.

```powershell
python script/manifest.py sort
python script/manifest.py sort --check
python -m pip install jsonschema==4.25.1
python script/manifest.py check
python -m unittest discover -s script -p 'test_*.py'
./script/update-content.ps1 -IndexDir .
./script/check-schema.ps1 -All
.\bin\checkver.ps1
```

See [Scoop App Manifests](https://github.com/ScoopInstaller/Scoop/wiki/App-Manifests). The local schema snapshot is documented in [schema/README.md](schema/README.md).

## License

[MIT](LICENSE).

