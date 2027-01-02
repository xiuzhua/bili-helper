// 视频点一下就在线看，右上角的小框才是选中；勾了一个以后点卡片接着勾，全取消了又是看。
// 每种列表都走真页面，接口和系统播放器换成假的，不联网。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/guide.dart';
import 'package:bili_helper/kw_subs.dart';
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/pages/discover_tab.dart';
import 'package:bili_helper/pages/episodes_page.dart';
import 'package:bili_helper/pages/kw_subs_page.dart';
import 'package:bili_helper/pages/me_page.dart';
import 'package:bili_helper/pages/player_page.dart';
import 'package:bili_helper/pages/share_page.dart';
import 'package:bili_helper/pages/videos_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/widgets.dart';
import 'package:dio/dio.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

VideoItem _v(int i) => VideoItem(
  aid: i,
  bvid: 'BV1test$i',
  title: '第 $i 个视频',
  upMid: 9,
  upName: '某个 UP',
  pubTs: 1766000000,
  duration: '10:00',
  play: '1234567',
);

/// 假播放器：记下开了哪个地址、放了几次、跳到哪；[hold] 里的地址要等放行才打得开
class _Video extends VideoPlayerPlatform {
  final opened = <String>[];
  final played = <String>[];
  final seeks = <Duration>[];
  final hold = <String, Completer<void>>{};
  final dud = <String>{}; // 打不开，但不报错（电脑版就是这样）
  final lines = <StreamController<VideoEvent>>[];
  final paused = <String>[];
  final speeds = <(String, double)>[];
  final vols = <(String, double)>[];
  void reset() {
    paused.clear();
    dud.clear();
    lines.clear();
    speeds.clear();
    vols.clear();
    opened.clear();
    played.clear();
    seeks.clear();
    hold.clear();
  }

  @override
  Future<void> init() async {}
  @override
  Future<void> dispose(int id) async {}
  @override
  Future<int?> create(DataSource d) async {
    opened.add(Uri.parse(d.uri!).pathSegments.last);
    return opened.length;
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions o) =>
      create(o.dataSource);
  @override
  Stream<VideoEvent> videoEventsFor(int id) async* {
    await hold[opened[id - 1]]?.future;
    final ok = !dud.contains(opened[id - 1]);
    yield VideoEvent(
      eventType: VideoEventType.initialized,
      duration: ok ? const Duration(minutes: 10) : null,
      size: ok ? const Size(1920, 1080) : null,
      rotationCorrection: 0,
    );
    final more = StreamController<VideoEvent>();
    lines.add(more);
    yield* more.stream;
  }

  @override
  Future<void> setLooping(int id, bool l) async {}
  @override
  Future<void> play(int id) async => played.add(opened[id - 1]);
  @override
  Future<void> pause(int id) async => paused.add(opened[id - 1]);
  @override
  Future<void> setVolume(int id, double v) async =>
      vols.add((opened[id - 1], v));
  @override
  Future<void> setPlaybackSpeed(int id, double v) async =>
      speeds.add((opened[id - 1], v));
  @override
  Future<void> seekTo(int id, Duration p) async => seeks.add(p);
  @override
  Future<Duration> getPosition(int id) async => const Duration(seconds: 30);
  @override
  Widget buildView(int id) => const ColoredBox(color: Colors.black);
  @override
  Widget buildViewWithOptions(VideoViewOptions o) => buildView(1);
}

final _video = _Video();

Map<String, dynamic> _arc(int i) => {
  'id': i,
  'aid': i,
  'goto': 'av',
  'bvid': 'BV1test$i',
  'title': '第 $i 个视频',
  'pic': '',
  'duration': 600,
  'pubdate': 1766000000,
  'owner': {'mid': 9, 'name': '某个 UP'},
  'stat': {'view': 1000 * i},
};

