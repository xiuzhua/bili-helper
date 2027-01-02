// 没网、网慢、B站 乱回话时：照样进得去、认得是谁、本地的都能用；网一通自己接上。
// 假的网装在最底下（HttpClientAdapter），上面走的都是真代码
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/desk_shell.dart';
import 'package:bili_helper/fastdl.dart';
import 'package:bili_helper/login_watch.dart';
import 'package:bili_helper/main.dart' as app;
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/online.dart';
import 'package:bili_helper/pages/discover_tab.dart';
import 'package:bili_helper/pages/downloads_page.dart';
import 'package:bili_helper/pages/gaokao_page.dart';
import 'package:bili_helper/pages/lesson_page.dart';
import 'package:bili_helper/pages/login_page.dart';
import 'package:bili_helper/pages/net_err.dart';
import 'package:bili_helper/pages/music_page.dart';
import 'package:bili_helper/pages/notebook_page.dart';
import 'package:bili_helper/pages/pgc_page.dart';
import 'package:bili_helper/pages/share_page.dart';
import 'package:bili_helper/pages/study_page.dart';
import 'package:bili_helper/pages/study_plan_page.dart';
import 'package:bili_helper/pages/videos_page.dart';
import 'package:bili_helper/pages/words_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/subs.dart';
import 'package:bili_helper/ui.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum Net { off, ok, slow, busy, html, risk, expired }

class _Net implements HttpClientAdapter {
  Net mode = Net.off;
  final asked = <String>[];

  int count(String path) => asked.where((u) => u.contains(path)).length;

  static final _navOk = {
    'isLogin': true,
    'mid': 10086,
    'uname': '秀猪',
    'money': 12.5,
    'face': '',
    'level_info': {'current_level': 5, 'current_exp': 18200, 'next_exp': 28800},
    'wbi_img': {
      'img_url': 'https://x/0123456789abcdef0123456789abcdef.png',
      'sub_url': 'https://x/fedcba9876543210fedcba9876543210.png',
    },
  };

  static ResponseBody _say(Object j, [int code = 200]) =>
      ResponseBody.fromString(
        j is String ? j : jsonEncode(j),
        code,
        headers: {
          'content-type': [j is String ? 'text/html' : 'application/json'],
        },
      );

  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? _,
    Future<void>? cancel,
  ) async {
    asked.add('${o.uri}');
    switch (mode) {
      case Net.off:
        throw DioException.connectionError(
          requestOptions: o,
          reason: 'Failed host lookup',
          error: const SocketException('Failed host lookup'),
        );
      case Net.slow:
        await Future<void>.delayed(const Duration(seconds: 14));
        throw DioException.connectionTimeout(
          timeout: const Duration(seconds: 15),
          requestOptions: o,
        );
      case Net.busy:
        return _say('<h1>502</h1>', 502);
      case Net.html:
        return _say('<html>请先登录 Wi-Fi</html>');
      case Net.risk:
        return _say({'code': -412, 'message': '请求被拦截'});
      case Net.ok || Net.expired:
        final p = o.uri.path;
        if (p.endsWith('interface/nav')) {
          return mode == Net.expired
              ? _say({
                  'code': -101,
                  'message': '账号未登录',
                  'data': {'isLogin': false},
                })
              : _say({'code': 0, 'data': _navOk});
        }
        if (p.endsWith('nav/stat')) {
          return _say({
            'code': 0,
            'data': {'following': 7, 'follower': 100000, 'dynamic_count': 3},
          });
        }
        if (p.endsWith('feed/rcmd')) {
          return _say({
            'code': 0,
            'data': {
              'item': [
                {
                  'id': 1,
                  'goto': 'av',
                  'bvid': 'BV1test1',
                  'title': '网通了才有的视频',
                  'pic': '',
                  'duration': 100,
                  'pubdate': 1766000000,
                  'owner': {'mid': 9, 'name': '某个 UP'},
                  'stat': {'view': 1000},
                },
              ],
            },
          });
        }
        return _say({'code': 0, 'data': <String, Object>{}});
    }
  }

  @override
  void close({bool force = false}) {}
}

final _net = _Net();
bool _ready = false;

Future<void> _login(WidgetTester t, {int mid = 10086}) => t.runAsync(
  () => BiliApi.I.restoreCookies([
    for (final (k, v) in [
      ('SESSDATA', 'demo'),
      ('bili_jct', 'demo'),
      ('DedeUserID', '$mid'),
    ])
      '$k=$v; Domain=.bilibili.com; Path=/',
  ]),
);

