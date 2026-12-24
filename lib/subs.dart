// v1.4.0：订阅 UP 主，有新投稿就自动加进下载队列。
// - 只下载，不点赞、不投币、不评论
// - 订阅那一刻只记个起点，之前的老视频不下
// - 查得慢：默认 6 小时一轮，UP 之间隔几秒；被 B站 风控（-352 / -412）就整轮停下，
//   歇 2 小时、4 小时…最多 24 小时再查，不绕过 B站 的检查
// - 安卓不让普通 App 后台常驻，所以只在 App 打开 / 切回来时查（下载本身有前台服务，切后台也会继续）

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'batch.dart';
import 'dl_rules.dart';
import 'keep.dart';
import 'runner.dart';
import 'store.dart';
import 'kw_subs.dart';
import 'native.dart';
import 'oops.dart';
import 'up_rules.dart';

class Sub {
  final int mid;
  final String name;
  final String face;

  /// 只下这之后发布的（秒）。订阅时 = 当时
  final int since;

  /// 已经加过队列的 BV 号（留最近 60 个，防重复）
  final List<String> seen;

  /// 暂停这一个（不删订阅）
  final bool on;

  /// 上次发现新视频的时间（毫秒，0 = 还没有）
  final int lastNewMs;

  const Sub({
    required this.mid,
    required this.name,
    this.face = '',
    required this.since,
    this.seen = const [],
    this.on = true,
    this.lastNewMs = 0,
  });

  Sub copyWith({
    List<String>? seen,
    bool? on,
    int? lastNewMs,
    String? name,
    String? face,
  }) => Sub(
    mid: mid,
    name: name ?? this.name,
    face: face ?? this.face,
    since: since,
    seen: seen ?? this.seen,
    on: on ?? this.on,
    lastNewMs: lastNewMs ?? this.lastNewMs,
  );

  Map<String, dynamic> toJson() => {
    'mid': mid,
    'name': name,
    'face': face,
    'since': since,
    'seen': seen,
    'on': on,
    'new': lastNewMs,
  };

  factory Sub.fromJson(Map<String, dynamic> j) => Sub(
    mid: toInt(j['mid']),
    name: '${j['name'] ?? ''}',
    face: '${j['face'] ?? ''}',
    since: toInt(j['since']),
    seen: [for (final s in (j['seen'] as List?) ?? const []) '$s'],
    on: j['on'] != false,
    lastNewMs: toInt(j['new']),
  );
}

/// 最新投稿里哪些是「订阅之后发的、还没下过的」，按发布时间从早到晚
List<VideoItem> newUploads(List<VideoItem> latest, Sub s, {int max = 10}) {
  final seen = s.seen.toSet();
  final out = <VideoItem>[];
  final dup = <String>{};
  for (final v in latest) {
    if (v.bvid.isEmpty || v.pubTs <= s.since || seen.contains(v.bvid)) continue;
    if (dup.add(v.bvid)) out.add(v);
  }
  out.sort((a, b) => a.pubTs.compareTo(b.pubTs));
  return out.length > max ? out.sublist(out.length - max) : out;
}

/// 记下新加的 BV 号，只留最近 [keep] 个
List<String> mergeSeen(
  List<String> old,
  Iterable<String> add, {
  int keep = 60,
}) {
  final l = [...old.where((e) => !add.contains(e)), ...add];
  return l.length > keep ? l.sublist(l.length - keep) : l;
}

/// 被风控后歇多久：第 1 次 2 小时，之后翻倍，最多 24 小时
Duration subsBackoff(int strikes) {
  final n = strikes.clamp(1, 10);
  return Duration(hours: min(24, 2 * pow(2, n - 1).toInt()));
}

/// 到没到该查的时候
bool subsDue({
  required int nowMs,
  required int lastMs,
  required int gapH,
  required int blockUntilMs,
}) {
  if (nowMs < blockUntilMs) return false;
  return nowMs - lastMs >= gapH.clamp(1, 24) * 3600000;
}

class SubWatch extends ChangeNotifier {
  SubWatch._();
  static final SubWatch I = SubWatch._();
  static final _rand = Random();

  bool running = false;
  String status = '';

  List<Sub> get subs =>
      Keep.strings('subs', (j) => Sub.fromJson(j as Map<String, dynamic>));

  void _save(List<Sub> l) {
    Store.I.subsRaw = l.map((e) => jsonEncode(e.toJson())).toList();
    notifyListeners();
  }

  bool has(int mid) => subs.any((s) => s.mid == mid);

  /// 订阅：从现在起算，之前的老视频不下
  void add(UpInfo u) {
    final l = subs;
    if (l.any((s) => s.mid == u.mid)) return;
    l.add(
      Sub(
        mid: u.mid,
        name: u.name,
        face: u.face,
        since: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      ),
    );
    _save(l);
  }

  void remove(int mid) => _save(subs.where((s) => s.mid != mid).toList());

  void toggle(int mid) =>
      _save([for (final s in subs) s.mid == mid ? s.copyWith(on: !s.on) : s]);

  /// 被风控在歇着：歇到什么时候（null = 没在歇）
  DateTime? get blockedUntil {
    final ms = Store.I.subsBlockUntilMs;
    return ms > DateTime.now().millisecondsSinceEpoch
        ? DateTime.fromMillisecondsSinceEpoch(ms)
        : null;
  }

  /// 下一轮大概什么时候
  DateTime? get nextCheck {
    if (!Store.I.subsOn || subs.every((s) => !s.on)) return null;
    final b = blockedUntil;
    if (b != null) return b;
    final last = Store.I.subsLastMs;
    if (last == 0) return DateTime.now();
    return DateTime.fromMillisecondsSinceEpoch(
      last + Store.I.subsGapH.clamp(1, 24) * 3600000,
    );
  }

