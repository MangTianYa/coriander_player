#!/usr/bin/env bash
# 将 Flutter Linux release bundle 打包为通用 AppImage（适配所有主流 Linux 发行版）
set -euo pipefail

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
  VERSION=$(sed -n 's/^version:[[:space:]]*\([^+]*\).*/\1/p' pubspec.yaml | head -n1)
fi
ARCH="${2:-x64}"
case "$ARCH" in
  x64|x86_64|amd64)
    APPIMAGE_ARCH="x86_64"
    FLUTTER_ARCH="x64"
    ;;
  arm64|aarch64)
    APPIMAGE_ARCH="aarch64"
    FLUTTER_ARCH="arm64"
    ;;
  *)
    echo "Unsupported architecture: $ARCH" >&2
    exit 1
    ;;
esac

BUNDLE_DIR="build/linux/${FLUTTER_ARCH}/release/bundle"
if [ ! -x "${BUNDLE_DIR}/coriander_player" ]; then
  echo "Error: Linux release bundle not found at ${BUNDLE_DIR}" >&2
  exit 1
fi

APPDIR="build/linux_appimage_pkg/CorianderPlayer.AppDir"
rm -rf "$APPDIR"
mkdir -p \
  "${APPDIR}/opt/coriander_player" \
  "${APPDIR}/usr/share/applications" \
  "${APPDIR}/usr/share/icons/hicolor/256x256/apps" \
  dist

cp -a "${BUNDLE_DIR}/." "${APPDIR}/opt/coriander_player/"
chmod 0755 "${APPDIR}/opt/coriander_player/coriander_player"

cp linux/assets/coriander_player.png "${APPDIR}/coriander_player.png"
cp linux/assets/coriander_player.png \
  "${APPDIR}/usr/share/icons/hicolor/256x256/apps/coriander_player.png"
ln -sf coriander_player.png "${APPDIR}/.DirIcon"

sed "s|^Exec=.*|Exec=coriander_player %U|" \
  linux/assets/coriander_player.desktop \
  > "${APPDIR}/com.mangtianya.coriander_player.desktop"
cp "${APPDIR}/com.mangtianya.coriander_player.desktop" \
  "${APPDIR}/usr/share/applications/com.mangtianya.coriander_player.desktop"

cat > "${APPDIR}/AppRun" <<'EOF'
#!/usr/bin/env sh
HERE="$(dirname "$(readlink -f "$0")")"
exec "${HERE}/opt/coriander_player/coriander_player" "$@"
EOF
chmod 0755 "${APPDIR}/AppRun"

APPIMAGETOOL="${APPIMAGETOOL:-}"
if [ -z "$APPIMAGETOOL" ]; then
  if command -v appimagetool >/dev/null 2>&1; then
    APPIMAGETOOL="$(command -v appimagetool)"
  else
    TOOLS_DIR="build/linux_tools"
    mkdir -p "$TOOLS_DIR"
    APPIMAGETOOL="${TOOLS_DIR}/appimagetool-${APPIMAGE_ARCH}.AppImage"
    if [ ! -x "$APPIMAGETOOL" ]; then
      URL="https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-${APPIMAGE_ARCH}.AppImage"
      echo "Downloading ${URL}"
      curl -fL --retry 3 --retry-delay 2 -o "$APPIMAGETOOL" "$URL"
      chmod +x "$APPIMAGETOOL"
    fi
  fi
fi

OUT_APPIMAGE="dist/coriander_player-${VERSION}-linux-${APPIMAGE_ARCH}.AppImage"
rm -f "$OUT_APPIMAGE"
ARCH="$APPIMAGE_ARCH" APPIMAGE_EXTRACT_AND_RUN=1 \
  "$APPIMAGETOOL" --no-appstream "$APPDIR" "$OUT_APPIMAGE"
chmod 0755 "$OUT_APPIMAGE"
ls -lh "$OUT_APPIMAGE"
