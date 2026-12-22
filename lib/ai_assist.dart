// v1.4-C4：聪明助手。
//  - 深度调研：一个题目 → AI 拆成几个搜索词 → 搜 B站 → 挑有字幕的视频做成笔记本 → 写带出处的调研报告
//  - 按意思搜下过的：AI 把问题扩成相关词，再在已下载记录里打分（不用联网，AI 没设好也能按字搜）
//  - 关注更新摘要：关注的人新发的视频，每个读字幕写三句话，能定时（App 开着时到点跑，错过了下次打开补）
// 纯逻辑，界面在 pages/assist_page.dart；AI 对话里也能用（ai.dart 的工具）。
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import 'ai.dart';
import 'ai_cache.dart';
import 'ai_study.dart';
import 'ai_text.dart';
import 'api.dart';
import 'dl_recover.dart';
import 'media.dart';
import 'notebook.dart';
import 'store.dart';

/// 从 AI 回答里抠出 JSON 字符串数组
List<String> parseStrList(String text, {int max = 12}) {
  final s = text.indexOf('['), e = text.lastIndexOf(']');
  if (s < 0 || e <= s) return const [];
  try {
    final j = jsonDecode(text.substring(s, e + 1));
    if (j is! List) return const [];
    final seen = <String>{};
    return [
      for (final x in j)
        if (x is String && x.trim().isNotEmpty && seen.add(x.trim())) x.trim(),
    ].take(max).toList();
  } catch (_) {
    return const [];
  }
}

// =========================== 深度调研 ===========================

class ResearchResult {
  final Notebook nb;
  final String report;

  /// 搜到但没用上的（没字幕 / 太长）
  final int skipped;
  const ResearchResult(this.nb, this.report, this.skipped);
}

class Research {
  /// 让 AI 把题目拆成 2～4 个搜索词；AI 没设好或出错就直接用题目
  static Future<List<String>> queries(
    String topic, {
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current.light;
    if (!c.ready) return [topic];
    try {
      final r = await AiClient(c).chatFull(
        '把用户想调研的题目拆成 2～4 个适合在 B站 搜视频的关键词组合（短、具体、覆盖不同角度）。只输出 JSON 字符串数组。',
        [AiMsg('user', topic)],
        const [],
        cancel: cancel,
        think: false,
      );
      final l = parseStrList(r.text, max: 4);
      return l.isEmpty ? [topic] : l;
    } catch (_) {
      return [topic];
    }
  }

  /// 搜出来的视频轮流取（每个搜索词的第 1 个、再第 2 个…），去重，太短 / 太长的放后面
  static List<VideoItem> interleave(List<List<VideoItem>> lists) {
    final seen = <String>{};
    final good = <VideoItem>[], bad = <VideoItem>[];
    final most = lists.fold<int>(0, (m, l) => max(m, l.length));
    for (var i = 0; i < most; i++) {
      for (final l in lists) {
        if (i >= l.length || !seen.add(l[i].bvid)) continue;
        final sec = durSec(l[i].duration);
        (sec == 0 || (sec >= 120 && sec <= 3 * 3600) ? good : bad).add(l[i]);
      }
    }
    return [...good, ...bad];
  }

  static Future<ResearchResult> run(
    String topic, {
    int n = 6,
    void Function(String)? onStep,
    void Function(String)? onText,
    CancelToken? cancel,
  }) async {
    topic = topic.trim();
    if (topic.isEmpty) throw StateError('先写要调研什么');
    if (!AiConfig.current.ready) throw StateError(AiConfig.notReadyWhy);
    onStep?.call('想想该搜什么');
    final qs = await queries(topic, cancel: cancel);
    final lists = <List<VideoItem>>[];
    for (final q in qs) {
      if (cancel?.isCancelled ?? false) throw StateError('取消了');
      onStep?.call('搜「$q」');
      try {
        lists.add(await BiliApi.I.search(q, 1));
      } catch (e) {
        // 风控、取消直接停；断网之类只跳过这个词
        if (e is ApiError && e.isRiskControl) rethrow;
        if (cancel?.isCancelled ?? false) rethrow;
        await Store.I.addLog('调研搜「$q」失败：$e');
      }
      await Future.delayed(const Duration(milliseconds: 600));
    }
    final cands = interleave(lists);
    if (cands.isEmpty) throw StateError('没搜到相关视频，换个说法试试');
    final picked = <VideoItem>[];
    var skipped = 0;
    for (final v in cands.take(n * 3)) {
      if (picked.length >= n) break;
      if (cancel?.isCancelled ?? false) throw StateError('取消了');
      onStep?.call('看《${v.title}》有没有字幕（已选 ${picked.length}/$n）');
      try {
        final src = await Study.load(v, extras: false, cancel: cancel);
        if (src.ok) {
          picked.add(v);
        } else {
          skipped++;
        }
      } catch (e) {
        if (e is ApiError && e.isRiskControl) rethrow;
        if (cancel?.isCancelled ?? false) rethrow;
        skipped++;
      }
    }
    if (picked.isEmpty) throw StateError('搜到的视频都没有字幕，换个题目或者到笔记本里用语音转文字');
    final nb = await Notebooks.create('调研：$topic', picked);
    try {
      onStep?.call('读 ${picked.length} 个视频的字幕');
      final d = await Nb.load(nb, onStatus: onStep, cancel: cancel);
      onStep?.call('写报告');
      final report = await Nb.make('report', d, onText: onText, cancel: cancel);
      return ResearchResult(nb, report, skipped);
    } catch (_) {
      // 没做成就别留个半截的笔记本，重试也不会堆一串
      await Notebooks.remove(nb.id);
      rethrow;
    }
  }
}

// =========================== 按意思搜下过的 ===========================

class LocalHit {
  final DlRecord rec;
  final double score;

