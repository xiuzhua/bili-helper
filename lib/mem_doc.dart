// v1.8：AI 长记忆的「本子」：分几段、一句一条，加起来能有几千字。
// 这个文件只管文字怎么摆、怎么改、怎么挑，不联网、不读写存储，方便测。
//
// 为什么是「一句一条」而不是让模型整篇重写：
//  - 模型只说要加哪句、改哪句，回答短，省钱；断在半路最多少记一句，前面的都还在
//  - 没提到的句子一个字都不会动，不可能一次写坏把整本弄丢
// 思路参考（只看做法，代码是自己写的）：RikkaHub、Kelivo（AGPL-3.0）的后台整理和「只记用户亲口说的」，
// Memobase（Apache-2.0）的分段画像和攒一批再写，mem0（Apache-2.0）的增改删，nocturne_memory（MIT）的旧版本回退。
import 'dart:convert';
import 'dart:math';

/// 本子里的一句
class MemItem {
  final String id;
  String text;
  int ts; // 最后更新

  /// 在哪一段（老版本存的没有，读进来时按意思分）
  String sec;

  /// 用户亲手写的、改过的：AI 不许动，除非用户在聊天里叫它忘掉
  bool own;
  MemItem(this.id, this.text, [int? ts, String? sec, this.own = false])
    : ts = ts ?? DateTime.now().millisecondsSinceEpoch,
      sec = sec ?? MemDoc.guess(text);

  Map<String, dynamic> toJson() => {
    'id': id,
    't': text,
    'ts': ts,
    's': sec,
    if (own) 'u': 1,
  };
  factory MemItem.fromJson(Map j) {
    final s = '${j['s'] ?? ''}'.trim();
    final id = '${j['id']}';
    return MemItem(
      id,
      '${j['t'] ?? ''}',
      toIntOr(j['ts']),
      s.isEmpty ? null : s,
      // 老版本里自己加的那些，编号是 u 开头
      j['u'] == 1 || (s.isEmpty && RegExp(r'^u\d+$').hasMatch(id)),
    );
  }
  MemItem copy() => MemItem(id, text, ts, sec, own);
}

