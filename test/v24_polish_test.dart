// 新界面的四处小毛病：登录按钮看不清、转屏报错、登录组件的版本、短标签被截断。不联网。
import 'dart:io';
import 'dart:math' as math;

import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/login_watch.dart';
import 'package:bili_helper/main.dart' show HomePage;
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

bool _ready = false;

/// 没登录、先逛逛的主页。接口全是假的
Future<void> _shell(
  WidgetTester t,
  double w,
  double h, {
  double scale = 1,
  Brightness b = Brightness.light,
  AppStyle style = AppStyle.miao,
}) async {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  if (!_ready) {
    _ready = true;
    await t.runAsync(() => BiliApi.I.init());
    BiliApi.I.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (o, r) => r.resolve(
          Response(
            requestOptions: o,
            statusCode: 200,
            data: o.responseType == ResponseType.plain
                ? ''
                : {
                    'code': 0,
                    'data': {'isLogin': false},
                  },
          ),
        ),
      ),
    );
  }
  await t.pumpWidget(
    MaterialApp(
      theme: appTheme(b, prefs: ThemePrefs(style: style)),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: const HomePage(),
    ),
  );
  await _some(t, 8);
}

Future<void> _some(WidgetTester t, [int n = 4]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2));
}

double _contrast(Color a, Color b) {
  final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
  return math.max(x, y) / math.min(x, y);
}

/// 被截成「…」或者切掉半截的字（屏幕外面的也算）
Set<String> _cut(WidgetTester t) => {
  for (final r in t.renderObjectList<RenderParagraph>(
    find.byType(RichText, skipOffstage: false),
  ))
    if (r.hasSize && r.didExceedMaxLines) r.text.toPlainText(),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    NetGuard.I.start();
    // 测试自带的方块字比真字宽，量截断要用真字
    for (final (name, file) in [
      ('SmileySans', 'fonts/SmileySans-Oblique.ttf'),
      ('BiliSerifCJK', 'fonts/BiliSerifCJK.ttf'),
      ('Roboto', 'fonts/BiliSerifCJK.ttf'),
    ]) {
      await (FontLoader(name)..addFont(
            Future.value(ByteData.sublistView(File(file).readAsBytesSync())),
          ))
          .load();
    }
    final dir = Directory.systemTemp.createTempSync('polish').path;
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
      'totalLikes': 123456,
      'totalCoins': 789,
      'totalDownloads': 4321,
    });
    await Store.I.init();
    Batch.I.jobs.clear();
    LoginWatch.I.hide();
  });

  for (final style in AppStyle.values) {
    for (final b in Brightness.values) {
      testWidgets('${style.label} ${b.name}：主页右上角的「登录」看得清', (t) async {
        await _shell(t, 392, 850, style: style, b: b);
        final btn = find.ancestor(
          of: find.text('登录'),
          matching: find.byWidgetPredicate((w) => w is TextButton),
        );
        expect(btn, findsOneWidget);
        final ctx = t.element(btn);
        final bg = headTone(ctx, ctx.mz.home).bg;
        final word = t.renderObject<RenderParagraph>(
          find.descendant(of: btn, matching: find.text('登录')),
        );
        expect(_contrast(word.text.style!.color!, bg), greaterThan(4.4));
        await _close(t);
      });
    }
  }

  // 安卓、电脑走的是这条；iPhone 那份在 v23_ios_ui_test.dart
  testWidgets(
    '主页开着时横过来再竖回去：不报错',
    (t) async {
      await _shell(t, 360, 640);
      // 宽不到 720 的最容易出事：主页还是那一栏，只有票的宽度变了，要换控制器。
      // 电脑上拖窗口、安卓分屏也是这种
      for (final (w, h) in [
        (640.0, 360.0),
        (360.0, 640.0),
        (700.0, 780.0),
        (560.0, 780.0),
        (850.0, 392.0),
        (392.0, 850.0),
        (1180.0, 780.0),
        (320.0, 568.0),
      ]) {
        t.view.physicalSize = Size(w, h);
        await _some(t);
        expect(t.takeException(), isNull, reason: '$w × $h');
      }
      // 翻到后面几张票再转也一样（票在「在线看」下面，矮屏幕要先滚过去）
      await t.ensureVisible(
        find.byType(PageView, skipOffstage: false).first,
      );
      await _some(t);
      await t.fling(find.byType(PageView).first, const Offset(-200, 0), 900);
      await _some(t);
      for (final (w, h) in [(640.0, 360.0), (360.0, 640.0)]) {
        t.view.physicalSize = Size(w, h);
        await _some(t);
        expect(t.takeException(), isNull, reason: '翻页后 $w × $h');
      }
      await _close(t);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  for (final (w, h, s) in [
    (392.0, 850.0, 1.0),
    (360.0, 760.0, 1.0),
    (360.0, 760.0, 1.3),
    (320.0, 600.0, 1.0),
    (320.0, 600.0, 1.6),
    (800.0, 360.0, 1.0),
    (1180.0, 780.0, 1.0),
  ]) {
    testWidgets('$w × $h，字放大 $s 倍：自己写的字一句都不截断', (t) async {
      await _shell(t, w, h, scale: s);
      expect(find.text('喵载'), findsWidgets);
      for (final y in [0.0, -300.0, -300.0]) {
        if (y != 0) {
          await t.drag(
            find.byType(ListView).first,
            Offset(0, y),
            warnIfMissed: false,
          );
          await _some(t);
        }
        expect(_cut(t), isEmpty);
        expect(t.takeException(), isNull);
      }
      // 发现、听歌、学习、任务
      final dock = find.byType(MzDock);
      for (var i = 1; i < 5 && dock.evaluate().isNotEmpty; i++) {
        t.widget<MzDock>(dock).onTap(i);
        await _some(t);
        expect(_cut(t), isEmpty, reason: '第 $i 个标签');
      }
      await _close(t);
    });
  }

  test('登录用的三个组件钉死版本：cookie_jar 4.1.0 会让测试卡死', () {
    final s = File('pubspec.yaml').readAsStringSync();
    for (final p in ['dio', 'cookie_jar', 'dio_cookie_manager']) {
      expect(
        s,
        matches(RegExp('^  $p: \\d+\\.\\d+\\.\\d+\$', multiLine: true)),
      );
    }
  });
}
