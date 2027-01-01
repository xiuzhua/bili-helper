// v1.5：AI 学习的 8 个改进（逻辑部分，界面在 pages/ai_learn_pages.dart 等）。
//  1. 边看边问：问的时候带上当前时间点附近的字幕和当前画面
//  2. 读板书和 PPT：按章节截几张清楚的画面给能看图的模型，读出黑板 / PPT 上写的，进笔记和小结
//  3. 错题按考点诊断：错题标上科目和考点，按考点统计最弱的几块
//  4. 一步步讲题：家教式引导，不直接给答案
//  5. 英文字幕点词：查这句里的意思、听读音、加进单词卡
//  6. 拍题找视频：看图认出考点和思路，给 B站 搜索词
//  7. 笔记变复习音频：AI 写口播稿，再用你 AI 服务的语音合成读出来
//  8. 收藏夹整理：按科目分好，挑出网课
// 思路参考 BibiGPT（看画面的总结）、NotebookLM（Learning Guide 引导式讲题、音频概览）、
// Language Reactor（字幕点词、例句进生词本）、MoonDigest（收藏夹分拣），代码都是自己写的。
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'ai.dart';
import 'ai_cache.dart';
import 'ai_study.dart';
import 'api.dart';
import 'batch.dart';
import 'ff.dart';
import 'keep.dart';
import 'lesson.dart';
import 'native.dart';
import 'plat.dart';
import 'store.dart';
import 'tex.dart';
import 'words.dart';

String _mm(num s) {
  final t = s.round();
  String two(int x) => '$x'.padLeft(2, '0');
  return t >= 3600
      ? '${t ~/ 3600}:${two(t % 3600 ~/ 60)}:${two(t % 60)}'
      : '${two(t ~/ 60)}:${two(t % 60)}';
}

/// 「[03:20]」「[1:02:03]」→ 秒
int? _secOf(String s) {
  final p = s.split(':').map(int.tryParse).toList();
  if (p.any((x) => x == null) || p.length < 2 || p.length > 3) return null;
  return p.fold<int>(0, (a, b) => a * 60 + b!);
}

/// 从 AI 回的文字里挖出 JSON（可能包在 ```json 里，前后有废话）
Object? looseJson(String text, {bool list = false}) {
  final open = list ? '[' : '{', close = list ? ']' : '}';
  final a = text.indexOf(open), b = text.lastIndexOf(close);
  if (a < 0 || b <= a) return null;
  try {
    return jsonDecode(fixTexJson(text.substring(a, b + 1)));
  } catch (_) {
    return null;
  }
}

// ============================ 截一帧画面 ============================

class FrameGrab {
  FrameGrab._();

  /// FFmpeg 参数：从 [input]（在线地址或本机文件）第 [sec] 秒截一张 JPEG，宽最多 1280
  static List<String> args(String input, double sec, String out) => [
    '-y',
    '-ss',
    (sec < 0 ? 0 : sec).toStringAsFixed(2),
    if (input.startsWith('http')) ...[
      '-headers',
      'Referer: https://www.bilibili.com/\r\n',
      '-user_agent',
      'Mozilla/5.0',
    ],
    '-i',
    input,
    '-frames:v',
    '1',
    '-vf',
    "scale='min(1280,iw)':-2",
    '-q:v',
    '3',
    out,
  ];

  static Future<Directory> _dir() async {
    final d = Directory(
      '${(await getApplicationSupportDirectory()).path}/ai_img',
    );
    await d.create(recursive: true);
    return d;
  }

  /// 截一张，返回图片路径；截不到返回 null
  static Future<String?> at(List<String> inputs, double sec) async {
    final d = await _dir();
    for (final input in inputs) {
      final out =
          '${d.path}/frame_${DateTime.now().microsecondsSinceEpoch}.jpg';
      try {
        final t = await Ff.start(
          args(input, sec, out),
          stall: const Duration(seconds: 40),
        );
        final r = await t.done;
        final f = File(out);
        if (r.ok && await f.exists() && await f.length() > 0) return out;
      } catch (_) {}
    }
    return null;
  }

  /// 在线视频能截图的地址（网页小窗那档 MP4，能按时间跳）
  static Future<List<String>> urlsOf(String bvid, int cid) async =>
      (await BiliApi.I.previewSrc(bvid, cid, qn: 64)).urls;
}

// ============================ 1. 边看边问 ============================

class LiveAsk {
  LiveAsk._();

  static const sys =
      '你是视频学习助教。学生正在看一个视频，停在下面写的「当前时间」，问的多半是这里的内容。'
      '如果附了截图，那就是当前画面：黑板、白板、PPT 上写的字和公式要认真读出来再回答。'
      '先直接回答问题，简洁清楚，用简体中文，$texRule。'
      '提到视频里的地方用 [mm:ss] 标时间。字幕和画面里都没有的内容可以用常识补充，但要说明是补充。';

