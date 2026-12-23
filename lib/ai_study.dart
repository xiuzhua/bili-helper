// v1.4-C2：看懂一个视频 / 用视频学习。
// 参考 BibiGPT（章节、导图、转文章、测验）、YouTube 的 Ask（带时间点的问答）和 B站 高能进度条。
// 这里只放逻辑和解析（纯函数方便测），界面在 pages/study_page.dart。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'ai.dart';
import 'ai_cache.dart';
import 'ai_text.dart';
import 'api.dart';
import 'batch.dart';
import 'comments.dart';
import 'danmaku.dart';
import 'dl_guard.dart';
import 'dl_meta.dart';
import 'ff.dart';
import 'lesson.dart';
import 'native.dart';
import 'spaced.dart';
import 'store.dart';
import 'tex.dart';

// ----------------------------- 时间 -----------------------------

String mmss(num s) {
  final t = s.round();
  final h = t ~/ 3600, m = (t % 3600) ~/ 60, sec = t % 60;
  String two(int x) => '$x'.padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}

/// 「03:21」「1:02:03」→ 秒
int? secOf(String s) {
  final p = s.split(':').map(int.tryParse).toList();
  if (p.isEmpty || p.any((x) => x == null)) return null;
  return switch (p.length) {
    2 => p[0]! * 60 + p[1]!,
    3 => p[0]! * 3600 + p[1]! * 60 + p[2]!,
    _ => null,
  };
}

/// 文字里的 [mm:ss] / [h:mm:ss] 时间点
final timeRe = RegExp(r'\[(\d{1,2}:\d{2}(?::\d{2})?)\]');

// ----------------------------- 材料 -----------------------------

/// 学习要用的材料：字幕（或语音转写）+ UP 分的章节
class StudySrc {
  final VideoItem v;
  final int cid;
  final List<SubLine> lines;

  /// sub 字幕 / ai-sub B站 AI 字幕 / asr 语音转文字 / none 什么都没有
  final String via;
  final List<Chapter> upChapters;
  final double duration;
  const StudySrc(
    this.v,
    this.cid,
    this.lines, {
    this.via = 'none',
    this.upChapters = const [],
    this.duration = 0,
  });

  String get id => '${v.bvid}_$cid';
  bool get ok => lines.isNotEmpty;
  String get viaLabel => switch (via) {
    'sub' => '用的是字幕',
    'ai-sub' => '用的是 B站 自动生成的字幕',
    'asr' => '用的是语音转文字',
    _ => '这个视频没有字幕',
  };

  /// 发给模型的材料
  String prompt({int maxChars = 30000}) {
    final b = StringBuffer('视频标题：${v.title}\n');
    if (v.upName.isNotEmpty) b.writeln('UP 主：${v.upName}');
    if (duration > 0) b.writeln('时长：${mmss(duration)}');
    if (upChapters.isNotEmpty) {
      b.writeln('UP 分的章节：');
      for (final c in upChapters) {
        b.writeln('[${mmss(c.from)}] ${c.title}');
      }
    }
    b
      ..writeln('\n字幕（每行开头是时间）：')
      ..write(subsForPrompt(lines, maxChars: maxChars));
    return b.toString();
  }
}

class Study {
  /// 提示词改了就加一，旧缓存自动作废。
  /// v1.7.3 只是让公式换个写法，旧笔记照样能看，所以没加（加了要重新花钱生成）
  static const ver = 1;

  /// 语音转文字用的模型（OpenAI 兼容的 /audio/transcriptions）；空 = 不转
  static String get asrModel => Store.I.str('aiAsrModel', '');

