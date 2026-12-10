import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'runner.dart';
import 'store.dart';

// 下载走 B站 html5 MP4 直链（音画合一，免合并），清晰度以 B站 实际给的为准

enum JobKind { like, coin, download }

extension JobKindName on JobKind {
  String get label => switch (this) {
        JobKind.like => '点赞',
        JobKind.coin => '投币',
        JobKind.download => '下载',
      };
}

enum JobState { waiting, running, done, skipped, failed }

class Job {
  final VideoItem v;
  final JobKind kind;
  JobState state = JobState.waiting;
  String msg = '';
  double progress = 0; // 只有下载用
  Job(this.v, this.kind);

  bool get finished =>
      state == JobState.done || state == JobState.skipped || state == JobState.failed;
}

/// 批量任务队列：点赞/投币一条队列，下载一条队列，两条各自按顺序慢慢跑
class Batch extends ChangeNotifier {
  Batch._();
  static final Batch I = Batch._();
  static final _rand = Random();

  final List<Job> jobs = [];
  bool _actRunning = false, _dlRunning = false;
  bool actPaused = false; // 被风控时自动暂停，需要手动继续
  String collecting = ''; // 正在收集视频列表时的提示
  CancelToken? _dlCancel;
  bool _stopDl = false;
  double? _money;
  DateTime _lastTick = DateTime.fromMillisecondsSinceEpoch(0);

  bool get busy => _actRunning || _dlRunning || collecting.isNotEmpty;
  int get pending => jobs.where((j) => !j.finished).length;
  int count(JobState s) => jobs.where((j) => j.state == s).length;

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

  /// 停掉所有没开始的任务（已完成的保留）
  void cancelAll() {
    for (final j in jobs) {
      if (j.state == JobState.waiting) {
        j.state = JobState.skipped;
        j.msg = '已取消';
      }
    }
    _stopDl = true;
    _dlCancel?.cancel();
    actPaused = false;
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
      }
    }
    actPaused = false;
    notifyListeners();
    _kick();
  }

  void _kick() {
    if (!_actRunning && !actPaused) _runAct();
    if (!_dlRunning) _runDl();
  }

  Job? _nextOf(bool download) {
    for (final j in jobs) {
      if (j.state == JobState.waiting && (j.kind == JobKind.download) == download) return j;
    }
    return null;
  }

  Future<void> _gap() {
    final base = Store.I.batchGapSec * 1000;
    return Future.delayed(Duration(milliseconds: base + _rand.nextInt(base ~/ 2 + 1500)));
  }

  // ---------------- 点赞 / 投币 ----------------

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
        j.state = JobState.running;
        notifyListeners();
        try {
          if (j.kind == JobKind.like) {
            await _like(j);
          } else {
            await _coin(j);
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
        if (_nextOf(false) != null && !actPaused) await _gap();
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

  // ---------------- 下载 ----------------

  static String _safeName(String s) {
    final t = s.replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_').trim();
    return t.length > 60 ? t.substring(0, 60) : t;
  }

  static String qnLabel(int qn) => switch (qn) {
        >= 120 => '4K',
        >= 116 => '1080P60',
        >= 80 => '1080P',
        >= 64 => '720P',
        >= 32 => '480P',
        _ => '360P',
      };

  Future<void> _runDl() async {
    if (_nextOf(true) == null) return;
    _dlRunning = true;
    _stopDl = false;
    notifyListeners();
    try {
      var ok = await Gal.hasPermission(toAlbum: true);
      if (!ok) ok = await Gal.requestPermission(toAlbum: true);
      if (!ok) {
        for (final j in jobs) {
          if (j.kind == JobKind.download && j.state == JobState.waiting) {
            j.state = JobState.failed;
            j.msg = '没有相册权限，去系统设置里给一下';
          }
        }
        return;
      }
      while (!_stopDl) {
        final j = _nextOf(true);
        if (j == null) break;
        j.state = JobState.running;
        j.msg = '获取地址…';
        notifyListeners();
        try {
          await _download(j);
        } on DioException catch (e) {
          j.state = e.type == DioExceptionType.cancel ? JobState.skipped : JobState.failed;
          j.msg = e.type == DioExceptionType.cancel ? '已取消' : '下载出错：${e.message ?? e.type.name}';
        } on ApiError catch (e) {
          j.state = JobState.failed;
          j.msg = '${e.message}（${e.code}）';
        } catch (e) {
          j.state = JobState.failed;
          j.msg = '出错：$e';
        }
        notifyListeners();
        if (_nextOf(true) != null && !_stopDl) await _gap();
      }
    } finally {
      _dlRunning = false;
      _dlCancel = null;
      notifyListeners();
      if (_nextOf(true) != null) Future.microtask(_runDl); // 取消后又新加的
    }
  }

  Future<void> _download(Job j) async {
    final api = BiliApi.I;
    final st = Store.I;
    final pages = await api.videoPages(j.v.aid);
    final dir = await getTemporaryDirectory();
    var qualityNote = '';
    for (var i = 0; i < pages.length; i++) {
      final (cid, part) = pages[i];
      final (url, quality) = await api.mp4Url(j.v.bvid, cid, st.dlQn);
      qualityNote = qnLabel(quality);
      final suffix = pages.length > 1 ? '_P${i + 1}${part.isEmpty ? '' : '_${_safeName(part)}'}' : '';
      final name = '${_safeName(j.v.title)}$suffix.mp4';
      final path = '${dir.path}/${j.v.bvid}_$i.mp4';
      _dlCancel = CancelToken();
      await api.download(url, path, j.v.bvid, cancel: _dlCancel, onProgress: (got, all) {
        if (all <= 0) return;
        j.progress = (i + got / all) / pages.length;
        j.msg = '${pages.length > 1 ? 'P${i + 1}/${pages.length} ' : ''}'
            '${(got / 1048576).toStringAsFixed(1)}/${(all / 1048576).toStringAsFixed(1)} MB';
        final now = DateTime.now();
        if (now.difference(_lastTick).inMilliseconds < 300) return; // 进度刷新别太频繁
        _lastTick = now;
        notifyListeners();
      });
      // 改成好认的文件名再存进相册
      final named = '${dir.path}/$name';
      final f = await File(path).rename(named);
      try {
        await Gal.putVideo(f.path, album: 'B站小助手');
      } finally {
        if (await f.exists()) await f.delete();
      }
    }
    await st.addDownload();
    await st.addLog('下载「${j.v.upName}」${j.v.title}（$qualityNote）');
    j.state = JobState.done;
    j.progress = 1;
    j.msg = '已存到相册「B站小助手」· $qualityNote${pages.length > 1 ? ' · ${pages.length}P' : ''}';
  }
}
