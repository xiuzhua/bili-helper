// v1.7.2：新手教程、使用说明、更新公告
import 'dart:io';

import 'package:bili_helper/catfood.dart';
import 'package:bili_helper/guide.dart';
import 'package:bili_helper/pages/guide_page.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/version.dart';
import 'package:bili_helper/whats_new.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget child, {double scale = 1}) => MaterialApp(
  theme: appTheme(Brightness.light),
  builder: (c, w) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
    child: w!,
  ),
  home: child,
);

void _phone(WidgetTester t, {double w = 360, double h = 780}) {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

Future<void> _store([Map<String, Object> v = const {}]) async {
  SharedPreferences.setMockInitialValues(v);
  await Store.I.init();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(_store);

  group('打开时弹哪个', () {
    test('刚装好：教程一直等到看完，之后不弹这一版公告', () async {
      await WhatsNew.prepare();
      expect(WhatsNew.pending, Intro.guide);
      await Store.I.setFlag('guestOk', true);
      await WhatsNew.prepare(); // 没看完就关了 App，再打开还是教程
      expect(WhatsNew.pending, Intro.guide);
      await WhatsNew.done(Intro.guide);
      await WhatsNew.prepare();
      expect(WhatsNew.pending, Intro.none);
    });

    test('从没有记录的旧版升上来：公告只弹一次', () async {
      await _store({'guestOk': true});
      await WhatsNew.prepare();
      expect(WhatsNew.pending, Intro.news);
      await WhatsNew.done(Intro.news);
      await WhatsNew.prepare();
      expect(WhatsNew.pending, Intro.none);
    });

    test('看过旧版公告的再弹，装回旧版的不弹', () async {
      await _store({'newsSeen': '1.7.1'});
      expect(WhatsNew.pending, Intro.news);
      await _store({'newsSeen': '99.0.0'});
      expect(WhatsNew.pending, Intro.none);
    });

    test('清空全部数据以后当成刚装好', () async {
      await _store({'newsSeen': appVersion, 'guestOk': true});
      await Store.I.wipeAll();
      await WhatsNew.markFresh();
      expect(WhatsNew.pending, Intro.guide);
    });
  });

  test('公告和发版说明都是这一版的', () {
    expect(newsVersion, appVersion);
    expect(File('docs/releases/v$appVersion.md').existsSync(), isTrue);
  });

  test('电脑版不提手机才有的东西', () {
    final pc = [
      for (final s in guideSteps(desktop: true)) ...s.points,
      for (final s in manualSections(desktop: true)) ...[s.$2, s.$3],
      newsNotes(desktop: true),
    ].join('\n');
    for (final w in ['自动点赞', '自动投币', '通知栏', '相册的', 'Movies/', '喵载下载 / @']) {
      expect(pc, isNot(contains(w)), reason: w);
    }
    expect(newsNotes(desktop: false), contains('自动点赞现在默认关着'));
    // 会影响老用户的那两条要在最上面
    expect(newsNotes(desktop: false), startsWith('### 升级后先看这两条'));
  });

  for (final cat in [false, true]) {
    testWidgets('教程在小屏、大字号下能从头翻到尾（猫粮模式 $cat）', (t) async {
      CatFood.mode.value = cat;
      addTearDown(() => CatFood.mode.value = false);
      _phone(t, w: 320, h: 568);
      await t.pumpWidget(
        _app(
          Builder(
            builder: (c) => TextButton(
              onPressed: () => Navigator.push(
                c,
                MaterialPageRoute(builder: (_) => const GuidePage()),
              ),
              child: const Text('开'),
            ),
          ),
          scale: 1.3,
        ),
      );
      await t.tap(find.text('开'));
      await t.pumpAndSettle();
      for (final s in guideSteps()) {
        expect(find.text(s.title), findsOneWidget);
        expect(t.takeException(), isNull, reason: s.title);
        await t.tap(find.byKey(const ValueKey('guideNext')));
        await t.pumpAndSettle();
      }
      expect(find.byType(GuidePage), findsNothing); // 最后一下「开始使用」关掉
    });
  }

  testWidgets('使用说明每一节都点得开', (t) async {
    _phone(t, w: 320, h: 6000);
    await t.pumpWidget(_app(const ManualPage()));
    await t.pumpAndSettle();
    for (final (_, title, _) in manualSections()) {
      await t.tap(find.text(title));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: title);
    }
    expect(find.textContaining('从下载目录找回记录'), findsOneWidget);
  });

  testWidgets('公告在小屏上不溢出，两个按钮分得清', (t) async {
    _phone(t, w: 320, h: 568);
    bool? r;
    await t.pumpWidget(
      _app(
        Builder(
          builder: (c) => TextButton(
            onPressed: () async => r = await showWhatsNew(c),
            child: const Text('开'),
          ),
        ),
        scale: 1.3,
      ),
    );
    for (final (label, want) in [('看新手教程', true), ('知道了', false)]) {
      await t.tap(find.text('开'));
      await t.pumpAndSettle();
      expect(find.textContaining(appVersion), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      expect(r, want);
    }
  });

  testWidgets('设置首页有「帮助」，搜得到，也点得开', (t) async {
    _phone(t, h: 1600);
    await t.pumpWidget(_app(const SettingsPage()));
    await t.pumpAndSettle();
    expect(find.text('帮助'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('settingsSearch')), '怎么用');
    await t.pumpAndSettle();
    expect(find.text('新手教程'), findsOneWidget);
    await t.tap(find.text('使用说明'));
    await t.pumpAndSettle();
    expect(find.byType(ManualPage), findsOneWidget);
  });
}
