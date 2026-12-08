import io
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "_scripts"))

import utils  # noqa: E402


def capture(func):
    buf = io.StringIO()
    with redirect_stdout(buf):
        func()
    return buf.getvalue().strip()


def run_toml(src, dst):
    with mock.patch.object(sys, "argv", ["utils.py", "toml", src, dst]):
        utils.toml()


class ArchTest(unittest.TestCase):
    def test_x86_64_maps_to_amd64(self):
        with mock.patch("platform.machine", return_value="x86_64"):
            self.assertEqual(capture(utils.arch), "amd64")

    def test_aarch64_maps_to_arm64(self):
        with mock.patch("platform.machine", return_value="aarch64"):
            self.assertEqual(capture(utils.arch), "arm64")

    def test_i686_i386_x86_map_to_386(self):
        for machine in ("i686", "i386", "x86"):
            with self.subTest(machine=machine):
                with mock.patch("platform.machine", return_value=machine):
                    self.assertEqual(capture(utils.arch), "386")

    def test_unknown_machine_prints_none(self):
        with mock.patch("platform.machine", return_value="riscv64"):
            self.assertEqual(capture(utils.arch), "None")


class PlatformTest(unittest.TestCase):
    def test_prints_sys_platform(self):
        self.assertEqual(capture(utils.platform), sys.platform)


class TomlTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(self._cleanup)
        self.tpl = self.tmp / "in.toml"
        self.out = self.tmp / "out.toml"

    def _cleanup(self):
        import shutil
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_renders_env_placeholders(self):
        self.tpl.write_text('id = "{STACK_ID}"\napi = "{BUILDPACK_API}"\n')
        env = {"STACK_ID": "drycc-test", "BUILDPACK_API": "0.11", "PATH": os.environ["PATH"]}
        with mock.patch.dict(os.environ, env, clear=True):
            run_toml(str(self.tpl), str(self.out))
        self.assertEqual(self.out.read_text(), 'id = "drycc-test"\napi = "0.11"\n')

    def test_missing_env_raises_key_error(self):
        # locks current behavior: str.format(**os.environ) KeyError
        self.tpl.write_text('x = "{NOT_SET_12345}"\n')
        with mock.patch.dict(os.environ, {}, clear=True):
            with self.assertRaises(KeyError):
                run_toml(str(self.tpl), str(self.out))


class DispatchTest(unittest.TestCase):
    """utils.py __main__ uses eval("%s()" % sys.argv[1]) — pin its rough edges."""

    def test_unknown_command_raises_name_error(self):
        import runpy
        with mock.patch.object(sys, "argv", ["utils.py", "nope"]):
            with self.assertRaises(NameError):
                runpy.run_path(str(REPO_ROOT / "_scripts" / "utils.py"), run_name="__main__")

    def test_no_args_raises_index_error(self):
        import runpy
        with mock.patch.object(sys, "argv", ["utils.py"]):
            with self.assertRaises(IndexError):
                runpy.run_path(str(REPO_ROOT / "_scripts" / "utils.py"), run_name="__main__")


if __name__ == "__main__":
    unittest.main()
