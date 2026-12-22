// 迷你播放条放在页面底栏里，只能占窄窄一条，不能撑满整页。
// 用真的 MiniPlayer 和 AudioHub，只把系统播放器那层换成假的。
import 'dart:async';

import 'package:bili_helper/media.dart';
import 'package:bili_helper/pages/music_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';

class _FakePlatform extends JustAudioPlatform {
  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      _FakePlayer(request.id);

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async => DisposePlayerResponse();

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async => DisposeAllPlayersResponse();
}

class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(super.id);
  final _events = StreamController<PlaybackEventMessage>.broadcast();

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    _events.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updateTime: DateTime.now(),
        updatePosition: Duration.zero,
        bufferedPosition: Duration.zero,
        duration: const Duration(minutes: 3),
        icyMetadata: null,
        currentIndex: request.initialIndex ?? 0,
        androidAudioSessionId: null,
      ),
    );
    return LoadResponse(duration: const Duration(minutes: 3));
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async => PlayResponse();
  @override
  Future<PauseResponse> pause(PauseRequest request) async => PauseResponse();
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async =>
      SetSpeedResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async => SetShuffleOrderResponse();
  @override
  Future<SeekResponse> seek(SeekRequest request) async => SeekResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async =>
      DisposeResponse();
}

const _pageKey = ValueKey('pageBody');

Future<void> _start(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    final hub = AudioHub.I;
    await hub.player.setAudioSources([
      AudioSource.uri(Uri.parse('https://example.com/a.m4a')),
    ]);
    hub.queue = const [AudioEntry(id: 'a', title: '测试歌曲', artist: '测试作者')];
    hub.changed.value++;
  });
  expect(AudioHub.I.current, isNotNull, reason: '没进入正在播放的状态，后面量的高度不算数');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    JustAudioPlatform.instance = _FakePlatform();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
  });

  testWidgets('底栏里：播放条只占一条，页面还看得见', (tester) async {
    await _start(tester);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          bottomNavigationBar: MiniPlayer(),
          body: SizedBox.expand(key: _pageKey),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('测试歌曲'), findsOneWidget);
    final bar = tester.getSize(find.byType(MiniPlayer)).height;
    final body = tester.getSize(find.byKey(_pageKey)).height;
    debugPrint('量到 底栏：播放条 $bar，页面内容 $body，整屏 800');
    expect(bar, inInclusiveRange(40, 100));
    expect(body, greaterThan(600));
  });

  testWidgets('列表里：播放条只占一条', (tester) async {
    await _start(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ListView(children: const [MiniPlayer()])),
      ),
    );
    await tester.pump();
    expect(find.text('测试歌曲'), findsOneWidget);
    final bar = tester.getSize(find.byType(MiniPlayer)).height;
    debugPrint('量到 列表：播放条 $bar，整屏 800');
    expect(bar, inInclusiveRange(40, 100));
  });

  testWidgets('没在放：底栏仍占住导航条那一截', (tester) async {
    AudioHub.I.queue = const [];
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          bottomNavigationBar: MiniPlayer(),
          body: SizedBox.expand(key: _pageKey),
        ),
      ),
    );
    await tester.pump();
    expect(tester.getSize(find.byType(MiniPlayer)).height, 48);
    expect(tester.getSize(find.byKey(_pageKey)).height, 752);
  });
}
