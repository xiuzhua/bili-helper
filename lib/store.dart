import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// 本地存储：选中的 UP、已处理的视频、设置、统计、日志
class Store {
  Store._();
  static final Store I = Store._();
  late SharedPreferences _p;

  Future<void> init() async => _p = await SharedPreferences.getInstance();

  // ---------- 选中的 UP ----------
  List<UpInfo> get selectedUps => (_p.getStringList('ups') ?? const [])
      .map((s) => UpInfo.fromJson(jsonDecode(s) as Map<String, dynamic>))
      .toList();

  Future<void> setSelectedUps(List<UpInfo> ups) =>
      _p.setStringList('ups', ups.map((u) => jsonEncode(u.toJson())).toList());

  /// 只点赞、不投币的 UP
  Set<int> get noCoinMids =>
      (_p.getStringList('noCoin') ?? const []).map(int.parse).toSet();

  Future<void> setNoCoin(int mid, bool noCoin) async {
    final s = noCoinMids;
    noCoin ? s.add(mid) : s.remove(mid);
    await _p.setStringList('noCoin', s.map((e) => '$e').toList());
  }

  // ---------- 已处理的视频（避免重复操作） ----------
  Set<int> get doneAids =>
      (_p.getStringList('done') ?? const []).map(int.parse).toSet();

  Future<void> addDone(int aid) async {
    final l = _p.getStringList('done') ?? <String>[];
    l.add('$aid');
    if (l.length > 1000) l.removeRange(0, l.length - 1000);
    await _p.setStringList('done', l);
  }

  // ---------- 设置 ----------
  bool get autoLike => _p.getBool('autoLike') ?? true;
  set autoLike(bool v) => _p.setBool('autoLike', v);

  bool get autoCoin => _p.getBool('autoCoin') ?? false;
  set autoCoin(bool v) => _p.setBool('autoCoin', v);

  /// 每天最多自动投几个币（随便设）
  int get coinPerDay => _p.getInt('coinPerDay') ?? 1;
  set coinPerDay(int v) => _p.setInt('coinPerDay', v);

  /// 每个视频投几个币：1 或 2（转载视频 B站 只允许 1 个）
  int get coinPerVideo => _p.getInt('coinPerVideo') ?? 1;
  set coinPerVideo(int v) => _p.setInt('coinPerVideo', v);

  /// 账户里至少留几个币不动
  int get coinReserve => _p.getInt('coinReserve') ?? 0;
  set coinReserve(int v) => _p.setInt('coinReserve', v);

  /// 每位 UP 只看最新几个视频
  int get perUp => _p.getInt('perUp') ?? 1;
  set perUp(int v) => _p.setInt('perUp', v);

  /// 每次巡检最多处理几个视频
  int get maxPerRun => _p.getInt('maxPerRun') ?? 10;
  set maxPerRun(int v) => _p.setInt('maxPerRun', v);

  /// 每日经验任务：自动观看 + 分享一个视频
  bool get dailyTask => _p.getBool('dailyTask') ?? true;
  set dailyTask(bool v) => _p.setBool('dailyTask', v);

  /// 打开 / 切回 App 时，距上次巡检超过多少分钟就自动巡检
  int get autoGapMin => _p.getInt('autoGapMin') ?? 20;
  set autoGapMin(int v) => _p.setInt('autoGapMin', v);

  /// 下载清晰度 qn（见 api.dart qnLabel）；B站 不给这么高时自动取能拿到的最高档
  int get dlQn => _p.getInt('dlQn') ?? 80;
  set dlQn(int v) => _p.setInt('dlQn', v);

  /// 视频编码偏好：avc（兼容最好）/ hevc（同画质更小）/ av1（最小，老手机放不了）
  String get dlCodec => _p.getString('dlCodec') ?? 'avc';
  set dlCodec(String v) => _p.setString('dlCodec', v);

  /// 有无损 / 杜比音轨时优先用（一般要大会员）
  bool get dlHiRes => _p.getBool('dlHiRes') ?? false;
  set dlHiRes(bool v) => _p.setBool('dlHiRes', v);

  /// 同时下载几个
  int get dlConcurrency => _p.getInt('dlConcurrency') ?? 2;
  set dlConcurrency(int v) => _p.setInt('dlConcurrency', v);

  /// 自定义下载目录；空 = 视频 / 图片进相册「B站小助手」，MP3 进 Music/B站小助手
  String get dlDir => _p.getString('dlDir') ?? '';
  set dlDir(String v) => _p.setString('dlDir', v);

