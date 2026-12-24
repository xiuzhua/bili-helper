// 电脑版和 Windows 打交道的几样（原生那头在 windows_src/miao_desk.cpp）：
//  - 弹系统提醒、任务栏图标上的进度
//  - 把链接、文件拖进窗口，或者拖到桌面图标上
//  - 键盘播放键和系统的播放卡片
// 原生那头没接上（比如自己用 flutter run 跑）时都当没有这回事，别的功能照常
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';
import 'package:window_manager/window_manager.dart';

import 'ai_img.dart';
import 'kit.dart';
import 'media.dart';
import 'oops.dart';
import 'plat.dart';
import 'song_meta.dart';
import 'store.dart';
import 'ui.dart';
import 'widgets.dart';

/// 拖进来的东西分成几堆
class DropPile {
  final List<String> videos, audios, images, others;
  final String text;
  const DropPile({
    this.videos = const [],
    this.audios = const [],
    this.images = const [],
    this.others = const [],
    this.text = '',
  });

  static const _img = {'jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'};

  /// [files] 文件路径；[text] 拖进来的字。
  /// 浏览器拖出来的「网址快捷方式」（.url）和小的 .txt 也当成字来认
  static Future<DropPile> of(List<String> files, String text) async {
    final v = <String>[], a = <String>[], i = <String>[], o = <String>[];
    final words = [if (text.trim().isNotEmpty) text.trim()];
    for (final f in files) {
      final p = Plat.norm(f);
      final ext = p.contains('.') ? p.split('.').last.toLowerCase() : '';
      if (isVideoPath(p)) {
        v.add(p);
      } else if (isAudioPath(p)) {
        a.add(p);
      } else if (_img.contains(ext)) {
        i.add(p);
      } else if (ext == 'url' || ext == 'txt') {
        final s = await _read(p);
        final m = ext == 'url'
            ? RegExp(r'^URL=(\S+)', multiLine: true).firstMatch(s)?.group(1)
            : s;
        if (m != null && m.trim().isNotEmpty) words.add(m.trim());
      } else {
        o.add(p);
      }
    }
    return DropPile(
      videos: v,
      audios: a,
      images: i,
      others: o,
      text: words.join('\n'),
    );
  }

  static Future<String> _read(String p) async {
    try {
      final f = File(p);
      if (await f.length() > 256 * 1024) return '';
      return await f.readAsString();
    } catch (_) {
      return '';
    }
  }
}

class DeskShell {
  DeskShell._();

  static const channel = MethodChannel('miao/desk');

  /// 正拖着东西停在窗口上：'files' / 'text'，空 = 没有
  static final dragging = ValueNotifier<String>('');

  /// 拖进来的是字（链接、BV 号）。主页接：和手机上「分享到喵载」走同一条路
  static void Function(String text)? onText;

  /// 电脑要关机、注销了：赶紧存好。里面只能做马上做完的事
  static VoidCallback? onEnd;

  /// 安装新版、卸载前让喵载自己退出
  static VoidCallback? onQuit;

  static GlobalKey<NavigatorState>? _nav;
  static VoidCallback? _onTap;

  static void init(GlobalKey<NavigatorState> nav) {
    _nav = nav;
    channel.setMethodCallHandler(_on);
  }

  static Future<Object?> _on(MethodCall c) async {
    switch (c.method) {
      case 'dragEnter':
        dragging.value = '${c.arguments}';
      case 'dragLeave':
        dragging.value = '';
      case 'open':
        final m = c.arguments is Map ? c.arguments as Map : const {};
        final files = [
          for (final f in m['files'] is List ? m['files'] as List : const [])
            '$f',
        ];
        await open(files: files, text: '${m['text'] ?? ''}');
        // 拖到桌面图标上的：是文件就当文件，不是就当字
        final args = '${m['args'] ?? ''}'.trim();
        if (args.isNotEmpty) await openArgs(args.split('\n'));
      case 'notifyTap':
        final f = _onTap;
        _onTap = null;
        f?.call();
      case 'quit': // 安装新版、卸载前
        onQuit?.call();
      case 'endSession': // 关机、注销
        try {
          onEnd?.call();
        } finally {
          unawaited(channel.invokeMethod<bool>('saved'));
        }
      case 'mediaKey':
        DeskMedia.I.key(c.arguments is int ? c.arguments as int : -1);
    }
    return null;
  }

