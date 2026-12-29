import 'dart:io';

import 'package:coriander_player/page/settings_page/check_update.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:github/github.dart';

void main() {
  test('版本号解析兼容 v 前缀与不同位数', () {
    expect(parseVersion("v1.6.4"), [1, 6, 4]);
    expect(parseVersion("1.6.5"), [1, 6, 5]);
    expect(parseVersion("V2.0"), [2, 0]);
    expect(parseVersion(" 1.10.0-beta "), [1, 10, 0]);
    expect(parseVersion(""), isEmpty);
    expect(parseVersion(null), isEmpty);
  });

  test('版本号比较', () {
    expect(compareVersions("1.6.5", "1.6.4"), greaterThan(0));
    expect(compareVersions("v1.6.4", "1.6.4"), 0);
    expect(compareVersions("1.6.4", "1.6.5"), lessThan(0));
    expect(compareVersions("1.10.0", "1.9.9"), greaterThan(0));
    expect(compareVersions("1.6", "1.6.0"), 0);
    expect(compareVersions("1.6.0", "1.6"), 0);
    expect(compareVersions("", "1.0.0"), lessThan(0));
  });

  test('挑选安装包资产：优先 *-setup.exe', () {
    final release = Release(
      tagName: "v1.6.10",
      assets: [
        ReleaseAsset(name: "coriander_player-1.6.10-portable.zip"),
        ReleaseAsset(name: "coriander_player-1.6.10-setup.exe"),
        ReleaseAsset(name: "coriander_player-setup.exe"),
      ],
    );
    expect(
        pickInstallerAsset(release)?.name, "coriander_player-1.6.10-setup.exe");

    final fallback = Release(
      tagName: "v1.6.10",
      assets: [
        ReleaseAsset(name: "README.md"),
        ReleaseAsset(name: "CorianderSetup.exe"),
      ],
    );
    expect(pickInstallerAsset(fallback)?.name, "CorianderSetup.exe");

    expect(
      pickInstallerAsset(Release(tagName: "v1.6.10", assets: const [])),
      isNull,
    );
  });

  test('挑选安卓安装包资产：仅选 .apk，优先含 android / arm64 的资产', () {
    final release = Release(
      tagName: "v1.6.16",
      assets: [
        ReleaseAsset(name: "coriander_player-1.6.16-setup.exe"),
        ReleaseAsset(name: "coriander_player-1.6.16-portable.zip"),
        ReleaseAsset(name: "coriander_player-1.6.16-android.apk"),
      ],
    );
    expect(pickApkAsset(release)?.name, "coriander_player-1.6.16-android.apk");

    final fallback = Release(
      tagName: "v1.6.16",
      assets: [
        ReleaseAsset(name: "coriander_player-1.6.16-setup.exe"),
        ReleaseAsset(name: "coriander_player-1.6.16.apk"),
      ],
    );
    expect(pickApkAsset(fallback)?.name, "coriander_player-1.6.16.apk");

    final none = Release(
      tagName: "v1.6.16",
      assets: [
        ReleaseAsset(name: "coriander_player-1.6.16-setup.exe"),
        ReleaseAsset(name: "coriander_player-1.6.16-portable.zip"),
      ],
    );
    expect(pickApkAsset(none), isNull);
  });

  test('挑选安卓安装包资产：release 与 debug 同时存在时跳过 debug 并优先 release',
      () {
    final release = Release(
      tagName: "v1.6.17",
      assets: [
        ReleaseAsset(name: "coriander_player-1.6.17-android-debug.apk"),
        ReleaseAsset(name: "coriander_player-1.6.17-android-release.apk"),
      ],
    );
    expect(pickApkAsset(release)?.name,
        "coriander_player-1.6.17-android-release.apk");

    final onlyDebug = Release(
      tagName: "v1.6.17",
      assets: [
        ReleaseAsset(name: "coriander_player-1.6.17-android-debug.apk"),
      ],
    );
    expect(pickApkAsset(onlyDebug), isNull);
  });

  test('静默覆盖安装参数：用户目录安装追加 /CURRENTUSER', () {
    final local = Platform.environment["LOCALAPPDATA"];
    if (local != null && local.isNotEmpty) {
      final userArgs = buildInstallerArgs(
          "$local\\Programs\\Coriander Player\\coriander_player.exe");
      expect(userArgs, contains("/CURRENTUSER"));
      expect(userArgs, contains("/VERYSILENT"));
      expect(userArgs, contains("/CLOSEAPPLICATIONS"));
      expect(userArgs, contains("/RESTARTAPPLICATIONS"));
    }
    final systemArgs = buildInstallerArgs(
        r"C:\Program Files\Coriander Player\coriander_player.exe");
    expect(systemArgs, isNot(contains("/CURRENTUSER")));
    expect(systemArgs, contains("/VERYSILENT"));
  });

  test('挑选 Linux 安装包资产：优先 .AppImage → .deb → linux .tar.gz', () {
    final full = Release(
      tagName: "v1.6.64",
      assets: [
        ReleaseAsset(name: "coriander_player-1.6.64-linux-x64.tar.gz"),
        ReleaseAsset(name: "coriander_player-1.6.64-linux-amd64.deb"),
        ReleaseAsset(name: "coriander_player-1.6.64-linux-x86_64.AppImage"),
      ],
    );
    expect(
      pickLinuxAsset(full)?.name,
      "coriander_player-1.6.64-linux-x86_64.AppImage",
    );

    final tarOnly = Release(
      tagName: "v1.6.64",
      assets: [
        ReleaseAsset(name: "coriander_player-1.6.64-setup.exe"),
        ReleaseAsset(name: "coriander_player-1.6.64-linux-debug.tar.gz"),
        ReleaseAsset(name: "coriander_player-1.6.64-linux-x64.tar.gz"),
      ],
    );
    expect(
      pickLinuxAsset(tarOnly)?.name,
      "coriander_player-1.6.64-linux-x64.tar.gz",
    );

    final none = Release(
      tagName: "v1.6.64",
      assets: [
        ReleaseAsset(name: "coriander_player-1.6.64-setup.exe"),
        ReleaseAsset(name: "coriander_player-1.6.64-android-release.apk"),
      ],
    );
    expect(pickLinuxAsset(none), isNull);
  });
}