/// 两个分P：cid = 视频号 × 10 + 第几P
Map<String, dynamic> _say(RequestOptions o) {
  final p = o.uri.path, q = o.uri.queryParameters;
  Map<String, dynamic> ok(Map<String, dynamic> d) => {'code': 0, 'data': d};
  if (p.endsWith('interface/nav')) {
    return ok({
      'isLogin': true,
      'mid': 10086,
      // 签名要两把钥匙，给假的
      'wbi_img': {
        'img_url': 'https://x/0123456789abcdef0123456789abcdef.png',
        'sub_url': 'https://x/fedcba9876543210fedcba9876543210.png',
      },
    });
  }
  if (p.endsWith('feed/rcmd')) {
    return ok({
      'item': [for (var i = 1; i < 9; i++) _arc(i)],
    });
  }
  if (p.endsWith('arc/search')) {
    return ok({
      'list': {
        'vlist': [
          for (var i = 1; i < 5; i++) {..._arc(i), 'length': '10:00'},
        ],
      },
      'page': {'count': 4},
    });
  }
  if (p.endsWith('web-interface/view')) {
    final i =
        int.tryParse('${q['bvid']}'.replaceAll('BV1test', '')) ??
        int.parse('${q['aid']}');
    if (i == 404) return {'code': -404, 'message': '啥都木有'};
    return ok({
      ..._arc(i),
      if (i == 77)
        'redirect_url': 'https://www.bilibili.com/bangumi/play/ep4567',
      'pages': [
        for (var n = 1; n < 3; n++)
          {'cid': i * 10 + n, 'page': n, 'part': '第 $n 节', 'duration': 600},
      ],
    });
  }
  if (p.endsWith('wbi/playurl')) {
    if ('${q['cid']}'.startsWith('77')) {
      return {'code': -404, 'message': '啥都木有'};
    }
    if (_qnBad && q['qn'] == '32') return {'code': -400, 'message': '请求错误'};
    return ok({
      'quality': int.parse('${q['qn']}'),
      'accept_quality': [64, 32],
      'accept_description': ['720P', '480P'],
      'durl': [
        {
          'url':
              'https://cdn.test/${q['cid']}${q['qn'] == '64' ? '' : '_${q['qn']}'}.mp4',
          'backup_url': ['https://cdn2.test/b${q['cid']}.mp4'],
        },
      ],
    });
  }
  return ok({});
}

bool _ready = false;
bool _qnBad = false; // 480P 拿不到

Future<void> _some(WidgetTester t, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _open(
  WidgetTester t,
  Widget home, {
  double w = 392,
  double h = 850,
  double text = 1,
  Brightness b = Brightness.light,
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
        onRequest: (o, h) => h.resolve(
          Response(requestOptions: o, statusCode: 200, data: _say(o)),
        ),
      ),
    );
  }
  await t.pumpWidget(
    MaterialApp(
      theme: appTheme(b),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: home,
    ),
  );
  await _some(t);
}

Future<void> _back(WidgetTester t) async {
  t.state<NavigatorState>(find.byType(Navigator).first).pop();
  await _some(t, 3);
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2)); // 把提示、淡出这些定时器放完
}

Finder _box(String title) => find.bySemanticsLabel('选中：$title');

/// 眼前勾上了几个
int _picked(WidgetTester t) => t.allWidgets
    .where(
      (w) => switch (w) {
        VideoCard(:final selected) ||
        VideoHero(:final selected) ||
        VideoTile(:final selected) ||
        PickRow(:final selected) => selected,
        _ => false,
      },
    )
    .length;

VideoDetail _detail({bool season = false}) => VideoDetail(
  video: _v(1),
  pages: [
    for (var n = 1; n < 4; n++)
      VideoPart(cid: 10 + n, page: n, title: '第 $n 节', duration: '10:00'),
  ],
  seasonTitle: season ? '一个合集' : '',
  episodes: season ? [for (var i = 1; i < 5; i++) _v(i)] : const [],
  episodeSections: season ? const ['', '', '', ''] : const [],
);

