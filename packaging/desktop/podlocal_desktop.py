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

    server = create_server(
        episodes_dir=episodes_dir,
        host="127.0.0.1",
        port=port,
        demo=False,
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
                "--no-sandbox --disable-gpu --disable-dev-shm-usage",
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

            deadline = time.monotonic() + 8.0
            while time.monotonic() < deadline:
                try:
                    info = window.evaluate_js(
                        "({title: document.title || '', ready: document.readyState || '', "
                        "text_len: ((document.body && document.body.innerText) || '').trim().length})"
                    )
                    if isinstance(info, dict) and int(info.get("text_len") or 0) > 20:
                        Path(smoke_dom_out).write_text(_json.dumps(info), encoding="utf-8")
                        return
                except Exception:
                    pass
                time.sleep(0.25)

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
