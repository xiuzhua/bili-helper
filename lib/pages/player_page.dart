import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../cast.dart';
import '../media.dart';
import '../native.dart';
import '../sleep_timer.dart';
import '../store.dart';
import '../widgets.dart';
import 'audio_page.dart';
import 'cast_sheet.dart';
import 'sleep_sheet.dart';

/// v1.2.0：App 内看视频。两种来源：
///  - 本地文件（下载好的 MP4 / MKV）
///  - 在线预览：下载前先看一眼，用 B站 html5 档（音画合一的 MP4），可换清晰度和分P
class PlayerPage extends StatefulWidget {
  final String path; // 本地文件
  final VideoItem? video; // 在线预览
  final String title;

  /// v1.3.0：从第几秒开始放（AI 总结里点时间跳过来）
  final int start;
  const PlayerPage.file(this.path, {super.key, this.title = '', this.start = 0}) : video = null;
  const PlayerPage.online(VideoItem this.video, {super.key, this.start = 0})
    : path = '',
      title = '';

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? _c;
  String _err = '';
  bool _loading = true;
  bool _chrome = true; // 显示控制条
  Timer? _hide;

  // 在线预览才有
  List<VideoPart> _pages = const [];
  int _cid = 0;
  PreviewSrc? _src;
  int _qn = 64;

  bool get _online => widget.video != null;
  String get _title =>
      _online ? widget.video!.title : (widget.title.isEmpty ? fileName(widget.path) : widget.title);

  bool _firstOpen = true;
  bool _endSent = false; // 「播完这一个就停」只报一次
  bool _armed = false; // 按 Home 自动进小窗
  bool _pipOk = false;

  @override
  void initState() {
    super.initState();
    SleepTimer.I.register('video', () async => _c?.pause());
    Native.pipSupported().then((v) {
      if (mounted) setState(() => _pipOk = v);
    });
    _start();
  }

