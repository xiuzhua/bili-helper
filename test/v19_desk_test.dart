// 电脑版：记住窗口、拖文件拖链接、系统提醒、任务栏进度、播放键、大窗口分栏、安装包更新。
// 真正的 Windows 接口在 windows_src/，这里只管 Dart 这头：该说的话有没有说对
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/adapt.dart';
import 'package:bili_helper/ai_img.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/desk_shell.dart';
import 'package:bili_helper/main.dart';
import 'package:bili_helper/media.dart';
import 'package:bili_helper/native.dart';
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/pages/downloads_page.dart';
import 'package:bili_helper/pages/gaokao_page.dart';
import 'package:bili_helper/pages/study_plan_page.dart';
import 'package:bili_helper/pages/words_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/updater.dart';
import 'package:bili_helper/win_state.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlatform extends JustAudioPlatform {
  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      _FakePlayer(request.id);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async =>
      DisposePlayerResponse();
  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest r,
  ) async => DisposeAllPlayersResponse();
}

class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(super.id);
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  void _at(int i) => _events.add(
    PlaybackEventMessage(
      processingState: ProcessingStateMessage.ready,
      updateTime: DateTime.now(),
      updatePosition: Duration.zero,
      bufferedPosition: Duration.zero,
      duration: const Duration(minutes: 3),
      icyMetadata: null,
      currentIndex: i,
      androidAudioSessionId: null,
    ),
  );

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Future<LoadResponse> load(LoadRequest r) async {
    _at(r.initialIndex ?? 0);
    return LoadResponse(duration: const Duration(minutes: 3));
  }

  @override
  Future<SeekResponse> seek(SeekRequest r) async {
    if (r.index != null) _at(r.index!);
    return SeekResponse();
  }

  @override
  Future<PlayResponse> play(PlayRequest r) async => PlayResponse();
  @override
  Future<PauseResponse> pause(PauseRequest r) async => PauseResponse();
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest r) async =>
      SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest r) async =>
      SetSpeedResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest r) async =>
      SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest r,
  ) async => SetSkipSilenceResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest r) async =>
      SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest r,
  ) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest r,
  ) async => SetShuffleOrderResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest r) async => DisposeResponse();
}

final _nav = GlobalKey<NavigatorState>();

/// Dart 发给 Windows 那头的
final _said = <MethodCall>[];
final _win = <MethodCall>[];
var _focused = false;

TestDefaultBinaryMessenger get _m =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

/// 假装 Windows 那头叫过来
Future<void> _call(String method, [Object? args]) async {
  final done = Completer<void>();
  unawaited(
    _m.handlePlatformMessage(
      'miao/desk',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) => done.complete(),
    ),
  );
  await done.future;
}

