import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'ai.dart';
import 'ai_text.dart';
import 'api.dart';
import 'clip.dart';
import 'danmaku.dart';
import 'dl_meta.dart';
import 'dl_recover.dart';
import 'ff.dart';
import 'ios_home.dart';
import 'ios_life.dart';
import 'ios_mp4.dart';
import 'plat.dart';
import 'dl_rules.dart';
import 'dl_guard.dart';
import 'fastdl.dart';
import 'login_watch.dart';
import 'keep.dart';
import 'local_songs.dart';
import 'media.dart' show isAudioPath;
import 'native.dart';
import 'online.dart';
import 'runner.dart';
import 'store.dart';
import 'subs_bilingual.dart';
import 'transcode.dart';
import 'up_rules.dart';

// 下载走 B站 DASH 高清流（音视频分开），下完用 FFmpeg 无损合并成 MP4（-c copy，不重新编码，不掉画质）。
// MP3 = 只下音轨，再用 LAME 转成 CBR / 44.1kHz / 立体声 / ID3v2.3，几十块的 MP3、学习机、车载都认。

enum JobKind {
  like,
  coin,
  video,
  mp3,
  cover,
  face,
  comment,
  subtitle,
  dynImg,
  danmaku,
}

extension JobKindName on JobKind {
  String get label => switch (this) {
    JobKind.like => '点赞',
    JobKind.coin => '投币',
    JobKind.video => '下载视频',
    JobKind.mp3 => '下载 MP3',
    JobKind.cover => '下载封面',
    JobKind.face => '下载头像',
    JobKind.comment => '评论 @',
    JobKind.subtitle => '下载字幕',
    JobKind.dynImg => '动态原图',
    JobKind.danmaku => '下载弹幕',
  };

  /// 走下载队列（可并发）还是操作队列（一个一个慢慢来）
  bool get isDownload =>
      this == JobKind.video ||
      this == JobKind.mp3 ||
      this == JobKind.cover ||
      this == JobKind.face ||
      this == JobKind.subtitle ||
      this == JobKind.danmaku ||
      this == JobKind.dynImg;
}

