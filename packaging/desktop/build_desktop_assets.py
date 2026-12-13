"""Generate Windows (.ico) and Linux (256x256 .png) icons from the 1024x1024 AppIcon."""

from __future__ import annotations

import struct
from pathlib import Path


def main() -> None:
    repo_root = Path(__file__).resolve().parents[2]
    src_png = (
        repo_root
        / "apps"
        / "ios"
        / "PodLocal"
        / "Assets.xcassets"
        / "AppIcon.appiconset"
        / "AppIcon.png"
    )
    dist_dir = repo_root / "dist"
    dist_dir.mkdir(parents=True, exist_ok=True)
    out_png = dist_dir / "podlocal-256.png"
    out_ico = dist_dir / "podlocal.ico"

    try:
        from PIL import Image

        with Image.open(src_png) as img:
            rgba = img.convert("RGBA")
            rgba.resize((256, 256), Image.Resampling.LANCZOS).save(out_png, format="PNG")
            rgba.save(
                out_ico,
                format="ICO",
                sizes=[(256, 256), (128, 128), (64, 64), (48, 48), (32, 32), (16, 16)],
            )
    except ImportError:
        # Pure-stdlib PNG-in-ICO fallback (Windows Vista+ natively supports PNG-encoded ICO entries)
        png_bytes = src_png.read_bytes()
        out_png.write_bytes(png_bytes)
        header = struct.pack("<HHH", 0, 1, 1)
        entry = struct.pack("<BBBBHHII", 0, 0, 0, 0, 1, 32, len(png_bytes), 6 + 16)
        out_ico.write_bytes(header + entry + png_bytes)

    print(f"Generated {out_png} and {out_ico}")


if __name__ == "__main__":
    main()
