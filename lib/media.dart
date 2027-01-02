// v1.2.0：App 内播放
//  - 视频：video_player（安卓上是 ExoPlayer，比 media_kit 小得多，老手机友好）
//  - 音频：just_audio + just_audio_background，切到后台、锁屏也接着放，通知栏能控制
//  - iPhone 版：都是系统的 AVPlayer。在线的音轨走本机中转（ios_loop.dart），它不认的格式先换（ios_playable.dart）
//  - v1.4 电脑版：video_player_win / just_audio_windows（都用 Windows 自带的 Media Foundation 解码）
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'third_party/just_audio_bg.dart';

import 'api.dart';
import 'audio_cache.dart';
import 'ios_loop.dart';
import 'ios_playable.dart';
import 'local_songs.dart';
import 'oops.dart';
import 'plat.dart';
import 'sleep_timer.dart';
import 'song_meta.dart';
import 'store.dart';
import 'desk_shell.dart';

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

  /// v1.6：本地文件。没给标题 / UP / 封面时，从下载记录和文件名里找（不再直接用文件名）
  factory AudioEntry.file(
    String path, {
    String title = '',
    String artist = '',
    String cover = '',
  }) {
    if (title.isNotEmpty && artist.isNotEmpty && cover.isNotEmpty) {
      return AudioEntry(
        id: path,
        title: cleanSongTitle(title),
        artist: artist,
        cover: cover,
        path: path,
      );
    }
    final m = SongMetaFinder.of(path);
    return AudioEntry(
      id: path,
      title: cleanSongTitle(title.isEmpty ? m.title : title),
      artist: artist.isEmpty ? m.artist : artist,
      cover: cover.isEmpty ? m.cover : cover,
      path: path,
      bvid: m.bvid,
    );
  }

  AudioEntry copyWith({
    String? title,
    String? artist,
    String? cover,
    String? bvid,
  }) => AudioEntry(
    id: id,
    title: title ?? this.title,
    artist: artist ?? this.artist,
    cover: cover ?? this.cover,
    path: path,
    bvid: bvid ?? this.bvid,
    cid: cid,
  );

  /// v1.6：本地歌缺 UP / 封面、标题带「.mp3」时补齐（锁屏、通知、「正在听」都用这份）
  AudioEntry filled() {
    if (path.isEmpty) {
      final t = cleanSongTitle(title);
      return t == title ? this : copyWith(title: t);
    }
    final needMeta =
        artist.isEmpty ||
        cover.isEmpty ||
        title.isEmpty ||
        title == path.split(RegExp(r'[/\\]')).last;
    if (!needMeta) {
      final t = cleanSongTitle(title);
      return t == title ? this : copyWith(title: t);
    }
    // 扫到的本地歌标签早读好了。它们本来就没有下载记录，一首首去翻，几千首连着放会卡
    final l = LocalSongs.I.songAt(path);
    if (l != null) {
      final file = title.isEmpty || title == path.split(RegExp(r'[/\\]')).last;
      return copyWith(
        title: cleanSongTitle(file ? l.title : title),
        artist: artist.isEmpty ? l.artist : artist,
        cover: cover.isEmpty ? l.cover : cover,
      );
    }
    final m = SongMetaFinder.of(path);
    final named = title.isEmpty || title == path.split(RegExp(r'[/\\]')).last;
    return copyWith(
      title: cleanSongTitle(named ? m.title : title),
      artist: artist.isEmpty ? m.artist : artist,
      cover: cover.isEmpty ? m.cover : cover,
      bvid: bvid.isEmpty ? m.bvid : bvid,
    );
  }
}

/// v1.6：交给系统（锁屏、通知、蓝牙）的那一份。
/// 没有作者时专辑也留空：不然系统会拿专辑名「喵载」当第二行
MediaItem mediaItemOf(AudioEntry e) {
  final art = artUriOf(e.cover);
  return MediaItem(
    id: e.id,
    title: e.title,
    artist: e.artist.isEmpty ? null : e.artist,
    album: e.artist.isEmpty ? null : '喵载',
    artUri: art,
  );
}

