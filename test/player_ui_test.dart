// 正在听、歌词、播放列表、看视频的操作层：真页面，只把系统播放器那层换成假的。
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:bili_helper/cover_tone.dart';
import 'package:bili_helper/media.dart';
import 'package:bili_helper/pages/audio_page.dart';
import 'package:bili_helper/pages/lyrics_view.dart';
import 'package:bili_helper/pages/music_page.dart';
import 'package:bili_helper/pages/now_widgets.dart';
import 'package:bili_helper/pages/queue_sheet.dart';
import 'package:bili_helper/pages/video_controls.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

final seeks = <(int?, Duration?)>[];

class _Audio extends JustAudioPlatform {
  @override
  Future<AudioPlayerPlatform> init(InitRequest r) async => _Player(r.id);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async =>
      DisposePlayerResponse();
  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest r,
  ) async => DisposeAllPlayersResponse();
}

class _Player extends AudioPlayerPlatform {
  _Player(super.id);
  final _e = StreamController<PlaybackEventMessage>.broadcast();
  int idx = 0;
  Duration pos = const Duration(seconds: 20);
  void emit() => _e.add(
    PlaybackEventMessage(
      processingState: ProcessingStateMessage.ready,
      updateTime: DateTime.now(),
      updatePosition: pos,
      bufferedPosition: pos,
      duration: const Duration(minutes: 3),
      icyMetadata: null,
      currentIndex: idx,
      androidAudioSessionId: null,
    ),
  );
  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _e.stream;
  @override
  Future<LoadResponse> load(LoadRequest r) async {
    idx = r.initialIndex ?? 0;
    emit();
    return LoadResponse(duration: const Duration(minutes: 3));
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
  Future<SeekResponse> seek(SeekRequest r) async {
    seeks.add((r.index, r.position));
    pos = r.position ?? pos;
    idx = r.index ?? idx;
    emit();
    return SeekResponse();
  }

  @override
  Future<DisposeResponse> dispose(DisposeRequest r) async => DisposeResponse();
}

final vseeks = <Duration>[];
final vspeeds = <double>[];

class _Video extends VideoPlayerPlatform {
  @override
  Future<void> init() async {}
  @override
  Future<void> dispose(int id) async {}
  @override
  Future<int?> create(DataSource d) async => 1;
  @override
  Future<int?> createWithOptions(VideoCreationOptions o) async => 1;
  @override
  Stream<VideoEvent> videoEventsFor(int id) => Stream.value(
    VideoEvent(
      eventType: VideoEventType.initialized,
      duration: const Duration(minutes: 10),
      size: const Size(1920, 1080),
      rotationCorrection: 0,
    ),
  );
  @override
  Future<void> setLooping(int id, bool l) async {}
  @override
  Future<void> play(int id) async {}
  @override
  Future<void> pause(int id) async {}
  @override
  Future<void> setVolume(int id, double v) async {}
  @override
  Future<void> setPlaybackSpeed(int id, double v) async => vspeeds.add(v);
  @override
  Future<void> seekTo(int id, Duration p) async => vseeks.add(p);
  @override
  Future<Duration> getPosition(int id) async => const Duration(minutes: 2);
  @override
  Widget buildView(int id) => const ColoredBox(color: Colors.black);
  @override
  Widget buildViewWithOptions(VideoViewOptions o) => buildView(1);
}

late Directory dir;
const lines = ['第一句词', '第二句词', '第三句词', '第四句词', '第五句词', '第六句词'];

Future<void> startSongs(
  WidgetTester t, {
  Size size = const Size(392, 820),
  double text = 1,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
  await t.runAsync(() async {
    final hub = AudioHub.I;
    final q = [
      for (var i = 0; i < 4; i++)
        AudioEntry(
          id: 'f:$i',
          title: '第${i + 1}首歌的名字有点长长长长长长长长',
          artist: '某位 UP',
          path: '${dir.path}/s$i.mp3',
        ),
    ];
    await hub.player.setAudioSources([
      for (final e in q) AudioSource.uri(Uri.file(e.path)),
    ], initialIndex: 1);
    hub.queue = q;
    hub.changed.value++;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await t.pump(const Duration(milliseconds: 120));
  }
}

Widget app(Widget home, {Brightness b = Brightness.light}) =>
    MaterialApp(theme: appTheme(b), home: home);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    JustAudioPlatform.instance = _Audio();
    VideoPlayerPlatform.instance = _Video();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    dir = Directory.systemTemp.createTempSync('player_ui');
    for (var i = 0; i < 4; i++) {
      File('${dir.path}/s$i.lrc').writeAsStringSync(
        [
          for (var k = 0; k < lines.length; k++)
            '[00:${(k * 10).toString().padLeft(2, '0')}.00]${lines[k]}',
        ].join('\n'),
      );
    }
  });
  tearDownAll(() => dir.deleteSync(recursive: true));