  /// 当前时间前 [before] 秒到后 [after] 秒的字幕
  static String around(
    List<SubLine> lines,
    double at, {
    double before = 90,
    double after = 30,
  }) => [
    for (final l in lines)
      if (l.to >= at - before && l.from <= at + after)
        '[${_mm(l.from)}] ${l.text}',
  ].join('\n');

  static String material({
    required String title,
    required double at,
    List<SubLine> lines = const [],
    bool hasImg = false,
  }) {
    final near = around(lines, at);
    return '视频：$title\n当前时间：${_mm(at)}\n'
        '${near.isEmpty ? '（这个视频没读到字幕）' : '当前时间附近的字幕：\n$near'}\n'
        '${hasImg ? '截图是当前画面。' : '（没有截图）'}';
  }

  static Future<String> ask({
    required String title,
    required double at,
    required String question,
    List<SubLine> lines = const [],
    String? img,
    List<(String, String)> history = const [],
    required void Function(String soFar) onText,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    final msgs = <AiMsg>[
      for (final (q, a)
          in history.length > 4
              ? history.sublist(history.length - 4)
              : history) ...[AiMsg('user', q), AiMsg('assistant', a)],
      AiMsg(
        'user',
        '${material(title: title, at: at, lines: lines, hasImg: img != null)}\n\n问题：$question',
        imgs: img == null ? const [] : [img],
      ),
    ];
    final buf = StringBuffer();
    final r = await AiClient(c).chatStream(
      sys,
      msgs,
      const [],
      cancel: cancel,
      think: false,
      onText: (d) {
        buf.write(d);
        onText(buf.toString());
      },
    );
    return (r.text.isNotEmpty ? r.text : buf.toString()).trim();
  }
}

// ============================ 2. 读板书和 PPT ============================

class BoardShot {
  final int at;
  final String path;
  final String text;
  const BoardShot(this.at, this.path, this.text);
  bool get empty => text.isEmpty || text.contains('没有板书');
  Map<String, dynamic> toJson() => {'at': at, 'p': path, 't': text};
  static BoardShot? fromJson(Object? j) => j is Map && j['at'] is num
      ? BoardShot(
          (j['at'] as num).toInt(),
          '${j['p'] ?? ''}',
          '${j['t'] ?? ''}',
        )
      : null;
}

class BoardReader {
  BoardReader._();

  static const sys =
      '下面是一节网课视频在几个时间点的截图（每张图前面写了时间）。把每张图里黑板、白板、PPT、讲义上写的内容整理出来：'
      '公式写成纯文字（如 F = m a、x^2 + 2x = 0、sin30° = 1/2），文字、例题、表格、图的说明都要，按图里的顺序。'
      '每张图一段，格式严格是「[mm:ss] 内容」，同一段里可以换行。图里没有板书或 PPT（只有人、风景、片头）就写「[mm:ss] （没有板书）」。'
      '只写图里真的有的，看不清的写「（看不清）」，不要编。';

  /// 截哪几个时间：UP 分了章节就取每章开头后 20 秒（板书多半写好了），不然均匀取；最多 [n] 张
  static List<int> pickTimes(
    double dur,
    List<double> chapterStarts, {
    int n = 8,
  }) {
    if (dur <= 0) return const [];
    final out = <int>{};
    if (chapterStarts.length >= 2) {
      for (final s in chapterStarts) {
        final t = (s + 20).clamp(5, dur - 3).round();
        out.add(t);
      }
    }
    if (out.length < 3) {
      out.clear();
      final k = n.clamp(1, 16);
      for (var i = 0; i < k; i++) {
        out.add((dur * (i + 0.6) / k).clamp(5, dur - 3).round());
      }
    }
    final l = out.toList()..sort();
    if (l.length <= n) return l;
    // 太多就均匀挑 n 个
    return [for (var i = 0; i < n; i++) l[(i * l.length / n).floor()]];
  }

  /// 「[03:20] 内容…」→ (秒, 内容)，内容可以跨行
  static List<(int, String)> parse(String text) {
    final out = <(int, String)>[];
    final re = RegExp(r'^\s*\[(\d{1,2}:\d{2}(?::\d{2})?)\]\s*(.*)$');
    for (final raw in text.split('\n')) {
      final m = re.firstMatch(raw);
      if (m != null) {
        final s = _secOf(m[1]!);
        if (s != null) {
          out.add((s, m[2]!.trim()));
          continue;
        }
      }
      if (out.isNotEmpty && raw.trim().isNotEmpty) {
        final (s, t) = out.removeLast();
        out.add((s, t.isEmpty ? raw.trim() : '$t\n${raw.trim()}'));
      }
    }
    return out;
  }

  /// 给写笔记 / 小结的提示词加的一段
  static String forPrompt(List<BoardShot> l) {
    final use = l.where((b) => !b.empty).toList();
    if (use.isEmpty) return '';
    return '\n\n板书 / PPT（从视频截图里读出来的，字幕里可能没念出来）：\n'
        '${use.map((b) => '[${_mm(b.at)}] ${b.text}').join('\n')}';
  }

