import io
import json
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "_scripts"))

import lifecycle  # noqa: E402


DESCRIPTOR = """\
[apis.buildpack]
deprecated = []
supported = ["0.8", "0.11"]
[apis.platform]
deprecated = ["0.7"]
supported = ["0.9", "0.14"]
[api]
platform = "0.7"
buildpack = "0.7"
[lifecycle]
version = "0.20.18"
"""


class LifecycleMetadataTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(self._cleanup)

    def _cleanup(self):
        import shutil
        shutil.rmtree(self.tmp, ignore_errors=True)

    def archive(self, name="lifecycle.toml", contents=DESCRIPTOR):
        path = self.tmp / "lifecycle.tgz"
        with tarfile.open(path, "w:gz") as tar:
            data = contents.encode()
            info = tarfile.TarInfo(name)
            info.size = len(data)
            tar.addfile(info, io.BytesIO(data))
        return path

    def test_metadata_comes_from_release_descriptor(self):
        lines = lifecycle.metadata_lines(self.archive())

        self.assertEqual(lines[0], "0.20.18")
        self.assertEqual(json.loads(lines[1]), {
            "buildpack": {"deprecated": [], "supported": ["0.8", "0.11"]},
            "platform": {"deprecated": ["0.7"], "supported": ["0.9", "0.14"]},
        })
        self.assertEqual(json.loads(lines[2]), {
            "lifecycle": {"version": "0.20.18"},
            "api": {"buildpack": "0.8", "platform": "0.9"},
        })
        self.assertNotIn(" ", lines[1])
        self.assertNotIn(" ", lines[2])

    def test_missing_release_descriptor_is_an_error(self):
        with self.assertRaisesRegex(ValueError, "lifecycle.toml"):
            lifecycle.metadata_lines(self.archive(name="other.toml"))

    def test_metadata_cli_prints_the_same_three_lines(self):
        archive = self.archive()
        result = subprocess.run(
            [sys.executable, str(REPO_ROOT / "_scripts" / "lifecycle.py"), "metadata", str(archive)],
            check=True,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.stdout.splitlines(), list(lifecycle.metadata_lines(archive)))


if __name__ == "__main__":
    unittest.main()
