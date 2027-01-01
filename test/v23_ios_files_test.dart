// iPhone 版：文件放哪、App 换了文件夹以后旧路径怎么办、HEVC 的标法、在线播放的本机中转、选项过滤
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart' show MediaAction;
import 'package:bili_helper/api.dart' show VideoItem;
import 'package:bili_helper/backup.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/cache_merge.dart';
import 'package:bili_helper/clip.dart';
import 'package:bili_helper/crash_watch.dart';
import 'package:bili_helper/devtools.dart';
import 'package:bili_helper/dl_guard.dart';
import 'package:bili_helper/dl_meta.dart';
import 'package:bili_helper/dl_rules.dart';
import 'package:bili_helper/ios_home.dart';
import 'package:bili_helper/ios_life.dart';
import 'package:bili_helper/ios_loop.dart';
import 'package:bili_helper/ios_mp4.dart';
import 'package:bili_helper/ios_playable.dart';
import 'package:bili_helper/keep.dart';
import 'package:bili_helper/lyrics.dart';
import 'package:bili_helper/media.dart';
import 'package:bili_helper/native.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/third_party/just_audio_bg.dart' show iosControls;
import 'package:bili_helper/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _old = '11111111-AAAA-4BBB-8CCC-000000000001';
const _new = '22222222-DDDD-4EEE-8FFF-000000000002';
String _box(String id) => '/var/mobile/Containers/Data/Application/$id';

/// 一个 mp4 盒子
List<int> _b(String type, List<int> body) {
  final n = ByteData(4)..setUint32(0, 8 + body.length);
  return [...n.buffer.asUint8List(), ...ascii.encode(type), ...body];
}

/// 最小的 mp4：一条声音、一条画面，画面编码是 [tag]
Uint8List _mp4(String tag) {
  List<int> trak(String codec) => _b(
    'trak',
    _b(
      'mdia',
      _b(
        'minf',
        _b(
          'stbl',
          _b('stsd', [0, 0, 0, 0, 0, 0, 0, 1, ..._b(codec, List.filled(20, 0))]),
        ),
      ),
    ),
  );
  return Uint8List.fromList([
    ..._b('ftyp', ascii.encode('isomiso5')),
    ..._b('moov', [
      ..._b('mvhd', List.filled(100, 0)),
      ...trak('mp4a'),
      ...trak(tag),
    ]),
    ..._b('mdat', ascii.encode('hev1 在声音数据里也可能碰巧出现'.replaceAll(RegExp('[^a-z0-9 ]'), ''))),
  ]);
}

/// 一个 sidx 盒子：每片 [ms] 毫秒
List<int> _sidx(List<int> ms) {
  final b = ByteData(24 + 12 * ms.length)
    ..setUint32(4, 1)
    ..setUint32(8, 1000)
    ..setUint16(22, ms.length);
  for (var i = 0; i < ms.length; i++) {
    b
      ..setUint32(24 + i * 12, 100)
      ..setUint32(28 + i * 12, ms[i]);
  }
  return _b('sidx', b.buffer.asUint8List());
}

/// 假 CDN：要对了 Referer 才给；可以过期（403）、发一半就断
class _Cdn {
  _Cdn(this.data);
  final Uint8List data;
  bool dead = false;
  int cut = 0; // 前几次要数据时只发一半就断
  int hits = 0;
  final ranges = <String>[];
  late HttpServer _s;
  String get url => 'http://127.0.0.1:${_s.port}/a/b-1-30280.m4s?deadline=1';

  Future<void> start() async {
    _s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _s.listen((q) async {
      hits++;
      final r = q.response;
      try {
        if (dead || q.headers.value('referer') != 'https://www.bilibili.com/') {
          r.statusCode = 403;
          return await r.close();
        }
        final range = q.headers.value('range') ?? '';
        ranges.add(range);
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
        final a = int.parse(m[1]!);
        var b = data.length - 1;
        if (m[2]!.isNotEmpty) b = int.parse(m[2]!).clamp(0, b);
        if (a >= data.length) {
          r.statusCode = 416;
          r.headers.set('content-range', 'bytes */${data.length}');
          return await r.close();
        }
        r.statusCode = 206;
        r.headers
          ..set('content-type', 'application/octet-stream')
          ..set('content-range', 'bytes $a-$b/${data.length}');
        r.contentLength = b - a + 1;
        if (cut > 0 && b - a > 1000) {
          cut--;
          r.add(Uint8List.sublistView(data, a, a + (b - a) ~/ 2));
          await r.flush();
          return await r.close(); // 说好的没给够，连接会被掐断
        }
        r.add(Uint8List.sublistView(data, a, b + 1));
        await r.close();
      } catch (_) {
        // 断开了
      }
    });
  }