  /// 这条为什么被搜到（命中的词）
  final List<String> why;
  const LocalHit(this.rec, this.score, this.why);

  /// 能直接打开的文件（第一个还在的音视频，没有就第一个）
  String get path => rec.paths.firstWhere(
    (p) => isAudioPath(p) || isVideoPath(p),
    orElse: () => rec.paths.isEmpty ? '' : rec.paths.first,
  );
}

class LocalSearch {
  /// 一条下载记录拿来搜的文字
  static String textOf(DlRecord r) {
    final names = [for (final p in r.paths) DlRecover.base(p)].join(' ');
    return '${r.title} ${r.upName} ${r.kindLabel} ${r.label} $names';
  }

  /// AI 把问题扩成相关的词（同义词、风格、常见叫法），存缓存；AI 没设好就空
  static Future<List<String>> expand(String q, {CancelToken? cancel}) async {
    final c = AiConfig.current.light;
    if (!c.ready) return const [];
    final id = q.toLowerCase();
    final hit = await AiCache.get('qx', id);
    if (hit != null) return parseStrList(hit, max: 16);
    try {
      final r = await AiClient(c).chatFull(
        '用户要在自己下载过的 B站 视频 / 音乐里找东西。把他的话扩成 8～12 个可能出现在视频标题、UP 名里的相关词：'
        '同义词、具体例子、常见叫法、相关的人或作品（比如「放松的歌」→ 纯音乐、轻音乐、钢琴、lofi、治愈、助眠）。'
        '只输出 JSON 字符串数组。',
        [AiMsg('user', q)],
        const [],
        cancel: cancel,
        think: false,
      );
      final l = parseStrList(r.text, max: 16);
      if (l.isNotEmpty) await AiCache.put('qx', id, jsonEncode(l));
      return l;
    } catch (_) {
      return const [];
    }
  }

