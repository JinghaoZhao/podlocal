#!/usr/bin/env bash
set -euo pipefail

# Build a native double-clickable macOS PodLocal.app bundle (Apple Silicon / Universal)
# Usage:
#   bash packaging/macos/build_macos_app.sh [--zip] [--out-dir dist]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
OUT_DIR="${REPO_ROOT}/dist"
MAKE_ZIP=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --zip)
      MAKE_ZIP=1
      shift
      ;;
    --out-dir)
      OUT_DIR="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

VERSION="$(python3 - <<PY
import re
from pathlib import Path
text = Path("${REPO_ROOT}/pyproject.toml").read_text(encoding="utf-8")
m = re.search(r'^version\s*=\s*"([^"]+)"', text, re.MULTILINE)
print(m.group(1) if m else "0.4.0")
PY
)"

APP_DIR="${OUT_DIR}/PodLocal.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

# ----------------------------------------------------------------------------
# 1. Generate PodLocal.icns from assets/icon.svg
# ----------------------------------------------------------------------------
ICON_SVG="${REPO_ROOT}/assets/icon.svg"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

BASE_PNG="${TMP_DIR}/icon_1024.png"

render_svg_to_png() {
  if command -v rsvg-convert >/dev/null 2>&1; then
    rsvg-convert -w 1024 -h 1024 "${ICON_SVG}" -o "${BASE_PNG}"
    return 0
  fi

  local chrome="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
  if [[ -x "${chrome}" ]]; then
    cat > "${TMP_DIR}/icon.html" <<HTML
<!doctype html><html><body style="margin:0;padding:0;background:transparent;overflow:hidden;">
<img src="file://${ICON_SVG}" style="width:1024px;height:1024px;display:block;" />
</body></html>
HTML
    "${chrome}" --headless=new --disable-gpu --default-background-color=00000000 \
      --window-size=1024,1024 --screenshot="${BASE_PNG}" "file://${TMP_DIR}/icon.html" >/dev/null 2>&1
    if [[ -f "${BASE_PNG}" ]]; then
      return 0
    fi
  fi

  if command -v qlmanage >/dev/null 2>&1; then
    qlmanage -t -s 1024 -o "${TMP_DIR}" "${ICON_SVG}" >/dev/null 2>&1 || true
    if [[ -f "${TMP_DIR}/icon.svg.png" ]]; then
      mv "${TMP_DIR}/icon.svg.png" "${BASE_PNG}"
      return 0
    fi
  fi

  # Pure Python stdlib PNG fallback (512x512 crisp violet PodLocal waveform icon)
  python3 - "${BASE_PNG}" <<'PY'
import struct, sys, zlib

w, h = 512, 512
out_path = sys.argv[1]

def chunk(tag: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

bars = [
    (116, 216, 32, 80, 0.85),
    (176, 156, 32, 200, 0.95),
    (240, 108, 32, 296, 1.0),
    (304, 168, 32, 176, 0.95),
    (364, 216, 32, 80, 0.85),
]

rows = bytearray()
r_corner = 112
for y in range(h):
    rows.append(0)
    ty = y / (h - 1)
    for x in range(w):
        tx = x / (w - 1)
        # Rounded square alpha mask
        dx = max(0, r_corner - x, x - (w - 1 - r_corner))
        dy = max(0, r_corner - y, y - (h - 1 - r_corner))
        if dx * dx + dy * dy > r_corner * r_corner:
            rows.extend((0, 0, 0, 0))
            continue
        t = 0.5 * (tx + ty)
        r = int(109 * (1 - t) + 37 * t)
        g = int(40 * (1 - t) + 99 * t)
        b = int(217 * (1 - t) + 235 * t)
        a = 255
        for bx, by, bw, bh, alpha in bars:
            if bx <= x < bx + bw and by <= y < by + bh:
                r = int(r * (1 - alpha) + 255 * alpha)
                g = int(g * (1 - alpha) + 255 * alpha)
                b = int(b * (1 - alpha) + 255 * alpha)
                break
        rows.extend((r, g, b, a))

ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(rows), 6)) + chunk(b"IEND", b"")
with open(out_path, "wb") as f:
    f.write(png)
PY
}

if [[ -f "${ICON_SVG}" ]]; then
  render_svg_to_png
fi

if [[ -f "${BASE_PNG}" ]] && command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
  ICONSET="${TMP_DIR}/PodLocal.iconset"
  mkdir -p "${ICONSET}"
  for sz in 16 32 128 256 512; do
    sips -z "${sz}" "${sz}" "${BASE_PNG}" --out "${ICONSET}/icon_${sz}x${sz}.png" >/dev/null
    dbl=$((sz * 2))
    sips -z "${dbl}" "${dbl}" "${BASE_PNG}" --out "${ICONSET}/icon_${sz}x${sz}@2x.png" >/dev/null
  done
  iconutil -c icns "${ICONSET}" -o "${RESOURCES_DIR}/PodLocal.icns"
  echo "Generated ${RESOURCES_DIR}/PodLocal.icns"
fi

