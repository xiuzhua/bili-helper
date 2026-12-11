import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'api.dart';
import 'native.dart';
import 'runner.dart';
import 'store.dart';

// 下载走 B站 DASH 高清流（音视频分开），下完用 FFmpeg 无损合并成 MP4（-c copy，不重新编码，不掉画质）。
// MP3 = 只下音轨，再用 LAME 转成 CBR / 44.1kHz / 立体声 / ID3v2.3，几十块的 MP3、学习机、车载都认。

enum JobKind { like, coin, video, mp3, cover, face, comment }

extension JobKindName on JobKind {
  String get label => switch (this) {
        JobKind.like => '点赞',
        JobKind.coin => '投币',
        JobKind.video => '下载视频',
        JobKind.mp3 => '下载 MP3',
        JobKind.cover => '下载封面',
        JobKind.face => '下载头像',
        JobKind.comment => '评论 @',
      };

  /// 走下载队列（可并发）还是操作队列（一个一个慢慢来）
  bool get isDownload =>
      this == JobKind.video || this == JobKind.mp3 || this == JobKind.cover || this == JobKind.face;
}

enum JobState { waiting, running, done, skipped, failed }

class Job {
  static int _seq = 0;
  final int id = ++_seq;
  final VideoItem v;
  final JobKind kind;
  JobState state = JobState.waiting;
  String msg = '';
  double progress = 0; // 只有下载用
  // 评论用
  final String text;
  final Map<String, int> at;
  // 下载完的文件（可打开 / 分享）
  final List<String> files = [];
  // 取消用
  CancelToken? cancel;
  int? ffSession;
  bool stop = false;

  Job(this.v, this.kind, {this.text = '', this.at = const {}});

  bool get finished =>
      state == JobState.done || state == JobState.skipped || state == JobState.failed;
}

class _Skip implements Exception {
  final String why;
  _Skip(this.why);
}

/// 批量任务队列：点赞 / 投币 / 评论一条队列慢慢跑；下载另一条，可同时下好几个
class Batch extends ChangeNotifier {
  Batch._();
  static final Batch I = Batch._();
  static final _rand = Random();
  static const album = 'B站小助手';

  final List<Job> jobs = [];
  bool _actRunning = false;
  int _dlWorkers = 0;
  bool actPaused = false; // 被风控时自动暂停，需要手动继续
  String collecting = ''; // 正在收集视频列表时的提示
  double? _money;
  DateTime _lastTick = DateTime.fromMillisecondsSinceEpoch(0);

  bool get busy => _actRunning || _dlWorkers > 0 || collecting.isNotEmpty;
  int get pending => jobs.where((j) => !j.finished).length;
  int count(JobState s) => jobs.where((j) => j.state == s).length;