  /// 命令行带进来的（文件拖到图标上打开）
  static Future<void> openArgs(List<String> args) async {
    final files = <String>[], words = <String>[];
    for (final a in args) {
      if (a.startsWith('--') || a.trim().isEmpty) continue;
      (await File(a).exists() ? files : words).add(a);
    }
    await open(files: files, text: words.join('\n'));
  }

  static Future<void> open({
    List<String> files = const [],
    String text = '',
  }) async {
    if (files.isEmpty && text.trim().isEmpty) return;
    final d = await DropPile.of(files, text);
    final c = _nav?.currentContext;
    if (c == null || !c.mounted) return;
    if (d.videos.isNotEmpty) {
      await openFile(c, d.videos.first);
    } else if (d.audios.isNotEmpty) {
      await openFile(c, d.audios.first, siblings: d.audios);
    } else if (d.text.isNotEmpty) {
      onText?.call(d.text);
    } else if (d.images.isNotEmpty) {
      if (!Store.I.aiMode) {
        toast(c, '图片要在 AI 对话里用：先把主页切到 AI 助手，再拖进来');
        return;
      }
      final e = await AiImages.add([
        for (final p in d.images) () => File(p).readAsBytes(),
      ]);
      if (e != null && c.mounted) toast(c, e);
    } else {
      toast(c, '认不出这个文件。视频、音乐、B站链接都能拖进来');
    }
  }

