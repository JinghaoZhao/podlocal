#!/usr/bin/env bash
set -euo pipefail

# Build PodLocal-Linux-x86_64.deb and PodLocal-Linux-x86_64.AppImage from dist/PodLocal
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
DIST_DIR="${REPO_ROOT}/dist"
BUNDLE_DIR="${DIST_DIR}/PodLocal"
ICON_PNG="${DIST_DIR}/podlocal-256.png"

VERSION="$(python3 - <<PY
import re
from pathlib import Path
m = re.search(r'^version\s*=\s*"([^"]+)"', Path("${REPO_ROOT}/pyproject.toml").read_text(), re.M)
print(m.group(1) if m else "0.6.0")
PY
)"

if [[ ! -x "${BUNDLE_DIR}/PodLocal" ]]; then
  echo "Missing PyInstaller output at ${BUNDLE_DIR}/PodLocal" >&2
  exit 1
fi

# ----------------------------------------------------------------------------
# 1. Build Debian package (.deb)
# ----------------------------------------------------------------------------
DEB_ROOT="${DIST_DIR}/deb-pkg"
rm -rf "${DEB_ROOT}"
mkdir -p "${DEB_ROOT}/DEBIAN" \
  "${DEB_ROOT}/opt/podlocal" \
  "${DEB_ROOT}/usr/bin" \
  "${DEB_ROOT}/usr/share/applications" \
  "${DEB_ROOT}/usr/share/icons/hicolor/256x256/apps"

cp -a "${BUNDLE_DIR}/." "${DEB_ROOT}/opt/podlocal/"
cat > "${DEB_ROOT}/usr/bin/podlocal-desktop" <<'EOF'
#!/usr/bin/env bash
exec /opt/podlocal/PodLocal "$@"
EOF
chmod 755 "${DEB_ROOT}/usr/bin/podlocal-desktop"

if [[ -f "${ICON_PNG}" ]]; then
  cp "${ICON_PNG}" "${DEB_ROOT}/usr/share/icons/hicolor/256x256/apps/podlocal.png"
fi

cat > "${DEB_ROOT}/usr/share/applications/podlocal.desktop" <<'EOF'
[Desktop Entry]
Name=PodLocal
Comment=Open-source local-first AI podcast client & knowledge base
Exec=/usr/bin/podlocal-desktop
Icon=podlocal
Terminal=false
Type=Application
Categories=AudioVideo;Audio;Education;Utility;
StartupWMClass=PodLocal
EOF

cat > "${DEB_ROOT}/DEBIAN/control" <<EOF
Package: podlocal
Version: ${VERSION}
Section: sound
Priority: optional
Architecture: amd64
Maintainer: Jinghao Zhao <https://github.com/JinghaoZhao/podlocal>
Depends: libgl1, libxkbcommon-x11-0, libnss3
Description: Open-source local-first AI podcast client and knowledge base
 Standalone desktop application for local podcast transcription, bilingual
 notes, cross-episode Ask Your Library search, and 11 PKM exports.
EOF

dpkg-deb --build --root-owner-group "${DEB_ROOT}" "${DIST_DIR}/PodLocal-Linux-x86_64.deb"
rm -rf "${DEB_ROOT}"

# ----------------------------------------------------------------------------
# 2. Build portable AppImage
# ----------------------------------------------------------------------------
APPDIR="${DIST_DIR}/PodLocal.AppDir"
rm -rf "${APPDIR}"
mkdir -p "${APPDIR}/usr/bin" \
  "${APPDIR}/usr/lib" \
  "${APPDIR}/usr/share/applications" \
  "${APPDIR}/usr/share/metainfo" \
  "${APPDIR}/usr/share/icons/hicolor/256x256/apps"

cp -a "${BUNDLE_DIR}/." "${APPDIR}/usr/bin/"