Future<void> _seed(
  WidgetTester t, [
  Map<String, Object> prefs = const {},
]) async {
  t.view.physicalSize = const Size(784, 1700);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({
    'newsSeen': '99.0.0',
    'lastRun': DateTime.now().millisecondsSinceEpoch,
    ...prefs,
  });
  await t.runAsync(() async {
    await Store.I.init();
    await BiliApi.I.init();
    if (!_ready) {
      _ready = true;
      BiliApi.I.dio.httpClientAdapter = _net;
    }
    await BiliApi.I.restoreCookies(const []);
  });
  _net
    ..mode = Net.off
    ..asked.clear();
  Online.I.reset();
  Batch.I.jobs.clear();
  LoginWatch.I
    ..health = null
    ..hide();
}

Widget _app(Widget home) => MaterialApp(
  navigatorKey: app.appNav,
  theme: appTheme(Brightness.light),
  home: home,
);

Future<void> _settle(WidgetTester t, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 12)),
    );
    await t.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _open(WidgetTester t, [Widget? home]) async {
  await t.pumpWidget(_app(home ?? const app.HomePage()));
  await _settle(t);
}

Future<void> _close(WidgetTester t) async {
  expect(t.takeException(), isNull);
  await t.pumpWidget(const SizedBox());
  await _settle(t, 2);
  await t.pump(const Duration(minutes: 2));
  Online.I.reset();
}

