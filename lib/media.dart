// v1.2.0：App 内播放
//  - 视频：video_player（安卓上是 ExoPlayer，比 media_kit 小得多，老手机友好）
//  - 音频：just_audio + just_audio_background，切到后台、锁屏也接着放，通知栏能控制
//  - v1.4 电脑版：video_player_win / just_audio_windows（都用 Windows 自带的 Media Foundation 解码）
import 'dart:async';
import 'dart:io';

import 'package:just_audio/just_audio.dart';
import 'third_party/just_audio_bg.dart';

import 'api.dart';
import 'audio_cache.dart';
import 'plat.dart';
import 'sleep_timer.dart';
import 'store.dart';

const _videoExt = {'mp4', 'mkv', 'flv', 'webm', 'mov', '3gp', 'm4v'};
const _audioExt = {'mp3', 'm4a', 'aac', 'flac', 'ogg', 'opus', 'wav', 'm4s'};

String extOf(String path) {
  final name = path.split(RegExp(r'[/\\]')).last;
  final i = name.lastIndexOf('.');
  return i < 0 ? '' : name.substring(i + 1).toLowerCase();
}

bool isVideoPath(String p) => _videoExt.contains(extOf(p));
bool isAudioPath(String p) => _audioExt.contains(extOf(p));

/// 一首要放的东西
class AudioEntry {
  final String id;
  final String title;
  final String artist;
  final String cover;
  final String path; // 本地文件；空 = 在线
  final String bvid; // 在线时用
  final int cid;
  const AudioEntry({
    required this.id,
    required this.title,
    this.artist = '',
    this.cover = '',
    this.path = '',
    this.bvid = '',
    this.cid = 0,
  });

  factory AudioEntry.file(
    String path, {
    String title = '',
    String artist = '',
    String cover = '',
  }) => AudioEntry(
    id: path,
    title: title.isEmpty ? path.split(RegExp(r'[/\\]')).last : title,
    artist: artist,
    cover: cover,
    path: path,
  );
}

/// 全局只有一个音频播放器
class AudioHub {
  AudioHub._();
  static final AudioHub I = AudioHub._();

  static bool _bgReady = false;

  /// main() 里调一次。失败（比如原生部分没接好）也不影响 App 其它功能，只是不能后台放
  static Future<void> initBackground() async {
    // 电脑版窗口开着就能放，不用后台服务；Windows 也没有 audio_service 的实现
    if (Plat.desktop) return;
    try {
      await JustAudioBackground.init(
        androidNotificationChannelId: 'com.xiuzhu.bili_helper.audio',
        androidNotificationChannelName: '听音频',
        androidNotificationOngoing: true,
        fastForwardInterval: const Duration(seconds: 15),
        rewindInterval: const Duration(seconds: 15),
      );
      _bgReady = true;
    } catch (e) {
      await Store.I.addLog('后台播放初始化失败：$e');
    }
  }

  static bool get backgroundReady => _bgReady;

  AudioPlayer? _p;
  AudioPlayer get player => _p ??= _make();

  /// v1.3.0：播放器建好时接上定时关闭（到点暂停；「播完这一个」时自动切到下一首就停）
  AudioPlayer _make() {
    // v1.4：安卓上让 ExoPlayer 自己带请求头。默认走 127.0.0.1 的本机代理，
    // 安卓 9+ 没开明文流量会被拦，报「(0) Source error」。电脑版没这个限制，照旧
    final p = AudioPlayer(useProxyForRequestHeaders: Plat.desktop);
    SleepTimer.I.register('audio', () async => p.pause());
    p.positionDiscontinuityStream.listen((e) async {
      if (e.reason == PositionDiscontinuityReason.autoAdvance &&
          SleepTimer.I.mode == SleepMode.endOfItem) {
        await p.pause();
        await p.seek(Duration.zero);
        await SleepTimer.I.itemEnded();
      }
    });
    p.processingStateStream.listen((s) {
      if (s == ProcessingState.completed) SleepTimer.I.itemEnded();
    });
    // v1.4-D：听歌记录。一首放过一半或 60 秒算听了一次；单曲循环每圈各算一次
    p.positionDiscontinuityStream.listen((e) {
      if (e.reason == PositionDiscontinuityReason.autoAdvance) _gen++;
    });
    p.currentIndexStream.listen((_) => _gen++);
    p.positionStream.listen((pos) {
      final e = current;
      if (e == null || onPlayed == null) return;
      final key = '$_gen:${p.currentIndex}';
      if (key == _counted) return;
      final dur = p.duration;
      final half = dur == null || dur == Duration.zero ? null : dur ~/ 2;
      if (pos >= const Duration(seconds: 60) || (half != null && pos >= half)) {
        _counted = key;
        try {
          onPlayed!(e);
        } catch (_) {}
      }
    });
    return p;
  }

  /// 听完一首时调（main() 里接到听歌区的记录上）
  static void Function(AudioEntry e)? onPlayed;
  int _gen = 0;
  String _counted = '';

  List<AudioEntry> queue = const [];

  AudioEntry? get current {
    final i = _p?.currentIndex;
    return i == null || i < 0 || i >= queue.length ? null : queue[i];
  }

  bool get active => _p != null && queue.isNotEmpty;

