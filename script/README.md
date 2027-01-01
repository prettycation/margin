# Maintainer scripts

Run commands in the repository root with PowerShell 7.7 or later. See the [development guide](../README.md#local-development) for the full checks and the [contribution guide](../CONTRIBUTING.md) for package changes.

| Task | Entry point |
| --- | --- |
| Check every manifest | `./script/check/check-schema.ps1 -All` |
| Check IDs, paths and conflicts | `./script/check/check-bucket.ps1` |
| Check a release | [checkver.ps1](checkver.ps1) and the [update engine](update/) |
| Run the offline updater suite | `./script/update/tests/run-tests.ps1` |
| Build an index in an existing scratch directory | `./script/manifest/update-content.ps1 -IndexDir <output-directory>` |
| Exercise the official Scoop upgrade path | [test-upgrade.ps1](test-upgrade.ps1) with the [Test workflow inputs](../.github/workflows/test.yml) |

The [sync script](../scripts/abyss/sync.ps1) tracks the three scripts in `check/`, `checkver.ps1`, `manifest/`, `tools/` and `update/`. Follow the [replay guide](../scripts/abyss/README.md) when changing imported code. Margin owns the upgrade fixtures and bucket overlap report. The [restore command](../bin/scoop-restore.ps1) and [migration notes](../scripts/migration/README.md) cover existing installations.
