# Manifest schemas

- `upstream/scoop-manifest.*.json`: original bilingual Abyss schema snapshots from [d4470af](https://github.com/prettycation/abyss/tree/d4470af3a734f9ad60bc70bf1f2631b29e51d9cd/schema), retained for reference and original authoring conventions.
- `scoop-manifest.en-US.json` and `scoop-manifest.zh-CN.json`: migration-compatible schemas based on stock Scoop plus original Abyss extension definitions. They retain existing manifest names, 32-bit support, native installer/uninstaller blocks, legacy checkver syntax and existing persist target paths. Native extensions require the four original lifecycle hooks. The original link grammar is extended to accept the upstream-supported `$dir` prefix.
- `scoop-manifest.json`: stock Scoop reference snapshot (not the active validator).

Abyss source license: [../util/LICENSE](../util/LICENSE). Stock Scoop license: [LICENSE](LICENSE).

Run `python script/manifest.py check` to validate both active schemas. Strict upstream conventions are not imposed on existing packages until migration is individually tested.

The compatibility schema rewrites the upstream variable-length negative lookbehind for script punctuation as an anchored pre-comment match so Python jsonschema can validate it. The original upstream snapshots remain unchanged.