  static Future<List<BoardShot>> cached(String id) async {
    final s = await AiCache.get('board', id);
    if (s == null) return const [];
    try {
      return [for (final e in jsonDecode(s) as List) ?BoardShot.fromJson(e)];
    } catch (_) {
      return const [];
    }
  }

  /// 截图 → 每 4 张一批给模型读 → 存下来（写笔记、课后小结时自动带上）
  static Future<List<BoardShot>> read(
    StudySrc src, {
    int n = 8,
    void Function(String)? onStatus,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    var dur = src.duration;
    if (dur <= 0 && src.lines.isNotEmpty) dur = src.lines.last.to;
    final times = pickTimes(dur, [
      for (final ch in src.upChapters) ch.from,
    ], n: n);
    if (times.isEmpty) throw StateError('不知道视频多长，没法挑截图的时间');
    onStatus?.call('取视频地址…');
    final urls = await FrameGrab.urlsOf(src.v.bvid, src.cid);
    final shots = <(int, String)>[];
    for (final (i, t) in times.indexed) {
      if (cancel?.isCancelled == true) break;
      onStatus?.call('截图 ${i + 1}/${times.length}（${_mm(t)}）');
      final p = await FrameGrab.at(urls, t.toDouble());
      if (p != null) shots.add((t, p));
    }
    if (shots.isEmpty) throw StateError('一张画面都没截到，可能是网络不好或者这个视频不让在线看');
    final out = <BoardShot>[];
    for (var k = 0; k < shots.length; k += 4) {
      final batch = shots.sublist(k, (k + 4).clamp(0, shots.length));
      onStatus?.call('AI 在读板书 ${k ~/ 4 + 1}/${(shots.length + 3) ~/ 4}…');
      final r = await AiClient(c).chatFull(
        sys,
        [
          AiMsg(
            'user',
            '视频：${src.v.title}\n截图时间依次是：${batch.map((b) => _mm(b.$1)).join('、')}',
            imgs: [for (final b in batch) b.$2],
          ),
        ],
        const [],
        cancel: cancel,
        think: false,
      );
      final got = {for (final (s, t) in parse(r.text)) s: t};
      for (final (t, p) in batch) {
        // 模型偶尔把时间写偏一两秒：找最近的
        var text = got[t];
        if (text == null && got.isNotEmpty) {
          final near = got.keys.reduce(
            (a, b) => (a - t).abs() <= (b - t).abs() ? a : b,
          );
          if ((near - t).abs() <= 3) text = got.remove(near);
        }
        out.add(BoardShot(t, p, text ?? ''));
      }
    }
    await AiCache.put(
      'board',
      src.id,
      jsonEncode([for (final b in out) b.toJson()]),
    );
    await AiCache.put('boardtxt', src.id, forPrompt(out));
    return out;
  }
}

// ============================ 3. 错题按考点诊断 ============================

class TopicTag {
  final String subject;
  final String topic;
  const TopicTag(this.subject, this.topic);
  Map<String, String> toJson() => {'s': subject, 't': topic};
}

class TopicStat {
  final String subject;
  final String topic;
  final List<WrongQ> qs;
  const TopicStat(this.subject, this.topic, this.qs);

  /// 越大越弱：错的次数多、对的次数少
  double get weight =>
      qs.fold(0.0, (a, q) => a + q.wrong - q.right * 0.5) + qs.length;
}

class Diagnosis {
  Diagnosis._();
  static const _key = 'wrongTopics';

  static const sys =
      '给每道错题标上高考科目和考点。科目只能是：语文、数学、英语、物理、化学、生物、历史、地理、政治、其他。'
      '考点用高考常见的说法，越具体越好但不超过 10 个字（如「牛顿第二定律」「动量守恒」「定语从句」「等差数列」）。'
      '只输出 JSON 数组，不要别的文字：[{"i":题号,"s":"科目","t":"考点"}]';

  static Map<String, TopicTag> get tags => Keep.map(
    _key,
    (j) =>
        j is Map ? TopicTag('${j['s'] ?? '其他'}', '${j['t'] ?? '未分类'}') : null,
  );

  static Future<void> _save(Map<String, TopicTag> m) => Store.I.setStr(
    _key,
    jsonEncode({for (final e in m.entries) e.key: e.value.toJson()}),
  );

  static const _subjects = {
    '语文', '数学', '英语', '物理', '化学', '生物', '历史', '地理', '政治', '其他', //
  };

  /// v1.7.3：直接记一道题的考点（拍题时 AI 已经认出来了，不用再问一遍）
  static Future<void> put(String key, String subject, String topic) => _save(
    tags
      ..[key] = TopicTag(
        _subjects.contains(subject) ? subject : '其他',
        topic.isEmpty ? '未分类' : topic,
      ),
  );