  /// 读材料：字幕优先；没有字幕且设了语音转文字模型时转一遍（结果存下来）
  static Future<StudySrc> load(
    VideoItem v, {
    int cid = 0,
    bool asr = false,
    bool extras = true,
    void Function(String)? onStatus,
    CancelToken? cancel,
  }) async {
    final api = BiliApi.I;
    if (cid == 0 && v.cids.isNotEmpty) cid = v.cids.first;
    if (cid == 0 || v.aid == 0) {
      // 从错题本、找回的记录等地方进来时可能缺 aid / cid
      final d = await api.videoDetail(
        bvid: v.bvid,
        aid: v.bvid.isEmpty ? v.aid : 0,
      );
      v = d.video;
      if (cid == 0) cid = d.pages.firstOrNull?.cid ?? 0;
    }
    if (cid == 0) throw ApiError(-1, '没拿到分P信息');
    var chapters = const <Chapter>[];
    var dur = 0.0;
    final id = '${v.bvid}_$cid';
    // 读过的字幕存着（笔记本一次读几十个视频，不用每次都重新拉）
    final sub = await AiCache.get('sub', id);
    if (!extras && sub != null) {
      final l = linesFromJson(sub);
      final via = await AiCache.get('subvia', id) ?? 'sub';
      if (l.isNotEmpty) return StudySrc(v, cid, l, via: via);
    }
    if (extras) {
      try {
        final m = await api.videoMeta(bvid: v.bvid);
        dur = (m.partSec[cid] ?? m.durationSec).toDouble();
      } catch (e) {
        DlGuard.warn('学习 读视频信息', e);
      }
      try {
        chapters = await api.viewPoints(v.bvid, cid, duration: dur);
      } catch (e) {
        DlGuard.warn('学习 读章节', e);
      }
    }
    onStatus?.call('在读字幕…');
    try {
      final t = pickSubTrack(await api.subtitles(v.bvid, cid));
      if (t != null) {
        final lines = await api.subtitleBody(t.url);
        if (lines.isNotEmpty) {
          await AiCache.put('sub', id, linesToJson(lines));
          await AiCache.put('subvia', id, t.ai ? 'ai-sub' : 'sub');
          return StudySrc(
            v,
            cid,
            lines,
            via: t.ai ? 'ai-sub' : 'sub',
            upChapters: chapters,
            duration: dur,
          );
        }
      }
    } catch (e) {
      // 被风控了要直接停，别当成「没字幕」一个个接着试
      if (e is ApiError && e.isRiskControl) rethrow;
      DlGuard.warn('学习 读字幕', e);
      // 网络不好时用以前读过的
      if (sub != null) {
        final l = linesFromJson(sub);
        if (l.isNotEmpty) {
          return StudySrc(
            v,
            cid,
            l,
            via: await AiCache.get('subvia', id) ?? 'sub',
            upChapters: chapters,
            duration: dur,
          );
        }
      }
    }
    final saved = await AiCache.get('asr', id);
    if (saved != null) {
      final l = linesFromJson(saved);
      if (l.isNotEmpty) {
        return StudySrc(
          v,
          cid,
          l,
          via: 'asr',
          upChapters: chapters,
          duration: dur,
        );
      }
    }
    if (asr && asrModel.isNotEmpty) {
      final l = await Asr.transcribe(
        v.bvid,
        cid,
        onStatus: onStatus,
        cancel: cancel,
      );
      if (l.isNotEmpty) {
        await AiCache.put('asr', id, linesToJson(l));
        return StudySrc(
          v,
          cid,
          l,
          via: 'asr',
          upChapters: chapters,
          duration: dur,
        );
      }
    }
    return StudySrc(v, cid, const [], upChapters: chapters, duration: dur);
  }

  static String linesToJson(List<SubLine> l) => jsonEncode([
    for (final x in l) [x.from, x.to, x.text],
  ]);

