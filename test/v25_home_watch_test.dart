// 主页上的「在线看」：点一下就播、长按出菜单、专注时没有、关得掉、要不到时不碍事、
// 不重复去要、不用往下滚就看得到。不联网，接口全是假的。
import 'dart:io';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/backup.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/login_watch.dart';
import 'package:bili_helper/main.dart' show HomePage;
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/online.dart';
import 'package:bili_helper/pages/home_tab.dart';
import 'package:bili_helper/pages/home_watch.dart';
import 'package:bili_helper/pages/player_page.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/study_focus.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/widgets.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 都好 / 推荐不给、热门给 / 都不给（风控）/ 没网
enum _Net { ok, hotOnly, risk, off }

_Net _net = _Net.ok;
int _rcmd = 0, _hot = 0; // 各被问了几次
bool _ready = false;

/// 没登录的样子；签名用的两把假钥匙照样给
const _guest = {
  'isLogin': false,
  'wbi_img': {
    'img_url': 'https://x/0123456789abcdef0123456789abcdef.png',
    'sub_url': 'https://x/fedcba9876543210fedcba9876543210.png',
  },
};

Map<String, dynamic> _arc(String from, int i) => {
  'id': i,
  'aid': i,
  'goto': 'av',
  'bvid': 'BV$from$i',
  'title': '$from的视频 $i',
  'pic': '',
  'duration': 100 + i,
  'pubdate': 1766000000,
  'owner': {'mid': i, 'name': '阿婆 $i 号'},
  'stat': {'view': 1000 * i},
};

/// 第几批就从几百零一开始编号
List<Map<String, dynamic>> _some20(String from, int batch) => [
  for (var i = 1; i <= 20; i++) _arc(from, batch * 100 + i),
];

Object _answer(String path) {
  const no = {'code': -352, 'message': '风控校验失败'};
  if (path.endsWith('interface/nav')) return {'code': 0, 'data': _guest};
  if (path.endsWith('feed/rcmd')) {
    _rcmd++;
    return _net == _Net.ok
        ? {
            'code': 0,
            'data': <String, dynamic>{'item': _some20('推荐', _rcmd)},
          }
        : no;
  }
  if (path.endsWith('web-interface/popular')) {
    _hot++;
    return _net == _Net.risk
        ? no
        : {
            'code': 0,
            'data': <String, dynamic>{'list': _some20('热门', _hot)},
          };
  }
  return {'code': 0, 'data': <String, dynamic>{}};
}

Future<void> _api(WidgetTester t) async {
  if (_ready) return;
  _ready = true;
  await t.runAsync(() => BiliApi.I.init());
  BiliApi.I.dio.interceptors.insert(
    0,
    InterceptorsWrapper(
      onRequest: (o, h) {
        if (_net == _Net.off) {
          if (o.uri.path.endsWith('feed/rcmd')) _rcmd++;
          if (o.uri.path.endsWith('web-interface/popular')) _hot++;
          h.reject(
            DioException.connectionError(
              requestOptions: o,
              reason: '断了',
              error: const SocketException('断了'),
            ),
            true,
          );
          return;
        }
        final plain = o.responseType == ResponseType.plain;
        h.resolve(
          Response<dynamic>(
            requestOptions: o,
            statusCode: 200,
            data: plain ? '' : _answer(o.uri.path),
          ),
        );
      },
    ),
  );
}

void _size(WidgetTester t, double w, double h) {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Widget _app(Widget home, {double scale = 1, Brightness b = Brightness.light}) =>
    MaterialApp(
      theme: appTheme(b),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          textScaler: TextScaler.linear(scale),
          padding: const EdgeInsets.only(top: 28, bottom: 16),
          viewPadding: const EdgeInsets.only(top: 28, bottom: 16),
        ),
        child: child!,
      ),
      home: home,
    );

int _went = -1; // 点「更多」去了第几个标签