  /// 解析 AI 标的考点，[qs] 是这一批送去的题
  static Map<String, TopicTag> parseTags(String text, List<WrongQ> qs) {
    final j = looseJson(text, list: true);
    if (j is! List) return {};
    final out = <String, TopicTag>{};
    for (final e in j.whereType<Map>()) {
      final i = e['i'];
      if (i is! num || i < 1 || i > qs.length) continue;
      final s = '${e['s'] ?? ''}'.trim();
      final t = '${e['t'] ?? ''}'.trim();
      out[qs[i.toInt() - 1].key] = TopicTag(
        _subjects.contains(s) ? s : '其他',
        t.isEmpty ? '未分类' : t,
      );
    }
    return out;
  }

  /// 没标过的错题送去标考点（30 道一批），返回全部标记
  static Future<Map<String, TopicTag>> tagAll(
    List<WrongQ> all, {
    void Function(String)? onStatus,
    CancelToken? cancel,
  }) async {
    final m = tags;
    final todo = all.where((q) => !m.containsKey(q.key)).toList();
    if (todo.isEmpty) return m;
    final c = AiConfig.current.light;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    for (var k = 0; k < todo.length; k += 30) {
      final batch = todo.sublist(k, (k + 30).clamp(0, todo.length));
      onStatus?.call('AI 在给错题标考点 ${k + batch.length}/${todo.length}…');
      final text = [
        for (final (i, q) in batch.indexed)
          '${i + 1}. （来自视频「${q.title}」）${q.q.q}',
      ].join('\n');
      final r = await AiClient(c).chatFull(
        sys,
        [AiMsg('user', text)],
        const [],
        cancel: cancel,
        think: false,
      );
      m.addAll(parseTags(r.text, batch));
      await _save(m);
    }
    return m;
  }

  /// 按考点统计，最弱的在前
  static List<TopicStat> stats(List<WrongQ> all, Map<String, TopicTag> tags) {
    final g = <String, List<WrongQ>>{};
    final tagOf = <String, TopicTag>{};
    for (final q in all) {
      final t = tags[q.key] ?? const TopicTag('其他', '未分类');
      final k = '${t.subject}|${t.topic}';
      (g[k] ??= []).add(q);
      tagOf[k] = t;
    }
    final out = [
      for (final e in g.entries)
        TopicStat(tagOf[e.key]!.subject, tagOf[e.key]!.topic, e.value),
    ];
    out.sort((a, b) => b.weight.compareTo(a.weight));
    return out;
  }

  /// 找视频用的搜索词
  static String searchWord(TopicStat s) =>
      '${s.topic} ${s.subject == '其他' ? '' : s.subject}高考'
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
}

// ============================ 4. 一步步讲题 ============================

class Tutor {
  Tutor._();

  static const sys =
      '你是耐心的高中家教，用引导的方式讲题，不要一上来就给答案。\n'
      '1. 先弄清题目在问什么，问学生已经知道什么、卡在哪一步。\n'
      '2. 每次只往前推进一小步，最后提一个问题让学生自己想或算，等学生回答。\n'
      '3. 学生答对了就肯定一句再进下一步；答错了指出哪里不对，给一个小提示，不要直接改成正确答案。\n'
      '4. 学生连续两次说不会，或者明确说「直接告诉我答案」，再把这一步完整讲清楚。\n'
      '5. 做完后让学生用一句话说出方法，再出一道同类的小题让他练。\n'
      '回复要短（一般不超过 6 行），用简体中文，$texRule。有图就先把图里的题目读出来确认。';

  static Future<String> reply(
    List<AiMsg> history, {
    String context = '',
    required void Function(String soFar) onText,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    final buf = StringBuffer();
    final r = await AiClient(c).chatStream(
      context.isEmpty ? sys : '$sys\n\n参考资料（题目来自这里）：\n$context',
      history.length > 20 ? history.sublist(history.length - 20) : history,
      const [],
      cancel: cancel,
      think: false,
      onText: (d) {
        buf.write(d);
        onText(buf.toString());
      },
    );
    return (r.text.isNotEmpty ? r.text : buf.toString()).trim();
  }

  /// 从错题开一局：把题目和选项写成第一句
  static String fromWrong(WrongQ w) => [
    '这道题我做错了，带我一步步做一遍：',
    w.q.q,
    for (final (i, o) in w.q.options.indexed) '${'ABCD'[i.clamp(0, 3)]}. $o',
  ].join('\n');
}

// ============================ 5. 英文字幕点词 ============================

class WordTap {
  WordTap._();

  /// 一行字幕切成 (文字, 是不是英文单词)
  static List<(String, bool)> tokens(String line) {
    final out = <(String, bool)>[];
    final re = RegExp(r"[A-Za-z]+(?:['’-][A-Za-z]+)*");
    var p = 0;
    for (final m in re.allMatches(line)) {
      if (m.start > p) out.add((line.substring(p, m.start), false));
      out.add((m[0]!, true));
      p = m.end;
    }
    if (p < line.length) out.add((line.substring(p), false));
    return out;
  }

