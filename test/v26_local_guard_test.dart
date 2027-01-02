// 本地歌第二轮：用户的歌在哪条路上都删不掉、改不了名、盖不掉；Windows 上的怪事（OneDrive、长路径、
// 反斜杠）；U 盘拔了以后歌单怎么办；AI 挑歌看不看得到点了名的歌手。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/batch.dart';
import 'package:bili_helper/devtools.dart';
import 'package:bili_helper/dl_recover.dart';
import 'package:bili_helper/dl_tools.dart';
import 'package:bili_helper/local_scan.dart';
import 'package:bili_helper/local_songs.dart';
import 'package:bili_helper/media.dart';
import 'package:bili_helper/music.dart';
import 'package:bili_helper/native.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/win.dart';
import 'package:bili_helper/wipe.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一首带标签的 MP3（ID3v2.3，够读就行）
List<int> song({String title = '', String album = '', String link = ''}) {
  List<int> n(int v) => [for (var i = 3; i >= 0; i--) v >> (8 * i) & 255];
  final body = [
    for (final (k, v) in [
      ('TIT2', title),
      ('TALB', album),
      ('TXXX', link.isEmpty ? '' : 'comment\u0000$link'),
    ])
      if (v.isNotEmpty) ...[
        ...latin1.encode(k),
        ...n(utf8.encode(v).length + 1),
        0, 0, 3, //
        ...utf8.encode(v),
      ],
    ...List.filled(20, 0),
  ];
  return [
    ...latin1.encode('ID3'), 3, 0, 0, //
    for (var i = 3; i >= 0; i--) body.length >> (7 * i) & 127,
    ...body,
    ...List.filled(200, 1),
  ];
}

class _Platform extends JustAudioPlatform {
  _Player? p; // 出错以后会换一个新的
  final loads = <LoadRequest>[];
  int plays = 0;
  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      p = _Player(request.id, loads, () => plays++);
  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest r) async =>
      DisposePlayerResponse();
  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest r,
  ) async => DisposeAllPlayersResponse();
}

class _Player extends AudioPlayerPlatform {
  _Player(super.id, this.loads, this.onPlay);
  final void Function() onPlay;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  final List<LoadRequest> loads;
  void at(int i, {Duration pos = Duration.zero, int? error}) => _events.add(
    PlaybackEventMessage(
      processingState: error == null
          ? ProcessingStateMessage.ready
          : ProcessingStateMessage.idle,
      updateTime: DateTime.now(),
      updatePosition: pos,
      bufferedPosition: Duration.zero,
      duration: const Duration(minutes: 3),
      icyMetadata: null,
      currentIndex: i,
      androidAudioSessionId: null,
      errorCode: error,
      errorMessage: error == null ? null : 'x',
    ),
  );
  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;
  @override
  Future<LoadResponse> load(LoadRequest r) async {
    loads.add(r);
    at(r.initialIndex ?? 0, pos: r.initialPosition ?? Duration.zero);
    return LoadResponse(duration: const Duration(minutes: 3));
  }

  @override
  Future<SeekResponse> seek(SeekRequest r) async => SeekResponse();
  @override
  Future<PlayResponse> play(PlayRequest r) async {
    onPlay();
    return PlayResponse();
  }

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  late String dir;
  final me = LocalSongs.I;

  File put(String name, List<int> b) => File('$dir/$name')
    ..createSync(recursive: true)
    ..writeAsBytesSync(b);

