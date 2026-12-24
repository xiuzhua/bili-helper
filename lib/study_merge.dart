// v1.7.3：学习数据跟着备份走。导入时和这台手机上的合并，不覆盖：
// 同一道错题 / 同一个单词，谁最近做过就听谁的；这台有、备份里没有的一律留着。
import 'dart:convert';
import 'dart:math';

import 'ai_learn.dart' show Diagnosis;
import 'ai_study.dart';
import 'gaokao.dart';
import 'keep.dart';
import 'lesson.dart';
import 'notebook.dart';
import 'study_focus.dart';
import 'study_plan.dart';
import 'words.dart';

typedef _Merge = String Function(Object? mine, Object? theirs);

/// 要合并的学习数据（除了 planWeak 是列表，存的都是 JSON 文字）
const studyMergeKeys = <String>{
  'studyWrong',
  'wrongTopics',
  'wordProg',
  'wordCards',
  'notebooks',
  'lessonLog',
  'planExams',
  'planWeak',
  'planWeek',
  'gkExams',
  'gkBlocks',
  'gkTicks',
  'focusDays',
  'focusFolders',
  'focusCourseVids',
};

final _mergers = <String, _Merge>{
  'studyWrong': _wrong,
  'wrongTopics': _topics,
  'wordProg': _wordProg,
  'wordCards': _wordCards,
  'notebooks': _notebooks,
  'lessonLog': _lessons,
  'planExams': _exams,
  'planWeek': _week,
  'gkExams': _gkExams,
  'gkBlocks': _gkBlocks,
  'gkTicks': _ticks,
  'focusDays': _days,
  'focusFolders': _folders,
  'focusCourseVids': _courseVids,
};

/// 导入前把这台的学习数据都读一遍：读不出来的，读的时候就会留好原件（keep.dart）
void readMine() {
  WordBook.I
    ..prog
    ..extra;
  WrongBook.all();
  Diagnosis.tags;
  Notebooks.all();
  Lessons.all();
  StudyPlan.exams;
  StudyPlan.saved;
  Gaokao.exams;
  Gaokao.blocks;
  Gaokao.ticks;
  StudyFocus.I
    ..days
    ..folders
    ..courseVids;
}

/// 这台的 [mine]（没有就是 null）和备份里的 [theirs] 合起来。没有新东西就原样返回 [mine]
Object? mergeStudy(String key, Object? mine, Object theirs) {
  try {
    if (key == 'planWeak') {
      final a = mine is List ? [for (final x in mine) '$x'] : <String>[];
      final b = theirs is List ? [for (final x in theirs) '$x'] : <String>[];
      final all = {...a, ...b};
      return all.length == a.length ? mine : all.toList();
    }
    final f = _mergers[key];
    if (f == null || theirs is! String || theirs.isEmpty) return mine;
    final merged = f(mine, theirs);
    // 和「只有这台的」整理出来一样 = 备份里没有新东西
    return merged == f(mine, null) ? mine : merged;
  } catch (_) {
    return mine; // 备份里的坏了就当没有，不能把这台的弄丢
  }
}

// ---------------- 小工具 ----------------

List<Object?> _list(Object? s) {
  if (s is! String || s.isEmpty) return const [];
  return Salvage.list(s).$1; // 断了一截的也把还完整的捡出来
}

Map<String, Object?> _map(Object? s) {
  if (s is! String || s.isEmpty) return {};
  return {...Salvage.map(s).$1};
}

/// 一条条读，坏的那条跳过
List<T> _read<T>(Object? s, T? Function(Object? j) f) {
  final out = <T>[];
  for (final e in _list(s)) {
    try {
      final v = f(e);
      if (v != null) out.add(v);
    } catch (_) {}
  }
  return out;
}

int _n(Object? x) => x is num ? x.toInt() : 0;

/// 日期当键的只留最近 400 天（和平时存的规矩一样）
Map<String, T> _last400<T>(Map<String, T> m) {
  final keys = m.keys.toList()..sort();
  return {for (final k in keys.skip(max(0, keys.length - 400))) k: m[k] as T};
}

