// v1.4-C3：多视频笔记本（参考 NotebookLM）。把一个收藏夹 / 合集 / 挑的几个视频放在一起：
// 跨视频问答（每句话标出自哪个视频哪一分钟）、学习指南、学习计划、按遗忘曲线排复习。
// 纯逻辑，方便测；界面在 pages/notebook_page.dart。
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'ai.dart';
import 'ai_cache.dart';
import 'ai_study.dart';
import 'ai_text.dart';
import 'api.dart';
import 'dl_guard.dart';
import 'native.dart';
import 'store.dart';

/// 笔记本里的一个视频
class NbSrc {
  final String bvid;
  final int aid;
  final int cid;
  final String title;
  final String up;

  /// 秒；不知道是 0
  final int sec;
  const NbSrc(
    this.bvid,
    this.title, {
    this.aid = 0,
    this.cid = 0,
    this.up = '',
    this.sec = 0,
  });

  factory NbSrc.of(VideoItem v) => NbSrc(
    v.bvid,
    v.title,
    aid: v.aid,
    cid: v.cids.length == 1 ? v.cids.first : 0,
    up: v.upName,
    sec: durSec(v.duration),
  );

  VideoItem get video => VideoItem(
    aid: aid,
    bvid: bvid,
    title: title,
    upMid: 0,
    upName: up,
    pubTs: 0,
    cids: [if (cid > 0) cid],
  );

  Map<String, dynamic> toJson() => {
    'b': bvid,
    'a': aid,
    'c': cid,
    't': title,
    'u': up,
    's': sec,
  };

  static NbSrc? fromJson(Object? j) {
    if (j is! Map || '${j['b'] ?? ''}'.isEmpty) return null;
    int n(Object? x) => x is num ? x.toInt() : 0;
    return NbSrc(
      '${j['b']}',
      '${j['t'] ?? ''}',
      aid: n(j['a']),
      cid: n(j['c']),
      up: '${j['u'] ?? ''}',
      sec: n(j['s']),
    );
  }
}

/// 「12:34」「1:02:03」→ 秒
int durSec(String d) {
  final p = d.split(':').map(int.tryParse).toList();
  if (p.isEmpty || p.any((x) => x == null)) return 0;
  return p.fold(0, (a, x) => a * 60 + x!);
}

class Notebook {
  final String id;
  String name;
  final List<NbSrc> srcs;
  final int created;

  /// bvid → 学完的时间（毫秒）；复习按它算
  final Map<String, int> learned;

  /// bvid → 已经复习过几轮
  final Map<String, int> reviewed;

  /// 学习计划设置：每天几分钟、从哪天开始（yyyy-mm-dd），空 = 没排
  int planMin;
  String planStart;

  Notebook(
    this.id,
    this.name,
    this.srcs, {
    int? created,
    Map<String, int>? learned,
    Map<String, int>? reviewed,
    this.planMin = 0,
    this.planStart = '',
  }) : created = created ?? DateTime.now().millisecondsSinceEpoch,
       learned = learned ?? {},
       reviewed = reviewed ?? {};

  /// 视频列表变了，AI 写的东西就要重写
  String get srcKey => sha1
      .convert(utf8.encode(srcs.map((s) => '${s.bvid}_${s.cid}').join(',')))
      .toString()
      .substring(0, 16);

  int get totalSec => srcs.fold(0, (a, s) => a + s.sec);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'srcs': [for (final s in srcs) s.toJson()],
    'created': created,
    'learned': learned,
    'reviewed': reviewed,
    'planMin': planMin,
    'planStart': planStart,
  };

  static Notebook? fromJson(Object? j) {
    if (j is! Map) return null;
    Map<String, int> m(Object? x) => {
      if (x is Map)
        for (final e in x.entries)
          if (e.value is num) '${e.key}': (e.value as num).toInt(),
    };
    return Notebook(
      '${j['id'] ?? ''}',
      '${j['name'] ?? '笔记本'}',
      [for (final s in (j['srcs'] as List?) ?? const []) ?NbSrc.fromJson(s)],
      created: (j['created'] as num?)?.toInt(),
      learned: m(j['learned']),
      reviewed: m(j['reviewed']),
      planMin: (j['planMin'] as num?)?.toInt() ?? 0,
      planStart: '${j['planStart'] ?? ''}',
    );
  }
}

