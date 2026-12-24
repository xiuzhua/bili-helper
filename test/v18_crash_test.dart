// v1.8：闪退记得到、下次打开问一次、不点发送什么都不出去；记录都打码；设置里能打开 GitHub 仓库。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:bili_helper/ai_cache.dart';
import 'package:bili_helper/crash_watch.dart';
import 'package:bili_helper/devtools.dart';
import 'package:bili_helper/keep.dart';
import 'package:bili_helper/logsafe.dart';
import 'package:bili_helper/main.dart';
import 'package:bili_helper/native.dart';
import 'package:bili_helper/oops.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/pages/trouble_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/secure_cookie.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/tombstone.dart';
import 'package:bili_helper/tray.dart';
import 'package:bili_helper/updater.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 真的在 JVM 里弄崩过一次，CrashCatcher.kt 写下来的就是这样
const _javaLog = '''
[2026-12-24T08:00:10] v1.7.2
安卓层闪退（线程 ExoPlayer:Playback，安卓 9）
java.lang.RuntimeException: 播放线程崩了
	at com.xiuzhu.bili_helper.Main.run(Main.kt:10)
Caused by: java.lang.IllegalStateException: 取流失败 https://up.bilivideo.com/a.m4s?***
	at com.xiuzhu.bili_helper.Main.run(Main.kt:9)

␞
[2026-12-24T08:00:11] v1.7.2
安卓层闪退（线程 main，安卓 9）
java.lang.IllegalStateException: SESSDATA=abcdef123456 主线程也崩
	at com.xiuzhu.bili_helper.Main.main(Main.kt:13)

␞
''';

// ---------------- 造一份安卓 12 的 C++ 崩溃记录 ----------------

List<int> _vi(int v) {
  final o = <int>[];
  while (v > 127) {
    o.add(v & 127 | 128);
    v >>= 7;
  }
  return o..add(v);
}

List<int> _f(int no, Object v) => switch (v) {
  int i => [..._vi(no << 3), ..._vi(i)],
  String s => _f(no, utf8.encode(s)),
  List<int> b => [..._vi(no << 3 | 2), ..._vi(b.length), ...b],
  _ => throw ArgumentError(),
};

List<int> _frame(int pc, String fn, String file) => [
  ..._f(1, pc),
  ..._f(2, 1 << 40),
  if (fn.isNotEmpty) ..._f(4, fn),
  ..._f(5, 16),
  ..._f(6, file),
];

List<int> _thread(int id, String name, List<List<int>> frames) => _f(16, [
  ..._f(1, id),
  ..._f(2, [..._f(1, id), ..._f(2, name), for (final f in frames) ..._f(4, f)]),
]);

final _tomb = Uint8List.fromList([
  ..._f(1, 1),
  ..._f(2, 'Xiaomi/sagit'),
  ..._f(5, 100),
  ..._f(6, 123),
  ..._f(10, [
    ..._f(1, 11),
    ..._f(2, 'SIGSEGV'),
    ..._f(4, 'SEGV_MAPERR'),
    ..._f(8, 1),
    ..._f(9, 0x10),
  ]),
  ..._f(14, 'av_malloc 失败'),
  ..._f(15, _f(1, 'null pointer dereference')),
  ..._thread(100, 'main', [_frame(1, 'epoll_wait', '/system/lib/libc.so')]),
  ..._thread(123, 'ffmpeg-worker', [
    _frame(0x1234, 'avcodec_send_packet', '/data/app/~~x==/lib/libavcodec.so'),
    _frame(0x99, '', '/data/app/~~x==/lib/libffmpegkit.so'),
  ]),
  ..._f(18, _f(1, '系统日志里的隐私')),
]);

