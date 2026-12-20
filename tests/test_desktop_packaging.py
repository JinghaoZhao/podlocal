"""Tests for standalone desktop packaging helpers (Windows/Linux/macOS)."""

from __future__ import annotations

import importlib.util
import subprocess
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]


class DesktopPackagingTests(unittest.TestCase):
    def test_desktop_launcher_helpers_import_and_pick_port(self) -> None:
        script = REPO_ROOT / "packaging" / "desktop" / "podlocal_desktop.py"
        self.assertTrue(script.is_file())
        spec = importlib.util.spec_from_file_location("podlocal_desktop", script)
        assert spec and spec.loader
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        port = mod._pick_free_port(0)
        self.assertIsInstance(port, int)
        self.assertGreater(port, 0)
        ep_dir = mod._default_episodes_dir()
        self.assertTrue(str(ep_dir).endswith("episodes"))

    def test_packaging_shell_scripts_have_valid_bash_syntax(self) -> None:
        for rel in (
            "packaging/macos/build_macos_dmg.sh",
            "packaging/desktop/build_linux_packages.sh",
        ):
            path = REPO_ROOT / rel
            self.assertTrue(path.is_file(), f"Missing {rel}")
            res = subprocess.run(["bash", "-n", str(path)], capture_output=True, text=True)
            self.assertEqual(res.returncode, 0, res.stderr)

    def test_inno_setup_script_exists(self) -> None:
        iss = REPO_ROOT / "packaging" / "desktop" / "installer.iss"
        text = iss.read_text(encoding="utf-8")
        self.assertIn("PodLocal-Windows-x64-Setup", text)
        self.assertIn("PodLocal.exe", text)

    def test_smoke_dom_and_stderr_validators_catch_false_greens(self) -> None:
        script = REPO_ROOT / "packaging" / "desktop" / "podlocal_desktop.py"
        spec = importlib.util.spec_from_file_location("podlocal_desktop", script)
        assert spec and spec.loader
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)

        healthy = {
            "title": "PodLocal — Open-Source Local Podwise",
            "ready": "complete",
            "app_ready": True,
            "shell_controls": True,
            "css_loaded": True,
            "has_api_error": False,
            "text_len": 148,
        }
        ok, reason = mod.validate_smoke_dom_info(healthy)
        self.assertTrue(ok, reason)

        # Broken CSS or API error banner has plenty of text + contrast, must fail!
        broken_css = dict(healthy, css_loaded=False)
        self.assertFalse(mod.validate_smoke_dom_info(broken_css)[0])

        api_error = dict(healthy, app_ready=False, has_api_error=True, text_len=82)
        self.assertFalse(mod.validate_smoke_dom_info(api_error)[0])

        stderr_sample = (
            "Qt warning: harmless font fallback\n"
            "Failed to load vulkan: Cannot load library vulkan: vulkan: cannot open shared object file: No such file or directory\n"
            "error while loading shared libraries: libxcb-cursor.so.0: cannot open shared object file\n"
            "/lib/x86_64-linux-gnu/libm.so.6: version `GLIBC_2.38' not found\n"
        )
        hits = mod.scan_smoke_stderr(stderr_sample)
        self.assertEqual(len(hits), 2)
        self.assertEqual(mod.scan_smoke_stderr("normal startup log\n"), [])


if __name__ == "__main__":
    unittest.main()
