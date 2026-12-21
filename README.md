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

See [package renames](#package-renames) if you installed packages under their old names. Portable application payloads use the Abyss `app/` layout.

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

New and migrated packages follow the original Abyss naming convention: `Publisher.Product[.Variant]`, in `bucket/<first-letter>/<Publisher>/<Publisher.Product[.Variant]>.json` (for example, `bucket/a/AmN/AmN.yasb.Dev.json`). Use a bilingual `description` in the form `中文 | English`, and `notes_cn` with `notes` when installation notes are necessary.

## Package renames

Scoop uses the manifest filename as the installed package name. Run `scoop list` to identify installed packages from margin. Close those applications and back up their data before migrating. After `scoop update`, uninstall each old package **without** `-p` and install its replacement. For example, for websocat run

```powershell
scoop uninstall websocat
scoop install margin/vi.websocat
```

The install hook moves nonempty private data from the old persist directory. If the new directory already exists, inspect and reconcile both directories first. Shared links continue to use `persist/@abgox.abyss`. Update any scripts pointing to the old installation path.

Uninstall `rime-ls` before `librime-msvc` and install the new library first. Re-register the mpv-handler protocol if previously enabled. Migrate UU Remote from an elevated shell after disconnecting remote sessions.

| Old package | New package |
| --- | --- |
| `astralparty-toys` | `higashitaniyume.AstralParty.Toys` |
| `baidupcs-go` | `qjfoidnh.BaiduPCS-Go` |
| `CLIProxyAPI` | `router-for-me.CLIProxyAPI` |
| `cua-driver` | `trycua.cua-driver` |
| `emmylua-ls` | `EmmyLuaLs.emmylua-ls` |
| `faster-whisper-xxl` | `Purfview.Faster-Whisper-XXL` |
| `freetex` | `zstar1003.FreeTex` |
| `hfd` | `hf-mirror.hfd` |
| `kd` | `Karmenzind.kd` |
| `koishi-desktop` | `koishijs.koishi-desktop` |
| `lagrange-milky` | `LagrangeDev.Lagrange.Milky` |
| `librime-msvc` | `rime.librime.MSVC` |
| `llbot` | `LuckyLilliaDev.LuckyLilliaBot.Desktop` |
| `logi-options-plus-mini` | `tjsky.logi-options-plus-mini` |
| `mouser` | `TomBadash.Mouser` |
| `mpv-handler` | `akiirui.mpv-handler` |
| `regjump` | `Microsoft.RegJump` |
| `rime-ls` | `wlh320.rime-ls` |
| `sharpinput` | `srbbj.SharpInput` |
| `Skills-Hub` | `qufei1993.Skills-Hub` |
| `tencent-sandbox` | `empty-233.tencent-sandbox` |
| `uuyc` | `NetEase.UUYC` |
| `uv-portable-cn` | `astral-sh.uv.Portable-CN` |
| `websocat` | `vi.websocat` |

## Maintenance

Restores the original [Abyss runtime](util/README.md) from [prettycation/abyss](https://github.com/prettycation/abyss) (original project: abgox/abyss), with compatibility adaptations for official Scoop. Packages use the four-stage A-* lifecycle, native `persist` for private data, and `link` for shared data under `persist/@abgox.abyss`. The original public forks have been recovered from their historical Git objects. The recovered [GithubActions](https://github.com/prettycation/ScoopInstaller-GithubActions/tree/a2ff03fa616d0d534b3af1be1081927fa5ebb0c1) action is the only active recovered dependency; both CI and user installations use official [Scoop](https://github.com/ScoopInstaller/Scoop). The recovered Scoop fork is retained as a historical archive, not a runtime dependency. A small runner-only adapter selects the bucket's Abyss schema and extended `bin/checkver.ps1` for PR validation and scheduled updates, while preserving the official Scoop checkver for traditional syntax and the original official auto-pr commit/push pipeline. Official auto-pr requires `hub`.

- **CI:** real Scoop lifecycle fixtures and runtime checks with Windows PowerShell and PowerShell 7 against official Scoop, including an isolated real-release auto-pr push test.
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
