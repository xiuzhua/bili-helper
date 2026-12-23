// v1.7：跟着网课学。看网课时每过一段（默认 5 分钟，有章节就按章节）停一下，AI 按这段字幕出 1～2 道小题，
// 做错的进错题本，第二天推给你复习（错题本的复习日程在 ai_study.dart 的 WrongBook）。
// 题目按湖北新高考的科目来出：先从视频标题猜是哪一科。
// 思路参考：Edpuzzle / H5P Interactive Video（视频里插题、答完再接着放）、
// Leitner 卡片盒和 open-spaced-repetition 的「错了第二天再来」。代码是自己写的。
import 'dart:math';

import 'package:dio/dio.dart';

import 'ai.dart';
import 'ai_cache.dart';
import 'ai_study.dart';
import 'api.dart';
import 'store.dart';
import 'study_focus.dart';
import 'tex.dart';

// ----------------------------- 猜科目 -----------------------------

/// 高考科目（湖北：语数英 + 物理 / 历史 二选一 + 化生政地 四选二）
const gaokaoSubjects = ['语文', '数学', '英语', '物理', '化学', '生物', '历史', '地理', '政治'];

/// 满分：语数英 150，其他 100
int fullMark(String subject) =>
    const {'语文', '数学', '英语'}.contains(subject) ? 150 : 100;

const _kw = <String, List<String>>{
  '物理': [
    '物理',
    '力学',
    '电磁',
    '电场',
    '磁场',
    '牛顿',
    '动量',
    '动能',
    '机械能',
    '圆周运动',
    '万有引力',
    '电路',
    '欧姆',
    '楞次',
    '感应电流',
    '交变电流',
    '光电效应',
    '原子核',
    '热学',
    '振动',
    '受力',
    '加速度',
    '匀变速',
    '平抛',
    '摩擦力',
    '电容',
    '洛伦兹',
    '安培力',
    '动生电动势',
    '弹簧',
    '斜面',
  ],
  '数学': [
    '数学',
    '函数',
    '导数',
    '数列',
    '三角函数',
    '向量',
    '立体几何',
    '解析几何',
    '圆锥曲线',
    '椭圆',
    '双曲线',
    '抛物线',
    '概率',
    '统计',
    '不等式',
    '复数',
    '集合',
    '排列组合',
    '二项式',
    '零点',
  ],
  '英语': [
    '英语',
    'english',
    '语法',
    '完形',
    '七选五',
    '时态',
    '从句',
    '非谓语',
    '读后续写',
    '听力',
    '高考词汇',
    '单词',
    '短语',
  ],
  '语文': ['语文', '古诗', '文言文', '诗歌鉴赏', '病句', '名著', '默写', '作文', '现代文阅读', '论述类'],
  '化学': ['化学', '有机', '氧化还原', '电化学', '化学平衡', '离子方程式', '摩尔', '元素周期', '电解'],
  '生物': ['生物', '细胞', '遗传', '基因', '光合作用', '呼吸作用', '生态', '免疫', '减数分裂', '激素'],
  '历史': ['历史', '朝代', '近代史', '古代史', '世界史', '鸦片战争', '辛亥革命', '工业革命'],
  '地理': ['地理', '气候', '洋流', '地形', '等高线', '大气环流', '区位', '人口迁移', '地球运动'],
  '政治': ['政治', '思想政治', '哲学', '经济生活', '政治生活', '文化生活', '唯物', '辩证', '法律与生活'],
};

/// 从标题（再加简介之类的文字）猜科目；猜不出来返回空字符串
String guessSubject(String title, {String more = ''}) {
  final t = '$title $more'.toLowerCase();
  // 标题里直接写了科目名的最准
  for (final s in gaokaoSubjects) {
    if (title.contains(s)) {
      // 「英语作文」「英语阅读」不要算成语文
      if (s == '语文' && title.contains('英语')) continue;
      return s;
    }
  }
  var best = '';
  var hits = 0;
  for (final e in _kw.entries) {
    var n = 0;
    for (final k in e.value) {
      if (t.contains(k)) n++;
    }
    if (e.key == '语文' && (t.contains('英语') || t.contains('english'))) n = 0;
    if (n > hits) {
      hits = n;
      best = e.key;
    }
  }
  return best;
}

