#!/usr/bin/env bash
# 将 Flutter Linux release bundle 打包为 Debian/Ubuntu .deb 安装包
set -euo pipefail

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
  VERSION=$(sed -n 's/^version:[[:space:]]*\([^+]*\).*/\1/p' pubspec.yaml | head -n1)
fi
ARCH="${2:-x64}"
case "$ARCH" in
  x64|x86_64|amd64)
    DEB_ARCH="amd64"
    FLUTTER_ARCH="x64"
    ;;
  arm64|aarch64)
    DEB_ARCH="arm64"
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

PKG_ROOT="build/linux_deb_pkg/coriander_player_${VERSION}_${DEB_ARCH}"
rm -rf "$PKG_ROOT"
mkdir -p \
  "${PKG_ROOT}/DEBIAN" \
  "${PKG_ROOT}/opt/coriander_player" \
  "${PKG_ROOT}/usr/bin" \
  "${PKG_ROOT}/usr/share/applications" \
  "${PKG_ROOT}/usr/share/icons/hicolor/256x256/apps" \
  "${PKG_ROOT}/usr/share/pixmaps" \
  dist

cp -a "${BUNDLE_DIR}/." "${PKG_ROOT}/opt/coriander_player/"
chmod 0755 "${PKG_ROOT}/opt/coriander_player/coriander_player"
ln -s /opt/coriander_player/coriander_player "${PKG_ROOT}/usr/bin/coriander_player"

cp linux/assets/coriander_player.png \
  "${PKG_ROOT}/usr/share/icons/hicolor/256x256/apps/coriander_player.png"
cp linux/assets/coriander_player.png \
  "${PKG_ROOT}/usr/share/pixmaps/coriander_player.png"
sed "s|^Exec=.*|Exec=/usr/bin/coriander_player %U|" \
  linux/assets/coriander_player.desktop \
  > "${PKG_ROOT}/usr/share/applications/com.mangtianya.coriander_player.desktop"

INSTALLED_KB=$(du -sk "${PKG_ROOT}/opt" "${PKG_ROOT}/usr" | awk '{sum+=$1} END {print sum}')

cat > "${PKG_ROOT}/DEBIAN/control" <<EOF
Package: coriander-player
Version: ${VERSION}
Section: sound
Priority: optional
Architecture: ${DEB_ARCH}
Installed-Size: ${INSTALLED_KB}
Maintainer: MangTianYa <MangTianYa@users.noreply.github.com>
Homepage: https://github.com/MangTianYa/coriander_player
Depends: libgtk-3-0t64 | libgtk-3-0, libasound2t64 | libasound2, liblzma5, libstdc++6, libc6
Recommends: xdg-utils, libglib2.0-bin
Description: Cross-platform high-resolution local & Jellyfin music player
 Coriander Player built with Flutter (Mochi Material 3 Expressive), Rust,
 and Un4seen BASS audio engine with PipeWire/PulseAudio shared output and
 ALSA hardware direct exclusive mode.
EOF

cat > "${PKG_ROOT}/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
EOF
chmod 0755 "${PKG_ROOT}/DEBIAN/postinst"

cat > "${PKG_ROOT}/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
EOF
chmod 0755 "${PKG_ROOT}/DEBIAN/postrm"

OUT_DEB="dist/coriander_player-${VERSION}-linux-${DEB_ARCH}.deb"
dpkg-deb --build --root-owner-group "$PKG_ROOT" "$OUT_DEB"
ls -lh "$OUT_DEB"
