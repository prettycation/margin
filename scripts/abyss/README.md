# Following Abyss

Start with the [Margin differences and review checklist](DIFFERENCES.md) for the import scope, patch rationale, local workflows and package migration decisions. Update it when those decisions change.

[revision](revision) pins a commit on [GitLab main](https://gitlab.com/abgox/abyss/-/tree/main). [sync.ps1](sync.ps1) imports only the runtime and its tests, schema sources and generated files, validation scripts, updater, manifest tools, Scoop maintenance helpers, editor snippets, [design notes](../../design/README.md) and the [MIT notice](LICENSE). The path list in the script is authoritative. New file types and modes require review. Only Markdown files are accepted under `design/`. Keep those files identical to the pin and document local differences in [CONTRIBUTING.md](../../CONTRIBUTING.md#write-the-manifest).

The shared namespace, `abyss` object and `@abgox.abyss` paths remain upstream conventions. [adapt.ps1](adapt.ps1) changes the bucket identifier, destination repository and schema links. It accepts `margin/` wherever the upstream dependency and suggestion rules accept `abyss/`. [compat.patch](compat.patch) contains the remaining exceptions.

- Allow specific conflicts with package IDs outside Margin. Require reciprocal declarations when both manifests are present in this bucket.
- Keep v1 data migration scoped to the current app and leave Scoop root settings alone. The upstream [`util/1.ps1`](../../util/1.ps1) can [rewrite legacy hooks across buckets](DIFFERENCES.md#legacy-hook-rewriting) when invoked. Normal hooks use [`util/_.ps1`](../../util/_.ps1) and load the selected version directly.
- Consult paths and targets in legacy snapshots and unified records before migration or removal. Skip shared, overlapping or redirected paths. Verify a replacement link before deleting old data. If changing the link fails, try to restore the old link while the path is free. If recovery also fails, inspect the preserved data and repair the link manually.

[Check Manifest](../../.github/workflows/check-manifest.yml) runs the [upstream PR report](../../script/check/check-manifest.ps1). The report patch reads the staged JSON at the event SHA, guards Markdown fields and rechecks the open PR head before writing labels. It creates missing review labels and updates a single bot comment. The job uses scripts and schemas from the base commit. It reads the PR's JSON files and extra file names as data, without checking out PR code. [CI](../../.github/workflows/ci.yml) tests the proposed merge with read-only permissions.

Compare CI with [upstream](https://gitlab.com/abgox/abyss/-/blob/main/.github/workflows/ci.yml) when updating the pin. Margin runs **Check Bucket Rules** before **Update Content**. Only the latter can write, and only for the validated tip of the default branch. It creates the `index` branch on first use. [Test](../../.github/workflows/test.yml) covers the official Scoop upgrade path independently. Checkver runs the upstream updater on GitHub Actions and publishes changes in a separate job.

Compare [Issues](../../.github/workflows/issues.yml) and the [issue forms](../../.github/ISSUE_TEMPLATE) manually when updating the pin. Margin uses its own [pinned issue handler](../../.github/actions/issue-handler/action.yml), the existing `enhancement` label for both request forms and no mirror jobs. The handler installs Scoop on the runner and can push hash changes directly to the default branch. Review the handler and branch permissions together when changing this workflow. A push with the built-in token does not trigger push workflows. For an immediate index refresh after a direct fix, run CI on `master` manually. Otherwise the next successful [Checkver](../../.github/workflows/checkver.yml) run starts CI.

The upstream schema handles architectures, installer fields and shortcuts unchanged. See [manifest conventions](../../CONTRIBUTING.md#write-the-manifest) for package-level examples.

## Local replay

Use PowerShell 7.7+, Git and a clean Margin checkout. Review upstream changes before running an update. The replay runs the schema builder from the selected commit. Use a disposable checkout for untrusted code.

```powershell
# Use a local Abyss repository that contains the pinned commit and its history.
$source = 'C:\src\abyss'
pwsh -NoProfile -File scripts/abyss/sync.ps1 -Source $source
# Import a reviewed descendant of the pin. Without -Revision, -Update uses HEAD.
$revision = git -C $source rev-parse origin/main
pwsh -NoProfile -File scripts/abyss/sync.ps1 -Source $source -Update -Revision $revision
git status --short
```

The first command rebuilds the pin in a temporary directory and compares every managed file, including its UTF-8 BOM. Line endings follow Margin's Git attributes. The update repeats this check, requires a fast-forward and stages the candidate in a temporary directory before copying files. If only upstream manifests change, the pin stays put. Run the [local checks](../../README.md#local-development), review deletions and generated schemas, then commit and run the verification again.

If an anchor or patch fails, inspect the upstream change. In a disposable checkout, export the listed files from that commit with Git, normalize to LF and run `adapt.ps1 -Root <export>`. Use that adapted tree as a Git baseline, apply the existing patch with `git apply --reject` and review each rejected hunk. Drop fixes now provided upstream. Regenerate the patch with `git diff --binary` against the adapted baseline, excluding generated schemas and temporary files. Rebuild with `schema/build.ps1` and commit the matching pin, patch, managed files and any anchor changes together. Verify the new pin in a clean checkout. Never resolve conflicts by replacing the whole bucket.

## Scheduled sync

[Sync Abyss](../../.github/workflows/sync-abyss.yml) runs daily at 03:17 UTC or manually on the default branch. An open same-repository `sync/abyss-*` PR pauses further imports. A read-only job builds and tests the candidate. The publishing job checks the patch paths and file modes without executing candidate code, then pushes a new branch and opens a PR for review.

GitHub Actions needs permission to write contents and create pull requests. Enable **Allow GitHub Actions to create and approve pull requests** in the repository's Actions settings if PR creation is disabled. The workflow never approves or merges a PR. Approve the **CI** and **Test** runs if GitHub requests approval on the sync PR. If either is missing, run it manually on the sync branch before merging. Failed replays require maintainer review.

## Issue handler updates

[Sync Issue Handler](../../.github/workflows/sync-issue-handler.yml) checks [prettycation/ScoopInstaller-GithubActions@abyss](https://github.com/prettycation/ScoopInstaller-GithubActions/tree/abyss) daily at 04:43 UTC or manually on the default branch. Merge reviewed updates into `abyss` first. The workflow proposes only fast-forwards and pauses while a same-repository `sync/issue-handler-*` PR is open against the default branch. Review any rewritten branch history manually.

The [local composite action](../../.github/actions/issue-handler/action.yml) keeps the full SHA outside the workflow files so the built-in token can update it with the same PR settings as Sync Abyss. The sync checks the SHA and changes one line without running the candidate. Review the linked diff and run CI and Test as above. Neither check exercises the live issue handler. Once merged, new matching issues run that commit with write access to contents, issues and pull requests.