  Future<void> stop() => _s.close(force: true);
}

/// 假播放器：记下每次装了什么、从哪开始；可以装作放到一半坏了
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

typedef _Got = ({int code, HttpHeaders h, Uint8List body, int length});

Future<_Got> _get(Uri u, {String range = '', String method = 'GET'}) async {
  final c = HttpClient();
  try {
    final q = await c.openUrl(method, u);
    if (range.isNotEmpty) q.headers.set('range', range);
    final r = await q.close();
    final b = BytesBuilder();
    await r.forEach(b.add);
    return (
      code: r.statusCode,
      h: r.headers,
      body: b.takeBytes(),
      length: r.contentLength,
    );
  } finally {
    c.close(force: true);
  }
}

void main() {
  final bind = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late String root; // 假的 …/Containers/Data/Application/<编号>
  final calls = <MethodCall>[];
  Object? saveErr;

  void paths(String id) {
    root = '${tmp.path}${_box(id)}';
    final m = bind.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (c) async {
        final p = switch (c.method) {
          'getApplicationDocumentsDirectory' => '$root/Documents',
          'getTemporaryDirectory' => '$root/Library/Caches',
          _ => '$root/Library/Application Support',
        };
        Directory(p).createSync(recursive: true);
        return p;
      },
    );
  }

  setUp(() async {
    HttpOverrides.global = null; // 中转要真的连本机
    tmp = Directory.systemTemp.createTempSync('v23_');
    Plat.ios = true;
    calls.clear();
    saveErr = '';
    paths(_new);
    bind.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('bili_helper/files'),
      (c) async {
        calls.add(c);
        return switch (c.method) {
          'saveToPhotos' => saveErr,
          'clipHint' => true,
          'clipCount' => 7,
          'codecs' => {'avc': true, 'hevc': true, 'av1': false},
          _ => null,
        };
      },
    );
    Native.resetForTest();
    CrashLog.resetForTest();
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
  });

  tearDown(() async {
    Plat.ios = false;
    IosHome.docs = '';
    IosHome.moved = false;
    IosLife.I.reset();
    await LoopMedia.I.stop();
    tmp.deleteSync(recursive: true);
  });

  group('放哪', () {
    test('都在喵载自己的「文稿」里，按类型分文件夹', () async {
      final d = '$root/Documents/${Batch.album}';
      expect(await Batch.destDir(JobKind.video), '$d/视频');
      expect(await Batch.destDir(JobKind.mp3), '$d/音乐');
      expect(await Batch.destDir(JobKind.cover), '$d/封面');
      expect(await Batch.destDir(JobKind.face), '$d/头像');
      expect(await Batch.destDir(JobKind.subtitle), '$d/字幕');
      expect(await Batch.destDir(JobKind.danmaku), '$d/弹幕');
      expect(await Batch.destDir(JobKind.dynImg), '$d/动态图片');
    });

    test('从安卓备份来的下载目录不认，也改不了', () async {
      SharedPreferences.setMockInitialValues({
        'dlDir': '/storage/emulated/0/Download/喵',
      });
      await Store.I.init();
      expect(Store.canPickDlDir, isFalse);
      expect(Store.I.dlDir, '');
      Store.I.dlDir = '/别处';
      Plat.ios = false;
      expect(Store.I.dlDir, '/storage/emulated/0/Download/喵');
    });

    test('给人看的是「文件」App 里的位置', () async {
      final d = await Batch.destDir(JobKind.video);
      expect(
        await Batch.prettyDir(d),
        '${IosHome.place}/${Batch.album}/视频',
      );
      // 不知道根目录在哪时，照样认得出来
      expect(
        prettyPath('${_box(_old)}/Documents/${Batch.album}/视频/a.mp4'),
        '${IosHome.place}/${Batch.album}/视频/a.mp4',
      );
      expect(dlDesc(JobKind.video), contains(IosHome.place));
      expect(dlDesc(JobKind.video), isNot(contains('Movies')));
    });

    test('文件夹写得进，不问任何存储权限', () async {
      final asked = <String>[];
      bind.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (c) async {
          asked.add(c.method);
          return null;
        },
      );
      expect(await Batch.ensureWritable('$root/Documents/视频'), isTrue);
      // 有个同名的文件挡着：写不进就是写不进
      File('$root/Documents/挡').writeAsStringSync('x');
      expect(await Batch.ensureWritable('$root/Documents/挡/里面'), isFalse);
      expect(asked, isEmpty);
    });

    test('名字太长：截标题，不截清晰度和第几 P', () {
      final long = '很长的标题' * 16; // 80 个字 = 240 字节
      final s = fitStem(long, ' [1080P] P12 第十二讲');
      expect(utf8.encode(s).length, lessThanOrEqualTo(220));
      expect(s, endsWith(' [1080P] P12 第十二讲'));
      expect(s, startsWith('很长的标题'));
      expect(fitStem('短的', ' P1'), '短的 P1');
      expect(cutBytes('a😀b', 4), 'a'); // 表情占 4 个字节，放不下就不要半个
      expect(utf8.encode(fitStem(long, long)).length, lessThanOrEqualTo(220));
    });
  });

  group('App 换了文件夹', () {
    test('只换那串编号，别的一个字不动', () {
      final s = '{"p":"${_box(_old)}/Documents/a.mp4","u":"file://${_box(_old)}/x"}';
      final n = IosHome.swap(s, _new);
      expect(n, contains('${_box(_new)}/Documents/a.mp4'));
      expect(n, isNot(contains(_old)));
      expect(n.length, s.length);
      expect(IosHome.swap(n, _new), n);
      expect(IosHome.swap('/storage/emulated/0/$_old', _new), contains(_old));
      expect(IosHome.idOf('/private${_box(_new)}/Library'), _new);
      expect(IosHome.idOf('/home/me'), isNull);
    });

    Future<void> launch(String id) async {
      paths(id);
      await IosHome.fix();
    }

    test('设置、旁边的文件都跟着改；留着的原件不改', () async {
      SharedPreferences.setMockInitialValues({
        'fontPath': '${_box(_old)}/Library/Application Support/fonts/a.ttf',
        'dlHist': [
          jsonEncode({
            'id': '1',
            'title': '标题',
            'paths': ['${_box(_old)}/Documents/喵/a.mp4'],
          }),
        ],
        'playlists': '[{"cover":"/private${_box(_old)}/Library/c.jpg"}]',
        'kept.playlists.5': '[{"cover":"${_box(_old)}/坏',
        'dlQn': 80,
        'devMode': true,
      });
      paths(_new);
      final sup = Directory('$root/Library/Application Support')
        ..createSync(recursive: true);
      final good = File('${sup.path}/settings_good.json')
        ..writeAsStringSync('{"fontPath":"${_box(_old)}/喵.ttf"}');
      final pic = File('${sup.path}/covers/a.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(_box(_old));
      await launch(_new);
      final p = await SharedPreferences.getInstance();
      expect(
        p.getString('fontPath'),
        '${_box(_new)}/Library/Application Support/fonts/a.ttf',
      );
      expect(p.getStringList('dlHist')!.single, contains(_new));
      expect(p.getString('playlists'), contains('/private${_box(_new)}/'));
      expect(p.getString('kept.playlists.5'), contains(_old));
      expect(p.getInt('dlQn'), 80);
      expect(good.readAsStringSync(), '{"fontPath":"${_box(_new)}/喵.ttf"}');
      expect(pic.readAsStringSync(), contains(_old), reason: '图片文件夹不翻');
      expect(IosHome.trouble, '');
      await Store.I.init();
      expect(Store.I.dlHistory.single.paths.single, startsWith(_box(_new)));
      expect(
        sup.listSync().where((e) => e.path.endsWith('.move')),
        isEmpty,
      );
    });

    test('给歌导入的歌词，换了编号也认得', () async {
      AudioEntry song(String id) => AudioEntry(
        id: '${_box(id)}/Documents/a.m4a',
        title: '歌',
        path: '${_box(id)}/Documents/a.m4a',
      );
      await Lyrics.import(song(_old), utf8.encode('[00:01.00]一句'), 'a.lrc');
      expect(Lyrics.imported(song(_new)), isTrue);
    });

    test('没变就不翻；又换了一次还能改过来', () async {
      await launch(_new);
      expect(IosHome.moved, isFalse, reason: '头一次打开');
      final p = await SharedPreferences.getInstance();
      await p.setString('fontPath', '${_box(_old)}/a.ttf');
      await launch(_new);
      expect(p.getString('fontPath'), contains(_old), reason: '编号没变，不用翻');
      // 换成第三个编号：文件原样搬过去，记号也在
      const third = '33333333-AAAA-4BBB-8CCC-000000000003';
      final from = Directory(root);
      final to = Directory('${tmp.path}${_box(third)}');
      await from.rename(to.path);
      await p.setString('fontPath', '${_box(_new)}/a.ttf');
      await launch(third);
      expect(IosHome.moved, isTrue);
      expect(p.getString('fontPath'), '${_box(third)}/a.ttf');
    });

    test('有的没改成：不记「换好了」，下次接着改', () async {
      paths(_new);
      final sup = Directory('$root/Library/Application Support')
        ..createSync(recursive: true);
      final f = File('${sup.path}/a.json')..writeAsStringSync(_box(_old));
      // 临时文件的名字被一个文件夹占着：写不成
      Directory('${f.path}.move').createSync();
      await launch(_new);
      expect(IosHome.trouble, isNotEmpty);
      expect(f.readAsStringSync(), _box(_old), reason: '原来的没坏');
      expect(File('${sup.path}/${IosHome.markName}').existsSync(), isFalse);
      Directory('${f.path}.move').deleteSync();
      await launch(_new);
      expect(IosHome.trouble, '');
      expect(f.readAsStringSync(), _box(_new));
    });
  });

  group('HEVC 标成 hvc1', () {
    test('合并、剪一段、合缓存的参数', () {
      final on = muxArgs(
        const MuxPlan(
          video: 'v',
          out: 'o.mp4',
          audios: [MuxAudio('a')],
          cover: 'c.jpg',
          hvc1: true,
        ),
      );
      final i = on.indexOf('-tag:v:0'); // 封面图那条不能一起标
      expect(on[i + 1], 'hvc1');
      expect(i, greaterThan(on.indexOf('copy')));
      const off = MuxPlan(video: 'v', out: 'o.mp4');
      expect(muxArgs(off), isNot(contains('hvc1')));
      expect(
        muxArgs(
          const MuxPlan(video: 'v', out: 'o', meta: 'm', hvc1: true).plain(),
        ),
        contains('hvc1'),
        reason: '退一步再合时也要标',
      );
      List<String> clip(bool h) => clipArgs(
        video: 'v',
        vStart: 0,
        from: 1,
        to: 2,
        out: 'o.mp4',
        hvc1: h,
      );
      expect(clip(true), containsAllInOrder(['copy', '-tag:v:0', 'hvc1']));
      expect(clip(false), isNot(contains('hvc1')));
      expect(
        cacheMuxArgs(video: 'v', out: 'o', hvc1: true),
        containsAllInOrder(['copy', '-tag:v:0', 'hvc1']),
      );
      expect(cacheMuxArgs(video: 'v', out: 'o'), isNot(contains('hvc1')));
    });

    test('从文件里认编码；旧文件只改 4 个字母', () async {
      final f = File('${tmp.path}/a.mp4')..writeAsBytesSync(_mp4('hev1'));
      final was = f.readAsBytesSync();
      expect((await mp4VideoTag(f.path))?.tag, 'hev1');
      expect(await isHevcMp4(f.path), isTrue);
      expect(await fixHevcTag(f.path), isTrue);
      expect((await mp4VideoTag(f.path))?.tag, 'hvc1');
      final now = f.readAsBytesSync();
      expect(now.length, was.length);
      expect(
        [for (var i = 0; i < now.length; i++) if (now[i] != was[i]) i].length,
        2, // hev1 → hvc1，只差中间两个字母
      );
      expect(await fixHevcTag(f.path), isFalse, reason: '改过了就不再动');

      final avc = File('${tmp.path}/b.mp4')..writeAsBytesSync(_mp4('avc1'));
      expect(await isHevcMp4(avc.path), isFalse);
      expect(await fixHevcTag(avc.path), isFalse);
      final no = File('${tmp.path}/c.mp4')..writeAsStringSync('不是视频');
      expect(await mp4VideoTag(no.path), isNull);
      expect(await mp4VideoTag('${tmp.path}/没有.mp4'), isNull);
    });
  });

  group('放得了放不了', () {
    test('认扩展名', () {
      for (final e in ['mp4', 'mov', 'm4v']) {
        expect(IosPlayable.videoExtOk('a.$e'), isTrue, reason: e);
      }
      for (final e in ['mkv', 'flv', 'webm']) {
        expect(IosPlayable.videoExtOk('a.$e'), isFalse, reason: e);
      }
      for (final e in ['mp3', 'm4a', 'flac', 'wav', 'aac']) {
        expect(IosPlayable.audioExtOk('a.$e'), isTrue, reason: e);
      }
      for (final e in ['m4s', 'ogg', 'opus']) {
        expect(IosPlayable.audioExtOk('a.$e'), isFalse, reason: e);
      }
    });

    test('能放的原样返回，HEVC 顺手改好；AV1 说清楚', () async {
      final f = File('${tmp.path}/a.mp4')..writeAsBytesSync(_mp4('hev1'));
      expect(await IosPlayable.video(f.path), f.path);
      expect((await mp4VideoTag(f.path))?.tag, 'hvc1');
      expect(await IosPlayable.audio('/x/a.mp3'), '/x/a.mp3');
      final av1 = File('${tmp.path}/b.mp4')..writeAsBytesSync(_mp4('av01'));
      await expectLater(
        IosPlayable.video(av1.path),
        throwsA(predicate((e) => '$e'.contains('AV1') && '$e'.contains('H.264'))),
      );
    });

    test('换格式的参数', () {
      expect(
        IosPlayable.videoArgs('a.mkv', 'o'),
        containsAllInOrder(['-c:v', 'copy', '-c:a', 'copy', '-f', 'mp4', 'o']),
      );
      expect(
        IosPlayable.audioArgs('a.ogg', 'o', aac: true),
        containsAllInOrder(['-vn', '-c:a', 'aac', '-f', 'ipod', 'o']),
      );
    });
  });

  group('在线播放的中转', () {
    final data = Uint8List.fromList(
      List.generate(300000, (i) => (i * 31 + (i >> 8)) & 0xff),
    );
    const hdr = {'Referer': 'https://www.bilibili.com/', 'User-Agent': 'UA'};
    late _Cdn a, b;
    setUp(() async {
      a = _Cdn(data);
      b = _Cdn(data);
      await a.start();
      await b.start();
    });
    tearDown(() async {
      await a.stop();
      await b.stop();
    });

    test('播放器要哪段给哪段，类型换成它认识的', () async {
      final u = await LoopMedia.I.add([a.url], headers: hdr);
      expect(u.host, '127.0.0.1');
      expect(u.path, endsWith('.m4a'));
      final probe = await _get(u, range: 'bytes=0-1');
      expect(probe.code, 206);
      expect(probe.body, data.sublist(0, 2));
      expect(probe.h.value('content-type'), 'audio/mp4');
      expect(probe.h.value('content-range'), 'bytes 0-1/${data.length}');
      expect(probe.h.value('accept-ranges'), 'bytes');
      final mid = await _get(u, range: 'bytes=1000-');
      expect(mid.body, data.sublist(1000));
      final all = await _get(u);
      expect(all.code, 200);
      expect(all.body, data);
      final head = await _get(u, method: 'HEAD');
      expect(head.length, data.length);
      expect(head.body, isEmpty);
      final over = await _get(u, range: 'bytes=${data.length + 5}-');
      expect(over.code, 416);
    });

    test('视频是 video/mp4', () async {
      final u = await LoopMedia.I.add([a.url], headers: hdr, ext: 'mp4');
      expect(u.path, endsWith('.mp4'));
      expect(
        (await _get(u, range: 'bytes=0-1')).h.value('content-type'),
        'video/mp4',
      );
    });

    test('没登记过的、钥匙不对的、不是取东西的，都不给', () async {
      final u = await LoopMedia.I.add([a.url], headers: hdr);
      expect((await _get(u.replace(path: '/'))).code, 404);
      expect((await _get(u.replace(path: '/${'0' * 32}/x.m4a'))).code, 404);
      expect((await _get(u.replace(path: '/http/x.m4a'))).code, 404);
      expect((await _get(u, method: 'POST')).code, 405);
      expect(a.hits, 0);
    });

    test('一条线路不行换下一条', () async {
      a.dead = true;
      final u = await LoopMedia.I.add([a.url, b.url], headers: hdr);
      expect((await _get(u, range: 'bytes=5-9')).body, data.sublist(5, 10));
      final n = a.hits;
      await _get(u, range: 'bytes=5-9');
      expect(a.hits, n, reason: '记住能用的那条');
    });

    test('发到一半断了：从断的地方接着要，内容不差一个字节', () async {
      a.cut = 2;
      b.cut = 1;
      final u = await LoopMedia.I.add([a.url, b.url], headers: hdr);
      final r = await _get(u, range: 'bytes=0-');
      expect(r.body.length, data.length);
      expect(r.body, data);
      expect([...a.ranges, ...b.ranges].length, greaterThan(2));
    });

    test('地址过期了：重新拿一遍接着放；怎么都不行就说 502', () async {
      a.dead = true;
      var asked = 0;
      final u = await LoopMedia.I.add(
        [a.url],
        headers: hdr,
        again: () async {
          asked++;
          return [b.url];
        },
      );
      expect((await _get(u, range: 'bytes=0-3')).body, data.sublist(0, 4));
      expect(asked, 1);
      b.dead = true;
      expect((await _get(u, range: 'bytes=0-3')).code, 502);
    });

    test('同时来的几个碰上地址过期：一起等新的，只问一次', () async {
      a.dead = true;
      var asked = 0;
      final u = await LoopMedia.I.add(
        [a.url, a.url],
        headers: hdr,
        again: () async {
          asked++;
          await Future<void>.delayed(const Duration(milliseconds: 300));
          return [b.url];
        },
      );
      final l = await Future.wait([
        for (var i = 0; i < 6; i++)
          Future<void>.delayed(
            Duration(milliseconds: i * 30),
          ).then((_) => _get(u, range: 'bytes=$i-9')),
      ]);
      expect([for (final x in l) x.code], everyElement(206));
      expect(asked, 1);
    });

    test('播放器跳着听、挂断了：不把整个文件白白下完', () async {
      var sent = 0, open = 0;
      const total = 300 * 1048576;
      final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      s.listen((q) async {
        open++;
        final r = q.response
          ..statusCode = 206
          ..contentLength = total;
        r.headers.set('content-range', 'bytes 0-${total - 1}/$total');
        try {
          for (var n = 0; n < total; n += 65536) {
            r.add(Uint8List(65536));
            await r.flush();
            if (r.connectionInfo == null) break;
            sent += 65536;
          }
          await r.close();
        } catch (_) {
          // 中转先挂了
        }
        open--;
      });
      final u = await LoopMedia.I.add(['http://127.0.0.1:${s.port}/a.m4s']);
      final sock = await Socket.connect('127.0.0.1', u.port);
      sock.write('GET ${u.path} HTTP/1.1\r\nHost: x\r\nRange: bytes=0-\r\n\r\n');
      await sock.first;
      sock.destroy();
      for (var i = 0; i < 100 && open > 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(open, 0);
      expect(sent, lessThan(total ~/ 2));
      await s.close(force: true);
    });

    test('断了重连拿到的大小不一样：不接上去', () async {
      final c = _Cdn(Uint8List(data.length * 2));
      await c.start();
      a.cut = 1;
      final u = await LoopMedia.I.add([a.url, c.url], headers: hdr);
      final r = await _get(u, range: 'bytes=0-');
      expect(r.body, data);
      await c.stop();
    });

    test('口子被系统收走了：用原来的端口重开，以前的地址还能用', () async {
      final u = await LoopMedia.I.add([a.url], headers: hdr);
      final port = LoopMedia.I.port;
      await LoopMedia.I.loseForTest();
      await expectLater(_get(u), throwsA(isA<SocketException>()));
      await LoopMedia.I.wake();
      expect(LoopMedia.I.port, port);
      expect((await _get(u, range: 'bytes=0-3')).body, data.sublist(0, 4));
    });

    test('从文件开头的索引算总长', () async {
      final head = [
        ..._b('ftyp', ascii.encode('iso5')),
        ..._b('moov', List.filled(50, 0)),
        ..._sidx([60000, 60000, 12500]),
      ];
      expect(sidxSeconds(Uint8List.fromList(head)), 132.5);
      expect(sidxSeconds(_mp4('avc1')), isNull);
      final c = _Cdn(Uint8List.fromList([...head, ...data]));
      await c.start();
      final u = await LoopMedia.I.add([c.url], headers: hdr);
      expect(await LoopMedia.I.secondsOf(u), 132.5);
      await c.stop();
    });

    test('FFmpeg 读的 https 换成本机地址，别的参数不动', () async {
      final l = await LoopMedia.I.localize([
        '-i',
        'https://x.bilivideo.com/a.mp4?k=1',
        '-metadata',
        'comment=https://www.bilibili.com/video/BV1',
        '/tmp/o.jpg',
      ]);
      expect(l[1], startsWith('http://127.0.0.1:'));
      expect(l[3], 'comment=https://www.bilibili.com/video/BV1');
      expect(l.last, '/tmp/o.jpg');
    });
  });

  group('放歌', () {
    test('放到一半换成本地文件：从现在的地方接；这期间按了暂停就不再放起来', () async {
      final fake = _Platform();
      JustAudioPlatform.instance = fake;
      bind.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.ryanheise.audio_session'),
        (c) async => c.method == 'getConfiguration' ? null : true,
      );
      final f = File('${tmp.path}/a.mp3')..writeAsStringSync('x');
      // 换好的那份先放着，省得真的去跑 FFmpeg
      final st = f.statSync();
      final key = sha1
          .convert(
            utf8.encode(
              '${f.path}|${st.size}|${st.modified.millisecondsSinceEpoch}',
            ),
          )
          .toString()
          .substring(0, 24);
      final ok = File('$root/Library/Caches/playable/$key.m4a')
        ..createSync(recursive: true)
        ..writeAsStringSync('y');
      final hub = AudioHub.I;
      Future<void> settle() =>
          Future<void>.delayed(const Duration(milliseconds: 300));
      final e = AudioEntry(id: f.path, title: '歌', artist: 'UP', path: f.path);

      await hub.play([e]);
      await settle();
      final p = fake.p!;
      expect(fake.loads, hasLength(1));
      p.at(0, pos: const Duration(seconds: 70));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      p.at(0, pos: const Duration(seconds: 70), error: -11800);
      await Future<void>.delayed(Duration.zero);
      unawaited(hub.player.pause()); // 刚开始换就按了暂停
      await settle();
      expect(fake.loads, hasLength(2));
      expect(fake.loads.last.initialPosition, const Duration(seconds: 70));
      final src =
          (fake.loads.last.audioSourceMessage as ConcatenatingAudioSourceMessage)
              .children
              .single;
      expect('${src.toMap()}', contains(ok.path));
      expect(hub.player.playing, isFalse);

      // 没按暂停：换完自己接着放
      fake.loads.clear();
      await hub.play([e]);
      await settle();
      fake.plays = 0;
      fake.p!.at(0, pos: const Duration(seconds: 50), error: -11800);
      await settle();
      expect(fake.loads, hasLength(2));
      expect(fake.loads.last.initialPosition!.inSeconds, 50);
      expect(hub.player.playing, isTrue);
      expect(fake.plays, 1);
      await hub.stop();
    });
  });

  group('选项和别的', () {
    test('只做 MP4；没选过音频格式时用 M4A', () async {
      SharedPreferences.setMockInitialValues({'dlContainer': 'mkv'});
      await Store.I.init();
      expect(Store.canMkv, isFalse);
      expect(Store.I.dlContainer, 'mp4');
      expect(Store.I.audioFmt, 'm4a');
      Store.I.audioFmt = 'mp3';
      expect(Store.I.audioFmt, 'mp3');
      Plat.ios = false;
      expect(Store.I.dlContainer, 'mkv');
      SharedPreferences.setMockInitialValues({});
      await Store.I.init();
      expect(Store.I.audioFmt, 'mp3', reason: '安卓照旧');
    });

    test('替账号批量互动的不收', () {
      expect(Batch.allowed(JobKind.like), isFalse);
      expect(Batch.allowed(JobKind.coin), isFalse);
      expect(Batch.allowed(JobKind.comment), isFalse);
      expect(Batch.allowed(JobKind.video), isTrue);
    });

    test('别处来的备份：下载目录、自动点赞投币不要', () {
      final text = jsonEncode({
        'app': 'bili-helper',
        'kind': 'settings',
        'items': [
          {'k': 'dlDir', 't': 's', 'v': '/storage/emulated/0/喵'},
          {'k': 'autoLike', 't': 'b', 'v': true},
          {'k': 'dlQn', 't': 'i', 'v': 64},
        ],
      });
      expect(parseBackup(text), {'dlQn': 64});
      Plat.ios = false;
      expect(parseBackup(text).keys, contains('dlDir'));
    });

    test('系统没有的东西不去问', () async {
      expect(await Native.pipSupported(), isFalse);
      expect(await Native.pipEnter(16, 9), isFalse);
      await Native.pipArm(true);
      await Native.multicastLock(true);
      await Native.scan(['/a']);
      await Native.secureScreen(true);
      await Native.svcUpdate('a', 'b', 1);
      expect(await Native.batteryIgnored(), isTrue);
      expect(await Native.requestBattery(), isNull);
      expect(await Native.volumeStep(true), isNull);
      expect(await Native.wallpaperColor(), isNull);
      expect(await Native.exits(0), isEmpty);
      expect(calls, isEmpty);
      expect(await Native.clipHint(), isTrue);
      expect(await Native.clipCount(), 7);
    });

    test('存到相册：成了是 null，不成给原因；别的系统上不出现', () async {
      expect(await Native.saveToPhotos('/a.mp4', video: true), isNull);
      expect(calls.single.arguments, {'path': '/a.mp4', 'video': true});
      saveErr = '没给相册权限';
      expect(await Native.saveToPhotos('/a.jpg'), '没给相册权限');
      expect(canSaveToPhotos('/a.mp4'), isTrue);
      expect(canSaveToPhotos('/a.heic'), isTrue);
      expect(canSaveToPhotos('/a.mp3'), isFalse);
      Plat.ios = false;
      expect(canSaveToPhotos('/a.mp4'), isFalse);
    });

    test('锁屏按钮：一串歌给上一首下一首，单首给快退快进', () {
      List<MediaAction> of({required bool many}) => [
        for (final c in iosControls(playing: true, many: many)) c.action,
      ];
      expect(of(many: true), [
        MediaAction.skipToPrevious,
        MediaAction.pause,
        MediaAction.skipToNext,
        MediaAction.stop,
      ]);
      expect(of(many: false), [
        MediaAction.rewind,
        MediaAction.pause,
        MediaAction.fastForward,
        MediaAction.stop,
      ]);
    });

    test('切出去、刚回来时断网不算失败', () async {
      final l = IosLife.I;
      expect(l.shaky, isFalse);
      l.changed(AppLifecycleState.paused);
      expect(l.away, isTrue);
      expect(l.shaky, isTrue);
      l.changed(AppLifecycleState.resumed);
      expect(l.away, isFalse);
      expect(l.shaky, isTrue);
      expect(calls.where((c) => c.method == 'notifyResult'), isEmpty);
      expect(Keep.names.keys, contains(IosLife.hintKey));
    });

    test('切回来：马上接着下断掉的，被限流等着的不提前去问', () async {
      final v = VideoItem(
        aid: 1,
        bvid: 'BV1t',
        title: '视频',
        upMid: 9,
        pubTs: 0,
        upName: 'UP',
      );
      Job j(Duration d) => Job(v, JobKind.mp3)
        ..state = JobState.waiting
        ..retryAt = DateTime.now().add(d);
      final near = j(const Duration(seconds: 8));
      final far = j(const Duration(minutes: 3));
      Batch.I.jobs
        ..clear()
        ..addAll([near, far]);
      Batch.I.iosBack();
      expect(near.backingOff, isFalse);
      expect(far.backingOff, isTrue);
      Batch.I.cancelAll();
      Batch.I.jobs.clear();
    });

    test('FFmpeg 看门狗：到点没动静还是会停', () async {
      final done = Completer<void>();
      StallWatch(const Duration(milliseconds: 30), done.complete);
      await done.future.timeout(const Duration(seconds: 2));
    });

    test('正用着就没了：iPhone 也记；刚更新过的不算', () async {
      final sup = Directory('$root/Library/Application Support')
        ..createSync(recursive: true);
      final f = File('${sup.path}/running.json');
      f.writeAsStringSync('{"front":true,"at":1,"boot":0}');
      IosHome.moved = true;
      expect(await CrashWatch.collect(), 0);
      CrashWatch.mark(false);
      f.writeAsStringSync('{"front":true,"at":1,"boot":0}');
      IosHome.moved = false;
      expect(await CrashWatch.collect(), 1);
      CrashWatch.mark(false);
    });
  });
}
