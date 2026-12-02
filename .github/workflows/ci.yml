import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import manifest


class ManifestTests(unittest.TestCase):
    def test_sort_preserves_data_and_nested_order(self):
        original = {"autoupdate": {"hash": {"url": "$baseurl/SHA256SUMS"},
                    "architecture": {"arm64": {"hash": "a", "url": "b"}}},
                    "version": "1.0", "notes": ["a", "b"],
                    "pre_install": ["$x = 'a\\b'", "Write-Host $x"],
                    "env_set": {"z": "1", "a": "2"}, "custom": "保留"}
        sorted_manifest = manifest.normalize(original)
        self.assertEqual(json.loads(manifest.render(sorted_manifest)), original)
        self.assertEqual(list(sorted_manifest)[:2], ["version", "notes"])
        self.assertEqual(list(sorted_manifest["autoupdate"]["architecture"]["arm64"]),
                         ["url", "hash"])
        self.assertEqual(list(sorted_manifest["env_set"]), ["z", "a"])
        self.assertEqual(manifest.render(manifest.normalize(sorted_manifest)),
                         manifest.render(sorted_manifest))

    def test_duplicate_keys_rejected(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "bad.json"
            path.write_text('{"version":"1","version":"2"}', encoding="utf-8")
            with self.assertRaises(ValueError):
                manifest.load(path)

    def test_sort_and_index(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            bucket = root / "bucket"
            bucket.mkdir()
            path = bucket / "example.json"
            path.write_text('{"persist":"data","version":"1","description":"示例"}',
                            encoding="utf-8")
            with patch.object(manifest, "ROOT", root), patch.object(manifest, "BUCKET", bucket):
                self.assertEqual(manifest.sort_manifests(True), 1)
                self.assertEqual(manifest.sort_manifests(), 0)
                self.assertEqual(manifest.sort_manifests(True), 0)
                output = root / "index" / "manifests.json"
                manifest.make_index(output)
                data = manifest.load(output)
                self.assertEqual(data["count"], 1)
                self.assertEqual(data["manifests"][0]["id"], "example")
                self.assertEqual(data["manifests"][0]["tags"], ["Persist", "NoUpdate"])


if __name__ == "__main__":
    unittest.main()
