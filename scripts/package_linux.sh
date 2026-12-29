#!/usr/bin/env bash
# 将 Flutter Linux release bundle 打包为便携 tar.gz（内含桌面入口、图标与用户态安装脚本）
set -euo pipefail

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
  VERSION=$(sed -n 's/^version:[[:space:]]*\([^+]*\).*/\1/p' pubspec.yaml | head -n1)
fi
ARCH="${2:-x64}"
BUNDLE_DIR="build/linux/${ARCH}/release/bundle"

if [ ! -x "${BUNDLE_DIR}/coriander_player" ]; then
  echo "Error: Linux release bundle not found at ${BUNDLE_DIR}" >&2
  exit 1
fi

STAGE_ROOT="build/linux_pkg/coriander_player-${VERSION}-linux-${ARCH}"
rm -rf "$STAGE_ROOT"
mkdir -p "$STAGE_ROOT" dist

cp -a "${BUNDLE_DIR}/." "$STAGE_ROOT/"
cp linux/assets/coriander_player.desktop "$STAGE_ROOT/"
cp linux/assets/coriander_player.png "$STAGE_ROOT/"

cat > "${STAGE_ROOT}/install.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${HOME}/.local/share/coriander_player_app"
BIN_DIR="${HOME}/.local/bin"
DESKTOP_DIR="${HOME}/.local/share/applications"
ICON_DIR="${HOME}/.local/share/icons/hicolor/256x256/apps"

mkdir -p "$APP_DIR" "$BIN_DIR" "$DESKTOP_DIR" "$ICON_DIR"
rm -rf "${APP_DIR:?}/"*
cp -a "${SCRIPT_DIR}/." "$APP_DIR/"
ln -sf "${APP_DIR}/coriander_player" "${BIN_DIR}/coriander_player"
cp "${SCRIPT_DIR}/coriander_player.png" "${ICON_DIR}/coriander_player.png"
sed "s|^Exec=.*|Exec=${APP_DIR}/coriander_player %U|" \
  "${SCRIPT_DIR}/coriander_player.desktop" \
  > "${DESKTOP_DIR}/com.mangtianya.coriander_player.desktop"

echo "已安装 Coriander Player 到 ${APP_DIR}"
echo "可直接从应用菜单启动，或运行 ${BIN_DIR}/coriander_player"
EOF
chmod +x "${STAGE_ROOT}/install.sh"

OUT_TAR="dist/coriander_player-${VERSION}-linux-${ARCH}.tar.gz"
tar -C "build/linux_pkg" -czf "$OUT_TAR" "coriander_player-${VERSION}-linux-${ARCH}"
ls -lh "$OUT_TAR"