  /// 放一串（本地连播 / 在线单个）。在线的先换成真实地址，带上 B站 要的请求头
  Future<void> play(List<AudioEntry> items, {int start = 0}) async {
    if (items.isEmpty) return;
    _fill.clear();
    _gen++;
    // v1.4-D：在线的先一起拿地址（4 个一组），歌单里在线歌多时不用一首首等
    final pre = <int, List<String>>{};
    final need = [
      for (var i = 0; i < items.length; i++)
        if (items[i].path.isEmpty) i,
    ];
    for (var k = 0; k < need.length; k += 4) {
      await Future.wait([
        for (final i in need.skip(k).take(4))
          () async {
            final e = items[i];
            if (await AudioCache.hit(e.bvid, e.cid) != null) return;
            try {
              pre[i] = sortCdn(await BiliApi.I.audioUrls(e.bvid, e.cid));
            } catch (_) {}
          }(),
      ]);
    }
    final sources = <AudioSource>[];
    // v1.4-D：一串里有几首放不了（在线的没音轨、本地文件被删了）就跳过，不让整串都放不了
    final kept = <AudioEntry>[];
    var at = 0, skipped = 0;
    for (var i = 0; i < items.length; i++) {
      final e = items[i];
      if (i == start) at = kept.length;
      final tag = MediaItem(
        id: e.id,
        title: e.title,
        artist: e.artist.isEmpty ? null : e.artist,
        album: '喵载',
        artUri: e.cover.startsWith('http')
            ? Uri.tryParse(httpsUrl(e.cover))
            : null,
      );
      try {
        final cached = e.path.isEmpty
            ? await AudioCache.hit(e.bvid, e.cid)
            : null;
        if (e.path.isNotEmpty || cached != null) {
          final f = cached?.path ?? e.path;
          if (items.length > 1 && !File(f).existsSync()) {
            throw ApiError(-1, '文件不在了');
          }
          sources.add(AudioSource.file(f, tag: tag));
        } else {
          final urls =
              pre[i] ?? sortCdn(await BiliApi.I.audioUrls(e.bvid, e.cid));
          if (urls.isEmpty) throw ApiError(-1, '这个视频没有音轨');
          _alt[sources.length] = urls.skip(1).toList();
          sources.add(_online(urls.first, e.bvid, tag));
          // v1.4：边听边存，下次再听直接放本地
          _fill.add(
            () => AudioCache.fill(
              e.bvid,
              e.cid,
              urls,
              BiliApi.playHeaders(e.bvid),
            ),
          );
        }
        kept.add(e);
      } catch (err) {
        if (items.length == 1) rethrow;
        skipped++;
        await Store.I.addLog('播放列表跳过《${e.title}》：$err');
      }
    }
    if (kept.isEmpty) throw ApiError(-1, '这一串都放不了');
    lastSkipped = skipped;
    items = kept;
    queue = List.unmodifiable(items);
    at = at.clamp(0, items.length - 1);
    // v1.4：主地址放不了就换备用地址再试（B站 每条音轨一般给 1～3 个 CDN）
    for (var tries = 0; ; tries++) {
      try {
        await player.setAudioSources(sources, initialIndex: at);
        break;
      } on PlayerException {
        final alt = _alt[at];
        final e = items[at];
        if (alt == null || alt.isEmpty || tries >= 3) rethrow;
        sources[at] = _online(
          alt.removeAt(0),
          e.bvid,
          (sources[at] as UriAudioSource).tag,
        );
      }
    }
    _alt.clear();
    unawaited(player.play());
    for (final f in _fill) {
      unawaited(f());
    }
    _fill.clear();
  }

  /// 上次 play() 跳过了几首放不了的
  int lastSkipped = 0;

  final Map<int, List<String>> _alt = {};
  final List<Future<void> Function()> _fill = [];

  UriAudioSource _online(String url, String bvid, Object? tag) =>
      AudioSource.uri(
        Uri.parse(url),
        headers: BiliApi.playHeaders(bvid),
        tag: tag,
      );

  Future<void> stop() async {
    await _p?.stop();
    queue = const [];
  }
}

/// v1.4：B站 给的地址里，xxx.mcdn.bilivideo.cn 这类 PCDN（常带 :8082 端口）经常连不上，
/// 放到最后；upos / cn- 开头的正规 CDN 排前面。顺序以外不改地址
List<String> sortCdn(List<String> urls) {
  int rank(String u) {
    final h = Uri.tryParse(u)?.host ?? '';
    if (h.contains('mcdn.bilivideo') || h.contains('szbdyd.com')) return 2;
    if (h.startsWith('upos-') || h.startsWith('cn-')) return 0;
    return 1;
  }

  final l = [...urls];
  // 稳定排序：同一档保持 B站 给的顺序
  final idx = {for (var i = 0; i < l.length; i++) l[i]: i};
  l.sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0 ? r : idx[a]!.compareTo(idx[b]!);
  });
  return l;
}

String httpsUrl(String u) =>
    u.startsWith('//') ? 'https:$u' : u.replaceFirst('http://', 'https://');

/// 「12:34」样式
String clock(Duration d) {
  final s = d.inSeconds;
  String two(int x) => x.toString().padLeft(2, '0');
  if (s >= 3600) return '${s ~/ 3600}:${two(s % 3600 ~/ 60)}:${two(s % 60)}';
  return '${two(s ~/ 60)}:${two(s % 60)}';
}
