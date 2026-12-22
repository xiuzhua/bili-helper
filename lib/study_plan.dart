// v1.7：学习计划。录入月考成绩、勾上弱项，按「每周能学多少分钟」把时间分给各科（分数越低分得越多），
// 再从你挑的网课收藏夹 / 合集、收藏夹整理出的网课、学习笔记本里挑这周要看的视频。
// 看完一节（网课笔记里记了）就自动算完成，首页和专注主页能一眼看到这周的进度。
// 思路参考：Study Planner 类开源 App（每周目标 + 进度条）、自适应学习里「弱项多分时间」的做法。代码是自己写的。
import 'dart:convert';
import 'dart:math';

import 'api.dart';
import 'learn_along.dart';
import 'lesson.dart';
import 'notebook.dart';
import 'store.dart';
import 'study_focus.dart';

/// 一次月考
class ExamScore {
  final String name;

  /// 考试那天（毫秒）
  final int at;

  /// 科目 → 分数（没考的科目不在里面）
  final Map<String, int> scores;

  /// 科目 → 满分（不填按语数英 150、其他 100）
  final Map<String, int> full;
  const ExamScore(this.name, this.at, this.scores, {this.full = const {}});

  int fullOf(String s) => full[s] ?? fullMark(s);

  /// 得分率 0～1
  double ratio(String s) {
    final v = scores[s];
    if (v == null) return 0;
    return (v / max(1, fullOf(s))).clamp(0.0, 1.0);
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'at': at,
    'scores': scores,
    if (full.isNotEmpty) 'full': full,
  };

  static ExamScore? fromJson(Object? j) {
    if (j is! Map) return null;
    Map<String, int> m(Object? x) => {
      if (x is Map)
        for (final e in x.entries)
          if (e.value is num) '${e.key}': (e.value as num).toInt(),
    };
    final sc = m(j['scores']);
    if (sc.isEmpty) return null;
    return ExamScore(
      '${j['name'] ?? '月考'}',
      j['at'] is num ? (j['at'] as num).toInt() : 0,
      sc,
      full: m(j['full']),
    );
  }
}

/// 计划里的一个视频
class PlanVid {
  final String bvid;
  final int aid;
  final int cid;
  final String title;
  final String up;
  final String cover;

  /// 秒；不知道是 0
  final int sec;
  final String subject;
  const PlanVid({
    required this.bvid,
    this.aid = 0,
    this.cid = 0,
    required this.title,
    this.up = '',
    this.cover = '',
    this.sec = 0,
    required this.subject,
  });

  factory PlanVid.of(VideoItem v, String subject) => PlanVid(
    bvid: v.bvid,
    aid: v.aid,
    cid: v.cids.length == 1 ? v.cids.first : 0,
    title: v.title,
    up: v.upName,
    cover: v.cover,
    sec: durSec(v.duration),
    subject: subject,
  );

  VideoItem get video => VideoItem(
    aid: aid,
    bvid: bvid,
    title: title,
    upMid: 0,
    upName: up,
    pubTs: 0,
    cover: cover,
    duration: sec > 0 ? _dur(sec) : '',
    cids: [if (cid > 0) cid],
  );

  static String _dur(int s) => '${s ~/ 60}:${'${s % 60}'.padLeft(2, '0')}';

  /// 按多少分钟算进计划：看视频 × 1.2（暂停、做题），不知道时长按 15 分钟
  int get costMin => sec > 0 ? max(1, (sec * 1.2 / 60).round()) : 15;

  Map<String, dynamic> toJson() => {
    'b': bvid,
    if (aid > 0) 'a': aid,
    if (cid > 0) 'c': cid,
    't': title,
    if (up.isNotEmpty) 'u': up,
    if (cover.isNotEmpty) 'v': cover,
    if (sec > 0) 's': sec,
    'sub': subject,
  };

