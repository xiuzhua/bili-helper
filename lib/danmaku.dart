// 弹幕：取回来（新版分段 protobuf，失败退回老的 XML）→ 存成标准 XML / 转成 ASS 字幕。
// ASS 转好后本地播放器（MX、VLC、mpv、Kodi…）挂上就能看弹幕。
// 字段号对照 B站 dm.proto（DmSegMobileReply / DanmakuElem），排版算法是自己写的：
// 滚动弹幕按「进场后不追尾」分行，顶部 / 底部弹幕按停留时间分行。
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// 一条弹幕
class Dm {
  final double t; // 出现时间（秒）
  final int mode; // 1-3 滚动，4 底部，5 顶部，6 逆向，7 高级，8 代码，9 BAS
  final int size; // 字号，18 小 / 25 标准 / 36 大
  final int color; // 0xRRGGBB
  final String text;
  final int ctime; // 发送时间（unix 秒）
  final int pool; // 0 普通，1 字幕，2 特殊
  final String midHash;
  final String id;
  final int weight;

  const Dm({
    required this.t,
    required this.text,
    this.mode = 1,
    this.size = 25,
    this.color = 0xffffff,
    this.ctime = 0,
    this.pool = 0,
    this.midHash = '',
    this.id = '',
    this.weight = 0,
  });

  bool get isScroll => mode >= 1 && mode <= 3;
  bool get isTop => mode == 5;
  bool get isBottom => mode == 4;
  bool get isReverse => mode == 6;

  /// 普通文字弹幕（高级 / 代码 / BAS 弹幕是脚本，转不成字幕）
  bool get isText => mode >= 1 && mode <= 6;
}

// ---------------- protobuf（分段接口 /x/v2/dm/web/seg.so） ----------------

class _Pb {
  final Uint8List b;
  int i = 0;
  _Pb(this.b);

  bool get done => i >= b.length;

  int varint() {
    var r = 0;
    var shift = 0;
    while (true) {
      if (i >= b.length) throw const FormatException('弹幕数据不完整');
      final x = b[i++];
      if (shift < 64) r |= (x & 0x7f) << shift;
      if (x & 0x80 == 0) return r;
      shift += 7;
      if (shift > 70) throw const FormatException('弹幕数据格式不对');
    }
  }

  Uint8List bytes() {
    final n = varint();
    if (n < 0 || i + n > b.length) throw const FormatException('弹幕数据不完整');
    final out = Uint8List.sublistView(b, i, i + n);
    i += n;
    return out;
  }

  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
      case 1:
        i += 8;
      case 2:
        bytes();
      case 5:
        i += 4;
      default:
        throw FormatException('弹幕数据里有不认识的字段类型 $wire');
    }
    if (i > b.length) throw const FormatException('弹幕数据不完整');
  }
}

/// 解一段 DmSegMobileReply，返回里面的弹幕
List<Dm> parseDmSeg(Uint8List data) {
  final out = <Dm>[];
  final r = _Pb(data);
  while (!r.done) {
    final key = r.varint();
    final field = key >> 3, wire = key & 7;
    if (field == 1 && wire == 2) {
      final d = _elem(r.bytes());
      if (d != null) out.add(d);
    } else {
      r.skip(wire);
    }
  }
  return out;
}

Dm? _elem(Uint8List data) {
  final r = _Pb(data);
  var id = 0,
      progress = 0,
      mode = 1,
      size = 25,
      color = 0xffffff,
      ctime = 0,
      weight = 0,
      pool = 0;
  var hash = '', content = '', idStr = '';
  while (!r.done) {
    final key = r.varint();
    final field = key >> 3, wire = key & 7;
    if (wire == 0) {
      final v = r.varint();
      switch (field) {
        case 1:
          id = v;
        case 2:
          progress = v.toSigned(32);
        case 3:
          mode = v.toSigned(32);
        case 4:
          size = v.toSigned(32);
        case 5:
          color = v & 0xffffff;
        case 8:
          ctime = v;
        case 9:
          weight = v.toSigned(32);
        case 11:
          pool = v.toSigned(32);
      }
    } else if (wire == 2) {
      final s = r.bytes();
      switch (field) {
        case 6:
          hash = utf8.decode(s, allowMalformed: true);
        case 7:
          content = utf8.decode(s, allowMalformed: true);
        case 12:
          idStr = utf8.decode(s, allowMalformed: true);
      }
    } else {
      r.skip(wire);
    }
  }
  if (content.isEmpty) return null;
  return Dm(
    t: max(0, progress) / 1000,
    mode: mode,
    size: size <= 0 ? 25 : size,
    color: color,
    text: content,
    ctime: ctime,
    pool: pool,
    midHash: hash,
    id: idStr.isNotEmpty ? idStr : (id == 0 ? '' : '$id'),
    weight: weight,
  );
}

// ---------------- XML（老接口 / 标准存档格式） ----------------

final _dTag = RegExp(r'<d\s+p="([^"]*)"\s*>([\s\S]*?)</d>');