  void _tick({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastTick).inMilliseconds < 300) return; // 进度刷新别太频繁
    _lastTick = now;
    notifyListeners();
  }

  /// 加入任务，同一个视频同一种操作不会重复排队
  int add(Iterable<VideoItem> vs, JobKind kind) {
    final exist = {
      for (final j in jobs)
        if (j.kind == kind && !j.finished) j.v.aid
    };
    var n = 0;
    for (final v in vs) {
      if (exist.add(v.aid)) {
        jobs.add(Job(v, kind));
        n++;
      }
    }
    notifyListeners();
    _kick();
    return n;
  }

  /// 一次加好几种（比如 视频 + MP3 + 封面）
  int addAll(Iterable<VideoItem> vs, Iterable<JobKind> kinds) {
    var n = 0;
    for (final k in kinds) {
      n += add(vs, k);
    }
    return n;
  }

  /// 给这些 UP 下头像
  int addFaces(Iterable<UpInfo> ups) => add(ups.map(VideoItem.faceOf), JobKind.face);

  /// 在这些视频下面各发一条评论
  int addComments(Iterable<VideoItem> vs, String text, Map<String, int> at) {
    var n = 0;
    for (final v in vs) {
      jobs.add(Job(v, JobKind.comment, text: text, at: at));
      n++;
    }
    notifyListeners();
    _kick();
    return n;
  }

  /// 用名单 @：[group] 0 = 全部人合并成一条，n = 每 n 人一条；[texts] 每条随机挑一句。
  /// 先按「人」再按「视频」交错排，同一个视频下不会连着刷好几条
  int addAt(Iterable<VideoItem> vs, List<UpInfo> ups, int group, List<String> texts) {
    if (ups.isEmpty) return 0;
    final g = group <= 0 ? ups.length : group;
    final chunks = <List<UpInfo>>[
      for (var i = 0; i < ups.length; i += g) ups.sublist(i, min(i + g, ups.length)),
    ];
    var n = 0;
    for (final c in chunks) {
      for (final v in vs) {
        final t = texts.isEmpty ? '' : texts[_rand.nextInt(texts.length)];
        jobs.add(Job(v, JobKind.comment, text: t, at: {for (final u in c) u.name: u.mid}));
        n++;
      }
    }
    notifyListeners();
    _kick();
    return n;
  }

  /// 一共会发几条评论
  static int atCount(int videos, int people, int group) =>
      videos * (group <= 0 || people == 0 ? 1 : (people + group - 1) ~/ group);

  bool _stopCollect = false;
  void stopCollect() => _stopCollect = true;

  /// 把这些 UP 的全部视频收集起来（先收集、确认后再排队）
  Future<List<VideoItem>> collect(List<UpInfo> ups) async {
    final out = <VideoItem>[];
    _stopCollect = false;
    try {
      for (var i = 0; i < ups.length; i++) {
        if (_stopCollect) break;
        final up = ups[i];
        collecting = '正在收集「${up.name}」的视频（${i + 1}/${ups.length}）';
        notifyListeners();
        final list = await VideoPager(up.mid).all(
          cancelled: () => _stopCollect,
          onProgress: (n) {
            collecting = '正在收集「${up.name}」的视频：已找到 $n 个（${i + 1}/${ups.length}）';
            notifyListeners();
          },
        );
        out.addAll(list);
        if (i < ups.length - 1) await Future.delayed(const Duration(seconds: 2));
      }
    } finally {
      collecting = '';
      notifyListeners();
    }
    return out;
  }

  void resume() {
    actPaused = false;
    notifyListeners();
    _kick();
  }

  void _abort(Job j) {
    j.stop = true;
    j.cancel?.cancel();
    final s = j.ffSession;
    if (s != null) FFmpegKit.cancel(s).catchError((_) {});
  }

  /// 取消单个任务
  void cancelJob(Job j) {
    if (j.finished) return;
    if (j.state == JobState.waiting) {
      j.state = JobState.skipped;
      j.msg = '已取消';
    } else {
      _abort(j);
    }
    notifyListeners();
  }

  /// 停掉所有没完成的任务（已完成的保留）
  void cancelAll() {
    for (final j in jobs) {
      if (j.state == JobState.waiting) {
        j.state = JobState.skipped;
        j.msg = '已取消';
      } else if (j.state == JobState.running) {
        _abort(j);
      }
    }
    actPaused = false;
    notifyListeners();
  }

  /// 任务里的文件被用户删掉了
  void filesDeleted(Job j) {
    j.files.clear();
    j.msg = '文件已删除';
    notifyListeners();
  }

  void clearFinished() {
    jobs.removeWhere((j) => j.finished);
    notifyListeners();
  }

  void retryFailed() {
    for (final j in jobs) {
      if (j.state == JobState.failed) {
        j.state = JobState.waiting;
        j.msg = '';
        j.progress = 0;
        j.stop = false;
        j.files.clear();
      }
    }
    actPaused = false;
    notifyListeners();
    _kick();
  }

  void _kick() {
    if (!_actRunning && !actPaused) _runAct();
    final want = Store.I.dlConcurrency.clamp(1, 6);
    var waiting = jobs.where((j) => j.state == JobState.waiting && j.kind.isDownload).length;
    while (_dlWorkers < want && waiting > 0) {
      _dlWorkers++;
      waiting--;
      _dlWorker();
    }
  }

  Job? _nextOf(bool download) {
    for (final j in jobs) {
      if (j.state == JobState.waiting && j.kind.isDownload == download) return j;
    }
    return null;
  }

  Future<void> _gap(Job next) {
    var sec = Store.I.batchGapSec;
    if (next.kind == JobKind.comment) sec = max(sec, Store.I.atGapSec);
    final base = sec * 1000;
    return Future.delayed(Duration(milliseconds: base + _rand.nextInt(base ~/ 2 + 1500)));
  }

  // ---------------- 点赞 / 投币 / 评论 ----------------

  Future<void> _runAct() async {
    _actRunning = true;
    _money = null;
    notifyListeners();
    try {
      while (!actPaused) {
        final j = _nextOf(false);
        if (j == null) break;
        while (Runner.running) {
          await Future.delayed(const Duration(seconds: 2)); // 别和自动巡检抢
        }
        if (j.state != JobState.waiting) continue; // 等的时候被取消了
        j.state = JobState.running;
        notifyListeners();
        try {
          switch (j.kind) {
            case JobKind.like:
              await _like(j);
            case JobKind.coin:
              await _coin(j);
            case JobKind.comment:
              await _comment(j);
            default:
              break;
          }
        } on ApiError catch (e) {
          j.state = JobState.failed;
          j.msg = '${e.message}（${e.code}）';
          if (e.isRiskControl) {
            actPaused = true;
            j.msg = '被 B站风控拦了（${e.code}），已暂停，过一阵再点继续';
          }
        } catch (e) {
          j.state = JobState.failed;
          j.msg = '网络错误：$e';
        }
        notifyListeners();
        final next = _nextOf(false);
        if (next != null && !actPaused) await _gap(next);
      }
    } finally {
      _actRunning = false;
      notifyListeners();
      if (!actPaused && _nextOf(false) != null) Future.microtask(_runAct);
    }
  }

  Future<void> _like(Job j) async {
    final api = BiliApi.I;
    final (liked, _) = await api.relation(j.v.aid);
    if (liked) {
      j.state = JobState.skipped;
      j.msg = '之前已赞过';
      return;
    }
    await Future.delayed(Duration(milliseconds: 800 + _rand.nextInt(1200)));
    await api.like(j.v.aid);
    await Store.I.addLike();
    await Store.I.addLog('批量点赞「${j.v.upName}」${j.v.title}');
    j.state = JobState.done;
    j.msg = '已点赞';
  }

  Future<void> _coin(Job j) async {
    final api = BiliApi.I;
    final st = Store.I;
    _money ??= (await api.nav()).money;
    final spare = _money!.floor() - st.coinReserve;
    if (spare <= 0) {
      j.state = JobState.skipped;
      j.msg = st.coinReserve > 0 ? '硬币不够（保留 ${st.coinReserve} 个）' : '硬币不够';
      return;
    }
    final (_, coinCount) = await api.relation(j.v.aid);
    var target = st.coinPerVideo >= 2 ? 2 : 1;
    if (target == 2 && coinCount < 2) {
      final (_, _, original) = await api.videoView(j.v.aid);
      if (!original) target = 1;
    }
    final n = min(target - coinCount, spare);
    if (n <= 0) {
      j.state = JobState.skipped;
      j.msg = '之前已投过 $coinCount 个';
      return;
    }
    await Future.delayed(Duration(milliseconds: 800 + _rand.nextInt(1200)));
    await api.coin(j.v.aid, multiply: n);
    _money = _money! - n;
    await st.addCoinManual(n);
    await st.addLog('批量投币 ×$n「${j.v.upName}」${j.v.title}');
    j.state = JobState.done;
    j.msg = '已投 $n 个币';
  }

  Future<void> _comment(Job j) async {
    // 「@名字 」后面必须跟一个空格，B站 才认得出是 @
    final ats = j.at.keys.map((n) => '@$n ').join();
    final msg = j.text.trim().isEmpty ? ats : '$ats${j.text.trim()}';
    await Future.delayed(Duration(milliseconds: 1000 + _rand.nextInt(1500)));
    await BiliApi.I.replyAdd(j.v.aid, j.v.bvid, msg, j.at);
    await Store.I.addLog('评论「${j.v.upName}」${j.v.title}：$msg');
    j.state = JobState.done;
    j.msg = '已发：$msg';
  }

  // ---------------- 下载 ----------------

  static String safeName(String s, {int maxLen = 80}) {
    final t = s
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final out = t.length > maxLen ? t.substring(0, maxLen) : t;
    return out.isEmpty ? 'untitled' : out;
  }

  static String _baseName(VideoItem v) {
    final st = Store.I;
    return switch (st.dlNaming) {
      0 => safeName(v.title),
      2 => safeName('${v.title} [${v.bvid}]'),
      _ => safeName(v.upName.isEmpty ? v.title : '${v.upName} - ${v.title}'),
    };
  }

  static String _sub(JobKind k) => switch (k) {
        JobKind.video => '视频',
        JobKind.mp3 => '音乐',
        JobKind.cover => '封面',
        JobKind.face => '头像',
        _ => '',
      };

  /// 内部存储根目录（/storage/emulated/0）
  static Future<String> _sdRoot() async {
    final ext = await getExternalStorageDirectory();
    final p = ext?.path ?? '/storage/emulated/0/Android';
    final i = p.indexOf('/Android/');
    return i > 0 ? p.substring(0, i) : '/storage/emulated/0';
  }

  /// 这个任务的成品放哪个文件夹。
  /// 默认放系统的「影片 / 音乐 / 图片」文件夹，相册和音乐 App 都能看到，也能在本 App 里直接打开 / 分享
  static Future<String> destDir(JobKind k) async {
    final st = Store.I;
    if (st.dlDir.isNotEmpty) {
      return st.dlSubDirs ? '${st.dlDir}/${_sub(k)}' : st.dlDir;
    }
    final root = await _sdRoot();
    return switch (k) {
      JobKind.video => '$root/Movies/$album',
      JobKind.mp3 => '$root/Music/$album',
      JobKind.face => '$root/Pictures/$album/头像',
      _ => '$root/Pictures/$album/封面',
    };
  }

  /// 给人看的位置
  static Future<String> prettyDir(String dir) async => dir.replaceFirst(await _sdRoot(), '手机存储');

  /// 往某个文件夹写东西前确认有权限：先试写；不行就要「存储」权限，再不行要「所有文件访问」。
  /// 同时下好几个时只弹一次权限框
  static final Map<String, Future<bool>> _writable = {};
  /// [ext]：安卓 11+ 的 Music / Movies / Pictures 只收对应类型的文件，试写时要用同类扩展名
  static Future<bool> ensureWritable(String dir, {String ext = 'mp4', bool ask = true}) async {
    final f = _writable[dir] ??= _checkWritable(dir, ext, ask);
    final ok = await f;
    if (!ok) _writable.remove(dir); // 下次再问
    return ok;
  }

  static Future<bool> _checkWritable(String dir, String ext, bool ask) async {
    Future<bool> probe() async {
      try {
        await Directory(dir).create(recursive: true);
        final f = File('$dir/bili_probe_${DateTime.now().microsecondsSinceEpoch}.$ext');
        await f.writeAsString('ok');
        await f.delete();
        return true;
      } catch (_) {
        return false;
      }
    }

    if (await probe()) return true;
    if (!ask) return false;
    try {
      if (!(await Permission.storage.isGranted)) await Permission.storage.request();
      if (await probe()) return true;
      if (!(await Permission.manageExternalStorage.isGranted)) {
        await Permission.manageExternalStorage.request(); // 会跳到系统设置页
      }
    } catch (_) {}
    return probe();
  }

  Future<void> _dlWorker() async {
    try {
      while (true) {
        final j = _nextOf(true);
        if (j == null) break;
        j.state = JobState.running;
        j.msg = '准备中…';
        j.stop = false;
        notifyListeners();
        try {
          switch (j.kind) {
            case JobKind.video:
              await _video(j);
            case JobKind.mp3:
              await _mp3(j);
            case JobKind.cover:
            case JobKind.face:
              await _image(j);
            default:
              break;
          }
        } on _Skip catch (e) {
          j.state = JobState.skipped;
          j.msg = e.why;
        } on DioException catch (e) {
          final c = e.type == DioExceptionType.cancel || j.stop;
          j.state = c ? JobState.skipped : JobState.failed;
          j.msg = c ? '已取消' : '下载出错：${e.message ?? e.type.name}';
        } on ApiError catch (e) {
          j.state = j.stop ? JobState.skipped : JobState.failed;
          j.msg = j.stop ? '已取消' : '${e.message}（${e.code}）';
        } catch (e) {
          j.state = j.stop ? JobState.skipped : JobState.failed;
          j.msg = j.stop ? '已取消' : '出错：$e';
        } finally {
          j.cancel = null;
          j.ffSession = null;
        }
        _tick(force: true);
        // 图片很快，不用等；视频 / MP3 之间稍微歇一下
        if (_nextOf(true) != null && (j.kind == JobKind.video || j.kind == JobKind.mp3)) {
          await Future.delayed(Duration(milliseconds: 800 + _rand.nextInt(1200)));
        }
      }
    } finally {
      _dlWorkers--;
      notifyListeners();
      if (_nextOf(true) != null) _kick(); // 中途又新加的
    }
  }

  /// 每个分 P：[(cid, 文件名后缀)]
  Future<List<(int, String)>> _parts(Job j) async {
    final pages = await BiliApi.I.videoPages(j.v.aid);
    final use = Store.I.dlAllParts ? pages : pages.take(1).toList();
    return [
      for (var i = 0; i < use.length; i++)
        (
          use[i].$1,
          pages.length > 1 && Store.I.dlAllParts
              ? ' P${i + 1}${use[i].$2.isEmpty ? '' : ' ${safeName(use[i].$2, maxLen: 40)}'}'
              : '',
        ),
    ];
  }

  /// 下载一个文件并刷新进度；[from, to] 是这一步在整个任务里占的进度区间
  Future<void> _fetch(Job j, List<String> urls, String path, double from, double to,
      String prefix) async {
    j.cancel = CancelToken();
    await BiliApi.I.fetch(urls, path, cancel: j.cancel, onProgress: (got, all) {
      if (all <= 0) {
        j.msg = '$prefix${(got / 1048576).toStringAsFixed(1)} MB';
      } else {
        j.progress = from + (to - from) * got / all;
        j.msg = '$prefix${(got / 1048576).toStringAsFixed(1)}/${(all / 1048576).toStringAsFixed(1)} MB';
      }
      _tick();
    });
    if (j.stop) throw DioException(requestOptions: RequestOptions(), type: DioExceptionType.cancel);
  }

  Future<void> _ffmpeg(Job j, List<String> args) async {
    // 异步执行（不卡界面），结束时回调；取消时 _abort 会调 FFmpegKit.cancel(sessionId)
    final done = Completer<void>();
    final s = await FFmpegKit.executeWithArgumentsAsync(
      ['-hide_banner', '-loglevel', 'error', ...args],
      (_) {
        if (!done.isCompleted) done.complete();
      },
    );
    j.ffSession = s.getSessionId();
    if (j.stop) await FFmpegKit.cancel(j.ffSession);
    await done.future;
    final rc = await s.getReturnCode();
    if (ReturnCode.isSuccess(rc)) return;
    if (ReturnCode.isCancel(rc) || j.stop) {
      throw DioException(requestOptions: RequestOptions(), type: DioExceptionType.cancel);
    }
    final log = (await s.getAllLogsAsString()) ?? '';
    final tail = log.trim().split('\n').where((l) => l.trim().isNotEmpty).toList();
    throw ApiError(rc?.getValue() ?? -1, 'FFmpeg 处理失败：${tail.isEmpty ? '' : tail.last}');
  }

  /// 成品交付：移到目标文件夹，记下路径，通知相册 / 音乐扫描。返回给用户看的位置说明
  Future<String> _deliver(Job j, File tmp, String name, String dir) async {
    final target = File('$dir/$name');
    if (await target.exists()) await target.delete();
    try {
      await tmp.rename(target.path);
    } catch (_) {
      await tmp.copy(target.path); // 跨分区不能 rename
      await tmp.delete();
    }
    j.files.add(target.path);
    await Native.scan([target.path]);
    return prettyDir(dir);
  }

  Future<String> _prepare(JobKind k) async {
    final dir = await destDir(k);
    final ext = switch (k) { JobKind.mp3 => 'mp3', JobKind.video => 'mp4', _ => 'jpg' };
    if (!await ensureWritable(dir, ext: ext)) {
      throw ApiError(-1, '写不进 ${dir.split('/').last}：去系统设置给本 App「存储 / 所有文件访问」权限，或在设置里换个目录');
    }
    return dir;
  }

  /// 下载完成后存一条记录（App 重开也能在「已下载」里找到）
  Future<void> _record(Job j, String label) async {
    if (j.files.isEmpty) return;
    await Store.I.addDlRecord(DlRecord(
      id: '${DateTime.now().microsecondsSinceEpoch}_${j.id}',
      kind: j.kind.name,
      title: j.v.title,
      upName: j.v.upName,
      cover: j.v.cover,
      label: label,
      paths: List.of(j.files),
      ts: DateTime.now().millisecondsSinceEpoch,
    ));
  }

  Future<void> _video(Job j) async {
    final api = BiliApi.I;
    final st = Store.I;
    final dir = await _prepare(JobKind.video);
    final tmp = (await getTemporaryDirectory()).path;
    final parts = await _parts(j);
    final base = _baseName(j.v);
    var label = '';
    var saved = 0;
    var where = '';
    for (var i = 0; i < parts.length; i++) {
      final (cid, suffix) = parts[i];
      final name = '$base$suffix.mp4';
      if (st.dlSkipExist && await File('$dir/$name').exists()) {
        j.files.add('$dir/$name');
        continue;
      }
      final p0 = i / parts.length, span = 1 / parts.length;
      final pre = parts.length > 1 ? 'P${i + 1}/${parts.length} ' : '';
      j.msg = '$pre获取地址…';
      _tick(force: true);
      final pick = await api.playPick(j.v.bvid, cid, st.dlQn, codec: st.dlCodec, hiRes: st.dlHiRes);
      label = pick.label;
      final out = '$tmp/dl${j.id}_$i.mp4';
      final tmps = <String>[];
      try {
        if (pick.isDash) {
          final vPath = '$tmp/dl${j.id}_${i}_v.m4s';
          final aPath = '$tmp/dl${j.id}_${i}_a.m4s';
          tmps.addAll([vPath, aPath]);
          await _fetch(j, pick.videoUrls, vPath, p0, p0 + span * 0.82, '$pre画面 ');
          final hasAudio = pick.audioUrls.isNotEmpty;
          if (hasAudio) {
            await _fetch(j, pick.audioUrls, aPath, p0 + span * 0.82, p0 + span * 0.95, '$pre声音 ');
          }
          j.msg = '$pre合并中…';
          _tick(force: true);
          await _ffmpeg(j, [
            '-y',
            '-i', vPath,
            if (hasAudio) ...['-i', aPath],
            '-map', '0:v:0',
            if (hasAudio) ...['-map', '1:a:0'],
            '-c', 'copy',
            if (pick.isFlac) ...['-strict', '-2'],
            '-movflags', '+faststart',
            out,
          ]);
        } else {
          // 老式分段：逐段下完再拼起来
          final segs = <String>[];
          for (var s = 0; s < pick.segments.length; s++) {
            final sp = '$tmp/dl${j.id}_${i}_s$s.flv';
            segs.add(sp);
            tmps.add(sp);
            final a = p0 + span * 0.9 * s / pick.segments.length;
            final b = p0 + span * 0.9 * (s + 1) / pick.segments.length;
            await _fetch(j, pick.segments[s], sp, a, b, '$pre第 ${s + 1}/${pick.segments.length} 段 ');
          }
          final list = '$tmp/dl${j.id}_$i.txt';
          tmps.add(list);
          await File(list).writeAsString(segs.map((p) => "file '$p'").join('\n'));
          j.msg = '$pre拼接中…';
          _tick(force: true);
          await _ffmpeg(j, ['-y', '-f', 'concat', '-safe', '0', '-i', list, '-c', 'copy', '-movflags', '+faststart', out]);
        }
        where = await _deliver(j, File(out), name, dir);
        saved++;
      } finally {
        for (final t in [...tmps, out]) {
          try {
            final f = File(t);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }
    if (saved == 0) throw _Skip('文件已存在，跳过（点一下可打开）');
    await st.addDownload();
    await _record(j, label);
    await st.addLog('下载视频「${j.v.upName}」${j.v.title}（$label）');
    j.state = JobState.done;
    j.progress = 1;
    j.msg = '$label · 已存到$where${parts.length > 1 ? ' · $saved 个分P' : ''}';
  }

  Future<void> _mp3(Job j) async {
    final api = BiliApi.I;
    final st = Store.I;
    final dir = await _prepare(JobKind.mp3); // MP3 一定有文件夹
    final tmp = (await getTemporaryDirectory()).path;
    final parts = await _parts(j);
    final base = _baseName(j.v);
    final kbps = st.mp3Kbps;
    var saved = 0;
    var where = '';
    for (var i = 0; i < parts.length; i++) {
      final (cid, suffix) = parts[i];
      final name = '$base$suffix.mp3';
      if (st.dlSkipExist && await File('$dir/$name').exists()) {
        j.files.add('$dir/$name');
        continue;
      }
      final p0 = i / parts.length, span = 1 / parts.length;
      final pre = parts.length > 1 ? 'P${i + 1}/${parts.length} ' : '';
      j.msg = '$pre获取地址…';
      _tick(force: true);
      final pick = await api.audioPick(j.v.bvid, cid);
      final src = '$tmp/mp3${j.id}_$i.m4s';
      final out = '$tmp/mp3${j.id}_$i.mp3';
      try {
        if (pick.isDash) {
          if (pick.audioUrls.isEmpty) throw ApiError(-1, '这个视频没有音轨');
          await _fetch(j, pick.audioUrls, src, p0, p0 + span * 0.7, '$pre');
        } else {
          if (pick.segments.length != 1) throw ApiError(-1, '这个老视频是分段格式，暂不支持转 MP3');
          await _fetch(j, pick.segments.first, src, p0, p0 + span * 0.7, '$pre');
        }
        j.msg = '$pre转 MP3 中…';
        j.progress = p0 + span * 0.75;
        _tick(force: true);
        final title = suffix.isEmpty ? j.v.title : '${j.v.title}$suffix';
        await _ffmpeg(j, [
          '-y',
          '-i', src,
          '-vn', '-sn', '-dn',
          '-map_metadata', '-1',
          '-c:a', 'libmp3lame',
          '-b:a', '${kbps}k', // 固定码率（CBR），老设备最稳
          '-ar', '44100', // 44.1kHz：所有 MP3 设备都支持
          '-ac', '2',
          '-id3v2_version', '3', // ID3v2.3：老设备认得，中文标题不乱码
          '-metadata', 'title=$title',
          '-metadata', 'artist=${j.v.upName}',
          '-metadata', 'album=$album',
          out,
        ]);
        where = await _deliver(j, File(out), name, dir);
        saved++;
      } finally {
        for (final t in [src, out]) {
          try {
            final f = File(t);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
    }
    if (saved == 0) throw _Skip('文件已存在，跳过（点一下可打开）');
    await st.addDownload();
    await _record(j, 'MP3 ${kbps}kbps');
    await st.addLog('下载 MP3「${j.v.upName}」${j.v.title}（${kbps}kbps）');
    j.state = JobState.done;
    j.progress = 1;
    j.msg = 'MP3 ${kbps}kbps · 已存到$where${parts.length > 1 ? ' · $saved 个分P' : ''}';
  }

  Future<void> _image(Job j) async {
    final st = Store.I;
    final url = BiliApi.rawImg(j.v.cover);
    if (url.isEmpty) throw ApiError(-1, '没有图片地址');
    final dir = await _prepare(j.kind);
    var ext = url.split('?').first.split('.').last.toLowerCase();
    if (!['jpg', 'jpeg', 'png', 'gif', 'webp'].contains(ext)) ext = 'jpg';
    final base = j.kind == JobKind.face
        ? safeName('${j.v.upName}_${j.v.upMid}')
        : _baseName(j.v);
    final name = '$base.$ext';
    if (st.dlSkipExist && await File('$dir/$name').exists()) {
      j.files.add('$dir/$name');
      throw _Skip('文件已存在，跳过（点一下可打开）');
    }
    final tmp = '${(await getTemporaryDirectory()).path}/img${j.id}.$ext';
    try {
      await _fetch(j, [url], tmp, 0, 0.95, '');
      final where = await _deliver(j, File(tmp), name, dir);
      await _record(j, '原图');
      j.state = JobState.done;
      j.progress = 1;
      j.msg = '原图已存到$where';
    } finally {
      final f = File(tmp);
      if (await f.exists()) await f.delete();
    }
  }
}
