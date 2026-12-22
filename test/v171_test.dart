// v1.7.1：小米 6（安卓 9 及以下）通知栏自己画带进度条的播放卡片；侧栏的「听歌」；通知样式设置
import 'dart:io';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/media.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/store.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _java =
    'third_party/audio_service/android/src/main/java/com/ryanheise/audioservice';
const _res = 'third_party/audio_service/android/src/main/res';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
  });

  test('通知样式：默认自动，改了存下来，乱填回到自动', () async {
    expect(NotifStyle.value, 'auto');
    await NotifStyle.set('custom');
    expect(NotifStyle.value, 'custom');
    // 安卓那边读的是 FlutterSharedPreferences 里的 flutter.notifStyle（字符串）
    expect(Store.I.str('notifStyle', ''), 'custom');
    await NotifStyle.set('xx');
    expect(NotifStyle.value, 'auto');
    final s = aiSettings.firstWhere((e) => e.key == 'notifStyle');
    expect(s.apply('system'), isNull);
    await Future<void>.delayed(Duration.zero);
    expect(NotifStyle.value, 'system');
    expect(s.apply('abc'), isNotNull);
    await NotifStyle.set('auto');
  });

  test('改过的 audio_service：用上了、布局里的 id 和 Java 对得上', () {
    final pub = File('pubspec.yaml').readAsStringSync();
    expect(pub, contains('path: third_party/audio_service'));
    final java = File('$_java/MiaoNotification.java').readAsStringSync();
    expect(java, contains('"flutter.notifStyle"'));
    final small = File('$_res/layout/miao_notif_small.xml').readAsStringSync();
    final big = File('$_res/layout/miao_notif_big.xml').readAsStringSync();
    final ids = RegExp(r'R\.id\.(\w+)')
        .allMatches(java)
        .map((m) => m[1]!)
        .toSet();
    for (final id in ids) {
      expect(big, contains('@+id/$id'), reason: '展开的布局缺 $id');
    }
    // 收起的布局：Java 只在展开时才碰的几个可以没有
    const bigOnly = {
      'miao_pos',
      'miao_dur',
      'miao_rewind',
      'miao_ff',
      'miao_close',
    };
    for (final id in ids.difference(bigOnly)) {
      expect(small, contains('@+id/$id'), reason: '收起的布局缺 $id');
    }
    for (final d in RegExp(
      r'R\.drawable\.(\w+)',
    ).allMatches(java).map((m) => m[1]!)) {
      expect(
        File('$_res/drawable-mdpi/$d.png').existsSync(),
        isTrue,
        reason: d,
      );
    }
    final svc = File('$_java/AudioService.java').readAsStringSync();
    expect(svc, contains('MiaoNotification.useCustom(this)'));
    expect(svc, contains('handler.removeCallbacks(miaoTick)'));
    expect(
      File('third_party/audio_service/LICENSE').readAsStringSync(),
      contains('MIT'),
    );
  });

  testWidgets('设置 → 后台与通知：能改播放卡片样式', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      const MaterialApp(
        home: SettingsCategoryPage(cat: SettingsCat.background),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('播放卡片样式'), findsOneWidget);
    await t.tap(find.text('播放卡片样式'));
    await t.pumpAndSettle();
    await t.tap(find.text('喵载样式（带进度条）'));
    await t.pumpAndSettle();
    expect(NotifStyle.value, 'custom');
    expect(find.text('喵载样式（带进度条）'), findsOneWidget);
    await NotifStyle.set('auto');
  });
}