  test('封面取色：几百种颜色，亮的暗的，字和按钮都看得清', () {
    final r = math.Random(7);
    for (var i = 0; i < 400; i++) {
      final seed = Color.fromARGB(
        255,
        r.nextInt(256),
        r.nextInt(256),
        r.nextInt(256),
      );
      for (final (b, black) in const [
        (Brightness.light, false),
        (Brightness.dark, false),
        (Brightness.dark, true),
      ]) {
        final t = Tone.of(seed, b, black: black);
        // 底图最亮 / 最暗能到的地方，和渐变到的底色，两头都要过
        final worst = b == Brightness.dark ? Tone.darkMax : Tone.lightMin;
        double vs(Color c) {
          final y = lumOf(c);
          return (math.max(y, worst) + 0.05) / (math.min(y, worst) + 0.05);
        }

        expect(vs(t.on), greaterThan(5.5), reason: '主要文字 $seed $b');
        expect(contrastOf(t.on, t.bottom), greaterThan(7));
        expect(vs(t.sub), greaterThan(4.4), reason: '次要文字 $seed $b');
        expect(contrastOf(t.sub, t.bottom), greaterThan(4.5));
        expect(vs(t.accent), greaterThan(3.4), reason: '进度条 $seed $b');
        expect(
          contrastOf(t.accent, t.onAccent),
          greaterThan(4.5),
          reason: '播放键上的图标',
        );
      }
    }
  });

  test('封面取色：红图认出红，灰图不乱上色', () {
    CoverInk ink(int r, int g, int b) => CoverInk.fromPixels(
      Uint8List.fromList([
        for (var i = 0; i < 40 * 25; i++) ...[r, g, b, 255],
      ]),
      40,
      25,
      1.6,
    );
    final red = HSLColor.fromColor(ink(200, 40, 30).seed);
    expect(red.hue < 20 || red.hue > 340, isTrue);
    expect(
      HSLColor.fromColor(ink(128, 128, 130).seed).saturation,
      lessThan(0.15),
    );
  });