  /// 自定义目录下按类型分子文件夹（视频 / 音乐 / 封面 / 头像）
  bool get dlSubDirs => _p.getBool('dlSubDirs') ?? true;
  set dlSubDirs(bool v) => _p.setBool('dlSubDirs', v);

  /// 文件命名：0 = 标题，1 = UP主 - 标题，2 = 标题 [BV号]
  int get dlNaming => _p.getInt('dlNaming') ?? 1;
  set dlNaming(int v) => _p.setInt('dlNaming', v);

  /// 自定义目录里已有同名文件就跳过
  bool get dlSkipExist => _p.getBool('dlSkipExist') ?? true;
  set dlSkipExist(bool v) => _p.setBool('dlSkipExist', v);

  /// MP3 码率 kbps（CBR，44.1kHz 立体声）
  int get mp3Kbps => _p.getInt('mp3Kbps') ?? 192;
  set mp3Kbps(int v) => _p.setInt('mp3Kbps', v);

  /// 多 P 视频：true = 全部分 P 都下，false = 只下 P1
  bool get dlAllParts => _p.getBool('dlAllParts') ?? true;
  set dlAllParts(bool v) => _p.setBool('dlAllParts', v);

  // ---------- 推荐 @ 人 ----------
  /// 上次 @ 用的评论模板
  String get atTemplate => _p.getString('atTemplate') ?? '这个好好笑哈哈哈';
  set atTemplate(String v) => _p.setString('atTemplate', v);

  /// 每条评论之间至少隔几秒
  int get atGapSec => _p.getInt('atGapSec') ?? 30;
  set atGapSec(int v) => _p.setInt('atGapSec', v);

  // ---------- 前台定时巡检 ----------
  /// App 开着时，每隔多少分钟自动巡检一次；0 = 关（只在打开 / 切回 App 时检查）
  int get pollMin => _p.getInt('pollMin') ?? 0;
  set pollMin(int v) => _p.setInt('pollMin', v);

  /// 批量操作时，每个视频之间至少等几秒（防风控）
  int get batchGapSec => _p.getInt('batchGapSec') ?? 4;
  set batchGapSec(int v) => _p.setInt('batchGapSec', v);

  /// 累计下载数
  int get totalDownloads => _p.getInt('totalDownloads') ?? 0;
  Future<void> addDownload() => _p.setInt('totalDownloads', totalDownloads + 1);

  // ---------- 今日投币计数 ----------
  String _today() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  int get coinsUsedToday =>
      _p.getString('coinDay') == _today() ? (_p.getInt('coinUsed') ?? 0) : 0;

  Future<void> addCoinUsed([int n = 1]) async {
    final used = coinsUsedToday + n;
    await _p.setString('coinDay', _today());
    await _p.setInt('coinUsed', used);
    await _p.setInt('totalCoins', totalCoins + n);
  }

  /// 手动批量投的币：只记累计，不占"每天自动投币"的额度
  Future<void> addCoinManual(int n) => _p.setInt('totalCoins', totalCoins + n);

  // ---------- 累计统计 ----------
  int get totalLikes => _p.getInt('totalLikes') ?? 0;
  int get totalCoins => _p.getInt('totalCoins') ?? 0;
  int get totalRuns => _p.getInt('totalRuns') ?? 0;
  Future<void> addLike() => _p.setInt('totalLikes', totalLikes + 1);
  Future<void> addRun() => _p.setInt('totalRuns', totalRuns + 1);

  // ---------- 上次巡检时间 ----------
  int get lastRunMs => _p.getInt('lastRun') ?? 0;
  set lastRunMs(int v) => _p.setInt('lastRun', v);

  // ---------- 日志 ----------
  List<String> get logs => _p.getStringList('logs') ?? const [];

  Future<void> addLog(String s) async {
    final n = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    final line = '${two(n.month)}-${two(n.day)} ${two(n.hour)}:${two(n.minute)}  $s';
    final l = _p.getStringList('logs') ?? <String>[];
    l.insert(0, line);
    if (l.length > 300) l.removeRange(300, l.length);
    await _p.setStringList('logs', l);
  }

  Future<void> clearLogs() => _p.remove('logs');

  Future<void> clearAll() async {
    for (final k in ['ups', 'noCoin', 'done', 'logs', 'lastRun']) {
      await _p.remove(k);
    }
  }
}
