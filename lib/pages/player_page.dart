import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../api.dart';
import '../lan_sync.dart';
import '../ai.dart';
import '../ai_learn.dart';
import '../ai_study.dart';
import '../lesson.dart';
import '../learn_along.dart';
import '../cast.dart';
import '../media.dart';
import '../native.dart';
import '../plat.dart';
import '../player_keys.dart';
import '../win.dart';
import '../sleep_timer.dart';
import '../store.dart';
import '../study_focus.dart';
import '../widgets.dart';
import 'ai_learn_pages.dart';
import 'audio_page.dart';
import 'clip_page.dart';
import 'cast_sheet.dart';
import 'lesson_page.dart';
import 'learn_along_page.dart';
import 'sleep_sheet.dart';
import '../catfood.dart';
import '../adapt.dart';

/// v1.2.0：App 内看视频。两种来源：
///  - 本地文件（下载好的 MP4 / MKV）
///  - 在线预览：下载前先看一眼，用 B站 html5 档（音画合一的 MP4），可换清晰度和分P
class PlayerPage extends StatefulWidget {
  final String path; // 本地文件
  final VideoItem? video; // 在线预览
  final String title;

  /// v1.3.0：从第几秒开始放（AI 总结里点时间跳过来）
  final int start;
  const PlayerPage.file(this.path, {super.key, this.title = '', this.start = 0})
    : video = null,
      cid = 0;
  const PlayerPage.online(
    VideoItem this.video, {
    super.key,
    this.start = 0,
    this.cid = 0,
  }) : path = '',
       title = '';

  /// v1.3：指定放哪一段（互动视频的分支用）；0 = 默认第一P
  final int cid;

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
  String get _title => _online
      ? widget.video!.title
      : (widget.title.isEmpty ? fileName(widget.path) : widget.title);

  bool _firstOpen = true;
  bool _endSent = false; // 「播完这一个就停」只报一次
  bool _lessonChecked = false; // v1.5：看到九成时问一次要不要出课后小结
  bool _lessonAsk = false;
  bool _subOn = false; // v1.5：下面显示字幕（英文可以点词）
  List<SubLine>? _subs;
  // v1.7：边看边测（看网课时每过一段停下来做两道题）
  late bool _lq = LiveQuiz.on;
  List<Checkpoint>? _cps;
  List<SubLine> _lqLines = const [];
  bool _lqLoading = false;
  final _lqDone = <String>{};
  final _lqJobs = <String, Future<List<QuizQ>>>{};
  double _lqPrev = 0;
  bool _lqShowing = false;
  bool _armed = false; // 按 Home 自动进小窗
  bool _pipOk = false;
  String _hint = '';
  Timer? _hintT;