  testWidgets('正在听：按钮都在，点封面看歌词，返回键先回到封面', (t) async {
    await startSongs(t);
    await t.pumpWidget(
      app(
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => openAudioPage(c),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('打开'));
    await settle(t);
    for (final tip in [
      '收起',
      '定时关闭',
      '顺序播放',
      '上一个',
      '播放',
      '下一个',
      '播放列表',
      '后退 15 秒',
      '快进 30 秒',
      '倍速',
      '看歌词',
      '更多',
      '喜欢',
    ]) {
      expect(find.byTooltip(tip), findsWidgets, reason: tip);
    }
    expect(find.text('第三句词'), findsOneWidget); // 20 秒，封面下面就有这句
    await t.tap(find.bySemanticsLabel('封面，点一下看歌词'));
    await settle(t);
    expect(find.byType(LyricsView), findsOneWidget);
    expect(find.textContaining('同名的 lrc'), findsOneWidget);
    // 点一句跳过去
    seeks.clear();
    await t.tap(find.text('第五句词'));
    await settle(t);
    expect(seeks.last.$2, const Duration(seconds: 40));
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byType(LyricsView), findsNothing);
    expect(find.byType(AudioPage), findsOneWidget);
    await t.binding.handlePopRoute();
    await settle(t);
    expect(find.byType(AudioPage), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('正在听：往下拖收回去，拖一点点会弹回来', (t) async {
    await startSongs(t);
    await t.pumpWidget(
      app(
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => openAudioPage(c),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('打开'));
    await settle(t);
    await t.timedDragFrom(
      const Offset(200, 60),
      const Offset(0, 60),
      const Duration(milliseconds: 600),
    );
    await settle(t);
    expect(find.byType(AudioPage), findsOneWidget);
    await t.timedDragFrom(
      const Offset(200, 60),
      const Offset(0, 520),
      const Duration(milliseconds: 500),
    );
    await settle(t);
    expect(find.byType(AudioPage), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('进度条：拖着不跳，松手才跳一次', (t) async {
    await startSongs(t);
    await t.pumpWidget(app(const AudioPage()));
    await settle(t);
    seeks.clear();
    final g = await t.startGesture(t.getCenter(find.byType(SeekBar)));
    for (var i = 0; i < 5; i++) {
      await g.moveBy(const Offset(12, 0));
      await t.pump(const Duration(milliseconds: 30));
    }
    expect(seeks, isEmpty);
    await g.up();
    await settle(t);
    expect(seeks.length, 1);
    expect(seeks.single.$2!.inSeconds, greaterThan(90));
    expect(t.takeException(), isNull);
  });

  testWidgets('划封面换歌：划一点弹回来，划过去放下一首', (t) async {
    await startSongs(t);
    await t.pumpWidget(app(const AudioPage()));
    await settle(t);
    seeks.clear();
    final at = t.getCenter(find.byType(CoverSwipe));
    await t.timedDragFrom(
      at,
      const Offset(-40, 0),
      const Duration(milliseconds: 500),
    );
    await settle(t);
    expect(seeks, isEmpty);
    await t.timedDragFrom(
      at,
      const Offset(-220, 0),
      const Duration(milliseconds: 400),
    );
    await settle(t);
    expect(seeks.single.$1, 2);
    expect(find.textContaining('第3首'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('播放列表：标出正在放的，点别的就放别的', (t) async {
    await startSongs(t);
    await t.pumpWidget(app(const AudioPage()));
    await settle(t);
    await t.tap(find.byTooltip('播放列表'));
    await settle(t);
    expect(find.byType(QueueList), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(QueueList),
        matching: find.byType(EqBars),
      ),
      findsOneWidget,
    );
    seeks.clear();
    await t.tap(
      find.descendant(
        of: find.byType(QueueList),
        matching: find.textContaining('第4首'),
      ),
    );
    await settle(t);
    expect(seeks.last.$1, 3);
    expect(t.takeException(), isNull);
  });

  testWidgets('正在听：小屏、横屏、平板、两倍字号、深色都不溢出', (t) async {
    for (final size in const [
      Size(320, 480),
      Size(320, 568),
      Size(360, 640),
      Size(392, 820),
      Size(640, 320),
      Size(800, 360),
      Size(834, 1112),
      Size(1280, 760),
    ]) {
      for (final text in const [1.0, 1.3, 2.0]) {
        await startSongs(t, size: size, text: text);
        await t.pumpWidget(
          app(
            AudioPage(key: ValueKey('$size$text')),
            b: text > 1 ? Brightness.dark : Brightness.light,
          ),
        );
        await settle(t);
        expect(t.takeException(), isNull, reason: '$size 字号 $text');
        final w = find.byTooltip('看歌词');
        if (w.evaluate().isNotEmpty) {
          await t.ensureVisible(w);
          await t.tap(w);
          await settle(t);
          expect(t.takeException(), isNull, reason: '歌词 $size 字号 $text');
        }
        expect(find.byTooltip('播放'), findsOneWidget);
      }
    }
  });

  testWidgets('迷你播放条：点一下打开正在听，左划下一首', (t) async {
    await startSongs(t);
    await t.pumpWidget(
      app(
        const Scaffold(
          bottomNavigationBar: MiniPlayer(),
          body: SizedBox.expand(),
        ),
      ),
    );
    await settle(t);
    seeks.clear();
    await t.fling(find.byType(MiniPlayer), const Offset(-160, 0), 900);
    await settle(t);
    expect(seeks.last.$1, 2);
    await t.tap(find.textContaining('第3首'));
    await settle(t);
    expect(find.byType(AudioPage), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('看视频：双击右边进 10 秒、左边退 10 秒，按住两倍速，锁住后点不动', (t) async {
    t.view.physicalSize = const Size(800, 400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    late VideoPlayerController c;
    await t.runAsync(() async {
      c = VideoPlayerController.file(File('/x.mp4'));
      await c.initialize();
      await c.play();
      await c.seekTo(const Duration(minutes: 2));
    });
    var out = 0;
    await t.pumpWidget(
      app(
        Scaffold(
          body: VideoStage(c: c, full: true, onFull: () => out++),
        ),
      ),
    );
    await t.pump();
    Future<void> twice(Offset o) async {
      await t.tapAt(o);
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(o);
      await t.pump(const Duration(milliseconds: 400));
    }

    vseeks.clear();
    await twice(const Offset(720, 120));
    expect(vseeks.last, const Duration(minutes: 2, seconds: 10));
    await t.runAsync(() => c.seekTo(const Duration(minutes: 2)));
    await twice(const Offset(80, 120));
    expect(vseeks.last, const Duration(minutes: 1, seconds: 50));

    final g = await t.startGesture(const Offset(400, 90));
    await t.pump(const Duration(milliseconds: 700));
    expect(c.value.playbackSpeed, 2);
    await g.up();
    await t.pump(const Duration(milliseconds: 100));
    expect(c.value.playbackSpeed, 1);

    await t.pump(const Duration(seconds: 1));
    if (find.byTooltip('锁住，免得误碰').evaluate().isEmpty) {
      await t.tapAt(const Offset(400, 90));
      await t.pump(const Duration(milliseconds: 400));
    }
    await t.tap(find.byTooltip('锁住，免得误碰'));
    await t.pump(const Duration(milliseconds: 300));
    vseeks.clear();
    await twice(const Offset(720, 120));
    expect(vseeks, isEmpty);
    expect(find.byTooltip('解锁'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.runAsync(c.dispose);
    await t.pump(const Duration(seconds: 4));
    expect(out, 0);
  });
}