/// 按 [id] 去重，这台的在前、冲突时用这台的
List<T> _union<T>(List<T> a, List<T> b, String Function(T) id) {
  final seen = <String>{};
  return [
    for (final x in [...a, ...b])
      if (seen.add(id(x))) x,
  ];
}

// ---------------- 各种数据 ----------------

int _wrongAt(WrongQ w) =>
    w.last > 0 ? w.last : w.lastDay.millisecondsSinceEpoch;

String _wrong(Object? mine, Object? theirs) {
  final m = <String, WrongQ>{};
  for (final w in [
    ..._read(mine, WrongQ.fromJson),
    // 照片没进备份，那边的路径在这台上没用
    for (final w in _read(theirs, WrongQ.fromJson)) w..img = '',
  ]) {
    final a = m[w.key];
    if (a == null) {
      m[w.key] = w;
      continue;
    }
    final (win, lose) = _wrongAt(w) > _wrongAt(a) ? (w, a) : (a, w);
    win.wrong = max(win.wrong, lose.wrong);
    if (win.why.isEmpty) win.why = lose.why;
    if (win.img.isEmpty) win.img = lose.img;
    m[w.key] = win;
  }
  return WrongBook.encode(
    m.values.toList()..sort((a, b) {
      final c = b.ts.compareTo(a.ts);
      return c != 0 ? c : a.key.compareTo(b.key);
    }),
  );
}

String _topics(Object? mine, Object? theirs) {
  final out = <String, Object?>{};
  for (final m in [_map(theirs), _map(mine)]) {
    for (final e in m.entries) {
      if (e.value is Map) out[e.key] = e.value;
    }
  }
  final keys = out.keys.toList()..sort();
  return jsonEncode({for (final k in keys) k: out[k]});
}

String _wordProg(Object? mine, Object? theirs) {
  final out = <String, WordProg>{
    for (final e in _map(mine).entries) e.key: WordProg.fromJson(e.value),
  };
  int at(WordProg p) => p.lastDay?.millisecondsSinceEpoch ?? 0;
  for (final e in _map(theirs).entries) {
    if (e.value is! Map) continue;
    final b = WordProg.fromJson(e.value);
    final a = out[e.key];
    if (a == null) {
      out[e.key] = b;
      continue;
    }
    final win = at(b) > at(a) ? b : a;
    win.misses = max(a.misses, b.misses);
    out[e.key] = win;
  }
  return jsonEncode({for (final e in out.entries) e.key: e.value.toJson()});
}

String _wordCards(Object? mine, Object? theirs) => jsonEncode([
  for (final c in _union(
    _read(mine, WordCard.fromJson),
    _read(theirs, WordCard.fromJson),
    (c) => c.key,
  ).take(3000))
    c.toJson(),
]);

String _notebooks(Object? mine, Object? theirs) {
  Map<String, dynamic>? read(Object? j) => Notebook.fromJson(j)?.toJson();
  final out = <String, Map<String, dynamic>>{
    for (final n in _read(mine, read)) '${n['id']}': n,
  };
  Map<String, int> maxOf(Object? a, Object? b) {
    final m = <String, int>{};
    for (final x in [a, b]) {
      if (x is! Map) continue;
      for (final e in x.entries) {
        m['${e.key}'] = max(m['${e.key}'] ?? 0, _n(e.value));
      }
    }
    return m;
  }

  for (final b in _read(theirs, read)) {
    final a = out['${b['id']}'];
    if (a == null) {
      out['${b['id']}'] = b;
      continue;
    }
    a['srcs'] = _union(
      a['srcs'] as List,
      b['srcs'] as List,
      (s) => '${(s as Map)['b']}_${s['c']}',
    ).take(Notebooks.maxSrcs).toList();
    a['learned'] = maxOf(a['learned'], b['learned']);
    a['reviewed'] = maxOf(a['reviewed'], b['reviewed']);
    if (_n(a['planMin']) == 0) {
      a['planMin'] = b['planMin'];
      a['planStart'] = b['planStart'];
    }
  }
  return jsonEncode(out.values.toList());
}

