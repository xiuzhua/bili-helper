// v1.4-C1：AI 用量统计。每次调用模型记一笔：哪天、哪个模型、几次、输入 / 输出多少 token。
// 接口没返回用量时按字数估一个数，界面上标「约」。
import 'dart:convert';

import 'store.dart';

class AiUse {
  int calls;
  int inTok;
  int outTok;

  /// 有几次是估的（接口没给用量）
  int est;
  AiUse([this.calls = 0, this.inTok = 0, this.outTok = 0, this.est = 0]);

  int get total => inTok + outTok;

  void addAll(AiUse o) {
    calls += o.calls;
    inTok += o.inTok;
    outTok += o.outTok;
    est += o.est;
  }

  List<int> toJson() => [calls, inTok, outTok, est];
  static AiUse fromJson(Object? j) {
    final l = j is List ? j : const [];
    int at(int i) => i < l.length && l[i] is num ? (l[i] as num).toInt() : 0;
    return AiUse(at(0), at(1), at(2), at(3));
  }
}

class AiUsage {
  static const _key = 'aiUsage';

  /// 最多留多少天
  static const keepDays = 120;

  /// 测试用：不读写 Store
  static Map<String, Map<String, AiUse>>? memory;

  static String day(DateTime t) =>
      '${t.year}-${'${t.month}'.padLeft(2, '0')}-${'${t.day}'.padLeft(2, '0')}';

  /// 粗估 token：中文大约一字一个多，英文大约四个字母一个
  static int estimate(String s) {
    var cjk = 0;
    for (final r in s.runes) {
      if (r >= 0x2E80) cjk++;
    }
    return (cjk * 1.2 + (s.length - cjk) / 4).ceil();
  }

  static Map<String, Map<String, AiUse>> load() {
    if (memory != null) return memory!;
    try {
      final j = jsonDecode(Store.I.str(_key, '{}'));
      if (j is! Map) return {};
      return {
        for (final e in j.entries)
          if (e.value is Map)
            '${e.key}': {
              for (final m in (e.value as Map).entries)
                '${m.key}': AiUse.fromJson(m.value),
            },
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _save(Map<String, Map<String, AiUse>> all) async {
    final days = all.keys.toList()..sort();
    while (days.length > keepDays) {
      all.remove(days.removeAt(0));
    }
    if (memory != null) {
      memory = all;
      return;
    }
    try {
      await Store.I.setStr(
        _key,
        jsonEncode({
          for (final d in all.entries)
            d.key: {for (final m in d.value.entries) m.key: m.value.toJson()},
        }),
      );
    } catch (_) {}
  }

  static Future<void>? _chain;

  /// 记一笔。[inTok] / [outTok] 为 0 时用 [inText] / [outText] 估
  static Future<void> add(
    String model, {
    int inTok = 0,
    int outTok = 0,
    String inText = '',
    String outText = '',
    DateTime? at,
  }) {
    final guess = inTok <= 0 && outTok <= 0;
    final u = AiUse(
      1,
      inTok > 0 ? inTok : (guess ? estimate(inText) : 0),
      outTok > 0 ? outTok : (guess ? estimate(outText) : 0),
      guess ? 1 : 0,
    );
    final name = model.trim().isEmpty ? '未命名模型' : model.trim();
    final d = day(at ?? DateTime.now());
    Future<void> run() async {
      final all = load();
      (all[d] ??= {}).putIfAbsent(name, AiUse.new).addAll(u);
      await _save(all);
    }

    // 排队写，免得并发时互相覆盖
    final f = (_chain ?? Future.value()).then((_) => run());
    _chain = f.catchError((_) {});
    return f;
  }

  /// 某一天按模型分的用量
  static Map<String, AiUse> ofDay(DateTime t) => load()[day(t)] ?? {};

  /// 最近 [n] 天每天的合计（从早到晚，没用的天是 0）
  static List<(String, AiUse)> lastDays(int n, {DateTime? now}) {
    final all = load();
    final today = now ?? DateTime.now();
    return [
      for (var i = n - 1; i >= 0; i--)
        () {
          final d = day(today.subtract(Duration(days: i)));
          final sum = AiUse();
          for (final u in (all[d] ?? const <String, AiUse>{}).values) {
            sum.addAll(u);
          }
          return (d, sum);
        }(),
    ];
  }

  /// 全部日子按模型合计
  static Map<String, AiUse> byModel() {
    final out = <String, AiUse>{};
    for (final d in load().values) {
      for (final e in d.entries) {
        out.putIfAbsent(e.key, AiUse.new).addAll(e.value);
      }
    }
    return out;
  }

  static Future<void> clear() async {
    if (memory != null) {
      memory = {};
      return;
    }
    await Store.I.drop(_key);
  }

  /// 12345 → 1.2 万
  static String fmt(int n) {
    if (n >= 100000000) return '${(n / 100000000).toStringAsFixed(1)} 亿';
    if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)} 万';
    return '$n';
  }
}
