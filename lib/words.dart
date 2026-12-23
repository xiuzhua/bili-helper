// v1.5：每日单词卡。每天 20 个新词（数量可改），翻卡自测、四选一小测，答错的进错词本；
// 记住的隔得越来越久再拿出来复习。词从自带词表来，也能让 AI 再出一批，或者从 B站 英文视频的字幕里挑生词。
// v1.7.3：间隔改用 FSRS 算（和错题共用 spaced.dart），老进度接着用。
// 思路参考：Lexora（多种测法、老错的词单独标出来）、TubeCards（和视频连在一起背）。
import 'dart:convert';
import 'dart:math';

import 'ai.dart';
import 'ai_study.dart';
import 'api.dart';
import 'gaokao.dart';
import 'spaced.dart';
import 'store.dart';
import 'study_focus.dart' show dayKey;
import 'word_list.dart';

class WordCard {
  final String w;
  final String m;

  /// 例句（从视频里挑的词才有）
  final String ex;

  /// builtin 自带 / ai AI 出的 / BVxxx 从哪个视频挑的
  final String src;
  const WordCard(this.w, this.m, {this.ex = '', this.src = 'builtin'});

  String get key => w.toLowerCase();

  Map<String, dynamic> toJson() => {
    'w': w,
    'm': m,
    if (ex.isNotEmpty) 'ex': ex,
    'src': src,
  };

  static WordCard? fromJson(Object? j) {
    if (j is! Map) return null;
    final w = '${j['w'] ?? j['word'] ?? ''}'.trim();
    final m = '${j['m'] ?? j['meaning'] ?? ''}'.trim();
    if (!_okWord(w) || m.isEmpty) return null;
    return WordCard(
      w,
      m,
      ex: '${j['ex'] ?? j['example'] ?? ''}'.trim(),
      src: '${j['src'] ?? 'ai'}',
    );
  }

  static bool _okWord(String w) =>
      w.isNotEmpty &&
      w.length <= 40 &&
      RegExp(r"^[A-Za-z][A-Za-z '\-]*$").hasMatch(w);
}

/// 一个词背到哪了
class WordProg {
  /// 0 = 没学过；1～5 = 熟到第几级（在不同的日子答对一次升一级，答错回 1）
  int box;

  /// 下次该复习的日期（dayKey）
  String due;

  /// 在不在错词本里
  bool wrong;

  /// 错词本里在几个不同的日子连着答对了（够 [WordBook.masterAfter] 天拿出来）
  int rightRun;

  /// 一共答错过几次
  int misses;

  /// v1.7.3：上次哪天答的（dayKey），老数据是空
  String last;

  /// v1.7.3：记得多牢（天）、多难，给 [Spaced] 用；0 = 老数据
  double stab;
  double diff;
  WordProg({
    this.box = 0,
    this.due = '',
    this.wrong = false,
    this.rightRun = 0,
    this.misses = 0,
    this.last = '',
    this.stab = 0,
    this.diff = 0,
  });

  int get _oldGap => WordBook.gaps[(box - 1).clamp(0, 4)];

  /// 上次作答是哪天；老数据用「该复习那天」往回推；没学过返回 null
  DateTime? get lastDay {
    if (last.isNotEmpty) return DateTime.tryParse(last);
    if (box <= 0) return null;
    final d = DateTime.tryParse(due);
    return d == null ? null : DateTime(d.year, d.month, d.day - _oldGap);
  }

  /// 给 [Spaced] 的稳定度：老数据拿老间隔顶上
  double get stabOrOld =>
      stab > 0 ? stab : (box > 0 ? _oldGap.toDouble() : 0.0);

  Map<String, dynamic> toJson() => {
    'b': box,
    'd': due,
    if (wrong) 'x': 1,
    if (rightRun > 0) 'r': rightRun,
    if (misses > 0) 'n': misses,
    if (last.isNotEmpty) 'l': last,
    if (stab > 0) 's': stab,
    if (diff > 0) 'f': diff,
  };