  static PlanVid? fromJson(Object? j) {
    if (j is! Map) return null;
    final b = '${j['b'] ?? ''}';
    if (b.isEmpty) return null;
    int n(Object? x) => x is num ? x.toInt() : 0;
    return PlanVid(
      bvid: b,
      aid: n(j['a']),
      cid: n(j['c']),
      title: '${j['t'] ?? ''}',
      up: '${j['u'] ?? ''}',
      cover: '${j['v'] ?? ''}',
      sec: n(j['s']),
      subject: '${j['sub'] ?? ''}',
    );
  }
}

/// 一周的计划
class WeekPlan {
  /// 这周一的日期键（2026-12-21）
  final String week;
  final List<PlanVid> items;

  /// 科目 → 这周分到几分钟
  final Map<String, int> minutes;

  /// 自己手动勾掉的（没在网课笔记里记，比如在 B站 App 里看的）
  final Set<String> ticked;

  /// 想学但收藏里找不到网课的科目
  final List<String> gaps;
  WeekPlan(
    this.week,
    this.items, {
    this.minutes = const {},
    Set<String>? ticked,
    this.gaps = const [],
  }) : ticked = ticked ?? {};

  Map<String, dynamic> toJson() => {
    'week': week,
    'items': [for (final v in items) v.toJson()],
    'min': minutes,
    'ticked': ticked.toList(),
    'gaps': gaps,
  };

  static WeekPlan? fromJson(Object? j) {
    if (j is! Map || j['week'] is! String) return null;
    return WeekPlan(
      j['week'] as String,
      [for (final e in (j['items'] as List?) ?? const []) ?PlanVid.fromJson(e)],
      minutes: {
        if (j['min'] is Map)
          for (final e in (j['min'] as Map).entries)
            if (e.value is num) '${e.key}': (e.value as num).toInt(),
      },
      ticked: {for (final x in (j['ticked'] as List?) ?? const []) '$x'},
      gaps: [for (final x in (j['gaps'] as List?) ?? const []) '$x'],
    );
  }
}

/// 这周一 0 点
DateTime weekStart(DateTime t) {
  final d = DateTime(t.year, t.month, t.day);
  return d.subtract(Duration(days: d.weekday - DateTime.monday));
}

class StudyPlan {
  StudyPlan._();

  // ---------------- 设置：成绩、弱项、每周时间 ----------------