// ----------------------------- 停在哪里出题 -----------------------------

class Checkpoint {
  /// 这一段从几秒到几秒（到 [to] 时停下出题）
  final double from;
  final double to;
  const Checkpoint(this.from, this.to);

  String get id => '${from.round()}';

  @override
  String toString() => 'Checkpoint($from-$to)';
}

/// 把字幕切成一段段，每段结尾停一下出题。
/// 有章节（[chapterStarts]，秒）就按章节切，太短的章节并到下一段；没有就每 [every] 秒一段。
/// 一段字幕太少（[minChars] 字以下）不出题，并到下一段；最后剩不到 [tail] 秒的并到前一段（看完有课后小测）。
List<Checkpoint> checkpoints(
  List<SubLine> lines, {
  double every = 300,
  List<int> chapterStarts = const [],
  int minChars = 150,
  double tail = 60,
}) {
  if (lines.isEmpty) return const [];
  final end = lines.map((l) => l.to).reduce(max);
  final cuts = <double>[];
  final ch = [
    for (final s in chapterStarts)
      if (s > 0 && s < end) s.toDouble(),
  ]..sort();
  if (ch.length >= 2) {
    var last = 0.0;
    for (final c in ch) {
      if (c - last >= every * 0.5) {
        cuts.add(c);
        last = c;
      }
    }
  } else {
    for (var t = every; t < end; t += every) {
      cuts.add(t);
    }
  }
  cuts.add(end);
  final out = <Checkpoint>[];
  var from = 0.0;
  for (final c in cuts) {
    final chars = textBetween(lines, from, c).length;
    if (chars < minChars && c < end) continue; // 太少，并到下一段
    out.add(Checkpoint(from, c));
    from = c;
  }
  // 最后一段太短（或字幕太少）：并到前一段
  if (out.length >= 2) {
    final l = out.last;
    if (l.to - l.from < tail ||
        textBetween(lines, l.from, l.to).length < minChars) {
      final p = out[out.length - 2];
      out
        ..removeLast()
        ..removeLast()
        ..add(Checkpoint(p.from, l.to));
    }
  }
  // 整个视频都很短 / 字幕很少：不出题
  if (out.length == 1 && textBetween(lines, 0, end).length < minChars) {
    return const [];
  }
  return out;
}

/// [from, to) 之间的字幕连成一段
String textBetween(List<SubLine> lines, double from, double to) => [
  for (final l in lines)
    if (l.from >= from && l.from < to) l.text.trim(),
].where((x) => x.isNotEmpty).join(' ');

/// 刚刚从 [prev] 播到 [pos]，有没有正常播过哪个停点（拖进度条跳过去的不算）。返回停点的下标
int? crossed(
  List<Checkpoint> cps,
  double prev,
  double pos, {
  Set<String> done = const {},
  double maxJump = 5,
}) {
  if (pos <= prev || pos - prev > maxJump) return null;
  for (var i = 0; i < cps.length; i++) {
    final c = cps[i];
    if (done.contains(c.id)) continue;
    // 最后一段的结尾就是视频结尾，可能永远到不了，提前 2 秒算
    final at = i == cps.length - 1 ? c.to - 2 : c.to;
    if (prev < at && pos >= at) return i;
  }
  return null;
}

/// 快到停点了（提前 [ahead] 秒），先让 AI 出题，到了不用等
int? upcoming(
  List<Checkpoint> cps,
  double pos, {
  Set<String> started = const {},
  double ahead = 60,
}) {
  for (var i = 0; i < cps.length; i++) {
    final c = cps[i];
    if (started.contains(c.id)) continue;
    if (pos >= c.to - ahead && pos < c.to) return i;
  }
  return null;
}

// ----------------------------- 出题 -----------------------------

class LiveQuiz {
  LiveQuiz._();

  /// 每段出几道
  static const perStop = 2;

  /// 开关：'focus' 专注模式时才出（默认）/ 'always' 看网课都出 / 'off' 不出
  static String get mode => Store.I.str('liveQuizMode', 'focus');
  static Future<void> setMode(String m) => Store.I.setStr('liveQuizMode', m);