class Notebooks {
  static const _key = 'notebooks';

  /// 一个笔记本最多放多少个视频（再多 AI 也读不过来）
  static const maxSrcs = 50;

  static List<Notebook> all() {
    try {
      final j = jsonDecode(Store.I.str(_key, '[]')) as List;
      return [for (final e in j) ?Notebook.fromJson(e)];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveAll(List<Notebook> l) =>
      Store.I.setStr(_key, jsonEncode([for (final n in l) n.toJson()]));

  static Future<Notebook> create(String name, List<VideoItem> vs) async {
    final seen = <String>{};
    final srcs = <NbSrc>[
      for (final v in vs)
        if (v.bvid.isNotEmpty &&
            seen.add('${v.bvid}_${v.cids.length == 1 ? v.cids.first : 0}'))
          NbSrc.of(v),
    ].take(maxSrcs).toList();
    final nb = Notebook(
      'nb${DateTime.now().microsecondsSinceEpoch}',
      name,
      srcs,
    );
    await _saveAll([nb, ...all()]);
    return nb;
  }

  static Future<void> save(Notebook nb) async {
    final l = all();
    final i = l.indexWhere((x) => x.id == nb.id);
    if (i >= 0) {
      l[i] = nb;
    } else {
      l.insert(0, nb);
    }
    await _saveAll(l);
  }

  static Future<void> remove(String id) async =>
      _saveAll(all()..removeWhere((x) => x.id == id));
}

// ----------------------------- 复习（遗忘曲线） -----------------------------

class Review {
  /// 学完后第几天复习（艾宾浩斯：1、2、4、7、15 天）
  static const gaps = [1, 2, 4, 7, 15];

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  /// 下一次该复习的那天；复习完了全部轮次 = null
  static DateTime? nextDue(int learnedMs, int rounds) {
    if (rounds >= gaps.length) return null;
    final d = _day(DateTime.fromMillisecondsSinceEpoch(learnedMs));
    return d.add(Duration(days: gaps[rounds]));
  }

  /// 今天（含之前拖下的）该复习的视频
  static List<(Notebook, NbSrc)> due(List<Notebook> nbs, {DateTime? now}) {
    final today = _day(now ?? DateTime.now());
    return [
      for (final nb in nbs)
        for (final s in nb.srcs)
          if (nb.learned[s.bvid] case final l?)
            if (nextDue(l, nb.reviewed[s.bvid] ?? 0) case final d?
                when !d.isAfter(today))
              (nb, s),
    ];
  }

  /// 标成学完 / 取消学完
  static Future<void> setLearned(
    Notebook nb,
    NbSrc s,
    bool on, {
    DateTime? now,
  }) async {
    if (on) {
      nb.learned[s.bvid] = (now ?? DateTime.now()).millisecondsSinceEpoch;
      nb.reviewed[s.bvid] = 0;
    } else {
      nb.learned.remove(s.bvid);
      nb.reviewed.remove(s.bvid);
    }
    await Notebooks.save(nb);
  }

  /// 复习了一轮
  static Future<void> done(Notebook nb, NbSrc s) async {
    nb.reviewed[s.bvid] = (nb.reviewed[s.bvid] ?? 0) + 1;
    await Notebooks.save(nb);
  }

  /// 打开 App 时：今天有该复习的就发一条通知（一天最多一次；设置里能关）
  static Future<void> remindOnce({DateTime? now}) async {
    if (!Store.I.flag('studyRemind', true)) return;
    final t = now ?? DateTime.now();
    final key = '${t.year}-${t.month}-${t.day}';
    if (Store.I.str('studyRemindDay', '') == key) return;
    final d = due(Notebooks.all(), now: t);
    // v1.7：昨天做错的题今天推给你
    final wrong = WrongBook.due(now: t).length;
    if (d.isEmpty && wrong == 0) return;
    await Store.I.setStr('studyRemindDay', key);
    await Native.notifyResult(
      d.isEmpty ? '今天有 $wrong 道错题该复习了' : '今天有 ${d.length} 个视频该复习了',
      d.isEmpty
          ? '之前做错的题，再做一遍就记牢了'
          : '${d.first.$2.title}${d.length > 1 ? ' 等' : ''}${wrong > 0 ? '；还有 $wrong 道错题该复习' : ''}',
    );
  }
}

// ----------------------------- 学习计划 -----------------------------

class PlanItem {
  final DateTime day;

  /// 新学的视频
  final List<NbSrc> learn;

  /// 按遗忘曲线这天要复习的
  final List<NbSrc> review;
  const PlanItem(this.day, this.learn, this.review);
  int get learnSec => learn.fold(0, (a, s) => a + s.sec);
}

/// 按每天能学的分钟数把视频排进日子里，再按 1/2/4/7/15 天插复习。
/// 看视频时间 × [factor]（记笔记、做题、暂停），一个视频太长也至少占一天。不知道时长的按 10 分钟算。
List<PlanItem> makePlan(
  List<NbSrc> srcs,
  DateTime start,
  int minutesPerDay, {
  double factor = 1.5,
  Set<String> skip = const {},
}) {
  final day0 = DateTime(start.year, start.month, start.day);
  final budget = max(10, minutesPerDay) * 60;
  final learnDays = <List<NbSrc>>[];
  var cur = <NbSrc>[];
  var used = 0.0;
  for (final s in srcs) {
    if (skip.contains(s.bvid)) continue;
    final cost = (s.sec > 0 ? s.sec : 600) * factor;
    if (cur.isNotEmpty && used + cost > budget) {
      learnDays.add(cur);
      cur = [];
      used = 0;
    }
    cur.add(s);
    used += cost;
  }
  if (cur.isNotEmpty) learnDays.add(cur);
  final reviews = <int, List<NbSrc>>{};
  for (var i = 0; i < learnDays.length; i++) {
    for (final g in Review.gaps) {
      reviews.putIfAbsent(i + g, () => []).addAll(learnDays[i]);
    }
  }
  final last = max(
    learnDays.length,
    reviews.isEmpty ? 0 : reviews.keys.reduce(max) + 1,
  );
  return [
    for (var i = 0; i < last; i++)
      if (i < learnDays.length || (reviews[i]?.isNotEmpty ?? false))
        PlanItem(
          DateTime(day0.year, day0.month, day0.day + i),
          i < learnDays.length ? learnDays[i] : const [],
          reviews[i] ?? const [],
        ),
  ];
}

// ----------------------------- 资料 + 检索 -----------------------------

/// 一段字幕（按时间切的块，检索用）
class Chunk {
  final int src; // 第几个视频（0 开始）
  final double from;
  final String text;
  const Chunk(this.src, this.from, this.text);
}

/// 字幕按 [win] 秒切块
List<Chunk> chunksOf(int src, List<SubLine> lines, {double win = 90}) {
  final out = <Chunk>[];
  if (lines.isEmpty) return out;
  var start = lines.first.from;
  final buf = StringBuffer();
  for (final l in lines) {
    if (l.from - start >= win && buf.isNotEmpty) {
      out.add(Chunk(src, start, buf.toString().trim()));
      buf.clear();
      start = l.from;
    }
    buf
      ..write(l.text)
      ..write(' ');
  }
  if (buf.isNotEmpty) out.add(Chunk(src, start, buf.toString().trim()));
  return out;
}

/// 关键词：中文按两个字一组，英文 / 数字按词，统一小写
Set<String> grams(String s) {
  final t = s.toLowerCase();
  final out = <String>{};
  for (final m in RegExp(r'[a-z0-9]+(?:[._+=-][a-z0-9]+)*').allMatches(t)) {
    if (m[0]!.length >= 2 || RegExp(r'\d').hasMatch(m[0]!)) out.add(m[0]!);
  }
  final han = RegExp(r'[一-鿿]+');
  for (final m in han.allMatches(t)) {
    final w = m[0]!;
    if (w.length == 1) out.add(w);
    for (var i = 0; i + 1 < w.length; i++) {
      out.add(w.substring(i, i + 2));
    }
  }
  return out;
}

/// 简单的 BM25 风格打分：问题里的词在块里出现得越多越靠前；越少见的词分越高
List<Chunk> retrieve(List<Chunk> all, String q, {int maxChars = 24000}) {
  final qg = grams(q);
  if (qg.isEmpty || all.isEmpty) return const [];
  final docs = [for (final c in all) grams(c.text)];
  final df = <String, int>{};
  for (final d in docs) {
    for (final g in qg) {
      if (d.contains(g)) df[g] = (df[g] ?? 0) + 1;
    }
  }
  final n = all.length;
  final scored = <(double, int)>[];
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    for (final g in qg) {
      if (!docs[i].contains(g)) continue;
      s += log(1 + (n - df[g]! + 0.5) / (df[g]! + 0.5));
    }
    if (s > 0) scored.add((s, i));
  }
  scored.sort((a, b) => b.$1.compareTo(a.$1));
  final out = <Chunk>[];
  var used = 0;
  for (final (_, i) in scored) {
    if (used + all[i].text.length > maxChars) continue;
    out.add(all[i]);
    used += all[i].text.length;
  }
  out.sort(
    (a, b) =>
        a.src != b.src ? a.src.compareTo(b.src) : a.from.compareTo(b.from),
  );
  return out;
}

/// 「[V2 03:21]」引用
final citeRe = RegExp(r'\[V(\d{1,2})\s+(\d{1,2}:\d{2}(?::\d{2})?)\]');

/// 笔记本读好的材料
class NbData {
  final Notebook nb;

