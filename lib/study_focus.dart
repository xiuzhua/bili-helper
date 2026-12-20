// v1.5：专注模式。学习时把推荐、热门、评论、动态这些会把人勾走的东西藏起来，主页换成「只有网课」的学习页。
// 思路参考：LockedIn（藏推荐 / 评论，关设置前要等一会儿）、bilibili-study-mode（首页换成自己的学习视频列表）、
// PiliPlus 精简版（去掉首页和动态）。代码是自己写的。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'store.dart';

/// 「2026-12-20」这样的日期键（本机时间）
String dayKey(DateTime t) =>
    '${t.year}-${'${t.month}'.padLeft(2, '0')}-${'${t.day}'.padLeft(2, '0')}';

/// 用户挑的「网课」收藏夹 / 合集，专注主页上直接列出来
class CourseFolder {
  final int id;
  final String title;
  final bool isSeason;
  const CourseFolder(this.id, this.title, {this.isSeason = false});

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'season': isSeason,
  };

  static CourseFolder? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    if (id is! num || id <= 0) return null;
    return CourseFolder(
      id.toInt(),
      '${j['title'] ?? ''}',
      isSeason: j['season'] == true,
    );
  }
}

class StudyFocus extends ChangeNotifier {
  StudyFocus({DateTime Function()? clock}) : _now = clock ?? DateTime.now;
  static final StudyFocus I = StudyFocus();

  final DateTime Function() _now;
  Timer? _tick;

  /// 提前结束要等几秒（防止手一滑就退出去刷视频）
  static const lockChoices = [0, 10, 30, 60];

  bool get on => Store.I.flag('focusOn');

