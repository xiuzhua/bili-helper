// iPhone 版的界面：左边缘划回去、刘海和底下横线、各种屏幕不溢出、
// 做不了的设置不出现、「iPhone 版的不同」写清楚。不联网。
// 安卓、电脑的样子由别的测试看着，这里只顺手确认没把它们带跑。
import 'dart:io';

import 'package:bili_helper/adapt.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/login_watch.dart';
import 'package:bili_helper/main.dart' show HomePage;
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/pages/gaokao_page.dart';
import 'package:bili_helper/pages/home_tab.dart';
import 'package:bili_helper/pages/ios_notes_page.dart';
import 'package:bili_helper/pages/lesson_page.dart';
import 'package:bili_helper/pages/music_page.dart';
import 'package:bili_helper/pages/notebook_page.dart';
import 'package:bili_helper/pages/plan_page.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/pages/study_plan_page.dart';
import 'package:bili_helper/pages/tasks_tab.dart';
import 'package:bili_helper/pages/theme_page.dart';
import 'package:bili_helper/pages/ups_tab.dart';
import 'package:bili_helper/pages/words_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/theme_ctl.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/zh_ios.dart';
import 'package:bili_helper/zh_text.dart';
import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart' show CupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);
final _nav = GlobalKey<NavigatorState>();

/// 名字、宽、高、四边让开多少（左上右下）
const _screens = <(String, double, double, EdgeInsets)>[
  ('SE 一代', 320, 568, EdgeInsets.only(top: 20)),
  ('SE', 375, 667, EdgeInsets.only(top: 20)),
  ('灵动岛', 393, 852, EdgeInsets.only(top: 59, bottom: 34)),
  ('灵动岛横屏', 852, 393, EdgeInsets.only(left: 59, right: 59, bottom: 21)),
  ('iPad', 820, 1180, EdgeInsets.only(top: 24, bottom: 20)),
  ('iPad 分屏', 320, 1180, EdgeInsets.only(top: 24, bottom: 20)),
];

void _screen(WidgetTester t, double w, double h, EdgeInsets p) {
  final pad = FakeViewPadding(
    left: p.left,
    top: p.top,
    right: p.right,
    bottom: p.bottom,
  );
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  t.view.padding = pad;
  t.view.viewPadding = pad;
  addTearDown(t.view.reset);
}

/// 和 main.dart 里 iPhone 版的配法一样
Widget _app(Widget home, {double scale = 1, bool still = false}) => MaterialApp(
  navigatorKey: _nav,
  locale: zhLocale,
  supportedLocales: const [zhLocale],
  localizationsDelegates: Plat.ios ? zhIosDelegates : zhDelegates,
  scrollBehavior: Plat.ios ? const IosScroll() : null,
  theme: appTheme(Brightness.light),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(
      c,
    ).copyWith(textScaler: TextScaler.linear(scale), reduceMotion: still),
    child: SideInset(child: child!),
  ),
  home: home,
);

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

/// 眼前所有的字
Iterable<String> _texts(WidgetTester t) => t
    .widgetList<Text>(find.byType(Text, skipOffstage: false))
    .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '');

Widget _home({String status = ''}) => Scaffold(
  body: HomeDashboard(
    nav: NavInfo(
      true,
      123456789,
      '一头名字有点长的小猪',
      12.5,
      level: 5,
      curExp: 15000,
      nextExp: 28800,
    ),
    reward: DailyReward(true, false, true, 20),
    status: status,
    onRefresh: () async {},
    onRun: () {},
    onSettings: () {},
    onTab: (_) {},
  ),
);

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

bool _ready = false;

