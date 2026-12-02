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

Package identifiers are retained. Portable application payloads use the Abyss `app/` layout.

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

## Maintenance

Restores the original [Abyss runtime](util/README.md) from [prettycation/abyss](https://github.com/prettycation/abyss) (original project: abgox/abyss), with compatibility adaptations for official Scoop. Packages use the four-stage A-* lifecycle, native `persist` for private data, and `link` for shared data under `persist/@abgox.abyss`. The original public forks have been recovered from their historical Git objects, including their complete ancestor histories. CI uses the recovered [Scoop core](https://github.com/prettycation/ScoopInstaller-Scoop/tree/dc51516e134c4308b8e6d9b26f787e3f3b19dc6c) (`abyss`) and the recovered [GithubActions](https://github.com/prettycation/ScoopInstaller-GithubActions/tree/a2ff03fa616d0d534b3af1be1081927fa5ebb0c1) action, without rewriting either dependency. These are the latest observed recovered branch tips, not a guarantee of the final pre-deletion versions. The recovered core still uses its own upstream-style schema and checkver; the small runner-only adapter selects the original Abyss bucket schema and extended `bin/checkver.ps1` for PR validation and scheduled updates, and preserves reopened/synchronize PR checks.

- **CI:** real Scoop lifecycle fixtures and runtime checks with Windows PowerShell and PowerShell 7 against both the pinned recovered Abyss core and official Scoop.
- **Check Manifest:** schema validation, formatting feedback, and a GitHub Actions summary; does not execute manifest scripts.
- **Pull Requests:** Abyss-aware version, hash, and autoupdate checks for trusted same-repository PRs; runs on new commits and supports `/verify` for trusted collaborators.
- **Excavator:** automatic version updates every four hours through the restored Abyss checkver entrypoint (stock syntax remains supported). Optional TOKEN_POOL secrets enable authenticated GitHub release queries.
- **Maintenance:** deterministic JSON formatting and the native Abyss index on the separate `index` branch after default-branch changes and successful Excavator runs.

The default branch remains `master`. External-fork PRs use read-only CI and schema checks; write-capable verification is limited to trusted same-repository PRs.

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