  /// 打分：问题本身的词算 2 倍，扩出来的词算 1 倍；越少见的词分越高
  static List<LocalHit> rank(
    List<DlRecord> recs,
    String q,
    List<String> more, {
    int top = 50,
  }) {
    final words = <(String, double)>[
      for (final g in grams(q)) (g, 2.0),
      for (final w in more)
        for (final g in grams(w)) (g, 1.0),
    ];
    if (words.isEmpty || recs.isEmpty) return const [];
    final docs = [for (final r in recs) grams(textOf(r))];
    final df = <String, int>{};
    for (final (g, _) in words) {
      if (df.containsKey(g)) continue;
      df[g] = docs.where((d) => d.contains(g)).length;
    }
    final n = recs.length;
    final out = <LocalHit>[];
    for (var i = 0; i < n; i++) {
      var s = 0.0;
      final why = <String>{};
      final best = <String, double>{};
      for (final (g, w) in words) {
        if (!docs[i].contains(g)) continue;
        final v = w * log(1 + (n - df[g]! + 0.5) / (df[g]! + 0.5));
        if (v > (best[g] ?? 0)) best[g] = v;
      }
      for (final e in best.entries) {
        s += e.value;
      }
      if (s <= 0) continue;
      for (final w in [q, ...more]) {
        if (grams(w).any(best.containsKey)) why.add(w);
      }
      out.add(LocalHit(recs[i], s, why.take(4).toList()));
    }
    out.sort((a, b) => b.score.compareTo(a.score));
    return out.take(top).toList();
  }

  static Future<(List<LocalHit>, List<String>)> search(
    String q, {
    bool ai = true,
    CancelToken? cancel,
  }) async {
    q = q.trim();
    if (q.isEmpty) return (const <LocalHit>[], const <String>[]);
    final more = ai ? await expand(q, cancel: cancel) : const <String>[];
    return (rank(Store.I.dlHistory, q, more), more);
  }
}

// =========================== 关注更新摘要 ===========================

class DigestItem {
  final VideoItem v;
  final String brief;

  /// 读到字幕了吗（没有就只按标题写）
  final bool subs;

  /// 这个没做成（AI 或网络出错），下次再做
  final bool failed;
  const DigestItem(this.v, this.brief, this.subs, {this.failed = false});
}

class UpDigest {
  static const ver = 1;

  /// 一天里的第几分钟自动做；-1 = 关
  static int get at => Store.I.integer('digestAt', -1);
  static Future<void> setAt(int m) => Store.I.setInteger('digestAt', m);

  /// 上次做到哪个发布时间（秒）
  static int get since => Store.I.integer('digestSince', 0);

  static String get last => Store.I.str('digestLast', '');
  static int get lastTs => Store.I.integer('digestLastTs', 0);

  static String dayKey(DateTime t) => '${t.year}-${t.month}-${t.day}';

  /// 到点没：开了、过了点、今天还没做
  static bool due(DateTime now) {
    final m = at;
    if (m < 0 || m >= 1440) return false;
    if (now.hour * 60 + now.minute < m) return false;
    return Store.I.str('digestDay', '') != dayKey(now);
  }

  /// 挑要总结的：比上次新的（第一次 = 最近 2 天），最新的在前，最多 [maxN] 个
  static List<VideoItem> pick(
    List<VideoItem> feed,
    int sinceTs,
    DateTime now, {
    int maxN = 12,
  }) {
    final from = sinceTs > 0
        ? sinceTs
        : now.millisecondsSinceEpoch ~/ 1000 - 2 * 86400;
    final seen = <String>{};
    final l = [
      for (final v in feed)
        if (v.pubTs > from && seen.add(v.bvid)) v,
    ]..sort((a, b) => b.pubTs.compareTo(a.pubTs));
    return l.take(maxN).toList();
  }

  static const _sys =
      '用简体中文给这个 B站 视频写摘要，给很忙的高中生看：第一行一句话说讲了什么；'
      '然后 2～3 条要点（每条一行，用「- 」开头）；最后一行「值不值得看：」加理由（学习有用、纯娱乐、标题党之类）。不要编，不超过 120 字。';

