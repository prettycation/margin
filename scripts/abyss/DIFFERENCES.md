# Margin differences from Abyss

Use this checklist when reviewing an Abyss update. The baseline is [Margin #75](https://github.com/prettycation/margin/pull/75) against [Abyss c2709e5](https://gitlab.com/abgox/abyss/-/tree/c2709e51245c4d9d6bb1d582d6f265c10158b7f5). The [revision file](revision) identifies the current import. The counts below describe the baseline. Maintainers update this document when an exception, workflow or ownership boundary changes.

## Reviewing a sync

1. Compare the old and proposed revisions in GitLab. Include changes outside [the import list](sync.ps1), especially `.github/`, `script/` and new file types. Review the [publication allowlist](../../.github/workflows/sync-abyss.yml) alongside any import list change.
2. [Replay the import](README.md#local-replay) in a clean checkout. The order is export, [adaptation](adapt.ps1), [compatibility patch](compat.patch), then schema generation. A successful replay can still leave a redundant workaround. Check the six patches below and drop any that upstream now covers.
3. Run the [local checks](../../README.md#local-development), CI and Test. Exercise mixed v1/v2 ownership before relaxing migration guards. Review changes to write permissions, PR data handling and issue routing separately.
4. Record any new exception here with its reason and a way to verify it. Keep the imported [design notes](../../design/README.md) verbatim.

## Managed files

Of **116** imported files, **97** have the same Git blob as the pin, **13** differ only through adaptation or schema generation and **6** carry patches. Count `check-manifest.ps1` once, under patches. Compare Git blobs to avoid checkout line endings. Map the upstream `LICENSE` to the [imported MIT notice](LICENSE).

For a one-commit sync PR, check out its head with its parent and use a local Abyss repository containing both revisions. For a multi-commit PR, set `$base` to the Margin commit immediately before the sync. Review both diffs before replaying the schema builder.

```powershell
$source = 'C:\src\abyss'
$base = 'HEAD~1'
$old = git show "${base}:scripts/abyss/revision"
$new = (Get-Content scripts/abyss/revision -Raw).Trim()
git -C $source diff --stat $old $new -- . ':(exclude)bucket' ':(exclude)extra'
git diff --stat $base HEAD
```

After reviewing the changes, verify the managed files in a clean checkout.

```powershell
pwsh -NoProfile -File scripts/abyss/sync.ps1 -Source $source
```

The import covers `util/` including tests, `schema/`, the six Markdown files under `design/`, the three `script/check/check-*.ps1` scripts, `script/checkver.ps1`, `script/{update,tools,manifest}/`, `bin/{auto-pr,checkhashes,checkurls,formatjson,missing-checkver}.ps1` and `.vscode/scoop-manifest.code-snippets`. Changes confined to upstream manifests leave the pin unchanged.

### Bucket and schema adaptations

| Files relative to the repository root | Margin behavior |
| --- | --- |
| `util/version/1/core.ps1`, `util/version/2/internal/core.ps1`, `util/version/2/locale/{en-US,zh-CN}.json` | Resolve the home bucket as `margin`. Keep the `abyss` manifest object, `A-*` API and `@abgox.abyss` storage namespace. |
| `util/test/core.Tests.ps1`, `util/test/fixtures/v1-align-harness.ps1` | Use the local bucket in runtime tests and alignment fixtures. |
| `.vscode/scoop-manifest.code-snippets`, `schema/src/scoop-manifest.schema.json`, `schema/locale/{en-US,zh-CN}.json`, `schema/scoop-manifest.{en-US,zh-CN}.schema.json` | Default hooks to `margin`, point schema links here and regenerate both schemas. Allow `margin/` and `abyss/` in `depends` and `suggest`. Suggestions also accept bare names. |
| `bin/auto-pr.ps1` and the link adaptation in `script/check/check-manifest.ps1` | Target `prettycation/margin:master` for PRs and link reports to Margin files. |

### Compatibility patches

| File | Reason to retain it and what to check |
| --- | --- |
| [check-bucket.ps1](../../script/check/check-bucket.ps1) | Permit only the external IDs below when the target is absent. If both packages exist locally, require reciprocal declarations. |
| [check-manifest.ps1](../../script/check/check-manifest.ps1) | Read staged JSON from the event SHA, validate names and URLs, escape report fields and recheck the open PR head before updating labels. Test a changed head and malformed input. |
| [v1 file.ps1](../../util/version/1/file.ps1) | Limit data and metadata migration to the current app. Check link paths and targets in split snapshots and unified records. Skip shared, overlapping or redirected paths and duplicate sources. Verify the replacement before deleting source data. On failure try to restore the old link if its path is free. |
| [v1 var.ps1](../../util/version/1/var.ps1) | Leave Scoop's `root_path` and `global_path` settings untouched when loading v1. Check both user and global installs. |
| [v1align.Tests.ps1](../../util/test/v1align.Tests.ps1) | Assert that an uninstall leaves other legacy apps' metadata untouched, including when data is locked. |
| [v2 link.ps1](../../util/version/2/internal/link.ps1) | Include other apps' split v1 file and directory snapshots in usage checks. Keep shared targets and skip links redirected since installation. Test removal in both upgrade orders. |

The external conflict list at the baseline is small enough to check against the manifests on each sync.

| Margin ID | Permitted external IDs |
| --- | --- |
| `AmN.yasb.Dev` | `yasb`, `yasb2`, `yasb-dev`, `yasb-preview`, `AmN.yasb`, `AmN.yasb.Preview` |
| `HMCL-dev.HMCL` | `hmcl` |
| `jcardama.LeopardWM` | `leopardwm` |
| `jolionlands.wiri` | `wiri` |

The old `capslayer` package was retired. [prettycation.CapsLayer](../../bucket/p/prettycation/prettycation.CapsLayer.json) has no conflict declaration or validator exception for it. The `capslayer` command and process shutdown on uninstall are unchanged.

### Legacy hook rewriting

[util/1.ps1](../../util/1.ps1) matches upstream exactly. **Invoking it can rewrite installed manifests across buckets.** After loading v1 it scans `apps` under `$scoopdir` and a distinct `$globaldir` for `manifest.json` at depth up to two. It replaces matching dot-source strings under `$bucketsdir\$bucket` for `script\utils.ps1`, `bin\utils.ps1` and `util\1.ps1` with `util\_.ps1`. There is no bucket filter. Test this with isolated Scoop roots and a stub v1 loader.

A bucket refresh alone does not invoke that entry point. [util/_.ps1](../../util/_.ps1) dispatches directly to the versioned loader. The app-scoped data migration above and the optional [`--align-v1` metadata repair](../migration/README.md) are separate operations.

## Locally maintained automation

Abyss ships CI, Check Manifest and Issues. Its CI runs on `main` pushes and manual dispatch, and includes mirroring. Its PR report checks out the head and overlays trusted scripts. Its issue handler uses `abgox/ScoopInstaller-GitHubActions@abyss`. Margin maintains those three workflows and five additional ones.

Compare [upstream workflows](https://gitlab.com/abgox/abyss/-/tree/c2709e51245c4d9d6bb1d582d6f265c10158b7f5/.github/workflows) and forms manually. Margin pins external actions by commit and uses a local [PowerShell 7.7 action](../../.github/actions/pwsh-7-7/action.yml) for maintainer tools. All schedules below use UTC.

| Workflow | What to preserve or reassess |
| --- | --- |
| [CI](../../.github/workflows/ci.yml) | PRs check the proposed merge read-only. Check schemas, bucket rules, the updater and temporary index before publishing. Only a validated default branch tip can publish formatting and create or update `index`. Skip unchanged output. |
| [Check Manifest](../../.github/workflows/check-manifest.yml) | Keep the upstream `pull_request_target` report, WinGet results, one bot comment and four review labels. For default branch PRs, run base scripts with head JSON and `extra/` filenames. Verify the head before writing and create missing labels. |
| [Issues](../../.github/workflows/issues.yml) | Keep upstream's opened-only title filter. Use the [pinned local wrapper](../../.github/actions/issue-handler/action.yml) for the personal fork. The handler can push hash fixes directly, falling back to a PR. Omit the hash comparison and mirror jobs. |
| [Checkver](../../.github/workflows/checkver.yml) | Run the upstream engine every four hours, on `cron-trigger` or manually. Publish edits to existing manifests in a separate job. Successful default branch runs trigger CI even when the built-in token's push does not. |
| [Test](../../.github/workflows/test.yml) | Test the runtime and v1 upgrades against pinned official Scoop and historical Margin in Windows PowerShell 5.1 and PowerShell 7. Run restore tests in PowerShell 7. |
| [Sync Abyss](../../.github/workflows/sync-abyss.yml) | At 03:17 or on request, replay GitLab `main` in a read-only job. Check paths and modes in a separate writer before proposing managed updates. |
| [Sync Issue Handler](../../.github/workflows/sync-issue-handler.yml) | At 04:43 or on request, propose a one-line SHA change from [the fork's abyss branch](https://github.com/prettycation/ScoopInstaller-GithubActions/tree/abyss). Review the handler diff independently of the runtime. |
| [Abyss overlap](../../.github/workflows/abyss-overlap.yml) | At 02:37 compare IDs with live GitLab `main`. Scheduled runs open review issues for matches. Manual runs only report matches. Package transfers require a separate decision. |

Both sync workflows require fast-forward history and pause for an open PR of their own type. Neither approves nor merges. At the baseline the wrapper pins `a2ff03fa`. The fork's [v3.0.0 update](https://github.com/prettycation/ScoopInstaller-GithubActions/pull/1) needs a separate Margin pin update after #75 reaches `master`. CI and Test do not exercise live issue handling.

At the baseline `master` blocks force pushes and deletion while allowing direct updates. Revisit Checkver, formatting and issue hash fixes before requiring PRs. A direct fix pushed with `GITHUB_TOKEN` needs a manual CI run for immediate index refresh or can wait for the next successful Checkver run.

## Other files outside the import

- Margin owns `bucket/`, `extra/` and `deprecated/`. Keep [restore](../../bin/scoop-restore.ps1), [migration utilities](../migration/), `script/test-upgrade.ps1`, `script/check_abyss.py` and `script/test_check_abyss.py` local. Review `script/README.md` with those tools.
- Omit upstream `script/setup/`, `script/mirror/` and `script/ci/push-change.ps1`. The [upstream automation notes](../../design/checkver-automation.md) describe `script/setup/checkver-linux.ps1` for a separate Linux deployment. Margin uses GitHub Actions. There is no mirror, separate Excavator or standalone index workflow.
- The [four issue forms](../../.github/ISSUE_TEMPLATE/) retain the upstream structure with local examples, troubleshooting prompts and contribution link. Both request forms use `enhancement`. The [PR template](../../.github/pull_request_template.md) asks for changes and three checks. Contributors verify live release URLs and hashes. The old `issue_comment.yml`, `/verify` command, `verify` label trigger and Pester entry points are retired.
- Maintain local [contributor guidance](../../CONTRIBUTING.md), [agent guidance](../../AGENTS.md), README, license notices, `scripts/abyss/` tooling, editor settings and ignore rules. VS Code maps the local schemas and recommends EditorConfig. Git keeps the patch and updater test runner in LF.

## Package migration in #75

These choices apply to Margin's own catalog. Upstream architecture, installer and shortcut validation still applies unchanged.

- Preserve all 34 IDs and versions. Remove x86 branches for `astral-sh.uv.Portable-CN`, `EmmyLuaLs.emmylua-ls`, `qjfoidnh.BaiduPCS-Go`, `rime.librime.MSVC` and `vi.websocat`. Preserve existing ARM64 downloads. HMCL, UUYC and FreeTex EXEs and the CapsLayer ZIP now declare `64bit`. Review forced x86 installs and ARM fallback before changing selectors.
- CapsLayer uses the bundled 64-bit interpreter and a quoted script argument. Tencent Sandbox uses a sibling CMD launcher for the WSB working directory. Keep nonempty shortcut arguments where supplied.
- win-kitty and FreeTex call `Expand-InnoArchive` into `app` before v2 setup. Neither runs the installer.
- SharpInput owns its Unicode shortcut helper under `extra/`. The old v1 uninstall alias was removed. Follow the [existing installation instructions](../../README.md#upgrading-an-existing-installation) for a v1 Startup shortcut before upgrading.
- Existing installations move to v2 on a normal package upgrade. Review [restore and alignment](../migration/README.md) before migrating metadata early. Test with disposable roots and preserve shared data.
