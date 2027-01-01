# Following Abyss

[revision](revision) pins a commit on [GitLab main](https://gitlab.com/abgox/abyss/-/tree/main). [sync.ps1](sync.ps1) imports only the runtime and its tests, schema sources and generated files, validation scripts, updater, manifest tools, auto-pr helper, editor snippets and the [MIT notice](LICENSE). The path list in the script is authoritative. New file types and modes require review.

The shared namespace, `abyss` object and `@abgox.abyss` paths remain upstream conventions. [adapt.ps1](adapt.ps1) changes the bucket identifier, destination repository and schema links. [compat.patch](compat.patch) contains the remaining exceptions.

- Keep existing manifest support including x86, Inno Setup extraction, Windows Sandbox shortcuts, dependencies and known cross-bucket conflicts.
- Let installed v1 hooks load the original SharpInput helper. Limit migration to the app being processed and preserve unrelated manifests and Scoop settings.
- Check old snapshots and unified link records in both directions. Avoid moving shared data or unlinking redirected paths on mixed installs.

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

GitHub Actions needs permission to write contents and create pull requests. Enable **Allow GitHub Actions to create and approve pull requests** in the repository's Actions settings if PR creation is disabled. The workflow never approves or merges a PR. If GitHub suppresses checks for a token-created PR, run **CI** and **Check Manifest** manually on its branch before merging. Failed replays require maintainer review.