  /// 字幕里有英文吗（一半以上的字母是英文才算）
  static bool isEnglish(List<SubLine> lines) {
    var en = 0, all = 0;
    for (final l in lines.take(80)) {
      for (final r in l.text.runes) {
        if (r > 0x20 && r != 0x3000) all++;
        if ((r >= 65 && r <= 90) || (r >= 97 && r <= 122)) en++;
      }
    }
    return all > 0 && en / all > 0.5;
  }

  /// 词形还原（够用就好）：去掉常见词尾再查自带词表
  static List<String> stems(String w) {
    final l = w.toLowerCase().replaceAll('’', "'");
    final out = <String>[l];
    void add(String s) {
      if (s.length >= 2 && !out.contains(s)) out.add(s);
    }

    if (l.endsWith("'s")) add(l.substring(0, l.length - 2));
    if (l.endsWith('ies')) add('${l.substring(0, l.length - 3)}y');
    if (l.endsWith('es')) add(l.substring(0, l.length - 2));
    if (l.endsWith('s')) add(l.substring(0, l.length - 1));
    if (l.endsWith('ied')) add('${l.substring(0, l.length - 3)}y');
    if (l.endsWith('ed')) {
      add(l.substring(0, l.length - 2));
      add(l.substring(0, l.length - 1));
    }
    if (l.endsWith('ing')) {
      add(l.substring(0, l.length - 3));
      add('${l.substring(0, l.length - 3)}e');
    }
    return out;
  }

  static WordCard? local(String w) {
    final all = {for (final c in WordBook.I.builtin) c.w.toLowerCase(): c};
    for (final s in stems(w)) {
      final c = all[s];
      if (c != null) return c;
    }
    return null;
  }

  static const sys =
      '你是英语老师，学生是准备高考的高中生。给出这个词在这句话里的意思。只输出一行，格式严格是：'
      '「原形|音标|词性和在这句里的中文意思（再补一个常用义）」，例如「run|/rʌn/|v. 经营（这里）；跑」。';

  /// 查词：先查自带词表，查不到或想看这句里的意思再问 AI（结果存下来）
  static Future<(String, String, String)> lookup(
    String word,
    String sentence, {
    CancelToken? cancel,
  }) async {
    final key = '${word.toLowerCase()}|${sentence.hashCode}';
    final hit = await AiCache.get('wordtap', key);
    final text =
        hit ??
        (await AiClient(AiConfig.current.light).chatFull(
          sys,
          [AiMsg('user', '词：$word\n句子：$sentence')],
          const [],
          cancel: cancel,
          think: false,
        )).text.trim();
    if (hit == null && text.isNotEmpty) await AiCache.put('wordtap', key, text);
    return parseLookup(text, word);
  }

  static (String, String, String) parseLookup(String text, String word) {
    final line = text
        .split('\n')
        .firstWhere((l) => l.contains('|'), orElse: () => text)
        .trim();
    final p = line.split('|').map((s) => s.trim()).toList();
    if (p.length >= 3)
      return (p[0].isEmpty ? word : p[0], p[1], p.sublist(2).join('|'));
    if (p.length == 2) return (p[0].isEmpty ? word : p[0], '', p[1]);
    return (word, '', line);
  }
}

/// 读单词：用有道词典的公开发音（美音），不登录、只发这个词
class WordVoice {
  WordVoice._();
  static VideoPlayerController? _c;

  static String url(String w) =>
      'https://dict.youdao.com/dictvoice?audio=${Uri.encodeQueryComponent(w.trim())}&type=2';

  static Future<String?> say(String w) async {
    if (w.trim().isEmpty) return null;
    try {
      final old = _c;
      _c = null;
      await old?.dispose();
      final c = _c = VideoPlayerController.networkUrl(Uri.parse(url(w)));
      await c.initialize();
      await c.play();
      Future.delayed(const Duration(seconds: 8), () {
        if (identical(_c, c)) {
          _c = null;
          c.dispose();
        }
      });
      return null;
    } catch (e) {
      return '读音放不出来：$e';
    }
  }
}

// ============================ 6. 拍题找视频 ============================

class SnapResult {
  final String subject;
  final String topic;
  final String question;
  final String idea;
  final List<String> keywords;
  const SnapResult(
    this.subject,
    this.topic,
    this.question,
    this.idea,
    this.keywords,
  );

  static SnapResult? parse(String text) {
    final j = looseJson(text);
    if (j is! Map) return null;
    final kw = [
      for (final k in (j['keywords'] as List?) ?? const []) '$k'.trim(),
    ].where((k) => k.isNotEmpty).take(3).toList();
    final topic = '${j['topic'] ?? ''}'.trim();
    if (topic.isEmpty && kw.isEmpty) return null;
    return SnapResult(
      '${j['subject'] ?? ''}'.trim(),
      topic,
      '${j['question'] ?? ''}'.trim(),
      '${j['idea'] ?? ''}'.trim(),
      kw.isEmpty ? ['$topic 高考'] : kw,
    );
  }
}

class Snap {
  Snap._();
  static const sys =
      '你是高中老师。看图里的题目，只输出一个 JSON，不要别的文字：'
      '{"subject":"科目","topic":"考点（10 字以内）","question":"把题目读出来，选择题连选项一起",'
      '"idea":"解题思路，3～5 句，讲方法和关键一步，不给最终答案","keywords":["适合在 B站 搜讲解视频的词1","词2"]}。'
      '图里不是题目就把 topic 写成「不是题目」。$texRuleJson。';

