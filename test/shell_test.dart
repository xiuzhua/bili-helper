// 新外壳：底栏能去每个标签页、返回键先回主页、侧栏入口都打得开，
// 小屏大字、横屏、平板都不溢出。不联网，所有接口都回空。
import 'dart:io';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/login_watch.dart';
import 'package:bili_helper/main.dart';
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

bool _ready = false;

const _me = {
  'isLogin': true,
  'mid': 10086,
  'uname': '一头名字有点长的小猪',
  'money': 326.5,
  'face': '',
  'level_info': {'current_level': 5, 'current_exp': 18200, 'next_exp': 28800},
};

Future<void> _boot(
  WidgetTester t, {
  double w = 392,
  double h = 850,
  double text = 1,
  Brightness b = Brightness.light,
}) async {
  t.view.physicalSize = Size(w * 2, h * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  if (!_ready) {
    _ready = true;
    await t.runAsync(() => BiliApi.I.init());
    BiliApi.I.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (o, h) => h.resolve(
          Response(
            requestOptions: o,
            statusCode: 200,
            data: o.responseType == ResponseType.plain
                ? ''
                : <String, dynamic>{
                    'code': 0,
                    'data': <String, dynamic>{
                      if (o.uri.path.endsWith('interface/nav')) ..._me,
                    },
                  },
          ),
        ),
      ),
    );
  }
  await t.pumpWidget(
    MaterialApp(
      theme: appTheme(b),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          textScaler: TextScaler.linear(text),
          padding: const EdgeInsets.only(top: 28, bottom: 16),
          viewPadding: const EdgeInsets.only(top: 28, bottom: 16),
        ),
        child: child!,
      ),
      home: const HomePage(),
    ),
  );
  await _settle(t, 8);
}

Future<void> _settle(WidgetTester t, [int n = 5]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await t.pump(const Duration(milliseconds: 260));
  }
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2)); // 把巡检、提示这些定时器放完
}

MzDock _dock(WidgetTester t) => t.widget<MzDock>(find.byType(MzDock));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    // 看网络的定时器全局只有一个，先在测试外面开好，不算页面漏掉的
    NetGuard.I.start();
    final dir = Directory.systemTemp.createTempSync('shell').path;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir,
    );
    m.setMockMethodCallHandler(
      const MethodChannel('bili_helper/files'),
      (_) async => null,
    );
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'guestOk': true,
      'newsSeen': '99.0.0',
      'lastRun': DateTime.now().millisecondsSinceEpoch, // 刚巡检过，测试里不再跑
      'ups': ['{"mid":1,"name":"木木弹琴","face":""}'],
    });
    await Store.I.init();
    Batch.I.jobs.clear();
    LoginWatch.I.hide();
  });

  testWidgets('底栏五个标签都能去，返回键先回主页', (t) async {
    await _boot(t);
    expect(_dock(t).index, 0);
    expect(_dock(t).items.length, 5);
    for (var i = 1; i < 5; i++) {
      _dock(t).onTap(i);
      await _settle(t);
      expect(_dock(t).index, i);
      await t.binding.handlePopRoute();
      await _settle(t, 3);
      expect(_dock(t).index, 0, reason: '第 $i 个标签按返回应回主页');
    }
    expect(t.takeException(), isNull);
    await _close(t);
  });

  testWidgets('在主页往下滚了，再点一下「主页」回到最上面', (t) async {
    await _boot(t);
    final list = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .hitTestable()
        .first;
    final pos = t.state<ScrollableState>(list).position;
    pos.jumpTo(300);
    await _settle(t, 2);
    expect(pos.pixels, 300);
    _dock(t).onTap(0);
    await _settle(t);
    expect(pos.pixels, 0);
    expect(_dock(t).index, 0);
    await _close(t);
  });

  for (final (n, w, h, s, b) in [
    ('小屏大字', 320.0, 600.0, 1.6, Brightness.light),
    ('横屏', 800.0, 360.0, 1.0, Brightness.dark),
    ('平板', 1180.0, 780.0, 1.0, Brightness.light),
  ]) {
    testWidgets('$n：主要页面都不溢出', (t) async {
      await _boot(t, w: w, h: h, text: s, b: b);
      if (find.byType(MzDock).evaluate().isNotEmpty) {
        for (var i = 1; i < 5; i++) {
          _dock(t).onTap(i);
          await _settle(t);
          expect(t.takeException(), isNull, reason: '第 $i 个标签');
        }
      }
      expect(t.takeException(), isNull);
      await _close(t);
    });
  }

  testWidgets('侧栏里的入口都打得开，返回能回来', (t) async {
    await _boot(t, h: 1700);
    for (final name in ['UP 主', '我的主页', '已下载', '高考打卡', '单词卡', '设置']) {
      await t.tap(find.byTooltip('菜单').first);
      await _settle(t, 3);
      final item = find.descendant(
        of: find.byType(Drawer),
        matching: find.textContaining(name),
      );
      expect(item, findsWidgets, reason: name);
      await t.ensureVisible(item.first);
      await t.tap(item.first);
      await _settle(t);
      expect(t.takeException(), isNull, reason: name);
      expect(find.byType(Drawer), findsNothing, reason: '点了「$name」侧栏该收起');
      await t.binding.handlePopRoute();
      await _settle(t, 3);
      expect(_dock(t).index, 0, reason: '从「$name」返回该回主页');
    }
    await _close(t);
  });
}