# ----------------------------------------------------------------------------
# 2. Write Info.plist
# ----------------------------------------------------------------------------
cat > "${CONTENTS_DIR}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>PodLocal</string>
  <key>CFBundleExecutable</key>
  <string>PodLocal</string>
  <key>CFBundleIconFile</key>
  <string>PodLocal.icns</string>
  <key>CFBundleIdentifier</key>
  <string>io.github.jinghaozhao.podlocal</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>PodLocal</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

# ----------------------------------------------------------------------------
# 3. Write Native macOS Launcher Script (double-click zero-terminal launch)
# ----------------------------------------------------------------------------
cat > "${MACOS_DIR}/PodLocal" <<'LAUNCHER'
#!/usr/bin/env bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:${HOME}/.local/bin:${HOME}/.cargo/bin:${PATH}"

HOST="${PODLOCAL_HOST:-127.0.0.1}"
PORT="${PODLOCAL_PORT:-8765}"
URL="http://${HOST}:${PORT}/"
HEALTH_URL="http://${HOST}:${PORT}/api/health"
DATA_DIR="${HOME}/Library/Application Support/PodLocal"
EPISODES_DIR="${PODLOCAL_EPISODES_DIR:-${DATA_DIR}/episodes}"
LOG_DIR="${HOME}/Library/Logs/PodLocal"
LOG_FILE="${LOG_DIR}/server.log"

mkdir -p "${EPISODES_DIR}" "${LOG_DIR}"

notify() {
  /usr/bin/osascript -e "display notification \"$1\" with title \"PodLocal\"" >/dev/null 2>&1 || true
}

alert_error() {
  /usr/bin/osascript -e "display alert \"PodLocal\" message \"$1\" as warning" >/dev/null 2>&1 || true
}

# If PodLocal is already running, focus/open the UI immediately
if /usr/bin/curl -fsS --max-time 1 "${HEALTH_URL}" >/dev/null 2>&1; then
  /usr/bin/open "${URL}"
  exit 0
fi

# Resolve installed podlocal binary or fall back to uvx zero-clone runner
PODLOCAL_BIN=""
if command -v podlocal >/dev/null 2>&1; then
  PODLOCAL_BIN="$(command -v podlocal)"
elif [[ -x "${HOME}/.local/bin/podlocal" ]]; then
  PODLOCAL_BIN="${HOME}/.local/bin/podlocal"
fi

if [[ -z "${PODLOCAL_BIN}" ]]; then
  if ! command -v uv >/dev/null 2>&1 && ! command -v uvx >/dev/null 2>&1; then
    if command -v brew >/dev/null 2>&1; then
      notify "Installing uv runtime via Homebrew (one-time setup)..."
      brew install uv >> "${LOG_FILE}" 2>&1 || true
    fi
  fi
fi

if [[ -n "${PODLOCAL_BIN}" ]]; then
  notify "Starting PodLocal Web UI..."
  nohup "${PODLOCAL_BIN}" ui --host "${HOST}" --port "${PORT}" --episodes-dir "${EPISODES_DIR}" --no-open >> "${LOG_FILE}" 2>&1 &
elif command -v uvx >/dev/null 2>&1; then
  notify "First launch: preparing PodLocal runtime (takes ~15-30s)..."
  nohup uvx --python 3.12 --from "git+https://github.com/JinghaoZhao/podlocal.git" \
    podlocal ui --host "${HOST}" --port "${PORT}" --episodes-dir "${EPISODES_DIR}" --no-open >> "${LOG_FILE}" 2>&1 &
else
  alert_error "PodLocal needs 'uv' (Python runtime) installed once. Install Homebrew + 'brew install uv' or run install.sh from https://github.com/JinghaoZhao/podlocal, then reopen PodLocal.app."
  /usr/bin/open "https://github.com/JinghaoZhao/podlocal#quick-start"
  exit 1
fi

# Wait up to 90 seconds (first launch may install Python wheels via uvx)
for _ in $(seq 1 180); do
  if /usr/bin/curl -fsS --max-time 1 "${HEALTH_URL}" >/dev/null 2>&1; then
    /usr/bin/open "${URL}"
    exit 0
  fi
  sleep 0.5
done

alert_error "PodLocal server took longer than expected to start. Check logs at ${LOG_FILE}."
/usr/bin/open -R "${LOG_FILE}"
exit 1
LAUNCHER

chmod +x "${MACOS_DIR}/PodLocal"
echo "Built ${APP_DIR} (v${VERSION})"

if [[ "${MAKE_ZIP}" -eq 1 ]]; then
  ZIP_PATH="${OUT_DIR}/PodLocal-macOS-AppleSilicon.zip"
  rm -f "${ZIP_PATH}"
  if command -v ditto >/dev/null 2>&1; then
    ditto -c -k --sequesterRsrc --keepParent "${APP_DIR}" "${ZIP_PATH}"
  else
    (cd "${OUT_DIR}" && zip -r -y "$(basename "${ZIP_PATH}")" "PodLocal.app" >/dev/null)
  fi
  echo "Packaged ${ZIP_PATH} ($(du -h "${ZIP_PATH}" | awk '{print $1}'))"
fi