  /// 和 nb.srcs 一一对应；读不到字幕的是空
  final List<List<SubLine>> lines;
  final List<String> digests;
  NbData(this.nb, this.lines, this.digests);

  int get readable => lines.where((l) => l.isNotEmpty).length;
  int get chars =>
      lines.fold(0, (a, l) => a + l.fold(0, (b, x) => b + x.text.length + 8));

  late final List<Chunk> chunks = [
    for (var i = 0; i < lines.length; i++) ...chunksOf(i, lines[i]),
  ];

  String header() {
    final b = StringBuffer('这个笔记本「${nb.name}」里有 ${nb.srcs.length} 个视频：\n');
    for (var i = 0; i < nb.srcs.length; i++) {
      final s = nb.srcs[i];
      b.writeln(
        'V${i + 1}：${s.title}${s.up.isEmpty ? '' : '（${s.up}）'}${lines[i].isEmpty ? '（没有字幕，读不到内容）' : ''}',
      );
    }
    return b.toString();
  }

  /// 给模型的资料：全部字幕放得下就全放；放不下就放每个视频的要点 + 和问题最相关的片段
  String context(String q, {int budget = 60000}) {
    final b = StringBuffer(header());
    if (chars <= budget) {
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].isEmpty) continue;
        b
          ..writeln('\n===== V${i + 1} 字幕 =====')
          ..write(subsForPrompt(lines[i], maxChars: budget));
      }
      return b.toString();
    }
    b.writeln('\n每个视频的要点：');
    for (var i = 0; i < digests.length; i++) {
      if (digests[i].isEmpty) continue;
      b
        ..writeln('--- V${i + 1} ---')
        ..writeln(digests[i]);
    }
    final hits = retrieve(chunks, q, maxChars: max(8000, budget - b.length));
    if (hits.isNotEmpty) {
      b.writeln('\n和问题相关的字幕片段：');
      for (final c in hits) {
        b.writeln('[V${c.src + 1} ${mmss(c.from)}] ${c.text}');
      }
    }
    return b.toString();
  }
}

