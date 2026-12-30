#!/usr/bin/env bash
# 将 Flutter Linux release bundle 打包为 Fedora / RHEL / openSUSE 通用 .rpm 安装包
set -euo pipefail

VERSION="${1:-}"
if [ -z "$VERSION" ]; then
  VERSION=$(sed -n 's/^version:[[:space:]]*\([^+]*\).*/\1/p' pubspec.yaml | head -n1)
fi
ARCH="${2:-x64}"
case "$ARCH" in
  x64|x86_64|amd64)
    RPM_ARCH="x86_64"
    FLUTTER_ARCH="x64"
    SONAME_SUFFIX="()(64bit)"
    ;;
  arm64|aarch64)
    RPM_ARCH="aarch64"
    FLUTTER_ARCH="arm64"
    SONAME_SUFFIX="()(64bit)"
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

if ! command -v rpmbuild >/dev/null 2>&1; then
  echo "Error: rpmbuild not found (install package 'rpm' first)" >&2
  exit 1
fi

# RPM Version 字段不支持连字符，替换为波浪号（如 1.6.69-beta -> 1.6.69~beta）
RPM_VERSION="${VERSION//-/\~}"
ABS_ROOT="$(pwd)"
RPM_TOP="${ABS_ROOT}/build/linux_rpm_pkg"
rm -rf "$RPM_TOP"
mkdir -p "${RPM_TOP}/BUILD" "${RPM_TOP}/RPMS" "${RPM_TOP}/SOURCES" "${RPM_TOP}/SPECS" "${RPM_TOP}/SRPMS" dist

SPEC_FILE="${RPM_TOP}/SPECS/coriander-player.spec"
cat > "$SPEC_FILE" <<EOF
%define _build_id_links none
%define debug_package %{nil}
%define __strip /bin/true

Name:           coriander-player
Version:        ${RPM_VERSION}
Release:        1
Summary:        Cross-platform high-resolution local & Jellyfin music player
License:        GPL-3.0-or-later
URL:            https://github.com/MangTianYa/coriander_player
BuildArch:      ${RPM_ARCH}
AutoReqProv:    no
# 使用跨发行版通用 ELF SONAME，同时兼容 Fedora / RHEL / Rocky / AlmaLinux / openSUSE
Requires:       libgtk-3.so.0${SONAME_SUFFIX}
Requires:       libasound.so.2${SONAME_SUFFIX}
Requires:       liblzma.so.5${SONAME_SUFFIX}
Requires:       libstdc++.so.6${SONAME_SUFFIX}

%description
Coriander Player built with Flutter (Mochi Material 3 Expressive), Rust,
and Un4seen BASS audio engine with PipeWire/PulseAudio shared output,
ALSA hardware direct exclusive mode, and native MPRIS2 desktop integration.

%install
rm -rf %{buildroot}
mkdir -p %{buildroot}/opt/coriander_player
mkdir -p %{buildroot}/usr/bin
mkdir -p %{buildroot}/usr/share/applications
mkdir -p %{buildroot}/usr/share/icons/hicolor/256x256/apps
mkdir -p %{buildroot}/usr/share/pixmaps

cp -a "${ABS_ROOT}/${BUNDLE_DIR}/." %{buildroot}/opt/coriander_player/
chmod 0755 %{buildroot}/opt/coriander_player/coriander_player
ln -s /opt/coriander_player/coriander_player %{buildroot}/usr/bin/coriander_player

cp "${ABS_ROOT}/linux/assets/coriander_player.png" %{buildroot}/usr/share/icons/hicolor/256x256/apps/coriander_player.png
cp "${ABS_ROOT}/linux/assets/coriander_player.png" %{buildroot}/usr/share/pixmaps/coriander_player.png
sed "s|^Exec=.*|Exec=/usr/bin/coriander_player %U|" "${ABS_ROOT}/linux/assets/coriander_player.desktop" \
  > %{buildroot}/usr/share/applications/com.mangtianya.coriander_player.desktop

%post
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi

%postun
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi

%files
/opt/coriander_player
/usr/bin/coriander_player
/usr/share/applications/com.mangtianya.coriander_player.desktop
/usr/share/icons/hicolor/256x256/apps/coriander_player.png
/usr/share/pixmaps/coriander_player.png
EOF

rpmbuild -bb --target "$RPM_ARCH" --define "_topdir ${RPM_TOP}" "$SPEC_FILE"

BUILT_RPM=$(find "${RPM_TOP}/RPMS" -type f -name "*.rpm" | head -n1)
if [ -z "$BUILT_RPM" ] || [ ! -f "$BUILT_RPM" ]; then
  echo "Error: RPM build output not found" >&2
  exit 1
fi

OUT_RPM="dist/coriander_player-${VERSION}-linux-${RPM_ARCH}.rpm"
cp -f "$BUILT_RPM" "$OUT_RPM"
ls -lh "$OUT_RPM"