  void _say(String t) {
    _hintT?.cancel();
    setState(() => _hint = t);
    _hintT = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hint = '');
    });
  }

  @override
  void initState() {
    super.initState();
    SleepTimer.I.register('video', () async => _c?.pause());
    SleepTimer.I.registerVolume(
      'video',
      (v) async => _c?.setVolume(v),
    ); // v1.5：淡出
    Native.pipSupported().then((v) {
      if (mounted) setState(() => _pipOk = v);
    });
    _start();
  }

  @override
  void dispose() {
    // v1.3：记下最后看的视频和进度，给局域网「接着看」用
    final v = widget.video;
    if (v != null && _cid > 0) {
      saveLastPlay({
        'bvid': v.bvid,
        'aid': v.aid,
        'title': v.title,
        'upName': v.upName,
        'cid': _cid,
        'sec': _c?.value.position.inSeconds ?? 0,
      });
    }
    _hintT?.cancel();
    SleepTimer.I.unregister('video');
    if (_armed) Native.pipArm(false);
    if (Native.inPip.value) Native.pipExit(); // 电脑版：关掉播放页时窗口还原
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
          final d = await BiliApi.I.videoDetail(
            bvid: v.bvid,
            aid: v.bvid.isEmpty ? v.aid : 0,
          );
          _pages = d.pages;
          _cid = widget.cid > 0
              ? widget.cid
              : v.cids.isNotEmpty
              ? v.cids.first
              : (_pages.isEmpty ? 0 : _pages.first.cid);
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
      _fail(
        _online
            ? '放不了：$e\n（登录过期或网络不好时常见，可以先下载再看）'
            : '放不了：$e\n（可以在「更多」里用其它 App 打开）',
      );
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

  // v1.5：边看边问
  Future<void> _liveAsk() async {
    final c = _c;
    if (c == null) return;
    final at = c.value.position.inMilliseconds / 1000;
    final was = c.value.isPlaying;
    await c.pause();
    if (!mounted) return;
    final v = widget.video;
    final cid = _cid;
    await showLiveAsk(
      context,
      title: _title,
      at: at,
      frames: () async => v != null
          ? (_src?.urls ?? await FrameGrab.urlsOf(v.bvid, cid))
          : [widget.path],
      lines: v == null
          ? null
          : () async =>
                _subs ?? (await Study.load(v, cid: cid, extras: false)).lines,
      jump: (s) => c.seekTo(Duration(seconds: s)),
    );
    if (was && mounted && identical(c, _c)) await c.play();
  }

  // v1.5：字幕面板
  Future<void> _toggleSubs() async {
    setState(() => _subOn = !_subOn);
    final v = widget.video;
    if (!_subOn || _subs != null || v == null) return;
    final cid = _cid;
    try {
      final l = (await Study.load(v, cid: cid, extras: false)).lines;
      if (mounted && cid == _cid) setState(() => _subs = l);
    } catch (_) {
      if (mounted && cid == _cid) setState(() => _subs = const []);
    }
  }

  // ---------------- v1.7：边看边测 ----------------

  /// 读字幕、算出在哪几处停
  Future<void> _lqPrepare() async {
    final v = widget.video;
    if (!_lq || v == null || _cps != null || _lqLoading) return;
    _lqLoading = true;
    final cid = _cid;
    try {
      final src = await Study.load(v, cid: cid, extras: false);
      if (!mounted || cid != _cid) return;
      _lqLines = src.lines;
      final cps = checkpoints(
        src.lines,
        every: LiveQuiz.everyMin * 60.0,
        chapterStarts: [for (final c in src.upChapters) c.from.round()],
      );
      setState(() => _cps = cps);
    } catch (_) {
      if (mounted && cid == _cid) setState(() => _cps = const []);
    } finally {
      _lqLoading = false;
    }
  }

  Future<List<QuizQ>> _lqJob(Checkpoint c) {
    final v = widget.video!;
    return _lqJobs[c.id] ??= LiveQuiz.make(
      bvid: v.bvid,
      cid: _cid,
      title: v.title,
      lines: _lqLines,
      c: c,
    );
  }

  void _lqTick(VideoPlayerValue v) {
    if (!_lq || !_online || _lqShowing) return;
    final pos = v.position.inMilliseconds / 1000;
    final prev = _lqPrev;
    _lqPrev = pos;
    if (_cps == null) {
      if (pos > 3) _lqPrepare();
      return;
    }
    final cps = _cps!;
    if (cps.isEmpty || !v.isPlaying || !AiConfig.current.ready) return;
    // 快到了先出题
    final up = upcoming(cps, pos, started: _lqJobs.keys.toSet());
    if (up != null) _lqJob(cps[up]).ignore();
    final i = crossed(cps, prev, pos, done: _lqDone);
    if (i != null) _lqStop(cps[i]);
  }

  Future<void> _lqStop(Checkpoint cp) async {
    final c = _c;
    if (c == null || _lqShowing) return;
    _lqDone.add(cp.id);
    _lqShowing = true;
    await c.pause();
    if (!mounted) return;
    final v = widget.video!;
    final job = _lqJob(cp);
    // 出题失败了下次到这里还能再试
    job.catchError((_) {
      _lqJobs.remove(cp.id);
      return <QuizQ>[];
    }).ignore();
    var jumped = false;
    await showStopQuiz(
      context,
      qs: job,
      bvid: v.bvid,
      cid: _cid,
      title: v.title,
      range: '${mmss(cp.from)}～${mmss(cp.to)}',
      jump: (s) {
        jumped = true;
        c.seekTo(Duration(seconds: s));
      },
    );
    _lqShowing = false;
    _lqPrev = c.value.position.inMilliseconds / 1000;
    if (jumped) _lqDone.remove(cp.id); // 回去再看，看完这段再问一次
    if (mounted && identical(c, _c)) await c.play();
  }

  Future<void> _lqToggle() async {
    setState(() => _lq = !_lq);
    if (_lq) {
      if (!AiConfig.current.ready) {
        toast(context, AiConfig.notReadyWhy);
        return;
      }
      _lqPrev = _c?.value.position.inMilliseconds.toDouble() ?? 0;
      _lqPrev /= 1000;
      await _lqPrepare();
      if (!mounted) return;
      final n = _cps?.length ?? 0;
      toast(context, n == 0 ? '这个视频没有字幕（或太短），出不了题' : '开了：这节课会停 $n 次，每次两道题');
    }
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
      final ended =
          v.duration > Duration.zero &&
          v.position >= v.duration &&
          !v.isPlaying;
      if (ended && !_endSent) {
        _endSent = true;
        SleepTimer.I.itemEnded();
      } else if (!ended) {
        _endSent = false;
      }
      // v1.5：网课看到九成，问一句要不要出课后小结和小测
      if (_online && !_lessonChecked && v.duration > Duration.zero) {
        final total = v.duration.inSeconds.toDouble();
        final w = v.position.inSeconds.toDouble();
        if (total >= 180 && w >= total * 0.9) {
          _lessonChecked = true;
          _lessonAsk = Lessons.shouldAsk(
            watched: w,
            total: total,
            focusOn: StudyFocus.I.on,
            logged: Lessons.find(widget.video!.bvid, _cid) != null,
          );
        }
      }
      _lqTick(v);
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

  String _lqStatus(double pos) {
    if (!_lq) return '看一段停一下，做两道题';
    final cps = _cps;
    if (cps == null) return '在读字幕…';
    if (cps.isEmpty) return '这个视频没有字幕，出不了题';
    final next = cps.where((c) => !_lqDone.contains(c.id) && c.to > pos);
    if (next.isEmpty) return '这节课的小题都做过了';
    return '下一次在 ${mmss(next.first.to)} · 共 ${cps.length} 次';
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
    if (!await Native.pipEnter(w, h) && mounted) {
      toast(context, Plat.desktop ? '缩不成小窗，再试一次' : '这台手机不支持画中画，或者在系统设置里关掉了');
    }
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
      if (mounted && (_c?.value.isPlaying ?? false))
        setState(() => _chrome = false);
    });
  }

  Future<void> _reload({int? qn, int? cid}) async {
    setState(() {
      _loading = true;
      if (qn != null) _qn = qn;
      if (cid != null) {
        _cid = cid;
        _subs = null; // v1.5：换了分P，字幕重新读
        _c?.removeListener(_onTick);
        _lessonChecked = false;
        _lessonAsk = false;
        _cps = null; // v1.7：换了分P，停点重新算
        _lqDone.clear();
        _lqJobs.clear();
        _lqPrev = 0;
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
    if (Plat.desktop) {
      // v1.4.0 电脑版：先铺满窗口，里面再按 F / F11 铺满整个屏幕
      await Navigator.push(
        context,
        PageRouteBuilder(
          opaque: true,
          pageBuilder: (_, _, _) => _FullScreen(controller: c),
        ),
      );
      await Win.screenFull(false);
      return;
    }
    final land = c.value.aspectRatio > 1;
    if (land) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (!mounted) return;
    SideInset.hold();
    try {
      await Navigator.push(
        context,
        PageRouteBuilder(
          opaque: true,
          pageBuilder: (_, _, _) => _FullScreen(controller: c),
        ),
      );
    } finally {
      SideInset.release();
    }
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
          final video = ColoredBox(
            color: Colors.black,
            child: Center(
              child: AspectRatio(
                aspectRatio: c.value.aspectRatio,
                child: VideoPlayer(c),
              ),
            ),
          );
          if (!Plat.desktop) return video;
          // v1.4 电脑版小窗：按住拖动窗口，双击或点右上角还原，点一下暂停 / 继续
          return Material(
            color: Colors.black,
            child: Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    onPanStart: (_) => Win.drag(),
                    onDoubleTap: Native.pipExit,
                    onTap: () => c.value.isPlaying ? c.pause() : c.play(),
                    child: video,
                  ),
                ),
                Positioned(
                  top: 4,
                  right: 4,
                  child: IconButton.filledTonal(
                    tooltip: '还原窗口',
                    iconSize: 18,
                    icon: const Icon(Icons.open_in_full_rounded),
                    onPressed: Native.pipExit,
                  ),
                ),
              ],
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
    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) => _playerKey(c, e, onFull: _fullscreen, say: _say),
      child: _scaffold(context, cs, c, src),
    );
  }

  Widget _scaffold(
    BuildContext context,
    ColorScheme cs,
    VideoPlayerController? c,
    PreviewSrc? src,
  ) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: '投屏',
            icon: const Icon(Icons.cast_rounded),
            onPressed: _cast,
          ),
          if (_pipOk && c != null)
            IconButton(
              tooltip: '小窗播放',
              icon: const Icon(Icons.picture_in_picture_alt_rounded),
              onPressed: _pip,
            ),
          const SleepButton(),
          // v1.5：从现在放到的地方开始，只下一段
          if (_online)
            IconButton(
              tooltip: '只下载其中一段',
              icon: const Icon(Icons.content_cut_rounded),
              onPressed: () {
                final v = widget.video!;
                final at = (c?.value.position.inSeconds ?? 0).toDouble();
                openClip(
                  context,
                  _cid > 0 ? v.withCids([_cid]) : v,
                  from: at,
                  to: at + 60,
                );
              },
            ),
          if (_online && src != null && src.accept.length > 1)
            PopupMenuButton<int>(
              tooltip: '清晰度',
              icon: const Icon(Icons.hd_outlined),
              initialValue: _qn,
              onSelected: (q) => _reload(qn: q),
              itemBuilder: (_) => [
                for (final (q, name) in src.accept)
                  PopupMenuItem(value: q, child: Text(name)),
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
          LimitedAspect(
            // 横屏、平板上画面不能比屏幕还高
            maxHeight: math.max(
              120.0,
              (MediaQuery.sizeOf(context).height -
                      MediaQuery.paddingOf(context).top -
                      kToolbarHeight) *
                  0.9,
            ),
            color: Colors.black,
            aspectRatio:
                c != null && c.value.isInitialized && c.value.aspectRatio > 0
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
                      onDoubleTap: () =>
                          c.value.isPlaying ? c.pause() : c.play(),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Center(
                            child: AspectRatio(
                              aspectRatio: c.value.aspectRatio,
                              child: VideoPlayer(c),
                            ),
                          ),
                          if (_chrome)
                            _Controls(controller: c, onFull: _fullscreen),
                          _Hint(_hint),
                        ],
                      ),
                    ),
            ),
          ),
          if (_online && _lessonAsk)
            Card(
              margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              color: cs.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '这节课快看完啦，要出一份课后小结和几道小测吗？',
                      style: TextStyle(color: cs.onPrimaryContainer),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => setState(() => _lessonAsk = false),
                          child: const Text('不用'),
                        ),
                        FilledButton(
                          onPressed: () {
                            setState(() => _lessonAsk = false);
                            _c?.pause();
                            openLesson(context, widget.video!, cid: _cid);
                          },
                          child: const Text('出小结'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          // v1.5：边看边问 / 字幕（英文能点词）
          if (c != null && c.value.isInitialized)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.question_answer_outlined),
                      label: const Text('边看边问'),
                      onPressed: _liveAsk,
                    ),
                  ),
                  if (_online) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: Icon(
                          _subOn
                              ? Icons.subtitles_off_outlined
                              : Icons.subtitles_outlined,
                        ),
                        label: Text(_subOn ? '收起字幕' : '字幕 · 点词'),
                        onPressed: _toggleSubs,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          // v1.7：边看边测
          if (_online && c != null && c.value.isInitialized)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: Row(
                children: [
                  FilterChip(
                    avatar: const Icon(Icons.quiz_outlined, size: 18),
                    label: const Text('边看边测'),
                    selected: _lq,
                    onSelected: (_) => _lqToggle(),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _lqStatus(c.value.position.inSeconds.toDouble()),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '边看边测设置',
                    icon: const Icon(Icons.tune_rounded, size: 20),
                    onPressed: () async {
                      await showLiveQuizSettings(context);
                      if (mounted) setState(() {});
                    },
                  ),
                ],
              ),
            ),
          if (_subOn && c != null)
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: c,
              builder: (_, v, _) {
                final l = _subs;
                if (l == null) {
                  return const Padding(
                    padding: EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: LinearProgressIndicator(),
                  );
                }
                if (l.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Text(
                      '这个视频没有字幕',
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  );
                }
                return SubtitlePanel(
                  lines: l,
                  pos: v.position.inMilliseconds / 1000,
                  seek: (s) =>
                      c.seekTo(Duration(milliseconds: (s * 1000).round())),
                );
              },
            ),
          if (_online) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(
                '在线预览 · ${src == null ? '' : qnLabel(src.qn)}'
                '${_pages.length > 1 ? ' · 共 ${_pages.length} P' : ''}\n'
                '预览用的是网页小窗那档画质；正式下载按设置里的清晰度来。',
                style: TextStyle(
                  color: cs.onSurfaceVariant,
                  fontSize: 12.5,
                  height: 1.5,
                ),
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
                      icon: CatFood.on
                          ? const CatSticker('audio', size: 28)
                          : const Icon(Icons.headphones_rounded),
                      label: Text(CatFood.on ? '只听声音喵' : '只听声音'),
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
    // 全屏时进度条要避开刘海、挖孔和导航条；半屏时画面在页面中间，不用
    final safe = onFull == null
        ? MediaQuery.paddingOf(context) + const EdgeInsets.only(right: 8)
        : EdgeInsets.zero;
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
              icon: Icon(
                v.isPlaying
                    ? Icons.pause_circle_filled
                    : Icons.play_circle_filled,
              ),
              onPressed: () =>
                  v.isPlaying ? controller.pause() : controller.play(),
            ),
          ),
          Positioned(
            left: 8 + safe.left,
            right: safe.right,
            bottom: safe.bottom,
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

/// v1.4.0：播放器快捷键。返回 handled 就不再往外传（免得空格去点按钮）
KeyEventResult _playerKey(
  VideoPlayerController? c,
  KeyEvent e, {
  VoidCallback? onFull,
  VoidCallback? onExit,
  ValueChanged<String>? say,
}) {
  if (c == null || !c.value.isInitialized) return KeyEventResult.ignored;
  final a = PlayerKeys.of(e.logicalKey);
  if (a == null) return KeyEventResult.ignored;
  if (e is KeyUpEvent) return KeyEventResult.handled;
  if (e is KeyRepeatEvent && !PlayerKeys.repeats(a))
    return KeyEventResult.handled;
  final v = c.value;
  switch (a) {
    case KeyAct.toggle:
      v.isPlaying ? c.pause() : c.play();
    case KeyAct.back || KeyAct.fwd:
      c.seekTo(PlayerKeys.seek(v.position, v.duration, a == KeyAct.fwd));
    case KeyAct.volUp || KeyAct.volDown:
      final nv = PlayerKeys.vol(v.volume, a == KeyAct.volUp);
      c.setVolume(nv);
      say?.call('音量 ${(nv * 100).round()}%');
    case KeyAct.mute:
      c.setVolume(v.volume > 0 ? 0 : 1);
      say?.call(v.volume > 0 ? '已静音' : '取消静音');
    case KeyAct.faster || KeyAct.slower:
      final sp = PlayerKeys.speed(v.playbackSpeed, a == KeyAct.faster);
      c.setPlaybackSpeed(sp);
      say?.call('${sp}x 倍速');
    case KeyAct.full:
      if (onFull == null) return KeyEventResult.ignored;
      onFull();
    case KeyAct.exitFull:
      if (onExit == null) return KeyEventResult.ignored;
      onExit();
  }
  return KeyEventResult.handled;
}

/// 快捷键提示：屏幕中间闪一下
class _Hint extends StatelessWidget {
  final String text;
  const _Hint(this.text);
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedOpacity(
      opacity: text.isEmpty ? 0 : 1,
      duration: const Duration(milliseconds: 200),
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              text,
              style: const TextStyle(color: Colors.white, fontSize: 15),
            ),
          ),
        ),
      ),
    ),
  );
}