  static bool get on => switch (mode) {
    'always' => true,
    'off' => false,
    _ => StudyFocus.I.on,
  };

  /// 每段多长（分钟）
  static int get everyMin => Store.I.integer('liveQuizEvery', 5).clamp(2, 30);
  static Future<void> setEveryMin(int m) =>
      Store.I.setInteger('liveQuizEvery', m.clamp(2, 30));

  static String sys(String subject) {
    final sub = subject.isEmpty ? '' : '湖北新高考「$subject」';
    return '你是$sub老师，学生正在看一节网课，刚看完下面这一段。按这段字幕出 $perStop 道单选题，'
        '考这段刚讲的知识点能不能用：优先出高考常见的题型（概念辨析、简单计算、读图判断），'
        '不要考视频里没讲的，不要考「老师说了什么话」这种记忆题。难度适中，四个选项，干扰项要像常见的错误想法。'
        '只输出 JSON 数组，不要别的文字。每题：{"q":"题目","options":["选项","选项","选项","选项"],'
        '"answer":正确选项的序号(0-3),"explain":"为什么（一两句，指出常见错在哪）","at":"mm:ss（这段里讲它的时间）"}。'
        '选项不要带 A. B. 这样的前缀。解析里别写「选 A」这种字母，直接说选项的内容；选项里不要写「以上都对」。$texRuleJson。用简体中文。';
  }

  static String _mm(double s) {
    final x = s.round();
    return '${(x ~/ 60).toString().padLeft(2, '0')}:${(x % 60).toString().padLeft(2, '0')}';
  }

  /// 给 AI 看的这一段（带时间，方便它标 at）
  static String material(String title, List<SubLine> lines, Checkpoint c) {
    final b = StringBuffer('视频：$title\n这一段：${_mm(c.from)}～${_mm(c.to)}\n字幕：\n');
    var n = 0;
    for (final l in lines) {
      if (l.from < c.from || l.from >= c.to) continue;
      final line = '[${_mm(l.from)}] ${l.text.trim()}\n';
      if (n + line.length > 9000) break; // 一段 5 分钟一般两三千字，够了
      b.write(line);
      n += line.length;
    }
    return b.toString();
  }

  /// 出这一段的题（同一段出过就直接用上次的）
  static Future<List<QuizQ>> make({
    required String bvid,
    required int cid,
    required String title,
    required List<SubLine> lines,
    required Checkpoint c,
    String subject = '',
    CancelToken? cancel,
  }) async {
    final id = '${bvid}_${cid}_${c.id}';
    final hit = await AiCache.get('livequiz', id);
    if (hit != null) {
      final q = parseQuiz(hit);
      if (q.isNotEmpty) return q;
    }
    final cfg = AiConfig.current;
    if (!cfg.ready) throw StateError(AiConfig.notReadyWhy);
    final r = await AiClient(cfg).chatFull(
      sys(subject.isEmpty ? guessSubject(title) : subject),
      [AiMsg('user', material(title, lines, c))],
      const [],
      cancel: cancel,
      think: false,
    );
    final qs = parseQuiz(r.text);
    if (qs.isEmpty) throw StateError('AI 这次没出好题，跳过这一段');
    await AiCache.put('livequiz', id, r.text);
    return qs.take(perStop).toList();
  }

  // ---------------- 今天做了几题（首页、AI 报进度用） ----------------

  static (int, int) today({DateTime? now}) {
    final k = dayKey(now ?? DateTime.now());
    final raw = Store.I.str('liveQuizDay', '');
    final p = raw.split('|');
    if (p.length != 3 || p[0] != k) return (0, 0);
    return (int.tryParse(p[1]) ?? 0, int.tryParse(p[2]) ?? 0);
  }

  /// 记一道：对了 / 错了（错题本由调用的地方写）
  static Future<void> count(bool right, {DateTime? now}) async {
    final (r, n) = today(now: now);
    final k = dayKey(now ?? DateTime.now());
    await Store.I.setStr('liveQuizDay', '$k|${r + (right ? 1 : 0)}|${n + 1}');
  }
}