/// 整个主页，接口全给假的
Future<void> _shell(WidgetTester t, {double scale = 1}) async {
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
  await t.pumpWidget(_app(const HomePage(), scale: scale));
  await _some(t, 8);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    NetGuard.I.start();
    final dir = Directory.systemTemp.createTempSync('ios_ui').path;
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
    Plat.ios = true;
    SharedPreferences.setMockInitialValues({
      'guestOk': true,
      'newsSeen': '99.0.0',
      'totalLikes': 123456,
      'totalCoins': 789,
      'totalDownloads': 4321,
      'ups': [
        '{"mid":1,"name":"短名","face":""}',
        '{"mid":2,"name":"一个名字特别特别特别长的 UP 主看看会不会溢出","face":""}',
      ],
    });
    await Store.I.init();
    Batch.I.jobs.clear();
    LoginWatch.I.hide();
  });
  tearDown(() => Plat.ios = false);

  group('左边缘往右划 = 返回', () {
    const page = ValueKey('second');

    Future<void> open(WidgetTester t, {bool still = false, Widget? w}) async {
      _screen(t, 393, 852, const EdgeInsets.only(top: 59, bottom: 34));
      await t.pumpWidget(
        _app(const Scaffold(body: Text('第一页')), still: still),
      );
      _nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              w ?? const Scaffold(key: page, body: Center(child: Text('第二页'))),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
    }

    Future<TestGesture> drag(WidgetTester t, double dx, {double x = 6}) async {
      final g = await t.startGesture(Offset(x, 420));
      await g.moveBy(const Offset(30, 0)); // 先过了「这是在划」的门槛
      await t.pump();
      await g.moveBy(Offset(dx, 0));
      await t.pump();
      return g;
    }

    testWidgets('页面跟着手指走，划过一半松手就回去', (t) async {
      await open(t);
      final g = await drag(t, 260);
      // 头一下的 30 算不算在内看手势什么时候认出来
      expect(t.getTopLeft(find.byKey(page)).dx, inInclusiveRange(258, 292));
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsNothing);
      expect(find.text('第一页'), findsOneWidget);
      expect(t.takeException(), isNull);
    }, variant: _ios);

    testWidgets('只划了一点点：弹回原处', (t) async {
      await open(t);
      final g = await drag(t, 90);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
      expect(t.getTopLeft(find.byKey(page)).dx, 0);
    }, variant: _ios);

    testWidgets('从屏幕中间开始划不算返回', (t) async {
      await open(t);
      final g = await drag(t, 180, x: 150);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
    }, variant: _ios);

    testWidgets('系统开了「减弱动态效果」也能划', (t) async {
      await open(t, still: true);
      final g = await drag(t, 260);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsNothing);
    }, variant: _ios);

    testWidgets('要先问一句的页面划不掉，左上角的返回照样有', (t) async {
      await open(
        t,
        w: PopScope(
          canPop: false,
          child: Scaffold(
            appBar: HueBar((z) => z.ai, title: const Text('第二页')),
          ),
        ),
      );
      final g = await drag(t, 260);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
      expect(find.byTooltip('返回'), findsOneWidget);
    }, variant: _ios);

    testWidgets('安卓版不变：划不动', (t) async {
      Plat.ios = false;
      await open(t);
      final g = await drag(t, 260);
      expect(t.getTopLeft(find.byKey(page)).dx, 0);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
    });
  });

  for (final (name, w, h, pad) in _screens) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('$name（字号 ×$scale）：主要页面都不溢出', (t) async {
        _screen(t, w, h, pad);
        for (final p in <Widget>[
          _home(status: '没问到登录状态：这一行也可能很长很长很长很长很长'),
          const Scaffold(body: TasksTab()),
          Scaffold(body: UpsTab(myMid: 1, onGoTasks: () {})),
          const MusicHomePage(),
          const NotebooksPage(),
          const WordsPage(),
          const GaokaoPage(),
          const StudyPlanPage(),
          const LessonsPage(),
          const ThemePage(),
          const PlanPage(),
          const IosNotesPage(),
          const SettingsPage(),
          for (final c in catsHere(SettingsCat.values))
            SettingsCategoryPage(cat: c),
        ]) {
          await t.pumpWidget(_app(p, scale: scale));
          await _some(t);
          expect(t.takeException(), isNull, reason: '${p.runtimeType}');
          await _close(t);
          expect(t.takeException(), isNull, reason: '${p.runtimeType} 关掉时');
        }
      }, variant: _ios);
    }

    testWidgets('$name：整个主页，五个标签都点得到', (t) async {
      _screen(t, w, h, pad);
      await _shell(t);
      final dock = find.byType(MzDock);
      expect(dock, findsOneWidget);
      for (var i = 1; i < 5; i++) {
        t.widget<MzDock>(dock).onTap(i);
        await _some(t);
        expect(t.takeException(), isNull, reason: '第 $i 个标签');
      }
      // 底下那条横线的地方不放字
      final label = find.descendant(of: dock, matching: find.text('任务'));
      if (label.evaluate().isNotEmpty) {
        expect(t.getRect(label).bottom, lessThanOrEqualTo(h - pad.bottom));
      }
      await _close(t);
    }, variant: _ios);
  }

  group('设置', () {
    testWidgets('没有「自动化」那一类，有「iPhone 版的不同」，点得开', (t) async {
      _screen(t, 393, 1900, const EdgeInsets.only(top: 59, bottom: 34));
      await t.pumpWidget(_app(const SettingsPage()));
      await _some(t);
      expect(find.byKey(const ValueKey('cat_auto')), findsNothing);
      for (final c in SettingsCat.values) {
        if (c == SettingsCat.auto) continue;
        expect(find.byKey(ValueKey('cat_${c.name}')), findsOneWidget);
      }
      await t.tap(find.byKey(const ValueKey('iosNotes')));
      await t.pumpAndSettle();
      expect(find.byType(IosNotesPage), findsOneWidget);
      await _close(t);
    }, variant: _ios);

    testWidgets('只有安卓、电脑才有的项和说法一个都不出现', (t) async {
      _screen(t, 393, 7000, const EdgeInsets.only(top: 59, bottom: 34));
      const no = [
        '电池优化',
        '自启动',
        '悬浮窗',
        '通知栏',
        '画中画',
        '所有文件访问',
        'Keystore',
        'Movies/',
        'APK',
        '小米',
        '华为',
        '托盘',
        '巡检',
        '自动点赞',
        '自动投币',
      ];
      final all = <String>[];
      for (final c in catsHere(SettingsCat.values)) {
        await t.pumpWidget(_app(SettingsCategoryPage(cat: c)));
        await _some(t);
        all.addAll(_texts(t));
        await _close(t);
      }
      for (final w in no) {
        expect(all.where((s) => s.contains(w)), isEmpty, reason: w);
      }
      expect(all, contains('只读模式'), reason: '从「自动化」挪过来的，不能丢');
      expect(all, contains('下载存在哪'));
      expect(all, isNot(contains('下载目录')));
    }, variant: _ios);

    testWidgets('搜「悬浮窗」会带到说明那一条，搜「投币」搜不出开关', (t) async {
      _screen(t, 393, 1900, const EdgeInsets.only(top: 59, bottom: 34));
      await t.pumpWidget(_app(const SettingsPage()));
      await _some(t);
      final box = find.byKey(const ValueKey('settingsSearch'));
      await t.enterText(box, '悬浮窗');
      await _some(t);
      expect(find.byKey(const ValueKey('iosNotes')), findsOneWidget);
      expect(find.byKey(const ValueKey('talkEntry')), findsNothing);
      await t.enterText(box, '投币');
      await _some(t);
      expect(find.text('自动投币'), findsNothing);
      await _close(t);
    }, variant: _ios);

    testWidgets('安卓版照旧：七类都在，没有 iPhone 那一条', (t) async {
      Plat.ios = false;
      _screen(t, 393, 1900, const EdgeInsets.only(top: 28, bottom: 16));
      await t.pumpWidget(_app(const SettingsPage()));
      await _some(t);
      for (final c in SettingsCat.values) {
        expect(find.byKey(ValueKey('cat_${c.name}')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('iosNotes')), findsNothing);
      await _close(t);
    });
  });

  testWidgets('「iPhone 版的不同」：每一条都写在页面上', (t) async {
    _screen(t, 393, 2400, const EdgeInsets.only(top: 59, bottom: 34));
    await t.pumpWidget(_app(const IosNotesPage()));
    await _some(t);
    for (final n in iosNotes) {
      expect(find.text(n.title), findsOneWidget);
      expect(find.text(n.text), findsOneWidget);
    }
    expect(iosNotes.map((n) => n.title).toSet().length, iosNotes.length);
    expect(iosNotes.any((n) => n.cant), isTrue);
    expect(iosNotes.any((n) => !n.cant), isTrue);
    await _close(t);
  }, variant: _ios);

  testWidgets('主页：没有巡检、@、点赞投币的数，状态照样看得到', (t) async {
    _screen(t, 393, 2600, const EdgeInsets.only(top: 59, bottom: 34));
    await t.pumpWidget(_app(_home(status: '登录过期了，重新扫一次码就好')));
    await _some(t);
    for (final s in ['自动巡检', '巡检计划', '累计战绩', '@ 名单', '累计点赞', '累计投币']) {
      expect(find.text(s), findsNothing, reason: s);
    }
    expect(find.text('累计下载'), findsOneWidget);
    expect(find.text('喜欢的歌'), findsOneWidget);
    expect(find.byKey(const ValueKey('homeStatus')), findsOneWidget);
    await _close(t);
  }, variant: _ios);

  testWidgets('UP 页：只能一起下载，没有全部点赞 / 投币', (t) async {
    _screen(t, 393, 852, const EdgeInsets.only(top: 59, bottom: 34));
    await t.pumpWidget(_app(Scaffold(body: UpsTab(myMid: 1, onGoTasks: () {}))));
    await _some(t);
    expect(_texts(t).where((s) => s.contains('投币')), isEmpty);
    await t.tap(find.text('一键处理全部'));
    await t.pumpAndSettle();
    expect(find.text('全部下载…'), findsOneWidget);
    expect(find.text('全部点赞'), findsNothing);
    expect(find.text('全部投币'), findsNothing);
    await _close(t);
  }, variant: _ios);

  test('明天预告：不提巡检，说清楚切走就不跑', () {
    final l = planLines(now: DateTime(2027, 1, 1, 9));
    expect(l.where((s) => s.contains('巡检')), isEmpty);
    expect(l.last, contains('iPhone'));
    Plat.ios = false;
    final a = planLines(now: DateTime(2027, 1, 1, 9));
    expect(a.first, '定时巡检：没开');
    expect(a.last, contains('手机上要 App 开着'));
  });

  testWidgets('外观：不给选「壁纸取色」', (t) async {
    _screen(t, 393, 1600, const EdgeInsets.only(top: 59, bottom: 34));
    await t.pumpWidget(_app(const ThemePage()));
    await _some(t);
    expect(find.byKey(const ValueKey('style-miao')), findsOneWidget);
    expect(find.byKey(const ValueKey('style-wallpaper')), findsNothing);
    expect(find.byKey(const ValueKey('style-catppuccin')), findsOneWidget);
    await _close(t);
  }, variant: _ios);

  test('从安卓备份里带来的「壁纸取色」换成自选色，颜色留着', () async {
    SharedPreferences.setMockInitialValues({
      'miaoSkin': true,
      'themeStyle': 'wallpaper',
      'themeSeed': 'ff2bb673',
    });
    await Store.I.init();
    await ThemeCtl.I.load();
    expect(ThemeCtl.I.prefs.style, AppStyle.custom);
    expect(ThemeCtl.I.prefs.seed, const Color(0xFF2BB673));
    await ThemeCtl.I.update(
      ThemeCtl.I.prefs.copyWith(style: AppStyle.wallpaper),
    );
    expect(ThemeCtl.I.prefs.style, AppStyle.custom);
    await ThemeCtl.I.update(const ThemePrefs());
  });

  test('缺的字用苹方简体补，安卓不受影响', () {
    final t = appTheme(Brightness.light);
    expect(t.textTheme.bodyMedium!.fontFamilyFallback, contains('PingFang SC'));
    expect(titleFallback, contains('PingFang SC'));
    Plat.ios = false;
    final a = appTheme(Brightness.light);
    expect(a.textTheme.bodyMedium!.fontFamilyFallback ?? const [], isEmpty);
    expect(titleFallback, serifFallback);
  });

  testWidgets('长按菜单是中文的', (t) async {
    late BuildContext c;
    await t.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            c = context;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(CupertinoLocalizations.of(c).pasteButtonLabel, '粘贴');
    expect(CupertinoLocalizations.of(c).selectAllButtonLabel, '全选');
    expect(WidgetsLocalizations.of(c).lookUpButtonLabel, '查询');
    expect(MaterialLocalizations.of(c).backButtonTooltip, '返回');
  }, variant: _ios);

  testWidgets('数字键盘没有回车：拖一下列表就收起来', (t) async {
    _screen(t, 393, 852, const EdgeInsets.only(top: 59, bottom: 34));
    final f = FocusNode();
    addTearDown(f.dispose);
    await t.pumpWidget(
      _app(
        Scaffold(
          body: ListView(
            children: [
              TextField(focusNode: f, keyboardType: TextInputType.number),
              for (var i = 0; i < 40; i++) ListTile(title: Text('第 $i 行')),
            ],
          ),
        ),
      ),
    );
    await t.tap(find.byType(TextField));
    await t.pump();
    expect(f.hasFocus, isTrue);
    await t.drag(find.text('第 5 行'), const Offset(0, -120));
    await t.pumpAndSettle();
    expect(f.hasFocus, isFalse);
  }, variant: _ios);
}
