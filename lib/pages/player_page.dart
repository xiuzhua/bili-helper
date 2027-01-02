import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../online.dart';
import '../api.dart';
import '../lan_sync.dart';
import '../ai.dart';
import '../ai_learn.dart';
import '../ai_study.dart';
import '../lesson.dart';
import '../learn_along.dart';
import '../cast.dart';
import '../ios_loop.dart';
import '../ios_playable.dart';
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
import 'clip_page.dart';
import 'cast_sheet.dart';
import 'lesson_page.dart';
import 'learn_along_page.dart';
import 'music_page.dart' show addToPlaylistSheet, songOfVideo;
import 'sleep_sheet.dart';
import 'now_widgets.dart' show EqBars;
import 'video_controls.dart';
import 'video_menu.dart';
import '../ui.dart';
import '../catfood.dart';
import '../adapt.dart';
import '../sys_bars.dart';
import '../desk_keys.dart';
import '../desk_shell.dart';

/// v1.2.0：App 内看视频。两种来源：
///  - 本地文件（下载好的 MP4 / MKV）
///  - 在线看：点一下视频就进来，不用先下载，用 B站 html5 档（音画合一的 MP4），可换清晰度和分P
class PlayerPage extends StatefulWidget {
  final String path; // 本地文件
  final VideoItem? video; // 在线看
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

class _PlayerPageState extends State<PlayerPage> with BackOnline {
  @override
  bool get stuck => _err.isNotEmpty && widget.video != null;
  @override
  void again() => _retry();

  VideoPlayerController? _c;
  String _err = '';
  bool _loading = true;

  // 在线看才有
  List<VideoPart> _pages = const [];
  int _cid = 0;
  PreviewSrc? _src;
  int _qn = 64;
  String _ogvUrl = ''; // 其实是番剧 / 课程：去 B站 看时开这个

  bool get _online => widget.video != null;
  String get _title => _online
      ? widget.video!.title
      : (widget.title.isEmpty ? fileName(widget.path) : widget.title);

  bool _firstOpen = true;
  late int _startAt = widget.start; // 第一次打开从第几秒放
  bool _resumed = false; // 接着上次看到的地方放
  int _run = 0; // 第几次去取地址：连着换分P时，慢的那次到了也不许顶掉后来的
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
    // v1.3：记下最后看的视频和进度，给局域网「接着看」用。
    // 一次都没放起来的不算，别把真在看的那个顶掉
    final v = widget.video;
    if (v != null && _cid > 0 && !_firstOpen) {
      saveLastPlay({
        'bvid': v.bvid,
        'aid': v.aid,
        'title': v.title,
        'upName': v.upName,
        'cid': _cid,
        'sec': _pos?.inSeconds ?? 0,
      });
    }
    _hintT?.cancel();
    SleepTimer.I.unregister('video');
    if (_armed) Native.pipArm(false);
    if (Native.inPip.value) Native.pipExit(); // 电脑版：关掉播放页时窗口还原
    DeskMedia.I.videoGone(_c);
    _c?.dispose();
    SystemChrome.setPreferredOrientations([]);
    SysBars.show();
    super.dispose();
  }

  /// 播放页只记着最后看的那一个：又点开它，就接着放
  void _resume(VideoItem v) {
    if (widget.cid > 0 || widget.start > 0 || v.cids.isNotEmpty) return;
    final l = lastPlay();
    if (l == null || v.bvid.isEmpty || l['bvid'] != v.bvid) return;
    final cid = toInt(l['cid']);
    if (!_pages.any((p) => p.cid == cid)) return;
    _cid = cid;
    _startAt = toInt(l['sec']);
    _resumed = _startAt > 0;
  }