/// 封面 → 给系统用的地址：本机图片用 file://；网上的图先用本机缓存，没缓存就给缩略图地址
Uri? artUriOf(String cover) {
  if (cover.isEmpty) return null;
  if (cover.startsWith('http') || cover.startsWith('//')) {
    final local = CoverCache.cachedSync(cover);
    if (local != null) return Uri.file(local);
    return Uri.tryParse(CoverCache.small(cover));
  }
  try {
    if (File(cover).existsSync()) return Uri.file(cover);
  } catch (_) {}
  return null;
}

/// v1.7.1：通知栏 / 锁屏的播放卡片用哪种样式。
/// 安卓 9 及以下（比如小米 6）系统的媒体通知没有进度条，喵载自己画一个带进度条的；
/// 安卓原生代码（third_party/audio_service 里的 MiaoNotification）直接读这个设置
class NotifStyle {
  NotifStyle._();
  static const key = 'notifStyle';
  static const values = ['auto', 'custom', 'system'];

  static String get value {
    final v = Store.I.str(key, 'auto');
    return values.contains(v) ? v : 'auto';
  }

  static String label(String v) => switch (v) {
    'custom' => '喵载样式（带进度条）',
    'system' => '系统样式',
    _ => '自动（安卓 9 及以下用喵载样式）',
  };

  static String sub(String v) => switch (v) {
    'custom' => '封面、歌名、UP、进度条和时间，上一首 / 快退 / 暂停 / 快进 / 下一首 / 关闭',
    'system' => '手机自带的媒体通知；安卓 10 起有能拖的进度条，安卓 9 及以下没有',
    _ => '安卓 10 起用系统的（能拖进度），安卓 9 及以下用喵载自己画的（有进度条）',
  };

  /// 改了马上让正在放的那条通知重画（跳到当前位置会让后台服务刷新一次）
  static Future<void> set(String v) async {
    await Store.I.setStr(key, values.contains(v) ? v : 'auto');
    final hub = AudioHub.I;
    if (!hub.active) return;
    try {
      await hub.player.seek(hub.player.position);
    } catch (_) {}
  }
}

/// 全局只有一个音频播放器
class AudioHub {
  AudioHub._();
  static final AudioHub I = AudioHub._();

  static bool _bgReady = false;

