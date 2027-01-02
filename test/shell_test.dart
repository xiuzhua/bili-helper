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
  // 推荐接口要签名，给两把假钥匙
  'wbi_img': {
    'img_url': 'https://x/0123456789abcdef0123456789abcdef.png',
    'sub_url': 'https://x/fedcba9876543210fedcba9876543210.png',
  },
};

Map<String, dynamic> _arc(int i) => {
  'id': i,
  'goto': 'av',
  'bvid': 'BV1test$i',
  'title': '第 $i 个视频',
  'pic': '',
  'duration': 100 + i,
  'pubdate': 1766000000,
  'owner': {'mid': 9, 'name': '某个 UP'},
  'stat': {'view': 1000 * i},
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
                      if (o.uri.path.endsWith('feed/rcmd'))
                        'item': [for (var i = 1; i < 9; i++) _arc(i)],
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

  testWidgets('上次闪退过：进主页问一次，下次打开不再问（v1.8）', (t) async {
    await Store.I.setInteger('crashTodo', 2);
    await _boot(t);
    expect(find.text('上次喵载突然关掉了'), findsOneWidget);
    expect(_dock(t), isNotNull, reason: '主页照常在后面');
    await t.tap(find.text('不用了'));
    await _settle(t);
    expect(find.text('上次喵载突然关掉了'), findsNothing);
    await _close(t);
    await _boot(t);
    expect(find.text('上次喵载突然关掉了'), findsNothing);
    expect(t.takeException(), isNull);
    await _close(t);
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

  testWidgets('发现页选了视频底栏让位，切走或页面拆掉就还回来', (t) async {
    await _boot(t);
    _dock(t).onTap(1);
    await _settle(t);
    await t.tap(find.bySemanticsLabel('选中：第 2 个视频'));
    await _settle(t);
    expect(find.byType(MzDock), findsNothing, reason: '选着视频，底栏该让给操作栏');
    await t.binding.handlePopRoute();
    await _settle(t);
    expect(_dock(t).index, 0, reason: '回到主页，底栏要在');
    _dock(t).onTap(1);
    await _settle(t);
    expect(MzShell.hideDock.value, 1);
    await _close(t);
    expect(MzShell.hideDock.value, 0, reason: '页面拆掉了，底栏不能一直藏着');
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