  static Future<SnapResult> solve(String img, {CancelToken? cancel}) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    final r = await AiClient(c).chatFull(
      sys,
      [
        AiMsg('user', '这道题', imgs: [img]),
      ],
      const [],
      cancel: cancel,
      think: false,
    );
    final s = SnapResult.parse(r.text);
    if (s == null) throw StateError('AI 没认出来，换一张清楚点的照片再试');
    return s;
  }
}

// ============================ 7. 笔记变复习音频 ============================

class Tts {
  Tts._();
  static String get model => Store.I.str('aiTtsModel', '');
  static String get voice {
    final v = Store.I.str('aiTtsVoice', '').trim();
    return v.isEmpty ? 'alloy' : v;
  }

  static String url(AiConfig c) {
    var b = c.base.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    if (c.provider == AiProvider.azure) {
      return '$b/openai/deployments/$model/audio/speech?api-version=${c.apiVersion.trim()}';
    }
    if (b.endsWith('/chat/completions')) b = b.substring(0, b.length - 17);
    return Uri.parse(b).path.isEmpty ? '$b/v1/audio/speech' : '$b/audio/speech';
  }

  /// 按句子切成每段不超过 [max] 字
  static List<String> chunks(String text, {int max = 1200}) {
    final parts = text.split(RegExp(r'(?<=[。！？!?；;\n])'));
    final out = <String>[];
    var cur = StringBuffer();
    for (final p in parts) {
      if (cur.length + p.length > max && cur.isNotEmpty) {
        out.add(cur.toString().trim());
        cur = StringBuffer();
      }
      if (p.length > max) {
        for (var i = 0; i < p.length; i += max) {
          out.add(p.substring(i, (i + max).clamp(0, p.length)).trim());
        }
      } else {
        cur.write(p);
      }
    }
    if (cur.toString().trim().isNotEmpty) out.add(cur.toString().trim());
    return out.where((s) => s.isNotEmpty).toList();
  }

  static Future<List<int>> speak(String text, {CancelToken? cancel}) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    if (model.isEmpty)
      throw StateError('先在 AI 设置里填「语音合成模型」（比如 tts-1），你的 AI 服务要支持语音合成');
    try {
      final r =
          await Dio(
            BaseOptions(receiveTimeout: const Duration(minutes: 3)),
          ).post<List<int>>(
            url(c),
            data: {
              'model': model,
              'voice': voice,
              'input': text,
              'response_format': 'mp3',
            },
            cancelToken: cancel,
            options: Options(
              responseType: ResponseType.bytes,
              headers: {
                if (c.provider == AiProvider.azure)
                  'api-key': c.key
                else
                  'Authorization': 'Bearer ${c.key}',
              },
            ),
          );
      final b = r.data ?? const [];
      if (b.length < 200) throw StateError('语音合成返回的不是音频');
      return b;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      final code = e.response?.statusCode ?? -1;
      throw StateError(
        code == 404 || code == 400
            ? '你的 AI 服务好像不支持语音合成（$code），换个支持 /audio/speech 的服务或模型名'
            : '语音合成失败（$code）：${e.message}',
      );
    }
  }
}

class ReviewAudio {
  ReviewAudio._();

  static const sys =
      '把下面学过的网课内容改写成一段 3～6 分钟的口播复习稿（800～1500 字），给准备高考的高中生走路、吃饭、睡前听。'
      '像老师聊天一样自然，按知识点一个个讲清楚，重要的公式用口语读出来（如「F 等于 m 乘 a」），材料里的 LaTeX 符号不要照抄。'
      '如果给了「做错过的题」，挑最要紧的一两道讲讲错在哪、该怎么想。'
      '不要用 Markdown、列表符号、表格和括号注释，不要念时间点。开头一句说今天复习什么，'
      '结尾提两三个问题让人在脑子里回答。用简体中文。';

  /// v1.7：用哪个读：'auto'（AI 服务有语音合成就用它，没有用手机自带的）/ 'ai' / 'system'
  static String get engine => Store.I.str('reviewTtsEngine', 'auto');
  static Future<void> setEngine(String e) =>
      Store.I.setStr('reviewTtsEngine', e);

  /// 这次实际用哪个：true = 手机自带
  static bool get useSystem => switch (engine) {
    'system' => true,
    'ai' => false,
    _ => Tts.model.isEmpty,
  };

  /// 手机自带朗读的语速（0.5～2.0）
  static double get sysRate =>
      (Store.I.integer('reviewTtsRate', 100) / 100).clamp(0.5, 2.0);