  /// 一个视频的短摘要（存缓存）
  static Future<DigestItem> brief(VideoItem v, {CancelToken? cancel}) async {
    final c = AiConfig.current.light;
    final hit = await AiCache.get('brief', v.bvid, model: c.label, ver: ver);
    if (hit != null)
      return DigestItem(
        v,
        hit.replaceFirst('\u0000', ''),
        !hit.startsWith('\u0000'),
      );
    var lines = const <SubLine>[];
    try {
      lines = (await Study.load(v, extras: false, cancel: cancel)).lines;
    } on ApiError catch (e) {
      if (e.isRiskControl) rethrow;
    }
    final body = lines.isEmpty
        ? '（这个视频没有字幕，只能看标题）'
        : subsForPrompt(lines, maxChars: 8000);
    final r = await AiClient(c).chatFull(
      _sys,
      [
        AiMsg(
          'user',
          '标题：${v.title}\nUP：${v.upName}\n时长：${v.duration}\n\n字幕：\n$body',
        ),
      ],
      const [],
      cancel: cancel,
      think: false,
    );
    final t = r.text.trim();
    if (t.isNotEmpty) {
      await AiCache.put(
        'brief',
        v.bvid,
        lines.isEmpty ? '\u0000$t' : t,
        model: c.label,
        ver: ver,
      );
    }
    return DigestItem(v, t, lines.isNotEmpty);
  }

  /// 拼成 Markdown
  static String toMarkdown(List<DigestItem> items, DateTime now) {
    final b = StringBuffer('# 关注更新摘要（${now.month} 月 ${now.day} 日）\n\n');
    if (items.isEmpty) {
      b.writeln('这段时间关注的人没有发新视频。');
      return b.toString();
    }
    for (final it in items) {
      final t = DateTime.fromMillisecondsSinceEpoch(it.v.pubTs * 1000);
      b.writeln('## ${it.v.title}');
      b.writeln(
        '${it.v.upName} · ${t.month}-${t.day} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} · ${it.v.bvid}${it.subs ? '' : ' · 没字幕，只看了标题'}\n',
      );
      b.writeln(it.brief);
      b.writeln();
    }
    return b.toString();
  }

  /// 做一次：拉关注动态 → 挑新的 → 逐个写摘要 → 存起来。返回 (Markdown, 这次的视频)
  static Future<(String, List<DigestItem>)> run({
    int maxN = 12,
    void Function(String)? onStep,
    CancelToken? cancel,
    DateTime? now,
  }) async {
    if (!AiConfig.current.ready) throw StateError(AiConfig.notReadyWhy);
    final t = now ?? DateTime.now();
    onStep?.call('看关注的人发了什么');
    final feed = <VideoItem>[];
    var offset = '';
    for (var p = 0; p < 3; p++) {
      final (l, next, more) = await BiliApi.I.dynVideos(0, offset);
      feed.addAll(l);
      final oldest = l.isEmpty ? 0 : l.map((v) => v.pubTs).reduce(min);
      if (!more || next.isEmpty || oldest <= since) break;
      offset = next;
      await Future.delayed(const Duration(milliseconds: 500));
    }
    final vs = pick(feed, since, t, maxN: maxN);
    final out = <DigestItem>[];
    for (var i = 0; i < vs.length; i++) {
      if (cancel?.isCancelled ?? false) break;
      onStep?.call('总结 ${i + 1}/${vs.length}：${vs[i].title}');
      try {
        out.add(await brief(vs[i], cancel: cancel));
      } catch (e) {
        // 风控、取消直接停；AI 或网络一时出错只跳过这一个
        if (e is ApiError && e.isRiskControl) rethrow;
        if (cancel?.isCancelled ?? false) break;
        out.add(
          DigestItem(
            vs[i],
            '（没读成：${e is ApiError ? e.message : e}，下次再试）',
            false,
            failed: true,
          ),
        );
      }
    }
    final md = toMarkdown(out, t);
    // 进度只挪到「都做成了」的地方：中途取消、AI 或网络出错的那几个，下次还会补上
    final failed = [
      for (final it in out)
        if (it.failed) it.v.pubTs,
    ];
    final done = out.length;
    final cancelled = cancel?.isCancelled ?? false;
    if (feed.isNotEmpty) {
      int next;
      if (failed.isNotEmpty) {
        next = failed.reduce(min) - 1;
      } else if (cancelled && done < vs.length) {
        // vs 是新的在前，做完的是前 done 个；没做的里最新的之前停下
        next = vs[done].pubTs - 1;
      } else {
        next = feed.map((v) => v.pubTs).reduce(max);
      }
      if (next > since) await Store.I.setInteger('digestSince', next);
    }
    await Store.I.setStr('digestLast', md);
    await Store.I.setInteger('digestLastTs', t.millisecondsSinceEpoch);
    return (md, out);
  }
}