  static WordProg fromJson(Object? j) {
    if (j is! Map) return WordProg();
    int n(Object? x) => x is num ? x.toInt() : 0;
    double f(Object? x) => x is num ? x.toDouble() : 0;
    return WordProg(
      box: n(j['b']).clamp(0, 5),
      due: '${j['d'] ?? ''}',
      wrong: n(j['x']) == 1,
      rightRun: n(j['r']),
      misses: n(j['n']),
      last: '${j['l'] ?? ''}',
      stab: f(j['s']),
      diff: f(j['f']),
    );
  }
}

/// 把「单词|意思」一行行的文字读成卡片（自带词表、导入都用这个）
List<WordCard> parseWordLines(String text, {String src = 'builtin'}) {
  final out = <WordCard>[];
  final seen = <String>{};
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final i = line.indexOf(RegExp(r'[|\t]'));
    if (i <= 0) continue;
    final w = line.substring(0, i).trim();
    final m = line.substring(i + 1).trim();
    if (!WordCard._okWord(w) || m.isEmpty) continue;
    if (seen.add(w.toLowerCase())) out.add(WordCard(w, m, src: src));
  }
  return out;
}

/// AI 回的 JSON 数组读成卡片；外面包了 ```json 或者夹了别的话也能读
List<WordCard> parseWordJson(String text, {String src = 'ai'}) {
  final s = text.indexOf('['), e = text.lastIndexOf(']');
  if (s < 0 || e <= s) return const [];
  try {
    final l = jsonDecode(text.substring(s, e + 1));
    if (l is! List) return const [];
    final out = <WordCard>[];
    final seen = <String>{};
    for (final x in l) {
      final c = WordCard.fromJson(x is Map ? {...x, 'src': src} : x);
      if (c != null && seen.add(c.key)) out.add(c);
    }
    return out;
  } catch (_) {
    return const [];
  }
}

class WordBook {
  WordBook._();
  static final WordBook I = WordBook._();

  /// 老版本固定的间隔，现在只用来把老进度换算过来
  static const gaps = [1, 2, 4, 7, 15];

  /// 错词本里要在几个不同的日子连着答对才拿走
  static const masterAfter = 2;

  DateTime Function() clock = DateTime.now;
  String get today => dayKey(clock());

  List<WordCard>? _builtin;

  /// 自带词表打乱成固定顺序（不按字母背，免得一天全是 a 开头的）
  List<WordCard> get builtin =>
      _builtin ??= parseWordLines(builtinWords)..shuffle(Random(2027));

  int get daily => Store.I.integer('wordDaily', 20).clamp(5, 100);
  Future<void> setDaily(int v) =>
      Store.I.setInteger('wordDaily', v.clamp(5, 100));

  // ---------------- 卡片 ----------------

