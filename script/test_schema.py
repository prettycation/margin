import json
import unittest
from pathlib import Path
from jsonschema.validators import validator_for

ROOT = Path(__file__).resolve().parents[1]

class NativeSchemaTests(unittest.TestCase):
    def test_native_and_legacy(self):
        for lang in ("en-US", "zh-CN"):
            with self.subTest(lang=lang):
                schema = json.loads((ROOT / "schema" / f"scoop-manifest.{lang}.json").read_text(encoding="utf-8"))
                cls = validator_for(schema)
                cls.check_schema(schema)
                validator = cls(schema)
                legacy = {"version": "1.0", "homepage": "https://example.com", "license": "MIT",
                          "url": "https://example.com/test.zip", "hash": "a" * 64, "persist": ["data", "config.ini"]}
                self.assertTrue(validator.is_valid(legacy))
                native = dict(legacy, link="$env:AppData\\MarginFixture")
                self.assertFalse(validator.is_valid(native))
                for field, call in (("pre_install", "A-Start-Install"), ("post_install", "A-Complete-Install"),
                                    ("pre_uninstall", "A-Start-Uninstall"), ("post_uninstall", "A-Complete-Uninstall")):
                    native[field] = ["if (!$bucket) { $bucket = 'margin' }", ". $bucketsdir\\$bucket\\util\\_.ps1", call]
                self.assertTrue(validator.is_valid(native), [e.message for e in validator.iter_errors(native)])
                self.assertFalse(validator.is_valid(dict(native, link="relative\\data")))
                self.assertFalse(validator.is_valid(dict(native, unexpected=True)))
                self.assertTrue(validator.is_valid(dict(native, link="$dir\\config.ini")))
                self.assertTrue(validator.is_valid(dict(native, checkver={"github": {"channel": "latest"}})))

if __name__ == "__main__":
    unittest.main()