class Nb {
  static const ver = 1;

  /// 读每个视频的字幕（有缓存）。[onStatus] 报进度
  static Future<NbData> load(
    Notebook nb, {
    void Function(String)? onStatus,
    CancelToken? cancel,
    bool digest = true,
  }) async {
    final lines = <List<SubLine>>[];
    for (var i = 0; i < nb.srcs.length; i++) {
      if (cancel?.isCancelled ?? false) break;
      final s = nb.srcs[i];
      onStatus?.call('在读字幕 ${i + 1}/${nb.srcs.length}：${s.title}');
      try {
        final src = await Study.load(
          s.video,
          cid: s.cid,
          extras: false,
          cancel: cancel,
        );
        lines.add(src.lines);
      } catch (e) {
        DlGuard.warn('笔记本 读字幕 ${s.bvid}', e);
        lines.add(const []);
      }
    }
    while (lines.length < nb.srcs.length) {
      lines.add(const []);
    }
    final digests = List.filled(nb.srcs.length, '');
    final data = NbData(nb, lines, digests);
    if (digest && data.chars > 60000 && AiConfig.current.ready) {
      for (var i = 0; i < nb.srcs.length; i++) {
        if (cancel?.isCancelled ?? false) break;
        if (lines[i].isEmpty) continue;
        onStatus?.call('在整理要点 ${i + 1}/${nb.srcs.length}');
        try {
          digests[i] = await digestOf(nb.srcs[i], lines[i], cancel: cancel);
        } catch (e) {
          DlGuard.warn('笔记本 要点 ${nb.srcs[i].bvid}', e);
        }
      }
    }
    return data;
  }

