// v1.3：每天的用量：下载流量、下载个数、投币、点赞。
// 只记在本机（Store 里一个 JSON），留最近 120 天；可以导出成表格。
import 'dart:convert';

import 'store.dart';

class DayUsage {
  int bytes = 0, files = 0, coins = 0, likes = 0;
  DayUsage();
  DayUsage.fromJson(Map m)
    : bytes = (m['b'] as num?)?.toInt() ?? 0,
      files = (m['f'] as num?)?.toInt() ?? 0,
      coins = (m['c'] as num?)?.toInt() ?? 0,
      likes = (m['l'] as num?)?.toInt() ?? 0;
  Map<String, int> toJson() => {'b': bytes, 'f': files, 'c': coins, 'l': likes};
}

String dayKey(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

String mbText(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(2)} GB'
    : '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';

class Usage {
  Usage._();

  static Map<String, DayUsage> _load() {
    try {
      final m = jsonDecode(Store.I.str('usageDays', '{}')) as Map;
      return {
        for (final e in m.entries)
          '${e.key}': DayUsage.fromJson(e.value as Map),
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> add({
    int bytes = 0,
    int files = 0,
    int coins = 0,
    int likes = 0,
    DateTime? at,
  }) async {
    try {
      final all = _load();
      final k = dayKey(at ?? DateTime.now());
      final d = all.putIfAbsent(k, DayUsage.new);
      d.bytes += bytes;
      d.files += files;
      d.coins += coins;
      d.likes += likes;
      final keys = all.keys.toList()..sort();
      for (final old in keys.take((keys.length - 120).clamp(0, keys.length))) {
        all.remove(old);
      }
      await Store.I.setStr(
        'usageDays',
        jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}),
      );
    } catch (_) {} // 测试里 Store 没初始化时不记
  }

  /// 最近 n 天（含今天），没数据的天填 0；最新的在最后
  static List<(String, DayUsage)> lastDays(int n, [DateTime? now]) {
    final all = _load();
    final t = now ?? DateTime.now();
    return [
      for (var i = n - 1; i >= 0; i--)
        () {
          final k = dayKey(DateTime(t.year, t.month, t.day - i));
          return (k, all[k] ?? DayUsage());
        }(),
    ];
  }

  /// 导出成 CSV（带 BOM，Excel 直接开）
  static String csv(List<(String, DayUsage)> days) {
    final b = StringBuffer('﻿日期,下载流量(MB),下载个数,投币,点赞\n');
    for (final (k, d) in days) {
      b.writeln(
        '$k,${(d.bytes / (1 << 20)).toStringAsFixed(1)},${d.files},${d.coins},${d.likes}',
      );
    }
    return b.toString();
  }
}

/// 最常看的 UP 主：按观看历史里出现的次数排
List<(String, int)> topUps(Iterable<String> upNames, {int n = 10}) {
  final c = <String, int>{};
  for (final u in upNames) {
    final k = u.trim();
    if (k.isNotEmpty) c[k] = (c[k] ?? 0) + 1;
  }
  final l = c.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  return [for (final e in l.take(n)) (e.key, e.value)];
}