const _last =
    '{"in":true,"mid":10086,"name":"秀猪","money":3,"face":"","lv":5,"exp":1,"next":2,"vip":0,"vipL":""}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    NetGuard.I.start();
    final dir = Directory.systemTemp.createTempSync('offline').path;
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

  final stripe = find.byType(OfflineBar);
  final offText = find.textContaining('没连上网。单词');
  final qr = find.text('登录 B站');

  group('分得清', () {
    test('哪些算没网', () {
      final o = RequestOptions(path: '/');
      DioException e(DioExceptionType t, [Object? why]) =>
          DioException(requestOptions: o, type: t, error: why);
      for (final x in [
        e(DioExceptionType.connectionError),
        e(DioExceptionType.connectionTimeout),
        e(DioExceptionType.receiveTimeout),
        e(DioExceptionType.unknown, const SocketException('断了')),
        e(DioExceptionType.unknown, const HandshakeException('要先登录的 Wi-Fi')),
        const SocketException('断了'),
      ]) {
        expect(isOffline(x), isTrue, reason: '$x');
        expect(friendly(x), isNot(contains('Exception')));
      }
      for (final x in [
        e(DioExceptionType.badResponse),
        e(DioExceptionType.cancel),
        ApiError(-101, '没登录'),
        StateError('别的'),
        null,
      ]) {
        expect(isOffline(x), isFalse, reason: '$x');
      }
      expect(DlError.of('下载出错', const SocketException('x')).net, isTrue);
      expect(DlError.of('下载出错', StateError('x')).net, isFalse);
    });

    testWidgets('B站 亲口说没登录才算没登录；被拦、出故障、冒牌网页都不算', (t) async {
      await _seed(t);
      await t.runAsync(() async {
        _net.mode = Net.ok;
        expect((await BiliApi.I.nav()).isLogin, isTrue);
        _net.mode = Net.expired;
        expect((await BiliApi.I.nav()).isLogin, isFalse);
        for (final m in [Net.risk, Net.busy, Net.html, Net.off]) {
          _net.mode = m;
          await expectLater(BiliApi.I.nav(), throwsA(anything), reason: '$m');
        }
      });
    });
  });

  group('断了会自己试', () {
    testWidgets('越试越慢，通了说一声；切到后台不试', (t) async {
      Online.I.reset();
      var n = 0, back = 0, awake = true, up = false;
      void onBack() => back++;
      Online.I.back.addListener(onBack);
      Online.I.start(() async {
        n++;
        if (up) Online.I.got();
      }, awake: () => awake);
      Online.I.lost();
      await t.pump(const Duration(seconds: 3));
      expect(n, 0);
      await t.pump(const Duration(seconds: 1));
      expect(n, 1);
      await t.pump(const Duration(seconds: 6));
      expect(n, 2);
      awake = false;
      await t.pump(const Duration(seconds: 10));
      expect(n, 2, reason: '在后台不试');
      awake = true;
      up = true;
      await Online.I.poke();
      expect(n, 3);
      expect(Online.I.ok.value, isTrue);
      expect(back, 1);
      await t.pump(const Duration(minutes: 5));
      expect(n, 3, reason: '通了就不再试');
      // 刚通就又断：接着慢慢来，不从最勤的开始
      up = false;
      Online.I.lost();
      await t.pump(const Duration(seconds: 6));
      expect(n, 3);
      Online.I.back.removeListener(onBack);
      Online.I.reset();
    });
  });

  group('没网时打开', () {
    testWidgets('登录过的：直接进主页，认得是谁，没人叫你重新登录', (t) async {
      await _seed(t, {'navLast': _last});
      await _login(t);
      await _open(t);
      expect(qr, findsNothing);
      expect(find.textContaining('秀猪'), findsWidgets);
      expect(offText, findsOneWidget);
      expect(find.text('登录'), findsNothing);
      expect(LoginWatch.I.warning, isNull);
      expect(await t.runAsync(BiliApi.I.savedLogin), 10086, reason: '登录还在');
      // 断着的时候不去跑巡检、查订阅
      expect(_net.asked.where((u) => !u.contains('nav')), [
        'https://www.bilibili.com/',
      ]);
      await _close(t);
    });

    testWidgets('刚升级上来，还没存过样子：也进得去', (t) async {
      await _seed(t);
      await _login(t);
      await _open(t);
      expect(qr, findsNothing);
      expect(find.textContaining('UID 10086'), findsWidgets);
      await _close(t);
    });

    testWidgets('从没登录过：说清没网，点「先不登录」就进去，下次直接进', (t) async {
      await _seed(t);
      await _open(t);
      expect(qr, findsOneWidget);
      expect(find.textContaining('现在登不了'), findsOneWidget);
      await t.tap(find.text('先不登录，随便看看'));
      await _settle(t);
      expect(qr, findsNothing);
      expect(offText, findsOneWidget);
      await _close(t);
      await _open(t);
      expect(qr, findsNothing);
      await _close(t);
    });

    testWidgets('没网时退出登录：马上变成没登录，也不说成「过期」', (t) async {
      await _seed(t, {'navLast': _last, 'guestOk': true});
      await _login(t);
      await _open(t);
      expect(find.textContaining('秀猪'), findsWidgets);
      await t.runAsync(() => BiliApi.I.logout(server: false));
      await t.tap(find.text('再试'));
      await _settle(t);
      expect(find.textContaining('秀猪'), findsNothing);
      expect(find.text('登录'), findsWidgets);
      expect(find.textContaining('过期'), findsNothing);
      await _close(t);
    });
  });

  group('真过期还是过期', () {
    testWidgets('B站 说不认了：提示重新登录；下次没网打开也记得', (t) async {
      await _seed(t, {'navLast': _last});
      await _login(t);
      _net.mode = Net.expired;
      await _open(t);
      expect(qr, findsOneWidget);
      expect(find.textContaining('登录过期了'), findsOneWidget);
      await _close(t);
      _net.mode = Net.off;
      await _open(t);
      expect(qr, findsOneWidget);
      expect(find.textContaining('登录过期了'), findsOneWidget);
      await _close(t);
      // 又扫好了
      _net.mode = Net.ok;
      await _open(t);
      expect(qr, findsNothing);
      expect(find.textContaining('秀猪'), findsWidgets);
      expect(find.textContaining('过期'), findsNothing);
      await _close(t);
    });
  });

  group('网不正常', () {
    for (final m in [Net.slow, Net.busy, Net.html, Net.risk]) {
      testWidgets('${m.name}：一秒内进主页，还是登着的', (t) async {
        await _seed(t, {'navLast': _last});
        await _login(t);
        _net.mode = m;
        await _open(t);
        expect(qr, findsNothing);
        expect(find.textContaining('秀猪'), findsWidgets);
        await t.pump(const Duration(seconds: 40));
        await _settle(t, 3);
        expect(qr, findsNothing);
        expect(find.textContaining('过期'), findsNothing);
        expect(find.textContaining('Exception'), findsNothing);
        await _close(t);
      });
    }

    testWidgets('B站 出故障：半分钟后自己再问，好了就更新', (t) async {
      await _seed(t, {'navLast': _last});
      await _login(t);
      _net.mode = Net.busy;
      await _open(t);
      final n = _net.count('interface/nav');
      _net.mode = Net.ok;
      await t.pump(const Duration(seconds: 31));
      await _settle(t);
      expect(_net.count('interface/nav'), greaterThan(n));
      expect(find.textContaining('没问到登录状态'), findsNothing);
      await _close(t);
    });
  });

  group('网一通自己接上', () {
    testWidgets('主页：提醒条收起来，登录更新，发现页自己加载', (t) async {
      await _seed(t, {'navLast': _last});
      await _login(t);
      await _open(t);
      expect(offText, findsOneWidget);
      // 发现页第一次翻到才去要：没网时翻过去看一眼，再回主页等
      for (final i in [1, 0]) {
        t.widget<MzDock>(find.byType(MzDock)).onTap(i);
        await _settle(t, 4);
      }
      expect(find.byType(NetErr, skipOffstage: false), findsWidgets);
      _net.mode = Net.ok;
      await t.pump(const Duration(seconds: 5));
      await _settle(t, 10);
      expect(stripe, findsOneWidget);
      expect(offText, findsNothing);
      expect(find.byType(NetErr, skipOffstage: false), findsNothing);
      expect(find.text('网通了才有的视频', skipOffstage: false), findsWidgets);
      expect(jsonDecode(Store.I.str('navLast'))['money'], 12.5);
      await _close(t);
    });

    testWidgets('联网的页面：说没网、能再试，通了自己来', (t) async {
      await _seed(t);
      final pages = <String, Widget>{
        '发现': Scaffold(body: DiscoverTab(myMid: 1, onGoTasks: () {})),
        'UP 的视频': VideosPage(
          up: UpInfo(mid: 9, name: '某个 UP', face: ''),
          myMid: 1,
        ),
        '番剧': const PgcPage(seasonId: 1, title: '番'),
        '分享进来的': const SharePage(text: 'BV1xx411c7mD', myMid: 1),
      };
      for (final e in pages.entries) {
        _net
          ..mode = Net.off
          ..asked.clear();
        Online.I.reset();
        await _open(t, e.value);
        await t.pump(const Duration(seconds: 1));
        await _settle(t);
        expect(find.text('没连上网'), findsOneWidget, reason: e.key);
        expect(find.text('再试一次'), findsOneWidget, reason: e.key);
        expect(find.textContaining('Exception'), findsNothing, reason: e.key);
        final n = _net.asked.length;
        _net.mode = Net.ok;
        Online.I.got();
        await _settle(t);
        expect(_net.asked.length, greaterThan(n), reason: '${e.key} 没自己重新加载');
        expect(find.text('没连上网'), findsNothing, reason: e.key);
        await _close(t);
      }
    });

    testWidgets('登录页：没网拿不到二维码，通了自己出来', (t) async {
      await _seed(t);
      await _open(t, const LoginPage());
      expect(find.textContaining('连上会自己再来'), findsOneWidget);
      final n = _net.count('qrcode/generate');
      Online.I.got();
      await _settle(t);
      expect(_net.count('qrcode/generate'), n + 1);
      await _close(t);
    });

    testWidgets('拖进来、分享进来的链接：没网也不红屏', (t) async {
      await _seed(t, {'guestOk': true});
      await _open(t);
      DeskShell.onText!('https://www.bilibili.com/video/BV1xx411c7mD');
      await _settle(t, 8);
      expect(find.byType(SharePage), findsOneWidget);
      expect(find.text('没连上网'), findsOneWidget);
      await _close(t);
    });
  });

  testWidgets('存在本机的页面，没网全打得开，不碰网', (t) async {
    await _seed(t);
    for (final (name, page) in [
      ('单词', const WordsPage()),
      ('错题本', const WrongBookPage()),
      ('高考打卡', const GaokaoPage()),
      ('学习计划', const StudyPlanPage()),
      ('网课笔记', const LessonsPage()),
      ('学习', const NotebooksPage()),
      ('已下载', const DownloadsPage()),
      ('听歌', const MusicHomePage()),
    ]) {
      _net.asked.clear();
      await _open(t, page);
      expect(t.takeException(), isNull, reason: name);
      expect(find.byType(NetErr), findsNothing, reason: name);
      expect(find.textContaining('连不上'), findsNothing, reason: name);
      expect(_net.asked, isEmpty, reason: '$name 不该等网');
      await _close(t);
    }
  });

  test('下载：没网停下的，通了自己接着下；自己暂停的不动', () async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    final v = VideoItem(
      aid: 1,
      bvid: 'BV1test',
      title: '视频',
      upMid: 9,
      pubTs: 0,
      upName: 'UP',
    );
    Job j(JobState s, {bool net = false, DateTime? at}) => Job(v, JobKind.mp3)
      ..state = s
      ..waitNet = net
      ..retryAt = at;
    final wait = j(JobState.paused, net: true);
    final mine = j(JobState.paused);
    final soon = j(
      JobState.waiting,
      at: DateTime.now().add(const Duration(minutes: 9)),
    );
    final bad = j(JobState.failed);
    Batch.I.jobs
      ..clear()
      ..addAll([wait, mine, soon, bad]);
    Batch.I.netBack();
    expect(wait.state, isNot(JobState.paused));
    expect(wait.waitNet, isFalse);
    expect(mine.state, JobState.paused);
    expect(soon.backingOff, isFalse);
    expect(bad.state, JobState.failed);
    Batch.I.cancelAll();
    Batch.I.jobs.clear();
  });

  testWidgets('订阅：没网时查不到不算查过，通了马上能再查', (t) async {
    await _seed(t);
    await t.runAsync(
      () async => SubWatch.I.add(UpInfo(mid: 2, name: '乙', face: '')),
    );
    final was = Store.I.subsLastMs;
    await t.runAsync(SubWatch.I.checkNow);
    expect(Store.I.subsLastMs, was);
  });
}
