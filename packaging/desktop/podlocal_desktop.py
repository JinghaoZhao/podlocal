"""Standalone native-window desktop launcher for PodLocal (Windows & Linux).

Starts PodLocal's embedded local server on localhost and renders the full UI
inside a native OS WebView window (Edge WebView2 on Windows, WebKitGTK on Linux)
via pywebview — never opens an external browser tab.
"""

from __future__ import annotations

import os
import socket
import sys
import threading
import time
import urllib.request
from pathlib import Path


def _pick_free_port(preferred: int = 8765) -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        try:
            s.bind(("127.0.0.1", preferred))
            return int(s.getsockname()[1])
        except OSError:
            s.bind(("127.0.0.1", 0))
            return int(s.getsockname()[1])


def _default_episodes_dir() -> Path:
    env_dir = os.environ.get("PODLOCAL_EPISODES_DIR")
    if env_dir:
        return Path(env_dir).expanduser().resolve()
    if sys.platform == "win32":
        base = Path(os.environ.get("LOCALAPPDATA") or Path.home() / "AppData" / "Local")
        return (base / "PodLocal" / "episodes").resolve()
    xdg_data = os.environ.get("XDG_DATA_HOME")
    base = Path(xdg_data).expanduser() if xdg_data else (Path.home() / ".local" / "share")
    return (base / "podlocal" / "episodes").resolve()


def _wait_for_health(url: str, timeout_s: float = 15.0) -> bool:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        try:
            with urllib.request.urlopen(f"{url}/api/health", timeout=1.5) as resp:
                if resp.status == 200:
                    return True
        except Exception:
            time.sleep(0.1)
    return False


SMOKE_DOM_PROBE_JS = (
    "(() => {"
    " const shell = document.getElementById('app-shell');"
    " const cssToken = (window.getComputedStyle(document.documentElement)"
    ".getPropertyValue('--bg-app') || '').trim();"
    " const bodyText = ((document.body && document.body.innerText) || '').trim();"
    " return {"
    "   title: document.title || '',"
    "   ready: document.readyState || '',"
    "   app_ready: Boolean(shell && shell.dataset && shell.dataset.podlocalReady === 'true'),"
    "   shell_controls: Boolean(document.getElementById('global-search-input')"
    " && document.getElementById('add-podcast-btn')),"
    "   css_loaded: Boolean(cssToken.length > 0 && document.styleSheets && document.styleSheets.length > 0),"
    "   has_api_error: bodyText.includes('Failed to connect to PodLocal API'),"
    "   text_len: bodyText.length"
    " };"
    "})()"
)

_FATAL_SMOKE_STDERR_PATTERNS = (
    "cannot open shared object file",
    "undefined symbol:",
    "version `glibc_",
    "namespace webkit2 not available",
    "failed to load python shared library",
    "render process exited with code",
)


def validate_smoke_dom_info(info: object) -> tuple[bool, str]:
    """Validate in-renderer DOM & CSS readiness beyond raw text length."""
    if not isinstance(info, dict):
        return False, f"expected dict from evaluate_js, got {type(info).__name__}"
    if info.get("has_api_error"):
        return False, f"UI rendered API error banner: {info}"
    if not info.get("app_ready"):
        return False, f"app-shell sentinel data-podlocal-ready!='true': {info}"
    if not info.get("shell_controls"):
        return False, f"core app controls missing from DOM: {info}"
    if not info.get("css_loaded"):
        return False, f"stylesheet / --bg-app CSS custom property not applied: {info}"
    if int(info.get("text_len") or 0) <= 20:
        return False, f"rendered text_len <= 20: {info}"
    return True, "ok"


def scan_smoke_stderr(stderr_text: str) -> list[str]:
    """Return lines from smoke-test stderr indicating missing shared libs or ABI leaks."""
    hits: list[str] = []
    for raw_line in (stderr_text or "").splitlines():
        lowered = raw_line.lower()
        # Chromium/QtWebEngine under headless --disable-gpu probes optional dlopen("vulkan")
        if "cannot load library vulkan" in lowered or "failed to load vulkan" in lowered:
            continue
        if any(pat in lowered for pat in _FATAL_SMOKE_STDERR_PATTERNS):
            hits.append(raw_line.strip())
    return hits


def main() -> int:
    # Ensure bundled src is importable when running from source or PyInstaller
    if getattr(sys, "frozen", False) and hasattr(sys, "_MEIPASS"):
        bundle_root = Path(sys._MEIPASS)
    else:
        bundle_root = Path(__file__).resolve().parents[2]
        src_dir = bundle_root / "src"
        if src_dir.is_dir() and str(src_dir) not in sys.path:
            sys.path.insert(0, str(src_dir))

    from podcast_pipeline.web.server import create_server

    episodes_dir = _default_episodes_dir()
    episodes_dir.mkdir(parents=True, exist_ok=True)
    port = _pick_free_port(8765)
    url = f"http://127.0.0.1:{port}"

    # Standalone desktop WebView binds strictly to 127.0.0.1; pass api_token=""
    # so an ambient PODLOCAL_API_TOKEN env var never blocks the embedded window.
    server = create_server(
        episodes_dir=episodes_dir,
        host="127.0.0.1",
        port=port,
        demo=False,
        api_token="",
    )
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()

    _wait_for_health(url, timeout_s=15.0)

    try:
        if sys.platform.startswith("linux"):
            # Use bundled Qt6 WebEngine on Linux so AppImage/.deb never depends on host GTK/WebKit2
            os.environ.setdefault("PYWEBVIEW_GUI", "qt")
            os.environ.setdefault("QTWEBENGINE_DISABLE_SANDBOX", "1")
            os.environ.setdefault(
                "QTWEBENGINE_CHROMIUM_FLAGS",
                "--no-sandbox --disable-gpu --disable-vulkan --disable-dev-shm-usage",
            )

        import webview

        window = webview.create_window(
            title="PodLocal",
            url=url,
            width=1280,
            height=840,
            min_size=(920, 640),
            text_select=True,
        )
        smoke_dom_out = os.environ.get("PODLOCAL_SMOKE_DOM_OUT", "").strip()

        def _smoke_dom_probe() -> None:
            import json as _json

            last_info: object = None
            deadline = time.monotonic() + 8.0
            while time.monotonic() < deadline:
                try:
                    info = window.evaluate_js(SMOKE_DOM_PROBE_JS)
                    if isinstance(info, dict):
                        last_info = info
                        ok, _reason = validate_smoke_dom_info(info)
                        if ok:
                            Path(smoke_dom_out).write_text(_json.dumps(info), encoding="utf-8")
                            return
                except Exception:
                    pass
                time.sleep(0.25)
            if isinstance(last_info, dict):
                Path(smoke_dom_out).write_text(_json.dumps(last_info), encoding="utf-8")

        start_kwargs: dict = {"debug": False}
        if sys.platform.startswith("linux"):
            start_kwargs["gui"] = "qt"
        if smoke_dom_out:
            start_kwargs["func"] = _smoke_dom_probe
        webview.start(**start_kwargs)
        _ = window
    finally:
        try:
            server.shutdown()
            server.server_close()
        except Exception:
            pass

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