class _FullScreen extends StatefulWidget {
  final VideoPlayerController controller;
  const _FullScreen({required this.controller});
  @override
  State<_FullScreen> createState() => _FullScreenState();
}

class _FullScreenState extends State<_FullScreen> {
  bool _chrome = true;
  bool _screen = false; // 电脑版：铺满整个屏幕
  String _hint = '';
  Timer? _hintT;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_tick);
    Native.inPip.addListener(_tick);
  }

  @override
  void dispose() {
    _hintT?.cancel();
    Native.inPip.removeListener(_tick);
    widget.controller.removeListener(_tick);
    super.dispose();
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  void _say(String t) {
    _hintT?.cancel();
    setState(() => _hint = t);
    _hintT = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _hint = '');
    });
  }

  Future<void> _toggleScreen() async {
    if (!Plat.desktop) return;
    final on = await Win.screenFull(!_screen);
    if (mounted) setState(() => _screen = on);
  }

  Future<void> _exit() async {
    if (_screen) {
      await _toggleScreen();
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    // 小窗里只留画面，按钮又小又点不到
    final chrome = _chrome && !Native.inPip.value;
    return Focus(
      autofocus: true,
      onKeyEvent: (_, e) => _playerKey(
        c,
        e,
        onFull: Plat.desktop ? _toggleScreen : null,
        onExit: _exit,
        say: _say,
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          onTap: () => setState(() => _chrome = !_chrome),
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
              if (chrome) _Controls(controller: c),
              if (chrome)
                Positioned(
                  top: 8,
                  left: 8,
                  child: SafeArea(
                    child: IconButton(
                      color: Colors.white,
                      tooltip: '退出全屏（Esc）',
                      icon: const Icon(Icons.fullscreen_exit),
                      onPressed: _exit,
                    ),
                  ),
                ),
              if (chrome && Plat.desktop)
                Positioned(
                  top: 8,
                  right: 8,
                  child: IconButton(
                    color: Colors.white,
                    tooltip: _screen ? '退回窗口（F）' : '铺满屏幕（F）',
                    icon: Icon(
                      _screen
                          ? Icons.close_fullscreen_rounded
                          : Icons.open_in_full_rounded,
                    ),
                    onPressed: _toggleScreen,
                  ),
                ),
              if (chrome && Plat.desktop)
                const Positioned(
                  left: 0,
                  right: 0,
                  bottom: 64,
                  child: Text(
                    PlayerKeys.help,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ),
              _Hint(_hint),
            ],
          ),
        ),
      ),
    );
  }
}