  static List<SubLine> linesFromJson(String s) {
    try {
      final j = jsonDecode(s);
      if (j is! List) return const [];
      return [
        for (final e in j)
          if (e is List && e.length >= 3)
            (
              from: (e[0] as num).toDouble(),
              to: (e[1] as num).toDouble(),
              text: '${e[2]}',
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  // ------------------------- 让 AI 写 -------------------------

  /// 各种学习材料的提示词
  static const prompts = <String, String>{
    'chapters':
        '你是学习助手。把视频按内容分成 4～12 个章节。每行一个，格式严格是「[mm:ss] 章节名｜一句话说这段讲了什么」，'
        '时间取自字幕里这一段开始的时间，按时间先后。UP 分过章节的就按 UP 的来补一句话。只输出这些行。',
    'notes':
        '你是认真的学习笔记助手，读者是要考试的高中生。根据视频写一份 Markdown 学习笔记：\n'
        '# 标题\n## 一句话总结\n## 知识点（每条后面用 [mm:ss] 标出在视频哪里讲的）\n'
        '## 公式 / 定义 / 关键词（没有就写「无」）\n## 例题或例子（视频里讲到的）\n## 易错点\n## 自测问题（3～5 个，不给答案）\n'
        '只写视频里讲到的内容，不要编。用简体中文。$texRule。',
    'mindmap':
        '你是思维导图助手。把视频内容整理成思维导图，用 Markdown 层级列表输出：第一行「# 中心主题」，'
        '下面用「- 」和每层两个空格缩进，最多 4 层，每个节点不超过 20 个字，重要节点末尾加 [mm:ss]。只输出导图。',
    'quiz':
        '你是出题老师。根据视频内容出 6 道单选题，考理解而不是死记，难度由易到难。'
        '只输出 JSON 数组，不要别的文字。每题：{"q":"题目","options":["A 选项","B 选项","C 选项","D 选项"],'
        '"answer":正确选项的序号(0-3),"explain":"为什么（一两句）","at":"mm:ss（视频里讲这个的时间）"}。'
        '选项不要带 A. B. 这样的前缀。解析里别写「选 A」这种字母，直接说选项的内容；选项里不要写「以上都对」。$texRuleJson。',
    // v1.5：网课笔记里的「课后小结」
    'lesson': Lessons.prompt,
    // v1.5：只下载其中一段时让 AI 挑片段
    'clips':
        '你是剪辑助手，读者是用 B站 视频学习和听歌的高中生。从视频里挑出 3～6 段最值得单独存下来的片段'
        '（讲清一个知识点、一道完整的例题、一段完整的歌或表演等），每段 20 秒到 5 分钟，不要互相重叠。'
        '每行一个，格式严格是「[mm:ss-mm:ss] 片段名｜为什么值得留（一句话）」，时间取自字幕，按先后排。只输出这些行。',
    'article':
        '你是编辑。把视频内容改写成一篇结构清楚、好读的文章（Markdown，有标题和小标题），'
        '保留关键信息和例子，去掉口头禅和重复。用简体中文。$texRule。',
  };

  static AiConfig _cfgFor(String kind) =>
      kind == 'chapters' ? AiConfig.current.light : AiConfig.current;

  /// 先看缓存；没有就让 AI 写，写完存下。[onText] 边写边回调目前的全文
  static Future<String> make(
    String kind,
    StudySrc src, {
    bool fresh = false,
    void Function(String soFar)? onText,
    CancelToken? cancel,
  }) async {
    final c = _cfgFor(kind);
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    if (!src.ok) throw StateError('这个视频没有字幕，没法读。可以在 AI 设置里填「语音转文字模型」再试');
    final model = c.label;
    if (!fresh) {
      final hit = await AiCache.get(kind, src.id, model: model, ver: ver);
      if (hit != null) {
        onText?.call(hit);
        return hit;
      }
    }
    final sys = prompts[kind]!;
    // v1.5：读过板书 / PPT 的话一起带上（老师写了没念出来的公式）
    final board = await AiCache.get('boardtxt', src.id) ?? '';
    final msgs = [AiMsg('user', '${src.prompt()}$board')];
    final cli = AiClient(c);
    String text;
    if (onText == null || !Store.I.flag('aiStream', true)) {
      final r = await cli.chatFull(
        sys,
        msgs,
        const [],
        cancel: cancel,
        think: false,
      );
      text = r.text;
    } else {
      final buf = StringBuffer();
      final r = await cli.chatStream(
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
      text = r.text.isNotEmpty ? r.text : buf.toString();
    }
    text = text.trim();
    if (kind == 'quiz' && parseQuiz(text).isEmpty) {
      throw StateError('AI 出的题格式不对，再试一次');
    }
    if (text.isNotEmpty) {
      await AiCache.put(kind, src.id, text, model: model, ver: ver);
    }
    return text;
  }

  /// 只读缓存（打开页面时用，不花钱）
  static Future<String?> cached(String kind, StudySrc src) =>
      AiCache.get(kind, src.id, model: _cfgFor(kind).label, ver: ver);

  // ------------------------- 问答 -------------------------

  static const _askSys =
      '你是这个视频的学习助教。只根据下面的视频字幕回答用户的问题，用简体中文，简洁清楚。'
      '每个说法后面用 [mm:ss] 标出视频里对应的时间，方便跳过去看。'
      '视频里没讲的就直接说「视频里没讲到」，可以再补一句常识但要说明是补充。';

  /// 对着视频提问。[history] 是之前的问答（问、答交替）
  static Future<String> ask(
    StudySrc src,
    String q,
    List<(String, String)> history, {
    required void Function(String soFar) onText,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    if (!src.ok) throw StateError('这个视频没有字幕，没法回答');
    final msgs = <AiMsg>[
      AiMsg('user', src.prompt()),
      AiMsg('assistant', '我读完字幕了，问吧。'),
      for (final (a, b)
          in history.length > 6
              ? history.sublist(history.length - 6)
              : history) ...[AiMsg('user', a), AiMsg('assistant', b)],
      AiMsg('user', q),
    ];
    final buf = StringBuffer();
    final r = await AiClient(c).chatStream(
      _askSys,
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

  /// 换个视频接着问：问答记录存下来
  static Future<List<(String, String)>> qaHistory(StudySrc src) async {
    final s = await AiCache.get('qa', src.id);
    if (s == null) return [];
    try {
      final j = jsonDecode(s) as List;
      return [for (final e in j) ('${e[0]}', '${e[1]}')];
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveQa(StudySrc src, List<(String, String)> h) =>
      AiCache.put(
        'qa',
        src.id,
        jsonEncode([
          for (final (a, b) in h) [a, b],
        ]),
      );

  // ------------------------- 评论区 + 弹幕 -------------------------

  static const _talkSys =
      '你在帮一个学生快速了解评论区和弹幕。根据下面的热门评论和弹幕，用简体中文写：\n'
      '## 大家在说什么（3～5 条）\n## 有用的补充或纠错（评论里有人指出视频的错误、补充资料就写出来；没有就写「没看到」）\n'
      '## 有争议的地方（没有就写「没看到」）\n'
      '不要编，不要逐条复述，不要写评论者的名字。';

  static Future<String> talk(
    StudySrc src, {
    bool fresh = false,
    void Function(String)? onStatus,
    void Function(String soFar)? onText,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current.light;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    if (!fresh) {
      final hit = await AiCache.get('talk', src.id, model: c.label, ver: ver);
      if (hit != null) return hit;
    }
    onStatus?.call('在读热门评论…');
    var cmts = const <Cmt>[];
    try {
      cmts = (await Comments.fetch(src.v.aid, maxTop: 60, subPages: 0)).$1;
    } catch (e) {
      DlGuard.warn('学习 读评论', e);
    }
    onStatus?.call('在读弹幕…');
    var dms = const <Dm>[];
    try {
      dms = await BiliApi.I.danmaku(
        src.v.aid,
        src.cid,
        durationSec: src.duration.round(),
      );
    } catch (e) {
      DlGuard.warn('学习 读弹幕', e);
    }
    if (cmts.isEmpty && dms.isEmpty) throw StateError('评论和弹幕都没读到');
    final b = StringBuffer('视频：${src.v.title}\n\n热门评论：\n');
    for (final c in cmts.take(60)) {
      final t = c.text.replaceAll('\n', ' ');
      b.writeln(
        '- （${c.like} 赞）${t.length > 200 ? '${t.substring(0, 200)}…' : t}',
      );
    }
    final peaks = dmPeaks(dms, duration: src.duration);
    if (peaks.isNotEmpty) {
      b.writeln('\n弹幕最多的时刻：');
      for (final p in peaks) {
        b.writeln('[${mmss(p.at)}] ${p.count} 条：${p.samples.join(' / ')}');
      }
    }
    final buf = StringBuffer();
    onStatus?.call('AI 在读…');
    final r = await AiClient(c).chatStream(
      _talkSys,
      [AiMsg('user', b.toString())],
      const [],
      cancel: cancel,
      think: false,
      onText: (d) {
        buf.write(d);
        onText?.call(buf.toString());
      },
    );
    final text = (r.text.isNotEmpty ? r.text : buf.toString()).trim();
    if (text.isNotEmpty) {
      await AiCache.put('talk', src.id, text, model: c.label, ver: ver);
    }
    return text;
  }
}

// ----------------------------- 解析 -----------------------------

class StudyChapter {
  final int at;
  final String title;
  final String gist;
  const StudyChapter(this.at, this.title, this.gist);
}

/// 「[03:21] 名字｜一句话」→ 章节；按时间排好、去重
List<StudyChapter> parseChapters(String text) {
  final re = RegExp(
    r'^\s*[-*•]?\s*\[?(\d{1,2}:\d{2}(?::\d{2})?)\]?\s*[：:\-–]?\s*([^｜|]+?)\s*(?:[｜|]\s*(.*))?$',
  );
  final out = <StudyChapter>[];
  for (final raw in text.split('\n')) {
    final m = re.firstMatch(raw.trim());
    if (m == null) continue;
    final at = secOf(m[1]!);
    if (at == null) continue;
    if (out.any((c) => c.at == at)) continue;
    out.add(StudyChapter(at, m[2]!.trim(), (m[3] ?? '').trim()));
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

/// 思维导图节点
class MindNode {
  final String text;
  final List<MindNode> kids = [];
  MindNode(this.text);

  /// 节点文字里的时间点（秒）
  int? get at {
    final m = timeRe.firstMatch(text);
    return m == null ? null : secOf(m[1]!);
  }

  String get label => text.replaceAll(timeRe, '').trim();

  int get count => 1 + kids.fold(0, (a, k) => a + k.count);
}

/// Markdown 层级列表 → 树。第一行 # 是中心；没有 # 就用第一个顶层节点
MindNode parseMindmap(String text) {
  MindNode? root;
  final stack = <(int, MindNode)>[];
  for (final raw in text.split('\n')) {
    if (raw.trim().isEmpty || raw.trim().startsWith('```')) continue;
    final h = RegExp(r'^(#{1,6})\s+(.*)$').firstMatch(raw.trim());
    if (h != null) {
      final level = h[1]!.length;
      final n = MindNode(h[2]!.trim());
      if (root == null || level == 1) {
        root ??= n;
        if (level == 1) {
          stack
            ..clear()
            ..add((-1, root));
          continue;
        }
      }
      // ## 标题当成一层
      final depth = (level - 2) * 2;
      while (stack.length > 1 && stack.last.$1 >= depth) {
        stack.removeLast();
      }
      stack.last.$2.kids.add(n);
      stack.add((depth, n));
      continue;
    }
    final li = RegExp(r'^(\s*)[-*•+]\s+(.*)$').firstMatch(raw);
    if (li == null) continue;
    final indent = li[1]!.replaceAll('\t', '  ').length;
    final n = MindNode(li[2]!.trim());
    if (root == null) {
      root = MindNode('导图');
      stack.add((-1, root));
    }
    if (stack.isEmpty) stack.add((-1, root));
    // 标题下面的列表比标题深
    final depth = indent + 100;
    while (stack.length > 1 && stack.last.$1 >= depth) {
      stack.removeLast();
    }
    stack.last.$2.kids.add(n);
    stack.add((depth, n));
  }
  return root ?? MindNode('导图');
}

/// 导图 → Markdown（存文件、复制用，XMind / 幕布 等都能导入）
String mindToMarkdown(MindNode r) {
  final b = StringBuffer('# ${r.text}\n');
  void walk(MindNode n, int d) {
    for (final k in n.kids) {
      b.writeln('${'  ' * d}- ${k.text}');
      walk(k, d + 1);
    }
  }

  walk(r, 0);
  return b.toString();
}

class QuizQ {
  final String q;
  final List<String> options;
  final int answer;
  final String explain;
  final int? at;
  const QuizQ(this.q, this.options, this.answer, this.explain, this.at);

  /// v1.7.3：没有选项的大题（拍题存进来的），[explain] 里是思路
  const QuizQ.open(this.q, this.explain)
    : options = const [],
      answer = -1,
      at = null;

  bool get isOpen => options.isEmpty;

  /// 正确答案的文字；大题没有标准选项，返回空
  String get answerText =>
      answer >= 0 && answer < options.length ? options[answer] : '';

  /// 读错题本里存的题：选择题和大题都认（AI 出的题只认选择题，走 [fromJson]）
  static QuizQ? fromSaved(Object? e) {
    if (e is Map && e['options'] is List && (e['options'] as List).isEmpty) {
      final q = '${e['q'] ?? ''}'.trim();
      return q.isEmpty ? null : QuizQ.open(q, '${e['explain'] ?? ''}'.trim());
    }
    return fromJson(e);
  }

  Map<String, dynamic> toJson() => {
    'q': q,
    'options': options,
    'answer': answer,
    'explain': explain,
    'at': at,
  };

  static QuizQ? fromJson(Object? e) {
    try {
      return _fromJson(e);
    } catch (_) {
      return null; // 这一题格式怪就只丢这一题
    }
  }

  static QuizQ? _fromJson(Object? e) {
    if (e is! Map) return null;
    final q = '${e['q'] ?? e['question'] ?? ''}'.trim();
    final raw = e['options'];
    // AI 偶尔把选项写成 {"A": "…", "B": "…"}
    final list = raw is List
        ? raw
        : raw is Map
        ? raw.values.toList()
        : const [];
    final opts = [
      for (final o in list)
        '$o'.replaceFirst(RegExp(r'^[A-Da-d][.、．)）:：]\s*'), '').trim(),
    ];
    var ans = e['answer'];
    int a;
    if (ans is num) {
      a = ans.toInt();
    } else {
      final s = '$ans'.trim().toUpperCase();
      a = s.length == 1 && 'ABCD'.contains(s)
          ? 'ABCD'.indexOf(s)
          : int.tryParse(s) ?? -1;
    }
    if (q.isEmpty || opts.length < 2 || a < 0 || a >= opts.length) return null;
    final atRaw = e['at'];
    final at = atRaw is num
        ? atRaw.toInt()
        : secOf('${atRaw ?? ''}'.replaceAll(RegExp(r'[\[\]]'), ''));
    return QuizQ(q, opts, a, '${e['explain'] ?? ''}'.trim(), at);
  }
}

/// AI 回的题目 JSON → 题。容忍 ```json 包裹、前后有废话
List<QuizQ> parseQuiz(String text) {
  var t = text.trim();
  final s = t.indexOf('['), e = t.lastIndexOf(']');
  if (s < 0 || e <= s) return const [];
  t = fixTexJson(t.substring(s, e + 1));
  try {
    final j = jsonDecode(t);
    if (j is! List) return const [];
    return [for (final x in j) ?QuizQ.fromJson(x)];
  } catch (_) {
    return const [];
  }
}

/// 弹幕最密的时刻（像 B站 的高能进度条）：按 [bucket] 秒分桶，取最多的 [top] 个，每个带几条样本
List<({int at, int count, List<String> samples})> dmPeaks(
  List<Dm> dms, {
  double duration = 0,
  int bucket = 0,
  int top = 5,
}) {
  if (dms.isEmpty) return const [];
  final len = duration > 0 ? duration : dms.map((d) => d.t).reduce(max);
  final b = bucket > 0 ? bucket : max(10, (len / 60).round());
  final groups = <int, List<Dm>>{};
  for (final d in dms) {
    if (d.pool != 0 || d.text.trim().isEmpty) continue;
    groups.putIfAbsent(d.t ~/ b, () => []).add(d);
  }
  if (groups.isEmpty) return const [];
  final avg = groups.values.fold(0, (a, l) => a + l.length) / groups.length;
  final sorted = groups.entries.toList()
    ..sort((a, b) => b.value.length.compareTo(a.value.length));
  final out = <({int at, int count, List<String> samples})>[];
  for (final e in sorted) {
    if (out.length >= top) break;
    if (e.value.length < avg * 1.5 && out.isNotEmpty) break;
    // 相邻的高峰算一个
    if (out.any((o) => (o.at - e.key * b).abs() <= b)) continue;
    final freq = <String, int>{};
    for (final d in e.value) {
      final t = d.text.trim();
      if (t.length > 30) continue;
      freq[t] = (freq[t] ?? 0) + 1;
    }
    final samples =
        (freq.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
            .take(4)
            .map((x) => x.key)
            .toList();
    out.add((at: e.key * b, count: e.value.length, samples: samples));
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

// ----------------------------- 错题本 -----------------------------

class WrongQ {
  final String bvid;
  final int cid;
  final String title;
  final QuizQ q;
  final int ts;

  /// 又做错 / 做对了几次
  int wrong;
  int right;

  /// v1.7：哪天该复习（那天 0 点的毫秒）；0 = 老数据，按「进本子的第二天」算
  int due;

  /// v1.7.3：上次作答的时间（毫秒）；0 = 老数据
  int last;

  /// v1.7.3：记得多牢（天）、多难，给 [Spaced] 用；0 = 老数据
  double stab;
  double diff;

  /// v1.7.3：学会了、收进「已学会」的时间（毫秒）；0 = 还在练
  int done;

  /// v1.7.3：错因（不会 / 算错 / 看错题……），没标是空
  String why;

  /// v1.7.3：题目照片（只在这台手机上，换手机后可能不在了）
  String img;
  WrongQ(
    this.bvid,
    this.cid,
    this.title,
    this.q,
    this.ts, {
    this.wrong = 1,
    this.right = 0,
    this.due = 0,
    this.last = 0,
    this.stab = 0,
    this.diff = 0,
    this.done = 0,
    this.why = '',
    this.img = '',
  });

  String get key => '$bvid|${q.q}';

  bool get archived => done > 0;

  /// 老版本固定隔 1、2、4 天，用来推算老数据上次是哪天答的
  static const _oldGaps = [1, 2, 4];
  int get _oldGap => _oldGaps[right.clamp(0, _oldGaps.length - 1)];

  /// 上次作答是哪天
  DateTime get lastDay {
    if (last > 0) {
      final t = DateTime.fromMillisecondsSinceEpoch(last);
      return DateTime(t.year, t.month, t.day);
    }
    final d = dueDay;
    return DateTime(d.year, d.month, d.day - _oldGap);
  }

  /// 又答了一次。同一天里重复答对不算进度（刚看过答案，不代表记住了），答错随时算
  void grade(bool ok, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final same = !lastDay.isBefore(today);
    if (ok && (same || archived)) return;
    if (!ok) wrong++;
    if (!ok && same && right == 0 && !archived) {
      // 今天已经错过一次了，明天再来就行，不重复扣
      last = now.millisecondsSinceEpoch;
      due = DateTime(
        today.year,
        today.month,
        today.day + 1,
      ).millisecondsSinceEpoch;
      return;
    }
    final r = Spaced.next(
      stab: stab > 0 ? stab : _oldGap.toDouble(),
      diff: diff,
      last: lastDay,
      now: today,
      ok: ok,
    );
    right = ok ? right + 1 : 0;
    stab = r.stab;
    diff = r.diff;
    last = now.millisecondsSinceEpoch;
    due = DateTime(
      today.year,
      today.month,
      today.day + r.days,
    ).millisecondsSinceEpoch;
    done = ok && right >= WrongBook.masterAfter
        ? now.millisecondsSinceEpoch
        : 0;
  }

  /// 该复习的那天
  DateTime get dueDay {
    if (due > 0) return DateTime.fromMillisecondsSinceEpoch(due);
    final t = DateTime.fromMillisecondsSinceEpoch(ts);
    return DateTime(t.year, t.month, t.day + 1);
  }

  /// 今天（或之前拖下的）该复习了吗
  bool isDue(DateTime now) =>
      !dueDay.isAfter(DateTime(now.year, now.month, now.day));

  Map<String, dynamic> toJson() => {
    'bvid': bvid,
    'cid': cid,
    'title': title,
    'q': q.toJson(),
    'ts': ts,
    'wrong': wrong,
    'right': right,
    if (due > 0) 'due': due,
    if (last > 0) 'last': last,
    if (stab > 0) 'st': stab,
    if (diff > 0) 'df': diff,
    if (done > 0) 'done': done,
    if (why.isNotEmpty) 'why': why,
    if (img.isNotEmpty) 'img': img,
  };

  static WrongQ? fromJson(Object? j) {
    if (j is! Map) return null;
    final q = QuizQ.fromSaved(j['q']);
    if (q == null) return null;
    int n(Object? x) => x is num ? x.toInt() : 0;
    double f(Object? x) => x is num ? x.toDouble() : 0;
    return WrongQ(
      '${j['bvid'] ?? ''}',
      n(j['cid']),
      '${j['title'] ?? ''}',
      q,
      n(j['ts']),
      wrong: n(j['wrong']),
      right: n(j['right']),
      due: n(j['due']),
      last: n(j['last']),
      stab: f(j['st']),
      diff: f(j['df']),
      done: n(j['done']),
      why: '${j['why'] ?? ''}',
      img: '${j['img'] ?? ''}',
    );
  }
}

/// 错题本：测验做错的题自动进来，第二天推给你复习，做对了隔得越来越久（[Spaced]）。
/// v1.7.3：在不同的日子连对 3 次算学会，收进「已学会」（能找回来），不再直接删掉
class WrongBook {
  static const _key = 'studyWrong';

  /// 要在几个不同的日子连着做对
  static const masterAfter = 3;

  /// 错因，拍题存进来时选，错题本里也能改
  static const whys = ['不会', '算错', '看错题', '公式记错', '没做完'];

  /// 今天该复习的错题（拖下的也算），最早该复习的在前
  static List<WrongQ> due({DateTime? now}) {
    final t = now ?? DateTime.now();
    return [
      for (final w in all())
        if (w.isDue(t)) w,
    ]..sort((a, b) => a.dueDay.compareTo(b.dueDay));
  }

  static List<WrongQ> _raw() {
    try {
      final j = jsonDecode(Store.I.str(_key, '[]'));
      return [for (final e in j as List) ?WrongQ.fromJson(e)];
    } catch (_) {
      return [];
    }
  }

  /// 还在练的错题
  static List<WrongQ> all() => [
    for (final w in _raw())
      if (!w.archived) w,
  ];

  /// 已经学会的，刚学会的在前
  static List<WrongQ> archived() => [
    for (final w in _raw())
      if (w.archived) w,
  ]..sort((a, b) => b.done.compareTo(a.done));

  /// 在练的最多留 500 道，学会的也最多 500 道
  static String encode(List<WrongQ> l) {
    var on = 0, off = 0;
    return jsonEncode([
      for (final w in l)
        if (w.archived ? off++ < 500 : on++ < 500) w.toJson(),
    ]);
  }

  static Future<void> _save(List<WrongQ> l) => Store.I.setStr(_key, encode(l));

  static Future<void> _edit(String key, void Function(WrongQ w) f) async {
    final l = _raw();
    for (final w in l) {
      if (w.key == key) f(w);
    }
    await _save(l);
  }

  /// 自己点「学会了」：收进已学会
  static Future<void> archive(String key, {DateTime? now}) => _edit(
    key,
    (w) => w.done = (now ?? DateTime.now()).millisecondsSinceEpoch,
  );

  /// 从「已学会」找回来接着练：明天就复习
  static Future<void> restore(String key, {DateTime? now}) {
    final t = now ?? DateTime.now();
    return _edit(key, (w) {
      w
        ..done = 0
        ..right = 0
        ..last = t.millisecondsSinceEpoch
        ..due = DateTime(t.year, t.month, t.day + 1).millisecondsSinceEpoch;
    });
  }

  /// 标错因；再点同一个就是取消
  static Future<void> setWhy(String key, String why) =>
      _edit(key, (w) => w.why = w.why == why ? '' : why);

  /// 把一道题直接放进错题本（拍题用）。本子里已经有就算又错一次。返回是不是新加的
  static Future<bool> add(
    QuizQ q, {
    String bvid = '',
    int cid = 0,
    String title = '',
    String why = '',
    String img = '',
    DateTime? now,
  }) async {
    final key = '$bvid|${q.q}';
    final had = _raw().any((w) => w.key == key);
    await answered(bvid, cid, title, q, false, now: now);
    await _edit(key, (w) {
      if (why.isNotEmpty) w.why = why;
      if (img.isNotEmpty) w.img = img;
    });
    return !had;
  }

  /// 做了一道题：错了进本子（已经在就再记一次，学会的也会回来），对了按间隔往后排
  static Future<void> answered(
    String bvid,
    int cid,
    String title,
    QuizQ q,
    bool right, {
    DateTime? now,
  }) async {
    final t = now ?? DateTime.now();
    final l = _raw();
    final key = '$bvid|${q.q}';
    final i = l.indexWhere((w) => w.key == key);
    if (i >= 0) {
      l[i].grade(right, t);
    } else if (!right) {
      final r = Spaced.next(now: t, ok: false);
      l.insert(
        0,
        WrongQ(
          bvid,
          cid,
          title,
          q,
          t.millisecondsSinceEpoch,
          due: DateTime(
            t.year,
            t.month,
            t.day + r.days,
          ).millisecondsSinceEpoch,
          last: t.millisecondsSinceEpoch,
          stab: r.stab,
          diff: r.diff,
        ),
      );
    } else {
      return; // 没错过的题做对，不用记
    }
    await _save(l);
  }

  /// 彻底删掉（找不回来）
  static Future<void> remove(String key) async {
    final l = _raw()..removeWhere((w) => w.key == key);
    await _save(l);
  }
}

// ----------------------------- 存成文件 -----------------------------

class StudyFiles {
  /// 存成 Markdown，放在下载目录旁边的「学习笔记」里（和 AI 总结一样），返回给人看的位置；失败返回 null
  static Future<String?> saveMd(String name, String text) async {
    var d = await Batch.destDir(JobKind.subtitle);
    d = d.endsWith('/字幕') ? '${d.substring(0, d.length - 2)}学习笔记' : '$d/学习笔记';
    if (!await Batch.ensureWritable(d, ext: 'md')) return null;
    final f = File('$d/${Batch.safeName(name)}.md');
    await f.writeAsString(text);
    await Native.scan([f.path]);
    return Batch.prettyDir(f.path);
  }
}

// ----------------------------- 语音转文字 -----------------------------

/// 没有字幕的视频：下音轨，用你 AI 服务的语音转文字（OpenAI 兼容 /audio/transcriptions，如 whisper-1）
class Asr {
  /// 单个文件上限（OpenAI 是 25 MB），超了就按 [chunkSec] 切开
  static const maxBytes = 24 * 1024 * 1024;
  static const chunkSec = 600;

  static String url(AiConfig c) {
    var b = c.base.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    if (c.provider == AiProvider.azure) {
      return '$b/openai/deployments/${Study.asrModel}/audio/transcriptions?api-version=${c.apiVersion.trim()}';
    }
    if (b.endsWith('/chat/completions')) b = b.substring(0, b.length - 17);
    return Uri.parse(b).path.isEmpty
        ? '$b/v1/audio/transcriptions'
        : '$b/audio/transcriptions';
  }

  /// verbose_json 的 segments → 字幕行；只有 text 时整段当一行。[offset] 秒加到每行上（切块用）
  static List<SubLine> parse(Object? d, {double offset = 0}) {
    if (d is String) {
      final raw = d;
      try {
        d = jsonDecode(raw);
      } catch (_) {
        final t = raw.trim();
        return t.isEmpty ? const [] : [(from: offset, to: offset, text: t)];
      }
    }
    if (d is! Map) return const [];
    final segs = d['segments'];
    if (segs is List && segs.isNotEmpty) {
      return [
        for (final s in segs.whereType<Map>())
          if ('${s['text'] ?? ''}'.trim().isNotEmpty)
            (
              from: offset + ((s['start'] as num?)?.toDouble() ?? 0),
              to: offset + ((s['end'] as num?)?.toDouble() ?? 0),
              text: '${s['text']}'.trim(),
            ),
      ];
    }
    final t = '${d['text'] ?? ''}'.trim();
    return t.isEmpty ? const [] : [(from: offset, to: offset, text: t)];
  }

  static Future<List<SubLine>> transcribe(
    String bvid,
    int cid, {
    void Function(String)? onStatus,
    CancelToken? cancel,
  }) async {
    final c = AiConfig.current;
    if (c.provider == AiProvider.anthropic) {
      throw StateError('Anthropic 接口没有语音转文字，换一个 OpenAI 兼容的服务填「语音转文字模型」');
    }
    final urls = await BiliApi.I.audioUrls(bvid, cid);
    if (urls.isEmpty) throw StateError('拿不到这个视频的音轨');
    final tmp = await Directory(
      '${(await getTemporaryDirectory()).path}/asr_${DateTime.now().microsecondsSinceEpoch}',
    ).create(recursive: true);
    try {
      onStatus?.call('在下载音轨…');
      final src = '${tmp.path}/a.m4a';
      await Dio().download(
        urls.first,
        src,
        cancelToken: cancel,
        options: Options(headers: BiliApi.playHeaders(bvid)),
      );
      var parts = [src];
      if (await File(src).length() > maxBytes) {
        onStatus?.call('音轨太大，在切成几段…');
        final t = await Ff.start([
          '-y',
          '-i',
          src,
          '-vn',
          '-c',
          'copy',
          '-f',
          'segment',
          '-segment_time',
          '$chunkSec',
          '-reset_timestamps',
          '1',
          '${tmp.path}/p%03d.m4a',
        ]);
        final r = await t.done;
        if (!r.ok) throw StateError('切音轨失败：${r.tail}');
        parts =
            (await tmp
                  .list()
                  .map((e) => e.path)
                  .where((p) => p.contains('/p'))
                  .toList())
              ..sort();
      }
      final out = <SubLine>[];
      for (var i = 0; i < parts.length; i++) {
        onStatus?.call(
          parts.length > 1 ? '在转文字… ${i + 1}/${parts.length}' : '在转文字…',
        );
        final form = FormData.fromMap({
          'file': await MultipartFile.fromFile(parts[i], filename: 'audio.m4a'),
          'model': Study.asrModel,
          'response_format': 'verbose_json',
        });
        final r =
            await Dio(
              BaseOptions(receiveTimeout: const Duration(minutes: 5)),
            ).post(
              url(c),
              data: form,
              cancelToken: cancel,
              options: Options(
                headers: {
                  if (c.provider == AiProvider.azure)
                    'api-key': c.key
                  else
                    'Authorization': 'Bearer ${c.key}',
                },
              ),
            );
        out.addAll(parse(r.data, offset: i * chunkSec.toDouble()));
      }
      return out;
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      final code = e.response?.statusCode ?? -1;
      throw StateError(
        code == 404 || code == 400
            ? '你的 AI 服务好像不支持语音转文字（$code），换个支持 whisper 的服务或模型名'
            : '语音转文字失败（$code）：${e.message}',
      );
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }
}