  /// 读一节课的课后小结（和网课笔记页用同一份缓存）
  static Future<String?> lessonNote(LessonRec r) => AiCache.get(
    'lesson',
    '${r.bvid}_${r.cid}',
    model: AiConfig.current.label,
    ver: Study.ver,
  );

  /// v1.7：这几节课做错过的题（讲稿里带上），最多 [max] 道
  static String wrongOf(
    List<LessonRec> recs,
    List<WrongQ> wrong, {
    int max = 5,
  }) {
    final ids = {for (final r in recs) r.bvid};
    final l = wrong.where((w) => ids.contains(w.bvid)).take(max).toList();
    if (l.isEmpty) return '';
    final b = StringBuffer('## 做错过的题\n');
    for (final w in l) {
      final q = w.q;
      b.writeln('题：${q.q}');
      if (q.isOpen) {
        if (q.explain.isNotEmpty) b.writeln('思路：${q.explain}');
        continue;
      }
      b.writeln(
        '正确答案：${q.answerText}${q.explain.isEmpty ? '' : '（${q.explain}）'}',
      );
    }
    return b.toString();
  }

  static Future<String> material(
    List<LessonRec> recs, {
    bool makeMissing = false,
    void Function(String)? onStatus,
    CancelToken? cancel,
  }) async {
    final b = StringBuffer();
    var got = 0;
    for (final r in recs) {
      var hit = await lessonNote(r);
      // v1.7：还没出过小结的课，先出小结（要读字幕，花一点 AI 额度）
      if (hit == null && makeMissing) {
        onStatus?.call('先给「${r.title}」出课后小结…');
        try {
          final src = await Study.load(
            r.video,
            cid: r.cid,
            extras: false,
            cancel: cancel,
          );
          if (src.ok) hit = await Study.make('lesson', src, cancel: cancel);
        } catch (e) {
          if (cancel?.isCancelled ?? false) rethrow;
        }
      }
      if (hit == null) continue;
      got++;
      b.writeln('## ${r.title}');
      final t = hit.length > 3000 ? hit.substring(0, 3000) : hit;
      b.writeln(
        t
            .split('\n')
            .where(
              (l) => !l.trim().startsWith('{') && !l.trim().startsWith('['),
            )
            .join('\n'),
      );
      b.writeln();
    }
    if (got == 0) return '';
    return b.toString();
  }