  /// AI 出的 / 视频里挑的 / 导入的
  List<WordCard> get extra {
    try {
      final l = jsonDecode(Store.I.str('wordCards', '[]')) as List;
      return [for (final e in l) ?WordCard.fromJson(e)];
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveExtra(List<WordCard> l) =>
      Store.I.setStr('wordCards', jsonEncode([for (final c in l) c.toJson()]));

  /// 全部卡片：后加的排在自带词表前面（先背自己挑的）
  List<WordCard> get all {
    final seen = <String>{};
    return [
      for (final c in [...extra, ...builtin])
        if (seen.add(c.key)) c,
    ];
  }

  WordCard? find(String w) {
    final k = w.toLowerCase();
    for (final c in all) {
      if (c.key == k) return c;
    }
    return null;
  }

  /// 加卡片，已经有的不重复加；返回真加进去几个
  Future<int> add(List<WordCard> cards) async {
    final have = {for (final c in all) c.key};
    final fresh = [
      for (final c in cards)
        if (have.add(c.key)) c,
    ];
    if (fresh.isEmpty) return 0;
    final l = [...fresh, ...extra];
    if (l.length > 3000) l.removeRange(3000, l.length);
    await _saveExtra(l);
    return fresh.length;
  }

  // ---------------- 进度 ----------------

  Map<String, WordProg> get prog {
    try {
      final m = jsonDecode(Store.I.str('wordProg', '{}')) as Map;
      return {
        for (final e in m.entries) '${e.key}': WordProg.fromJson(e.value),
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveProg(Map<String, WordProg> m) => Store.I.setStr(
    'wordProg',
    jsonEncode({for (final e in m.entries) e.key: e.value.toJson()}),
  );

  String _addDays(int n) => dayKey(clock().add(Duration(days: n)));

  /// 认识 / 不认识（翻卡、小测都走这里）
  Future<void> grade(String word, bool ok) async {
    final m = prog;
    final k = word.toLowerCase();
    final p = m[k] ?? WordProg();
    final last = p.lastDay;
    final same = last != null && dayKey(last).compareTo(today) >= 0;
    // 同一天里再答对不算进度（答错的词这一轮末尾会再来一次，不能把刚才的错抵掉）
    if (ok && same) {
      await _markGraded(k);
      return;
    }
    final r = Spaced.next(
      stab: p.stabOrOld,
      diff: p.diff,
      last: last,
      now: clock(),
      ok: ok,
    );
    p
      ..stab = r.stab
      ..diff = r.diff
      ..last = today;
    if (ok) {
      p.box = min(p.box + 1, 5);
      p.due = _addDays(r.days);
      if (p.wrong) {
        p.rightRun++;
        if (p.rightRun >= masterAfter) {
          p.wrong = false;
          p.rightRun = 0;
        }
      }
    } else {
      p.box = 1;
      p.due = _addDays(1);
      p.wrong = true;
      p.rightRun = 0;
      p.misses++;
    }
    m[k] = p;
    await _saveProg(m);
    await _markGraded(k);
  }

  /// 错词本（答错多的排前面）
  List<(WordCard, WordProg)> wrongList() {
    final m = prog;
    final out = <(WordCard, WordProg)>[];
    for (final e in m.entries) {
      if (!e.value.wrong) continue;
      final c = find(e.key);
      if (c != null) out.add((c, e.value));
    }
    out.sort((a, b) => b.$2.misses.compareTo(a.$2.misses));
    return out;
  }

  Future<void> unWrong(String word) async {
    final m = prog;
    final p = m[word.toLowerCase()];
    if (p == null) return;
    p.wrong = false;
    p.rightRun = 0;
    await _saveProg(m);
  }

  /// 今天到期要复习的（学过的、不是今天的新词）
  List<WordCard> dueReview() {
    final t = today;
    final m = prog;
    final newToday = {for (final c in todayNew()) c.key};
    final out = <WordCard>[];
    for (final e in m.entries) {
      final p = e.value;
      if (p.box <= 0 || p.due.isEmpty || p.due.compareTo(t) > 0) continue;
      if (newToday.contains(e.key)) continue;
      final c = find(e.key);
      if (c != null) out.add(c);
    }
    return out;
  }

  /// 学过（至少答过一次）的词数
  int get learned => prog.values.where((p) => p.box > 0).length;

  /// 背熟了（到第 4 盒以上）的词数
  int get mastered => prog.values.where((p) => p.box >= 4).length;

  // ---------------- 今天的新词 ----------------

  Map<String, dynamic> get _todayRaw {
    try {
      final m = jsonDecode(Store.I.str('wordToday', '{}'));
      return m is Map<String, dynamic> ? m : {};
    } catch (_) {
      return {};
    }
  }

  /// 今天的新词：一天里固定不变（第一次打开时挑好存下）
  List<WordCard> todayNew() {
    final r = _todayRaw;
    if (r['day'] == today && r['words'] is List) {
      return [for (final w in r['words'] as List) ?find('$w')];
    }
    final m = prog;
    final pick = all
        .where((c) => (m[c.key]?.box ?? 0) == 0 && !(m[c.key]?.wrong ?? false))
        .take(daily)
        .toList();
    Store.I.setStr(
      'wordToday',
      jsonEncode({
        'day': today,
        'words': [for (final c in pick) c.w],
        'graded': <String>[],
      }),
    );
    return pick;
  }

  /// 今天答过的词
  Set<String> get gradedToday {
    final r = _todayRaw;
    if (r['day'] != today || r['graded'] is! List) return {};
    return {for (final w in r['graded'] as List) '$w'.toLowerCase()};
  }

  Future<void> _markGraded(String k) async {
    final r = _todayRaw;
    if (r['day'] != today) return;
    final g = {for (final w in (r['graded'] as List? ?? const [])) '$w'};
    if (!g.add(k)) return;
    r['graded'] = g.toList();
    await Store.I.setStr('wordToday', jsonEncode(r));
    if (todayDone && Store.I.str('wordDoneDay', '') != today) {
      await Store.I.setStr('wordDoneDay', today);
      await Gaokao.wordsDone(now: clock());
    }
  }

  /// 今天的新词都答过一遍了
  bool get todayDone {
    final l = todayNew();
    if (l.isEmpty) return false;
    final g = gradedToday;
    return l.every((c) => g.contains(c.key));
  }

  /// 换掉今天还没答过的新词（想背别的）
  Future<void> reshuffleToday() async {
    final g = gradedToday;
    final cur = todayNew();
    final keep = cur.where((c) => g.contains(c.key)).toList();
    final m = prog;
    final skip = {for (final c in cur) c.key};
    final rest =
        all
            .where((c) => (m[c.key]?.box ?? 0) == 0 && !skip.contains(c.key))
            .toList()
          ..shuffle(Random(clock().millisecondsSinceEpoch));
    final pick = [...keep, ...rest.take(daily - keep.length)];
    await Store.I.setStr(
      'wordToday',
      jsonEncode({
        'day': today,
        'words': [for (final c in pick) c.w],
        'graded': g.toList(),
      }),
    );
  }

  // ---------------- 四选一小测 ----------------

  /// 给 [c] 出三个错的意思（从别的卡里随机拿）
  List<String> options(WordCard c, {Random? r}) {
    final rnd = r ?? Random();
    final pool = all.where((x) => x.key != c.key && x.m != c.m).toList()
      ..shuffle(rnd);
    final opts = [c.m, ...pool.take(3).map((x) => x.m)]..shuffle(rnd);
    return opts;
  }

  // ---------------- 让 AI 出词 ----------------

  static const _moreSys =
      '你是高考英语老师。按中国高考英语词汇（课标 3000 词左右）出词，挑高中生常考又容易忘的。'
      '只输出 JSON 数组，不要别的文字。每个元素：{"w":"单词","m":"词性. 常用中文意思（最多两个义项）"}。';

  /// 让 AI 再出 [n] 个没背过的词，加进卡片，返回加进去几个
  Future<int> aiMore({int n = 20, String topic = ''}) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    final have = all.map((x) => x.w).toList();
    final ask = StringBuffer('再出 $n 个词。');
    if (topic.trim().isNotEmpty) ask.write('主题或方向：${topic.trim()}。');
    ask.write('下面这些已经有了，不要重复：${have.take(1500).join(', ')}');
    final r = await AiClient(c).chatFull(
      _moreSys,
      [AiMsg('user', ask.toString())],
      const [],
      think: false,
    );
    final got = parseWordJson(r.text);
    if (got.isEmpty) throw StateError('AI 回的格式不对，再试一次');
    return add(got);
  }

  static const _videoSys =
      '你是高考英语老师。下面是一个英文视频的字幕。从里面挑出高中生值得背的生词（高考词汇或稍高一点，'
      '不要太简单的词，不要人名地名），最多 20 个。只输出 JSON 数组，不要别的文字。'
      '每个元素：{"w":"单词原形","m":"词性. 在这个视频里的中文意思","ex":"字幕里出现这个词的那句英文"}。';

  /// 从视频的英文字幕里挑生词，加进卡片（下一天的新词就先背这些），返回加进去几个
  Future<int> fromVideo(VideoItem v, {int cid = 0}) async {
    final c = AiConfig.current;
    if (!c.ready) throw StateError(AiConfig.notReadyWhy);
    final src = await Study.load(v, cid: cid, extras: false);
    if (!src.ok) throw StateError('这个视频没有字幕，挑不了词');
    final text = src.lines.map((l) => l.text).join('\n');
    if (!RegExp(r'[A-Za-z]{3,}').hasMatch(text)) {
      throw StateError('字幕里几乎没有英文');
    }
    final r = await AiClient(c).chatFull(
      _videoSys,
      [
        AiMsg(
          'user',
          '视频：${v.title}\n字幕：\n${text.length > 20000 ? text.substring(0, 20000) : text}',
        ),
      ],
      const [],
      think: false,
    );
    final got = parseWordJson(r.text, src: v.bvid.isEmpty ? 'video' : v.bvid);
    if (got.isEmpty) throw StateError('AI 回的格式不对，再试一次');
    return add(got);
  }
}