String _unescape(String s) => s.replaceAllMapped(
  RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);'),
  (m) {
    final e = m[1]!;
    switch (e) {
      case 'amp':
        return '&';
      case 'lt':
        return '<';
      case 'gt':
        return '>';
      case 'quot':
        return '"';
      case 'apos':
        return "'";
    }
    final n = e.startsWith('#x')
        ? int.tryParse(e.substring(2), radix: 16)
        : int.tryParse(e.substring(1));
    return n == null || n <= 0 || n > 0x10ffff ? '' : String.fromCharCode(n);
  },
);

/// 解析 B站 弹幕 XML：&lt;d p="时间,模式,字号,颜色,发送时间,弹幕池,用户哈希,id,权重"&gt;内容&lt;/d&gt;
List<Dm> parseDmXml(String xml) {
  final out = <Dm>[];
  for (final m in _dTag.allMatches(xml)) {
    final p = m[1]!.split(',');
    final text = _unescape(m[2]!);
    final t = double.tryParse(p.first);
    if (t == null || text.isEmpty) continue;
    int at(int i, int def) => i < p.length ? int.tryParse(p[i]) ?? def : def;
    out.add(
      Dm(
        t: max(0, t),
        mode: at(1, 1),
        size: at(2, 25),
        color: at(3, 0xffffff) & 0xffffff,
        ctime: at(4, 0),
        pool: at(5, 0),
        midHash: p.length > 6 ? p[6] : '',
        id: p.length > 7 ? p[7] : '',
        weight: at(8, 0),
        text: text,
      ),
    );
  }
  return out;
}

String _xmlEsc(String s) => s
    .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// 存成 B站 标准弹幕 XML（弹弹play、DanmakuFactory 之类的工具都认）
String dmToXml(List<Dm> list, {int cid = 0}) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln('<i>')
    ..writeln('  <chatserver>chat.bilibili.com</chatserver>')
    ..writeln('  <chatid>$cid</chatid>')
    ..writeln('  <mission>0</mission>')
    ..writeln('  <maxlimit>${list.length}</maxlimit>')
    ..writeln('  <state>0</state>')
    ..writeln('  <real_name>0</real_name>')
    ..writeln('  <source>k-v</source>');
  for (final d in list) {
    final p = [
      d.t.toStringAsFixed(5),
      d.mode,
      d.size,
      d.color,
      d.ctime,
      d.pool,
      _xmlEsc(d.midHash),
      _xmlEsc(d.id),
      d.weight,
    ].join(',');
    b.writeln('  <d p="$p">${_xmlEsc(d.text)}</d>');
  }
  b.writeln('</i>');
  return b.toString();
}

// ---------------- ASS ----------------

/// 转 ASS 的参数
class AssOpts {
  final int width;
  final int height;
  final double area; // 滚动弹幕占屏幕上方多少（0~1）
  final double opacity; // 0~1
  final double scrollSec; // 滚动弹幕从右到左要几秒
  final double fixedSec; // 顶部 / 底部弹幕停几秒
  final double fontScale; // 字号倍率
  final String font;
  final bool dropOverflow; // 行都满了时丢掉（false = 叠在最快空出来的那行）

  const AssOpts({
    this.width = 1920,
    this.height = 1080,
    this.area = 0.75,
    this.opacity = 0.8,
    this.scrollSec = 10,
    this.fixedSec = 5,
    this.fontScale = 1,
    this.font = 'sans-serif',
    this.dropOverflow = false,
  });

  /// B站 字号 → 像素（按 1080P 画布，25 号 ≈ 38px，和网页播放器观感差不多）
  double px(int size) => size * height / 1080 * 1.5 * fontScale;
}

/// 估一行字有多宽（中日韩按一个字宽，英文数字按半个多一点）
double textWidth(String s, double px) {
  var w = 0.0;
  for (final r in s.runes) {
    w += r >= 0x2e80 ? px : (r == 0x20 ? px * 0.35 : px * 0.58);
  }
  return w;
}

String assTime(double s) {
  final cs = (max(0.0, s) * 100).round();
  String two(int x) => x.toString().padLeft(2, '0');
  final h = cs ~/ 360000, m = cs % 360000 ~/ 6000, sec = cs % 6000 ~/ 100;
  return '$h:${two(m)}:${two(sec)}.${two(cs % 100)}';
}

/// 弹幕文字 → ASS 安全文字（花括号、反斜杠会被当成特效代码）
String assText(String s) => s
    .trim()
    .replaceAll('\\', '＼')
    .replaceAll('{', '｛')
    .replaceAll('}', '｝')
    .replaceAll(RegExp(r'\r\n|\r|\n'), r'\N');

String _assColor(int rgb) {
  final r = (rgb >> 16) & 0xff, g = (rgb >> 8) & 0xff, b = rgb & 0xff;
  String h(int x) => x.toRadixString(16).padLeft(2, '0').toUpperCase();
  return '&H${h(b)}${h(g)}${h(r)}&';
}

class _Lane {
  double freeAt = -1e9; // 顶 / 底：这一行什么时候空出来
  double tailIn = -1e9; // 滚动：上一条整条进场的时刻
  double leaveAt = -1e9; // 滚动：上一条尾巴离开左边的时刻
  double speed = 0;
}