  static Future<String> script(
    List<LessonRec> recs, {
    String extra = '',
    void Function(String)? onStatus,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    final note = await material(
      recs,
      makeMissing: recs.length <= 3,
      onStatus: onStatus,
      cancel: cancel,
    );
    if (note.isEmpty) {
      throw StateError('这几节课还没有课后小结（或者视频没有字幕），先在网课笔记里出个小结');
    }
    onStatus?.call('AI 在写复习稿…');
    final m = '$note\n${wrongOf(recs, WrongBook.all())}\n$extra'.trim();
    final r = await AiClient(
      c,
    ).chatFull(sys, [AiMsg('user', m)], const [], cancel: cancel, think: false);
    return r.text.trim();
  }

  /// 文件名：一节课用课名，几节课用「复习 时分」
  static String fileName(List<LessonRec> recs, DateTime now) {
    String two(int x) => '$x'.padLeft(2, '0');
    final day = '${now.year}-${two(now.month)}-${two(now.day)}';
    if (recs.length == 1) {
      var t = Batch.safeName(recs.first.title);
      if (t.length > 40) t = t.substring(0, 40);
      return '$day 复习 $t.mp3';
    }
    return '$day 复习 ${two(now.hour)}${two(now.minute)}.mp3';
  }

  /// ffmpeg：把几段（MP3 或 WAV）拼成一个 MP3
  static List<String> joinArgs(String list, String out, {required bool copy}) =>
      [
        '-y',
        '-f',
        'concat',
        '-safe',
        '0',
        '-i',
        list,
        if (copy) ...['-c', 'copy'] else ...['-c:a', 'libmp3lame', '-q:a', '5'],
        out,
      ];

  /// 稿子读成 MP3，存到下载的音频文件夹里的「复习音频」。返回文件路径
  static Future<String> make(
    List<LessonRec> recs, {
    String extra = '',
    void Function(String)? onStatus,
    CancelToken? cancel,
  }) async {
    final sysTts = useSystem;
    if (sysTts) {
      final (ok, _) = await Native.ttsStatus();
      if (!ok) {
        throw StateError(
          Plat.ios
              ? '系统朗读用不了。可以去 设置 → 辅助功能 → 朗读内容 → 声音 里下载一个中文的声音，或者在 AI 设置里填语音合成模型'
              : '这台手机没有能用的语音朗读引擎。可以在系统设置里装一个（比如「讯飞语记」「谷歌语音服务」），或者在 AI 设置里填语音合成模型',
        );
      }
    } else if (Tts.model.isEmpty) {
      throw StateError('还没设语音合成模型。可以改用「${Plat.ios ? '系统' : '手机'}自带朗读」');
    }
    onStatus?.call('AI 在写复习稿…');
    final text = await script(
      recs,
      extra: extra,
      onStatus: onStatus,
      cancel: cancel,
    );
    final parts = Tts.chunks(text, max: sysTts ? 900 : 1200);
    final tmp = Directory(
      '${(await getTemporaryDirectory()).path}/review_${DateTime.now().millisecondsSinceEpoch}',
    );
    await tmp.create(recursive: true);
    try {
      final files = <String>[];
      for (final (i, p) in parts.indexed) {
        if (cancel?.isCancelled ?? false) throw StateError('取消了');
        onStatus?.call('在读成语音 ${i + 1}/${parts.length}…');
        if (sysTts) {
          final f = '${tmp.path}/$i.wav';
          if (!await Native.ttsToFile(p, f, rate: sysRate)) {
            throw StateError(
              '手机自带朗读没读出来（第 ${i + 1} 段）。${Plat.ios ? '换个声音' : '换个朗读引擎'}，或者改用 AI 语音试试',
            );
          }
          files.add(f);
        } else {
          final f = File('${tmp.path}/$i.mp3');
          await f.writeAsBytes(await Tts.speak(p, cancel: cancel));
          files.add(f.path);
        }
      }
      var dir = await Batch.destDir(JobKind.mp3);
      dir = '$dir/复习音频';
      if (!await Batch.ensureWritable(dir, ext: 'mp3')) {
        throw StateError(Plat.ios ? Plat.cantSave : '没有存储权限，存不了');
      }
      final out = '$dir/${fileName(recs, DateTime.now())}';
      if (files.length == 1 && !sysTts) {
        await File(files.first).copy(out);
      } else {
        onStatus?.call(sysTts ? '转成 MP3…' : '拼起来…');
        final list = File('${tmp.path}/list.txt');
        await list.writeAsString(files.map((p) => "file '$p'").join('\n'));
        final t = await Ff.start(joinArgs(list.path, out, copy: !sysTts));
        final r = await t.done;
        if (!r.ok) throw StateError('拼音频失败：${r.tail}');
      }
      await Native.scan([out]);
      return out;
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }
}

// ============================ 8. 收藏夹整理 ============================

const favSubjects = [
  '语文',
  '数学',
  '英语',
  '物理',
  '化学',
  '生物',
  '历史',
  '地理',
  '政治',
  '音乐',
  '其他',
];

class SortedVid {
  final VideoItem v;
  final String subject;
  final bool course;
  const SortedVid(this.v, this.subject, this.course);
}

class FavSort {
  FavSort._();

  static const sys =
      '下面是一个高中生 B站 收藏夹里的视频（序号. 标题｜UP 主）。给每个视频分科目，并判断是不是用来学习的（网课、讲题、知识讲解、考试经验算学习；歌曲、娱乐、游戏不算）。'
      '科目只能是：语文、数学、英语、物理、化学、生物、历史、地理、政治、音乐、其他。'
      '只输出 JSON 数组，不要别的文字：[{"i":序号,"s":"科目","c":true 或 false}]';

  static List<SortedVid> parse(String text, List<VideoItem> vs) {
    final j = looseJson(text, list: true);
    final got = <int, (String, bool)>{};
    if (j is List) {
      for (final e in j.whereType<Map>()) {
        final i = e['i'];
        if (i is! num || i < 1 || i > vs.length) continue;
        final s = '${e['s'] ?? ''}'.trim();
        got[i.toInt()] = (favSubjects.contains(s) ? s : '其他', e['c'] == true);
      }
    }
    return [
      for (final (i, v) in vs.indexed)
        SortedVid(v, got[i + 1]?.$1 ?? '其他', got[i + 1]?.$2 ?? false),
    ];
  }

  static Future<List<SortedVid>> sort(
    List<VideoItem> vs, {
    void Function(String)? onStatus,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current.light;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    final out = <SortedVid>[];
    for (var k = 0; k < vs.length; k += 60) {
      final b = vs.sublist(k, (k + 60).clamp(0, vs.length));
      onStatus?.call('AI 在分类 ${k + b.length}/${vs.length}…');
      final r = await AiClient(c).chatFull(
        sys,
        [
          AiMsg(
            'user',
            [for (final (i, v) in b.indexed) '${i + 1}. ${v.title}｜${v.upName}']
                .join('\n'),
          ),
        ],
        const [],
        cancel: cancel,
        think: false,
      );
      out.addAll(parse(r.text, b));
    }
    return out;
  }

  /// 按科目分组，网课在前
  static Map<String, List<SortedVid>> group(List<SortedVid> l) {
    final m = <String, List<SortedVid>>{};
    for (final s in favSubjects) {
      final g = l.where((x) => x.subject == s).toList()
        ..sort((a, b) => (b.course ? 1 : 0) - (a.course ? 1 : 0));
      if (g.isNotEmpty) m[s] = g;
    }
    return m;
  }
}