  /// main() 里调一次。失败（比如原生部分没接好）也不影响 App 其它功能，只是不能后台放
  static Future<void> initBackground() async {
    unawaited(CoverCache.init());
    // 电脑版窗口开着就能放，不用后台服务；Windows 也没有 audio_service 的实现
    if (Plat.desktop) return;
    try {
      await JustAudioBackground.init(
        androidNotificationChannelId: 'com.xiuzhu.bili_helper.audio',
        androidNotificationChannelName: '听音频',
        androidNotificationOngoing: true,
        fastForwardInterval: const Duration(seconds: 15),
        rewindInterval: const Duration(seconds: 15),
        // v1.6：封面缩到 512 以内再交给系统。原图（1920×1080）太大时，
        // 有的手机锁屏会直接不画封面，甚至退成普通通知
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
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
    DeskMedia.I.attach(p); // 电脑版：键盘播放键、系统的播放卡片
    if (Plat.ios) _iosWatch(p);
    SleepTimer.I.register('audio', halt);
    SleepTimer.I.registerVolume('audio', (v) => p.setVolume(v)); // v1.5：淡出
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
    // v1.4-D：听歌记录。一首放过一半或 60 秒算听了一次；单曲循环每圈各算一次。
    // 只在真的换歌（索引变了 / 自动放下一首）时换「圈」，换播放方式、换列表加载中都不重算
    p.positionDiscontinuityStream.listen((e) {
      if (e.reason == PositionDiscontinuityReason.autoAdvance) _gen++;
    });
    p.currentIndexStream.distinct().listen((_) => _gen++);
    p.positionStream.listen((pos) {
      if (_loading > 0) return;
      final e = current;
      if (e == null || onPlayed == null) return;
      final key = '$_gen:${e.id}';
      if (key == _counted) return;
      final dur = p.duration;
      final half = dur == null || dur == Duration.zero ? null : dur ~/ 2;
      if (pos >= const Duration(seconds: 60) || (half != null && pos >= half)) {
        _counted = key;
        try {
          onPlayed!(e);
        } catch (e) {
          Oops.note('听歌', '这次播放没记上', e);
        }
      }
    });
    return p;
  }

  /// 听完一首时调（main() 里接到听歌区的记录上）
  static void Function(AudioEntry e)? onPlayed;
  int _gen = 0;
  String _counted = '';

  /// v1.4-D：第几次 play()。连点两个歌单时，先点的那个加载完也不会盖掉后点的
  int _seq = 0;

  /// 正在换列表（这时 queue 和播放器里的还对不上，不记听歌次数）
  int _loading = 0;

  List<AudioEntry> queue = const [];

  /// 队列变了（换了一串）就加一，迷你播放条之类的靠它刷新
  final ValueNotifier<int> changed = ValueNotifier(0);

  AudioEntry? get current {
    final i = _p?.currentIndex;
    return i == null || i < 0 || i >= queue.length ? null : queue[i];
  }

  bool get active => _p != null && queue.isNotEmpty;

  /// 念回答时歌会先停着，念完自己接着放（aloud.dart 的 SongHush 接在这里）
  static void Function()? onHalt;

  /// 真的要停（点开视频、AI 按暂停、定时到点）：念完了也别再接着放
  Future<void> halt() async {
    onHalt?.call();
    if (_p?.playing ?? false) await _p!.pause();
  }

  /// 放一串（本地连播 / 在线单个）。在线的先换成真实地址，带上 B站 要的请求头
  Future<void> play(List<AudioEntry> items, {int start = 0}) async {
    if (items.isEmpty) return;
    items = [for (final e in items) e.filled()];
    // 封面先下到本机（下次锁屏、通知不用联网也有图）；这次来不及的先用网上的缩略图
    for (final e in items.take(60)) {
      if (e.cover.startsWith('http') &&
          CoverCache.cachedSync(e.cover) == null) {
        unawaited(CoverCache.fetch(e.cover));
      }
    }
    final my = ++_seq;
    bool stale() => my != _seq;
    final alt = <int, List<String>>{};
    final fill = <Future<void> Function()>[];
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
      if (stale()) return;
    }
    final sources = <AudioSource>[];
    // v1.4-D：一串里有几首放不了（在线的没音轨、本地文件被删了）就跳过，不让整串都放不了
    final kept = <AudioEntry>[];
    final lost = <String>[]; // 放不了的，最后合成一条日志
    var at = 0, skipped = 0;
    for (var i = 0; i < items.length; i++) {
      final e = items[i];
      // 本地歌一放就是几千首，下面要挨个看文件在不在：隔一会儿让界面喘口气
      if (i % 300 == 299) {
        await Future<void>.delayed(Duration.zero);
        if (stale()) return;
      }
      if (i == start) at = kept.length;
      final tag = mediaItemOf(e);
      try {
        final cached = e.path.isEmpty
            ? await AudioCache.hit(e.bvid, e.cid)
            : null;
        if (e.path.isNotEmpty || cached != null) {
          var f = cached?.path ?? e.path;
          if (items.length > 1 && !File(f).existsSync()) {
            throw ApiError(-1, '文件不在了');
          }
          // iPhone 不认的格式先换；后面那些等真放到、放不了再换，免得一串等很久
          if (Plat.ios && i == start) f = await IosPlayable.audio(f);
          sources.add(AudioSource.file(f, tag: tag));
        } else {
          final urls =
              pre[i] ?? sortCdn(await BiliApi.I.audioUrls(e.bvid, e.cid));
          if (urls.isEmpty) throw ApiError(-1, '这个视频没有音轨');
          if (Plat.ios) {
            // 几条线路都交给中转；中转也放不了，再试一次直接放
            alt[sources.length] = [urls.first];
            sources.add(await _iosOnline(urls, e, tag));
          } else {
            alt[sources.length] = urls.skip(1).toList();
            sources.add(_online(urls.first, e.bvid, tag));
          }
          // v1.4：边听边存，下次再听直接放本地
          fill.add(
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
        lost.add('《${e.title}》：${Oops.text(err)}');
      }
      if (stale()) return;
    }
    // 拔了 U 盘，一下就是几千首。一首记一条的话，光写日志就要卡好久
    if (lost.isNotEmpty) {
      await Store.I.addLog(
        '播放列表跳过 ${lost.length} 首：${lost.take(5).join('；')}${lost.length > 5 ? '…' : ''}',
      );
      if (stale()) return;
    }
    if (kept.isEmpty) throw ApiError(-1, '这一串都放不了');
    at = at.clamp(0, kept.length - 1);
    // v1.4：主地址放不了就换备用地址再试（B站 每条音轨一般给 1～3 个 CDN）。
    // v1.4-D：一串里开头那首所有地址都不行，就跳过它放下一首
    final whole = <String>{}; // iPhone：已经试过「整首下来再放」的
    _loading++;
    try {
      for (var tries = 0; ; tries++) {
        if (stale()) return;
        try {
          await player.setAudioSources(sources, initialIndex: at);
          break;
        } on PlayerInterruptedException {
          if (stale()) return;
          rethrow;
        } on PlayerException {
          if (stale()) return;
          final a = alt[at];
          if (a != null && a.isNotEmpty && tries < 3) {
            sources[at] = _online(
              a.removeAt(0),
              kept[at].bvid,
              (sources[at] as UriAudioSource).tag,
            );
            continue;
          }
          if (Plat.ios && whole.add(kept[at].id)) {
            final f = await _iosLocal(kept[at]);
            if (stale()) return;
            if (f != null) {
              sources[at] = AudioSource.file(
                f,
                tag: (sources[at] as UriAudioSource).tag,
              );
              continue;
            }
          }
          if (kept.length <= 1) rethrow;
          await Store.I.addLog('播放列表跳过《${kept[at].title}》：放不了');
          skipped++;
          sources.removeAt(at);
          kept.removeAt(at);
          // 后面的备用地址往前挪一格
          final moved = <int, List<String>>{
            for (final en in alt.entries)
              if (en.key < at)
                en.key: en.value
              else if (en.key > at)
                en.key - 1: en.value,
          };
          alt
            ..clear()
            ..addAll(moved);
          at = at.clamp(0, kept.length - 1);
          tries = -1;
        }
      }
      if (stale()) return;
      lastSkipped = skipped;
      queue = List.unmodifiable(kept);
      _iosSrc = sources;
      changed.value++;
      // v1.4-D：每次换一串都回到顺序播放；听歌区自己再按它的播放方式设（Music.play），
      // 不然在听歌区开了单曲循环，回头放视频的音轨也会一直循环
      try {
        await player.setShuffleModeEnabled(false);
        await player.setLoopMode(LoopMode.off);
      } catch (_) {}
    } finally {
      _loading--;
    }
    _gen++; // 新的一串从头算听歌次数
    unawaited(player.play());
    if (Plat.ios) unawaited(_iosLength());
    // 边听边存一首一首来，不和正在放的抢网速，也不会一下把缓存挤爆
    unawaited(() async {
      for (final f in fill) {
        if (stale()) return;
        try {
          await f();
        } catch (_) {}
      }
    }());
  }

  // ---------------- iPhone ----------------

  /// 正在放的这一串（换其中一首时要整串重新交给播放器）
  List<AudioSource> _iosSrc = const [];
  final _iosHealed = <String>{};

  void _iosWatch(AudioPlayer p) {
    // 停久了系统会把中转的口子收走：一点播放先看看还在不在
    p.playingStream.listen((on) {
      if (on) unawaited(LoopMedia.I.wake());
    });
    p.errorStream.listen((_) => unawaited(_iosHeal()));
    p.durationStream.listen((_) => unawaited(_iosLength()));
  }

  Future<UriAudioSource> _iosOnline(
    List<String> urls,
    AudioEntry e,
    Object? tag,
  ) async {
    try {
      final u = await LoopMedia.I.add(
        urls,
        headers: BiliApi.playHeaders(e.bvid),
        again: () async => sortCdn(await BiliApi.I.audioUrls(e.bvid, e.cid)),
      );
      return AudioSource.uri(u, tag: tag);
    } catch (_) {
      return _online(urls.first, e.bvid, tag); // 中转开不了就直接放
    }
  }

  /// 换成一定放得了的本地文件：在线的整首下来重新装，本地的换格式。不行返回 null
  Future<String?> _iosLocal(AudioEntry e) async {
    try {
      if (e.path.isNotEmpty)
        return await IosPlayable.audio(e.path, force: true);
      return await IosPlayable.fetchAudio(
        '${e.bvid}_${e.cid}',
        sortCdn(await BiliApi.I.audioUrls(e.bvid, e.cid)),
        BiliApi.playHeaders(e.bvid),
      );
    } catch (err) {
      await Store.I.addLog('《${e.title}》换成能放的格式没成功：${Oops.text(err)}');
      return null;
    }
  }

  /// 放着放着出错了（中间某一首不认、断太久）：把这一首换成本地文件，从刚才的地方接着放。一首只试一次
  Future<void> _iosHeal() async {
    final p = _p;
    if (p == null || _loading > 0) return;
    final i = p.currentIndex, e = current, my = _seq;
    if (i == null || e == null || i >= _iosSrc.length) return;
    final key = '$my:$i:${e.id}';
    if (!_iosHealed.add(key)) return;
    final pos = p.position;
    final f = await _iosLocal(e);
    if (my != _seq) return;
    if (f == null || p.currentIndex != i || _loading > 0) {
      _iosHealed.remove(key); // 没换上：下次放到它再来
      return;
    }
    // 整首下来要一会儿：这期间还在放的话从现在的地方接
    final at = p.processingState == ProcessingState.idle ? pos : p.position;
    _loading++;
    try {
      final l = [..._iosSrc]..[i] = AudioSource.file(f, tag: mediaItemOf(e));
      _iosSrc = l;
      await p.setAudioSources(l, initialIndex: i, initialPosition: at);
      // 不用再调 play：刚才在放的话换完自己接着放；中途按了暂停、定时停了就停着
    } catch (err) {
      Oops.note('听歌', '换成本地文件接着放，没成功', err);
    } finally {
      _loading--;
    }
  }

  /// 系统报的总长和文件自己写的差太多（一片一片的文件有时会算成两倍）：换成本地文件，时长才准
  Future<void> _iosLength() async {
    final p = _p;
    if (p == null || _loading > 0) return;
    final i = p.currentIndex, d = p.duration;
    if (i == null || d == null || i >= _iosSrc.length) return;
    final s = _iosSrc[i];
    if (s is! UriAudioSource || s.uri.host != '127.0.0.1') return;
    final real = await LoopMedia.I.secondsOf(s.uri);
    if (real == null || real < 5 || p.currentIndex != i) return;
    if (i >= _iosSrc.length || !identical(_iosSrc[i], s)) return; // 换了一串
    if ((d.inMilliseconds / 1000 - real).abs() > real * 0.1 + 5) {
      await _iosHeal();
    }
  }

  /// 上次 play() 跳过了几首放不了的
  int lastSkipped = 0;

  UriAudioSource _online(String url, String bvid, Object? tag) =>
      AudioSource.uri(
        Uri.parse(url),
        headers: BiliApi.playHeaders(bvid),
        tag: tag,
      );

  Future<void> stop() async {
    await _p?.stop();
    queue = const [];
    DeskMedia.I.later();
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
