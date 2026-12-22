// v1.5：检查更新（全走镜像）。不联网，用假的取数函数。
import 'package:bili_helper/pages/update_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:bili_helper/updater.dart';
import 'package:bili_helper/version.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _json(String ver, {String sha = ''}) =>
    '{"tag":"v$ver","version":"$ver","apk":"bili-helper-v$ver.apk",'
    '"sha256":"${sha.isEmpty ? 'a' * 64 : sha}","win":"bili-helper-v$ver-windows-x64.zip","notes":"## 新东西"}';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    Updater.I.fetchText = null;
  });

  test('版本比较', () {
    expect(Updater.newer('1.5.0', '1.4.0'), isTrue);
    expect(Updater.newer('1.10.0', '1.9.9'), isTrue);
    expect(Updater.newer('1.4.0', '1.4.0'), isFalse);
    expect(Updater.newer('v1.4.1', '1.4'), isTrue);
    expect(Updater.newer('乱写', '1.0.0'), isFalse);
  });

  test('只走镜像：地址都是 镜像前缀 + GitHub 地址', () {
    expect(
      Updater.latestJson('https://ghfast.top/'),
      'https://ghfast.top/https://github.com/xiuzhua/bili-helper/releases/latest/download/latest.json',
    );
    expect(
      Updater.assetUrl(
        'https://gh-proxy.com/',
        'v1.5.0',
        'bili-helper-v1.5.0.apk',
      ),
      'https://gh-proxy.com/https://github.com/xiuzhua/bili-helper/releases/download/v1.5.0/bili-helper-v1.5.0.apk',
    );
  });

  test('镜像列表：自己填的、坏的跳过、清空回默认', () async {
    expect(Updater.mirrors, Updater.defaultMirrors);
    await Updater.setMirrors([
      'https://a.example',
      ' ',
      'http://不安全',
      'ftp://x',
    ]);
    expect(Updater.mirrors, ['https://a.example/']);
    await Updater.setMirrors([]);
    expect(Updater.mirrors, Updater.defaultMirrors);
  });

  test('第一个镜像不通换下一个；查到新版', () async {
    final asked = <String>[];
    Updater.I.fetchText = (u) async {
      asked.add(u);
      if (u.startsWith('https://ghfast.top/')) throw Exception('timeout');
      return _json('9.0.0');
    };
    final (info, err) = await Updater.I.check();
    expect(err, '');
    expect(info!.version, '9.0.0');
    expect(info.apk, 'bili-helper-v9.0.0.apk');
    expect(asked.length, 2);
    expect(
      asked.every((u) => u.contains('https://github.com/xiuzhua/bili-helper/')),
      isTrue,
    );
    expect(asked.any((u) => u.startsWith('https://github.com')), isFalse);
    expect(Updater.I.dueToday(), isFalse); // 今天看过了
  });

  test('已经是最新 / 跳过的版本不提示，强制检查还提示', () async {
    Updater.I.fetchText = (u) async => _json(appVersion);
    expect((await Updater.I.check()).$1, isNull);
    Updater.I.fetchText = (u) async => _json('9.0.0');
    await Updater.skip('9.0.0');
    expect((await Updater.I.check()).$1, isNull);
    expect((await Updater.I.check(force: true)).$1, isNotNull);
  });

  test('镜像都不通：说清楚哪个镜像出了什么错', () async {
    Updater.I.fetchText = (u) async => throw Exception('连不上');
    final (info, err) = await Updater.I.check();
    expect(info, isNull);
    expect(err, contains('ghproxy.net'));
  });

  test('latest.json 里乱七八糟的名字和校验值不认', () {
    final i = UpdateInfo.fromJson({
      'tag': 'v1.5.0',
      'apk': '../../evil.apk',
      'sha256': 'xyz',
      'win': 'a b.zip',
    })!;
    expect(i.version, '1.5.0');
    expect(i.apk, '');
    expect(i.sha256, '');
    expect(i.win, '');
    expect(UpdateInfo.fromJson({'tag': ''}), isNull);
  });

  testWidgets('检查更新页：已经是最新', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    Updater.I.fetchText = (u) async => _json(appVersion);
    await t.pumpWidget(
      MaterialApp(theme: appTheme(Brightness.light), home: const UpdatePage()),
    );
    await t.tap(find.text('现在检查'));
    await t.pumpAndSettle();
    expect(find.text('已经是最新版了 ✓'), findsOneWidget);
    expect(find.textContaining('ghfast.top'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
