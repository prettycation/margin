# margin

[![CI](https://github.com/prettycation/margin/actions/workflows/ci.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/ci.yml)
[![Check Manifest](https://github.com/prettycation/margin/actions/workflows/check-manifest.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/check-manifest.yml)
[![Excavator](https://github.com/prettycation/margin/actions/workflows/excavator.yml/badge.svg)](https://github.com/prettycation/margin/actions/workflows/excavator.yml)

A personal [Scoop](https://scoop.sh) bucket that uses the conventions and runtime of [Abyss](https://gitlab.com/abgox/abyss) with official Scoop. No custom Scoop fork is required.

## Installation

```powershell
scoop bucket add margin https://github.com/prettycation/margin
scoop install margin/astral-sh.uv.Portable-CN
```

Browse the [application manifests](bucket/) or the [generated manifest index](https://github.com/prettycation/margin/blob/index/manifests.json) for available package IDs.

## Package conventions

- Manifest IDs follow `Publisher.Product[.Variant]`, with files organized under `bucket/<first-letter>/<Publisher>/`.
- Portable payloads use the Abyss `app/` layout. Native `persist` manages application-specific data; Abyss `link` manages additional file and directory links, with external shared data under `persist/@abgox.abyss`.
- Abyss extensions use the four-stage A-* lifecycle. See the [runtime documentation](util/README.md) and [manifest schemas](schema/README.md).
- Descriptions use `中文 | English`. Include `notes_cn` and `notes` only when meaningful installation or usage guidance is needed.
- Applications that require administrator rights declare `admin`; optional system integrations may request elevation separately.

## Repository layout

| Path | Purpose |
| --- | --- |
| `bucket/` | Application manifests |
| `extra/` | Application-specific maintenance scripts and resources |
| `bin/` | Version checking and maintenance command entrypoints |
| `script/` | Formatting, validation, index generation, and regression tests |
| `util/` | Versioned Abyss A-* runtime adapted for official Scoop |
| `schema/` | Bilingual compatibility schemas and upstream snapshots |
| `.github/workflows/` | CI, automatic updates, and maintenance |
| [`index` branch](https://github.com/prettycation/margin/tree/index) | Generated `manifests.json` |

## Maintenance

The bucket uses a [recovered Abyss runtime](util/README.md) adapted for official [Scoop](https://github.com/ScoopInstaller/Scoop). The recovered [GithubActions](https://github.com/prettycation/ScoopInstaller-GithubActions/tree/a2ff03fa616d0d534b3af1be1081927fa5ebb0c1) integration retains the official auto-pr pipeline with an Abyss-aware version checker; traditional Scoop checkver syntax remains supported.

- **CI:** real Scoop install, update and uninstall fixtures on Windows PowerShell and PowerShell 7, with runtime regression and isolated auto-pr tests.
- **Check Manifest:** validates both compatibility schemas and checks JSON formatting without executing manifest scripts.
- **Pull Requests:** checks versions, hashes and autoupdate for trusted same-repository PRs; supports `/verify` for trusted collaborators.
- **Excavator:** checks for updates every four hours on the default branch. Each updated application gets its own commit. Optional `TOKEN_POOL` secrets enable authenticated GitHub release queries.
- **Abyss overlap:** checks active manifest IDs against upstream Abyss daily. Scheduled checks open at most one review issue per matching ID rather than automatically deleting manifests or migrating users.
- **Maintenance:** deterministic JSON formatting and the native Abyss index on the separate `index` branch after default-branch changes and successful Excavator runs.

The default branch remains `master`. External-fork PRs use read-only CI and schema checks; write-capable verification is limited to trusted same-repository PRs.

## Local development

Python 3.10+ is required for the standalone maintenance scripts.

```powershell
python -m pip install jsonschema==4.25.1
python script/manifest.py sort
python script/manifest.py sort --check
python script/manifest.py check
python -m unittest discover -s script -p 'test_*.py'
./script/update-content.ps1 -IndexDir .
./script/check-schema.ps1 -All
.\bin\checkver.ps1
```

See [Scoop App Manifests](https://github.com/ScoopInstaller/Scoop/wiki/App-Manifests).

## License

[MIT](LICENSE).
