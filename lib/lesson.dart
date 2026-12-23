// v1.5：网课笔记。一节网课看完，AI 出一份「课后小结」（知识点、公式、易错点）和几道小测，
// 每节课记一条，在「网课笔记」里按天翻、导出 Markdown。
// 思路参考：bili-ai-summarizer（快速总结 / 完整笔记两档、时间戳跳回视频、按视频缓存、导出 Markdown）。
// 代码是自己写的。
import 'dart:convert';

import 'api.dart';
import 'store.dart';
import 'tex.dart';

class LessonRec {
  final String bvid;
  final int cid;
  final int aid;
  final String title;
  final String up;
  final String cover;

  /// 什么时候学的（毫秒）
  final int at;

  /// 小测对了几题 / 一共几题（没做是 0 / 0）
  final int right;
  final int total;
  const LessonRec({
    required this.bvid,
    required this.cid,
    this.aid = 0,
    required this.title,
    this.up = '',
    this.cover = '',
    required this.at,
    this.right = 0,
    this.total = 0,
  });

  String get id => '${bvid}_$cid';

  VideoItem get video => VideoItem(
    aid: aid,
    bvid: bvid,
    title: title,
    upMid: 0,
    upName: up,
    pubTs: 0,
    cover: cover,
    cids: cid > 0 ? [cid] : const [],
  );

  LessonRec copyWith({int? right, int? total}) => LessonRec(
    bvid: bvid,
    cid: cid,
    aid: aid,
    title: title,
    up: up,
    cover: cover,
    at: at,
    right: right ?? this.right,
    total: total ?? this.total,
  );

  Map<String, dynamic> toJson() => {
    'bvid': bvid,
    'cid': cid,
    'aid': aid,
    'title': title,
    'up': up,
    'cover': cover,
    'at': at,
    'right': right,
    'total': total,
  };

  static LessonRec? fromJson(Object? j) {
    if (j is! Map) return null;
    int n(Object? x) => x is num ? x.toInt() : 0;
    final bvid = '${j['bvid'] ?? ''}';
    if (bvid.isEmpty) return null;
    return LessonRec(
      bvid: bvid,
      cid: n(j['cid']),
      aid: n(j['aid']),
      title: '${j['title'] ?? ''}',
      up: '${j['up'] ?? ''}',
      cover: '${j['cover'] ?? ''}',
      at: n(j['at']),
      right: n(j['right']),
      total: n(j['total']),
    );
  }
}

class Lessons {
  static const _key = 'lessonLog';
  static const maxKeep = 500;

  /// 课后小结的提示词（kind = 'lesson'，和「学习」页的其它材料一样按视频缓存）
  static const prompt =
      '你是认真的学习助手，读者是要高考的高中生，刚看完这节网课。写一份简短的 Markdown「课后小结」：\n'
      '## 一句话\n这节课讲了什么。\n'
      '## 知识点\n5～8 条，每条一两句，末尾用 [mm:ss] 标出视频里讲它的时间。\n'
      '## 公式 / 定义\n视频里出现的公式、定义、关键词（没有就写「无」）。\n'
      '## 易错点\n2～4 条。\n'
      '## 下节课前想一想\n2 个问题，不给答案。\n'
      '只写视频里讲到的内容，不要编。用简体中文。$texRule。';

  static List<LessonRec> all() {
    try {
      final l = jsonDecode(Store.I.str(_key, '[]')) as List;
      return [for (final e in l) ?LessonRec.fromJson(e)];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(List<LessonRec> l) => Store.I.setStr(
    _key,
    jsonEncode([for (final r in l.take(maxKeep)) r.toJson()]),
  );

  static LessonRec? find(String bvid, int cid) {
    for (final r in all()) {
      if (r.bvid == bvid && (cid == 0 || r.cid == cid)) return r;
    }
    return null;
  }

  /// 记一节课（同一节课再学一次就挪到最前面，保留小测成绩）
  static Future<LessonRec> log(VideoItem v, int cid, {DateTime? now}) async {
    final l = all();
    final i = l.indexWhere((r) => r.bvid == v.bvid && r.cid == cid);
    final old = i >= 0 ? l.removeAt(i) : null;
    final r = LessonRec(
      bvid: v.bvid,
      cid: cid,
      aid: v.aid,
      title: v.title,
      up: v.upName,
      cover: v.cover,
      at: (now ?? DateTime.now()).millisecondsSinceEpoch,
      right: old?.right ?? 0,
      total: old?.total ?? 0,
    );
    l.insert(0, r);
    await _save(l);
    return r;
  }

  static Future<void> score(String bvid, int cid, int right, int total) async {
    final l = all();
    final i = l.indexWhere((r) => r.bvid == bvid && r.cid == cid);
    if (i < 0) return;
    l[i] = l[i].copyWith(right: right, total: total);
    await _save(l);
  }

  static Future<void> remove(String bvid, int cid) async {
    final l = all()..removeWhere((r) => r.bvid == bvid && r.cid == cid);
    await _save(l);
  }

  /// 看完一节网课要不要问「出小结吗」：看到 90% 以上、视频超过 3 分钟、
  /// 专注模式开着（或设置里选了总是问），而且这节课还没出过小结
  static bool shouldAsk({
    required double watched,
    required double total,
    required bool focusOn,
    bool? always,
    bool logged = false,
  }) {
    if (logged || total < 180 || watched < total * 0.9) return false;
    return focusOn || (always ?? Store.I.flag('lessonAskAlways'));
  }

  /// 按天分组（「12月20日」→ 这天学的课），新的在前
  static List<(String, List<LessonRec>)> byDay(List<LessonRec> l) {
    final out = <(String, List<LessonRec>)>[];
    for (final r in l) {
      final t = DateTime.fromMillisecondsSinceEpoch(r.at);
      final k = '${t.month}月${t.day}日';
      if (out.isNotEmpty && out.last.$1 == k) {
        out.last.$2.add(r);
      } else {
        out.add((k, [r]));
      }
    }
    return out;
  }
}
