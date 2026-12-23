// 适配：各代安卓的系统栏、大字、电脑的鼠标键盘和大窗口。
import 'dart:ui' show PointerDeviceKind;

import 'package:bili_helper/adapt.dart';
import 'package:bili_helper/desk_keys.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/native.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/sys_bars.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/widgets.dart';
import 'package:bili_helper/zh_text.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final _nav = GlobalKey<NavigatorState>();

Widget _app(Widget home, {double text = 1}) => MaterialApp(
  navigatorKey: _nav,
  locale: zhLocale,
  supportedLocales: const [zhLocale],
  localizationsDelegates: zhDelegates,
  theme: appTheme(Brightness.light),
  builder: (c, child) => DeskKeys(
    nav: _nav,
    child: MediaQuery(
      data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)),
      child: child!,
    ),
  ),
  home: home,
);

void _desktop() {
  Plat.desktop = true;
  addTearDown(() => Plat.desktop = false);
}

void _size(WidgetTester t, double w, double h) {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

final _video = VideoItem(
  aid: 1,
  bvid: 'BV1test',
  title: '一个标题比较长的视频，用来看看放不放得下，会不会被切掉一半',
  upMid: 9,
  pubTs: 1766000000,
  upName: '某个 UP',
  play: '10000',
  duration: '12:34',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('系统栏', () {
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (c) async {
            calls.add(c);
            return null;
          });
    });
    tearDown(() {
      SysBars.sdk = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    test('安卓 7 到 9 退出全屏：把两条栏都叫回来，不用 edgeToEdge', () async {
      for (final v in [24, 25, 26, 27, 28]) {
        SysBars.sdk = v;
        calls.clear();
        await SysBars.show();
        expect(calls.single.method, 'SystemChrome.setEnabledSystemUIOverlays');
        expect(calls.single.arguments, [
          'SystemUiOverlay.top',
          'SystemUiOverlay.bottom',
        ]);
      }
    });

    test('安卓 10 起（鸿蒙 2～4 是 29、31）：内容铺到导航条下面', () async {
      for (final v in [29, 31, 36]) {
        SysBars.sdk = v;
        calls.clear();
        await SysBars.show();
        expect(calls.single.method, 'SystemChrome.setEnabledSystemUIMode');
        expect(calls.single.arguments, 'SystemUiMode.edgeToEdge');
      }
    });

    test('浅色底配深色按钮，深色底配浅色按钮', () {
      SysBars.sdk = 28;
      final l = SysBars.style(
        darkTop: false,
        darkBottom: false,
        nav: Colors.white,
      );
      expect(l.systemNavigationBarIconBrightness, Brightness.dark);
      expect(l.statusBarIconBrightness, Brightness.dark);
      expect(l.systemNavigationBarColor, Colors.white);
      SysBars.sdk = 31;
      final d = SysBars.style(
        darkTop: true,
        darkBottom: true,
        nav: Colors.black,
      );
      expect(d.systemNavigationBarIconBrightness, Brightness.light);
      expect(d.statusBarIconBrightness, Brightness.light);
      expect(d.systemNavigationBarColor, Colors.transparent);
    });
  });

  test('华为启动管理：打开了、退回设置页、出错三种结果', () async {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const ch = MethodChannel('bili_helper/files');
    addTearDown(() => m.setMockMethodCallHandler(ch, null));
    var out = '';
    m.setMockMethodCallHandler(ch, (c) async {
      expect(c.method, 'launchManager');
      return out;
    });
    expect(await Native.launchManager(), isNull);
    out = 'app';
    expect(await Native.launchManager(), 'app');
    m.setMockMethodCallHandler(ch, (c) => throw PlatformException(code: 'x'));
    expect(await Native.launchManager(), contains('x'));
  });

  test('网格列数：窗口越宽列越多', () {
    expect(CardGridDelegate.colsFor(1000), 4);
    expect(CardGridDelegate.colsFor(1300), 5);
    expect(CardGridDelegate.colsFor(1630), 6);
  });

  test('电脑上提示说右键，手机上说长按', () {
    expect(Plat.words('长按看更多'), '长按看更多');
    _desktop();
    expect(Plat.words('长按看更多，存到手机里'), '右键看更多，存到电脑里');
  });

  testWidgets('宽窗口的列表两边留白，手机上不留', (t) async {
    late EdgeInsets p;
    Widget w() => _app(
      Builder(
        builder: (c) {
          p = padWide(c, const EdgeInsets.all(10));
          return const SizedBox();
        },
      ),
    );
    _size(t, 1920, 1000);
    await t.pumpWidget(w());
    expect(p.left, 510);
    expect(p.right, 510);
    t.view.physicalSize = const Size(392, 850);
    await t.pumpWidget(w());
    await t.pump();
    expect(p.left, 10);
  });

  testWidgets('系统自带的字是中文，时间一律 24 小时', (t) async {
    late MaterialLocalizations m;
    await t.pumpWidget(
      _app(
        Builder(
          builder: (c) {
            m = MaterialLocalizations.of(c);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(m.copyButtonLabel, '复制');
    expect(m.pasteButtonLabel, '粘贴');
    expect(m.formatMonthYear(DateTime(2027, 6)), '2027年6月');
    expect(m.formatFullDate(DateTime(2027, 6, 6)), '2027年6月6日 星期日');
    expect(m.formatTimeOfDay(const TimeOfDay(hour: 22, minute: 5)), '22:05');
  });

  for (final (w, s) in [
    (360.0, 1.0),
    (360.0, 3.0),
    (900.0, 1.0),
    (900.0, 2.0),
  ]) {
    testWidgets('发现页的大图：宽 $w、字 $s 倍都放得下', (t) async {
      _size(t, w, 900);
      await t.pumpWidget(
        _app(
          Scaffold(
            body: Column(
              children: [VideoHero(_video, selected: false, onTap: () {})],
            ),
          ),
          text: s,
        ),
      );
      expect(t.takeException(), isNull);
      // 标题完整地待在卡片里面
      final card = t.getRect(find.byType(VideoHero));
      final title = t.getRect(find.text(_video.title));
      expect(title.top, greaterThanOrEqualTo(card.top));
      expect(title.bottom, lessThanOrEqualTo(card.bottom));
    });
  }

  testWidgets('字调到 2 倍，多选操作栏不溢出', (t) async {
    _size(t, 360, 720);
    await t.pumpWidget(
      _app(
        Scaffold(
          bottomNavigationBar: SelectionBar(
            count: 12,
            onAct: (_) {},
            onDownload: () {},
            onAt: () {},
            onStudy: () {},
          ),
        ),
        text: 2,
      ),
    );
    expect(t.takeException(), isNull);
  });

  group('电脑', () {
    testWidgets('右键等于长按', (t) async {
      _desktop();
      var menu = 0;
      await t.pumpWidget(
        _app(
          Scaffold(
            body: Column(
              children: [
                VideoTile(
                  _video,
                  selected: false,
                  onTap: () {},
                  onLongPress: () => menu++,
                ),
              ],
            ),
          ),
        ),
      );
      await t.tap(
        find.byType(VideoTile),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await t.pump(const Duration(milliseconds: 400));
      expect(menu, 1);
    });

    testWidgets('横着的一排能用鼠标拖', (t) async {
      _desktop();
      final c = ScrollController();
      addTearDown(c.dispose);
      await t.pumpWidget(
        _app(
          HDrag(
            child: ListView(
              controller: c,
              scrollDirection: Axis.horizontal,
              children: [
                for (var i = 0; i < 20; i++) const SizedBox(width: 200),
              ],
            ),
          ),
        ),
      );
      await t.drag(
        find.byType(ListView),
        const Offset(-300, 0),
        kind: PointerDeviceKind.mouse,
      );
      await t.pumpAndSettle();
      expect(c.offset, greaterThan(200));
    });

    testWidgets('Esc 返回；打了一半的字先收起，再按才返回', (t) async {
      _desktop();
      await t.pumpWidget(_app(const Text('首页')));
      _nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: TextField(autofocus: true)),
        ),
      );
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '写了一半');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(find.text('首页'), findsOneWidget);
    });

    testWidgets('Ctrl+数字切标签；上面盖着别的页面时不切', (t) async {
      _desktop();
      final hit = <int>[];
      DeskKeys.onTab = hit.add;
      addTearDown(() => DeskKeys.onTab = null);
      Future<void> press() async {
        await t.sendKeyDownEvent(LogicalKeyboardKey.control);
        await t.sendKeyEvent(LogicalKeyboardKey.digit3);
        await t.sendKeyUpEvent(LogicalKeyboardKey.control);
        await t.pumpAndSettle();
      }

      await t.pumpWidget(_app(const Text('首页')));
      await t.pumpAndSettle();
      await press();
      expect(hit, [2]);
      _nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Text('别的页')),
      );
      await t.pumpAndSettle();
      await press();
      expect(hit, [2]);
    });

    testWidgets('F5 拉一下眼前这页的下拉刷新', (t) async {
      _desktop();
      var n = 0;
      await t.pumpWidget(
        _app(
          Scaffold(
            body: RefreshIndicator(
              onRefresh: () async => n++,
              child: ListView(children: const [SizedBox(height: 900)]),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.f5);
      await t.pumpAndSettle();
      expect(n, 1);
    });

    testWidgets('AI 输入框：回车发送，Shift+回车不发', (t) async {
      _desktop();
      final sent = <String>[];
      await t.pumpWidget(
        _app(
          Scaffold(
            body: Composer(
              sendAction: TextInputAction.newline,
              onSubmit: sent.add,
            ),
          ),
        ),
      );
      await t.enterText(find.byType(TextField), '你好');
      await t.sendKeyDownEvent(LogicalKeyboardKey.shift);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.sendKeyUpEvent(LogicalKeyboardKey.shift);
      expect(sent, isEmpty);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(sent, ['你好']);
    });
  });
}