  DateTime? get startedAt {
    final ms = Store.I.integer('focusStart');
    return ms <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// 定了多久（分钟）；0 = 不限时，自己结束
  int get plannedMin => Store.I.integer('focusPlan');

  DateTime? get endAt {
    final s = startedAt;
    if (s == null || plannedMin <= 0) return null;
    return s.add(Duration(minutes: plannedMin));
  }

  /// 这一次已经专注了多久
  Duration get elapsed {
    final s = startedAt;
    if (!on || s == null) return Duration.zero;
    final d = _now().difference(s);
    return d.isNegative ? Duration.zero : d;
  }

  /// 定时专注还剩多久；不限时返回 null
  Duration? get left {
    final e = endAt;
    if (!on || e == null) return null;
    final d = e.difference(_now());
    return d.isNegative ? Duration.zero : d;
  }

  int get lockSec => Store.I.integer('focusLock', 10);
  Future<void> setLockSec(int v) async {
    await Store.I.setInteger('focusLock', v);
    notifyListeners();
  }

  /// 到点了就能直接结束；没到点要等 [lockSec] 秒
  bool get needsWait {
    if (!on || lockSec <= 0) return false;
    final l = left;
    return l == null || l > Duration.zero;
  }

  // ---------------- 藏什么（默认全藏） ----------------
  bool get hideFeed => Store.I.flag('focusHideFeed', true);
  bool get hideComments => Store.I.flag('focusHideComments', true);
  bool get hideUps => Store.I.flag('focusHideUps', true);

  Future<void> setHide(String key, bool v) async {
    await Store.I.setFlag(key, v);
    notifyListeners();
  }

  /// 专注中且要藏推荐 / 热门
  bool get feedHidden => on && hideFeed;
  bool get commentsHidden => on && hideComments;
  bool get upsHidden => on && hideUps;

  // ---------------- 开始 / 结束 ----------------

  Future<void> start({int minutes = 0}) async {
    await Store.I.setFlag('focusOn', true);
    await Store.I.setInteger('focusStart', _now().millisecondsSinceEpoch);
    await Store.I.setInteger('focusPlan', minutes < 0 ? 0 : minutes);
    _startTick();
    notifyListeners();
  }

  /// 结束，把这次的分钟数记进今天
  Future<int> stop() async {
    final mins = elapsed.inMinutes;
    final s = startedAt;
    await Store.I.setFlag('focusOn', false);
    await Store.I.setInteger('focusStart', 0);
    await Store.I.setInteger('focusPlan', 0);
    if (s != null && mins > 0) await _addMinutes(dayKey(s), mins);
    _tick?.cancel();
    _tick = null;
    notifyListeners();
    return mins;
  }

  /// App 打开时调一次：上次没结束的专注接着算（定时的到点了就自动结束）
  Future<void> resume() async {
    if (!on) return;
    final l = left;
    if (l != null && l == Duration.zero) {
      await stop();
      return;
    }
    _startTick();
  }

  void _startTick() {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) async {
      final l = left;
      if (l != null && l == Duration.zero) {
        await stop();
        onTimeUp?.call();
      } else {
        notifyListeners();
      }
    });
  }

  /// 定时专注到点时调（main 里接成一条提示）
  void Function()? onTimeUp;

  // ---------------- 统计 ----------------

  Map<String, int> get days {
    try {
      final m = jsonDecode(Store.I.str('focusDays', '{}')) as Map;
      return {
        for (final e in m.entries)
          if (e.value is num) '${e.key}': (e.value as num).toInt(),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _addMinutes(String day, int mins) async {
    final m = days;
    m[day] = (m[day] ?? 0) + mins;
    // 只留最近 400 天
    final keys = m.keys.toList()..sort();
    if (keys.length > 400) {
      for (final k in keys.take(keys.length - 400)) {
        m.remove(k);
      }
    }
    await Store.I.setStr('focusDays', jsonEncode(m));
  }

  /// 今天专注了多少分钟（含正在进行的这次）
  int get todayMin {
    final t = _now();
    var n = days[dayKey(t)] ?? 0;
    final s = startedAt;
    if (on && s != null && dayKey(s) == dayKey(t)) n += elapsed.inMinutes;
    return n;
  }

  /// 最近 7 天每天的分钟数（最早的在前）
  List<int> week() {
    final t = _now();
    final d = days;
    return [
      for (var i = 6; i >= 0; i--)
        i == 0 ? todayMin : d[dayKey(t.subtract(Duration(days: i)))] ?? 0,
    ];
  }

  // ---------------- 网课收藏夹 ----------------

  List<CourseFolder> get folders {
    try {
      final l = jsonDecode(Store.I.str('focusFolders', '[]')) as List;
      return [for (final e in l) ?CourseFolder.fromJson(e)];
    } catch (_) {
      return [];
    }
  }

  Future<void> setFolders(List<CourseFolder> l) async {
    await Store.I.setStr(
      'focusFolders',
      jsonEncode([for (final f in l) f.toJson()]),
    );
    notifyListeners();
  }

  // ---------------- v1.5：收藏夹整理挑出来的网课 ----------------

  /// 科目 → 视频（只存在本机，不改 B站 收藏夹）
  Map<String, List<VideoItem>> get courseVids {
    try {
      final m = jsonDecode(Store.I.str('focusCourseVids', '{}')) as Map;
      return {
        for (final e in m.entries)
          '${e.key}': [
            for (final v in (e.value as List? ?? const []))
              if (v is Map) VideoItem.fromJson(Map<String, dynamic>.from(v)),
          ],
      }..removeWhere((_, l) => l.isEmpty);
    } catch (_) {
      return {};
    }
  }

  /// 加进来（同一个视频不重复），返回加了几个
  Future<int> addCourseVids(Map<String, List<VideoItem>> add) async {
    final m = courseVids;
    var n = 0;
    final have = {
      for (final l in m.values)
        for (final v in l) v.bvid,
    };
    for (final e in add.entries) {
      for (final v in e.value) {
        if (have.add(v.bvid)) {
          (m[e.key] ??= []).add(v);
          n++;
        }
      }
    }
    await _saveCourseVids(m);
    return n;
  }

  Future<void> removeCourseVid(String bvid) async {
    final m = courseVids;
    for (final l in m.values) {
      l.removeWhere((v) => v.bvid == bvid);
    }
    await _saveCourseVids(m..removeWhere((_, l) => l.isEmpty));
  }

  Future<void> _saveCourseVids(Map<String, List<VideoItem>> m) async {
    await Store.I.setStr(
      'focusCourseVids',
      jsonEncode({
        for (final e in m.entries) e.key: [for (final v in e.value) v.toJson()],
      }),
    );
    notifyListeners();
  }

  /// 「25:00」「1:05:00」
  static String clock(Duration d) {
    final s = d.inSeconds;
    String two(int x) => '$x'.padLeft(2, '0');
    if (s >= 3600) return '${s ~/ 3600}:${two(s % 3600 ~/ 60)}:${two(s % 60)}';
    return '${two(s ~/ 60)}:${two(s % 60)}';
  }

  /// 「1 小时 5 分」「25 分钟」
  static String minText(int m) {
    if (m < 60) return '$m 分钟';
    return m % 60 == 0 ? '${m ~/ 60} 小时' : '${m ~/ 60} 小时 ${m % 60} 分';
  }
}
