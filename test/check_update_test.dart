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
    expect(pickInstallerAsset(release)?.name, "coriander_player-1.6.10-setup.exe");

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

  test('静默覆盖安装参数：用户目录安装追加 /CURRENTUSER', () {
    final local = Platform.environment["LOCALAPPDATA"];
    if (local != null && local.isNotEmpty) {
      final userArgs = buildInstallerArgs("$local\\Programs\\Coriander Player\\coriander_player.exe");
      expect(userArgs, contains("/CURRENTUSER"));
      expect(userArgs, contains("/VERYSILENT"));
      expect(userArgs, contains("/CLOSEAPPLICATIONS"));
      expect(userArgs, contains("/RESTARTAPPLICATIONS"));
    }
    final systemArgs = buildInstallerArgs(r"C:\Program Files\Coriander Player\coriander_player.exe");
    expect(systemArgs, isNot(contains("/CURRENTUSER")));
    expect(systemArgs, contains("/VERYSILENT"));
  });
}