String _lessons(Object? mine, Object? theirs) {
  final m = <String, LessonRec>{};
  for (final r in [
    ..._read(mine, LessonRec.fromJson),
    ..._read(theirs, LessonRec.fromJson),
  ]) {
    final a = m[r.id];
    if (a == null) {
      m[r.id] = r;
      continue;
    }
    final (win, lose) = r.at > a.at ? (r, a) : (a, r);
    m[r.id] = win.total > 0
        ? win
        : win.copyWith(right: lose.right, total: lose.total);
  }
  final l = m.values.toList()
    ..sort((a, b) {
      final c = b.at.compareTo(a.at);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  return jsonEncode([for (final r in l.take(Lessons.maxKeep)) r.toJson()]);
}

String _dayOf(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${t.year}-${t.month}-${t.day}';
}

String _exams(Object? mine, Object? theirs) {
  final l = _union(
    _read(mine, ExamScore.fromJson),
    _read(theirs, ExamScore.fromJson),
    (e) => '${e.name}|${_dayOf(e.at)}',
  )..sort((a, b) => b.at.compareTo(a.at));
  return jsonEncode([for (final e in l.take(20)) e.toJson()]);
}

/// 周计划：谁的周新用谁的；同一周用这台的，勾过的并在一起
String _week(Object? mine, Object? theirs) {
  WeekPlan? read(Object? s) =>
      s is String && s.isNotEmpty ? WeekPlan.fromJson(_map(s)) : null;
  final a = read(mine), b = read(theirs);
  if (a == null || b == null) return jsonEncode((a ?? b)?.toJson());
  final c = b.week.compareTo(a.week);
  if (c > 0) return jsonEncode(b.toJson());
  if (c == 0) a.ticked.addAll(b.ticked);
  return jsonEncode(a.toJson());
}

String _gkExams(Object? mine, Object? theirs) => jsonEncode([
  for (final e in _union(
    _read(mine, Exam.fromJson),
    _read(theirs, Exam.fromJson),
    (e) => '${e.name}|${_dayOf(e.at.millisecondsSinceEpoch)}',
  ))
    e.toJson(),
]);

/// 每日小块：这台改过就用这台的（多出一块会让以前的连续打卡断掉）
String _gkBlocks(Object? mine, Object? theirs) {
  final a = _read(mine, StudyBlock.fromJson);
  final l = mine is String && mine.isNotEmpty
      ? a
      : _read(theirs, StudyBlock.fromJson);
  return jsonEncode([for (final b in l) b.toJson()]);
}

String _ticks(Object? mine, Object? theirs) {
  final m = <String, Set<String>>{};
  for (final x in [_map(mine), _map(theirs)]) {
    for (final e in x.entries) {
      final v = e.value;
      if (v is List) (m[e.key] ??= {}).addAll([for (final i in v) '$i']);
    }
  }
  return jsonEncode({
    for (final e in _last400(m).entries) e.key: e.value.toList(),
  });
}

String _days(Object? mine, Object? theirs) {
  final m = <String, int>{};
  for (final x in [_map(mine), _map(theirs)]) {
    for (final e in x.entries) {
      if (e.value is num) m[e.key] = max(m[e.key] ?? 0, _n(e.value));
    }
  }
  return jsonEncode(_last400(m));
}

String _folders(Object? mine, Object? theirs) {
  Map<String, Object?>? read(Object? j) => j is Map && _n(j['id']) > 0
      ? {
          'id': _n(j['id']),
          'title': '${j['title'] ?? ''}',
          'season': j['season'] == true,
        }
      : null;
  return jsonEncode(
    _union(
      _read(mine, read),
      _read(theirs, read),
      (f) => '${f['season']}_${f['id']}',
    ),
  );
}

String _courseVids(Object? mine, Object? theirs) {
  final out = <String, List<Object?>>{};
  final seen = <String>{};
  for (final x in [_map(mine), _map(theirs)]) {
    for (final e in x.entries) {
      final v = e.value;
      if (v is! List) continue;
      for (final i in v) {
        if (i is! Map) continue;
        final id = '${i['bvid'] ?? ''}';
        if (id.isNotEmpty && seen.add(id)) (out[e.key] ??= []).add(i);
      }
    }
  }
  return jsonEncode(out);
}
