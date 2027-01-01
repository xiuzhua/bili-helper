// iPhone 版：做不了的不露面、不去碰；换了做法的照新做法走。不联网，系统那头是假的。
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_more.dart';
import 'package:bili_helper/ai_next.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/cast.dart';
import 'package:bili_helper/clip_peek.dart';
import 'package:bili_helper/gesture/hand_cam.dart';
import 'package:bili_helper/guide.dart';
import 'package:bili_helper/lan_sync.dart';
import 'package:bili_helper/main.dart' show HomePage, appNav;
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/online.dart';
import 'package:bili_helper/pages/assist_page.dart';
import 'package:bili_helper/pages/dev_page.dart';
import 'package:bili_helper/pages/gesture_page.dart';
import 'package:bili_helper/pages/lan_page.dart';
import 'package:bili_helper/pages/login_forms.dart';
import 'package:bili_helper/pages/share_page.dart';
import 'package:bili_helper/pages/update_page.dart';
import 'package:bili_helper/pages/web_login_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/runner.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/study_focus.dart';
import 'package:bili_helper/talk_cfg.dart';
import 'package:bili_helper/talk_host.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/updater.dart';
import 'package:bili_helper/whats_new.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 系统那头收到过的话
final _native = <MethodCall>[];
final _float = <MethodCall>[];

/// 假剪贴板：第几版、像不像链接、里面是什么、读过几次
int _clipNo = 0, _clipRead = 0;
bool _clipLink = false;
String _clipText = '';

Widget _app(Widget w) => MaterialApp(
  navigatorKey: appNav,
  theme: appTheme(Brightness.light),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(c).copyWith(disableAnimations: true),
    child: child!,
  ),
  home: w,
);

Future<void> _some(WidgetTester t, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 150));
  }
}

/// 眼前所有的字
String _all(WidgetTester t) => t
    .widgetList<Text>(find.byType(Text, skipOffstage: false))
    .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '')
    .join('\n');

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(390 * 2, 844 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
}

/// 高一点的屏，列表里的东西一次都建出来
void _tall(WidgetTester t) {
  t.view.physicalSize = const Size(390 * 2, 2400 * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
}

const _out = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];
const _back = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];
void _life(WidgetTester t, List<AppLifecycleState> l) {
  for (final s in l) {
    t.binding.handleAppLifecycleStateChanged(s);
  }
}

bool _netReady = false;

/// 整个主页，接口全给假的
Future<void> _home(WidgetTester t) async {
  if (!_netReady) {
    _netReady = true;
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
                : <String, dynamic>{'code': 0, 'data': <String, dynamic>{}},
          ),
        ),
      ),
    );
  }
  await t.pumpWidget(_app(const HomePage()));
  await _some(t, 10);
}