  /// 打开 / 切回 App、或 App 开着每半小时调一次；到点了才真查
  Future<void> checkIfDue() async {
    final st = Store.I;
    if (!st.subsOn || running) return;
    if (subs.every((s) => !s.on) && KwSubs.all.every((k) => !k.on)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!subsDue(
      nowMs: now,
      lastMs: st.subsLastMs,
      gapH: st.subsGapH,
      blockUntilMs: st.subsBlockUntilMs,
    )) {
      return;
    }
    await checkNow();
  }

  /// 查一轮。返回给人看的结果。被风控歇着的时候手动点也不会查
  Future<String> checkNow() async {
    if (running) return '正在查';
    final b = blockedUntil;
    if (b != null) {
      return status = '刚被 B站 限制过，${_hm(b)} 以后再查';
    }
    if (Runner.running) return status = '正在巡检，等它跑完再查';
    final st = Store.I;
    final todo = subs.where((s) => s.on).toList();
    final kwOn = KwSubs.all.any((k) => k.on);
    if (todo.isEmpty && !kwOn) return status = '没有开着的订阅';
    running = true;
    status = '正在查 ${todo.length} 位 UP 的新投稿…';
    notifyListeners();
    var added = 0;
    var failed = 0;
    var blocked = false;
    final kind = st.subsKind == 'mp3' ? JobKind.mp3 : JobKind.video;
    final rules = UpRules.all;
    var kwHits = 0;
    try {
      for (var i = 0; i < todo.length; i++) {
        final s = todo[i];
        status = '查「${s.name}」（${i + 1}/${todo.length}）…';
        notifyListeners();
        try {
          final latest = await BiliApi.I.upVideos(s.mid, maxPages: 1);
          final fresh = newUploads(latest, s);
          if (fresh.isNotEmpty) {
            // v1.3：按 UP 主的规则（只要 MP3 / 下视频）
            final r = UpRules.of(s.mid, s.name, rules);
            final k = switch (r?.kind) {
              'mp3' => JobKind.mp3,
              'video' => JobKind.video,
              _ => kind,
            };
            final n = Batch.I.add(tagGroup(fresh, s.name), k);
            if (r?.notify ?? true) {
              Native.notifyResult(
                '「${s.name}」有新视频',
                '${fresh.first.title}${fresh.length > 1 ? ' 等 ${fresh.length} 个' : ''}，已加进下载',
              );
            }
            added += n;
            final now = DateTime.now().millisecondsSinceEpoch;
            final cur = subs;
            _save([
              for (final x in cur)
                x.mid == s.mid
                    ? x.copyWith(
                        seen: mergeSeen(x.seen, fresh.map((v) => v.bvid)),
                        lastNewMs: now,
                      )
                    : x,
            ]);
            await st.addLog('订阅「${s.name}」有 ${fresh.length} 个新视频，已加进下载');
          }
        } on ApiError catch (e) {
          if (e.isRiskControl) {
            blocked = true;
            break; // 被拦了就整轮停下，不换接口、不硬试
          }
          failed++;
          Oops.note('订阅', '查「${s.name}」没成功', '${e.message}（${e.code}）');
        } catch (e) {
          failed++;
          Oops.note('订阅', '查「${s.name}」没成功', e);
        }
        if (i < todo.length - 1) {
          await Future.delayed(
            Duration(milliseconds: 4000 + _rand.nextInt(4000)),
          );
        }
      }
      // v1.3：关键词订阅（UP 那边被拦了就不查了）
      if (!blocked && kwOn) {
        status = '查关键词订阅…';
        notifyListeners();
        try {
          kwHits = await KwSubs.check(
            gap: () => Future.delayed(
              Duration(milliseconds: 3000 + _rand.nextInt(3000)),
            ),
          );
          if (kwHits > 0) {
            Native.notifyResult('关键词订阅有 $kwHits 个新视频', '去「订阅」页的关键词里挑着下');
          }
        } on ApiError catch (e) {
          if (e.isRiskControl) blocked = true;
          Oops.note('订阅', '关键词订阅没查成', '${e.message}（${e.code}）');
        } catch (e) {
          Oops.note('订阅', '关键词订阅没查成', e);
        }
      }
    } finally {
      running = false;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (blocked) {
      final strikes = st.subsStrikes + 1;
      final wait = subsBackoff(strikes);
      st.subsStrikes = strikes;
      st.subsBlockUntilMs = now + wait.inMilliseconds;
      final until = DateTime.fromMillisecondsSinceEpoch(st.subsBlockUntilMs);
      status =
          '被 B站 限制了，先歇着，${_hm(until)} 以后再查'
          '${added > 0 ? '（已加 $added 个新视频）' : ''}';
      await st.addLog('订阅检查被 B站 风控，歇 ${wait.inHours} 小时');
    } else {
      st.subsStrikes = 0;
      // 一位都没查到（多半是网断了）不算查过，不然要白等好几个小时
      if (todo.isEmpty || failed < todo.length) st.subsLastMs = now;
      final kwNote = kwHits > 0 ? '；关键词新发现 $kwHits 个' : '';
      status = added > 0
          ? '查完了：$added 个新视频已加进下载$kwNote'
          : kwHits > 0
          ? '查完了：UP 没新视频$kwNote'
          : '查完了：没有新视频${failed > 0 ? '（$failed 位没查到，下轮再试）' : ''}';
    }
    notifyListeners();
    return status;
  }

  static String _hm(DateTime t) {
    String two(int x) => '$x'.padLeft(2, '0');
    final now = DateTime.now();
    final day = t.day == now.day ? '' : '${t.month}月${t.day}日 ';
    return '$day${two(t.hour)}:${two(t.minute)}';
  }
}
