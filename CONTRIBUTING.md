# Contributing to margin

Start a branch from `master` in this repository or your fork. Keep each pull request focused on one package or one related change. For a docs-only change, check the links and examples, then [open the pull request](#open-the-pull-request).

Before [reporting a problem](https://github.com/prettycation/margin/issues/new/choose), search existing issues and PRs and check that Scoop and the bucket are up to date. Include the full package ID, version, architecture, `scoop --version` output and steps to reproduce. For a hash error, use the title `<ID>@<version>: hash check failed` and include the asset URL, expected hash and actual hash. Redact credentials and temporary tokens.

## Before adding a package

Search the [bucket](bucket/), issues and pull requests. Compare the full `Publisher.Product[.Variant]` ID with the [Abyss bucket](https://gitlab.com/abgox/abyss/-/tree/main/bucket), ignoring case. A development channel can be a distinct variant. If the ID matches, explain what differs in the release channel, architectures, installer or data handling.

The scheduled overlap check opens review issues. Removing a manifest does not switch existing installations to another bucket. For a rename or removal, explain how users can back up their data, move to the replacement and verify it before cleaning up the old files.

Excavator handles routine version bumps. If it missed a release, check version detection, downloads and hashes before submitting a manual bump.

## Write the manifest

Save the manifest as `bucket/<lowercase initial>/<Publisher>/<ID>.json`. Preserve the spelling of the publisher and ID, as in [bucket/a/AmN/AmN.yasb.Dev.json](bucket/a/AmN/AmN.yasb.Dev.json).

| Use case | Example | What to check |
| --- | --- | --- |
| A portable CLI | [vi.websocat](bucket/v/vi/vi.websocat.json) | Architecture-specific downloads, the `#/websocat.exe` rename and the `bin` path under `app/` |
| Release checksums | [trycua.cua-driver](bucket/t/trycua/trycua.cua-driver.json) | Product-specific tags, archive names and the `SHA256SUMS` source |
| Private and shared data | [HMCL-dev.HMCL](bucket/h/HMCL-dev/HMCL-dev.HMCL.json) | Private `persist` mappings, the shared `link` and directories left unmanaged |
| A rolling release | [AmN.yasb.Dev](bucket/a/AmN/AmN.yasb.Dev.json) | A fixed `dev` tag with a version derived from the UTC publication time |

Write `description` as `中文 | English`. Use paired `notes_cn` and `notes` for actionable guidance such as prerequisites, conflicting installations or a required shutdown.

For portable apps, extract to `app/` and check the actual paths of executables, shims and shortcut targets. For Abyss extensions, follow the [runtime](util/README.md) and [schemas](schema/README.md). Load `util/_.ps1` in each hook and keep the four calls in their corresponding stages.

| `pre_install` | `post_install` | `pre_uninstall` | `post_uninstall` |
| --- | --- | --- | --- |
| `A-Start-Install` | `A-Complete-Install` | `A-Start-Uninstall` | `A-Complete-Uninstall` |

Keep private `persist` targets stable across versions. For example, HMCL maps `app\.hmcl` to `.hmcl`. For shared paths managed by `link`, call `A-Remove-Link` in `pre_uninstall` after the app stops. This lets the runtime check ownership and preserve shared data under `persist/@abgox.abyss`.

Declare `admin: true` when installation requires elevation. Keep optional services and startup entries opt-in and preserve the user's choices on update. Put package-specific maintenance scripts under `extra/<ID>/`, as in [Ray-lea.Argus](extra/Ray-lea.Argus/).

## Check the change

### Schema and formatting

Use the Python prerequisites in [Local development](README.md#local-development). Run these checks from the repository root to validate both active schemas and report formatting differences across the bucket without rewriting files.

```powershell
python script/manifest.py check
python script/manifest.py sort --check
```

Formatting is advisory in CI. Running `sort` without `--check` can rewrite unrelated manifests. Review the diff and leave the generated `index` branch to maintenance.

### Downloads and updates

For manifests with `checkver`, run the [version checker](bin/checkver.ps1) with official Scoop in PowerShell 7. Review any `checkver.script` first, as the checker can execute it. Substitute your package ID.

```powershell
.\bin\checkver.ps1 -App trycua.cua-driver
```

1. Confirm the detected product and channel. Separately, expand the `autoupdate` templates for a real release and compare each URL and checksum source with upstream.
2. For each advertised architecture, verify the asset, SHA-256 and extracted layout. Prefer stable upstream URLs over expiring CDN links. Investigate unexpected hash changes before replacing a hash. If a rolling build has no fixed checksum, explain how you verified the download.

### Windows testing

In an isolated Windows setup, check out your branch in Scoop's `buckets\margin` directory so the hooks load the matching `util/` code. Install with `scoop install margin/<ID>` and launch the app via the shim or shortcut. Check shortcut targets and working directories, especially for non-ASCII paths. Test an upgrade from an earlier version when available, then uninstall. Use sample data to verify what survives each step.

### Hooks and shared code

For fixes, reproduce the failure and add a regression test where practical. Exercise the cases your change affects.

- **Paths and ownership.** Test `no_junction` unset, empty, true and false. Verify that another installation can still use shared data after uninstall.
- **Running apps and elevation.** Try a busy process or denied elevation. Check that a failed operation leaves configuration and existing permissions intact. Scoop may skip an update before the uninstall hook runs.
- **Restore and cleanup.** Check existing links, conflicting files and recorded PATH values. Verify the result after uninstall as well as after restore.

For Python changes, run `python -m unittest discover -s script -p 'test_*.py'`. See [CI](.github/workflows/ci.yml) for the PowerShell utility tests and isolated Scoop fixtures.

## Open the pull request

Target `master`. Use the same style for the PR title and commit subject.

- For packages, lead with the full ID, as in `jolionlands.wiri: Add version 0.3.1` or `srbbj.SharpInput: Fix Unicode shortcut targets`.
- For repository changes, use a prefix such as `fix:`, `feat:` or `docs:` without parentheses.

Follow the [PR template](.github/pull_request_template.md). Under **Changes**, link the upstream release or issue and describe any migration or privilege changes. Under **Checks**, separate download and version checks from Windows testing. A useful report also names any gaps.

> I verified x64 and ARM64 downloads against upstream SHA-256 sums and checked the update URLs for both. On Windows x64, I installed, upgraded and uninstalled the app. My sample configuration survived. I couldn't run the ARM64 build.

Fork PRs receive read-only CI and manifest checks. The Windows jobs exercise fixtures, so include your package-specific results. The additional write-enabled checks and `/verify` are limited to trusted same-repository PRs.