/// paused：下载暂停了 / 上次 App 被杀没下完，半成品还在，点「继续」接着下
enum JobState { waiting, running, done, skipped, failed, paused }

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
  FfTask? ffSession;
  final Set<FfTask> ffMore = {}; // v1.2.0：分段并行转码时同时跑的其它 FFmpeg
  bool stop = false;
  bool pause = false; // 停下来是因为「暂停」：保留半成品
  FastDownloader? dl; // 正在用的分段下载器（显示网速用）
  int tries = 0; // 已经自动重试了几次
  bool mergeRedl = false; // v1.5.2：因为合并失败已经整个重下过一次了
  DateTime? retryAt; // 等到这个时间再自动重试
  bool waitNet = false; // 没网才停下的：网一通自己接着下
  int slept = 0; // iPhone：切出去被系统停过几次（不算失败）

  /// 在等自动重试（还没到点）
  bool get backingOff =>
      state == JobState.waiting && (retryAt?.isAfter(DateTime.now()) ?? false);

  /// v1.5：这个任务自己的清晰度（0 = 按设置里的），一次下好几个清晰度时用
  final int qn;

  /// v1.5：只要音频时存成什么（'' = 按设置里的；'mp3' / 'm4a'）
  final String afmt;

  /// v1.5：一次挑了好几个清晰度 / 格式时，文件名后面加「 [720P]」「 [M4A]」免得互相覆盖
  final bool tagName;

  /// v1.5：只下载其中一段（秒）。[clipTo] 为 0 = 整个视频
  final double clipFrom;
  final double clipTo;
  bool get isClip => kind == JobKind.video && clipTo > clipFrom;

  Job(
    this.v,
    this.kind, {
    this.text = '',
    this.at = const {},
    this.qn = 0,
    this.afmt = '',
    this.tagName = false,
    this.clipFrom = 0,
    this.clipTo = 0,
  });

  /// 文件名后面加的「 [720P]」
  String get nameTag {
    final c = isClip ? clipTag(clipFrom, clipTo) : '';
    if (!tagName) return c;
    if (kind == JobKind.video && qn > 0) return ' [${qnLabel(qn)}]$c';
    if (kind == JobKind.mp3 && afmt.isNotEmpty)
      return ' [${afmt.toUpperCase()}]';
    return '';
  }

  /// 清晰度 / 格式也算进「同一个任务」和半成品前缀里
  String get _variant =>
      '${qn > 0 ? 'q$qn' : ''}${afmt.isEmpty ? '' : afmt}${isClip ? 'c${clipFrom.round()}-${clipTo.round()}' : ''}';

  bool get finished =>
      state == JobState.done ||
      state == JobState.skipped ||
      state == JobState.failed;

  /// 半成品文件名前缀（在 dl_parts 目录里），同一个视频同一种下载每次都一样，才能断点续传
  /// 挑过分P的另起一个前缀，免得和「整个视频」的任务互删半成品
  String get partPrefix =>
      '${kind.name}_${v.aid}${v.cids.isEmpty ? '' : 'p${_fnv(v.partKey)}'}${_variant.isEmpty ? '' : '_$_variant'}_';

  /// 和 VideoItem.partKey 一起用来判断「同一个任务」
  String get key =>
      '${kind.name}|${v.aid}|${v.partKey}${_variant.isEmpty ? '' : '|$_variant'}';

  /// 稳定的短哈希（String.hashCode 不保证跨版本一致，续传要靠它找回半成品）
  static String _fnv(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(36);
  }

  Map<String, dynamic> toJson() => {
    'k': kind.name,
    'v': v.toJson(),
    if (qn > 0) 'qn': qn,
    if (afmt.isNotEmpty) 'af': afmt,
    if (tagName) 'tag': true,
    if (isClip) 'cf': clipFrom,
    if (isClip) 'ct': clipTo,
  };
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

  // ---------------- 没下完的任务落盘（App 被杀 / 重启后接着下） ----------------
  String _savedSig = '';

  @override
  void notifyListeners() {
    _persist();
    super.notifyListeners();
  }

  /// v1.3：退出前强制写一次（link-downloader v2.5.6：退出时下载列表被旧状态覆盖）
  void flush() {
    _savedSig = '';
    _persist();
  }

  /// 下载任务的集合或状态变了才写一次（进度变化不写，免得狂写磁盘）
  void _persist() {
    final live = [
      for (final j in jobs)
        if (j.kind.isDownload && !j.finished) j,
    ];
    final sig = live.map((j) => '${j.id}:${j.state.index}').join(',');
    if (sig == _savedSig) return;
    _savedSig = sig;
    Store.I.setPendingJobs([for (final j in live) j.toJson()]);
  }

  /// App 启动时调用：把上次没下完的下载恢复成「已暂停」
  Future<void> restore() async {
    DlGuard.sink ??= (l) => unawaited(Store.I.addLog(l));
    IosLife.I.start();
    for (final m in Store.I.pendingJobs) {
      try {
        final k = JobKind.values.byName('${m['k']}');
        if (!k.isDownload) continue;
        final v = VideoItem.fromJson(m['v'] as Map<String, dynamic>);
        final q = m['qn'];
        final nj = Job(
          v,
          k,
          qn: q is num ? q.toInt() : 0,
          afmt: '${m['af'] ?? ''}',
          tagName: m['tag'] == true,
          clipFrom: (m['cf'] as num?)?.toDouble() ?? 0,
          clipTo: (m['ct'] as num?)?.toDouble() ?? 0,
        );
        if (jobs.any((j) => j.key == nj.key && !j.finished)) continue;
        jobs.add(
          nj
            ..state = JobState.paused
            ..msg = '上次没下完，点「继续」接着下',
        );
      } catch (e) {
        DlGuard.warn('恢复上次没下完的任务', e);
        Keep.put('pendingJobs', jsonEncode([m])); // 这一条先留着，别跟着丢了
      }
    }
    notifyListeners();
    _sweepParts();
  }

  /// 暂停所有下载（进行中的保留半成品）
  void pauseDownloads() {
    for (final j in jobs) {
      if (!j.kind.isDownload) continue;
      if (j.state == JobState.waiting) {
        j.state = JobState.paused;
        j.msg = '已暂停';
      } else if (j.state == JobState.running) {
        j.pause = true;
        _abort(j);
      }
    }
    notifyListeners();
  }

  /// v1.5：换到手机流量时停下载（等 Wi-Fi）。返回停了哪些（回到 Wi-Fi 时只接着下这些）
  Set<int> pauseForNet(String why) {
    final ids = <int>{};
    for (final j in jobs) {
      if (!j.kind.isDownload) continue;
      if (j.state == JobState.waiting) {
        j.state = JobState.paused;
        j.msg = why;
        ids.add(j.id);
      } else if (j.state == JobState.running) {
        j.pause = true;
        _abort(j);
        ids.add(j.id);
      }
    }
    if (ids.isNotEmpty) notifyListeners();
    return ids;
  }

  /// v1.5：接着下这几个（之前因为流量停下的）
  void resumeIds(Set<int> ids) {
    var n = 0;
    for (final j in jobs) {
      if (ids.contains(j.id) && j.state == JobState.paused) {
        j.state = JobState.waiting;
        j.msg = '';
        j.stop = false;
        j.pause = false;
        j.retryAt = null;
        n++;
      }
    }
    if (n == 0) return;
    notifyListeners();
    _kick();
  }

  /// 网又通了：没网停下的接着下，正等着重试的也不用等了。
  /// [soon]：只管本来 10 秒内就要重试的；等得久的多半是被 B站 限流，提前去问只会更糟
  void netBack({bool soon = false}) {
    final by = DateTime.now().add(const Duration(seconds: 10));
    var n = 0;
    for (final j in jobs) {
      if (!j.kind.isDownload) continue;
      if (j.state == JobState.paused && j.waitNet) {
        j.state = JobState.waiting;
        j.msg = '';
        j.stop = false;
        j.pause = false;
        j.tries = 0;
        j.retryAt = null;
        n++;
      } else if (j.backingOff && (!soon || j.retryAt!.isBefore(by))) {
        j.retryAt = null;
        n++;
      }
      j.waitNet = false;
    }
    if (n == 0) return;
    notifyListeners();
    _kick();
  }

  /// iPhone 从外面切回来：再跟系统要一次「切出去后多跑一会儿」，断掉的马上接着下
  void iosBack({bool online = true}) {
    if (_svcOn) unawaited(Native.svcStart('喵载', '正在下载'));
    if (online) netBack(soon: true);
  }

  /// 有没有在下 / 等着下的（不算暂停的）
  bool get downloading => jobs.any(
    (j) =>
        j.kind.isDownload &&
        (j.state == JobState.waiting || j.state == JobState.running),
  );

  /// 继续所有暂停的下载
  void resumePaused() {
    for (final j in jobs) {
      if (j.state == JobState.paused) {
        j.state = JobState.waiting;
        j.msg = '';
        j.stop = false;
        j.pause = false;
        j.retryAt = null;
      }
    }
    notifyListeners();
    _kick();
  }

  // ---------------- 后台运行：前台服务 + 通知栏进度 ----------------
  bool _svcOn = false;
  Timer? _svcTimer;
  int _sessOk = 0, _sessFail = 0;
  String _sessLast = '';

  Future<void> _svcBegin() async {
    // iPhone：不要通知也得跟系统说一声，切出去才能多跑半分钟
    if (_svcOn || !Store.I.dlNotify && !Plat.ios) return;
    _svcOn = true;
    _sessOk = 0;
    _sessFail = 0;
    _sessLast = '';
    // 电脑版：任务栏图标上显示进度，全下完弹提醒，不用要权限
    if (!Plat.desktop && Store.I.dlNotify) {
      try {
        // 安卓 13+ 发通知要权限；不给也能下载，只是看不到通知栏进度
        if (await Permission.notification.isDenied)
          await Permission.notification.request();
      } catch (e) {
        DlGuard.warn('请求通知权限', e);
      }
    }
    if (!_svcOn) return;
    final err = await Native.svcStart('喵载', '准备中…');
    if (err != null) await Store.I.addLog('后台服务没启动（下载照常，切后台可能被系统停掉）：$err');
    _svcTimer?.cancel();
    _svcTimer = Timer.periodic(const Duration(seconds: 1), (_) => _svcPing());
  }

  void _svcPing() {
    if (!_actRunning && _dlWorkers == 0 && !_retryPending) {
      _svcEnd();
      return;
    }
    final run = jobs.where((j) => j.state == JobState.running).toList();
    final wait = jobs.where((j) => j.state == JobState.waiting).length;
    final dls = run.where((j) => j.kind.isDownload).toList();
    final title = dls.isNotEmpty
        ? '正在下载 ${dls.length} 个${wait > 0 ? ' · 还有 $wait 个排队' : ''}'
        : '批量操作中${wait > 0 ? ' · 还剩 $wait 个' : ''}';
    final first = dls.isNotEmpty ? dls.first : (run.isEmpty ? null : run.first);
    if (run.isEmpty && _retryPending) {
      Native.svcUpdate('等待自动重试', '网络不好，过一会儿自动接着下', -1);
      return;
    }
    final text = first == null ? '' : '${first.v.title}  ${first.msg}';
    final pct = dls.isEmpty
        ? -1
        : (dls.fold<double>(0, (a, j) => a + j.progress) / dls.length * 100)
              .round();
    Native.svcUpdate(title, text, pct);
  }

  void _svcEnd() {
    _svcTimer?.cancel();
    _svcTimer = null;
    if (!_svcOn) return;
    _svcOn = false;
    Native.svcStop();
    if (!Store.I.dlNotify && Plat.ios) return;
    if (_sessOk + _sessFail > 0) {
      Native.notifyResult(
        _sessFail == 0 ? '下载完成' : '下载结束，有 $_sessFail 个失败',
        _sessOk == 1 && _sessFail == 0
            ? '${_sessLast.split('/').last} · 点一下打开'
            : '成功 $_sessOk 个${_sessFail > 0 ? '，失败 $_sessFail 个（去「任务」页重试）' : ''}',
        _sessOk == 1 && _sessFail == 0 ? _sessLast : '',
      );
    }
  }

  // ---------------- 半成品目录 ----------------
  static Future<String> _partsDir() async {
    final d = '${(await getApplicationSupportDirectory()).path}/dl_parts';
    await Directory(d).create(recursive: true);
    return d;
  }

  /// 删掉某个任务的半成品
  static Future<void> _dropParts(Job j) async {
    if (j.kind != JobKind.video && j.kind != JobKind.mp3) return;
    try {
      final d = Directory(await _partsDir());
      await for (final f in d.list()) {
        if (f is File && f.uri.pathSegments.last.startsWith(j.partPrefix))
          await f.delete();
      }
    } catch (e) {
      DlGuard.warn('清理过期半成品', e);
    }
  }

  /// 超过 7 天没动过的半成品清掉，免得越积越多
  static Future<void> _sweepParts() async {
    try {
      final d = Directory(await _partsDir());
      final old = DateTime.now().subtract(const Duration(days: 7));
      await for (final f in d.list()) {
        if (f is File && (await f.lastModified()).isBefore(old))
          await f.delete();
      }
    } catch (e) {
      DlGuard.warn('清理过期半成品', e);
    }
  }

  void _tick({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastTick).inMilliseconds < 300)
      return; // 进度刷新别太频繁
    _lastTick = now;
    notifyListeners();
  }

  /// 加入任务，同一个视频（同样的分P）同一种操作不会重复排队
  /// v1.4：电脑版不做批量点赞 / 投币 / 评论 @（替账号批量互动），只做下载类
  static bool allowed(JobKind k) {
    final writes =
        k == JobKind.like || k == JobKind.coin || k == JobKind.comment;
    if (writes && Store.I.readOnly) return false; // v1.3：只读模式
    return !Plat.noBulk || !writes; // iPhone 版也不带
  }

  /// [qn] / [afmt]：这批任务自己的清晰度 / 音频格式（v1.5，0 / '' = 按设置）；
  /// [tagName]：文件名后面加清晰度 / 格式（一次挑了好几个时）
  int add(
    Iterable<VideoItem> vs,
    JobKind kind, {
    int qn = 0,
    String afmt = '',
    bool tagName = false,
    double clipFrom = 0,
    double clipTo = 0,
  }) {
    if (!allowed(kind)) return 0;
    final exist = <String, Job>{
      for (final j in jobs)
        if (j.kind == kind && !j.finished) j.key: j,
    };
    var n = 0;
    for (final v in vs) {
      // 点赞 / 投币 / 封面跟分P无关，挑过分P也按整个视频算
      final vv =
          (kind == JobKind.video ||
              kind == JobKind.mp3 ||
              kind == JobKind.subtitle ||
              kind == JobKind.danmaku ||
              v.cids.isEmpty)
          ? v
          : v.withCids(const []);
      final j = Job(
        vv,
        kind,
        qn: kind == JobKind.video ? qn : 0,
        afmt: kind == JobKind.mp3 ? afmt : '',
        tagName: tagName,
        clipFrom: kind == JobKind.video ? clipFrom : 0,
        clipTo: kind == JobKind.video ? clipTo : 0,
      );
      final old = exist[j.key];
      if (old == null) {
        exist[j.key] = j;
        jobs.add(j);
        n++;
      } else if (old.state == JobState.paused) {
        // 之前暂停的：再点一次下载就当作继续
        old.state = JobState.waiting;
        old.msg = '';
        old.stop = false;
        old.pause = false;
        old.retryAt = null;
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

  /// v1.5：照下载面板挑好的来：视频可以一次好几个清晰度，音频可以 MP3 + M4A 都要
  int addPlan(Iterable<VideoItem> vs, DlPlan plan) {
    var n = 0;
    for (final (k, q, f, tag) in plan.variants) {
      n += add(vs, k, qn: q, afmt: f, tagName: tag);
    }
    return n;
  }

  /// 给这些 UP 下头像
  int addFaces(Iterable<UpInfo> ups) =>
      add(ups.map(VideoItem.faceOf), JobKind.face);

  /// 下载这些动态里的全部原图（每条动态一个任务）
  int addDyn(Iterable<DynPost> ps) =>
      add(ps.map(VideoItem.dynOf), JobKind.dynImg);

  /// 翻完某 UP 的全部动态，挑出带图的（慢慢翻，防风控）。[maxPages] 0 = 不限
  Future<List<DynPost>> collectDyn(UpInfo up, {int maxPages = 0}) async {
    final out = <DynPost>[];
    _stopCollect = false;
    var offset = '';
    try {
      for (var p = 0; maxPages <= 0 || p < maxPages; p++) {
        if (_stopCollect) break;
        collecting = '正在翻「${up.name}」的动态：第 ${p + 1} 页，已找到 ${out.length} 条带图的';
        notifyListeners();
        final (list, next, more) = await BiliApi.I.dynImages(up.mid, offset);
        out.addAll(list);
        if (!more || next.isEmpty) break;
        offset = next;
        await Future.delayed(
          Duration(milliseconds: 1200 + _rand.nextInt(1200)),
        );
      }
    } finally {
      collecting = '';
      notifyListeners();
    }
    return out;
  }

  /// 在这些视频下面各发一条评论
  int addComments(Iterable<VideoItem> vs, String text, Map<String, int> at) {
    if (!allowed(JobKind.comment)) return 0;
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
  int addAt(
    Iterable<VideoItem> vs,
    List<UpInfo> ups,
    int group,
    List<String> texts,
  ) {
    if (!allowed(JobKind.comment)) return 0;
    if (ups.isEmpty) return 0;
    final g = group <= 0 ? ups.length : group;
    final chunks = <List<UpInfo>>[
      for (var i = 0; i < ups.length; i += g)
        ups.sublist(i, min(i + g, ups.length)),
    ];
    var n = 0;
    for (final c in chunks) {
      for (final v in vs) {
        final t = texts.isEmpty ? '' : texts[_rand.nextInt(texts.length)];
        jobs.add(
          Job(
            v,
            JobKind.comment,
            text: t,
            at: {for (final u in c) u.name: u.mid},
          ),
        );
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
        if (i < ups.length - 1)
          await Future.delayed(const Duration(seconds: 2));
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
    if (s != null) s.cancel();
    for (final x in j.ffMore) {
      x.cancel();
    }
  }

  /// 取消单个任务
  void cancelJob(Job j) {
    if (j.finished) return;
    if (j.state == JobState.waiting || j.state == JobState.paused) {
      j.state = JobState.skipped;
      j.msg = '已取消';
      _dropParts(j);
    } else {
      j.pause = false;
      _abort(j);
    }
    notifyListeners();
  }

  /// 暂停 / 继续单个下载
  /// v1.3：插队，下一个就下它
  void moveFront(Job j) {
    if (j.state != JobState.waiting || !jobs.remove(j)) return;
    jobs.insert(0, j);
    notifyListeners();
  }

  /// v1.3：等着的下载按时长从短到长排（下载前不知道文件多大，时长基本跟大小成正比）
  void sortWaitingShortFirst() {
    final w = jobs
        .where((j) => j.state == JobState.waiting && j.kind.isDownload)
        .toList();
    if (w.length < 2) return;
    final firstIdx = jobs.indexOf(w.first);
    jobs.removeWhere(w.contains);
    w.sort((a, b) => durSecOf(a.v.duration).compareTo(durSecOf(b.v.duration)));
    jobs.insertAll(firstIdx.clamp(0, jobs.length), w);
    notifyListeners();
  }

  /// "1:02:03" / "12:34" → 秒；不知道的排最后
  static int durSecOf(String d) {
    if (d.trim().isEmpty) return 1 << 30;
    var sec = 0;
    for (final p in d.split(':')) {
      sec = sec * 60 + (int.tryParse(p.trim()) ?? 0);
    }
    return sec;
  }

  void togglePause(Job j) {
    if (!j.kind.isDownload) return;
    if (j.state == JobState.paused) {
      j.state = JobState.waiting;
      j.msg = '';
      j.stop = false;
      j.pause = false;
      j.retryAt = null;
      notifyListeners();
      _kick();
    } else if (j.state == JobState.waiting) {
      j.state = JobState.paused;
      j.retryAt = null;
      j.msg = '已暂停';
      notifyListeners();
    } else if (j.state == JobState.running) {
      j.pause = true;
      _abort(j);
    }
  }

  /// 停掉所有没完成的任务（已完成的保留）
  void cancelAll() {
    for (final j in jobs) {
      if (j.state == JobState.waiting || j.state == JobState.paused) {
        j.state = JobState.skipped;
        j.msg = '已取消';
        _dropParts(j);
      } else if (j.state == JobState.running) {
        j.pause = false;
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
    for (final j in jobs) {
      if (j.state == JobState.failed) _dropParts(j); // 失败的不重试了，半成品也删掉
    }
    jobs.removeWhere((j) => j.finished);
    notifyListeners();
  }

  void retryFailed() {
    for (final j in jobs) {
      if (j.state == JobState.failed) {
        j.state = JobState.waiting;
        j.msg = '';
        j.tries = 0;
        j.mergeRedl = false;
        j.retryAt = null;
        j.progress = 0;
        j.stop = false;
        j.pause = false;
        j.files.clear();
      }
    }
    actPaused = false;
    notifyListeners();
    _kick();
  }

  /// 正在交付（还没记进 files）的成品路径，防止并行时两个任务同时挑中一个名字
  final Set<String> _claimed = {};

  /// 名字被占了就加「 (2)」「 (3)」…，扩展名保留
  static String uniquePath(
    String dir,
    String name,
    bool Function(String path) taken,
  ) {
    var p = '$dir/$name';
    if (!taken(p)) return p;
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    for (var i = 2; i < 1000; i++) {
      p = '$dir/$base ($i)$ext';
      if (!taken(p)) return p;
    }
    return p;
  }

  /// 失败的下载全部删掉半成品、从头重下（v1.4.0）
  Future<void> redownloadFailed() async {
    for (final j
        in jobs
            .where((j) => j.kind.isDownload && j.state == JobState.failed)
            .toList()) {
      await redownload(j);
    }
  }

  /// 删掉半成品，从头重下这一个（v1.4.0：坏文件导致合并失败时用）
  Future<void> redownload(Job j) async {
    if (!j.kind.isDownload || !j.finished) return;
    await _dropParts(j);
    j.state = JobState.waiting;
    j.msg = '';
    j.tries = 0;
    j.mergeRedl = false;
    j.retryAt = null;
    j.progress = 0;
    j.stop = false;
    j.pause = false;
    j.files.clear();
    notifyListeners();
    _kick();
  }

  void _kick() {
    final hasAct = !actPaused && _nextOf(false) != null;
    final want = Store.I.dlConcurrency.clamp(1, 6);
    var waiting = jobs
        .where(
          (j) =>
              j.state == JobState.waiting && j.kind.isDownload && !j.backingOff,
        )
        .length;
    if (hasAct || waiting > 0) _svcBegin();
    _armRetry();
    if (!_actRunning && !actPaused) _runAct();
    while (_dlWorkers < want && waiting > 0) {
      _dlWorkers++;
      waiting--;
      _dlWorker();
    }
  }

  Job? _nextOf(bool download) {
    for (final j in jobs) {
      if (j.state == JobState.waiting &&
          j.kind.isDownload == download &&
          !j.backingOff)
        return j;
    }
    return null;
  }

  // ---------------- 失败自动重试（v1.2.0） ----------------
  Timer? _retryTimer;

  bool get _retryPending => jobs.any((j) => j.kind.isDownload && j.backingOff);

  /// 第 n 次重试前等多久：10 秒、30 秒、90 秒…（×3 往上涨，最多 15 分钟）；被风控时再翻倍
  static Duration retryDelay(int attempt, {bool risk = false}) {
    final n = attempt.clamp(1, 10);
    var sec = 10 * pow(3, n - 1).toInt();
    if (risk) sec *= 2;
    return Duration(seconds: min(sec, 900));
  }

  /// 这种错误值不值得自动重试：网络断了、CDN 抽风、被风控、服务器 5xx 才重试；
  /// 视频没了、没权限、充电专属、FFmpeg 处理失败这种重试也没用
  static bool retryable(Object e) {
    if (e is _Skip) return false;
    if (DlGuard.isNoSpace(e)) return false; // v1.4-B：磁盘满了再试也没用
    if (e is DioException) {
      return e.type != DioExceptionType.cancel &&
          e.type != DioExceptionType.badCertificate;
    }
    // v1.5.1：只把 HTTP 5xx 当服务器出错；B站 自己的业务码（87008 充电专属、62002 稿件不可见…）
    // 也是正数、而且大于 500，以前会被当成 5xx 白白重试
    bool http5xx(int c) => c >= 500 && c <= 599;
    if (e is DlError)
      return e.message != '已停止' &&
          (e.code < 0 || e.code == 429 || http5xx(e.code));
    if (e is ApiError) {
      if (e.isRiskControl) return true;
      if (e.code == -2) return true; // 合并失败、坏文件已删：重下一遍多半就好
      if (e.message.startsWith('FFmpeg')) return false;
      if (e.code == 429 ||
          http5xx(e.code) ||
          e.code == -500 ||
          e.code == -503 ||
          e.code == -504) {
        return true;
      }
      return e.code == -1 &&
          (e.message.startsWith('下载出错') || e.message.startsWith('连不上'));
    }
    return e is SocketException || e is HttpException || e is TimeoutException;
  }

  /// 合并怎么都失败时，要不要删掉下好的文件整个重下（v1.5.2）：
  /// 每个任务最多一次，而且要开着自动重试、次数没用完；不然文件留着，交给用户决定
  static bool mergeRedownload({
    required bool redownloadedBefore,
    required int retrySetting,
    required int tries,
  }) {
    final max = retrySetting.clamp(0, 10);
    return !redownloadedBefore && max > 0 && tries < max;
  }

  /// 排一个计时器：最早要重试的任务到点时再踢一下队列
  void _armRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    DateTime? first;
    for (final j in jobs) {
      final at = j.retryAt;
      if (!j.kind.isDownload || !j.backingOff || at == null) continue;
      if (first == null || at.isBefore(first)) first = at;
    }
    if (first == null) return;
    final wait =
        first.difference(DateTime.now()) + const Duration(milliseconds: 200);
    _retryTimer = Timer(wait.isNegative ? Duration.zero : wait, () {
      _retryTimer = null;
      notifyListeners();
      _kick();
    });
  }

  Future<void> _gap(Job next) {
    var sec = Store.I.batchGapSec;
    if (next.kind == JobKind.comment) sec = max(sec, Store.I.atGapSec);
    final base = sec * 1000;
    return Future.delayed(
      Duration(milliseconds: base + _rand.nextInt(base ~/ 2 + 1500)),
    );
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
          j.msg = friendly(e);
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

  /// 文件名（不带扩展名）。iPhone 上一个名字最多 255 个字节（一个汉字 3 个），太长就从标题后面截
  static String _stem(String base, String suffix) =>
      Plat.ios ? fitStem(base, suffix) : '$base$suffix';

  static String _baseName(VideoItem v) {
    final st = Store.I;
    final name = switch (st.dlNaming) {
      0 => safeName(v.title),
      2 => safeName('${v.title} [${v.bvid}]'),
      _ => safeName(v.upName.isEmpty ? v.title : '${v.upName} - ${v.title}'),
    };
    // v1.4.0：合集按顺序编号（01 - 标题），文件管理器里按名字排就是合集顺序
    return st.dlNumber && v.no > 0 ? '${numberPrefix(v.no, v.of)}$name' : name;
  }

  /// 这个任务的成品放哪（v1.4.0）：下载目录下再按收藏夹 / 合集 / 订阅 UP 分一层，
  /// 多 P 视频一起下时用视频标题再分一层。只管视频、MP3 和放在视频旁边的弹幕
  Future<String> _dirFor(Job j, JobKind k, {bool multi = false}) async {
    final base = await _prepare(k);
    final st = Store.I;
    final grouped =
        k == JobKind.video ||
        k == JobKind.mp3 ||
        (k == JobKind.danmaku && st.dmBesideVideo);
    if (!grouped) return base;
    final sub = groupSubdir(
      group: j.v.group,
      multiPartTitle: multi ? j.v.title : '',
      on: st.dlGroupDirs,
      // v1.3：UP 主规则里写了文件夹就放那里，否则看「按 UP 主分文件夹」
      byUp:
          UpRules.folderFor(j.v) ??
          (st.flag('dlByUp', false) ? j.v.upName : ''),
    );
    if (sub.isEmpty) return base;
    final dir = '$base/$sub';
    final ext = switch (k) {
      JobKind.mp3 => 'mp3',
      JobKind.danmaku => 'ass',
      _ => st.dlContainer == 'mkv' ? 'mkv' : 'mp4',
    };
    if (!await ensureWritable(dir, ext: ext)) {
      throw ApiError(
        -1,
        '建不了文件夹「${sub.split('/').last}」：在设置里关掉「按收藏夹 / 合集分文件夹」再试',
      );
    }
    return dir;
  }

  static String _sub(JobKind k) => switch (k) {
    JobKind.video => '视频',
    JobKind.mp3 => '音乐',
    JobKind.cover => '封面',
    JobKind.face => '头像',
    JobKind.subtitle => '字幕',
    JobKind.danmaku => '弹幕',
    JobKind.dynImg => '动态图片',
    _ => '',
  };

  /// 这一类放在叫什么的文件夹里（电脑版、iPhone 版；设了下载目录时也是）
  static String subName(JobKind k) => _sub(k).isEmpty ? '封面' : _sub(k);

  /// 内部存储根目录（/storage/emulated/0）；v1.4 电脑版：「下载」文件夹（C:/Users/你/Downloads）；
  /// iPhone 版：喵载自己的「文稿」，在「文件」App 里看得到
  static Future<String> _sdRoot() async {
    if (Plat.ios) return (await getApplicationDocumentsDirectory()).path;
    if (Plat.desktop) {
      final d = await getDownloadsDirectory();
      return Plat.norm(
        d?.path ?? '${Platform.environment['USERPROFILE'] ?? 'C:'}/Downloads',
      );
    }
    final ext = await getExternalStorageDirectory();
    final p = ext?.path ?? '/storage/emulated/0/Android';
    final i = p.indexOf('/Android/');
    return i > 0 ? p.substring(0, i) : '/storage/emulated/0';
  }

  /// 这个任务的成品放哪个文件夹。
  /// 默认放系统的「影片 / 音乐 / 图片」文件夹，相册和音乐 App 都能看到，也能在本 App 里直接打开 / 分享
  /// [beside] 为 false：弹幕不管「放视频旁边」开没开，都给自己的弹幕文件夹（v1.5.2 退路用）
  static Future<String> destDir(JobKind k, {bool beside = true}) async {
    final st = Store.I;
    // 弹幕放视频旁边：本地播放器按同名自动加载
    if (k == JobKind.danmaku && st.dmBesideVideo && beside)
      return destDir(JobKind.video);
    if (st.dlDir.isNotEmpty) {
      return st.dlSubDirs ? '${st.dlDir}/${_sub(k)}' : st.dlDir;
    }
    final root = await _sdRoot();
    if (Plat.desktop) {
      // 电脑版：都放「下载\B站小助手」里，按类型分文件夹
      final sub = switch (k) {
        JobKind.video => '视频',
        JobKind.mp3 => '音乐',
        JobKind.face => '头像',
        JobKind.subtitle => '字幕',
        JobKind.danmaku => '弹幕',
        JobKind.dynImg => '动态图片',
        _ => '封面',
      };
      return '$root/$album/$sub';
    }
    if (Plat.ios) return '$root/$album/${subName(k)}';
    return switch (k) {
      JobKind.video => '$root/Movies/$album',
      JobKind.mp3 => '$root/Music/$album',
      JobKind.face => '$root/Pictures/$album/头像',
      JobKind.subtitle => '$root/Documents/$album/字幕',
      JobKind.danmaku => '$root/Documents/$album/弹幕',
      JobKind.dynImg => '$root/Pictures/$album/动态',
      _ => '$root/Pictures/$album/封面',
    };
  }

  /// v1.5.2：安卓 11 起「影片」文件夹只收视频，.ass / .xml 写不进去。
  /// 先写 [besidePath]（视频旁边），不行就写到 [fallbackDir] 里同名文件。
  /// 返回 (实际存到的路径, 给人看的提示)；两处都不行时路径是 null，提示说明没存上
  static Future<(String?, String)> writeBesideOr(
    String besidePath,
    String text,
    Future<String> Function() fallbackDir,
  ) async {
    try {
      await File(besidePath).writeAsString(text);
      return (besidePath, '');
    } catch (e) {
      DlGuard.warn('弹幕存到视频旁边', e);
    }
    try {
      final dir = await fallbackDir();
      await Directory(dir).create(recursive: true);
      final path = '$dir/${besidePath.split('/').last}';
      await File(path).writeAsString(text);
      var where = dir;
      try {
        where = await prettyDir(dir);
      } catch (e) {
        DlGuard.warn('弹幕存放位置', e);
      }
      return (path, '弹幕放不进视频文件夹（安卓 11 起那里只收视频），改存到 $where');
    } catch (e) {
      return (
        null,
        Plat.ios
            ? '弹幕没存上：看看手机空间是不是满了'
            : '弹幕没存上：视频文件夹和弹幕文件夹都写不进，去系统设置给本 App 存储权限',
      );
    }
  }

  /// 给人看的位置
  static Future<String> prettyDir(String dir) async =>
      dir.replaceFirst(
        await _sdRoot(),
        Plat.desktop ? '下载' : (Plat.ios ? IosHome.place : '手机存储'),
      );

  /// 往某个文件夹写东西前确认有权限：先试写；不行就要「存储」权限，再不行要「所有文件访问」。
  /// 同时下好几个时只弹一次权限框
  static final Map<String, Future<bool>> _writable = {};

  /// [ext]：安卓 11+ 的 Music / Movies / Pictures 只收对应类型的文件，试写时要用同类扩展名
  static Future<bool> ensureWritable(
    String dir, {
    String ext = 'mp4',
    bool ask = true,
  }) async {
    final key = '$dir|$ext';
    final f = _writable[key] ??= _checkWritable(dir, ext, ask);
    final ok = await f;
    if (!ok) _writable.remove(key); // 下次再问
    return ok;
  }

  static Future<bool> _checkWritable(String dir, String ext, bool ask) async {
    Future<bool> probe() async {
      try {
        await Directory(dir).create(recursive: true);
        final f = File(
          '$dir/bili_probe_${DateTime.now().microsecondsSinceEpoch}.$ext',
        );
        await f.writeAsString('ok');
        await f.delete();
        return true;
      } catch (_) {
        return false;
      }
    }

    if (await probe()) return true;
    // 电脑、iPhone 上没有存储权限这一说，写不进就是写不进
    if (!ask || Plat.desktop || Plat.ios) return false;
    try {
      if (!(await Permission.storage.isGranted))
        await Permission.storage.request();
      if (await probe()) return true;
      if (!(await Permission.manageExternalStorage.isGranted)) {
        await Permission.manageExternalStorage.request(); // 会跳到系统设置页
      }
    } catch (e) {
      DlGuard.warn('请求存储权限', e);
    }
    return probe();
  }

  Future<void> _dlWorker() async {
    try {
      while (true) {
        final j = _nextOf(true);
        if (j == null) break;
        j.state = JobState.running;
        j.msg = j.tries > 0 ? '第 ${j.tries} 次重试…' : '准备中…';
        j.stop = false;
        j.pause = false;
        j.retryAt = null;
        j.waitNet = false;
        notifyListeners();
        Object? err;
        try {
          switch (j.kind) {
            case JobKind.video:
              if (j.isClip) {
                await _clip(j);
              } else {
                await _video(j);
              }
            case JobKind.mp3:
              await _mp3(j);
            case JobKind.cover:
            case JobKind.face:
              await _image(j);
            case JobKind.subtitle:
              await _subtitle(j);
            case JobKind.dynImg:
              await _dynImg(j);
            case JobKind.danmaku:
              await _danmaku(j);
            default:
              break;
          }
        } on _Skip catch (e) {
          j.state = JobState.skipped;
          j.msg = e.why;
        } on NoSpace catch (e) {
          err = e;
          j.state = j.stop ? JobState.skipped : JobState.failed;
          j.msg = j.stop ? '已取消' : e.message;
        } on DioException catch (e) {
          err = e;
          final c = e.type == DioExceptionType.cancel || j.stop;
          j.state = c ? JobState.skipped : JobState.failed;
          j.msg = c
              ? '已取消'
              : DlGuard.isNoSpace(e)
              ? DlGuard.noSpaceMidway().message
              : '下载出错：${friendly(e)}';
        } on ApiError catch (e) {
          err = e;
          j.state = j.stop ? JobState.skipped : JobState.failed;
          j.msg = j.stop ? '已取消' : '${e.message}（${e.code}）';
        } on DlError catch (e) {
          err = e;
          j.state = j.stop ? JobState.skipped : JobState.failed;
          j.msg = j.stop ? '已取消' : e.message;
        } catch (e) {
          err = e;
          j.state = j.stop ? JobState.skipped : JobState.failed;
          // v1.4-B：写盘出错（空间满、没权限）说人话，不显示一串英文
          j.msg = j.stop ? '已取消' : '出错：${friendly(e)}';
        } finally {
          j.cancel = null;
          j.ffSession = null;
          j.ffMore.clear();
          j.dl = null;
        }
        final maxTries = Store.I.dlRetry.clamp(0, 10);
        final net =
            j.state == JobState.failed &&
            !j.stop &&
            (isOffline(err) || (err is DlError && err.net));
        if (net) Online.I.doubt(); // 是整个断网了，还是只有这台服务器连不上
        if (net && !Online.I.ok.value) {
          // 真没网：不算失败，也不白白耗掉重试次数。半成品留着等网
          j.state = JobState.paused;
          j.waitNet = true;
          j.msg = '没网，连上会自己接着下 · ${(j.progress * 100).round()}%';
        } else if (Plat.ios && net && IosLife.I.shaky && j.slept < 40) {
          // 切出去时系统把网掐了：不算失败，也不耗重试次数，半成品接着用
          j.slept++;
          j.retryAt = DateTime.now().add(
            Duration(seconds: IosLife.I.away ? 8 : 2),
          );
          j.state = JobState.waiting;
          j.msg = '切出去时断了一下，马上接着下 · ${(j.progress * 100).round()}%';
          _armRetry();
        } else if (j.state == JobState.failed &&
            !j.stop &&
            err != null &&
            j.tries < maxTries &&
            retryable(err)) {
          // 自动重试：半成品留着，等一会儿接着下（断点续传）
          j.tries++;
          final risk = err is ApiError && err.isRiskControl;
          final wait = retryDelay(j.tries, risk: risk);
          j.retryAt = DateTime.now().add(wait);
          j.state = JobState.waiting;
          j.msg = '${j.msg} · ${_waitText(wait)}后自动重试（${j.tries}/$maxTries）';
          await Store.I.addLog(
            '「${j.v.title}」${j.kind.label}失败，${_waitText(wait)}后第 ${j.tries} 次重试',
          );
          _armRetry();
        } else if (j.stop && j.pause) {
          // 暂停：半成品留着，下次接着下
          j.state = JobState.paused;
          j.msg = '已暂停 · ${(j.progress * 100).round()}%';
        } else if (j.state == JobState.skipped && j.stop) {
          await _dropParts(j); // 用户取消：半成品删掉
        }
        if (j.state == JobState.done ||
            (j.state == JobState.skipped && j.files.isNotEmpty)) {
          _sessOk++;
          if (j.files.isNotEmpty) _sessLast = j.files.last;
        } else if (j.state == JobState.failed) {
          _sessFail++;
        }
        _tick(force: true);
        // 图片很快，不用等；视频 / MP3 之间稍微歇一下
        if (_nextOf(true) != null &&
            (j.kind == JobKind.video || j.kind == JobKind.mp3)) {
          await Future.delayed(
            Duration(milliseconds: 800 + _rand.nextInt(1200)),
          );
        }
      }
    } finally {
      _dlWorkers--;
      notifyListeners();
      if (_nextOf(true) != null) _kick(); // 中途又新加的
    }
  }

  /// 每个分 P：[(cid, 文件名后缀)]。
  /// 选集时挑过分P（j.v.cids 非空）就只下挑中的；否则按设置「多 P 视频全部下载」
  Future<List<(int, String)>> _parts(Job j) async {
    if (j.v.isEpisode)
      return [(j.v.cids.first, '')]; // v1.2.0 课程 / v1.3.0 番剧：一集就是一个文件
    final pages = await BiliApi.I.videoPages(j.v.aid);
    final List<(int, String, int)> use; // (cid, 分P标题, 第几P)
    if (j.v.cids.isNotEmpty) {
      final want = j.v.cids.toSet();
      use = [
        for (var i = 0; i < pages.length; i++)
          if (want.contains(pages[i].$1)) (pages[i].$1, pages[i].$2, i + 1),
      ];
      if (use.isEmpty) throw ApiError(-1, '挑的分P已经不在了（UP 可能改过稿件），重新选一下');
    } else {
      final all = Store.I.dlAllParts ? pages : pages.take(1).toList();
      use = [
        for (var i = 0; i < all.length; i++) (all[i].$1, all[i].$2, i + 1),
      ];
    }
    final named =
        pages.length > 1 && (j.v.cids.isNotEmpty || Store.I.dlAllParts);
    return [
      for (final (cid, part, no) in use)
        (
          cid,
          named
              ? ' P$no${part.isEmpty ? '' : ' ${safeName(part, maxLen: 40)}'}'
              : '',
        ),
    ];
  }

  static String _mb(num b) => (b / 1048576).toStringAsFixed(1);

  static String _waitText(Duration d) => d.inSeconds >= 60
      ? '${(d.inSeconds / 60).round()} 分钟'
      : '${d.inSeconds} 秒';

  static String _speedText(double bps) {
    if (bps <= 0) return '';
    if (bps >= 1048576) return ' · ${(bps / 1048576).toStringAsFixed(1)} MB/s';
    return ' · ${(bps / 1024).round()} KB/s';
  }

  /// 下载一个文件并刷新进度；[from, to] 是这一步在整个任务里占的进度区间。
  /// [fast]：视频 / 音轨走「测速选线路 + 多连接分段 + 断点续传」；图片很小，直接普通下载
  Future<void> _fetch(
    Job j,
    List<String> urls,
    String path,
    double from,
    double to,
    String prefix, {
    bool fast = true,
  }) async {
    j.cancel = CancelToken();
    void prog(int got, int all) {
      final sp = _speedText(j.dl?.speed ?? 0);
      if (all <= 0) {
        j.msg = '$prefix${_mb(got)} MB$sp';
      } else {
        j.progress = from + (to - from) * got / all;
        j.msg = '$prefix${_mb(got)}/${_mb(all)} MB$sp';
      }
      _tick();
    }

    if (!fast) {
      await BiliApi.I.fetch(urls, path, cancel: j.cancel, onProgress: prog);
    } else {
      final done = File('$path.ok');
      if (await done.exists() && await File(path).exists()) {
        j.progress = to; // 上次已经下完这一步了（比如画面下完、声音没下完就被杀了）
      } else {
        final st = Store.I;
        final api = BiliApi.I;
        const hdr = {'Referer': 'https://www.bilibili.com/'};
        var list = urls;
        if (st.dlSpeedTest && urls.length > 1) {
          j.msg = '$prefix测速选线路…';
          _tick(force: true);
          list = await CdnRank.I.sort(
            api.dio,
            urls,
            headers: hdr,
            cancel: j.cancel,
          );
        }
        if (j.stop) _cancelled();
        final d = FastDownloader(
          dio: api.dio,
          urls: list,
          path: path,
          conns: st.dlConns.clamp(1, 8),
          cancel: j.cancel,
          headers: hdr,
          onProgress: prog,
          beforeWrite: (left) => _spaceCheck(path, left),
        );
        j.dl = d;
        try {
          await d.run();
        } finally {
          j.dl = null;
        }
        if (d.resumed) await Store.I.addLog('断点续传「${j.v.title}」');
        await done.writeAsString('');
      }
    }
    if (j.stop) _cancelled();
  }

  /// v1.4-B：还要写 [bytes] 字节到 [path] 所在分区，空间不够就抛 [NoSpace]
  static Future<void> _spaceCheck(String path, int bytes) async {
    final i = path.lastIndexOf(RegExp(r'[\\/]'));
    final dir = i < 0 ? path : path.substring(0, i);
    final why = DlGuard.spaceProblem(
      need: DlGuard.need(bytes),
      free: await Native.freeBytes(dir),
    );
    if (why != null) throw NoSpace(why);
  }

  /// 几个文件加起来多大（不存在的不算）
  static Future<int> _sizeOf(Iterable<String> paths) async {
    var n = 0;
    for (final p in paths) {
      final f = File(p);
      if (await f.exists()) n += await f.length();
    }
    return n;
  }

  static Never _cancelled() => throw DioException(
    requestOptions: RequestOptions(),
    type: DioExceptionType.cancel,
  );

  /// 自动选编码：设置里选的 HEVC / AV1 本机硬解不了，就换成能硬解的（都不行就 AVC）
  static bool _codecNoted = false;
  Future<String> _codecFor(int qn) async {
    final st = Store.I;
    final want = st.dlCodec;
    // iPhone 上解不了的编码 App 里、相册里都放不了，所以总是自动换
    if (want == 'avc' || !st.dlAutoCodec && !Plat.ios) return want;
    final (w, h) = qn >= 120
        ? (3840, 2160)
        : (qn >= 80 ? (1920, 1080) : (1280, 720));
    final fps = (qn == 116 || qn == 74) ? 60.0 : 30.0;
    final caps = await Native.codecs(w: w, h: h, fps: fps);
    String pick = want;
    if (caps['${want}Hw'] != true) {
      pick = (want == 'av1' && caps['hevcHw'] == true) ? 'hevc' : 'avc';
    }
    if (pick != want && !_codecNoted) {
      _codecNoted = true;
      await st.addLog(
        '本机 ${w}x$h 硬解不了 ${want.toUpperCase()}，自动改下 ${pick.toUpperCase()}${Plat.ios ? '' : '（设置里可关）'}',
      );
    }
    return pick;
  }

  /// 清掉一批临时文件（含分段下载的进度文件和完成标记）
  static Future<void> _rmAll(Iterable<String> paths) async {
    for (final t in paths) {
      for (final p in [t, '$t.part.json', '$t.ok']) {
        try {
          final f = File(p);
          if (await f.exists()) await f.delete();
        } catch (e) {
          DlGuard.warn('清临时文件', e);
        }
      }
    }
  }

  /// onTime：v1.2.0 转码进度，回调已处理到的输出时间（秒）。extra：并行的第二、三…路，单独记着好取消
  Future<void> _ffmpeg(
    Job j,
    List<String> args, {
    void Function(double sec)? onTime,
    bool extra = false,
  }) async {
    // 异步执行（不卡界面）；取消时 _abort 会调 FfTask.cancel（v1.4：手机 ffmpeg_kit / 电脑 ffmpeg.exe 都走 Ff）
    final t = await Ff.start(args, onTime: onTime);
    if (extra) {
      j.ffMore.add(t);
    } else {
      j.ffSession = t;
    }
    if (j.stop) await t.cancel();
    final r = await t.done;
    if (extra) j.ffMore.remove(t);
    if (r.ok) return;
    if (r.cancelled || j.stop) {
      throw DioException(
        requestOptions: RequestOptions(),
        type: DioExceptionType.cancel,
      );
    }
    throw ApiError(r.code, 'FFmpeg 处理失败：${r.tail}');
  }

  /// v1.4-B：合并完核对成品：空文件、或比画面短一截就当这次合并失败（会走「再合一次 / 重下一次」）
  static Future<void> _checkMerged(String out, String src) async {
    final f = File(out);
    final size = await f.exists() ? await f.length() : 0;
    final why = DlGuard.mergedProblem(
      size: size,
      outSec: size > 0 ? await Ff.duration(out) : null,
      srcSec: size > 0 ? await Ff.duration(src) : null,
    );
    if (why == null) return;
    try {
      if (await f.exists()) await f.delete();
    } catch (e) {
      DlGuard.warn('删不完整的合并文件', e);
    }
    throw ApiError(-1, why);
  }

  /// 这个位置上已经有一首用户自己的歌（「周杰伦 - 晴天.mp3」这种名字很容易撞上）：不能盖掉
  static bool theirSong(String p) {
    if (!isAudioPath(p) || !File(p).existsSync()) return false;
    if (Store.I.dlHistory.any(
      (r) => r.label != '找回' && r.paths.any((x) => LocalSongs.same(x, p)),
    )) {
      return false;
    }
    return !DlRecover.songMark(p).$1;
  }

  /// 成品交付：移到目标文件夹，记下路径，通知相册 / 音乐扫描。返回给用户看的位置说明
  Future<String> _deliver(Job j, File tmp, String name, String dir) async {
    // v1.4.0：同时下载的两个任务撞了同一个文件名时，后来的加编号，不覆盖别人刚下好的
    final mine = <String>{
      for (final o in jobs)
        if (!identical(o, j)) ...o.files,
    };
    final target = File(
      uniquePath(
        dir,
        name,
        (p) => mine.contains(p) || _claimed.contains(p) || theirSong(p),
      ),
    );
    _claimed.add(target.path);
    // v1.4-B：空文件不交出去，删掉重下
    if (!await tmp.exists() || await tmp.length() == 0) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (e) {
        DlGuard.warn('删空文件', e);
      }
      _claimed.remove(target.path);
      throw ApiError(-2, '生成的文件是空的，已删掉重下');
    }
    try {
      if (await target.exists()) await target.delete();
      try {
        await tmp.rename(target.path);
      } catch (_) {
        await tmp.copy(target.path); // 跨分区不能 rename
        await tmp.delete();
      }
      j.files.add(target.path);
    } finally {
      _claimed.remove(target.path);
    }
    await Native.scan([target.path]);
    return prettyDir(dir);
  }

  Future<String> _prepare(JobKind k) async {
    final dir = await destDir(k);
    final ext = switch (k) {
      JobKind.mp3 => 'mp3',
      JobKind.video => Store.I.dlContainer == 'mkv' ? 'mkv' : 'mp4',
      JobKind.subtitle => 'txt',
      JobKind.danmaku => 'ass',
      _ => 'jpg',
    };
    if (!await ensureWritable(dir, ext: ext)) {
      throw ApiError(
        -1,
        Plat.ios
            ? '写不进「${dir.split('/').last}」文件夹：看看手机空间是不是满了'
            : '写不进 ${dir.split('/').last}：去系统设置给本 App「存储 / 所有文件访问」权限，或在设置里换个目录',
      );
    }
    return dir;
  }

  /// 下载完成后存一条记录（App 重开也能在「已下载」里找到）
  Future<void> _record(Job j, String label) async {
    if (j.files.isEmpty) return;
    await Store.I.addDlRecord(
      DlRecord(
        id: '${DateTime.now().microsecondsSinceEpoch}_${j.id}',
        kind: j.kind.name,
        title: j.v.title,
        upName: j.v.upName,
        cover: j.v.cover,
        label: label,
        paths: List.of(j.files),
        ts: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// 封进视频的附加内容：章节 / 元数据、封面、MKV 里的字幕和弹幕。
  /// 每一样都是「尽量」：取不到就跳过，不影响视频本身
  Future<
    ({
      String? meta,
      String? cover,
      List<MuxSub> subs,
      List<String> tmps,
      List<String> notes,
    })
  >
  _extras(
    Job j,
    int cid,
    String tmp,
    String suffix,
    VideoMeta? meta,
    String? cover,
  ) async {
    final st = Store.I;
    final api = BiliApi.I;
    final mkv = st.dlContainer == 'mkv';
    final tmps = <String>[];
    final notes = <String>[];
    final subs = <MuxSub>[];
    final dur = (meta?.partSec[cid] ?? 0).toDouble();
    String? metaPath;
    var chapters = const <Chapter>[];
    if (st.dlChapters && !j.v.isEpisode) {
      try {
        chapters = await api.viewPoints(j.v.bvid, cid, duration: dur);
        if (chapters.isNotEmpty) notes.add('${chapters.length} 个章节');
      } on ApiError catch (e) {
        if (e.isRiskControl) rethrow;
      } catch (e) {
        DlGuard.warn('取附加内容', e);
      }
    }
    final title = suffix.isEmpty ? j.v.title : '${j.v.title}$suffix';
    final pub = j.v.pubTs > 0
        ? DateTime.fromMillisecondsSinceEpoch(j.v.pubTs * 1000)
        : null;
    metaPath = '$tmp${cid}_meta.txt';
    tmps.add(metaPath);
    await File(metaPath).writeAsString(
      ffMetadata(
        title: title,
        artist: j.v.upName,
        comment: j.v.webUrl,
        date: pub == null ? '' : '${pub.year}',
        chapters: chapters,
      ),
    );
    if (mkv && st.mkvSubs && !j.v.isEpisode) {
      try {
        var tracks = await api.subtitles(j.v.bvid, cid);
        if (!st.subUseAi) tracks = tracks.where((t) => !t.ai).toList();
        // 同一种语言只留一条（人工优先，subtitles() 已经排好序）
        final seen = <String>{};
        tracks = [
          for (final t in tracks)
            if (seen.add(t.lan.replaceFirst('ai-', ''))) t,
        ];
        for (final t in tracks.take(4)) {
          final lines = await api.subtitleBody(t.url);
          if (lines.isEmpty) continue;
          final path = '$tmp${cid}_sub${subs.length}.srt';
          tmps.add(path);
          await File(path).writeAsString(subText('srt', lines));
          subs.add(
            MuxSub(
              path,
              title: t.ai && !t.lanDoc.contains('AI')
                  ? '${t.lanDoc}（AI）'
                  : t.lanDoc,
              lang: isoLang(t.lan),
              isDefault: subs.isEmpty,
            ),
          );
        }
        if (subs.isNotEmpty) notes.add('${subs.length} 条字幕');
      } on ApiError catch (e) {
        if (e.isRiskControl) rethrow;
      } catch (e) {
        DlGuard.warn('取附加内容', e);
      }
    }
    if (mkv && st.mkvDanmaku) {
      try {
        final dms = await api.danmaku(
          j.v.aid,
          cid,
          durationSec: dur.round(),
          cancelled: () => j.stop,
        );
        if (dms.isNotEmpty) {
          final path = '$tmp${cid}_dm.ass';
          tmps.add(path);
          await File(
            path,
          ).writeAsString(dmToAss(dms, o: assOpts(), title: title));
          subs.add(MuxSub(path, title: '弹幕', lang: 'chi'));
          notes.add('弹幕 ${dms.length} 条');
        }
      } on ApiError catch (e) {
        if (e.isRiskControl) rethrow;
      } catch (e) {
        DlGuard.warn('取附加内容', e);
      }
    }
    return (meta: metaPath, cover: cover, subs: subs, tmps: tmps, notes: notes);
  }

  /// 设置里的弹幕样式
  static AssOpts assOpts() {
    final st = Store.I;
    return AssOpts(
      area: st.dmArea.clamp(10, 100) / 100,
      opacity: st.dmOpacity.clamp(10, 100) / 100,
      scrollSec: st.dmSpeed.clamp(3, 30).toDouble(),
      fontScale: st.dmFontPct.clamp(50, 300) / 100,
    );
  }

  /// 封面原图下到临时目录（封进视频 / 当 NFO 海报用）；拿不到返回 null
  Future<String?> _coverFile(Job j, String tmp) async {
    final url = BiliApi.rawImg(j.v.cover);
    if (url.isEmpty) return null;
    // v1.4.0：上次已经下好、认过格式的直接用
    for (final e in const ['jpg', 'png']) {
      if (await File('${tmp}cover.$e').exists()) return '${tmp}cover.$e';
    }
    final raw = '${tmp}cover.img';
    try {
      j.cancel = CancelToken();
      await BiliApi.I.fetch([url], raw, cancel: j.cancel);
      // 按文件头认格式，不信网址后缀：.jpg 网址给的可能是 PNG，封装时会出错
      final f = File(raw);
      final head = await f
          .openRead(0, 16)
          .fold<List<int>>([], (a, b) => a..addAll(b));
      final kind = imageKind(head);
      if (kind != 'jpg' && kind != 'png') {
        await _rmAll([raw]); // webp / gif / 认不出：封不进 MP4 / MKV，不封了
        return null;
      }
      final path = '${tmp}cover.$kind';
      await f.rename(path);
      return path;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 视频旁边写 NFO + 海报（Jellyfin / Emby / Kodi 刮削用）。成功返回 true
  Future<bool> _writeNfo(
    Job j,
    String dir,
    String stem,
    VideoMeta? meta,
    String? cover,
    int cid,
    int page,
    String suffix,
  ) async {
    if (!await ensureWritable(dir, ext: 'nfo')) return false;
    try {
      final m = meta;
      final info = NfoInfo(
        title: suffix.isEmpty ? j.v.title : '${j.v.title}$suffix',
        bvid: j.v.bvid,
        page: page,
        plot: m?.desc ?? '',
        upName: m?.upName.isNotEmpty == true ? m!.upName : j.v.upName,
        upMid: m?.upMid ?? j.v.upMid,
        upFace: m?.upFace ?? '',
        cover: m?.cover ?? BiliApi.rawImg(j.v.cover),
        genre: m?.tname ?? '',
        tags: m?.tags ?? const [],
        season: m?.season ?? '',
        pub: (m?.pubTs ?? j.v.pubTs) > 0
            ? DateTime.fromMillisecondsSinceEpoch(
                (m?.pubTs ?? j.v.pubTs) * 1000,
              )
            : null,
        durationSec: m?.partSec[cid] ?? 0,
      );
      await File(
        '$dir/$stem.nfo',
      ).writeAsString(buildNfo(info, added: DateTime.now()));
      if (cover != null) {
        final ext = cover.endsWith('.png') ? 'png' : 'jpg';
        await File(cover).copy('$dir/$stem-poster.$ext');
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _video(Job j) async {
    final api = BiliApi.I;
    final st = Store.I;
    final mkv = st.dlContainer == 'mkv';
    final ext = mkv ? 'mkv' : 'mp4';
    final tmp = '${await _partsDir()}/${j.partPrefix}';
    final parts = await _parts(j);
    final dir = await _dirFor(j, JobKind.video, multi: parts.length > 1);
    final wantQn = j.qn > 0 ? j.qn : st.dlQn; // v1.5：任务自己挑的清晰度
    var qNote = '';
    var label = '';
    var saved = 0;
    var where = '';
    var audioNote = '';
    var extraNote = '';
    var nfoFail = false;
    final codec = await _codecFor(wantQn);
    // 详细信息只在要用时取一次（NFO 要简介 / 标签；章节、弹幕要各分P 时长）
    VideoMeta? meta;
    if (!j.v.isEpisode &&
        (st.dlNfo || st.dlChapters || (mkv && st.mkvDanmaku))) {
      try {
        meta = await api.videoMeta(
          bvid: j.v.bvid,
          aid: j.v.aid,
          withTags: st.dlNfo,
        );
      } on ApiError catch (e) {
        if (e.isRiskControl) rethrow;
      } catch (e) {
        DlGuard.warn('取分P信息', e);
      }
    }
    String? cover;
    if (st.dlCoverEmbed || st.dlNfo) cover = await _coverFile(j, tmp);
    final pageNo = <int, int>{};
    try {
      final all = j.v.isEpisode
          ? const <(int, String)>[]
          : await api.videoPages(j.v.aid);
      for (var i = 0; i < all.length; i++) {
        pageNo[all[i].$1] = i + 1;
      }
    } catch (e) {
      DlGuard.warn('整理分P编号', e);
    }
    for (var i = 0; i < parts.length; i++) {
      final (cid, suffix) = parts[i];
      final stem = _stem(_baseName(j.v), '${j.nameTag}$suffix');
      final name = '$stem.$ext';
      if (st.dlSkipExist && await File('$dir/$name').exists()) {
        j.files.add('$dir/$name');
        continue;
      }
      final p0 = i / parts.length, span = 1 / parts.length;
      final pre = parts.length > 1 ? 'P${i + 1}/${parts.length} ' : '';
      j.msg = '$pre获取地址…';
      _tick(force: true);
      final pick = j.v.isCourse
          ? await api.coursePick(j.v.asCourseEp, wantQn, codec: codec)
          : j.v.isPgc
          ? await api.pgcPick(j.v.pgcEp, j.v.aid, cid, wantQn, codec: codec)
          : await api.playPick(
              j.v.bvid,
              cid,
              wantQn,
              codec: codec,
              hiRes: st.dlHiRes,
            );
      label = pick.label;
      // v1.4.0：画质比想要的低时说清楚为什么；像是登录掉了就先问 B站 一句，真掉了才提醒
      final odd = looksLoggedOut(
        want: wantQn,
        got: pick.qn,
        accept: pick.acceptQn,
      );
      if (odd && qNote.isEmpty) await LoginWatch.I.lowQualitySeen();
      final h = LoginWatch.I.health;
      final note = qualityNote(
        want: wantQn,
        got: pick.qn,
        accept: pick.acceptQn,
        loggedIn: h?.asked == false ? null : h?.loggedIn,
        vip: h?.vip ?? false,
      );
      if (note != null && qNote.isEmpty) {
        qNote = ' · $note';
        if (odd) await st.addLog('「${j.v.title}」$note');
      }
      final out = '$tmp${cid}_out.$ext';
      final tmps = <String>[];
      var ok = false;
      try {
        if (pick.isDash) {
          final vPath = '$tmp${cid}_v.m4s';
          final aPath = '$tmp${cid}_a.m4s';
          final cPath = '$tmp${cid}_aac.m4s';
          tmps.addAll([vPath, aPath, cPath]);
          await _fetch(
            j,
            pick.videoUrls,
            vPath,
            p0,
            p0 + span * 0.8,
            '$pre画面 ',
          );
          final hasAudio = pick.audioUrls.isNotEmpty;
          // 无损 / 杜比：不少播放器（尤其相册、车机）放不出声，顺带塞一条 AAC 当默认音轨
          final withAac =
              hasAudio &&
              pick.hiResAudio &&
              pick.aacUrls.isNotEmpty &&
              st.dlAacCompat;
          if (hasAudio) {
            await _fetch(
              j,
              pick.audioUrls,
              aPath,
              p0 + span * 0.8,
              p0 + span * (withAac ? 0.88 : 0.95),
              '$pre声音 ',
            );
          }
          if (withAac) {
            await _fetch(
              j,
              pick.aacUrls,
              cPath,
              p0 + span * 0.88,
              p0 + span * 0.95,
              '$pre兼容音轨 ',
            );
          }
          j.msg = '$pre整理章节 / 字幕…';
          _tick(force: true);
          final ex = await _extras(
            j,
            cid,
            tmp,
            suffix,
            meta,
            st.dlCoverEmbed ? cover : null,
          );
          tmps.addAll(ex.tmps);
          // v1.4-B：合并要再写一份差不多大的文件，先看空间够不够
          await _spaceCheck(out, await _sizeOf([vPath, aPath, cPath]));
          j.msg = '$pre合并中…';
          _tick(force: true);
          final hiName = pick.isFlac ? '无损 FLAC' : '杜比';
          final audios = <MuxAudio>[
            if (withAac) ...[
              MuxAudio(cPath, title: 'AAC'),
              MuxAudio(aPath, title: hiName, isDefault: false),
            ] else if (hasAudio)
              MuxAudio(aPath),
          ];
          final full = MuxPlan(
            video: vPath,
            out: out,
            audios: audios,
            mkv: mkv,
            flac: pick.isFlac,
            meta: ex.meta,
            cover: ex.cover,
            subs: ex.subs,
            hvc1: Plat.ios && await isHevcMp4(vPath),
          );
          // 一步步退：全部 → 去掉封面 / 字幕 / 章节 → （双音轨时）只留 AAC
          final plans = <MuxPlan>[
            full,
            if (full.hasExtras) full.plain(),
            if (withAac) full.plain(audios: [MuxAudio(cPath)]),
          ];
          ApiError? last;
          var used = -1;
          for (var k = 0; k < plans.length; k++) {
            if (j.stop) _cancelled();
            try {
              await _ffmpeg(j, muxArgs(plans[k]));
              await _checkMerged(out, vPath);
              used = k;
              break;
            } on ApiError catch (e) {
              last = e;
            }
          }
          if (used < 0 && !j.stop) {
            // v1.5.2：先用已经下好的文件再合一次（最简单的封法），偶尔是一时出错
            j.msg = '$pre合并失败，用下好的文件再试一次…';
            _tick(force: true);
            await Future.delayed(const Duration(seconds: 1));
            try {
              await _ffmpeg(j, muxArgs(plans.last));
              await _checkMerged(out, vPath);
              used = plans.length - 1;
            } on ApiError catch (e) {
              last = e;
            }
          }
          if (used < 0) {
            if (j.stop) _cancelled();
            final why = last?.message ?? 'FFmpeg 出错';
            if (mergeRedownload(
              redownloadedBefore: j.mergeRedl,
              retrySetting: st.dlRetry,
              tries: j.tries,
            )) {
              // 多半是下好的分段坏了（断网、CDN 出错时会这样）：删掉，整个重下一次，只这一次
              j.mergeRedl = true;
              await _rmAll(tmps);
              await st.addLog('「${j.v.title}」合并失败，已删掉下好的文件，整个重下一次：$why');
              throw ApiError(-2, '合并失败：下好的文件可能坏了，已删掉，整个重下一次（$why）');
            }
            // 已经重下过 / 没开自动重试：文件留着，不再自动重下，免得一直费流量
            await st.addLog('「${j.v.title}」合并还是失败，不再自动重下：$why');
            throw ApiError(
              -3,
              j.mergeRedl
                  ? '合并还是失败（已经重下过一次，不再自动重下）：$why。可以点「删掉重下」再试'
                  : '合并失败：$why。下好的文件留着，点上面「重试失败」再合，或点这条的「删掉重下」',
            );
          }
          final plan = plans[used];
          if (used == 0) {
            if (ex.notes.isNotEmpty) extraNote = ' · ${ex.notes.join('、')}';
            if (ex.cover != null) extraNote += ' · 已嵌封面';
          } else if (full.hasExtras) {
            extraNote = ' · 封面 / 章节没封进去';
            await st.addLog('「${j.v.title}」封面 / 章节 / 字幕封装失败，已改成普通封装');
          }
          if (withAac) {
            if (plan.audios.length == 2) {
              audioNote = ' · 双音轨（AAC + $hiName）';
            } else {
              audioNote = ' · $hiName 封装失败，已改用 AAC';
              await st.addLog('「${j.v.title}」$hiName 音轨封装失败，已改用 AAC 音轨');
            }
          } else if (!hasAudio) {
            audioNote = ' · ⚠ 没有音轨，只存了画面';
            await st.addLog('⚠「${j.v.title}」B站没给音轨，只存了画面（可能是无声视频或被限制）');
          } else if (pick.hiResAudio) {
            audioNote = ' · $hiName 音轨（部分播放器可能没声音）';
          }
        } else {
          // 老式分段：逐段下完再拼起来
          final segs = <String>[];
          for (var s = 0; s < pick.segments.length; s++) {
            final sp = '$tmp${cid}_s$s.flv';
            segs.add(sp);
            tmps.add(sp);
            final a = p0 + span * 0.9 * s / pick.segments.length;
            final b = p0 + span * 0.9 * (s + 1) / pick.segments.length;
            await _fetch(
              j,
              pick.segments[s],
              sp,
              a,
              b,
              '$pre第 ${s + 1}/${pick.segments.length} 段 ',
            );
          }
          final list = '$tmp${cid}_list.txt';
          tmps.add(list);
          await File(
            list,
          ).writeAsString(segs.map((p) => "file '$p'").join('\n'));
          j.msg = '$pre拼接中…';
          _tick(force: true);
          await _ffmpeg(j, [
            '-y',
            '-f',
            'concat',
            '-safe',
            '0',
            '-i',
            list,
            '-c',
            'copy',
            if (!mkv) ...['-movflags', '+faststart'],
            out,
          ]);
        }
        if (Plat.ios) await fixHevcTag(out); // 老式分段拼出来的也管
        where = await _deliver(j, File(out), name, dir);
        saved++;
        ok = true;
        if (st.dlNfo) {
          final page = parts.length > 1 || j.v.cids.isNotEmpty
              ? (pageNo[cid] ?? 0)
              : 0;
          if (!await _writeNfo(j, dir, stem, meta, cover, cid, page, suffix))
            nfoFail = true;
        }
      } finally {
        // 成功：临时文件全删；没成功：下好的分段留着下次续传，只删合并到一半的成品
        await _rmAll(ok ? [...tmps, out] : [out]);
      }
    }
    if (cover != null) await _rmAll([cover]);
    if (saved == 0) throw _Skip('文件已存在，跳过（点一下可打开）');
    await _dropParts(j);
    await st.addDownload();
    await _record(j, '$label${mkv ? ' MKV' : ''}');
    await st.addLog('下载视频「${j.v.upName}」${j.v.title}（$label）');
    j.state = JobState.done;
    j.progress = 1;
    final nfo = !st.dlNfo
        ? ''
        : nfoFail
        ? ' · NFO 没写进去${Plat.ios ? '' : '（要给「所有文件访问」权限）'}'
        : ' · 已写 NFO';
    j.msg =
        '$label${mkv ? ' MKV' : ''} · 已存到$where${parts.length > 1 ? ' · $saved 个分P' : ''}'
        '$qNote$audioNote$extraNote$nfo';
  }

  // ---------------- v1.5：只下载其中一段 ----------------

  /// 只下 [Job.clipFrom]～[Job.clipTo] 这一段：先读 DASH 索引，只下要的那几片，再剪出来（不重新编码）。
  /// 拿不到索引（老式分段、番剧没给索引）就整个下完再剪
  Future<void> _clip(Job j) async {
    final api = BiliApi.I;
    final st = Store.I;
    final tmp = '${await _partsDir()}/${j.partPrefix}';
    final parts = await _parts(j);
    final (cid, _) = parts.first;
    final dir = await _dirFor(j, JobKind.video);
    final name = '${_stem(_baseName(j.v), j.nameTag)}.mp4';
    final wantQn = j.qn > 0 ? j.qn : st.dlQn;
    j.msg = '获取地址…';
    _tick(force: true);
    final codec = await _codecFor(wantQn);
    final pick = j.v.isCourse
        ? await api.coursePick(j.v.asCourseEp, wantQn, codec: codec)
        : j.v.isPgc
        ? await api.pgcPick(j.v.pgcEp, j.v.aid, cid, wantQn, codec: codec)
        : await api.playPick(j.v.bvid, cid, wantQn, codec: codec);
    final from = j.clipFrom, to = j.clipTo;
    final out = '$tmp${cid}_clip.mp4';
    final tmps = <String>[];
    var ok = false;
    var how = '';
    try {
      String? vPath, aPath;
      var vStart = 0.0, aStart = 0.0;
      if (pick.isDash) {
        final hasAudio = pick.audioUrls.isNotEmpty;
        final v = await _clipStream(
          j,
          pick.videoUrls,
          pick.videoSeg,
          from,
          to,
          '$tmp${cid}_cv.mp4',
          0,
          hasAudio ? 0.75 : 0.9,
          '画面 ',
        );
        tmps.add(v.$1);
        vPath = v.$1;
        vStart = v.$2;
        if (!v.$3) how = '（这个视频没给索引，整个下完再剪的）';
        if (hasAudio) {
          final a = await _clipStream(
            j,
            pick.audioUrls,
            pick.audioSeg,
            from,
            to,
            '$tmp${cid}_ca.m4a',
            0.75,
            0.9,
            '声音 ',
          );
          tmps.add(a.$1);
          aPath = a.$1;
          aStart = a.$2;
        }
      } else {
        // 老式分段：没法只下一段，整个下完拼好再剪
        final segs = <String>[];
        for (var s = 0; s < pick.segments.length; s++) {
          final sp = '$tmp${cid}_cs$s.flv';
          segs.add(sp);
          tmps.add(sp);
          await _fetch(
            j,
            pick.segments[s],
            sp,
            0.9 * s / pick.segments.length,
            0.9 * (s + 1) / pick.segments.length,
            '第 ${s + 1}/${pick.segments.length} 段 ',
          );
        }
        final list = '$tmp${cid}_clist.txt';
        final whole = '$tmp${cid}_cwhole.mp4';
        tmps.addAll([list, whole]);
        await File(list).writeAsString(segs.map((p) => "file '$p'").join('\n'));
        await _ffmpeg(j, [
          '-y',
          '-f',
          'concat',
          '-safe',
          '0',
          '-i',
          list,
          '-c',
          'copy',
          whole,
        ]);
        vPath = whole;
        how = '（这个视频只能整个下完再剪）';
      }
      if (j.stop) _cancelled();
      j.msg = '剪出 ${clockOf(from)} ～ ${clockOf(to)}…';
      j.progress = 0.92;
      _tick(force: true);
      await _ffmpeg(
        j,
        clipArgs(
          video: vPath,
          audio: aPath,
          vStart: vStart,
          aStart: aStart,
          from: from,
          to: to,
          out: out,
          hvc1: Plat.ios && await isHevcMp4(vPath),
        ),
      );
      final of = File(out);
      final size = await of.exists() ? await of.length() : 0;
      final bad = clipProblem(
        size: size,
        outSec: size > 0 ? await Ff.duration(out) : null,
        want: to - from,
      );
      if (bad != null) throw ApiError(-1, bad);
      final where = await _deliver(j, File(out), name, dir);
      ok = true;
      await _dropParts(j);
      await st.addDownload();
      await _record(j, '${pick.label} 片段');
      await st.addLog(
        '下载片段「${j.v.title}」${clockOf(from)}～${clockOf(to)}（${pick.label}）',
      );
      j.state = JobState.done;
      j.progress = 1;
      j.msg = '${pick.label} · ${clockOf(from)}～${clockOf(to)} · 已存到$where$how';
    } finally {
      await _rmAll(ok ? [...tmps, out] : [out]);
    }
  }

  /// 下一条流里 [from]～[to] 要用的那几片，拼成「初始化段 + 这几片」的小文件。
  /// 返回（文件，这几片从第几秒开始，是不是真的只下了一段）
  Future<(String, double, bool)> _clipStream(
    Job j,
    List<String> urls,
    SegBase? seg,
    double from,
    double to,
    String path,
    double p0,
    double p1,
    String prefix,
  ) async {
    if (seg != null) {
      try {
        j.msg = '$prefix读索引…';
        _tick(force: true);
        final head = await _rangeBytes(j, urls, 0, seg.indexEnd);
        final idx = Uint8List.sublistView(
          head,
          seg.indexStart,
          seg.indexEnd + 1,
        );
        final refs = parseSidx(idx, seg.indexStart);
        final r = clipRange(refs, from, to);
        if (r != null) {
          final (a, b, start) = r;
          await _spaceCheck(path, b - a + seg.initEnd + 1);
          final f = File(path);
          await f.writeAsBytes(Uint8List.sublistView(head, 0, seg.initEnd + 1));
          await _rangeAppend(j, urls, a, b, path, p0, p1, prefix);
          return (path, start, true);
        }
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) rethrow;
        DlGuard.warn('只下一段（读索引）', e);
      } on FormatException catch (e) {
        DlGuard.warn('只下一段（索引看不懂）', e);
      }
    }
    // 退回：整个下完（-ss 照样按时间剪）
    await _fetch(j, urls, path, p0, p1, prefix);
    return (path, 0.0, false);
  }

  static const _refHdr = {'Referer': 'https://www.bilibili.com/'};

  /// 读 [a]～[b] 这几个字节（含头含尾，只用来读开头的索引，很小），线路挨个试
  Future<Uint8List> _rangeBytes(Job j, List<String> urls, int a, int b) async {
    j.cancel = CancelToken();
    Object? last;
    for (final u in urls) {
      try {
        final r = await BiliApi.I.dio.get<List<int>>(
          u,
          cancelToken: j.cancel,
          options: Options(
            responseType: ResponseType.bytes,
            headers: {..._refHdr, 'Range': 'bytes=$a-$b'},
          ),
        );
        final data = Uint8List.fromList(r.data ?? const []);
        if (data.length >= b - a + 1) return data;
        last = FormatException('只拿到 ${data.length} 字节');
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) rethrow;
        last = e;
      }
    }
    throw last ?? const FormatException('没有可用线路');
  }

  /// 把 [a]～[b] 这几个字节接到 [path] 后面，线路挨个试
  Future<void> _rangeAppend(
    Job j,
    List<String> urls,
    int a,
    int b,
    String path,
    double p0,
    double p1,
    String prefix,
  ) async {
    final f = File(path);
    final base = await f.length();
    final total = b - a + 1;
    Object? last;
    for (final u in urls) {
      // 换线路时把上一条没下完的截掉，从头接
      final raf = await f.open(mode: FileMode.append);
      await raf.truncate(base);
      await raf.close();
      j.cancel = CancelToken();
      try {
        await BiliApi.I.dio.download(
          u,
          path,
          cancelToken: j.cancel,
          fileAccessMode: FileAccessMode.append,
          deleteOnError: false,
          options: Options(headers: {..._refHdr, 'Range': 'bytes=$a-$b'}),
          onReceiveProgress: (got, _) {
            j.progress = p0 + (p1 - p0) * (got / total).clamp(0, 1);
            j.msg = '$prefix${_mb(got)}/${_mb(total)} MB（只下这一段）';
            _tick();
          },
        );
        if (await f.length() - base == total) return;
        last = FormatException('大小不对：${await f.length() - base}/$total');
      } on DioException catch (e) {
        if (CancelToken.isCancel(e)) rethrow;
        last = e;
      }
    }
    throw last ?? const FormatException('没有可用线路');
  }

  // ---------------- 弹幕 ----------------

  Future<void> _danmaku(Job j) async {
    final api = BiliApi.I;
    final st = Store.I;
    final fmts = st.dmFormats.isEmpty ? {'ass'} : st.dmFormats;
    final parts = await _parts(j);
    final (dir, dirNote) = await _danmakuDir(j, fmts, multi: parts.length > 1);
    if (dirNote.isNotEmpty) await st.addLog('「${j.v.title}」$dirNote');
    VideoMeta? meta;
    try {
      meta = await api.videoMeta(bvid: j.v.bvid, aid: j.v.aid);
    } on ApiError catch (e) {
      if (e.isRiskControl) rethrow;
    } catch (e) {
      DlGuard.warn('取附加内容', e);
    }
    var saved = 0;
    var total = 0;
    var empty = 0;
    for (var i = 0; i < parts.length; i++) {
      if (j.stop) _cancelled();
      final (cid, suffix) = parts[i];
      final pre = parts.length > 1 ? 'P${i + 1}/${parts.length} ' : '';
      j.msg = '$pre取弹幕…';
      j.progress = i / parts.length;
      _tick(force: true);
      final stem = _stem(_baseName(j.v), suffix);
      final names = {for (final f in fmts) f: '$stem.$f'};
      if (st.dlSkipExist &&
          await Future.wait(
            names.values.map((n) => File('$dir/$n').exists()),
          ).then((l) => l.every((e) => e))) {
        j.files.addAll(names.values.map((n) => '$dir/$n'));
        continue;
      }
      final dms = await api.danmaku(
        j.v.aid,
        cid,
        durationSec: meta?.partSec[cid] ?? 0,
        cancelled: () => j.stop,
        onProgress: (a, b) {
          if (b > 1) {
            j.msg = '$pre取弹幕 $a/$b 段…';
            j.progress = (i + a / b * 0.9) / parts.length;
            _tick();
          }
        },
      );
      if (j.stop) _cancelled();
      if (dms.isEmpty) {
        empty++;
        continue;
      }
      total += dms.length;
      final title = suffix.isEmpty ? j.v.title : '${j.v.title}$suffix';
      for (final f in fmts) {
        final file = File('$dir/${names[f]}');
        await file.writeAsString(
          f == 'xml'
              ? dmToXml(dms, cid: cid)
              : dmToAss(dms, o: assOpts(), title: title),
        );
        j.files.add(file.path);
        saved++;
      }
      if (i < parts.length - 1) {
        await Future.delayed(Duration(milliseconds: 400 + _rand.nextInt(600)));
      }
    }
    if (j.files.isEmpty) throw _Skip('这个视频没有弹幕');
    if (saved == 0) throw _Skip('文件已存在，跳过（点一下可打开）');
    await Native.scan(j.files);
    final fl = fmts.map((e) => e.toUpperCase()).join('/');
    await _record(j, '弹幕 $fl · $total 条');
    await st.addLog('下载弹幕「${j.v.upName}」${j.v.title}（$total 条）');
    j.state = JobState.done;
    j.progress = 1;
    j.msg =
        '$total 条弹幕 · $fl · 已存到${await prettyDir(dir)}'
        '${empty > 0 ? ' · $empty 个分P没弹幕' : ''}'
        '${dirNote.isEmpty ? '' : ' · $dirNote'}';
  }

  /// 弹幕存哪（v1.5.2）：开了「放视频旁边」先试视频文件夹（不弹权限框），
  /// 安卓 11 起那里多半只收视频，写不进就改放 Documents 的弹幕文件夹，并给一句提示
  Future<(String, String)> _danmakuDir(
    Job j,
    Set<String> fmts, {
    bool multi = false,
  }) async {
    final st = Store.I;
    if (!st.dmBesideVideo)
      return (await _dirFor(j, JobKind.danmaku, multi: multi), '');
    var beside = await destDir(JobKind.video);
    final sub = groupSubdir(
      group: j.v.group,
      multiPartTitle: multi ? j.v.title : '',
      on: st.dlGroupDirs,
    );
    if (sub.isNotEmpty) beside = '$beside/$sub';
    var ok = true;
    for (final f in fmts) {
      if (!await ensureWritable(beside, ext: f, ask: false)) {
        ok = false;
        break;
      }
    }
    if (ok) return (beside, '');
    final fb = await destDir(JobKind.danmaku, beside: false);
    if (!await ensureWritable(fb, ext: 'ass')) {
      throw ApiError(
        -1,
        Plat.ios
            ? '写不进「${fb.split('/').last}」文件夹：看看手机空间是不是满了'
            : '弹幕放不进视频文件夹，也写不进 ${fb.split('/').last}：去系统设置给本 App「存储 / 所有文件访问」权限，或在设置里换个目录',
      );
    }
    return (fb, '视频文件夹放不了弹幕文件（安卓 11 起那里只收视频），改存到这里');
  }

  // ---------------- 字幕 ----------------

  static String _srtTime(double s) {
    final ms = (s * 1000).round();
    String two(int x) => x.toString().padLeft(2, '0');
    final h = ms ~/ 3600000,
        m = ms % 3600000 ~/ 60000,
        sec = ms % 60000 ~/ 1000;
    return '${two(h)}:${two(m)}:${two(sec)},${(ms % 1000).toString().padLeft(3, '0')}';
  }

  static String _mmss(double s) {
    final t = s.floor();
    String two(int x) => x.toString().padLeft(2, '0');
    return t >= 3600
        ? '${t ~/ 3600}:${two(t % 3600 ~/ 60)}:${two(t % 60)}'
        : '${two(t ~/ 60)}:${two(t % 60)}';
  }

  /// 字幕 → 各种格式的文本
  static String subText(
    String fmt,
    List<SubLine> lines, {
    String title = '',
    String up = '',
    String bvid = '',
    String lang = '',
  }) {
    final b = StringBuffer();
    switch (fmt) {
      case 'srt':
        for (var i = 0; i < lines.length; i++) {
          final l = lines[i];
          b
            ..writeln(i + 1)
            ..writeln('${_srtTime(l.from)} --> ${_srtTime(l.to)}')
            ..writeln(l.text)
            ..writeln();
        }
      case 'md':
        b
          ..writeln('# $title')
          ..writeln();
        if (up.isNotEmpty) b.writeln('- UP 主：$up');
        if (bvid.isNotEmpty)
          b.writeln('- 链接：https://www.bilibili.com/video/$bvid');
        if (lang.isNotEmpty) b.writeln('- 字幕：$lang');
        b.writeln();
        for (final l in lines) {
          b.writeln('**[${_mmss(l.from)}]** ${l.text.replaceAll('\n', ' ')}  ');
        }
      default: // txt：纯文字，一句一行，方便复制、喂给 AI 做总结
        for (final l in lines) {
          b.writeln(l.text.replaceAll('\n', ' '));
        }
    }
    return b.toString();
  }

  /// 双语：先找 B站 的第二种语言字幕，没有再看要不要用 AI 翻。返回 (合好的字幕, 「英文」/「英文（AI 翻译）」/ 空)
  Future<(List<SubLine>, String)> _bilingual(
    Job j,
    List<SubtitleTrack> tracks,
    SubtitleTrack t,
    List<SubLine> lines,
    String pre,
  ) async {
    final st = Store.I;
    final want = secondLangFor(t.lan, st.subSecondLang);
    if (langKey(t.lan) == want) return (lines, '');
    final second = findSecond(tracks, t, want);
    if (second != null) {
      final other = await BiliApi.I.subtitleBody(second.url);
      if (other.isNotEmpty)
        return (mergeBilingual(lines, other), langName(want));
    }
    if (!st.subAiTranslate || !AiConfig.current.ready) return (lines, '');
    try {
      j.msg = '$pre用 AI 翻译成${langName(want)}…';
      _tick(force: true);
      final tr = await translateWithMyAi(lines, langName(want));
      return (mergeTranslated(lines, tr), '${langName(want)}（AI 翻译）');
    } catch (e) {
      await st.addLog('「${j.v.title}」AI 翻译字幕没成功：$e');
      return (lines, '');
    }
  }

  Future<void> _subtitle(Job j) async {
    final api = BiliApi.I;
    final st = Store.I;
    final fmts = st.subFormats.isEmpty ? {'txt'} : st.subFormats;
    final dir = await _prepare(JobKind.subtitle);
    final parts = await _parts(j);
    var saved = 0;
    var noSub = 0;
    var where = '';
    var lang = '';
    for (var i = 0; i < parts.length; i++) {
      if (j.stop) _cancelled();
      final (cid, suffix) = parts[i];
      final pre = parts.length > 1 ? 'P${i + 1}/${parts.length} ' : '';
      j.msg = '$pre找字幕…';
      j.progress = i / parts.length;
      _tick(force: true);
      var tracks = await api.subtitles(j.v.bvid, cid);
      if (!st.subUseAi && tracks.any((t) => !t.ai))
        tracks = tracks.where((t) => !t.ai).toList();
      if (!st.subUseAi && tracks.every((t) => t.ai)) tracks = const [];
      if (tracks.isEmpty) {
        noSub++;
        continue;
      }
      final t = tracks.first;
      lang = '${t.lanDoc}${t.ai && !t.lanDoc.contains('AI') ? '（AI）' : ''}';
      var lines = await api.subtitleBody(t.url);
      if (lines.isEmpty) {
        noSub++;
        continue;
      }
      // v1.3.0：双语字幕
      if (st.subBilingual) {
        final (merged, note) = await _bilingual(j, tracks, t, lines, pre);
        lines = merged;
        if (note.isNotEmpty) lang = '$lang + $note';
      }
      final title = suffix.isEmpty ? j.v.title : '${j.v.title}$suffix';
      for (final f in fmts) {
        final name = '${_stem(_baseName(j.v), suffix)}.$f';
        final file = File('$dir/$name');
        if (st.dlSkipExist && await file.exists()) {
          j.files.add(file.path);
          continue;
        }
        await file.writeAsString(
          subText(
            f,
            lines,
            title: title,
            up: j.v.upName,
            bvid: j.v.bvid,
            lang: lang,
          ),
        );
        j.files.add(file.path);
        saved++;
      }
      where = await prettyDir(dir);
      if (i < parts.length - 1)
        await Future.delayed(Duration(milliseconds: 400 + _rand.nextInt(600)));
    }
    if (j.files.isEmpty) {
      throw _Skip(
        st.subUseAi
            ? '这个视频没有字幕（UP 没传，B站 也没生成 AI 字幕）'
            : '这个视频没有人工字幕（设置里可开「用 AI 字幕」）',
      );
    }
    if (saved == 0) throw _Skip('文件已存在，跳过（点一下可打开）');
    await Native.scan(j.files);
    final fl = fmts.map((e) => e.toUpperCase()).join('/');
    await _record(j, '字幕 $fl · $lang');
    await st.addLog('下载字幕「${j.v.upName}」${j.v.title}（$lang）');
    j.state = JobState.done;
    j.progress = 1;
    j.msg = '$lang · $fl · 已存到$where${noSub > 0 ? ' · $noSub 个分P没字幕' : ''}';
  }

  /// 只要音频：转 MP3，或（v1.2.0）原样存 M4A。转码时显示进度、剩余时间和倍速
  Future<void> _mp3(Job j) async {
    final api = BiliApi.I;
    final st = Store.I;
    final m4a = (j.afmt.isEmpty ? st.audioFmt : j.afmt) == 'm4a';
    final ext = m4a ? 'm4a' : 'mp3';
    final what = m4a ? 'M4A' : 'MP3';
    final tmp = '${await _partsDir()}/${j.partPrefix}';
    final parts = await _parts(j);
    final dir = await _dirFor(
      j,
      JobKind.mp3,
      multi: parts.length > 1,
    ); // MP3 一定有文件夹
    final kbps = st.mp3Kbps;
    final o = AudioOpts(
      kbps: kbps,
      fast: st.mp3Fast,
      keepRate: st.mp3KeepRate,
      mono: st.mp3Mono,
    );
    // 下载和转码各占多少进度：转 MP3 在老手机上比下载慢得多
    final dlShare = m4a ? 0.85 : 0.3;
    var saved = 0;
    var where = '';
    for (var i = 0; i < parts.length; i++) {
      final (cid, suffix) = parts[i];
      final name = '${_stem(_baseName(j.v), '${j.nameTag}$suffix')}.$ext';
      if (st.dlSkipExist && await File('$dir/$name').exists()) {
        j.files.add('$dir/$name');
        continue;
      }
      final p0 = i / parts.length, span = 1 / parts.length;
      final pre = parts.length > 1 ? 'P${i + 1}/${parts.length} ' : '';
      j.msg = '$pre获取地址…';
      _tick(force: true);
      final pick = j.v.isCourse
          ? await api.coursePick(j.v.asCourseEp, 32)
          : j.v.isPgc
          ? await api.pgcPick(j.v.pgcEp, j.v.aid, cid, 32)
          : await api.audioPick(j.v.bvid, cid);
      final src = '$tmp${cid}_a.m4s';
      final out = '$tmp${cid}_out.$ext';
      final segs = <String>[];
      var ok = false;
      try {
        if (pick.isDash) {
          if (pick.audioUrls.isEmpty) throw ApiError(-1, '这个视频没有音轨');
          await _fetch(j, pick.audioUrls, src, p0, p0 + span * dlShare, '$pre');
        } else {
          if (pick.segments.length != 1)
            throw ApiError(-1, '这个老视频是分段格式，暂不支持转 $what');
          await _fetch(
            j,
            pick.segments.first,
            src,
            p0,
            p0 + span * dlShare,
            '$pre',
          );
        }
        final title = suffix.isEmpty ? j.v.title : '${j.v.title}$suffix';
        final meta = {'title': title, 'artist': j.v.upName, 'album': album};
        if (m4a) {
          j.msg = '$pre存成 M4A（不转码）…';
          j.progress = p0 + span * 0.9;
          _tick(force: true);
          await _ffmpeg(j, m4aArgs(src, out, meta));
        } else {
          await _toMp3(
            j,
            src,
            out,
            o,
            meta,
            pre,
            p0 + span * dlShare,
            p0 + span,
            segs,
          );
        }
        where = await _deliver(j, File(out), name, dir);
        saved++;
        ok = true;
      } finally {
        await _rmAll(ok ? [src, out, ...segs] : [out, ...segs]);
      }
    }
    if (saved == 0) throw _Skip('文件已存在，跳过（点一下可打开）');
    await _dropParts(j);
    await st.addDownload();
    final label = m4a ? 'M4A 原音轨' : 'MP3 ${kbps}kbps';
    await _record(j, label);
    await st.addLog('下载 $what「${j.v.upName}」${j.v.title}（$label）');
    j.state = JobState.done;
    j.progress = 1;
    j.msg = '$label · 已存到$where${parts.length > 1 ? ' · $saved 个分P' : ''}';
  }

  /// 音频时长（秒）：先问 ffprobe，问不到用视频列表里的时长
  Future<double> _audioSec(String src, Job j) async {
    try {
      final d = await Ff.duration(src);
      if (d != null && d > 0) return d;
    } catch (e) {
      DlGuard.warn('读音频时长', e);
    }
    return durSec(j.v.duration).toDouble();
  }

  /// 转 MP3：带进度 / 剩余时间；长音频按核数分段并行，最后无损拼起来
  Future<void> _toMp3(
    Job j,
    String src,
    String out,
    AudioOpts o,
    Map<String, String> meta,
    String pre,
    double from,
    double to,
    List<String> segs,
  ) async {
    final st = Store.I;
    final total = await _audioSec(src, j);
    final n = autoParts(
      total,
      Platform.numberOfProcessors,
      enabled: st.mp3Parallel,
    );
    final ranges = splitRanges(total, n);
    final doneAt = List<double>.filled(ranges.length, 0);
    final sw = Stopwatch()..start();
    var last = DateTime.fromMillisecondsSinceEpoch(0);
    final what = n > 1 ? '转 MP3（$n 路并行）' : '转 MP3';
    void show({bool force = false}) {
      final now = DateTime.now();
      if (!force && now.difference(last).inMilliseconds < 700) return;
      last = now;
      final p = TranscodeProgress(
        doneAt.fold<double>(0, (a, b) => a + b),
        total,
        sw.elapsedMilliseconds / 1000,
      );
      j.msg = '$pre${p.text(what, guessSpeed: st.mp3SpeedX)}';
      j.progress = from + (to - from) * 0.98 * p.ratio;
      _tick(force: true);
    }

    show(force: true);
    if (ranges.length == 1) {
      await _ffmpeg(
        j,
        mp3Args(src, out, o, meta: meta),
        onTime: (t) {
          doneAt[0] = t;
          show();
        },
      );
    } else {
      for (var k = 0; k < ranges.length; k++) {
        segs.add('${out}_s$k.mp3');
      }
      final list = '${out}_list.txt';
      segs.add(list);
      await Future.wait([
        for (var k = 0; k < ranges.length; k++)
          _ffmpeg(
            j,
            mp3Args(src, segs[k], o, ss: ranges[k].$1, t: ranges[k].$2),
            extra: k > 0,
            onTime: (t) {
              doneAt[k] = t;
              show();
            },
          ),
      ]);
      j.msg = '$pre拼接 MP3…';
      _tick(force: true);
      await File(
        list,
      ).writeAsString(concatList(segs.sublist(0, ranges.length)));
      await _ffmpeg(j, concatArgs(list, out, meta));
    }
    final wall = sw.elapsedMilliseconds / 1000;
    // 记下这台手机的速度，下次开转前就能估时间（和上次平均一下，免得一次波动太大）
    if (total > 60 && wall > 1) {
      final sp = total / wall;
      final old = st.mp3SpeedX;
      st.mp3SpeedX = old > 0 ? (old + sp) / 2 : sp;
    }
    j.progress = to;
  }

  /// 一条动态的全部原图 → Pictures/B站小助手/动态/UP名/日期_动态id_序号.jpg
  Future<void> _dynImg(Job j) async {
    final st = Store.I;
    final pics = j.v.cover.split('\n').where((e) => e.isNotEmpty).toList();
    if (pics.isEmpty) throw ApiError(-1, '这条动态没有图片');
    final dir = '${await _prepare(JobKind.dynImg)}/${safeName(j.v.upName)}';
    await Directory(dir).create(recursive: true);
    final dt = DateTime.fromMillisecondsSinceEpoch(j.v.pubTs * 1000);
    final day =
        '${dt.year}${'${dt.month}'.padLeft(2, '0')}${'${dt.day}'.padLeft(2, '0')}';
    var saved = 0;
    final tmpDir = (await getTemporaryDirectory()).path;
    for (var i = 0; i < pics.length; i++) {
      if (j.stop) _cancelled();
      final url = pics[i];
      var ext = url.split('?').first.split('.').last.toLowerCase();
      if (!['jpg', 'jpeg', 'png', 'gif', 'webp'].contains(ext)) ext = 'jpg';
      final name = '${day}_${j.v.bvid}_${i + 1}.$ext';
      if (st.dlSkipExist && await File('$dir/$name').exists()) {
        j.files.add('$dir/$name');
        continue;
      }
      final tmp = '$tmpDir/dyn${j.id}_$i.$ext';
      try {
        final pre = '${i + 1}/${pics.length} ';
        await _fetch(
          j,
          [url],
          tmp,
          i / pics.length,
          (i + 1) / pics.length,
          pre,
          fast: false,
        );
        await _deliver(j, File(tmp), name, dir);
        saved++;
      } finally {
        final f = File(tmp);
        if (await f.exists()) await f.delete();
      }
      if (i < pics.length - 1)
        await Future.delayed(Duration(milliseconds: 200 + _rand.nextInt(300)));
    }
    if (saved == 0) throw _Skip('图片都已存在，跳过（点一下可打开）');
    await _record(j, '动态原图 ${pics.length} 张');
    j.state = JobState.done;
    j.progress = 1;
    j.msg = '$saved 张原图已存到${await prettyDir(dir)}';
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
        : _stem(_baseName(j.v), '');
    final name = '$base.$ext';
    if (st.dlSkipExist && await File('$dir/$name').exists()) {
      j.files.add('$dir/$name');
      throw _Skip('文件已存在，跳过（点一下可打开）');
    }
    final tmp = '${(await getTemporaryDirectory()).path}/img${j.id}.$ext';
    try {
      await _fetch(j, [url], tmp, 0, 0.95, '', fast: false);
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

/// v1.5：下载面板挑好的东西：下哪几种，视频要哪几个清晰度，音频要哪几种格式
class DlPlan {
  final Set<JobKind> kinds;

  /// 空 = 按设置里的清晰度
  final List<int> qns;

  /// 空 = 按设置里的格式；'mp3' / 'm4a'
  final List<String> afmts;
  const DlPlan(this.kinds, {this.qns = const [], this.afmts = const []});

  /// 拆成一条条要建的任务：（种类, 清晰度, 音频格式, 文件名要不要加标记）
  List<(JobKind, int, String, bool)> get variants => [
    for (final k in kinds)
      if (k == JobKind.video && qns.isNotEmpty)
        for (final q in qns) (k, q, '', qns.length > 1)
      else if (k == JobKind.mp3 && afmts.isNotEmpty)
        for (final f in afmts) (k, 0, f, afmts.length > 1)
      else
        (k, 0, '', false),
  ];

  /// 一共会建几种任务（每个视频）
  int get count => variants.length;
}