  @override
  void dispose() {
    SleepTimer.I.unregister('video');
    if (_armed) Native.pipArm(false);
    _hide?.cancel();
    _c?.dispose();
    SystemChrome.setPreferredOrientations([]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _start() async {
    try {
      if (_online) {
        final v = widget.video!;
        if (_pages.isEmpty) {
          final d = await BiliApi.I.videoDetail(bvid: v.bvid, aid: v.bvid.isEmpty ? v.aid : 0);
          _pages = d.pages;
          _cid = v.cids.isNotEmpty ? v.cids.first : (_pages.isEmpty ? 0 : _pages.first.cid);
        }
        if (_cid == 0) throw ApiError(-1, '没拿到分P信息');
        final src = await BiliApi.I.previewSrc(v.bvid, _cid, qn: _qn);
        _src = src;
        _qn = src.qn;
        Object? last;
        for (final u in src.urls) {
          try {
            await _open(
              VideoPlayerController.networkUrl(
                Uri.parse(u),
                httpHeaders: BiliApi.playHeaders(v.bvid),
              ),
            );
            return;
          } catch (e) {
            last = e; // 主地址不行换备用
          }
        }
        throw last ?? ApiError(-1, '没有能放的地址');
      } else {
        if (!await File(widget.path).exists()) throw ApiError(-1, '文件已经不在了');
        await _open(VideoPlayerController.file(File(widget.path)));
      }
    } on ApiError catch (e) {
      _fail(e.message);
    } catch (e) {
      _fail(_online ? '放不了：$e\n（登录过期或网络不好时常见，可以先下载再看）' : '放不了：$e\n（可以在「更多」里用其它 App 打开）');
    }
  }

  Future<void> _open(VideoPlayerController c) async {
    final old = _c;
    final pos = old?.value.position;
    await c.initialize();
    if (pos != null && pos > Duration.zero) {
      await c.seekTo(pos);
    } else if (_firstOpen && widget.start > 0) {
      await c.seekTo(Duration(seconds: widget.start));
    }
    _firstOpen = false;
    c.addListener(_onTick);
    await c.play();
    if (!mounted) {
      await c.dispose();
      return;
    }
    setState(() {
      _c = c;
      _loading = false;
      _err = '';
    });
    await old?.dispose();
    _autoHide();
  }

  void _fail(String m) {
    if (mounted) {
      setState(() {
        _err = m;
        _loading = false;
      });
    }
  }

  void _onTick() {
    final v = _c?.value;
    if (v != null && v.isInitialized) {
      // 定时关闭「播完这一个就停」
      final ended = v.duration > Duration.zero && v.position >= v.duration && !v.isPlaying;
      if (ended && !_endSent) {
        _endSent = true;
        SleepTimer.I.itemEnded();
      } else if (!ended) {
        _endSent = false;
      }
      // 正在放时按 Home 自动进小窗（设置里可关）
      final want = _pipOk && v.isPlaying && Store.I.flag('pipAuto', true);
      if (want != _armed) {
        _armed = want;
        final (w, h) = _ratio(v);
        Native.pipArm(want, w: w, h: h);
      }
    }
    if (mounted) setState(() {});
  }

  (int, int) _ratio(VideoPlayerValue v) {
    final s = v.size;
    if (s.width <= 0 || s.height <= 0) return (16, 9);
    return (s.width.round(), s.height.round());
  }

  Future<void> _pip() async {
    final c = _c;
    if (c == null) return;
    final (w, h) = _ratio(c.value);
    if (!await Native.pipEnter(w, h) && mounted) toast(context, '这台手机不支持画中画，或者在系统设置里关掉了');
  }

  Future<void> _cast() async {
    final CastSource src;
    if (_online) {
      final s = _src;
      if (s == null || s.urls.isEmpty) {
        toast(context, '还没拿到视频地址，等加载好再投');
        return;
      }
      src = CastSource.remote(s.urls, BiliApi.playHeaders(widget.video!.bvid));
    } else {
      src = CastSource.file(widget.path, mime: mimeOfVideo(widget.path));
    }
    await _c?.pause();
    if (!mounted) return;
    await showCastSheet(context, _title, src);
  }

  void _autoHide() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && (_c?.value.isPlaying ?? false)) setState(() => _chrome = false);
    });
  }

  Future<void> _reload({int? qn, int? cid}) async {
    setState(() {
      _loading = true;
      if (qn != null) _qn = qn;
      if (cid != null) {
        _cid = cid;
        _c?.removeListener(_onTick);
      }
    });
    if (cid != null) {
      final old = _c;
      _c = null;
      await old?.dispose();
    }
    await _start();
  }

  Future<void> _download() async {
    final v = widget.video!;
    final n = await downloadFlow(context, [
      _pages.length > 1 ? v.withCids([_cid]) : v,
    ]);
    if (n == null || !mounted) return;
    toast(context, '已加入 $n 个下载任务');
  }

  Future<void> _fullscreen() async {
    final c = _c;
    if (c == null) return;
    final land = c.value.aspectRatio > 1;
    if (land) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (!mounted) return;
    await Navigator.push(
      context,
      PageRouteBuilder(opaque: true, pageBuilder: (_, _, _) => _FullScreen(controller: c)),
    );
    await SystemChrome.setPreferredOrientations([]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: Native.inPip,
      builder: (context, pip, _) {
        final c = _c;
        // 小窗里只画视频
        if (pip && c != null && c.value.isInitialized) {
          return ColoredBox(
            color: Colors.black,
            child: Center(
              child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
            ),
          );
        }
        return _page(context);
      },
    );
  }

  Widget _page(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = _c;
    final src = _src;
    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(tooltip: '投屏', icon: const Icon(Icons.cast_rounded), onPressed: _cast),
          if (_pipOk && c != null)
            IconButton(
              tooltip: '小窗播放',
              icon: const Icon(Icons.picture_in_picture_alt_rounded),
              onPressed: _pip,
            ),
          const SleepButton(),
          if (_online && src != null && src.accept.length > 1)
            PopupMenuButton<int>(
              tooltip: '清晰度',
              icon: const Icon(Icons.hd_outlined),
              initialValue: _qn,
              onSelected: (q) => _reload(qn: q),
              itemBuilder: (_) => [
                for (final (q, name) in src.accept) PopupMenuItem(value: q, child: Text(name)),
              ],
            ),
          if (!_online)
            IconButton(
              tooltip: '用其它 App 打开',
              icon: const Icon(Icons.open_in_new),
              onPressed: () => openFileExternal(context, widget.path),
            ),
        ],
      ),
      body: ListView(
        children: [
          AspectRatio(
            aspectRatio: c != null && c.value.isInitialized && c.value.aspectRatio > 0
                ? c.value.aspectRatio.clamp(0.5, 2.4)
                : 16 / 9,
            child: Container(
              color: Colors.black,
              child: _err.isNotEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          _err,
                          style: const TextStyle(color: Colors.white70),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : (_loading || c == null)
                  ? const Center(child: CircularProgressIndicator())
                  : GestureDetector(
                      onTap: () {
                        setState(() => _chrome = !_chrome);
                        _autoHide();
                      },
                      onDoubleTap: () => c.value.isPlaying ? c.pause() : c.play(),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Center(
                            child: AspectRatio(
                              aspectRatio: c.value.aspectRatio,
                              child: VideoPlayer(c),
                            ),
                          ),
                          if (_chrome) _Controls(controller: c, onFull: _fullscreen),
                        ],
                      ),
                    ),
            ),
          ),
          if (_online) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(
                '在线预览 · ${src == null ? '' : qnLabel(src.qn)}'
                '${_pages.length > 1 ? ' · 共 ${_pages.length} P' : ''}\n'
                '预览用的是网页小窗那档画质；正式下载按设置里的清晰度来。',
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5, height: 1.5),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.download_rounded),
                      label: Text(_pages.length > 1 ? '下载这一P' : '下载'),
                      onPressed: _download,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.headphones_rounded),
                      label: const Text('只听声音'),
                      onPressed: () async {
                        await _c?.pause();
                        final v = widget.video!;
                        try {
                          await AudioHub.I.play([
                            AudioEntry(
                              id: '${v.bvid}_$_cid',
                              title: v.title,
                              artist: v.upName,
                              cover: v.cover,
                              bvid: v.bvid,
                              cid: _cid,
                            ),
                          ]);
                          if (context.mounted) openAudioPage(context);
                        } catch (e) {
                          if (context.mounted) toast(context, '放不了：$e');
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (_pages.length > 1)
              for (final p in _pages)
                ListTile(
                  dense: true,
                  selected: p.cid == _cid,
                  leading: Text('P${p.page}'),
                  title: Text(
                    p.title.isEmpty ? 'P${p.page}' : p.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(p.duration),
                  onTap: p.cid == _cid ? null : () => _reload(cid: p.cid),
                ),
          ],
        ],
      ),
    );
  }
}