/// 每种能勾的视频列表：(名字, 页面, 第一个的标题, 第二个的标题)
final _lists = <(String, Widget Function(), String, String)>[
  (
    '发现',
    () => Scaffold(body: DiscoverTab(myMid: 1, onGoTasks: () {})),
    '第 2 个视频',
    '第 3 个视频',
  ),
  (
    '我的主页、收藏夹、稍后再看、历史',
    () => Scaffold(
      body: FeedView(
        feed: PageFeed(
          (_) async => ([for (var i = 1; i < 5; i++) _v(i)], false, 4),
        ),
        myMid: 1,
        showUp: true,
      ),
    ),
    '第 1 个视频',
    '第 2 个视频',
  ),
  (
    'UP 投稿',
    () => VideosPage(
      up: UpInfo(mid: 9, name: '某个 UP', face: ''),
      myMid: 1,
    ),
    '第 1 个视频',
    '第 2 个视频',
  ),
  (
    '合集',
    () => EpisodesPage(detail: _detail(season: true), myMid: 1),
    '第 1 个视频',
    '第 2 个视频',
  ),
  ('分P', () => EpisodesPage(detail: _detail(), myMid: 1), '第 1 节', '第 2 节'),
  ('关键词新发现', () => const KwSubsPage(), '第 1 个视频', '第 2 个视频'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    VideoPlayerPlatform.instance = _video;
    NetGuard.I.start();
    final dir = Directory.systemTemp.createTempSync('v25_tap').path;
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
    SharedPreferences.setMockInitialValues({'newsSeen': '99.0.0'});
    await Store.I.init();
    await KwSubs.setFound([for (var i = 1; i < 4; i++) KwHit('翻唱', _v(i))]);
    Batch.I.jobs.clear();
    _video.reset();
    _qnBad = false;
  });

  group('每种列表', () {
    for (final (name, page, a, b) in _lists) {
      testWidgets('$name：点一下就看；小框只选中；勾了以后点卡片接着勾；全取消了又是看', (t) async {
        await _open(t, page());
        // 点卡片 = 在线看，什么都没勾上
        await t.tap(find.text(a));
        await _some(t);
        expect(find.byType(PlayerPage), findsOneWidget);
        expect(_video.played, hasLength(1), reason: '真放起来了');
        await _back(t);
        expect(find.byType(PlayerPage), findsNothing);
        expect(_picked(t), 0);

        // 小框只选中，不播放
        await t.tap(_box(a));
        await _some(t, 3);
        expect(find.byType(PlayerPage), findsNothing);
        expect(_picked(t), 1);

        // 正在选：点另一张卡片是加选，再点一下是取消
        await t.tap(find.text(b));
        await _some(t, 2);
        expect(find.byType(PlayerPage), findsNothing);
        expect(_picked(t), 2);
        await t.tap(find.text(b));
        await _some(t, 2);
        expect(_picked(t), 1);

        // 最后一个也取消了：又变回点一下就看
        await t.tap(_box(a));
        await _some(t, 2);
        expect(_picked(t), 0);
        await t.tap(find.text(b));
        await _some(t);
        expect(find.byType(PlayerPage), findsOneWidget);
        expect(t.takeException(), isNull);
        await _close(t);
      });
    }

    testWidgets('分享进来的：默认全勾着，点卡片还是看，小框才是不要它', (t) async {
      await _open(
        t,
        const SharePage(
          text:
              'https://www.bilibili.com/video/BV1test11111\n'
              'https://www.bilibili.com/video/BV1test22222',
          myMid: 1,
        ),
      );
      expect(_picked(t), 2);
      await t.tap(_box('第 11111 个视频'));
      await _some(t, 2);
      expect(find.byType(PlayerPage), findsNothing);
      expect(_picked(t), 1);
      await t.tap(find.text('第 22222 个视频'));
      await _some(t);
      expect(find.byType(PlayerPage), findsOneWidget);
      await _back(t);
      expect(_picked(t), 1, reason: '看一眼不影响勾选');
      await _close(t);
    });

    testWidgets('发现页的大图也一样', (t) async {
      await _open(t, Scaffold(body: DiscoverTab(myMid: 1, onGoTasks: () {})));
      await t.tap(_box('第 1 个视频'));
      await _some(t, 2);
      expect(t.widget<VideoHero>(find.byType(VideoHero)).selected, isTrue);
      await t.tap(find.text('清空'));
      await _some(t, 2);
      await t.tapAt(t.getCenter(find.byType(VideoHero)));
      await _some(t);
      expect(find.byType(PlayerPage), findsOneWidget);
      await _close(t);
    });

    testWidgets('长按还是那份菜单，里面也有「在线看」', (t) async {
      await _open(t, Scaffold(body: DiscoverTab(myMid: 1, onGoTasks: () {})));
      await t.longPress(find.text('第 2 个视频'));
      await _some(t, 3);
      expect(find.byType(PlayerPage), findsNothing);
      expect(find.text('只听声音'), findsOneWidget);
      await t.tap(find.text('在线看'));
      await _some(t);
      expect(find.byType(PlayerPage), findsOneWidget);
      await _close(t);
    });
  });

  group('返回和连点', () {
    for (final (name, page, a, _) in _lists.skip(1)) {
      testWidgets('$name：勾着的时候按返回先清掉，再按才退出去', (t) async {
        await _open(t, const Scaffold());
        unawaited(
          t
              .state<NavigatorState>(find.byType(Navigator).first)
              .push(MaterialPageRoute<void>(builder: (_) => page())),
        );
        await _some(t);
        await t.tap(_box(a));
        await _some(t, 2);
        expect(_picked(t), 1);
        await t.binding.handlePopRoute();
        await _some(t, 3);
        expect(_picked(t), 0);
        expect(find.text(a), findsOneWidget, reason: '还在这一页');
        await t.binding.handlePopRoute();
        await _some(t, 3);
        expect(find.text(a), findsNothing);
        await _close(t);
      });
    }

    testWidgets('好几个标签：别的标签里勾着，不挡眼前这个的返回', (t) async {
      final feeds = [
        for (var k = 0; k < 2; k++)
          PageFeed((_) async => ([_v(k * 10 + 1), _v(k * 10 + 2)], false, 2)),
      ];
      await _open(t, const Scaffold());
      unawaited(
        t
            .state<NavigatorState>(find.byType(Navigator).first)
            .push(
              MaterialPageRoute<void>(
                builder: (_) => DefaultTabController(
                  length: 2,
                  child: Scaffold(
                    body: TabBarView(
                      children: [
                        for (var k = 0; k < 2; k++)
                          FeedView(tab: k, feed: feeds[k], myMid: 1),
                      ],
                    ),
                  ),
                ),
              ),
            ),
      );
      await _some(t);
      await t.tap(_box('第 1 个视频'));
      await _some(t, 2);
      await t.fling(find.byType(TabBarView), const Offset(-300, 0), 1200);
      await _some(t);
      expect(find.text('第 11 个视频'), findsOneWidget);
      await t.binding.handlePopRoute();
      await _some(t, 3);
      expect(find.byType(TabBarView), findsNothing);
      await _close(t);
    });

    testWidgets('手快连点两下只开一个；看完回来还在原来滚到的地方', (t) async {
      await _open(t, Scaffold(body: DiscoverTab(myMid: 1, onGoTasks: () {})));
      await t.ensureVisible(find.text('第 7 个视频'));
      await _some(t, 2);
      final y = t.getTopLeft(find.text('第 7 个视频')).dy;
      await t.tap(find.text('第 7 个视频'));
      await t.tap(find.text('第 7 个视频'), warnIfMissed: false);
      await _some(t);
      await _back(t);
      expect(find.byType(PlayerPage), findsNothing, reason: '退一次就回到列表');
      expect(t.getTopLeft(find.text('第 7 个视频')).dy, y);
      await _close(t);
    });

    testWidgets('发现页：长按点了不感兴趣，那张马上没有', (t) async {
      await _open(t, Scaffold(body: DiscoverTab(myMid: 1, onGoTasks: () {})));
      await t.longPress(find.text('第 2 个视频'));
      await _some(t, 3);
      await t.ensureVisible(find.text('不感兴趣'));
      await _some(t, 1);
      await t.tap(find.text('不感兴趣'));
      await _some(t, 3);
      expect(find.text('第 2 个视频'), findsNothing);
      expect(find.text('第 3 个视频'), findsOneWidget);
      await _close(t);
    });
  });

  group('批量还好用', () {
    testWidgets('UP 投稿：全选四个，再点卡片去掉一个，下载面板照样出来', (t) async {
      await _open(
        t,
        VideosPage(
          up: UpInfo(mid: 9, name: '某个 UP', face: ''),
          myMid: 1,
        ),
      );
      await t.tap(find.text('全选'));
      await _some(t, 3);
      expect(find.text('已选 4 个'), findsOneWidget);
      await t.tap(find.text('第 2 个视频'));
      await _some(t, 2);
      expect(find.text('已选 3 个'), findsOneWidget);
      await t.tap(find.byTooltip('下载'));
      await _some(t, 3);
      expect(find.byType(PlayerPage), findsNothing);
      expect(find.textContaining('开始下载'), findsWidgets);
      await _close(t);
    });

    testWidgets('发现：全选已加载，清空后点开就看', (t) async {
      await _open(t, Scaffold(body: DiscoverTab(myMid: 1, onGoTasks: () {})));
      await t.tap(find.text('全选已加载'));
      await _some(t, 2);
      expect(find.textContaining('已选 8 个'), findsOneWidget);
      await t.tap(find.text('清空'));
      await _some(t, 2);
      await t.tap(find.text('第 2 个视频'));
      await _some(t);
      expect(find.byType(PlayerPage), findsOneWidget);
      await _close(t);
    });
  });

  group('小框和卡片', () {
    for (final (name, make) in <(String, Widget Function(VoidCallback, VoidCallback))>[
      (
        '卡片',
        (tap, pick) => SizedBox(
          width: 180,
          height: 200,
          child: VideoCard(_v(1), selected: false, onTap: tap, onPick: pick),
        ),
      ),
      (
        '大图',
        (tap, pick) =>
            VideoHero(_v(1), selected: false, onTap: tap, onPick: pick),
      ),
      (
        '一行',
        (tap, pick) =>
            VideoTile(_v(1), selected: false, onTap: tap, onPick: pick),
      ),
    ]) {
      testWidgets('$name：小框能点的地方至少 44×44，点偏一点不会播放', (t) async {
        var play = 0, pick = 0;
        await _open(
          t,
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: make(() => play++, () => pick++),
            ),
          ),
        );
        final r = t.getRect(_box('第 1 个视频'));
        expect(r.width, greaterThanOrEqualTo(44));
        expect(r.height, greaterThanOrEqualTo(44));
        for (final p in [
          r.topLeft + const Offset(3, 3),
          r.bottomLeft + const Offset(3, -3),
          r.bottomRight + const Offset(-3, -3),
        ]) {
          await t.tapAt(p);
          await t.pump(const Duration(milliseconds: 800)); // 等按下的回弹走完
        }
        expect((play, pick), (0, 3));
        await t.tapAt(r.bottomLeft + const Offset(-12, 8));
        await t.pump(const Duration(milliseconds: 400));
        expect((play, pick), (1, 3));
        await _close(t);
      });
    }

    testWidgets('读屏分得清「播放」和「选中」；不能勾的列表没有小框', (t) async {
      Widget page(bool picking, {bool pick = true}) => Scaffold(
        body: VideoTile(
          _v(1),
          selected: picking,
          picking: picking,
          onTap: () {},
          onPick: pick ? () {} : null,
        ),
      );
      await _open(t, page(false));
      expect(find.bySemanticsLabel(RegExp('^播放')), findsOneWidget);
      expect(_box('第 1 个视频'), findsOneWidget);
      await _open(t, page(true));
      expect(find.bySemanticsLabel(RegExp('^播放')), findsNothing);
      expect(find.bySemanticsLabel(RegExp('^取消选中')), findsOneWidget);
      await _open(t, page(false, pick: false));
      expect(_box('第 1 个视频'), findsNothing);
      await _close(t);
    });

    testWidgets('电脑上右键一行也是菜单，不会播放', (t) async {
      Plat.desktop = true;
      addTearDown(() => Plat.desktop = false);
      var play = 0, menu = 0;
      await _open(
        t,
        Scaffold(
          body: PickRow(
            title: '第 1 节',
            selected: false,
            picking: false,
            onTap: () => play++,
            onPick: () {},
            onLongPress: () => menu++,
          ),
        ),
      );
      await t.tap(
        find.text('第 1 节'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await t.pump(const Duration(milliseconds: 400));
      expect((play, menu), (0, 1));
      await _close(t);
    });
  });

  group('小屏大字不溢出', () {
    for (final (name, page, _, _) in _lists) {
      testWidgets(name, (t) async {
        await _open(t, page(), w: 320, h: 568, text: 2, b: Brightness.dark);
        expect(t.takeException(), isNull);
        final box = find.bySemanticsLabel(RegExp('^选中：')).first;
        await t.ensureVisible(box);
        await _some(t, 2);
        await t.tap(box, warnIfMissed: false);
        await _some(t, 3);
        expect(t.takeException(), isNull);
        await _close(t);
      });
    }

    testWidgets('播放页', (t) async {
      await _open(t, PlayerPage.online(_v(1)), w: 320, h: 568, text: 2);
      expect(t.takeException(), isNull);
      await _close(t);
    });
  });

  group('播放页', () {
    testWidgets('不往下翻就能下载、加歌单、点更多；更多里不再有「在线看」', (t) async {
      await _open(t, PlayerPage.online(_v(1)));
      expect(_video.played, ['11.mp4'], reason: '多P 从第一P 放');
      expect(find.text('下载这一P').hitTestable(), findsOneWidget);
      expect(find.byTooltip('加到歌单').hitTestable(), findsOneWidget);
      await t.tap(find.byTooltip('更多'));
      await _some(t, 3);
      expect(find.text('选集 / 分P'), findsOneWidget);
      expect(find.text('评论区'), findsOneWidget);
      expect(find.text('在线看'), findsNothing);
      // 只是看一眼就关掉：接着放
      final n = _video.played.length;
      await _back(t);
      expect(_video.played.length, n + 1);
      await _close(t);
    });

    testWidgets('专注的时候，点开看也带不出评论区；发现页还是只有搜索', (t) async {
      await Store.I.setFlag('focusOn', true);
      await _open(t, PlayerPage.online(_v(1)));
      await t.tap(find.byTooltip('更多'));
      await _some(t, 3);
      expect(find.text('选集 / 分P'), findsOneWidget);
      expect(find.text('评论区'), findsNothing);
      expect(find.text('抓取评论'), findsNothing);
      await _close(t);
      await _open(t, Scaffold(body: DiscoverTab(myMid: 1, onGoTasks: () {})));
      expect(find.byType(VideoCard), findsNothing);
      expect(find.byType(VideoHero), findsNothing);
      await _close(t);
    });

    testWidgets('又点开刚才那个：接着上次的分P 和时间；点别的从头来', (t) async {
      Future<void> last(int sec) => Store.I.setStr(
        'lastPlay',
        jsonEncode({'bvid': 'BV1test1', 'aid': 1, 'cid': 12, 'sec': sec}),
      );
      await last(200);
      await _open(t, PlayerPage.online(_v(1)));
      expect(_video.played, ['12.mp4']);
      expect(_video.seeks, [const Duration(seconds: 200)]);
      await _close(t);

      // 上次看到最后了：那一P 从头放
      _video.reset();
      await last(596);
      await _open(t, PlayerPage.online(_v(1)));
      expect(_video.played, ['12.mp4']);
      expect(_video.seeks, isEmpty);
      await _close(t);

      _video.reset();
      await last(200);
      await _open(t, PlayerPage.online(_v(2)));
      expect(_video.played, ['21.mp4']);
      expect(_video.seeks, isEmpty);
      await _close(t);

      // 指明了哪一P 的，听它的
      _video.reset();
      await last(200);
      await _open(t, PlayerPage.online(_v(1), cid: 11));
      expect(_video.played, ['11.mp4']);
      expect(_video.seeks, isEmpty);
      await _close(t);
    });

    testWidgets('被删了的视频：说人话，能重试也能退出去', (t) async {
      await _open(t, const Scaffold());
      unawaited(
        t
            .state<NavigatorState>(find.byType(Navigator).first)
            .push(
              MaterialPageRoute<void>(
                builder: (_) => PlayerPage.online(_v(404)),
              ),
            ),
      );
      await _some(t);
      expect(find.textContaining('可能已删除'), findsOneWidget);
      expect(find.text('再试一次'), findsOneWidget);
      await t.tap(find.byTooltip('返回'));
      await _some(t, 3);
      expect(find.byType(PlayerPage), findsNothing);
      await _close(t);
    });

    testWidgets('番剧：说清楚是番剧，能去 B站 看；没放起来的不顶掉「上次看到」', (t) async {
      final links = <String>[];
      final m =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const ch = MethodChannel('bili_helper/files');
      m.setMockMethodCallHandler(ch, (c) async {
        if (c.method == 'openLink') links.add('${(c.arguments as Map)['url']}');
        return null;
      });
      addTearDown(() => m.setMockMethodCallHandler(ch, (_) async => null));
      const mine = '{"bvid":"BV1test1","aid":1,"cid":12,"sec":200}';
      await Store.I.setStr('lastPlay', mine);
      await _open(t, PlayerPage.online(_v(77)), w: 320, h: 568);
      expect(find.textContaining('这是番剧'), findsOneWidget);
      await t.ensureVisible(find.text('去 B站 看'));
      await _some(t, 1);
      await t.tap(find.text('去 B站 看'));
      await _some(t, 1);
      expect(links, ['https://www.bilibili.com/bangumi/play/ep4567']);
      await _close(t);
      expect(Store.I.str('lastPlay'), mine);
    });

    testWidgets('换清晰度、换分P：倍速和静音跟着走；转圈时旧的不响', (t) async {
      await _open(t, PlayerPage.online(_v(1)), h: 1800);
      await t.sendKeyEvent(LogicalKeyboardKey.keyM);
      await t.sendKeyEvent(LogicalKeyboardKey.bracketRight);
      await _some(t, 2);
      final go = _video.hold['11_32.mp4'] = Completer<void>();
      await t.tap(find.text('清晰度'));
      await _some(t, 2);
      await t.tap(find.text('480P'));
      await _some(t, 3);
      expect(_video.paused, contains('11.mp4'));
      go.complete();
      await _some(t, 3);
      expect(_video.played.last, '11_32.mp4');
      expect(_video.speeds, contains(('11_32.mp4', 1.25)));
      expect(_video.vols.where((x) => x.$1 == '11_32.mp4').last.$2, 0);
      await t.tap(find.text('第 2 节'));
      await _some(t);
      expect(_video.played.last, startsWith('12'));
      expect(_video.speeds.last.$2, 1.25);
      await _close(t);
    });

    testWidgets('电脑上打不开时不报错：换备用地址；都不行就说出来，不留一块黑', (t) async {
      _video.dud.add('11.mp4');
      await _open(t, PlayerPage.online(_v(1)));
      expect(_video.played, ['b11.mp4']);
      await _close(t);
      _video.reset();
      _video.dud.addAll(['11.mp4', 'b11.mp4']);
      await _open(t, PlayerPage.online(_v(1)));
      expect(_video.played, isEmpty);
      expect(find.text('再试一次'), findsOneWidget);
      expect(find.text('去 B站 看'), findsOneWidget);
      await _close(t);
    });

    testWidgets('放到一半断了：说一声，再试一次从断的地方接着', (t) async {
      await _open(t, PlayerPage.online(_v(1)));
      await t.pump(const Duration(seconds: 1)); // 假播放器一直说放到 30 秒
      await _some(t, 2);
      _video.lines.last.addError(
        PlatformException(code: 'VideoError', message: '断了'),
      );
      await _some(t, 2);
      expect(find.textContaining('放到一半断了'), findsOneWidget);
      expect(_video.seeks, isEmpty);
      await t.tap(find.text('再试一次'));
      await _some(t);
      expect(_video.played, ['11.mp4', '11.mp4']);
      expect(_video.seeks, [const Duration(seconds: 30)]);
      await _close(t);
    });

    testWidgets('换清晰度没换成：有话说，能挑回原来那档', (t) async {
      _qnBad = true;
      await _open(t, PlayerPage.online(_v(1)), h: 1800);
      await t.tap(find.text('清晰度'));
      await _some(t, 2);
      await t.tap(find.text('480P'));
      await _some(t, 3);
      expect(find.text('再试一次'), findsOneWidget);
      await t.tap(find.text('清晰度'));
      await _some(t, 2);
      await t.tap(find.text('720P'));
      await _some(t, 3);
      expect(find.text('再试一次'), findsNothing);
      expect(_video.played, ['11.mp4', '11.mp4']);
      await _close(t);
    });

    testWidgets('还没打开就退出去了：打开以后也不出声', (t) async {
      final go = _video.hold['11.mp4'] = Completer<void>();
      await _open(t, PlayerPage.online(_v(1)));
      expect(_video.opened, ['11.mp4']);
      expect(find.text('正在打开…'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      go.complete();
      await _some(t, 3);
      expect(_video.played, isEmpty);
      await _close(t);
    });

    testWidgets('第一P 还在转圈就点第二P：慢的那个到了也不顶掉它', (t) async {
      final go = _video.hold['11.mp4'] = Completer<void>();
      await _open(t, PlayerPage.online(_v(1)), h: 1800);
      await t.tap(find.text('第 2 节'));
      await _some(t);
      expect(_video.played, ['12.mp4']);
      go.complete();
      await _some(t, 3);
      expect(_video.played, ['12.mp4']);
      await _close(t);
    });
  });

  test('教程和使用说明跟着改了', () {
    final s = [
      for (final g in guideSteps(desktop: false, ios: false)) ...g.points,
      for (final m in manualSections(desktop: false, ios: false)) m.$3,
    ].join('\n');
    expect(s, isNot(contains('点一下视频是选中')));
    expect(s, isNot(contains('点一下选中视频')));
    expect(s, contains('点一下就能在线看'));
    expect(s, contains('封面右上角的小框'));
  });
}