  static List<ExamScore> get exams {
    try {
      final l = jsonDecode(Store.I.str('planExams', '[]')) as List;
      return [for (final e in l) ?ExamScore.fromJson(e)]
        ..sort((a, b) => b.at.compareTo(a.at));
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveExams(List<ExamScore> l) => Store.I.setStr(
    'planExams',
    jsonEncode([for (final e in l.take(20)) e.toJson()]),
  );

  /// 记一次月考（同名同一天的覆盖）
  static Future<void> addExam(ExamScore e) async {
    final l = exams
      ..removeWhere((x) => x.name == e.name && _sameDay(x.at, e.at));
    await _saveExams([e, ...l]);
  }

  static Future<void> removeExam(ExamScore e) async =>
      _saveExams(exams..removeWhere((x) => x.name == e.name && x.at == e.at));

  static bool _sameDay(int a, int b) =>
      dayKey(DateTime.fromMillisecondsSinceEpoch(a)) ==
      dayKey(DateTime.fromMillisecondsSinceEpoch(b));

  static ExamScore? get latest => exams.firstOrNull;

  /// 自己勾的弱项
  static Set<String> get weak => {...Store.I.list('planWeak')};
  static Future<void> setWeak(Set<String> s) =>
      Store.I.setList('planWeak', s.toList());

  /// 每周能学多少分钟（默认 120，就是周六那两小时）
  static int get weekMin => Store.I.integer('planWeekMin', 120).clamp(30, 3000);
  static Future<void> setWeekMin(int m) =>
      Store.I.setInteger('planWeekMin', m.clamp(30, 3000));

  // ---------------- 分时间 ----------------

  /// 每科的权重：丢分越多越重（1 - 得分率 + 0.15，强科也留一点），勾了弱项再 × 1.6。
  /// 只算考了的科目和勾了弱项的科目
  static Map<String, double> weights(ExamScore? e, Set<String> weak) {
    final subs = {...?e?.scores.keys, ...weak};
    return {
      for (final s in gaokaoSubjects)
        if (subs.contains(s))
          s:
              ((e?.scores.containsKey(s) ?? false ? 1 - e!.ratio(s) : 0.6) +
                  0.15) *
              (weak.contains(s) ? 1.6 : 1),
    };
  }

  /// 按权重把 [total] 分钟分给各科（每科至少 10 分钟，按 5 分钟取整），多的在前
  static Map<String, int> allocate(Map<String, double> w, int total) {
    if (w.isEmpty) return {};
    final sum = w.values.fold(0.0, (a, b) => a + b);
    final out = <String, int>{
      for (final e in w.entries)
        e.key: max(10, ((total * e.value / sum) / 5).round() * 5),
    };
    final l = out.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return {for (final e in l) e.key: e.value};
  }

  // ---------------- 挑视频 ----------------

  /// 按每科分到的分钟数挑视频：每科按 [pool] 里的先后挑没学过的，挑到分钟数用完；
  /// 分到时间的科目至少挑一个（哪怕超一点）。[keep] 是上周没看完、这周接着看的
  static (List<PlanVid>, List<String>) pick(
    Map<String, int> alloc,
    List<PlanVid> pool, {
    Set<String> learned = const {},
    List<PlanVid> keep = const [],
  }) {
    final out = <PlanVid>[];
    final gaps = <String>[];
    final used = <String>{};
    for (final e in alloc.entries) {
      var left = e.value;
      for (final k in keep.where((v) => v.subject == e.key)) {
        if (used.add(k.bvid)) {
          out.add(k);
          left -= k.costMin;
        }
      }
      var n = out.where((v) => v.subject == e.key).length;
      for (final v in pool) {
        if (v.subject != e.key || learned.contains(v.bvid)) continue;
        if (used.contains(v.bvid)) continue;
        if (n > 0 && left - v.costMin < -5) continue; // 放不下就看下一个短点的
        used.add(v.bvid);
        out.add(v);
        left -= v.costMin;
        n++;
        if (left <= 0) break;
      }
      if (n == 0) gaps.add(e.key);
    }
    return (out, gaps);
  }

  /// 从收藏夹整理出的网课、学习笔记本里攒候选（不联网）
  static List<PlanVid> localPool() {
    final out = <PlanVid>[];
    final seen = <String>{};
    void add(PlanVid v) {
      if (v.subject.isNotEmpty && seen.add(v.bvid)) out.add(v);
    }

    for (final e in StudyFocus.I.courseVids.entries) {
      for (final v in e.value) {
        final s = gaokaoSubjects.contains(e.key)
            ? e.key
            : guessSubject(v.title);
        add(PlanVid.of(v, s));
      }
    }
    for (final nb in Notebooks.all()) {
      final nbSub = guessSubject(nb.name);
      for (final s in nb.srcs) {
        final sub = guessSubject(s.title);
        add(
          PlanVid(
            bvid: s.bvid,
            aid: s.aid,
            cid: s.cid,
            title: s.title,
            up: s.up,
            sec: s.sec,
            subject: sub.isNotEmpty ? sub : nbSub,
          ),
        );
      }
    }
    return out;
  }

  /// 再去读专注主页挑的网课收藏夹 / 合集（每个最多 3 页 60 个），按标题猜科目
  static Future<List<PlanVid>> folderPool({
    void Function(String)? onStatus,
  }) async {
    final out = <PlanVid>[];
    for (final f in StudyFocus.I.folders) {
      onStatus?.call('在读「${f.title}」…');
      final fSub = guessSubject(f.title);
      try {
        for (var pn = 1; pn <= 3; pn++) {
          final List<VideoItem> l;
          var more = false;
          if (f.isSeason) {
            final (x, total) = await BiliApi.I.seasonMedias(f.id, pn);
            l = x;
            more = pn * 20 < total;
          } else {
            final (x, m) = await BiliApi.I.favMedias(f.id, pn);
            l = x;
            more = m;
          }
          for (final v in l) {
            final s = guessSubject(v.title);
            out.add(PlanVid.of(v, s.isNotEmpty ? s : fSub));
          }
          if (!more) break;
        }
      } catch (_) {
        // 一个收藏夹读不到不影响别的
      }
    }
    return out;
  }

  /// 学过的视频（网课笔记里有的、笔记本里标了学完的）
  static Set<String> learned() => {
    for (final r in Lessons.all()) r.bvid,
    for (final nb in Notebooks.all()) ...nb.learned.keys,
  };

  // ---------------- 这周的计划 ----------------

  static WeekPlan? get saved {
    try {
      return WeekPlan.fromJson(jsonDecode(Store.I.str('planWeek', '')));
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(WeekPlan p) =>
      Store.I.setStr('planWeek', jsonEncode(p.toJson()));

  /// 这周的计划；还没排过（或者换了一周）返回 null
  static WeekPlan? current({DateTime? now}) {
    final p = saved;
    final w = dayKey(weekStart(now ?? DateTime.now()));
    return p != null && p.week == w ? p : null;
  }

  /// 这个视频这周看完了吗：网课笔记里这周记过，或者自己勾了
  static bool isDone(WeekPlan p, PlanVid v, {List<LessonRec>? lessons}) {
    if (p.ticked.contains(v.bvid)) return true;
    final from = DateTime.parse(p.week).millisecondsSinceEpoch;
    return (lessons ?? Lessons.all()).any(
      (r) => r.bvid == v.bvid && r.at >= from,
    );
  }

  /// (看完几个, 一共几个)
  static (int, int) progress(WeekPlan p, {List<LessonRec>? lessons}) {
    final ls = lessons ?? Lessons.all();
    return (
      p.items.where((v) => isDone(p, v, lessons: ls)).length,
      p.items.length,
    );
  }

  /// 每科 (看完, 一共)
  static Map<String, (int, int)> bySubject(
    WeekPlan p, {
    List<LessonRec>? lessons,
  }) {
    final ls = lessons ?? Lessons.all();
    final out = <String, (int, int)>{};
    for (final v in p.items) {
      final (d, n) = out[v.subject] ?? (0, 0);
      out[v.subject] = (d + (isDone(p, v, lessons: ls) ? 1 : 0), n + 1);
    }
    return out;
  }

  static Future<void> tick(String bvid, bool on) async {
    final p = current();
    if (p == null) return;
    on ? p.ticked.add(bvid) : p.ticked.remove(bvid);
    await save(p);
  }

  /// 打开 App 时：排过计划、但换了一周，就自动排新的一周（不联网）
  static Future<void> rollOver({DateTime? now}) async {
    try {
      if (saved == null || current(now: now) != null) return;
      await make(now: now, fetch: false);
    } catch (_) {}
  }

  /// 排（或重排）这周：上周 / 这周没看完的先留着，再按分数补
  static Future<WeekPlan> make({
    DateTime? now,
    bool fetch = true,
    void Function(String)? onStatus,
  }) async {
    final t = now ?? DateTime.now();
    final week = dayKey(weekStart(t));
    final old = saved;
    final lessons = Lessons.all();
    // 同一周重排：看完的也留着（算这周的进度）；换了一周：只把没看完的带过来
    final keep = old == null
        ? <PlanVid>[]
        : [
            for (final v in old.items)
              if (old.week == week || !isDone(old, v, lessons: lessons)) v,
          ];
    final alloc = allocate(weights(latest, weak), weekMin);
    final pool = [
      ...localPool(),
      if (fetch) ...await folderPool(onStatus: onStatus),
    ];
    final (items, gaps) = pick(alloc, pool, learned: learned(), keep: keep);
    final p = WeekPlan(
      week,
      items,
      minutes: alloc,
      ticked: old?.week == week ? old!.ticked : {},
      gaps: gaps,
    );
    await save(p);
    return p;
  }
}