  /// 一个视频的要点（小活模型，存缓存）
  static Future<String> digestOf(
    NbSrc s,
    List<SubLine> lines, {
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current.light;
    final id = '${s.bvid}_${s.cid}';
    final hit = await AiCache.get('digest', id, model: c.label, ver: ver);
    if (hit != null) return hit;
    final r = await AiClient(c).chatFull(
      '用 6～12 条简体中文列出这个视频的知识要点，每条一行，以「[mm:ss]」开头标出讲到的时间。只输出这些行。',
      [
        AiMsg(
          'user',
          '标题：${s.title}\n\n字幕：\n${subsForPrompt(lines, maxChars: 20000)}',
        ),
      ],
      const [],
      cancel: cancel,
      think: false,
    );
    final t = r.text.trim();
    if (t.isNotEmpty)
      await AiCache.put('digest', id, t, model: c.label, ver: ver);
    return t;
  }

  static const askSys =
      '你是学习助教，只根据「资料」回答用户关于这组视频的问题，用简体中文，清楚有条理。'
      '每个说法后面都要用「[V编号 mm:ss]」标出处，比如 [V2 03:21]，编号和时间都必须来自资料，不准编。'
      '几个视频说法不同就指出来。资料里没有的就直说「这几个视频里没讲到」，可以补一句常识但要说明是补充。';

  static Future<String> ask(
    NbData d,
    String q,
    List<(String, String)> history, {
    required void Function(String) onText,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    if (d.readable == 0) throw StateError('这些视频都没有字幕，读不到内容');
    final recent = history.length > 6
        ? history.sublist(history.length - 6)
        : history;
    final msgs = <AiMsg>[
      AiMsg(
        'user',
        '资料：\n${d.context([q, ...recent.map((e) => e.$1)].join(' '))}',
      ),
      AiMsg('assistant', '资料读完了，问吧。'),
      for (final (a, b) in recent) ...[AiMsg('user', a), AiMsg('assistant', b)],
      AiMsg('user', q),
    ];
    final buf = StringBuffer();
    final r = await AiClient(c).chatStream(
      askSys,
      msgs,
      const [],
      cancel: cancel,
      think: false,
      onText: (x) {
        buf.write(x);
        onText(buf.toString());
      },
    );
    return (r.text.isNotEmpty ? r.text : buf.toString()).trim();
  }

  static const prompts = <String, String>{
    'guide':
        '你是给高中生做复习资料的老师。根据资料写一份 Markdown「学习指南」：\n'
        '# 学习指南：主题\n## 这组视频讲什么（3～5 句）\n## 知识框架（层级列表，把各视频的内容串起来）\n'
        '## 建议的学习顺序（列出 V 编号和理由；基础的放前面）\n## 每个视频一句话\n'
        '## 重点和难点（每条带 [V编号 mm:ss]）\n## 常见问题（5 个问答）\n## 自测题（5 道，最后给答案）\n'
        '只用资料里的内容，出处格式必须是 [V编号 mm:ss]。',
    'faq':
        '根据资料整理 10 个学生最可能问的问题，每个用 2～4 句回答，回答里用 [V编号 mm:ss] 标出处。Markdown 格式，问题用 ### 开头。',
    'compare':
        '比较这几个视频：各自讲了什么、侧重点和讲法有什么不同、哪里说法不一致、各适合什么样的人看。用 Markdown，必要时用列表，带 [V编号 mm:ss] 出处。',
    'report':
        '你是认真的研究助理。根据资料写一份 Markdown「调研报告」，读者是高中生：\n'
        '# 调研报告：题目\n## 结论先说（3～5 条，每条带 [V编号 mm:ss]）\n'
        '## 详细说明（按小标题分几块，把各视频的说法串起来，每个关键说法带出处）\n'
        '## 各个视频的观点有什么不同（有分歧就写出来，说清楚谁怎么说）\n'
        '## 哪些地方资料不够或可能过时\n## 推荐先看哪几个（V 编号 + 理由）\n'
        '只用资料里的内容，不要编；出处格式必须是 [V编号 mm:ss]。',
    'cards':
        '把资料里最值得背的 20 个知识点做成记忆卡片。只输出 JSON 数组：[{"q":"正面：问题或概念","a":"背面：答案（简短）","at":"V编号 mm:ss"}]。',
  };

  static Future<String> make(
    String kind,
    NbData d, {
    bool fresh = false,
    void Function(String)? onText,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    if (d.readable == 0) throw StateError('这些视频都没有字幕，读不到内容');
    final id = '${d.nb.id}_${d.nb.srcKey}';
    if (!fresh) {
      final hit = await AiCache.get('nb_$kind', id, model: c.label, ver: ver);
      if (hit != null) {
        onText?.call(hit);
        return hit;
      }
    }
    final buf = StringBuffer();
    final r = await AiClient(c).chatStream(
      prompts[kind]!,
      [AiMsg('user', '资料：\n${d.context(prompts[kind]!)}')],
      const [],
      cancel: cancel,
      think: false,
      onText: (x) {
        buf.write(x);
        onText?.call(buf.toString());
      },
    );
    final t = (r.text.isNotEmpty ? r.text : buf.toString()).trim();
    if (kind == 'cards' && parseCards(t).isEmpty)
      throw StateError('AI 做的卡片格式不对，再试一次');
    if (t.isNotEmpty)
      await AiCache.put('nb_$kind', id, t, model: c.label, ver: ver);
    return t;
  }

  static Future<String?> cached(String kind, Notebook nb) => AiCache.get(
    'nb_$kind',
    '${nb.id}_${nb.srcKey}',
    model: AiConfig.current.label,
    ver: ver,
  );

  static Future<List<(String, String)>> qaHistory(Notebook nb) async {
    final s = await AiCache.get('nbqa', nb.id);
    if (s == null) return [];
    try {
      return [for (final e in jsonDecode(s) as List) ('${e[0]}', '${e[1]}')];
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveQa(Notebook nb, List<(String, String)> h) =>
      AiCache.put(
        'nbqa',
        nb.id,
        jsonEncode([
          for (final (a, b) in h) [a, b],
        ]),
      );
}

/// 记忆卡片
class FlashCard {
  final String q;
  final String a;

  /// 「V2 03:21」里的视频序号（1 开始）和秒
  final int? v;
  final int? at;
  const FlashCard(this.q, this.a, this.v, this.at);
}

List<FlashCard> parseCards(String text) {
  final s = text.indexOf('['), e = text.lastIndexOf(']');
  if (s < 0 || e <= s) return const [];
  try {
    final j = jsonDecode(text.substring(s, e + 1));
    if (j is! List) return const [];
    return [
      for (final x in j)
        if (x is Map &&
            '${x['q'] ?? ''}'.trim().isNotEmpty &&
            '${x['a'] ?? ''}'.trim().isNotEmpty)
          () {
            final m = RegExp(
              r'V(\d+)\s+(\d{1,2}:\d{2}(?::\d{2})?)',
            ).firstMatch('${x['at'] ?? ''}');
            return FlashCard(
              '${x['q']}'.trim(),
              '${x['a']}'.trim(),
              m == null ? null : int.parse(m[1]!),
              m == null ? null : secOf(m[2]!),
            );
          }(),
    ];
  } catch (_) {
    return const [];
  }
}