  /// 弹一条系统提醒。[quiet]：窗口就在眼前时不弹（下载完这种，界面上看得见）
  static Future<bool> notify(
    String title,
    String text, {
    VoidCallback? onTap,
    bool quiet = false,
  }) async {
    try {
      if (quiet && await windowManager.isFocused()) return false;
      final ok = await channel.invokeMethod<bool>('notify', {
        'title': title,
        'text': text,
      });
      if (ok == true) _onTap = onTap;
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (e) {
      Oops.note('电脑版', '提醒没弹出来', e);
      return false;
    }
  }

  /// 把窗口叫出来。false = 原生那头没接上
  static Future<bool> show({bool max = false}) async {
    try {
      return await channel.invokeMethod<bool>('show', {'max': max}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 先待在托盘里，第一次露面时再铺满
  static Future<void> maxLater() async {
    try {
      await channel.invokeMethod<bool>('maxLater');
    } catch (_) {}
  }

  static int _pct = -2;

  /// 任务栏图标上的进度：0~100；-1 不知道多少；null 收掉
  static Future<void> progress(int? pct) async {
    final v = pct ?? -2;
    if (v == _pct) return;
    _pct = v;
    try {
      // window_manager：负数收掉，大于 1 是来回跑的那种
      await windowManager.setProgressBar(
        pct == null
            ? -1
            : pct < 0
            ? 2
            : pct.clamp(0, 100) / 100,
      );
    } catch (_) {}
  }
}

/// 键盘播放键、按音量键时系统弹出来的播放卡片。
/// 正在看视频就管视频，不然管听歌
class DeskMedia {
  DeskMedia._();
  static final I = DeskMedia._();

  final _subs = <StreamSubscription<Object?>>[];
  Timer? _t;
  String _last = '';
  bool _off = true;

  // ---- 听歌 ----
  void attach(AudioPlayer p) {
    if (!Plat.desktop) return;
    for (final s in _subs) {
      s.cancel();
    }
    _subs
      ..clear()
      ..add(p.playingStream.listen((_) => later()))
      ..add(p.currentIndexStream.listen((_) => later()))
      ..add(p.processingStateStream.listen((_) => later()));
    AudioHub.I.changed.removeListener(later);
    AudioHub.I.changed.addListener(later);
  }

  // ---- 看视频 ----
  VideoPlayerController? _video;
  Map<String, Object> _videoInfo = const {};

  /// 正在看的视频，手机上也记（隔空手势要管它）。[nextVideo] 有下一集时才有
  static VideoPlayerController? nowVideo;
  static VoidCallback? nextVideo;

  void video(
    VideoPlayerController c, {
    required String title,
    String up = '',
    String cover = '',
    VoidCallback? next,
  }) {
    nowVideo = c;
    nextVideo = next;
    if (!Plat.desktop) return;
    _video?.removeListener(later);
    _video = c..addListener(later);
    _videoInfo = {'title': title, 'artist': up, 'cover': _https(cover)};
    later();
  }

  void videoGone(VideoPlayerController? c) {
    if (c != null && identical(nowVideo, c)) nowVideo = nextVideo = null;
    if (c == null || !identical(_video, c)) return;
    c.removeListener(later);
    _video = null;
    later();
  }

  static String _https(String u) =>
      u.isEmpty || !(u.startsWith('http') || u.startsWith('//'))
      ? ''
      : CoverCache.small(u);

  /// 眼下该给系统看的样子；null = 没在放，把卡片收走
  Map<String, Object>? state() {
    final v = _video;
    if (v != null) {
      return {
        ..._videoInfo,
        'playing': v.value.isPlaying,
        'next': false,
        'prev': false,
      };
    }
    final hub = AudioHub.I;
    final e = hub.active ? hub.current : null;
    if (e == null) return null;
    final p = hub.player;
    return {
      'title': e.title,
      'artist': e.artist,
      'cover': _https(e.cover),
      'playing': p.playing && p.processingState != ProcessingState.completed,
      'next': p.hasNext,
      'prev': p.hasPrevious,
    };
  }

  void later() {
    _t ??= Timer(const Duration(milliseconds: 120), () {
      _t = null;
      push();
    });
  }

  Future<void> push() async {
    final s = state();
    final k = '$s';
    if (k == _last) return;
    _last = k;
    try {
      if (s == null) {
        if (!_off) await DeskShell.channel.invokeMethod('mediaOff');
        _off = true;
      } else {
        _off = false;
        await DeskShell.channel.invokeMethod('media', s);
      }
    } on MissingPluginException {
      // 没带原生那块
    } catch (e) {
      Oops.note('电脑版', '播放卡片没更新', e);
    }
  }

  /// 系统给的按键编号：0 播放 1 暂停 2 停止 6 下一首 7 上一首
  Future<void> key(int k) async {
    final v = _video;
    if (v != null) {
      if (k == 0) await v.play();
      if (k == 1 || k == 2) await v.pause();
      return;
    }
    if (!AudioHub.I.active) return;
    final p = AudioHub.I.player;
    switch (k) {
      case 0:
        unawaited(p.play()); // 这个要等放完才回来，不能等
      case 1 || 2:
        await p.pause();
      case 6:
        if (p.hasNext) await p.seekToNext();
      case 7:
        if (p.hasPrevious) await p.seekToPrevious();
    }
  }
}

/// 拖着东西停在窗口上时盖一层，告诉人松手会怎样
class DropVeil extends StatelessWidget {
  final Widget child;
  const DropVeil({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (!Plat.desktop) return child;
    return Stack(
      children: [
        Positioned.fill(child: child),
        Positioned.fill(
          child: IgnorePointer(
            child: ValueListenableBuilder<String>(
              valueListenable: DeskShell.dragging,
              builder: (context, kind, _) => AnimatedOpacity(
                opacity: kind.isEmpty ? 0 : 1,
                duration: calm(context) ? Duration.zero : Mo.fast,
                child: kind.isEmpty
                    ? const SizedBox.shrink()
                    : _veil(context, kind == 'files'),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _veil(BuildContext context, bool files) {
    final z = context.mz;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.93),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: Theme.of(context).colorScheme.primary,
              width: 2.5,
            ),
          ),
          child: Center(
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: z.candyDeep,
                      boxShadow: z.floating,
                    ),
                    child: Icon(
                      files
                          ? Icons.file_download_outlined
                          : Icons.add_link_rounded,
                      size: 40,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text('松手就打开', style: Ty.page(context)),
                  const SizedBox(height: 6),
                  Text(
                    files ? '视频、音乐直接放；图片交给 AI 看' : 'B站链接、BV 号都认，几条一起拖也行',
                    style: Ty.sub(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
