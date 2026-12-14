// v1.2.0：App 内播放
//  - 视频：video_player（安卓上是 ExoPlayer，比 media_kit 小得多，老手机友好）
//  - 音频：just_audio + just_audio_background，切到后台、锁屏也接着放，通知栏能控制
//  - v1.4 电脑版：video_player_win / just_audio_windows（都用 Windows 自带的 Media Foundation 解码）
import 'dart:async';

import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

import 'api.dart';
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
    final p = AudioPlayer();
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
    return p;
  }

  List<AudioEntry> queue = const [];

  AudioEntry? get current {
    final i = _p?.currentIndex;
    return i == null || i < 0 || i >= queue.length ? null : queue[i];
  }

  bool get active => _p != null && queue.isNotEmpty;

  /// 放一串（本地连播 / 在线单个）。在线的先换成真实地址，带上 B站 要的请求头
  Future<void> play(List<AudioEntry> items, {int start = 0}) async {
    if (items.isEmpty) return;
    final sources = <AudioSource>[];
    for (final e in items) {
      final tag = MediaItem(
        id: e.id,
        title: e.title,
        artist: e.artist.isEmpty ? null : e.artist,
        album: 'B站小助手',
        artUri: e.cover.startsWith('http')
            ? Uri.tryParse(httpsUrl(e.cover))
            : null,
      );
      if (e.path.isNotEmpty) {
        sources.add(AudioSource.file(e.path, tag: tag));
      } else {
        final urls = await BiliApi.I.audioUrls(e.bvid, e.cid);
        if (urls.isEmpty) throw ApiError(-1, '这个视频没有音轨');
        sources.add(
          AudioSource.uri(
            Uri.parse(urls.first),
            headers: BiliApi.playHeaders(e.bvid),
            tag: tag,
          ),
        );
      }
    }
    queue = List.unmodifiable(items);
    await player.setAudioSources(
      sources,
      initialIndex: start.clamp(0, items.length - 1),
    );
    unawaited(player.play());
  }

  Future<void> stop() async {
    await _p?.stop();
    queue = const [];
  }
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