int toIntOr(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;

/// 不该记的：Key、Token、密码、Cookie、手机号、身份证号之类
bool memLooksSecret(String t) {
  final s = t.toLowerCase();
  if (RegExp(
    r'(sk-|api[_ -]?key|token|password|密码|cookie|sessdata|bili_jct)',
  ).hasMatch(s)) {
    return true;
  }
  if (RegExp(r'[A-Za-z0-9_\-]{32,}').hasMatch(t)) return true; // 一长串像密钥的
  if (RegExp(r'(?<!\d)1[3-9]\d{9}(?!\d)').hasMatch(t)) return true; // 手机号
  if (RegExp(r'(?<!\d)\d{17}[\dXx](?!\d)').hasMatch(t)) return true; // 身份证号
  return false;
}

/// AI 自己写的句子再拦一道：银行卡、住址、身体、钱、信仰。提示词里已经说了不记，这里防它没听话
bool memLooksPrivate(String t) {
  for (final m in RegExp(
    r'(?<![\dA-Za-z])\d(?:[ -]?\d){14,18}(?!\d)',
  ).allMatches(t)) {
    final before = t.substring(max(0, m.start - 6), m.start).toLowerCase();
    if (RegExp(r'(mid|uid)').hasMatch(before)) continue; // B站 新用户的编号也有 16 位
    if (_luhn(m[0]!.replaceAll(RegExp(r'\D'), ''))) return true;
  }
  return _private.hasMatch(t);
}

final _private = RegExp(
  r'(住在|家在|家住|住址|地址).{0,24}(路|街|巷|号|小区|栋|幢|单元|室|村|镇)'
  r'|\d+\s*(号楼|栋|幢|单元)'
  r'|抑郁|焦虑症|双相|自残|自杀|轻生|确诊|病历|怀孕|癌|糖尿病|哮喘|过敏|吃药|服药|感冒|发烧|生病|住院|手术|心理咨询'
  r'|工资|月薪|年薪|存款|欠债|欠款|贷款|负债|银行卡'
  r'|信教|基督|佛教|伊斯兰|入党|党员|政治立场|政治倾向',
);

bool _luhn(String d) {
  var sum = 0;
  for (var i = 0; i < d.length; i++) {
    var n = d.codeUnitAt(d.length - 1 - i) - 48;
    if (i.isOdd && (n *= 2) > 9) n -= 9;
    sum += n;
  }
  return sum % 10 == 0;
}

/// 字的二元组，算相似度用（中文不分词也能凑合）
Set<String> _grams(String t) {
  final s = t.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  if (s.length < 2) return {s};
  return {for (var i = 0; i < s.length - 1; i++) s.substring(i, i + 2)};
}

double memScore(String query, String text) {
  final a = _grams(query), b = _grams(text);
  if (a.isEmpty || b.isEmpty) return 0;
  final inter = a.intersection(b).length;
  return inter / sqrt(a.length * b.length);
}

/// 有的模型不管怎么说都只肯回 JSON 数组：[{"op":"add","text":…}]。这种也认；返回改了几条
int applyMemOps(
  List<MemItem> items,
  String reply, {
  int max = 200,
  bool Function(MemItem it)? locked,
}) {
  final m = RegExp(r'\[[\s\S]*\]').firstMatch(reply);
  if (m == null) return 0;
  Object? j;
  try {
    j = jsonDecode(m[0]!);
  } catch (_) {
    return 0;
  }
  if (j is! List) return 0;
  var n = 0;
  for (final op in j.whereType<Map>()) {
    final kind = '${op['op'] ?? op['event'] ?? ''}'.toLowerCase();
    final text = MemDoc.clean('${op['text'] ?? ''}');
    final id = '${op['id'] ?? ''}';
    final i = items.indexWhere((e) => e.id == id);
    if (i >= 0 && (locked?.call(items[i]) ?? false)) continue;
    final bad = text.isEmpty || memLooksSecret(text) || memLooksPrivate(text);
    switch (kind) {
      case 'add':
        if (bad || items.any((e) => e.text == text)) continue;
        items.insert(0, MemItem(MemDoc.newId(), text));
        n++;
      case 'update':
        if (i < 0 || bad) continue;
        items[i]
          ..text = text
          ..ts = DateTime.now().millisecondsSinceEpoch;
        n++;
      case 'delete':
        if (i < 0) continue;
        items.removeAt(i);
        n++;
    }
  }
  while (items.length > max) {
    items.removeLast();
  }
  return n;
}

/// 模型回的一条改动
class MemOp {
  /// '+' 加 / '=' 改 / '-' 删 / '&' 几句合成一句
  final String kind;
  final List<int> at;
  final String sec;
  final String text;
  const MemOp(this.kind, {this.at = const [], this.sec = '', this.text = ''});
}

/// 改完以后：加了、改了、删了哪些
class MemDiff {
  final added = <MemItem>[];
  final changed = <(String, MemItem)>[]; // (原来那句, 现在)
  final removed = <MemItem>[];

  /// 没照做的：删太多、动了用户自己写的、像密码的
  int refused = 0;
  bool get isEmpty => added.isEmpty && changed.isEmpty && removed.isEmpty;
  int get length => added.length + changed.length + removed.length;
}

class MemDoc {
  MemDoc._();

  static const base = '基本情况',
      tone = '说话方式',
      doing = '正在忙的事',
      study = '学习',
      taste = '爱看爱听',
      habit = '使用习惯',
      recent = '最近聊过';

  /// 段名 → 写什么（给模型看的）
  static const secs = <String, String>{
    base: '怎么称呼、是做什么的、作息、长期不变的事',
    tone: '想要的语气和格式、立过的规矩、不喜欢助手做什么',
    doing: '在做的项目、目标、计划、截止的日子，做到哪一步了',
    study: '学什么、目标、成绩、哪里弱、怎么学有用',
    taste: '喜欢的内容、常看的 UP 主（带 mid 更好）、常听的歌',
    habit: '下载要什么清晰度和格式、常用哪些功能、怎么用顺手',
    recent: '一次聊天一句：聊了什么、结果怎样、还有什么没完',
  };

  /// 每次聊天都带着的三段；别的段聊到了才带
  static const core = {base, tone, doing};

  static const maxLine = 300;

  static int _seq = 0;
  static String newId([String p = 'm']) =>
      '$p${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  /// 老的短条没有段名，按里面的词分一下。分错了也只是换个地方放，一个字不改
  static String guess(String t) {
    bool has(String r) => RegExp(r, caseSensitive: false).hasMatch(t);
    if (has(r'称呼|叫(他|她|我|用户)|语气|回复|回答|说话|颜文字|猫娘|别(说|用|提)|简短|啰嗦')) return tone;
    if (has(r'下载|清晰度|1080|720p|4k|字幕|mp3|flac|无损|弹幕|画质|编码|封装')) return habit;
    if (has(r'学习|学校|考试|月考|高考|成绩|数学|英语|物理|化学|生物|语文|单词|错题|老师|网课|复习|作业')) {
      return study;
    }
    if (has(r'正在|计划|打算|准备|目标|项目|开发|想做|要做')) return doing;
    if (has(r'喜欢|爱看|爱听|常看|关注|up ?主|mid|歌|番|游戏|题材')) return taste;
    return base;
  }

  static int chars(Iterable<MemItem> l) =>
      l.fold(0, (s, e) => s + e.text.length);

  /// 有内容的段，固定的在前，用户自己起名的在后
  static List<String> sections(Iterable<MemItem> l) {
    final have = {for (final e in l) e.sec};
    return [
      for (final s in secs.keys)
        if (have.contains(s)) s,
      for (final s in have)
        if (!secs.containsKey(s)) s,
    ];
  }

  static String day(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    String two(int n) => '$n'.padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  static List<MemItem> of(Iterable<MemItem> l, String sec) {
    final out = [
      for (final e in l)
        if (e.sec == sec) e,
    ];
    if (sec == recent) out.sort((a, b) => a.ts.compareTo(b.ts));
    return out;
  }

  /// 给模型看的样子
  static String render(Iterable<MemItem> l) {
    final b = StringBuffer();
    for (final s in sections(l)) {
      b.writeln('## $s');
      for (final e in of(l, s)) {
        b.writeln('- ${dated(e)}');
      }
    }
    return b.toString().trimRight();
  }

  /// 会过时的两段带上日期，模型才知道是多久以前的事
  static String dated(MemItem e) =>
      e.sec == recent || e.sec == doing ? '${e.text}（${day(e.ts)}）' : e.text;

  // ---------------- 整篇当文章改 ----------------

  static String toText(Iterable<MemItem> l) {
    final b = StringBuffer();
    for (final s in sections(l)) {
      if (b.isNotEmpty) b.writeln();
      b.writeln('## $s');
      for (final e in of(l, s)) {
        b.writeln('- ${e.text}');
      }
    }
    return b.toString().trimRight();
  }

  /// 用户整篇改完读回来。没动过的句子原样留着（编号、日期都不变），新写的算用户自己写的
  static List<MemItem> fromText(String text, List<MemItem> old) {
    final left = [...old];
    var sec = base;
    final out = <MemItem>[];
    for (final raw in text.split('\n')) {
      final h = RegExp(r'^\s*#{1,6}\s*(.+?)\s*$').firstMatch(raw);
      if (h != null) {
        final t = h[1]!;
        sec = t.length > 12 ? t.substring(0, 12) : t;
        continue;
      }
      final t = raw.replaceFirst(RegExp(r'^\s*[-*•]\s+'), '').trim();
      if (t.isEmpty) continue;
      for (final piece in _cut(t)) {
        var i = left.indexWhere((e) => e.text == piece && e.sec == sec);
        if (i < 0) i = left.indexWhere((e) => e.text == piece);
        if (i >= 0) {
          out.add(left.removeAt(i)..sec = sec);
        } else {
          out.add(MemItem(newId('u'), piece, null, sec, true));
        }
      }
    }
    return out;
  }

  /// 太长的一段按句号断开，一句最多 [maxLine] 字
  static List<String> _cut(String t) {
    final out = <String>[];
    while (t.length > maxLine) {
      var i = t.lastIndexOf(RegExp(r'[。！？；!?;]'), maxLine - 1);
      if (i < maxLine ~/ 3) i = maxLine - 1;
      if (_half(t, i + 1)) i--;
      out.add(t.substring(0, i + 1).trim());
      t = t.substring(i + 1).trim();
    }
    if (t.isNotEmpty) out.add(t);
    return out;
  }

  /// 从这里切会不会把一个表情切成两半
  static bool _half(String t, int i) =>
      i > 0 && i < t.length && (t.codeUnitAt(i) & 0xFC00) == 0xDC00;

  /// 模型写的句子收拾一下：去掉列表符号、引号、换行，太长的留到最后一个句号
  static String clean(String t) {
    var s = t.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();
    s = s.replaceFirst(RegExp(r'^[-*•]\s+'), '');
    s = s.replaceAll(RegExp(r'^[“"「]+|[”"」]+$'), '').trim();
    return s.length <= maxLine ? s : _cut(s).first;
  }

  // ---------------- 挑相关的 ----------------

  /// 到处都有、说明不了什么的字
  static final _stop = RegExp(
    r'用户|现在|今天|昨天|明天|什么|怎么|为什么|可以|一下|这个|那个|我的|帮我|然后|就是|还是|没有|喵载',
  );

  /// 按这几句话挑最相关的，最多 [budget] 个字；一句都不沾边的不要。少见的词分量重
  static List<MemItem> pick(
    List<MemItem> l,
    String query, {
    required int budget,
    double least = 0.9,
  }) {
    final q = _grams(query.replaceAll(_stop, ' '))
      ..removeWhere((g) => g.trim().length < 2);
    if (q.isEmpty || l.isEmpty) return [];
    final gs = [for (final e in l) _grams(e.text.replaceAll(_stop, ' '))];
    final df = <String, int>{};
    for (final g in gs) {
      for (final x in g.intersection(q)) {
        df[x] = (df[x] ?? 0) + 1;
      }
    }
    final scored = <(MemItem, double)>[];
    for (var i = 0; i < l.length; i++) {
      var s = 0.0;
      for (final x in gs[i].intersection(q)) {
        s += log(1 + (l.length + 1) / (df[x]! + 0.5));
      }
      s /= pow(gs[i].length + 8, 0.3);
      if (s >= least) scored.add((l[i], s));
    }
    scored.sort((a, b) {
      final c = b.$2.compareTo(a.$2);
      return c != 0 ? c : b.$1.ts.compareTo(a.$1.ts);
    });
    return _fit(scored.map((e) => e.$1), budget);
  }

  /// 按顺序往里装，装不下的跳过
  static List<MemItem> _fit(Iterable<MemItem> l, int budget) {
    final out = <MemItem>[];
    var n = 0;
    for (final e in l) {
      if (n + e.text.length > budget) continue;
      n += e.text.length;
      out.add(e);
    }
    return out;
  }

  /// 装不下时先留用户自己写的，再留新的；返回时还是本子里的顺序，免得每次顺序都变
  static List<MemItem> fresh(List<MemItem> l, int budget) {
    if (chars(l) <= budget) return [...l];
    final o = [...l]
      ..sort((a, b) {
        if (a.own != b.own) return a.own ? -1 : 1;
        return b.ts.compareTo(a.ts);
      });
    final keep = _fit(o, budget).toSet();
    return [
      for (final e in l)
        if (keep.contains(e)) e,
    ];
  }

  // ---------------- 读模型的回答 ----------------

  /// 返回 (改动, 有没有写完)。没写完的话，最后一行要是只有半句就不要
  static (List<MemOp>, bool) parse(String reply) {
    // 有的接口把思考过程也混在回答里
    final said = reply
        .replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '')
        .replaceAll('\r', '');
    final lines = [
      for (final l in said.split('\n'))
        if (l.trim().isNotEmpty && !l.trim().startsWith('```')) l.trim(),
    ];
    final end = lines.lastIndexWhere(
      (l) => RegExp(r'^[「【\[]?(完|END)[」】\]]?[。.!！]?$').hasMatch(l),
    );
    final whole = end >= 0;
    if (whole) {
      lines.removeRange(end, lines.length);
    } else if (lines.isNotEmpty &&
        !RegExp(r'([。！？!?）)」』》]|^[-－]\s*\d+)$').hasMatch(lines.last)) {
      lines.removeLast(); // 收尾像一句完整话的留着，有的模型就是会忘了写「完」
    }
    final out = <MemOp>[];
    for (final l in lines) {
      final op = _line(l);
      if (op != null) out.add(op);
    }
    return (out, whole);
  }

  static MemOp? _line(String l) {
    var m = RegExp(
      r'^[+＋]\s*[\[【「]?([^|｜\]】」:：]{1,12})[\]】」]?\s*([|｜:：]?)\s*(.+)$',
    ).firstMatch(l);
    if (m != null) {
      final s = m[1]!.trim();
      // 「用户说：…」这种冒号前面不是段名，整句都是内容
      if (m[2] == '|' || m[2] == '｜' || (m[2] != '' && _known(s) != null)) {
        return MemOp('+', sec: s, text: clean(m[3]!));
      }
    }
    m = RegExp(r'^[+＋]\s*(.+)$').firstMatch(l);
    if (m != null) return MemOp('+', text: clean(m[1]!));
    m = RegExp(r'^[=＝]\s*#?(\d+)\s*[|｜:：.、]?\s*(.+)$').firstMatch(l);
    if (m != null) {
      return MemOp('=', at: [int.parse(m[1]!)], text: clean(m[2]!));
    }
    // 只有「- 编号」才算删；「- 一句话」是模型在随口列东西
    m = RegExp(
      r'^[-－—–]\s*#?(\d+(?:\s*[,，、]\s*\d+)*)\s*(?:[|｜:：(（].*)?$',
    ).firstMatch(l);
    if (m != null) return MemOp('-', at: _nums(m[1]!));
    m = RegExp(
      r'^[&＆]?\s*#?(\d+(?:\s*[,，、+＋]\s*\d+)*)\s*[|｜:：]\s*(.+)$',
    ).firstMatch(l);
    if (m != null) return MemOp('&', at: _nums(m[1]!), text: clean(m[2]!));
    return null;
  }

  static List<int> _nums(String s) => [
    for (final m in RegExp(r'\d+').allMatches(s)) int.parse(m[0]!),
  ];

  static String? _known(String name, [Iterable<String> all = const []]) {
    final n = name.replaceAll(RegExp(r'\s'), '');
    if (n.length < 2) return null;
    for (final s in {...secs.keys, ...all}) {
      if (s == n || s.contains(n) || n.contains(s)) return s;
    }
    return null;
  }

  /// 模型给的段名对到本子里的段；对不上的按内容猜
  static String secOf(String name, String text, Iterable<MemItem> l) =>
      _known(name, sections(l)) ?? guess(text);

  static String _norm(String t) =>
      t.replaceAll(RegExp(r'用户|[\s，。、；：！？,.;:!?“”"「」（）()]'), '').toLowerCase();

  // ---------------- 照着改 ----------------

  /// 把一批改动用到本子上。[at]：编号 → (那一句, 发给模型时的样子)；
  /// 模型想的这会儿工夫里被用户改过、删过的句子就不动了
  static MemDiff apply(
    List<MemItem> items,
    List<MemOp> ops,
    Map<int, (MemItem, String)> at, {
    int? ts,
    bool forget = false,
  }) {
    final d = MemDiff();
    final now = ts ?? DateTime.now().millisecondsSinceEpoch;
    MemItem? live(int n) {
      final r = at[n];
      if (r == null || !items.contains(r.$1) || r.$1.text != r.$2) return null;
      return r.$1;
    }

    final dels = <MemItem>[];
    for (final op in ops) {
      switch (op.kind) {
        case '+':
          final t = op.text;
          if (t.length < 2) continue;
          if (memLooksSecret(t) || memLooksPrivate(t)) {
            d.refused++;
            continue;
          }
          final k = _norm(t);
          final same = items.indexWhere((e) {
            final o = _norm(e.text);
            return o == k || (k.length >= 6 && o.contains(k));
          });
          if (same >= 0) continue; // 已经有了
          final part = items.indexWhere((e) {
            final o = _norm(e.text);
            return !e.own && o.length >= 6 && k.contains(o) && e.ts <= now;
          });
          if (part >= 0) {
            // 新的把旧的整句包进去了：换成新的
            final e = items[part];
            d.changed.add((e.text, e));
            e
              ..text = t
              ..ts = now;
            continue;
          }
          final it = MemItem(newId(), t, now, secOf(op.sec, t, items));
          items.add(it);
          d.added.add(it);
        case '=':
          final e = op.at.isEmpty ? null : live(op.at.first);
          final t = op.text;
          if (e == null || t.length < 2 || t == e.text) continue;
          final cut = e.text.length >= 40 && t.length < e.text.length * 0.35;
          if (memLooksSecret(t) ||
              memLooksPrivate(t) ||
              (e.own && !forget) ||
              e.ts > now ||
              (cut && !forget)) {
            d.refused++;
            continue;
          }
          d.changed.add((e.text, e));
          e
            ..text = t
            ..ts = now;
        case '-':
          for (final n in op.at) {
            final e = live(n);
            if (e != null && !dels.contains(e)) dels.add(e);
          }
      }
    }
    // 用户没叫它忘，它却要删一堆或删用户自己写的：不听
    final ok = forget
        ? dels
        : dels.where((e) => !e.own && e.ts <= now).toList();
    if (!forget && ok.length > 2) {
      d.refused += dels.length;
    } else {
      d.refused += dels.length - ok.length;
      for (final e in ok) {
        items.remove(e);
        d.removed.add(e);
      }
    }
    return d;
  }

  /// 不能弄丢的东西：BV 号、长一点的数字、书名号里的名字
  static Set<String> facts(String t) => {
    for (final m in RegExp(r'BV[0-9A-Za-z]{10}|\d{4,}|《[^》]+》').allMatches(t))
      m[0]!,
  };

  /// 整理一段（把几句合成一句、删掉过时的）。模型没提到的句子原样留着。
  /// 合完丢了 BV 号、编号、书名的不要；一次删太多、缩得太狠的整批不要
  static MemDiff tidy(
    List<MemItem> items,
    List<MemOp> ops,
    Map<int, (MemItem, String)> at,
  ) {
    final d = MemDiff();
    final before = at.values.where((e) => items.contains(e.$1)).toList();
    final had = before.fold<int>(0, (s, e) => s + e.$1.text.length);
    if (before.isEmpty) return d;
    final used = <MemItem>{};
    final merge = <(List<MemItem>, String)>[];
    final dels = <MemItem>[];
    MemItem? live(int n) {
      final r = at[n];
      if (r == null || !items.contains(r.$1) || r.$1.text != r.$2) return null;
      return r.$1.own ? null : r.$1;
    }

    for (final op in ops) {
      if (op.kind == '-') {
        for (final n in op.at) {
          final e = live(n);
          if (e != null && used.add(e)) dels.add(e);
        }
        continue;
      }
      if (op.kind == '+' || op.at.isEmpty || op.text.length < 2) continue;
      final from = [for (final n in op.at.toSet()) live(n)];
      final src = from.whereType<MemItem>().toList();
      final need = {for (final e in src) ...facts(e.text)};
      if (src.length != from.length ||
          src.any(used.contains) ||
          memLooksSecret(op.text) ||
          op.text.length > chars(src) + 20 ||
          need.any((f) => !op.text.contains(f))) {
        d.refused++;
        continue;
      }
      if (src.length == 1 && src.first.text == op.text) continue;
      used.addAll(src);
      merge.add((src, op.text));
    }
    if (dels.length > max(1, before.length * 0.3)) {
      d.refused += dels.length;
      dels.clear();
    }
    var after = had - chars(dels);
    for (final (src, t) in merge) {
      after += t.length - chars(src);
    }
    if (after < had * 0.35) {
      d.refused += merge.length + dels.length;
      return d;
    }
    for (final (src, t) in merge) {
      final keep = src.first;
      final old = src.map((e) => e.text).join('\n');
      keep.ts = src.map((e) => e.ts).reduce(max);
      keep.text = t;
      d.changed.add((old, keep));
      for (final e in src.skip(1)) {
        items.remove(e);
      }
    }
    for (final e in dels) {
      items.remove(e);
      d.removed.add(e);
    }
    return d;
  }
}