/// 播放 / 暂停 + 进度条 + 全屏
class _Controls extends StatelessWidget {
  final VideoPlayerController controller;
  final VoidCallback? onFull;
  const _Controls({required this.controller, this.onFull});

  @override
  Widget build(BuildContext context) {
    final v = controller.value;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black54],
          stops: [0.6, 1],
        ),
      ),
      child: Stack(
        children: [
          Center(
            child: IconButton(
              iconSize: 56,
              color: Colors.white,
              icon: Icon(v.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled),
              onPressed: () => v.isPlaying ? controller.pause() : controller.play(),
            ),
          ),
          Positioned(
            left: 8,
            right: 0,
            bottom: 0,
            child: Row(
              children: [
                Text(
                  '${clock(v.position)} / ${clock(v.duration)}',
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: VideoProgressIndicator(
                    controller,
                    allowScrubbing: true,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
                if (onFull != null)
                  IconButton(
                    color: Colors.white,
                    tooltip: '全屏',
                    icon: const Icon(Icons.fullscreen),
                    onPressed: onFull,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FullScreen extends StatefulWidget {
  final VideoPlayerController controller;
  const _FullScreen({required this.controller});
  @override
  State<_FullScreen> createState() => _FullScreenState();
}

class _FullScreenState extends State<_FullScreen> {
  bool _chrome = true;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_tick);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_tick);
    super.dispose();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => setState(() => _chrome = !_chrome),
        onDoubleTap: () => c.value.isPlaying ? c.pause() : c.play(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
            ),
            if (_chrome) _Controls(controller: c),
            if (_chrome)
              Positioned(
                top: 8,
                left: 8,
                child: SafeArea(
                  child: IconButton(
                    color: Colors.white,
                    icon: const Icon(Icons.fullscreen_exit),
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