Widget _dash({int mid = 10086}) => Scaffold(
  body: HomeDashboard(
    nav: mid == 0 ? NavInfo.guest : NavInfo(true, mid, '秀猪', 3, level: 5),
    reward: null,
    status: '',
    onRefresh: () async {},
    onRun: () {},
    onSettings: () {},
    onTab: (i) => _went = i,
    onSearch: () {},
  ),
);

Future<void> _wait(WidgetTester t, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _open(WidgetTester t, [Widget? w]) async {
  await _api(t);
  await t.pumpWidget(_app(w ?? _dash()));
  await _wait(t);
}

Future<void> _close(WidgetTester t) async {
  expect(t.takeException(), isNull);
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2));
}

final _title = find.text('在线看');
Finder _v(int i, [String from = '推荐']) => find.text('$from的视频 $i');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    NetGuard.I.start(); // 先在外面开好，不把它的钟留在某一条测试里
    final dir = Directory.systemTemp.createTempSync('watch').path;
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
      'lastRun': DateTime.now().millisecondsSinceEpoch,
    });
    await Store.I.init();
    Batch.I.jobs.clear();
    LoginWatch.I.hide();
    Online.I.reset();
    HomeWatch.I.reset();
    _net = _Net.ok;
    _rcmd = _hot = 0;
    _went = -1;
  });

  testWidgets('点一下直接在线播；看完回来还是那一批，不再去要', (t) async {
    _size(t, 360, 800);
    await _open(t);
    await t.tap(_v(102));
    await t.tap(_v(102), warnIfMissed: false); // 手快连点两下，也只开一个
    await _wait(t);
    final p = t.widget<PlayerPage>(find.byType(PlayerPage));
    expect(p.video?.bvid, 'BV推荐102');
    t.state<NavigatorState>(find.byType(Navigator).first).pop();
    await _wait(t);
    expect(find.byType(PlayerPage), findsNothing);
    expect(_v(102), findsOneWidget);
    expect(_rcmd, 1);
    await _close(t);
  });

  testWidgets('长按、右键出菜单；点了不感兴趣马上没有，后面的补上来', (t) async {
    _size(t, 360, 800);
    await _open(t);
    expect(HomeWatch.I.vids.length, HomeWatch.most);
    await t.tap(_v(101), buttons: kSecondaryButton);
    await _wait(t, 2);
    expect(find.text('不感兴趣'), findsOneWidget);
    await t.binding.handlePopRoute();
    await _wait(t, 2);
    expect(find.text('不感兴趣'), findsNothing);
    await t.longPress(_v(101));
    await _wait(t, 2);
    expect(find.byType(PlayerPage), findsNothing);
    await t.ensureVisible(find.text('不感兴趣'));
    await _wait(t, 1);
    await t.tap(find.text('不感兴趣'));
    await _wait(t, 3);
    expect(_v(101), findsNothing);
    expect(_v(102), findsOneWidget);
    expect(HomeWatch.I.vids.length, HomeWatch.most);
    expect(_rcmd, 1);
    await _close(t);
  });

  testWidgets('发现页的筛选、屏蔽词在这里一样管用；全挡住了说一声', (t) async {
    _size(t, 360, 800);
    Store.I.dfBlock = '101'; // 空格是分隔符，写「阿婆 101 号」等于三个词
    await _open(t);
    expect(_v(101), findsNothing);
    expect(_v(102), findsOneWidget);
    await _close(t);
    Store.I.dfBlock = '阿婆';
    await _open(t);
    expect(_title, findsNothing);
    expect(find.textContaining('筛选挡住了'), findsOneWidget);
    await _close(t);
  });

  testWidgets('读屏念得出点了会播放；电脑上 Tab 过去按回车也能播', (t) async {
    _size(t, 1000, 800);
    await _open(t);
    expect(find.bySemanticsLabel(RegExp('^播放[^]*推荐的视频 101')), findsOneWidget);
    Focus.of(t.element(_v(101))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await _wait(t);
    expect(find.byType(PlayerPage), findsOneWidget);
    await _close(t);
  });

  testWidgets('换一批、更多；换不到时原来的留着', (t) async {
    _size(t, 360, 800);
    await _open(t);
    await t.tap(find.byTooltip('换一批'));
    await _wait(t);
    expect(_v(101), findsNothing);
    expect(_v(201), findsOneWidget);
    _net = _Net.risk;
    await t.tap(find.byTooltip('换一批'));
    await _wait(t, 3);
    expect(_v(201), findsOneWidget);
    await t.tap(find.text('更多'));
    expect(_went, 2);
    await _close(t);
  });

  testWidgets('翻到头就没了，不会自己接着要', (t) async {
    _size(t, 360, 800);
    await _open(t);
    final list = find.ancestor(
      of: _v(101),
      matching: find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
      ),
    );
    final p = t.state<ScrollableState>(list).position;
    for (var i = 0; i < 3; i++) {
      p.jumpTo(p.maxScrollExtent); // 没露过面的卡只是估的长度，多跳两次才到头
      await _wait(t, 2);
    }
    expect(_v(112), findsOneWidget);
    expect(_rcmd, 1);
    await _close(t);
  });

  testWidgets('专注时没有，也不去要；结束了才出来', (t) async {
    _size(t, 360, 800);
    await Store.I.setFlag('focusOn', true);
    await _open(t);
    expect(_title, findsNothing);
    expect(find.byType(Cover), findsNothing);
    expect(_rcmd + _hot, 0);
    await StudyFocus.I.stop();
    await _wait(t);
    expect(_title, findsOneWidget);
    expect(_v(101), findsOneWidget);
    // 看着看着开始专注：马上收走
    await Store.I.setFlag('focusOn', true);
    await StudyFocus.I.setLockSec(10);
    await t.pump();
    expect(_title, findsNothing);
    expect(_v(101), findsNothing);
    await _close(t);
  });

  testWidgets('关掉后没有，重开还是没有、也不去要；设置里能再打开', (t) async {
    _size(t, 360, 800);
    await _open(t);
    await t.tap(find.byTooltip('这一栏的选项'));
    await _wait(t, 2);
    await t.tap(find.text('主页不显示'));
    await _wait(t, 2);
    expect(_title, findsNothing);
    await _close(t);
    // 像重新打开 App 那样：内存里的都没了，只剩存着的设置
    HomeWatch.I.reset();
    await Store.I.init();
    await _open(t);
    expect(_title, findsNothing);
    expect(_rcmd, 1);
    await _close(t);

    await _open(t, const SettingsCategoryPage(cat: SettingsCat.look));
    await t.tap(find.text('主页放「在线看」'));
    await _wait(t, 2);
    await _close(t);
    await _open(t);
    expect(_title, findsOneWidget);
    await _close(t);
  });

  group('要不到', () {
    testWidgets('推荐不给就用热门', (t) async {
      _size(t, 360, 800);
      _net = _Net.hotOnly;
      await _open(t, _dash(mid: 0));
      expect(_v(101, '热门'), findsOneWidget);
      await _close(t);
    });

    testWidgets('都不给：只留一行，主页照常；点一下重试就有了', (t) async {
      _size(t, 360, 800);
      _net = _Net.risk;
      await _open(t);
      expect(_title, findsNothing);
      final again = find.textContaining('点一下重试');
      expect(again, findsOneWidget);
      expect(find.byType(PageView), findsOneWidget);
      expect(find.text('听歌'), findsOneWidget);
      expect(find.textContaining('风控'), findsNothing);
      final n = _rcmd;
      await t.pumpWidget(_app(_dash())); // 主页别的东西变了也不追着问
      await _wait(t);
      expect(_rcmd, n);
      _net = _Net.ok;
      await t.tap(again);
      await _wait(t);
      expect(_title, findsOneWidget);
      expect(again, findsNothing);
      await _close(t);
    });

    testWidgets('没网：收起来；网通了自己出来', (t) async {
      _size(t, 360, 800);
      _net = _Net.off;
      await _open(t);
      expect(_title, findsNothing);
      expect(find.textContaining('点一下重试'), findsNothing);
      expect(find.text('听歌'), findsOneWidget);
      expect(_hot, 0, reason: '没网就别再跑一趟热门');
      _net = _Net.ok;
      Online.I.got();
      await _wait(t);
      expect(_title, findsOneWidget);
      await _close(t);
    });
  });

  testWidgets('切走再回来、主页重新建出来，都不重复去要；换了账号才要新的', (t) async {
    _size(t, 392, 850);
    await _open(t, const HomePage());
    await _wait(t); // 开机那几步走完才轮到它
    expect(find.byType(Cover), findsWidgets);
    expect(_rcmd, 1, reason: '开机只问一次：发现页没翻到之前不要');
    void go(int i) =>
        t.widget<MzDock>(find.byType(MzDock)).onTap(i); // 0 主页 1 发现 4 任务
    go(1);
    await _wait(t);
    expect(find.byType(VideoHero).hitTestable(), findsOneWidget);
    final n = _rcmd;
    expect(n, 2, reason: '第一次翻到发现页，它自己要一批');
    for (final i in [4, 0, 1, 0]) {
      go(i);
      await _wait(t, 3);
    }
    expect(_title, findsOneWidget);
    expect(_rcmd, n);
    await _close(t);
    await _open(t, _dash(mid: 0));
    expect(_title, findsOneWidget);
    expect(_rcmd, n);
    await t.pumpWidget(_app(_dash(mid: 42)));
    await _wait(t);
    expect(_rcmd, n + 1);
    await _close(t);
  });

  test('主页不显示「在线看」：换设备时跟着备份走', () {
    expect(backupKeep(HomeWatch.key), isTrue);
    expect(backupTypeOf(HomeWatch.key), 'b');
  });

  for (final (w, h) in [(360.0, 800.0), (360.0, 640.0), (320.0, 568.0)]) {
    testWidgets('$w × $h：一打开、不用滚就看得到整排封面，在票上面', (t) async {
      _size(t, w, h);
      await _open(t, const HomePage());
      final cover = t.getRect(find.byType(Cover).first);
      expect(Rect.fromLTWH(0, 0, w, h).contains(cover.topLeft), isTrue);
      expect(
        cover.bottom,
        lessThanOrEqualTo(t.getRect(find.byType(MzDock)).top),
        reason: '被底栏挡住了',
      );
      expect(
        cover.bottom,
        lessThan(
          t.getRect(find.byType(PageView, skipOffstage: false).first).top,
        ),
      );
      await _close(t);
    });
  }

  for (final (w, h, s, b) in [
    (320.0, 568.0, 2.0, Brightness.dark),
    (360.0, 800.0, 1.0, Brightness.light),
    (360.0, 800.0, 2.0, Brightness.light),
    (780.0, 360.0, 1.3, Brightness.dark),
    (1280.0, 800.0, 1.0, Brightness.light),
  ]) {
    testWidgets('$w × $h 字 $s 倍：不溢出，加载前后一样高', (t) async {
      _size(t, w, h);
      await _api(t);
      await t.pumpWidget(_app(_dash(), scale: s, b: b));
      await t.pump();
      final row = find.byType(HomeWatchRow);
      expect(find.byType(Cover), findsNothing);
      final before = t.getSize(row).height;
      expect(before, greaterThan(100));
      await _wait(t);
      expect(find.byType(Cover), findsWidgets);
      expect(t.getSize(row).height, before);
      await _close(t);
    });
  }

  testWidgets('电脑上按住鼠标能左右拖', (t) async {
    Plat.desktop = true;
    addTearDown(() => Plat.desktop = false);
    _size(t, 1000, 800);
    await _open(t);
    final x = t.getTopLeft(_v(102)).dx;
    await t.drag(_v(102), const Offset(-150, 0), kind: PointerDeviceKind.mouse);
    await t.pump();
    expect(t.getTopLeft(_v(102)).dx, lessThan(x - 80));
    expect(find.byType(PlayerPage), findsNothing);
    await _close(t);
  });
}
