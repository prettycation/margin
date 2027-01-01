# Contributing to margin

Start a branch from `master` in this repository or your fork. Keep each pull request focused on one package or one related change. For a docs-only change, check the links and examples, then [open the pull request](#open-the-pull-request).

Before [reporting a problem](https://github.com/prettycation/margin/issues/new/choose), search existing issues and PRs and check that Scoop and the bucket are up to date. Include the full package ID, version, architecture, `scoop --version` output and steps to reproduce. For a hash error, use the title `<ID>@<version>: hash check failed` and include the asset URL, expected hash and actual hash. Redact credentials and temporary tokens.

The [issue handler](.github/workflows/issues.yml) checks the title when you open the issue. Replace the package and version placeholders before submitting, for example `ecstra.win-kitty@0.51.1-win.4: hash check failed`. Editing the title or adding a label later does not start another check. Reports marked `[Bug]` or `[Request]` go to maintainers for review.

## Before adding a package

Search the [bucket](bucket/), issues and pull requests. Compare the full `Publisher.Product[.Variant]` ID with the [Abyss bucket](https://gitlab.com/abgox/abyss/-/tree/main/bucket), ignoring case. A development channel can be a distinct variant. If the ID matches, explain what differs in the release channel, architectures, installer or data handling.

The scheduled overlap check opens review issues. Removing a manifest does not switch existing installations to another bucket. For a rename or removal, explain how users can back up their data, move to the replacement and verify it before cleaning up the old files.

[Checkver](.github/workflows/checkver.yml) handles routine version bumps. If it missed a release, check version detection, downloads and hashes before submitting a manual bump.

## Write the manifest

Read the [Abyss design notes](design/README.md) for [manifest fields](design/manifest-extensions.md), [lifecycle hooks](design/util-and-lifecycle.md), [public functions](design/public-api.md), [link ownership](design/link-data-management.md) and [release detection](design/checkver-automation.md).

The notes follow the [upstream pin](scripts/abyss/revision) verbatim. Use `'margin'` as the fallback bucket in all four hooks. Keep the `abyss` object and `@abgox.abyss` paths. Follow this guide and the local schema for dependency prefixes and conflict checks. See [Margin differences from Abyss](scripts/abyss/DIFFERENCES.md) for the migration rules, conflict exceptions and workflow differences.

Save the manifest as `bucket/<lowercase initial>/<Publisher>/<ID>.json`. Preserve the spelling of the publisher and ID. Start with an existing manifest that uses the same installation method.

| Use case | Example | What to check |
| --- | --- | --- |
| A portable CLI | [vi.websocat](bucket/v/vi/vi.websocat.json) | Architecture-specific downloads, the `#/websocat.exe` rename and the `bin` path under `app/` |
| Releases in a shared repository | [trycua.cua-driver](bucket/t/trycua/trycua.cua-driver.json) | The `cua-driver-rs-v` tag filter and archive names for x64 and ARM64 |
| Private and shared data | [HMCL-dev.HMCL](bucket/h/HMCL-dev/HMCL-dev.HMCL.json) | Private `persist` mappings, the shared `abyss.link` and directories left unmanaged |
| A rolling release | [AmN.yasb.Dev](bucket/a/AmN/AmN.yasb.Dev.json) | A fixed `dev` tag with a version derived from the UTC publication time |

Write `description` as `中文 | English`. For prerequisites, shutdown instructions or other actionable guidance, use one `notes` array. Put `<!-- abyss:zh -->` and `<!-- abyss:en -->` on separate entries before their respective translations.

Use `64bit` and `arm64` for native builds. Put executable downloads and hashes under `architecture` and mirror their branches under `autoupdate.architecture`. Omit `32bit`. For portable Inno Setup packages, follow [win-kitty](bucket/e/ecstra/ecstra.win-kitty.json) and call Scoop's `Expand-InnoArchive` before `A-Start-Install`. Verify the resulting layout without launching the installer.

Shortcuts need a supported target and nonempty arguments when an argument field is present. See [CapsLayer](bucket/p/prettycation/prettycation.CapsLayer.json) for a script with a bundled interpreter and [Tencent Sandbox](bucket/e/empty-233/empty-233.tencent-sandbox.json) for a document that needs a working directory.

Qualify required `depends` entries with `margin/` or `abyss/`. Optional `suggest` entries also accept a bare name. Mention other installation sources in `notes`. Declare local conflicts in both manifests. Document external IDs in the [bucket check](script/check/check-bucket.ps1) and update the [compatibility patch](scripts/abyss/compat.patch) together.

For portable apps, set `extract_to` to `app` and check the actual paths of executables, shims and shortcut targets. Put Abyss v2 settings under `abyss`. See the [runtime](util/_.ps1) and [schemas](schema/). Start each hook with the same two entries. Include the corresponding lifecycle call once, alongside any package-specific steps.

```json
{
  "pre_install": [
    "if (!$bucket) { $bucket = 'margin' }",
    ". $bucketsdir\\$bucket\\util\\_.ps1",
    "A-Start-Install"
  ]
}
```

| `pre_install` | `post_install` | `pre_uninstall` | `post_uninstall` |
| --- | --- | --- | --- |
| `A-Start-Install` | `A-Complete-Install` | `A-Start-Uninstall` | `A-Complete-Uninstall` |

Keep private `persist` targets stable across versions. For example, HMCL maps `app\.hmcl` to `.hmcl`. Declare shared data paths in `abyss.link`. The runtime creates links during installation, records ownership and removes eligible links during uninstallation. Set `abyss.uninstall.stop_process` when the runtime should stop processes before unlinking.

Set `abyss.admin` to `true` when installation requires elevation. Keep optional services and startup entries opt-in and preserve the user's choices on update. Put package-specific maintenance scripts under `extra/<ID>/`, as in [Ray-lea.Argus](extra/Ray-lea.Argus/).

## Check the change

### Schema and bucket checks

Use PowerShell 7.7 or later from the repository root. The first command checks that the generated schemas match their source. The next two validate manifests and check relationships across the bucket, including conflicts and files in `extra/`.

```powershell
pwsh -NoProfile -File schema/build.ps1 -Check
pwsh -NoProfile -File script/check/check-schema.ps1 -All
pwsh -NoProfile -File script/check/check-bucket.ps1
```

To validate one manifest, replace `-All` with its package ID or file path. Review the diff and let CI publish the generated `index` branch.

When you open a PR against `master` or push changes, **Check Manifest** updates one bot comment with the changed manifests, WinGet matches and bucket errors. The bot adds and removes four labels as you revise the PR.

| Label | What to check |
| --- | --- |
| `manifest-name-review-needed` | Confirm the publisher, package ID and WinGet match. |
| `data-persistence-review-needed` | Review the new manifest's `persist` paths. |
| `json-sorting-needed` | Run the formatting command in the comment and review the diff. |
| `schema-validation-failed` | Fix the JSON or schema errors. |

The report uses the base branch rules. [CI](.github/workflows/ci.yml) checks the proposed merge, including changes to the schemas and tools. Schema or bucket errors fail that check.

### Downloads and updates

Use `checkver.source` to select an upstream release feed. Add `checkver.extract` when the version needs to be parsed from a tag or response. For GitHub releases, `{{ git.releaseBase }}` supplies the selected release's download URL prefix and `{{ version }}` supplies the extracted version. Keep the architectures in `autoupdate.architecture` aligned with `architecture`.

The [version checker](script/checkver.ps1) contacts upstream services and can execute `checkver.source.script`. Review the selected manifest before running it. Substitute your package ID.

```powershell
pwsh -NoProfile -File script/checkver.ps1 -App trycua.cua-driver
```

1. Confirm the detected product and channel. Expand the `autoupdate` templates for a real release and compare each URL and checksum source with upstream.
2. For each advertised architecture, verify the asset, SHA-256 and extracted layout. Prefer stable upstream URLs over expiring CDN links. Investigate unexpected hash changes before replacing a hash. If a rolling build has no fixed checksum, explain how you verified the download.

### Windows testing

In an isolated Windows setup, check out your branch in Scoop's `buckets\margin` directory so the hooks load the matching `util/` code. Install with `scoop install margin/<ID>` and launch the app via the shim or shortcut. Check shortcut targets and working directories, especially for non-ASCII paths. Test an upgrade from an earlier version when available, then uninstall. Use sample data to verify what survives each step.

### Hooks and shared code

For changes to imported files, follow the [upstream sync guide](scripts/abyss/README.md) and verify that the import is reproducible. For fixes, reproduce the failure and add a regression test where practical. Exercise the cases your change affects.

- **Paths and ownership.** Test `no_junction` unset, empty, true and false. Verify that another installation can still use shared data after uninstall.
- **Running apps and elevation.** Try a busy process or denied elevation. Check that a failed operation leaves configuration and existing permissions intact. Scoop may skip an update before the uninstall hook runs.
- **Restore and cleanup.** Check existing links, conflicting files and recorded PATH values. Verify the result after uninstall as well as after restore.

Use the [local development checks](README.md#local-development) for changes to the updater, runtime or upgrade path. See [Test](.github/workflows/test.yml) for the Windows test matrix.

## Open the pull request

Target `master`. Use the same style for the PR title and commit subject.

- For packages, lead with the full ID, as in `jolionlands.wiri: Add version 0.3.1` or `srbbj.SharpInput: Fix Unicode shortcut targets`.
- For repository changes, use a prefix such as `fix:`, `feat:` or `docs:` without parentheses.

Follow the [PR template](.github/pull_request_template.md). Under **Changes**, link the upstream release or issue and describe any migration or privilege changes. Under **Checks**, separate download and version checks from Windows testing. A useful report also names any gaps.

> I verified x64 and ARM64 downloads against upstream SHA-256 sums and checked the update URLs for both. On Windows x64, I installed, upgraded and uninstalled the app. My sample configuration survived. I couldn't run the ARM64 build.

Fork PRs receive the same bot report and labels. Only read-only jobs run code from a PR. The Windows jobs exercise fixtures, so include your package-specific results. PR workflows do not download release assets or run online version checks. Verify the [downloads, hashes and version detection](#downloads-and-updates) yourself and report the results or any gaps.
