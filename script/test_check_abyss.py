import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from check_abyss import ROOT, compare, report_issues


class AbyssCheckTests(unittest.TestCase):
    def test_only_active_full_ids_case_insensitive(self):
        with tempfile.TemporaryDirectory() as tmp:
            archive = Path(tmp) / "snapshot.tar.gz"
            with tarfile.open(archive, "w:gz") as out:
                for name in ("bucket/a/A/A.Tool.json", "deprecated/A.Old.json"):
                    out.addfile(tarfile.TarInfo("abyss-main-sha/" + name))
            local = [ROOT / "bucket" / name for name in ("a.tool.json", "A.Tool.Dev.json", "A.Old.json")]
            self.assertEqual(compare(archive, local), {"bucket/a.tool.json": "bucket/a/A/A.Tool.json"})
            archive.write_bytes(b"invalid")
            with self.assertRaises(tarfile.ReadError):
                compare(archive, local)

    @patch.dict("os.environ", GITHUB_REPOSITORY="example/bucket", GITHUB_SHA="abc")
    @patch("subprocess.run")
    @patch("subprocess.check_output")
    def test_one_issue_per_id_across_runs(self, read, post):
        read.return_value = "<!-- margin-abyss:a.old -->"
        matches = {"bucket/A.Old.json": "bucket/A.Old.json", "bucket/A.New.json": "bucket/A.New.json"}
        report_issues(matches)
        post.assert_called_once()
        body = post.call_args.args[0][-1]
        self.assertIn("<!-- margin-abyss:a.new -->", body)
        self.assertIn("/blob/abc/bucket/A.New.json", body)
        read.return_value += body
        report_issues(matches)
        post.assert_called_once()