# Bundle Qt6 xcb helper libraries so the AppImage runs on minimal Linux distros
# without requiring host libxcb-cursor0 / GTK / WebKit2 packages.
for pattern in \
  "libxcb-cursor.so*" \
  "libxcb-icccm.so*" \
  "libxcb-image.so*" \
  "libxcb-keysyms.so*" \
  "libxcb-render-util.so*" \
  "libxcb-shape.so*" \
  "libxcb-xinerama.so*" \
  "libxcb-xkb.so*" \
  "libxkbcommon-x11.so*" \
  "libxkbcommon.so*"; do
  find /usr/lib/x86_64-linux-gnu -maxdepth 1 -name "${pattern}" -exec cp -a {} "${APPDIR}/usr/lib/" \; 2>/dev/null || true
done

cat > "${APPDIR}/AppRun" <<'EOF'
#!/usr/bin/env bash
HERE="$(dirname "$(readlink -f "${0}")")"
export LD_LIBRARY_PATH="${HERE}/usr/lib:${LD_LIBRARY_PATH:-}"
exec "${HERE}/usr/bin/PodLocal" "$@"
EOF
chmod 755 "${APPDIR}/AppRun"

if [[ -f "${ICON_PNG}" ]]; then
  cp "${ICON_PNG}" "${APPDIR}/podlocal.png"
  cp "${ICON_PNG}" "${APPDIR}/usr/share/icons/hicolor/256x256/apps/podlocal.png"
fi

cat > "${APPDIR}/podlocal.desktop" <<'EOF'
[Desktop Entry]
Name=PodLocal
Comment=Open-source local-first AI podcast client and knowledge base
Exec=PodLocal
Icon=podlocal
Terminal=false
Type=Application
Categories=AudioVideo;Audio;
EOF
cp "${APPDIR}/podlocal.desktop" "${APPDIR}/usr/share/applications/podlocal.desktop"

cat > "${APPDIR}/usr/share/metainfo/io.github.jinghaozhao.podlocal.appdata.xml" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<component type="desktop-application">
  <id>io.github.jinghaozhao.podlocal</id>
  <metadata_license>MIT</metadata_license>
  <project_license>MIT</project_license>
  <name>PodLocal</name>
  <summary>Open-source local-first AI podcast client and knowledge base</summary>
  <description>
    <p>PodLocal is a free, private, open-source AI podcast player, transcriber, and knowledge base. Turn long episodes into structured summaries, bilingual transcripts, clickable timestamped Q&amp;A, and exports for Obsidian, Notion, Readwise, Anki, Logseq, and Tana.</p>
  </description>
  <launchable type="desktop-id">podlocal.desktop</launchable>
  <content_rating type="oars-1.1"/>
  <url type="homepage">https://podlocal.madvincent.app</url>
  <url type="bugtracker">https://github.com/JinghaoZhao/podlocal/issues</url>
  <screenshots>
    <screenshot type="default">
      <image>https://raw.githubusercontent.com/JinghaoZhao/podlocal/main/assets/webui-reader.png</image>
    </screenshot>
  </screenshots>
  <releases>
    <release version="${VERSION}" date="$(date -u +%Y-%m-%d)"/>
  </releases>
</component>
EOF

APPIMAGETOOL="${DIST_DIR}/appimagetool-x86_64.AppImage"
if [[ ! -x "${APPIMAGETOOL}" ]]; then
  curl -fsSL "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage" -o "${APPIMAGETOOL}"
  chmod +x "${APPIMAGETOOL}"
fi

UPDATE_ARGS=()
if command -v zsyncmake >/dev/null 2>&1; then
  UPDATE_ARGS=(-u "gh-releases-zsync|JinghaoZhao|podlocal|latest|PodLocal-*x86_64.AppImage.zsync")
fi

(
  cd "${DIST_DIR}"
  ARCH=x86_64 "${APPIMAGETOOL}" --appimage-extract-and-run "${UPDATE_ARGS[@]}" "${APPDIR}" "${DIST_DIR}/PodLocal-x86_64.AppImage"
)
rm -rf "${APPDIR}" "${APPIMAGETOOL}"
ls -lh "${DIST_DIR}/PodLocal-Linux-x86_64.deb" "${DIST_DIR}/PodLocal-x86_64.AppImage"*
