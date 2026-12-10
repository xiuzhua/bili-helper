import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

/// 本地存储：选中的 UP、已处理的视频、设置、日志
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

  /// 每天最多自动投几个币
  int get coinPerDay => _p.getInt('coinPerDay') ?? 1;
  set coinPerDay(int v) => _p.setInt('coinPerDay', v);

  /// 只处理多少小时内发布的视频
  int get withinHours => _p.getInt('withinHours') ?? 48;
  set withinHours(int v) => _p.setInt('withinHours', v);

  /// 每次巡检最多处理几个视频
  int get maxPerRun => _p.getInt('maxPerRun') ?? 10;
  set maxPerRun(int v) => _p.setInt('maxPerRun', v);

  // ---------- 今日投币计数 ----------
  String _today() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  int get coinsUsedToday =>
      _p.getString('coinDay') == _today() ? (_p.getInt('coinUsed') ?? 0) : 0;

  Future<void> addCoinUsed() async {
    final used = coinsUsedToday + 1;
    await _p.setString('coinDay', _today());
    await _p.setInt('coinUsed', used);
  }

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

  Future<void> clearAll() async {
    await _p.remove('ups');
    await _p.remove('done');
    await _p.remove('logs');
    await _p.remove('lastRun');
  }
}