Future<void> _bye(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await _some(t, 2);
  await t.pump(const Duration(minutes: 2));
  Online.I.reset();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUpAll(() {
    NetGuard.I.start(); // 先在外面开好，不把它的钟留在某一条测试里
    final dir = Directory.systemTemp.createTempSync('ios_logic').path;
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir,
    );
    m.setMockMethodCallHandler(const MethodChannel('bili_helper/files'), (
      c,
    ) async {
      _native.add(c);
      return switch (c.method) {
        'secureOk' => false,
        'clipCount' => _clipNo,
        'clipHint' => _clipLink,
        'openLink' => '',
        _ => null,
      };
    });
    m.setMockMethodCallHandler(TalkCtl.ch, (c) async {
      _float.add(c);
      return null;
    });
    m.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method != 'Clipboard.getData') return null;
      _clipRead++;
      return _clipText.isEmpty ? null : <String, Object?>{'text': _clipText};
    });
  });
  tearDownAll(() => m.setMockMethodCallHandler(SystemChannels.platform, null));

  setUp(() async {
    Plat.ios = true;
    _native.clear();
    _float.clear();
    _clipNo = _clipRead = 0;
    _clipLink = false;
    _clipText = '';
    SharedPreferences.setMockInitialValues({
      'guestOk': true,
      'newsSeen': '99.0.0',
    });
    await Store.I.init();
    Updater.I.fetchText = null;
  });
  tearDown(() => Plat.ios = false);

  group('陪刷悬浮窗：iPhone 上没有', () {
    test('打开 App、问状态、点开始，都不去碰那条通道', () async {
      await TalkCtl.init();
      final s = await TalkCtl.state();
      expect((s.overlay, s.mic, s.on, s.bili), (false, false, false, false));
      expect(await TalkCtl.open(), TalkCtl.cant);
      await TalkCtl.overlayPage();
      await TalkCtl.popupPage();
      await TalkCtl.usagePage();
      await TalkCtl.back();
      expect(await TalkCtl.askMic(), isFalse);
      expect(await TalkCtl.openBili(), isFalse);
      await TalkCtl.close();
      expect(TalkCtl.on.value, isFalse);
      expect(_float, isEmpty);
    });

    test('从安卓带过来的「自动看屏」开关不算数', () async {
      Store.I.devMode = true;
      await TalkCfg.load();
      await TalkCfg.set('auto', true);
      expect(TalkCfg.auto, isFalse);
      Plat.ios = false;
      expect(TalkCfg.auto, isTrue);
      await TalkCfg.set('auto', false);
    });

    testWidgets('AI 工具箱、开发者选项里没有入口', (t) async {
      _tall(t);
      await t.pumpWidget(_app(const AssistHubPage()));
      await _some(t, 3);
      expect(_all(t), contains('深度调研'));
      expect(_all(t), isNot(contains('悬浮窗')));
      await t.pumpWidget(_app(const DevPage()));
      await _some(t, 3);
      expect(find.byKey(const ValueKey('watchEntry')), findsNothing);
      expect(_all(t), contains('还没在 iPhone 上试过'));
      expect(t.takeException(), isNull);
      await _bye(t);
    });

    testWidgets('安卓上两个入口都还在', (t) async {
      Plat.ios = false;
      _tall(t);
      await t.pumpWidget(_app(const AssistHubPage()));
      await _some(t, 3);
      expect(_all(t), contains('陪刷悬浮窗'));
      await t.pumpWidget(_app(const DevPage()));
      await _some(t, 3);
      expect(find.byKey(const ValueKey('watchEntry')), findsOneWidget);
      await _bye(t);
    });
  });

  group('批量互动', () {
    test('AI 工具、设置里没有那几样，说明也换成 iPhone 的', () {
      final names = {for (final t in aiToolsHere) t.name};
      expect(names.intersection(Plat.desktopSkipTools), isEmpty);
      expect(names, containsAll(['download', 'find_up', 'player', 'unlike']));
      // 成批评论任务队列不收，@ 名单没地方建：给了 AI 也只会骗人说「排上了」
      expect(names.intersection({'comment', 'at_lists'}), isEmpty);
      expect(names, containsAll(['reply', 'reply_comment']));
      expect(names.length, aiTools.length - Plat.desktopSkipTools.length - 2);
      final said = aiToolsHere.map((t) => t.desc).join('\n');
      expect(said, isNot(contains('巡检')));
      expect(said, isNot(contains('Documents/B站小助手')));
      final keys = {for (final s in aiSettingsHere) s.key};
      for (final k in ['autoLike', 'pollMin', 'notifStyle', 'coinPerDay']) {
        expect(keys, isNot(contains(k)));
      }
      expect(keys, containsAll(['dlQn', 'bedAt', 'clipDetect']));
    });

    test('安卓一样不少', () {
      Plat.ios = false;
      expect(aiToolsHere, aiTools);
      expect(aiSettingsHere, aiSettings);
      expect(toolCatalog({}), contains('巡检'));
    });

    test('工具目录不提做不了的', () {
      final c = toolCatalog({'interact'});
      expect(c, isNot(contains('巡检')));
      expect(c, isNot(contains('投币、稍后')));
      expect(aiGroupOf('interact')!.here, isNot(contains('like')));
      expect(aiGroupOf('interact')!.here, contains('reply'));
      expect(aiGroupOf('interact')!.here, isNot(contains('comment')));
      expect(c, isNot(contains('名单')));
    });

    test('巡检直接说没有', () async {
      expect(await Runner.runOnce(), contains('iPhone 版不带'));
      expect(Runner.running, isFalse);
    });

    test('提示词说的是 iPhone；模型硬要点赞也不做', () async {
      HttpOverrides.global = null;
      await Store.I.setFlag(AiNext.key, false);
      final got = <Map>[];
      final s = await HttpServer.bind('127.0.0.1', 0);
      s.listen((r) async {
        got.add(jsonDecode(await utf8.decoder.bind(r).join()) as Map);
        final delta = got.length == 1
            ? {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'c1',
                    'function': {
                      'name': 'like',
                      'arguments': '{"bvids":["BV1xx411c7mD"]}',
                    },
                  },
                ],
              }
            : {'content': '好'};
        r.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        r.response.write(
          'data: ${jsonEncode({
            'choices': [
              {'delta': delta},
            ],
          })}\n\ndata: [DONE]\n\n',
        );
        await r.response.close();
      });
      AiConfig.current = AiConfig(
        base: 'http://127.0.0.1:${s.port}/v1',
        key: 'k',
        model: 'big',
      );
      addTearDown(() async {
        AiAgent.I.forgetAll();
        AiConfig.current = AiConfig();
        await s.close(force: true);
      });
      AiAgent.I.newChat();
      await AiAgent.I.send('给这个视频点赞投币');
      final sys = '${(got.first['messages'] as List).first['content']}';
      expect(sys, contains('运行在用户的 iPhone 上'));
      expect(sys, isNot(contains('at_users')));
      expect(sys, isNot(contains('pollMin')));
      final tools = [
        for (final t in got.first['tools'] as List) t['function']['name'],
      ];
      expect(tools, isNot(contains('like')));
      expect(tools, contains('reply'));
      final said = AiAgent.I.cur!.msgs.firstWhere((x) => x.role == 'tool');
      expect(said.text, contains('iPhone 版不带这个功能'));
    });
  });

  group('更新', () {
    String json(String v, {String ipa = ''}) => jsonEncode({
      'tag': 'v$v',
      'version': v,
      'apk': 'a.apk',
      'sha256': 'a' * 64,
      'ipa': ipa,
    });

    test('不自动查，也不下安卓的安装包', () async {
      expect(Updater.I.dueToday(), isFalse);
      final info = UpdateInfo.fromJson(jsonDecode(json('9.0.0')))!;
      await expectLater(Updater.I.downloadApk(info), throwsStateError);
      Plat.ios = false;
      expect(Updater.I.dueToday(), isTrue);
    });

    test('有没有 iPhone 版分开说', () {
      UpdateInfo i(String ipa) =>
          UpdateInfo.fromJson(jsonDecode(json('9.0.0', ipa: ipa)))!;
      expect(iosUpdateSay(i(''), ''), contains('iPhone 版的还没放上来'));
      expect(iosUpdateSay(i('miaozai-9.0.0.ipa'), ''), contains('miaozai'));
      expect(i('../坏.ipa').ipa, '');
      expect(iosUpdateSay(null, ''), contains('最新'));
      expect(iosUpdateSay(null, '某镜像：超时'), contains('某镜像'));
    });

    testWidgets('更新页：告诉怎么装，按钮打开仓库的下载页', (t) async {
      _tall(t);
      Updater.I.fetchText = (u) async => json('9.0.0');
      await t.pumpWidget(_app(const UpdatePage()));
      expect(find.text('打开 App 时自动检查'), findsNothing);
      expect(_all(t), contains('别先删喵载'));
      await t.tap(find.text('现在检查'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(_all(t), contains('安卓版出到 9.0.0'));
      await t.tap(find.byKey(const ValueKey('iosReleases')));
      await _some(t, 2);
      final c = _native.lastWhere((c) => c.method == 'openLink');
      expect(
        (c.arguments as Map)['url'],
        'https://github.com/xiuzhua/bili-helper/releases',
      );
      expect(t.takeException(), isNull);
    });
  });

  group('剪贴板：先问再读', () {
    test('换了、又像链接才问；同一份只问一次', () async {
      var n = 3, hint = true;
      Future<bool> ask() =>
          ClipPeek.worth(count: () async => n, hint: () async => hint);
      expect(await ask(), isTrue);
      expect(await ask(), isFalse);
      n = 4;
      hint = false;
      expect(await ask(), isFalse);
      n = 5;
      hint = true;
      await ClipPeek.mark(count: () async => 5); // 在喵载里自己复制的
      expect(await ask(), isFalse);
      n = 0; // 系统没给
      expect(await ask(), isFalse);
    });

    testWidgets('打开时有链接：问一句，点「看看」才读，读到就打开', (t) async {
      _phone(t);
      _clipNo = 7;
      _clipLink = true;
      _clipText = '【标题】 https://www.bilibili.com/video/BV1xx411c7mD';
      await _home(t);
      expect(find.text('刚才复制的像是个链接'), findsOneWidget);
      expect(_clipRead, 0);
      await t.tap(find.text('看看'));
      await _some(t, 4);
      expect(_clipRead, 1);
      expect(find.byType(SharePage), findsOneWidget);
      await _bye(t);
    });

    testWidgets('不点就不读；切出去再回来，没复制新的也不问', (t) async {
      _phone(t);
      _clipNo = 7;
      _clipLink = true;
      await _home(t);
      await t.tap(find.text('不用'));
      await _some(t, 3);
      _life(t, _out);
      _life(t, _back);
      await _some(t, 8);
      expect(find.byType(AlertDialog), findsNothing);
      // 在别处又复制了一个
      _life(t, _out);
      await _some(t, 2);
      _clipNo = 8;
      _life(t, _back);
      await _some(t, 8);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(_clipRead, 0);
      await t.tap(find.text('不用'));
      await _bye(t);
    });

    testWidgets('在喵载里自己复制的，拉一下控制中心回来不问', (t) async {
      _phone(t);
      _clipNo = 3;
      await _home(t);
      _clipNo = 4; // 点了喵载里的「复制链接」
      _clipLink = true;
      _life(t, const [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await _some(t, 8);
      expect(find.byType(AlertDialog), findsNothing);
      // 正经切出去复制的还是会问
      _life(t, _out);
      await _some(t, 2);
      _clipNo = 5;
      _life(t, _back);
      await _some(t, 8);
      expect(find.byType(AlertDialog), findsOneWidget);
      await t.tap(find.text('不用'));
      await _bye(t);
    });

    testWidgets('剪贴板里不像链接：一声不吭，也不去读', (t) async {
      _phone(t);
      _clipNo = 9;
      _clipText = '今天吃什么';
      await _home(t);
      expect(find.byType(AlertDialog), findsNothing);
      expect(_clipRead, 0);
      await _bye(t);
    });
  });

  group('登录', () {
    test('网页控件把「跳转取消」当出错报的，不算打不开', () {
      expect(webLoginNoise(-999), isTrue);
      expect(webLoginNoise(102), isTrue);
      expect(webLoginNoise(-1009), isFalse); // 真没网
    });

    testWidgets('不说截不了图：iPhone 拦不住截屏', (t) async {
      await t.pumpWidget(_app(const Scaffold(body: LoginRules())));
      expect(_all(t), isNot(contains('截不了图')));
      expect(_all(t), contains('别截图'));
      Plat.ios = false;
      await t.pumpWidget(_app(Scaffold(key: UniqueKey(), body: const LoginRules())));
      expect(_all(t), contains('截不了图'));
    });
  });

  group('投屏', () {
    test('认得出 Wi-Fi：流量、VPN 的内网地址不算', () {
      const nets = [
        ('pdp_ip0', '10.33.2.1'),
        ('utun3', '10.8.0.2'),
        ('en2', '192.168.5.5'),
        ('en0', '192.168.1.23'),
      ];
      expect(pickLanIp(nets), '192.168.1.23');
      expect(pickLanIp(nets.take(2)), isNull);
      expect(pickLanIp([('bridge100', '172.20.10.1')]), '172.20.10.1');
      expect(pickLanIp([('en0', '8.8.8.8')]), isNull);
      // 安卓照旧：wlan 优先，没有就随便一个内网地址
      expect(
        pickLanIp([('rmnet0', '10.1.1.1'), ('wlan0', '192.168.1.2')], ios: false),
        '192.168.1.2',
      );
      expect(pickLanIp([('rmnet0', '10.1.1.1')], ios: false), '10.1.1.1');
    });

    test('挨个问的名单：同一段、没有自己；热点只有十几个', () {
      final l = neighbours('192.168.1.23');
      expect(l.length, 253);
      expect(l, isNot(contains('192.168.1.23')));
      expect((l.first, l.last), ('192.168.1.1', '192.168.1.254'));
      expect(neighbours('172.20.10.1').length, 13);
    });

    test('单独问一台：应了就拿到地址；没人的地址不出错', () async {
      final tv = await RawDatagramSocket.bind('127.0.0.1', 0);
      final asked = <String>[];
      tv.listen((e) {
        final d = e == RawSocketEvent.read ? tv.receive() : null;
        if (d == null) return;
        asked.add(utf8.decode(d.data));
        tv.send(
          utf8.encode(
            'HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1:1/d.xml\r\n\r\n',
          ),
          d.address,
          d.port,
        );
      });
      final got = <String>{};
      await knock(
        '127.0.0.1',
        got.add,
        port: tv.port,
        wait: const Duration(milliseconds: 200),
      );
      tv.close();
      expect(got, {'http://127.0.0.1:1/d.xml'});
      expect(asked.length, 2);
      expect(asked.first, startsWith('M-SEARCH * HTTP/1.1\r\n'));
      await knock(
        '127.0.0.1',
        (_) => fail('没人应'),
        port: 9,
        wait: const Duration(milliseconds: 50),
      );
    });

    test('投成功过的电视记五台，新的在前', () async {
      for (var i = 0; i < 7; i++) {
        await rememberTv('http://192.168.1.$i/d.xml');
      }
      await rememberTv('http://192.168.1.4/d.xml');
      final l = Store.I.list('castHosts');
      expect(l.length, 5);
      expect(l.first, 'http://192.168.1.4/d.xml');
      expect(l.toSet().length, 5);
    });
  });

  group('局域网传输', () {
    test('只写 Wi-Fi 和热点的地址', () {
      expect(LanSender.wifiOnIos('en0'), isTrue);
      expect(LanSender.wifiOnIos('bridge100'), isTrue);
      expect(LanSender.wifiOnIos('pdp_ip0'), isFalse);
      expect(LanSender.wifiOnIos('utun2'), isFalse);
    });

    testWidgets('离开喵载就停下来说一声；只拉一下控制中心不停', (t) async {
      _phone(t);
      await t.pumpWidget(_app(const LanPage()));
      await t.tap(find.text('开始发送'));
      await _some(t, 6);
      expect(find.text('停止'), findsOneWidget);
      _life(t, [AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await _some(t, 2);
      expect(find.text('停止'), findsOneWidget);
      _life(t, _out);
      _life(t, _back);
      await _some(t, 3);
      expect(find.text('停止'), findsNothing);
      expect(_all(t), contains('发送已经停了'));
      await _bye(t);
    });
  });

  group('隔空手势', () {
    test('iPhone 给的画面已经是正的，不再转', () {
      for (final h in DeviceOrientation.values) {
        for (final front in [true, false]) {
          expect(
            RealCam.turnOf(phone: false, front: front, sensor: 90, hold: h),
            0,
          );
        }
      }
    });

    testWidgets('页面上写明没试过', (t) async {
      _tall(t);
      await t.pumpWidget(_app(const GesturePage()));
      await _some(t, 2);
      expect(_all(t), contains('还没在 iPhone 上试过'));
      await _bye(t);
    });
  });

  group('专注', () {
    test('锁屏锁过了头：只算定好的那么久', () async {
      var now = DateTime(2027, 1, 1, 9);
      final f = StudyFocus(clock: () => now);
      await f.start(minutes: 25);
      now = now.add(const Duration(hours: 3));
      expect(await f.stop(), 25);
      // 没到点提前结束，有多少算多少
      await f.start(minutes: 25);
      now = now.add(const Duration(minutes: 10));
      expect(await f.stop(), 10);
      // 不限时的照实算
      await f.start();
      now = now.add(const Duration(minutes: 90));
      expect(await f.stop(), 90);
    });
  });

  group('教程、说明、公告', () {
    String guide({bool ios = true}) => [
      for (final s in guideSteps(desktop: false, ios: ios)) ...[
        s.title,
        ...s.points,
      ],
      for (final (_, t, b) in manualSections(desktop: false, ios: ios)) ...[
        t,
        b,
      ],
      newsNotes(desktop: false, ios: ios),
    ].join('\n');

    test('不写 iPhone 上没有的', () {
      final s = guide();
      for (final w in [
        '喵载下载 / @',
        '自动点赞',
        '巡检',
        '通知栏',
        '电池优化',
        '自启动',
        'Movies/',
        'Music 文件夹',
        '→ 下载目录',
        '悬浮窗',
        '安卓 9',
      ]) {
        expect(s, isNot(contains(w)), reason: w);
      }
      for (final w in ['复制链接', '文件', '存到相册', '控制中心', 'ipa', '别删喵载']) {
        expect(s, contains(w), reason: w);
      }
    });

    test('安卓的一个字没动到 iPhone 那份里去', () {
      final s = guide(ios: false);
      expect(s, contains('喵载下载 / @'));
      expect(s, contains('自动点赞'));
      expect(s, isNot(contains('控制中心')));
      expect(s, isNot(contains('ipa')));
    });

    test('电脑版不管 ios 怎么传', () {
      expect(
        newsNotes(desktop: true, ios: true),
        newsNotes(desktop: true, ios: false),
      );
    });
  });
}
