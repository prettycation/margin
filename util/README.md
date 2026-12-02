# Abyss runtime restoration

This directory restores the original A-* API from [prettycation/abyss at d4470af3a734f9ad60bc70bf1f2631b29e51d9cd](https://github.com/prettycation/abyss/tree/d4470af3a734f9ad60bc70bf1f2631b29e51d9cd/util). Original copyright and MIT license are retained in [LICENSE](LICENSE).

All seven runtime modules and versioned entrypoints are present. The shared root remains `persist/@abgox.abyss` and the original snapshot filenames are preserved, so existing Abyss apps can participate in shared-link ownership detection.

Compatibility changes: accept the margin bucket name; throw instead of recursively uninstalling after a failed install; do not rewrite existing Scoop configuration or manifests in other buckets; repair links after installation using the physical version directory; verify snapshot targets before unlinking. These adaptations are not a recovered copy of the unavailable Scoop fork.

The native runtime is experimental on this branch. No existing package has been switched to external link persistence yet. Migration tests must pass before enabling new hooks in released manifests. The original runtime uses recycle-bin operations and its conflict resolution favors the persisted copy (or newer data during a move); review conflicts and back up user data before rollout.