  Future<void> _start() async {
    final run = ++_run;
    bool gone() => !mounted || run != _run;
    try {
      if (_online) {
        final v = widget.video!;
        if (_pages.isEmpty) {
          final d = await BiliApi.I.videoDetail(
            bvid: v.bvid,
            aid: v.bvid.isEmpty ? v.aid : 0,
          );
          if (gone()) return;
          _pages = d.pages;
          _ogvUrl = d.ogvUrl;
          _cid = widget.cid > 0
              ? widget.cid
              : v.cids.isNotEmpty
              ? v.cids.first
              : (_pages.isEmpty ? 0 : _pages.first.cid);
          _resume(v);
        }
        if (_cid == 0) throw ApiError(-1, '没拿到分P信息');
        final src = await BiliApi.I.previewSrc(v.bvid, _cid, qn: _qn);
        if (gone()) return;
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
              gone,
            );
            return;
          } catch (e) {
            if (gone()) return;
            last = e; // 主地址不行换备用
          }
        }
        if (Plat.ios && src.urls.isNotEmpty) {
          // 系统播放器自己连不上：换成经过本机中转再试一次
          try {
            final u = await LoopMedia.I.add(
              src.urls,
              headers: BiliApi.playHeaders(v.bvid),
              ext: 'mp4',
            );
            if (gone()) return;
            await _open(VideoPlayerController.networkUrl(u), gone);
            return;
          } catch (e) {
            last = e;
          }
        }
        throw last ?? ApiError(-1, '没有能放的地址');
      } else {
        if (!await File(widget.path).exists()) throw ApiError(-1, '文件已经不在了');
        if (Plat.ios) return await _openIos(gone);
        await _open(VideoPlayerController.file(File(widget.path)), gone);
      }
    } on ApiError catch (e) {
      if (!gone()) _fail(_online ? _why(e) : e.message);
    } catch (e) {
      if (gone()) return;
      _fail(
        _online
            ? '放不了：${friendly(e)}\n（先下载好的话，没网也能看）'
            : '放不了：${friendly(e)}\n（可以在「更多」里用其它 App 打开）',
      );
    }
  }

  /// B站 自己的说法（「啥都木有」）看不明白，换成人话
  String _why(ApiError e) => e.isRiskControl
      ? '被 B站 风控了（${e.code}），过一会儿再试'
      : _ogvUrl.contains('/cheese/')
      ? '这是 B站 的课程，喵载里放不了，去 B站 看吧\n买过的能下载：我的主页 → 已购课程'
      : _ogvUrl.isNotEmpty
      ? '这是番剧、影视，喵载里放不了，去 B站 看吧\n想下载：我的主页 → 追番'
      : switch (e.code) {
          -101 => '这个视频要登录才能看',
          -404 || 62002 || 62012 => '这个视频看不了：可能已删除、下架或设了仅自己可见',
          -403 || -10403 => '这个视频你的账号看不了：可能要大会员、要付费或有地区限制',
          _ => e.message,
        };

  /// iPhone：MKV、FLV 先换成 MP4，HEVC 标错的改好；还是打不开就重新封装一次再试
  Future<void> _openIos(bool Function() gone) async {
    final f = await IosPlayable.video(widget.path);
    if (gone()) return;
    try {
      await _open(VideoPlayerController.file(File(f)), gone);
    } catch (_) {
      if (f != widget.path) rethrow;
      final again = await IosPlayable.video(widget.path, force: true);
      if (gone()) return;
      await _open(VideoPlayerController.file(File(again)), gone);
    }
  }

  /// [gone]：打开到一半人已经退出去、或者换了别的分P，就别再出声
  Future<void> _open(VideoPlayerController c, bool Function() gone) async {
    final old = _c;
    final pos = _pos;
    try {
      await c.initialize();
      // 电脑上打不开时不报错，只是没准备好：不拦住就是一块黑，备用地址也轮不到
      if (!c.value.isInitialized && !gone()) {
        throw ApiError(
          -1,
          _online ? '这个视频没打开。再试一次，还不行就先下载再看' : '这个文件打不开，可能格式不支持。用「别的 App」试试',
        );
      }
      if (gone()) {
        await c.dispose();
        return;
      }
      if (pos != null && pos > Duration.zero) {
        await c.seekTo(pos);
      } else if (_firstOpen && _startAt > 0) {
        final at = Duration(seconds: _startAt);
        // 上次已经看到最后了，这次从头来
        if (_resumed && at > c.value.duration - const Duration(seconds: 15)) {
          _resumed = false;
        } else {
          await c.seekTo(at);
        }
      }
      // 正在听的歌先停，不然两边一起响
      if (AudioHub.I.active && AudioHub.I.player.playing) {
        unawaited(AudioHub.I.player.pause());
      }
      if (_speed != 1) await c.setPlaybackSpeed(_speed);
      if (_vol != 1) await c.setVolume(_vol);
      c.addListener(_onTick);
      await c.play();
    } catch (_) {
      c.removeListener(_onTick);
      c.dispose().ignore(); // 没建起来的播放器，收拾它可能一直等不到头，别等
      rethrow;
    }
    if (gone()) {
      c.removeListener(_onTick);
      await c.dispose();
      return;
    }
    final resumed = _firstOpen && _resumed;
    _firstOpen = false;
    setState(() {
      _c = c;
      _loading = false;
      _err = '';
    });
    if (resumed) _say('接着上次的 ${mmss(_startAt)} 放');
    // 电脑版：键盘播放键管这个视频
    DeskMedia.I.video(
      c,
      title: _title,
      up: widget.video?.upName ?? '',
      cover: widget.video?.cover ?? '',
      next: _nextPart(),
    );
    await old?.dispose();
  }

  /// 现在放到哪。放到一半断掉的播放器会把位置清零，用断之前记下的
  Duration? get _pos {
    final v = _c?.value;
    return v == null || v.isInitialized ? v?.position : _seen;
  }

  Duration _seen = Duration.zero;

  /// 倍速、音量跟着走：换清晰度、换分P 都是新开一个播放器，不带过去就变回 1 倍、静音的又响了
  double _speed = 1, _vol = 1;
  void _keepKnobs() {
    final v = _c?.value;
    if (v == null || !v.isInitialized) return;
    _speed = v.playbackSpeed;
    _vol = v.volume;
  }

  /// 有下一P 时，去下一P（隔空手势用）
  VoidCallback? _nextPart() {
    final i = _pages.indexWhere((p) => p.cid == _cid);
    if (i < 0 || i + 1 >= _pages.length) return null;
    return () {
      if (mounted && !_loading) _reload(cid: _pages[i + 1].cid);
    };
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

  void _retry() {
    setState(() {
      _err = '';
      _loading = true;
    });
    _start();
  }

  void _fail(String m) {
    if (mounted) {
      setState(() {
        _err = m;
        _loading = false;
      });
      _c?.pause(); // 换清晰度没换成：旧的那份别在后面接着响
    }
  }

  void _onTick() {
    final v = _c?.value;
    if (v != null && v.hasError && !_loading && _err.isEmpty && mounted) {
      return _fail('放到一半断了，再试一次就从刚才那里接着放');
    }
    if (v != null && v.isInitialized) {
      _seen = v.position;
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

  Future<void> _reload({int? qn, int? cid}) async {
    _keepKnobs();
    if (cid == null) unawaited(_c?.pause()); // 转圈时看不见画面，旧的那份就别再响、也别再往前走
    setState(() {
      _loading = true;
      _err = '';
      if (qn != null) _qn = qn;
      if (cid != null) {
        _cid = cid;
        _startAt = 0;
        _seen = Duration.zero;
        _resumed = false;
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
      DeskMedia.I.videoGone(old);
      await old?.dispose();
    }
    await _start();
  }

  Future<void> _download() async {
    final v = widget.video!;
    final n = await downloadFlow(context, [
      _pages.length > 1 && _cid > 0 ? v.withCids([_cid]) : v,
    ]);
    if (n == null || !mounted) return;
    toast(context, '已加入 $n 个下载任务');
  }

  /// 正在看的这一P（多P 的加歌单、只听声音都按它来）
  VideoItem get _now {
    final v = widget.video!;
    return _cid > 0 ? v.withCids([_cid]) : v;
  }

  Future<void> _toPlaylist() async {
    final s = await songOfVideo(context, _now);
    if (s != null && mounted) await addToPlaylistSheet(context, [s]);
  }

  Future<void> _listen() async {
    await _c?.pause();
    if (mounted) await listenOnline(context, _now);
  }

  /// 长按视频的那份菜单。挑了别的事先停着；只是看一眼就关掉的，接着放
  Future<void> _more() async {
    final c = _c;
    final was = c != null && c.value.isPlaying;
    if (was) await c.pause();
    if (!mounted) return;
    final did = await videoMenu(
      context,
      _now,
      AiAgent.I.userMid,
      inPlayer: true,
    );
    if (was && !did && mounted && identical(c, _c)) await c.play();
  }

  Future<void> _openOnBili() async {
    final v = widget.video!;
    final e = await Native.openLink(
      _ogvUrl.isNotEmpty
          ? _ogvUrl
          : v.bvid.isEmpty
          ? 'https://www.bilibili.com/video/av${v.aid}'
          : v.webUrl,
    );
    if (e != null && mounted) toast(context, '打不开：$e');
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
          pageBuilder: (_, _, _) => _FullScreen(controller: c, title: _title),
        ),
      );
      await Win.screenFull(false);
      return;
    }
    final land = c.value.aspectRatio > 1;
    final wasTall = MediaQuery.orientationOf(context) == Orientation.portrait;
    _full++;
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
          pageBuilder: (_, _, _) => _FullScreen(controller: c, title: _title),
        ),
      );
    } finally {
      SideInset.release();
      _full--;
    }
    // iPhone 锁着竖屏时，光说「哪个方向都行」它会一直横着：先转回竖的，再放开
    if (Plat.ios && land && wasTall) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
      await SysBars.show();
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (_full > 0) return; // 这一会儿又进了全屏
    }
    await SystemChrome.setPreferredOrientations([]);
    await SysBars.show();
  }

  int _full = 0; // 正在全屏里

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
      body: LayoutBuilder(
        builder: (context, box) {
          final top = MediaQuery.paddingOf(context).top;
          final ready =
              c != null && c.value.isInitialized && c.value.aspectRatio > 0;
          final a = ready ? c.value.aspectRatio.clamp(0.5, 2.4) : 16 / 9;
          final w = box.maxWidth, h = box.maxHeight;
          // 横屏、平板、电脑：画面在左，别的在右
          if (w >= 700 && w > h * 1.15) {
            final side = (w * 0.36).clamp(280.0, 420.0);
            return Row(
              children: [
                Expanded(
                  child: ColoredBox(
                    color: Colors.black,
                    child: Padding(
                      padding: EdgeInsets.only(top: top),
                      child: _stage(context, c),
                    ),
                  ),
                ),
                SizedBox(
                  width: side,
                  child: _below(context, cs, c, src, EdgeInsets.only(top: top)),
                ),
              ],
            );
          }
          // 竖屏：画面钉在上面不跟着滚，看字幕、选分P 时一直看得见
          var vh = math.min(
            w / a,
            math.max(150.0, (h - top) * (a < 1 ? 0.58 : 0.62)),
          );
          // 放不了时要写得下原因和两个按钮，字大就高一点
          if (_err.isNotEmpty) {
            vh = math.max(vh, math.min((h - top) * 0.6, tallFor(context, 210)));
          }
          return Column(
            children: [
              ColoredBox(
                color: Colors.black,
                child: Padding(
                  padding: EdgeInsets.only(top: top),
                  child: SizedBox(
                    width: w,
                    height: vh,
                    child: _stage(context, c),
                  ),
                ),
              ),
              Expanded(child: _below(context, cs, c, src, EdgeInsets.zero)),
            ],
          );
        },
      ),
    );
  }

  Widget _backBtn(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: IconButton(
      tooltip: '返回',
      color: Colors.white,
      icon: const Icon(Icons.arrow_back_rounded),
      onPressed: () => Navigator.maybePop(context),
    ),
  );

  /// 画面那一块：加载中、放不了、正在放
  Widget _stage(BuildContext context, VideoPlayerController? c) {
    if (_err.isEmpty && !_loading && c != null) {
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: VideoStage(
          c: c,
          onFull: _fullscreen,
          leading: _backBtn(context),
          hint: _hint,
        ),
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: _err.isEmpty
                ? const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox.square(
                        dimension: 34,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(height: 12),
                      Text(
                        '正在打开…',
                        style: TextStyle(color: Colors.white70, fontSize: 13),
                      ),
                    ],
                  )
                : _oops(),
          ),
          Positioned(left: 4, top: 2, child: _backBtn(context)),
        ],
      ),
    );
  }

  /// 放不了：为什么、接下来能干什么。两个按钮钉在下面，话再长也看得见
  Widget _oops() => LayoutBuilder(
    builder: (context, box) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(top: 40),
                child: Column(
                  children: [
                    // 地方小就把位置让给字
                    if (box.maxHeight > 260) ...[
                      if (CatFood.on)
                        const ClipOval(child: CatSticker('oops', size: 84))
                      else
                        const Icon(
                          Icons.error_outline_rounded,
                          color: Colors.white70,
                          size: 32,
                        ),
                      const SizedBox(height: 10),
                    ],
                    Text(
                      _err,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        height: 1.5,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ),
          fitText(
            at: Alignment.center,
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _oopsBtn('再试一次', Icons.refresh_rounded, _retry),
                if (_online)
                  _oopsBtn('去 B站 看', Icons.open_in_new_rounded, _openOnBili),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _oopsBtn(String t, IconData i, VoidCallback f) => TextButton.icon(
    style: TextButton.styleFrom(foregroundColor: Colors.white),
    icon: Icon(i, size: 19),
    label: Text(t),
    onPressed: f,
  );

  /// 一排带字的小按钮：原来标题栏上那些都在这
  Widget _toolRow(
    BuildContext context,
    VideoPlayerController? c,
    PreviewSrc? src,
  ) {
    final sp = c?.value.playbackSpeed ?? 1.0;
    return HDrag(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (c != null)
              VideoTool(
                icon: Icons.speed_rounded,
                label: sp == 1 ? '倍速' : speedText(sp),
                tooltip: '倍速',
                on: sp != 1,
                onTap: () => _pickSpeed(context, c),
              ),
            if (_online && src != null && src.accept.length > 1)
              VideoTool(
                icon: Icons.hd_outlined,
                label: '清晰度',
                onTap: () => _pickQn(context, src),
              ),
            if (_online)
              VideoTool(
                icon: Icons.playlist_add_rounded,
                label: '加歌单',
                tooltip: '加到歌单',
                onTap: _toPlaylist,
              ),
            ListenableBuilder(
              listenable: SleepTimer.I,
              builder: (context, _) {
                final t = SleepTimer.I;
                return VideoTool(
                  icon: t.active ? Icons.bedtime : Icons.bedtime_outlined,
                  label: t.mode == SleepMode.timer
                      ? t.label.replaceAll(' 后停', '')
                      : '定时关',
                  tooltip: t.active ? '定时关闭：${t.label}' : '定时关闭',
                  on: t.active,
                  onTap: () => showSleepSheet(context),
                );
              },
            ),
            VideoTool(icon: Icons.cast_rounded, label: '投屏', onTap: _cast),
            if (_pipOk && c != null)
              VideoTool(
                icon: Icons.picture_in_picture_alt_rounded,
                label: '小窗',
                tooltip: '小窗播放',
                onTap: _pip,
              ),
            // 从现在放到的地方开始，只下一段
            if (_online)
              VideoTool(
                icon: Icons.content_cut_rounded,
                label: '剪一段',
                tooltip: '只下载其中一段',
                onTap: () {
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
            if (!_online)
              VideoTool(
                icon: Icons.open_in_new_rounded,
                label: '别的 App',
                tooltip: '用其它 App 打开',
                onTap: () => openFileExternal(context, widget.path),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickSpeed(BuildContext context, VideoPlayerController c) async {
    final s = await _choose<double>(context, '倍速', [
      for (final x in videoSpeeds) (x, speedText(x)),
    ], c.value.playbackSpeed);
    if (s != null) await c.setPlaybackSpeed(s);
  }

  Future<void> _pickQn(BuildContext context, PreviewSrc src) async {
    final q = await _choose<int>(context, '清晰度', [
      for (final (q, name) in src.accept) (q, name),
    ], _qn);
    if (q != null && q != _qn && mounted) await _reload(qn: q);
  }

  Future<T?> _choose<T>(
    BuildContext context,
    String title,
    List<(T, String)> items,
    T now,
  ) => showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (ctx) => SafeArea(
      child: SheetScroll(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: Ty.card(ctx)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (v, t) in items)
                    MzChip(t, on: v == now, onTap: () => Navigator.pop(ctx, v)),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );

  /// 画面下面（宽屏在右边）能滚的那块
  Widget _below(
    BuildContext context,
    ColorScheme cs,
    VideoPlayerController? c,
    PreviewSrc? src,
    EdgeInsets extra,
  ) {
    final z = context.mz;
    final ready = c != null && c.value.isInitialized;
    const side = EdgeInsets.symmetric(horizontal: Sp.page);
    return ListView(
      padding:
          extra +
          EdgeInsets.only(
            top: _online ? 8 : 16,
            bottom: 28 + MediaQuery.paddingOf(context).bottom,
          ),
      children: [
        Padding(
          padding: EdgeInsets.only(left: Sp.page, right: _online ? 4 : Sp.page),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                // 只有一行时和右边的「更多」对齐，下面不空一截
                child: Container(
                  constraints: BoxConstraints(minHeight: _online ? 48 : 0),
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _title,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Ty.card(context),
                  ),
                ),
              ),
              if (_online)
                IconButton(
                  tooltip: '更多',
                  icon: const Icon(Icons.more_vert_rounded),
                  onPressed: _more,
                ),
            ],
          ),
        ),
        Padding(
          padding: side + EdgeInsets.only(top: _online ? 0 : 6, bottom: 12),
          child: Text(
            _online
                ? [
                    if (widget.video!.upName.isNotEmpty) widget.video!.upName,
                    '在线看${src == null ? '' : ' ${qnLabel(src.qn)}'}',
                    if (_pages.length > 1) '共 ${_pages.length} P',
                  ].join(' · ')
                : '手机里的视频',
            style: Ty.sub(context),
          ),
        ),
        // 下载放在最上面：点进来看着喜欢就能下，不用往下翻
        if (_online)
          Padding(
            padding: side + const EdgeInsets.only(bottom: 14),
            child: Row(
              children: [
                Expanded(
                  child: MzButton(
                    _pages.length > 1 ? '下载这一P' : '下载',
                    icon: Icons.download_rounded,
                    wide: true,
                    onTap: _download,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    icon: const Icon(Icons.headphones_rounded, size: 20),
                    label: FittedBox(
                      child: Text(CatFood.cat ? '只听声音喵' : '只听声音'),
                    ),
                    onPressed: _listen,
                  ),
                ),
              ],
            ),
          ),
        _toolRow(context, c, src),
        if (_online && _lessonAsk)
          Padding(
            padding: side + const EdgeInsets.only(top: 14),
            child: MzCard(
              hue: z.study,
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '这节课快看完啦，要出一份课后小结和几道小测吗？',
                    style: TextStyle(
                      color: z.study.ink,
                      fontSize: 14.5,
                      height: 1.45,
                    ),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => setState(() => _lessonAsk = false),
                        child: const Text('不用'),
                      ),
                      const SizedBox(width: 4),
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
        // 边看边学：问、字幕点词、停下来做题
        if (ready) ...[
          const SizedBox(height: 16),
          Padding(
            padding: side,
            child: Builder(
              builder: (context) {
                final a = _learn(
                  context,
                  z.ai,
                  Icons.question_answer_outlined,
                  '边看边问',
                  '拿不准就问这一段',
                  _liveAsk,
                );
                if (!_online) return a;
                final b = _learn(
                  context,
                  z.study,
                  _subOn
                      ? Icons.subtitles_off_outlined
                      : Icons.subtitles_outlined,
                  _subOn ? '收起字幕' : '字幕 · 点词',
                  _subOn ? '不看了就收起来' : '英文单词能点开',
                  _toggleSubs,
                );
                // 字放很大时并排写不下，改成上下
                if (MediaQuery.textScalerOf(context).scale(10) > 13)
                  return Column(children: [a, const SizedBox(height: 10), b]);
                return Row(
                  children: [
                    Expanded(child: a),
                    const SizedBox(width: 10),
                    Expanded(child: b),
                  ],
                );
              },
            ),
          ),
        ],
        if (_online && ready)
          Padding(
            padding: side + const EdgeInsets.only(top: 10),
            child: MzCard(
              padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
              child: Row(
                children: [
                  Icon(Icons.quiz_outlined, size: 22, color: z.data.base),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '边看边测',
                          style: TextStyle(
                            fontSize: 14.5,
                            color: cs.onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          _lqStatus(c.value.position.inSeconds.toDouble()),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Ty.sub(context),
                        ),
                      ],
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
                  Switch(value: _lq, onChanged: (_) => _lqToggle()),
                ],
              ),
            ),
          ),
        if (_subOn && c != null)
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: c,
            builder: (_, v, _) {
              final l = _subs;
              if (l == null) {
                return Padding(
                  padding: side + const EdgeInsets.only(top: 14),
                  child: const LinearProgressIndicator(),
                );
              }
              if (l.isEmpty) {
                return Padding(
                  padding: side + const EdgeInsets.only(top: 14),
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
            padding: side + const EdgeInsets.only(top: 16),
            child: Text('在线看用的是网页小窗那档画质；下载按设置里的清晰度来。', style: Ty.sub(context)),
          ),
          if (_pages.length > 1) ...[
            MzSection(
              '分P',
              sub: '共 ${_pages.length} 个',
              padding: const EdgeInsets.fromLTRB(Sp.page, 22, Sp.page, 6),
            ),
            for (final p in _pages)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(Rd.m),
                  ),
                  selected: p.cid == _cid,
                  selectedTileColor: cs.primary.withValues(alpha: 0.10),
                  leading: p.cid == _cid
                      ? EqBars(
                          playing: c?.value.isPlaying ?? false,
                          color: cs.primary,
                        )
                      : Text(
                          '${p.page}',
                          style: TextStyle(color: cs.onSurfaceVariant),
                        ),
                  minLeadingWidth: 24,
                  title: Text(
                    p.title.isEmpty ? 'P${p.page}' : p.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(p.duration),
                  onTap: p.cid == _cid ? null : () => _reload(cid: p.cid),
                ),
              ),
          ],
        ] else if (ready)
          Padding(
            padding: side + const EdgeInsets.only(top: 18),
            child: Text(
              '双击画面左边退 10 秒，右边进 10 秒；横着划能拖进度，按住是两倍速。',
              style: Ty.sub(context),
            ),
          ),
      ],
    );
  }

  Widget _learn(
    BuildContext context,
    Hue hue,
    IconData icon,
    String title,
    String sub,
    VoidCallback f,
  ) => MzPress(
    child: MzCard(
      hue: hue,
      onTap: f,
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      child: Row(
        children: [
          Icon(icon, color: hue.base, size: 24),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: hue.ink,
                  ),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: hue.ink.withValues(alpha: 0.86),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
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

class _FullScreen extends StatefulWidget {
  final VideoPlayerController controller;
  final String title;
  const _FullScreen({required this.controller, this.title = ''});
  @override
  State<_FullScreen> createState() => _FullScreenState();
}

class _FullScreenState extends State<_FullScreen> {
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
        body: VideoStage(
          c: c,
          full: true,
          onFull: _exit,
          hint: _hint,
          bare: Native.inPip.value,
          leading: Row(
            children: [
              IconButton(
                tooltip: '返回',
                color: Colors.white,
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: _exit,
              ),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: MediaQuery.textScalerOf(
                    context,
                  ).clamp(maxScaleFactor: 1.3),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            if (Plat.desktop)
              IconButton(
                color: Colors.white,
                tooltip: _screen ? '退回窗口（F）' : '铺满屏幕（F）',
                icon: Icon(
                  _screen
                      ? Icons.close_fullscreen_rounded
                      : Icons.open_in_full_rounded,
                ),
                onPressed: _toggleScreen,
              ),
          ],
        ),
      ),
    );
  }
}