void main() {
  final bind = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  final calls = <MethodCall>[];
  var sdk = 28;
  var boot = 1766000000000;
  Object? exits;
  String linkErr = '';
  String? clip;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('v18c_');
    calls.clear();
    sdk = 28;
    boot = 1766000000000;
    exits = null;
    linkErr = '';
    clip = null;
    final m = bind.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    m.setMockMethodCallHandler(const MethodChannel('bili_helper/files'), (
      c,
    ) async {
      calls.add(c);
      return switch (c.method) {
        'device' => {'sdk': sdk, 'model': 'MI 6', 'release': '9'},
        'bootAt' => boot,
        'exits' => exits,
        'openLink' => linkErr,
        'share' => '',
        _ => null,
      };
    });
    m.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData')
        clip = '${(c.arguments as Map)['text']}';
      return null;
    });
    CrashLog.resetForTest();
    Native.resetForTest();
    SharedPreferences.setMockInitialValues({'crashSeenAt': 1});
    await Store.I.init();
  });
  tearDown(() {
    CrashWatch.mark(false);
    dir.deleteSync(recursive: true);
  });

  void mark(Map<String, Object?> m) =>
      File('${dir.path}/running.json').writeAsStringSync(jsonEncode(m));

  group('收上次的记录', () {
    test('安卓层崩的时候写的：读进来、打码、删掉原文件、要问', () async {
      final f = File('${dir.path}/native_crash.log')
        ..writeAsStringSync(_javaLog);
      expect(CrashWatch.shouldAsk, isFalse);
      expect(await CrashWatch.collect(), 2);
      final l = await CrashLog.entries();
      expect(l.length, 2);
      expect(l.first, startsWith('[2026-12-24T08:00:11] v1.7.2\n安卓层闪退'));
      expect(l.join(), contains('Caused by'));
      expect(l.join(), isNot(contains('abcdef123456')));
      expect(f.existsSync(), isFalse);
      expect(CrashWatch.shouldAsk, isTrue);

      // 没再崩：下次打开不重复收，问过以后就不问了
      CrashWatch.mark(false);
      expect(await CrashWatch.collect(), 0);
      expect(CrashWatch.shouldAsk, isTrue, reason: '还没问过');
      await CrashWatch.asked();
      expect(CrashWatch.shouldAsk, isFalse);
    });

    test('安卓 12：问系统要到 C++ 闪退和卡死，写清楚停在哪', () async {
      sdk = 31;
      exits = [
        {
          'at': 1766534400000,
          'kind': 'native',
          'status': 11,
          'desc': '',
          'trace': _tomb,
        },
        {
          'at': 1766534500000,
          'kind': 'anr',
          'status': 0,
          'desc': 'Input dispatching timed out',
          'trace': Uint8List.fromList(
            utf8.encode(
              '----- pid 1 -----\n"main" prio=5 tid=1 Native\n  | sysTid=1\n'
              '  at com.xiuzhu.A.slow(A.kt:3)\n\n"别的线程" prio=5\n  at x',
            ),
          ),
        },
      ];
      expect(await CrashWatch.collect(), 2);
      final [anr, native] = await CrashLog.entries();
      expect(native, contains('信号 11（SIGSEGV），SEGV_MAPERR，地址 0x10'));
      expect(native, contains('中止原因：av_malloc 失败'));
      expect(native, contains('线程 ffmpeg-worker'));
      expect(
        native,
        contains('#00 pc 00001234  libavcodec.so (avcodec_send_packet+16)'),
      );
      expect(native, isNot(contains('epoll_wait')), reason: '只要崩的那个线程');
      expect(native, isNot(contains('隐私')));
      expect(anr, contains('at com.xiuzhu.A.slow(A.kt:3)'));
      expect(anr, isNot(contains('别的线程')));
      final since = calls.firstWhere((c) => c.method == 'exits').arguments;
      expect((since as Map)['since'], 1);
    });

    test('自己记到了更细的，系统那条就不重复记', () async {
      sdk = 31;
      File('${dir.path}/native_crash.log').writeAsStringSync(_javaLog);
      final at = DateTime.parse('2026-12-24T08:00:12').millisecondsSinceEpoch;
      exits = [
        {'at': at, 'kind': 'java', 'status': 0, 'desc': 'crash', 'trace': null},
      ];
      expect(await CrashWatch.collect(), 2);
      expect((await CrashLog.entries()).length, 2);
    });

    test('刚升级上来头一次：以前的旧账不翻', () async {
      SharedPreferences.setMockInitialValues({});
      await Store.I.init();
      sdk = 31;
      exits = [
        {'at': 5, 'kind': 'native', 'status': 11, 'desc': '', 'trace': null},
      ];
      expect(await CrashWatch.collect(), 0);
      expect(Store.I.integer('crashSeenAt'), greaterThan(0));
    });

    test('小米 6 这种老系统：正用着就没了，也记一条', () async {
      mark({'front': true, 'at': 1766534400000, 'boot': boot, 'ver': '1.7.0'});
      expect(await CrashWatch.collect(), 1);
      final e = (await CrashLog.entries()).single;
      expect(e, contains('v1.7.0'), reason: '是哪一版崩的要写对');
      expect(e, contains('突然关掉了'));
    });

    test('切到后台再关、手机重启过、新系统说没崩：都不算', () async {
      mark({'front': false, 'at': 1, 'boot': boot});
      expect(await CrashWatch.collect(), 0);
      mark({'front': true, 'at': 1, 'boot': boot - 3600000});
      expect(await CrashWatch.collect(), 0, reason: '中间重启过');
      sdk = 33;
      Native.resetForTest();
      mark({'front': true, 'at': 1, 'boot': boot});
      expect(await CrashWatch.collect(), 0, reason: '新系统有自己的记录');
      expect(await CrashLog.entries(), isEmpty);
      File('${dir.path}/running.json').writeAsStringSync('{"fro');
      expect(await CrashWatch.collect(), 0, reason: '记号自己坏了');
    });

    test('在前台、切走，记号跟着变', () async {
      await CrashWatch.collect();
      Map read() =>
          jsonDecode(File('${dir.path}/running.json').readAsStringSync())
              as Map;
      expect(read()['front'], isTrue);
      CrashWatch.mark(false);
      expect(read()['front'], isFalse);
    });

    test('电脑版只看记号', () async {
      Plat.desktop = true;
      addTearDown(() => Plat.desktop = false);
      mark({'front': true, 'at': 1, 'boot': 0});
      expect(await CrashWatch.collect(), 1);
      expect(calls.where((c) => c.method == 'exits'), isEmpty);
    });

    test('电脑版自己点退出不算闪退', () async {
      Plat.desktop = true;
      addTearDown(() => Plat.desktop = false);
      for (final c in ['window_manager', 'tray_manager']) {
        bind.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel(c),
          (_) async => null,
        );
      }
      await CrashWatch.collect(); // 开着，在前台
      await DeskTray.I.quit();
      expect(await CrashWatch.collect(), 0);
    });

    test('打开时哪一步出错都接着走，并且记下来', () async {
      final done = <String>[];
      await CrashWatch.step('主题', () => throw const FormatException('坏', '原文'));
      await CrashWatch.step('字体', () async => done.add('字体'));
      expect(done, ['字体']);
      final e = (await CrashLog.entries()).single;
      expect(e, contains('打开时「主题」没成功'));
      expect(e, isNot(contains('原文')));
    });
  });

  group('C++ 崩溃记录', () {
    test('断在哪里、乱改哪里都不会崩', () {
      for (var i = 0; i < _tomb.length; i++) {
        readTombstone(Uint8List.sublistView(_tomb, 0, i));
        final b = Uint8List.fromList(_tomb)..[i] ^= 0xFF;
        readTombstone(b);
      }
      expect(readTombstone(Uint8List(0)), '');
      expect(readAnr('没有主线程'), '');
    });
  });

  group('崩溃记录本身', () {
    test('同一个小错反复出现只占一条，不会把闪退挤掉', () async {
      await CrashLog.add('[2026-12-24T08:00:00] v1\n安卓层闪退');
      for (var i = 0; i < 100; i++) {
        unawaited(CrashLog.record('RenderFlex overflowed', StackTrace.empty));
      }
      await CrashLog.record('RenderFlex overflowed', StackTrace.empty);
      final l = await CrashLog.entries();
      expect(l.length, 2);
      expect(l.first.split('\n').first, endsWith('×101'));
      expect(l.last, contains('安卓层闪退'));
    });

    test('挨着来的几个错一个都不丢，最多留 30 条', () async {
      await Future.wait([
        for (var i = 0; i < 40; i++) CrashLog.record('错误 $i', null),
      ]);
      final l = await CrashLog.entries();
      expect(l.length, 30);
      expect(l.first, contains('错误 39'));
    });

    test('文件里混进坏字也读得出来，新的接着记', () async {
      File(
        '${dir.path}/crash.log',
      ).writeAsBytesSync([...utf8.encode('[t] v1\n旧的错误 '), 0xFF, 0xFE]);
      await CrashLog.record('新的', null);
      final l = await CrashLog.entries();
      expect(l.length, 2);
      expect(l.last, contains('旧的错误'));
    });

    test('解析出错时不把原文带进记录', () async {
      final prev = FlutterError.onError;
      final prevP = PlatformDispatcher.instance.onError;
      FlutterError.onError = (_) {};
      CrashLog.install();
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: FormatException('Unexpected', '{"chat":"悄悄话"}', 3),
          context: ErrorDescription('building X'),
        ),
      );
      FlutterError.onError = prev;
      PlatformDispatcher.instance.onError = prevP;
      await CrashLog.record('垫底', null); // 等前一条写完
      final s = (await CrashLog.entries()).join();
      expect(s, contains('第 3 个字符'));
      expect(s, contains('building X'));
      expect(s, isNot(contains('悄悄话')));
    });
  });

  group('打码', () {
    test('发出去之前这些都要换掉', () {
      final bad = {
        '{"access_token":"eyJabc.def","x":1}': 'eyJabc',
        "{'refresh_token': 'rrrr1111'}": 'rrrr1111',
        'Key 不对：sk-'
                'proj-AbCd1234EfGh5678':
            'AbCd1234',
        'token gh'
                'p_abcdefghijklmnop1234':
            'abcdefghijklmnop',
        'header Bearer abcdefgh12345678==': 'abcdefgh1234',
        'https://xiaoming:mima123@dav.jianguoyun.com/x': 'mima123',
        'SESSDATA%3Dabc123%2C99': 'abc123',
        r'C:\Users\张三\AppData\x.json 没权限': '张三',
        '手机 13812345678 收不到': '13812345678',
        '写信给 zhang.san@qq.com': 'zhang.san',
        'SESSDATA=zzz111; bili_jct=yyy222': 'zzz111',
      };
      for (final e in bad.entries) {
        expect(redact(e.key), isNot(contains(e.value)), reason: e.key);
      }
    });

    test('查原因要用的不能误伤', () {
      for (final s in [
        'av113850284475 的第 2 P 下载失败（412）',
        '12-24 08:00  [存档] 「单词进度」有 1 条读不出来，读出了 299 条。原件留好了，没有被盖掉',
        '#00 pc 00001234  libavcodec.so (avcodec_send_packet+16)',
        '	at com.xiuzhu.bili_helper.MainActivity.onCreate(MainActivity.kt:57)',
        'package:bili_helper/words.dart 291:5  WordBook.grade',
        'C:/喵载下载/视频.mp4 写不进去',
      ]) {
        expect(redact(s), s);
      }
    });

    test('发给作者的那份：闪退在前面，账号名去掉，机型写上', () async {
      await Store.I.addLog('切换到账号「小号的名字」');
      await CrashLog.add('[t] v1\n安卓层闪退');
      Keep.put('wordProg', '{"apple');
      final s = await exportText(forAuthor: true);
      expect(s, contains('MI 6 · 安卓 9（API 28）'));
      expect(s, contains('留着的原件：单词进度'));
      expect(s, isNot(contains('apple')), reason: '原件的内容不带');
      expect(s, isNot(contains('小号的名字')));
      expect(s.indexOf('安卓层闪退'), lessThan(s.indexOf('== 操作日志 ==')));
    });
  });

  group('出错留一行日志', () {
    test('同一句十分钟只记一次；报错里不带原文', () {
      final got = <String>[];
      Oops.reset();
      Oops.sink = got.add;
      var now = DateTime(2026, 12, 24, 8);
      Oops.clock = () => now;
      addTearDown(() => Oops.clock = DateTime.now);
      final e = FormatException('Unexpected character', '{"聊天":"悄悄话"}', 7);
      Oops.note('AI', '用量没记上', e);
      Oops.note('AI', '用量没记上', e);
      now = now.add(const Duration(minutes: 11));
      Oops.note('AI', '用量没记上', e);
      expect(got.length, 2);
      expect(got.first, '[AI] 用量没记上：格式不对，Unexpected character（第 7 个字符）');
    });

    test('AI 问答的缓存坏了：挪到旁边，不会被下一次保存盖掉', () async {
      await AiCache.put('qa', 'BV1_1', '[["问","答"]]');
      final f = Directory(
        '${dir.path}/ai_cache',
      ).listSync().whereType<File>().single;
      final half = f.readAsStringSync().substring(0, 20);
      f.writeAsStringSync(half);
      expect(await AiCache.get('qa', 'BV1_1'), isNull);
      await AiCache.put('qa', 'BV1_1', '[["新","的"]]');
      expect(await AiCache.get('qa', 'BV1_1'), '[["新","的"]]');
      expect(File('${f.path}.bad').readAsStringSync(), half);
    });
  });

  group('登录信息一时解不开', () {
    var broken = false;
    Future<String> enc(String b) async => 'E$b';
    Future<String> dec(String s) async =>
        broken ? throw StateError('密钥库忙') : s.substring(1);
    SecureFileStorage open() =>
        SecureFileStorage('${dir.path}/c', encrypt: enc, decrypt: dec);
    setUp(() {
      broken = false;
      SecureFileStorage.retryAfter = Duration.zero;
    });

    test('以前直接删掉；现在留着，下次好了登录就回来', () async {
      final s = open();
      await s.init(true, false);
      await s.write('.domains', '{"SESSDATA":"me"}');
      broken = true;
      expect(await s.read('.domains'), isNull);
      // 这次没登录，但访问网站会存下别的 Cookie
      broken = false;
      await s.write('.domains', '{"buvid3":"x"}');
      final again = open();
      await again.init(true, false);
      expect(await again.read('.domains'), '{"SESSDATA":"me"}');
      expect(await again.read('.domains'), '{"SESSDATA":"me"}');
    });

    test('中间重新登录过，就用新的，旧的删掉', () async {
      final s = open();
      await s.init(true, false);
      await s.write('.domains', '{"SESSDATA":"old"}');
      broken = true;
      await s.read('.domains');
      broken = false;
      await s.write('.domains', '{"SESSDATA":"new"}');
      expect(await s.read('.domains'), '{"SESSDATA":"new"}');
      expect(
        Directory(
          '${dir.path}/c',
        ).listSync(recursive: true).whereType<File>().length,
        1,
      );
    });
  });

  // ---------------- 界面 ----------------

  Future<void> show(
    WidgetTester t,
    Widget w, {
    double width = 392,
    double height = 850,
    double text = 1,
  }) async {
    t.view.physicalSize = Size(width * 2, height * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.light),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: w,
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
  }

  Future<void> tick(WidgetTester t) async {
    for (var i = 0; i < 16; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 8)),
      );
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  Iterable<MethodCall> shared() => calls.where((c) => c.method == 'share');

  group('闪退后问一句', () {
    Future<void> ask(WidgetTester t, {double w = 392, double text = 1}) async {
      await Store.I.setInteger('crashTodo', 1);
      await show(
        t,
        Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => askCrash(c),
              child: const Text('开始'),
            ),
          ),
        ),
        width: w,
        height: w < 392 ? 600 : 850,
        text: text,
      );
      await t.tap(find.text('开始'));
      await tick(t);
      expect(find.text('上次喵载突然关掉了'), findsOneWidget);
    }

    testWidgets('不用了：什么都不发，也不再问', (t) async {
      await ask(t);
      await t.tapAt(const Offset(5, 5)); // 点旁边关不掉
      await tick(t);
      expect(find.text('上次喵载突然关掉了'), findsOneWidget);
      await t.tap(find.text('不用了'));
      await tick(t);
      expect(shared(), isEmpty);
      expect(CrashWatch.shouldAsk, isFalse);
      expect(CrashWatch.ask, isTrue, reason: '下次再闪退还是会问');
    });

    testWidgets('先看看再发送：看到的和发出去的一样，只交给系统分享一次', (t) async {
      await t.runAsync(() => CrashLog.add('[t] v1\n安卓层闪退 SESSDATA=abc999'));
      await ask(t);
      await t.tap(find.text('先看看会发什么'));
      await tick(t);
      final seen = t.widget<SelectableText>(find.byType(SelectableText)).data!;
      expect(seen, contains('安卓层闪退'));
      expect(seen, isNot(contains('abc999')));
      await t.tap(find.text('关闭'));
      await tick(t);
      expect(shared(), isEmpty, reason: '只是看看');
      await t.tap(find.text('发送'));
      await tick(t);
      expect(shared().length, 1);
      final path = ((shared().single.arguments as Map)['paths'] as List).single;
      String body(String s) => s.substring(s.indexOf('=='));
      expect(body(File('$path').readAsStringSync()), body(seen));
    });

    testWidgets('以后别再问', (t) async {
      await ask(t);
      await t.tap(find.text('以后别再问'));
      await t.pump();
      await t.tap(find.text('不用了'));
      await tick(t);
      await Store.I.setInteger('crashTodo', 3);
      expect(CrashWatch.shouldAsk, isFalse);
    });

    testWidgets('小屏大字不溢出', (t) async {
      await ask(t, w: 320, text: 2);
      expect(t.takeException(), isNull);
    });
  });

  group('出错记录页', () {
    testWidgets('看得到错误和原件，原件能导出、能删', (t) async {
      Keep.put('wordProg', '{"apple":{"b":1');
      Keep.put('accounts', '[{"blob":"x"');
      await t.runAsync(() => CrashLog.add('[2026-12-24T08:00:00] v1\n安卓层闪退'));
      await show(t, const TroublePage(), height: 1400);
      await tick(t);
      expect(find.text('安卓层闪退'), findsOneWidget);
      await t.tap(find.text('单词进度'));
      await tick(t);
      await t.tap(find.text('导出'));
      await tick(t);
      final p = ((shared().single.arguments as Map)['paths'] as List).single;
      expect(File('$p').readAsStringSync(), '{"apple":{"b":1');

      await t.tap(find.text('切换账号列表'));
      await tick(t);
      expect(find.text('导出'), findsNothing, reason: '里面有登录信息');
      await t.tap(find.text('删掉'));
      await tick(t);
      await t.tap(find.widgetWithText(FilledButton, '删掉'));
      await tick(t);
      expect(Keep.all.map((k) => k.key), ['wordProg']);
      expect(t.takeException(), isNull);
    });

    for (final (w, text) in [(320.0, 2.0), (392.0, 1.0), (1280.0, 1.0)]) {
      testWidgets('宽 $w 字 $text 倍不溢出', (t) async {
        Keep.put('wordProg', '{"a');
        await t.runAsync(
          () => CrashLog.add('[2026-12-24T08:00:00] v1\n${'很长的错误说明' * 12}'),
        );
        await show(t, const TroublePage(), width: w, text: text);
        await tick(t);
        await t.drag(find.byType(ListView), const Offset(0, -600));
        await t.pump();
        expect(t.takeException(), isNull);
      });
    }
  });

  group('GitHub 仓库', () {
    testWidgets('设置里点一下就打开，搜得到', (t) async {
      await show(t, const SettingsPage(), height: 2400);
      expect(find.text('github.com/xiuzhua/bili-helper'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('repo')));
      await tick(t);
      final c = calls.singleWhere((c) => c.method == 'openLink');
      expect(
        (c.arguments as Map)['url'],
        'https://github.com/xiuzhua/bili-helper',
      );
      expect(clip, isNull);
      await t.enterText(find.byKey(const ValueKey('settingsSearch')), 'github');
      await tick(t);
      expect(find.byKey(const ValueKey('repo')), findsOneWidget);
    });

    testWidgets('打不开就帮忙复制地址；长按也能复制', (t) async {
      linkErr = '手机上没有能打开链接的应用';
      await show(t, const SettingsPage(), height: 2400);
      await t.tap(find.byKey(const ValueKey('repo')));
      await tick(t);
      expect(clip, Updater.repoUrl);
      clip = null;
      await t.longPress(find.byKey(const ValueKey('repo')));
      await tick(t);
      expect(clip, Updater.repoUrl);
    });

    test('安卓那边放行的正好是这个仓库', () {
      final kt = File('android_src/MainActivity.kt').readAsStringSync();
      expect(kt, contains('val repo = "/${Updater.repo}"'));
    });
  });

  testWidgets('设置都打不开时有说明，不是白屏', (t) async {
    var again = 0;
    await t.pumpWidget(BootFail(why: '格式不对', retry: () async => again++));
    expect(find.text('格式不对'), findsOneWidget);
    await t.tap(find.text('再试一次'));
    expect(again, 1);
  });
}