void _size(WidgetTester t, double w, double h) {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

Widget _app(Widget home, {double text = 1}) => MaterialApp(
  navigatorKey: _nav,
  theme: appTheme(Brightness.light),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)),
    child: DropVeil(child: child!),
  ),
  home: home,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() {
    NetGuard.I.start();
    JustAudioPlatform.instance = _FakePlatform();
    dir = Directory.systemTemp.createTempSync('desk');
    _m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    _m.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (_) async => null,
    );
    _m.setMockMethodCallHandler(DeskShell.channel, (c) async {
      _said.add(c);
      return true;
    });
    _m.setMockMethodCallHandler(const MethodChannel('window_manager'), (
      c,
    ) async {
      _win.add(c);
      return switch (c.method) {
        'isFocused' => _focused,
        'isMinimized' || 'isFullScreen' || 'isMaximized' => false,
        'getBounds' => {'x': 10.0, 'y': 20.0, 'width': 900.0, 'height': 700.0},
        _ => true,
      };
    });
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'guestOk': true,
      'newsSeen': '99.0.0',
    });
    await Store.I.init();
    Plat.desktop = true;
    _said.clear();
    _win.clear();
    _focused = false;
    DeskShell.onText = null;
    DeskShell.dragging.value = '';
    DeskShell.init(_nav);
  });
  tearDown(() => Plat.desktop = false);

  group('记住窗口', () {
    const big = Rect.fromLTWH(0, 0, 1920, 1040);
    const right = Rect.fromLTWH(1920, 0, 2560, 1400);

    test('存进去读出来一样；坏的、缺的、小得离谱的当没存过', () {
      const s = WinState(Rect.fromLTWH(30, 40, 900, 700), true);
      final back = WinState.parse(jsonEncode(s.toJson()));
      expect(back.rect, s.rect);
      expect(back.max, isTrue);
      expect(WinState.parse('{"x":1,').rect, isNull);
      expect(WinState.parse('[]').max, isFalse);
      expect(WinState.parse('{"x":1,"y":2,"w":10,"h":10}').rect, isNull);
      expect(WinState.parse('{"x":"1","y":2,"w":900,"h":700}').rect, isNull);
      expect(WinState.parse('{"max":true}').max, isTrue);
    });

    test('第一次：默认大小，主屏正中间', () {
      final r = WinState.fit(null, [big, right]);
      expect(r.size, WinState.want);
      expect(r.center, big.center);
    });

    test('屏幕都在：原样放回去，第二块屏幕上的也是', () {
      const a = Rect.fromLTWH(100, 80, 1000, 700);
      const b = Rect.fromLTWH(2500, 200, 1400, 900);
      expect(WinState.fit(a, [big, right]), a);
      expect(WinState.fit(b, [big, right]), b);
    });

    test('第二块屏幕拔掉了：回主屏中间，大小留着', () {
      const b = Rect.fromLTWH(2500, 200, 1400, 900);
      final r = WinState.fit(b, [big]);
      expect(r.size, b.size);
      expect(r.center, big.center);
    });

    test('标题栏在屏幕上面看不见的地方也找得回来', () {
      final r = WinState.fit(const Rect.fromLTWH(100, -400, 1000, 700), [big]);
      expect(big.contains(r.topLeft), isTrue);
    });

    test('换了小屏幕：缩到放得下', () {
      const small = Rect.fromLTWH(0, 0, 1092, 574);
      final a = WinState.fit(null, [small]);
      expect(a.width <= 1092 && a.height <= 574, isTrue);
      final b = WinState.fit(const Rect.fromLTWH(0, 0, 1800, 1000), [small]);
      expect(b.width <= 1092 && b.height <= 574, isTrue);
    });

    test('问不到屏幕就按存的放', () {
      const a = Rect.fromLTWH(100, 80, 1000, 700);
      expect(WinState.fit(a, const []), a);
    });

    test('小窗播放的时候不记，平时记进 window.json', () async {
      final f = File('${dir.path}/window.json');
      if (f.existsSync()) f.deleteSync();
      WinWatch.I.paused = true;
      await WinWatch.I.keep();
      expect(f.existsSync(), isFalse);
      WinWatch.I.paused = false;
      await WinWatch.I.keep();
      expect(
        (await WinState.load()).rect,
        const Rect.fromLTWH(10, 20, 900, 700),
      );
    });
  });

  group('拖进来', () {
    late String url, txt;
    setUp(() {
      url = '${dir.path}/视频.url';
      txt = '${dir.path}/链接.txt';
      File(url).writeAsStringSync(
        '[InternetShortcut]\r\nURL=https://www.bilibili.com/video/BV1xx411c7mD\r\n',
      );
      File(txt).writeAsStringSync('BV1ab411c7mD\nBV1cd411c7mD\n');
    });

    test('分堆：视频、音乐、图片、网址快捷方式、小文本、别的', () async {
      final d = await DropPile.of([
        r'C:\v\a.MP4',
        r'C:\v\b.mp3',
        r'C:\v\c.PNG',
        r'C:\v\d.docx',
        url,
        txt,
      ], ' BV1zz411c7mD ');
      expect(d.videos, ['C:/v/a.MP4']);
      expect(d.audios, ['C:/v/b.mp3']);
      expect(d.images, ['C:/v/c.PNG']);
      expect(d.others, ['C:/v/d.docx']);
      expect(d.text.split('\n'), [
        'BV1zz411c7mD',
        'https://www.bilibili.com/video/BV1xx411c7mD',
        'BV1ab411c7mD',
        'BV1cd411c7mD',
      ]);
    });

    test('大文本不读，免得卡住', () async {
      final f = '${dir.path}/很大.txt';
      File(f).writeAsStringSync('BV1xx411c7mD\n' * 30000);
      expect((await DropPile.of([f], '')).text, '');
    });

    testWidgets('链接交给主页；认不出的文件说一声；图片要先切到 AI', (t) async {
      final got = <String>[];
      DeskShell.onText = got.add;
      await t.pumpWidget(_app(const Scaffold()));
      await _call('open', {'text': 'https://b23.tv/abc'});
      expect(got, ['https://b23.tv/abc']);
      await _call('open', {
        'files': [r'C:\a\作业.docx'],
      });
      await t.pump();
      expect(find.textContaining('认不出这个文件'), findsOneWidget);
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(seconds: 1)); // 等上一条收起来
      }
      await _call('open', {
        'files': [r'C:\a\图.png'],
      });
      await t.pump();
      expect(find.textContaining('先把主页切到 AI 助手'), findsOneWidget);
      expect(AiImages.pending.value, isEmpty);
      await t.pump(const Duration(seconds: 6));
      expect(t.takeException(), isNull);
    });

    testWidgets('拖到桌面图标上：--tray 这种不当成字，文件和链接分得开', (t) async {
      final got = <String>[];
      DeskShell.onText = got.add;
      await t.pumpWidget(_app(const Scaffold()));
      await t.runAsync(() => DeskShell.openArgs(['--tray']));
      expect(got, isEmpty);
      await t.runAsync(() => DeskShell.openArgs(['--tray', txt]));
      expect(got.single, contains('BV1ab411c7mD'));
      await t.runAsync(() => DeskShell.openArgs(['BV1zz411c7mD']));
      expect(got.last, 'BV1zz411c7mD');
    });

    testWidgets('拖着停在窗口上盖一层提示，挪走就没了，不挡点击', (t) async {
      _size(t, 1180, 760);
      var taps = 0;
      await t.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: FilledButton(
                onPressed: () => taps++,
                child: const Text('按钮'),
              ),
            ),
          ),
        ),
      );
      expect(find.text('松手就打开'), findsNothing);
      await _call('dragEnter', 'text');
      await t.pumpAndSettle();
      expect(find.text('松手就打开'), findsOneWidget);
      expect(find.textContaining('BV 号都认'), findsOneWidget);
      await t.tap(find.text('按钮'), warnIfMissed: false);
      expect(taps, 1);
      await _call('dragEnter', 'files');
      await t.pumpAndSettle();
      expect(find.textContaining('图片交给 AI 看'), findsOneWidget);
      await _call('dragLeave');
      await t.pumpAndSettle();
      expect(find.text('松手就打开'), findsNothing);
    });
  });

  group('提醒和任务栏', () {
    test('下载进度走任务栏：同一个数不重复说，下完收掉', () async {
      double last() =>
          ((_win.last.arguments as Map)['progress'] as num).toDouble();
      expect(await Native.svcStart('喵载', '准备中'), isNull);
      await Native.svcUpdate('喵载', '', 40);
      expect(_win.single.method, 'setProgressBar');
      expect(last(), closeTo(0.4, 0.001));
      await Native.svcUpdate('喵载', '换了字', 40);
      expect(_win.length, 1);
      await Native.svcUpdate('喵载', '', -1);
      expect(last(), greaterThan(1), reason: '不知道多少时来回跑');
      await Native.svcStop();
      expect(last(), lessThan(0));
    });

    test('下载完弹提醒；窗口就在眼前时不弹', () async {
      await Native.notifyResult('下载完成', '3 个都好了');
      expect(_said.single.method, 'notify');
      expect(_said.single.arguments, {'title': '下载完成', 'text': '3 个都好了'});
      _said.clear();
      _focused = true;
      await Native.notifyResult('下载完成', '3 个都好了');
      expect(_said, isEmpty);
    });

    test('点提醒只管最后那一条，点一次算一次', () async {
      final hit = <String>[];
      await DeskShell.notify('a', '', onTap: () => hit.add('a'));
      await DeskShell.notify('b', '', onTap: () => hit.add('b'));
      await _call('notifyTap');
      await _call('notifyTap');
      expect(hit, ['b']);
    });

    test('关机：先存，再告诉系统存好了；存的时候出错也要说', () async {
      var n = 0;
      DeskShell.onEnd = () => n++;
      await _call('endSession');
      expect(n, 1);
      expect(_said.map((c) => c.method), ['saved']);
      _said.clear();
      DeskShell.onEnd = () => throw StateError('坏了');
      try {
        await _call('endSession');
      } catch (_) {}
      expect(_said.map((c) => c.method), ['saved']);
      DeskShell.onEnd = null;
    });

    test('装新版、卸载前叫一声就退出', () async {
      var n = 0;
      DeskShell.onQuit = () => n++;
      await _call('quit');
      expect(n, 1);
      DeskShell.onQuit = null;
    });

    test('手机上不碰这些', () async {
      Plat.desktop = false;
      await Native.svcUpdate('喵载', '', 40);
      await Native.notifyResult('a', 'b');
      expect(_said, isEmpty);
      expect(_win, isEmpty);
    });
  });

  testWidgets('播放键和播放卡片：歌名对得上，能暂停、切歌，停了就收走', (t) async {
    await t.runAsync(() async {
      Future<void> beat() =>
          Future<void>.delayed(const Duration(milliseconds: 200));
      Map<Object?, Object?> card() =>
          _said.lastWhere((c) => c.method == 'media').arguments as Map;
      final a = '${dir.path}/a.mp3', b = '${dir.path}/b.mp3';
      File(a).writeAsBytesSync([0]);
      File(b).writeAsBytesSync([0]);
      await AudioHub.I.play([
        AudioEntry(
          id: '1',
          title: '第一首',
          artist: '甲',
          path: a,
          cover: 'https://i0.hdslb.com/a.jpg',
        ),
        AudioEntry(id: '2', title: '第二首', artist: '乙', path: b),
      ]);
      await beat();
      expect(card()['title'], '第一首');
      expect(card()['artist'], '甲');
      expect(card()['playing'], isTrue);
      expect(card()['next'], isTrue);
      expect(card()['prev'], isFalse);
      expect('${card()['cover']}', startsWith('https://'));
      await _call('mediaKey', 1);
      await beat();
      expect(AudioHub.I.player.playing, isFalse);
      expect(card()['playing'], isFalse);
      await _call('mediaKey', 0);
      await beat();
      expect(AudioHub.I.player.playing, isTrue);
      await _call('mediaKey', 6);
      await beat();
      expect(card()['title'], '第二首');
      expect(card()['cover'], '');
      expect(card()['next'], isFalse);
      await _call('mediaKey', 6); // 已经是最后一首，不出错
      await AudioHub.I.stop();
      await beat();
      expect(_said.last.method, 'mediaOff');
      _said.clear();
      await _call('mediaKey', 0); // 没在放：按了没反应，不崩
      await beat();
      expect(_said, isEmpty);
    });
  });

  group('大窗口用起来', () {
    setUp(() async {
      final now = DateTime.now();
      final noon = DateTime(now.year, now.month, now.day, 12);
      await Store.I.addDlRecords([
        for (var i = 0; i < 5; i++)
          DlRecord(
            id: '$i',
            kind: 'video',
            title: '视频$i',
            upName: 'UP',
            cover: '',
            label: '1080P',
            paths: ['/v/$i.mp4'],
            ts:
                noon
                    .subtract(Duration(days: i == 0 ? 0 : 1))
                    .millisecondsSinceEpoch -
                i * 60000,
          ),
      ]);
    });

    Offset at(WidgetTester t, String s) => t.getTopLeft(find.text(s));

    testWidgets('已下载：手机一列，普通窗口两列，1080P 三列；换一天另起一行', (t) async {
      Future<void> open(double w, double h, {double text = 1}) async {
        _size(t, w, h);
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(_app(const DownloadsPage(), text: text));
        await t.pump(const Duration(seconds: 1));
        expect(t.takeException(), isNull, reason: '$w × $text');
      }

      await open(392, 850);
      expect(at(t, '视频1').dx, at(t, '视频2').dx);
      await open(1180, 760);
      expect(at(t, '视频1').dy, at(t, '视频2').dy);
      expect(at(t, '视频3').dx, at(t, '视频1').dx);
      expect(at(t, '视频0').dy, lessThan(at(t, '昨天').dy));
      expect(at(t, '昨天').dy, lessThan(at(t, '视频1').dy));
      await open(1920, 1040);
      expect(at(t, '视频1').dy, at(t, '视频3').dy);
      expect(at(t, '视频4').dx, at(t, '视频1').dx);
      await open(1180, 760, text: 2);
      expect(at(t, '视频1').dx, at(t, '视频2').dx, reason: '字大了排回一列');
    });

    for (final (name, page, l, r) in [
      ('高考打卡', const GaokaoPage(), '距离高考', '最近 8 周'),
      ('单词', const WordsPage(), '学过', '今天的词'),
      ('学习计划', const StudyPlanPage(), '每周', '月考成绩'),
    ]) {
      testWidgets('$name：宽了左右两栏，窄了上下排', (t) async {
        for (final (w, h, text, two) in [
          (392.0, 850.0, 1.0, false),
          (900.0, 700.0, 1.0, false),
          (1180.0, 760.0, 1.0, true),
          (1920.0, 1040.0, 1.0, true),
          (1180.0, 760.0, 1.6, false),
        ]) {
          _size(t, w, h);
          await t.pumpWidget(const SizedBox());
          await t.pumpWidget(_app(page, text: text));
          await t.pump(const Duration(seconds: 1));
          expect(t.takeException(), isNull, reason: '$w × $text');
          expect(WideSplit.on(t.element(find.byType(WideSplit))), two);
          if (!two) continue;
          final a = t.getTopLeft(find.textContaining(l).first);
          final b = t.getTopLeft(find.textContaining(r).first);
          expect(b.dx, greaterThan(w / 2));
          expect(a.dx, lessThan(w / 2));
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(minutes: 1));
      });
    }
  });

  test('更新：安装包装的给安装包，解压的给压缩包，没有安装包就还给压缩包', () {
    final i = UpdateInfo.fromJson({
      'tag': 'v9.9',
      'version': '9.9',
      'win': 'a.zip',
      'setup': 'a-setup.exe',
    })!;
    expect(Updater.I.winUrl(i, setup: true), endsWith('/v9.9/a-setup.exe'));
    expect(Updater.I.winUrl(i, setup: false), endsWith('/v9.9/a.zip'));
    final old = UpdateInfo.fromJson({
      'tag': 'v9.9',
      'version': '9.9',
      'win': 'a.zip',
    })!;
    expect(Updater.I.winUrl(old, setup: true), endsWith('/v9.9/a.zip'));
    expect(Updater.installed, isFalse);
    final bad = UpdateInfo.fromJson({
      'tag': 'v9.9',
      'version': '9.9',
      'setup': '../x.exe',
    })!;
    expect(Updater.I.winUrl(bad, setup: true), isNull);
  });

  testWidgets('没连上网时拖链接进来：先记着，不红屏', (t) async {
    Plat.desktop = false; // 主页按手机排，拖链接走的是同一个入口
    t.view.physicalSize = const Size(784, 1700);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.runAsync(() => BiliApi.I.init());
    BiliApi.I.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (o, h) => h.reject(
          DioException.connectionError(requestOptions: o, reason: '没网'),
        ),
      ),
    );
    await t.pumpWidget(_app(const HomePage()));
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await t.pump(const Duration(milliseconds: 260));
    }
    DeskShell.onText!('https://www.bilibili.com/video/BV1xx411c7mD');
    await t.pump(const Duration(milliseconds: 300));
    expect(t.takeException(), isNull);
    expect(find.textContaining('自动打开'), findsWidgets);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 2));
  });
}
