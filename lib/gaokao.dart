// v1.5：高考打卡页。倒计时 + 每天固定的几小块（物理 40 分钟、英语 30 分钟……），做完一块勾一块。
// 思路参考：PlainCEETimer（可以加好几个考试、自己改名字和日期）、自律番茄钟（每日打卡项、连续天数、最近 7 天）。
// 代码是自己写的。
import 'dart:convert';

import 'store.dart';
import 'study_focus.dart' show dayKey;

class Exam {
  final String name;
  final DateTime at;
  const Exam(this.name, this.at);

  Map<String, dynamic> toJson() => {'name': name, 'at': at.toIso8601String()};

  static Exam? fromJson(Object? j) {
    if (j is! Map) return null;
    final at = DateTime.tryParse('${j['at'] ?? ''}');
    final n = '${j['name'] ?? ''}'.trim();
    if (at == null || n.isEmpty) return null;
    return Exam(n, at);
  }
}

/// 每天要做的一小块
class StudyBlock {
  final String id;
  final String name;

  /// 多少分钟（0 = 不按时间算，比如「背 20 个单词」）
  final int minutes;

  /// 'words' = 今天的单词卡背完就自动勾上
  final String link;
  const StudyBlock(this.id, this.name, {this.minutes = 0, this.link = ''});

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'min': minutes,
    if (link.isNotEmpty) 'link': link,
  };

  static StudyBlock? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}';
    final n = '${j['name'] ?? ''}'.trim();
    if (id.isEmpty || n.isEmpty) return null;
    final m = j['min'];
    return StudyBlock(
      id,
      n,
      minutes: m is num ? m.toInt() : 0,
      link: '${j['link'] ?? ''}',
    );
  }

  String get label => minutes > 0 ? '$name $minutes 分钟' : name;
}

class Gaokao {
  /// 默认的考试：2027 年高考，6 月 7 日上午 9 点开考
  static final defaultExam = Exam('高考', DateTime(2027, 6, 7, 9));

  /// 默认的每日小块：物理 40、英语 30、数学 20、语文 10 分钟，再加单词卡（都能改）
  static const defaultBlocks = [
    StudyBlock('phy', '物理', minutes: 40),
    StudyBlock('eng', '英语', minutes: 30),
    StudyBlock('math', '数学', minutes: 20),
    StudyBlock('chn', '语文', minutes: 10),
    StudyBlock('words', '背今天的单词卡', link: 'words'),
  ];

  static List<Exam> get exams {
    try {
      final raw = Store.I.str('gkExams', '');
      if (raw.isEmpty) return [defaultExam];
      return [for (final e in jsonDecode(raw) as List) ?Exam.fromJson(e)];
    } catch (_) {
      return [defaultExam];
    }
  }

  static Future<void> setExams(List<Exam> l) =>
      Store.I.setStr('gkExams', jsonEncode([for (final e in l) e.toJson()]));

  /// 最近的、还没到的考试；都过了就返回最后一个
  static Exam? next({DateTime? now}) {
    final t = now ?? DateTime.now();
    final l = [...exams]..sort((a, b) => a.at.compareTo(b.at));
    if (l.isEmpty) return null;
    return l.firstWhere((e) => e.at.isAfter(t), orElse: () => l.last);
  }

  /// 还剩几天（按日历天算：今天到考试那天差几天）
  static int daysLeft(Exam e, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final a = DateTime(t.year, t.month, t.day);
    final b = DateTime(e.at.year, e.at.month, e.at.day);
    return b.difference(a).inDays;
  }

  static List<StudyBlock> get blocks {
    try {
      final raw = Store.I.str('gkBlocks', '');
      if (raw.isEmpty) return defaultBlocks;
      return [for (final e in jsonDecode(raw) as List) ?StudyBlock.fromJson(e)];
    } catch (_) {
      return defaultBlocks;
    }
  }

  static Future<void> setBlocks(List<StudyBlock> l) =>
      Store.I.setStr('gkBlocks', jsonEncode([for (final b in l) b.toJson()]));

  // ---------------- 打卡 ----------------

  static Map<String, Set<String>> get ticks {
    try {
      final m = jsonDecode(Store.I.str('gkTicks', '{}')) as Map;
      return {
        for (final e in m.entries)
          if (e.value is List)
            '${e.key}': {for (final x in e.value as List) '$x'},
      };
    } catch (_) {
      return {};
    }
  }

  static Set<String> doneOn(DateTime day) => ticks[dayKey(day)] ?? {};

  static Future<void> tick(String id, bool done, {DateTime? now}) async {
    final m = ticks;
    final k = dayKey(now ?? DateTime.now());
    final s = m[k] ?? <String>{};
    if (done) {
      s.add(id);
    } else {
      s.remove(id);
    }
    m[k] = s;
    // 只留最近 400 天
    final keys = m.keys.toList()..sort();
    if (keys.length > 400) {
      for (final x in keys.take(keys.length - 400)) {
        m.remove(x);
      }
    }
    await Store.I.setStr(
      'gkTicks',
      jsonEncode({for (final e in m.entries) e.key: e.value.toList()}),
    );
  }

  /// 那天做完了几成（0～1）
  static double ratioOn(DateTime day, {List<StudyBlock>? bl}) {
    final b = bl ?? blocks;
    if (b.isEmpty) return 0;
    final d = doneOn(day);
    return b.where((x) => d.contains(x.id)).length / b.length;
  }

  /// 连续全部做完的天数。今天还没做完不算断（从昨天往前数）
  static int streak({DateTime? now}) {
    final t = now ?? DateTime.now();
    final b = blocks;
    if (b.isEmpty) return 0;
    var day = DateTime(t.year, t.month, t.day);
    var n = 0;
    if (ratioOn(day, bl: b) >= 1) n++;
    day = day.subtract(const Duration(days: 1));
    while (ratioOn(day, bl: b) >= 1) {
      n++;
      day = day.subtract(const Duration(days: 1));
      if (n > 1000) break;
    }
    return n;
  }

  /// 今天的单词卡背完了：勾上链接到单词卡的那一块
  static Future<void> wordsDone({DateTime? now}) async {
    for (final b in blocks) {
      if (b.link == 'words') await tick(b.id, true, now: now);
    }
  }

  /// 新块的 id
  static String newId() => 'b${DateTime.now().microsecondsSinceEpoch}';
}