  Future<void> record(String path, {String label = 'MP3 192kbps'}) =>
      Store.I.addDlRecord(
        DlRecord(
          id: 'r$path',
          kind: 'mp3',
          title: '标题',
          upName: 'UP',
          cover: '',
          label: label,
          paths: [path],
          ts: 1,
        ),
      );

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('guard');
    dir = '${tmp.path}/music';
    Directory(dir).createSync();
    for (final d in ['app', 'temp']) {
      Directory('${tmp.path}/$d').createSync();
    }
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (c) async => c.method == 'getTemporaryDirectory'
          ? '${tmp.path}/temp'
          : '${tmp.path}/app',
    );
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await Store.I.wipeAll();
    Plat.desktop = true;
    LocalSongs.testRoots = [dir];
    await me.forget();
  });
  tearDown(() async {
    await me.forget();
    LocalSongs.testRoots = null;
    Win.testLook = null;
    Plat.desktop = false;
    tmp.deleteSync(recursive: true);
  });

  group('找回记录不把用户自己的歌当成下载的', () {
    test('写着别的专辑的不收；喵载写的专辑名、视频链接、BV 号照收', () async {
      Store.I.dlDir = dir;
      put('周杰伦 - 晴天.mp3', song(title: '晴天', album: '叶惠美'));
      put('某UP - 翻唱.mp3', song(title: '翻唱', album: Batch.album));
      put('转出来的.mp3', song(
        album: '某合集',
        link: 'https://www.bilibili.com/video/BV1xx411c7mD',
      ));
      put('老歌 [BV1xx411c7mE].mp3', song(album: '某合集'));
      put('什么都没写.mp3', song());
      final r = await DlRecover.run();
      final got = {
        for (final h in Store.I.dlHistory) h.paths.single.split('/').last,
      };
      expect(r.added, 4);
      expect(got, {
        '某UP - 翻唱.mp3',
        '转出来的.mp3',
        '老歌 [BV1xx411c7mE].mp3',
        '什么都没写.mp3',
      });
    });

    test('什么都没写、但是扫本地歌时扫到过的，也不收', () async {
      Store.I.dlDir = dir;
      put('歌手 - 没标签.mp3', song());
      put('某UP - 翻唱.mp3', song(album: Batch.album));
      await me.scan();
      final r = await DlRecover.run();
      expect(r.added, 1);
      expect(Store.I.dlHistory.single.title, '翻唱');
    });
  });

  group('以前已经错记成下载的', () {
    test('没扫描过也删不掉、改不了名，喵载真下载的照样能', () async {
      final his = put('周杰伦 - 晴天.mp3', song(album: '叶惠美'));
      final bare = put('歌手 - 没标签.mp3', song());
      final ours = put('某UP - 翻唱.mp3', song(album: Batch.album));
      for (final f in [his, bare, ours]) {
        await record(f.path, label: '找回');
      }
      expect(await me.keep([his.path, bare.path, ours.path]), {
        his.path,
        bare.path,
      });
      final (ok, bad) = await DlTools.rename(Store.I.dlHistory, '改 {title}');
      expect((ok, bad), (1, 0));
      expect(his.existsSync() && bare.existsSync(), isTrue);
      expect(ours.existsSync(), isFalse);
      final now = [for (final r in Store.I.dlHistory) ...r.paths];
      expect(await Native.delete(now), 1);
      expect(his.existsSync() && bare.existsSync(), isTrue);
    });

    test('扫描以后，这样的歌算本地歌，不算下载的', () async {
      final his = put('周杰伦 - 晴天.mp3', song(album: '叶惠美'));
      final ours = put('某UP - 翻唱.mp3', song(album: Batch.album));
      await record(his.path, label: '找回');
      await record(ours.path, label: '找回');
      await me.scan();
      expect(me.isMine(his.path), isTrue);
      expect(me.isMine(ours.path), isFalse);
    });
  });

  test('下载的新歌撞上用户自己的同名歌：要换个名字，不盖掉', () async {
    final his = put('周杰伦 - 晴天.mp3', song(album: '叶惠美'));
    final old = put('某UP - 翻唱.mp3', song(album: Batch.album));
    final had = put('下载过.mp3', song());
    await record(had.path);
    expect(Batch.theirSong(his.path), isTrue);
    expect(Batch.theirSong(old.path), isFalse, reason: '喵载以前下的，重下就盖掉');
    expect(Batch.theirSong(had.path), isFalse);
    expect(Batch.theirSong('$dir/没有.mp3'), isFalse);
  });

  test('电脑上清缓存、清空数据，只动喵载自己放进临时文件夹的', () async {
    final t = '${tmp.path}/temp';
    const his = ['别的程序.tmp', 'update', '晴天.mp3'];
    const ours = ['mz_say_123_0.wav', 'img5.jpg', 'share_card_BV1.png', '喵载每天用量.csv'];
    void fill() {
      for (final n in [...his, ...ours]) {
        File('$t/$n').writeAsStringSync('12345');
      }
      Directory('$t/cache_merge').createSync();
      File('$t/cache_merge/a.m4s').writeAsStringSync('12345');
    }

    fill();
    expect((await CacheInfo.sizes()).$1, 25);
    expect(await CacheInfo.clear(), 25);
    Set<String> left() => {
      for (final e in Directory(t).listSync()) e.path.split('/').last,
    };
    expect(left(), his.toSet());
    fill();
    await wipeDirContents([Directory(t)], only: CacheInfo.ours);
    expect(left(), his.toSet());
    // 手机上的临时文件夹是喵载自己的，照旧全清
    Plat.desktop = false;
    await CacheInfo.clear();
    expect(left(), isEmpty);
  });

  group('Windows', () {
    const cloud = 0x9000601A, junction = 0xA0000003, link = 0xA000000C;

    test('OneDrive 里的文件夹、歌不当成快捷方式跳过；真的快捷方式照样不跟', () {
      put('真身/云上的.mp3', song(title: '云上的'));
      final real = put('散歌.mp3', song(title: '散歌'));
      Link('$dir/云文件夹').createSync('$dir/真身');
      Link('$dir/云.mp3').createSync(real.path);
      Link('$dir/联接').createSync('$dir/真身');
      Link('$dir/快捷方式').createSync('$dir/真身');
      Win.testLook = (p) => switch (p.split('/').last) {
        '云文件夹' => (0x400 | 0x10, cloud),
        '云.mp3' => (0x400 | 0x20, cloud),
        '联接' => (0x400 | 0x10, junction),
        '快捷方式' => (0x400 | 0x10, link),
        _ => (0, 0),
      };
      final got = <String>[];
      SongScanner(
        ScanAsk(
          roots: [dir],
          exts: playableSongExts(win: true, ios: false),
          win: true,
        ),
        onSong: (r) => got.add(r.path.substring(dir.length + 1)),
      ).run();
      expect(got.toSet(), {'散歌.mp3', '云.mp3', '云文件夹/云上的.mp3', '真身/云上的.mp3'});
    });

    test('还在网盘上没下来的歌：不打开，找封面也不打开', () {
      final f = put('a.mp3', song(title: '标签里的名字'));
      Win.testLook = (p) => (0x400000, 0);
      expect(readRec(f.path, win: true)!.title, 'a');
      expect(DlRecover.songMark(f.path), (false, ''));
      Win.testLook = null;
      expect(readRec(f.path, win: true)!.title, '标签里的名字');
    });

    test('隐藏的文件夹跳过；带「系统」标记的（换过图标）照扫', () {
      Win.testLook = (p) => (p.endsWith('藏') ? 0x12 : 0x14, 0);
      expect(Win.hiddenDir('D:/藏'), isTrue);
      expect(Win.hiddenDir('D:/换过图标'), isFalse);
    });

    test('太长的路径换一种写法，短的不动', () {
      final long = 'D:/${'长' * 260}.mp3';
      expect(Win.longPath('D:/歌/a.mp3'), r'D:\歌\a.mp3');
      expect(Win.longPath(long), startsWith(r'\\?\D:\长'));
      expect(Win.longPath('//电脑/$long'), startsWith(r'\\?\UNC\电脑\'));
    });

    test('歌单里的反斜杠一律当分隔号，位置写得干干净净', () {
      List<String> at(String w) => listTargets(w, 'D:/单', win: true);
      expect(at(r'..\歌\a.mp3'), ['D:/歌/a.mp3']);
      expect(at(r'歌\a.mp3'), ['D:/单/歌/a.mp3']);
      expect(at(r'\歌\a.mp3'), ['D:/歌/a.mp3']);
      expect(at(r'C:\歌\a.mp3'), ['C:/歌/a.mp3']);
      expect(at(r'\\电脑\歌\a.mp3'), ['//电脑/歌/a.mp3']);
    });

    test('大小写不一样的是同一个：扫两遍不重复，下载记录也对得上', () async {
      final f = put('a.mp3', song());
      await record(f.path.toUpperCase());
      await me.scan();
      expect(me.isMine(f.path), isFalse);
      expect(Music.I.library(exists: (_) => true), hasLength(1));
      final had = me.roots.length;
      await me.addRoot(r'C:\Music\');
      await me.addRoot('c:/music');
      expect(me.roots.length, had + 1);
    });
  });

  test('U 盘拔了：几百首找不到，只记一条日志，还在的照样放', () async {
    JustAudioPlatform.instance = _Platform();
    m.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (c) async => c.method == 'getConfiguration' ? null : true,
    );
    final ok = put('还在.mp3', song());
    final before = (Store.I.logs).length;
    await AudioHub.I.play([
      for (var i = 0; i < 400; i++)
        AudioEntry(id: '$i', title: '歌$i', artist: 'a', path: 'E:/$i.mp3'),
      AudioEntry(id: 'ok', title: '还在', artist: 'a', path: ok.path),
    ]);
    expect(AudioHub.I.lastSkipped, 400);
    expect(AudioHub.I.queue.single.title, '还在');
    expect(Store.I.logs.length, before + 1);
    expect(Store.I.logs.first, contains('400 首'));
  });

  test('U 盘没插的时候重新扫：上次扫到的不丢，插回来又有了', () async {
    final usb = Directory('${tmp.path}/U盘')..createSync();
    File('${usb.path}/盘里的.mp3').writeAsBytesSync(song());
    put('本机.mp3', song());
    List<String> names() => [for (final s in me.songs) s.title]..sort();
    await me.addRoot(usb.path);
    await me.scan();
    expect(names(), ['本机', '盘里的']);
    usb.renameSync('${tmp.path}/拔了');
    await me.scan();
    expect(names(), ['本机']);
    Directory('${tmp.path}/拔了').renameSync(usb.path);
    await me.refresh();
    expect(names(), ['本机', '盘里的']);
    // 文件夹在、歌删掉了的，重新扫就没了
    File('${usb.path}/盘里的.mp3').deleteSync();
    await me.scan();
    expect(me.info('${usb.path}/盘里的.mp3'), isNull);
  });

  test('曲库几千首时，点了名的歌手、文件夹一定给 AI 看得到', () {
    final lib = [
      for (var i = 0; i < 3000; i++)
        Song(
          path: '/m/${i % 100 == 0 ? '跑步' : '别的'}/$i.mp3',
          title: '歌$i',
          artist: i % 60 == 0 ? '周杰伦/费玉清' : '某人',
        ),
    ];
    final a = Music.aiPool(lib, '来点周杰伦的歌');
    expect(a, hasLength(400));
    expect({for (final s in a) s.id}, hasLength(400));
    expect(a.where((s) => s.artist.contains('周杰伦')), hasLength(50));
    expect(
      Music.aiPool(lib, '跑步时听').where((s) => s.folder == '跑步'),
      hasLength(30),
    );
    expect(Music.aiPool(lib.take(10).toList(), 'x'), hasLength(10));
  });
}