/// 弹幕 → ASS 字幕全文
String dmToAss(
  List<Dm> input, {
  AssOpts o = const AssOpts(),
  String title = '',
}) {
  final list = input.where((d) => d.isText && d.text.trim().isNotEmpty).toList()
    ..sort((a, b) => a.t.compareTo(b.t));
  final sw = o.width.toDouble(), sh = o.height.toDouble();
  final basePx = o.px(25);
  final laneH = basePx + 4;
  final rowsScroll = max(1, (sh * o.area.clamp(0.1, 1.0) / laneH).floor());
  final rowsFixed = max(1, (sh / laneH).floor());
  final scroll = List.generate(rowsScroll, (_) => _Lane());
  final top = List.generate(rowsFixed, (_) => _Lane());
  final bottom = List.generate(rowsFixed, (_) => _Lane());
  final alpha = ((1 - o.opacity.clamp(0.0, 1.0)) * 255)
      .round()
      .toRadixString(16)
      .padLeft(2, '0');

  final b = StringBuffer()
    ..writeln('[Script Info]')
    ..writeln('; 由 喵载 从 B站 弹幕生成')
    ..writeln('Title: ${title.isEmpty ? 'Danmaku' : assText(title)}')
    ..writeln('ScriptType: v4.00+')
    ..writeln('WrapStyle: 2')
    ..writeln('ScaledBorderAndShadow: yes')
    ..writeln('PlayResX: ${o.width}')
    ..writeln('PlayResY: ${o.height}')
    ..writeln()
    ..writeln('[V4+ Styles]')
    ..writeln(
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, '
      'Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, '
      'Shadow, Alignment, MarginL, MarginR, MarginV, Encoding',
    )
    ..writeln(
      'Style: Danmaku,${o.font},${basePx.round()},&H${alpha}FFFFFF,&H${alpha}FFFFFF,'
      '&H${alpha}000000,&H${alpha}000000,1,0,0,0,100,100,0,0,1,1.5,0,7,0,0,0,1',
    )
    ..writeln()
    ..writeln('[Events]')
    ..writeln(
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text',
    );

  int pickFixed(List<_Lane> lanes, double t) {
    for (var i = 0; i < lanes.length; i++) {
      if (lanes[i].freeAt <= t) return i;
    }
    if (o.dropOverflow) return -1;
    var best = 0;
    for (var i = 1; i < lanes.length; i++) {
      if (lanes[i].freeAt < lanes[best].freeAt) best = i;
    }
    return best;
  }

  int pickScroll(double t, double w, double speed) {
    for (var i = 0; i < scroll.length; i++) {
      final l = scroll[i];
      if (l.tailIn > t) continue; // 上一条还没整条进场
      // 新的跑得更快：到左边之前不能追上上一条的尾巴
      if (speed > l.speed && t + sw / speed < l.leaveAt) continue;
      return i;
    }
    if (o.dropOverflow) return -1;
    var best = 0;
    for (var i = 1; i < scroll.length; i++) {
      if (scroll[i].tailIn < scroll[best].tailIn) best = i;
    }
    return best;
  }

  for (final d in list) {
    final text = assText(d.text);
    final px = o.px(d.size);
    final w = textWidth(d.text.trim(), px);
    final style = StringBuffer();
    if (d.size != 25) style.write('\\fs${px.round()}');
    if (d.color != 0xffffff) {
      style.write('\\c${_assColor(d.color)}');
      // 深色弹幕描白边，不然黑底上看不见
      final lum =
          ((d.color >> 16) & 0xff) * 0.299 +
          ((d.color >> 8) & 0xff) * 0.587 +
          (d.color & 0xff) * 0.114;
      if (lum < 60) style.write('\\3c&HFFFFFF&');
    }
    if (d.isScroll || d.isReverse) {
      final speed = (sw + w) / o.scrollSec;
      final lane = pickScroll(d.t, w, speed);
      if (lane < 0) continue;
      final l = scroll[lane]
        ..tailIn = d.t + w / speed
        ..leaveAt = d.t + o.scrollSec
        ..speed = speed;
      final y = (lane * laneH).round();
      final from = d.isReverse ? -w : sw, to = d.isReverse ? sw : -w;
      b.writeln(
        'Dialogue: 2,${assTime(d.t)},${assTime(l.leaveAt)},Danmaku,,0,0,0,,'
        '{\\move(${from.round()},$y,${to.round()},$y)$style}$text',
      );
    } else {
      final lanes = d.isTop ? top : bottom;
      final end = d.t + o.fixedSec;
      final lane = pickFixed(lanes, d.t);
      if (lane < 0) continue;
      lanes[lane].freeAt = end;
      final pos = d.isTop
          ? '\\an8\\pos(${(sw / 2).round()},${(lane * laneH).round()})'
          : '\\an2\\pos(${(sw / 2).round()},${(sh - lane * laneH).round()})';
      b.writeln(
        'Dialogue: 3,${assTime(d.t)},${assTime(end)},Danmaku,,0,0,0,,{$pos$style}$text',
      );
    }
  }
  return b.toString();
}
