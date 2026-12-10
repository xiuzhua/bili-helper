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

  /// 下载清晰度 qn：80=1080P 64=720P 32=480P 16=360P
  int get dlQn => _p.getInt('dlQn') ?? 80;
  set dlQn(int v) => _p.setInt('dlQn', v);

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
