import 'package:coriander_player/page/settings_page/check_update.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
