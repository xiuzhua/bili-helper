// v1.5：只下载视频的其中一段。B站 的 DASH 流是「初始化段 + sidx 索引 + 一个个分片」，
// 先只下开头的初始化段和索引，从索引里算出要的那段在哪几个字节，只下这几片，
// 再用 FFmpeg 从最近的关键帧剪出来（不重新编码，画质不变）。拿不到索引时退回整个下完再剪。
// 思路参考 link-downloader 的「只下载其中一段」，代码是自己写的。
import 'dart:typed_data';

/// 取流接口里一条 DASH 流的 SegmentBase：初始化段到哪个字节、索引在哪几个字节
class SegBase {
  final int initEnd;
  final int indexStart;
  final int indexEnd;
  const SegBase(this.initEnd, this.indexStart, this.indexEnd);

  /// 认 segment_base {initialization, index_range} 和 SegmentBase {Initialization, indexRange} 两种写法
  static SegBase? of(Object? m) {
    if (m is! Map) return null;
    final sb = m['segment_base'] ?? m['SegmentBase'];
    if (sb is! Map) return null;
    (int, int)? range(Object? s) {
      final r = RegExp(r'^(\d+)-(\d+)$').firstMatch('${s ?? ''}'.trim());
      if (r == null) return null;
      final a = int.parse(r.group(1)!), b = int.parse(r.group(2)!);
      return b >= a ? (a, b) : null;
    }

    final init = range(sb['initialization'] ?? sb['Initialization']);
    final idx = range(sb['index_range'] ?? sb['indexRange']);
    if (init == null || idx == null || idx.$1 <= init.$2) return null;
    return SegBase(init.$2, idx.$1, idx.$2);
  }
}

class SidxRef {
  /// 这一片从文件第几个字节开始、多大
  final int offset;
  final int size;

  /// 这一片从第几秒开始、多长
  final double start;
  final double dur;
  const SidxRef(this.offset, this.size, this.start, this.dur);
  double get end => start + dur;
}

/// 读 sidx 盒子。[bytes] 是索引那几个字节（从盒子头开始），[boxAt] 是它在文件里的位置。
/// 分片的字节位置 = 索引盒子结束的地方 + first_offset，往后一片接一片
List<SidxRef> parseSidx(Uint8List bytes, int boxAt) {
  final d = ByteData.sublistView(bytes);
  var p = 0;
  var size = d.getUint32(p);
  final type = String.fromCharCodes(bytes.sublist(4, 8));
  if (type != 'sidx') throw const FormatException('不是 sidx');
  p = 8;
  if (size == 1) {
    size = d.getUint64(p);
    p += 8;
  }
  final ver = d.getUint8(p);
  p += 4; // version + flags
  p += 4; // reference_ID
  final timescale = d.getUint32(p);
  p += 4;
  int ept, firstOff;
  if (ver == 0) {
    ept = d.getUint32(p);
    firstOff = d.getUint32(p + 4);
    p += 8;
  } else {
    ept = d.getUint64(p);
    firstOff = d.getUint64(p + 8);
    p += 16;
  }
  p += 2; // reserved
  final count = d.getUint16(p);
  p += 2;
  if (timescale == 0) throw const FormatException('sidx 的 timescale 是 0');
  var off = boxAt + size + firstOff;
  var t = ept;
  final out = <SidxRef>[];
  for (var i = 0; i < count; i++) {
    final a = d.getUint32(p);
    final dur = d.getUint32(p + 4);
    p += 12;
    final refSize = a & 0x7fffffff;
    out.add(SidxRef(off, refSize, t / timescale, dur / timescale));
    off += refSize;
    t += dur;
  }
  return out;
}

/// 要 [from]～[to] 秒的话，要下哪几个字节（含头含尾），这段从第几秒开始
(int, int, double)? clipRange(List<SidxRef> refs, double from, double to) {
  if (refs.isEmpty || to <= from) return null;
  var first = refs.lastIndexWhere((r) => r.start <= from + 0.001);
  if (first < 0) first = 0;
  var last = refs.indexWhere((r) => r.end >= to - 0.001);
  if (last < 0) last = refs.length - 1;
  if (last < first) last = first;
  final a = refs[first], b = refs[last];
  return (a.offset, b.offset + b.size - 1, a.start);
}

/// FFmpeg：两个只含这一段的文件剪成一个 MP4（不重新编码）。
/// [vStart] / [aStart] 是下下来的那几片从第几秒开始（-ss 是相对文件开头算的）
List<String> clipArgs({
  required String video,
  String? audio,
  required double vStart,
  double aStart = 0,
  required double from,
  required double to,
  required String out,
  bool hvc1 = false,
}) {
  String s(double x) => (x < 0 ? 0 : x).toStringAsFixed(3);
  return [
    '-y',
    '-ss',
    s(from - vStart),
    '-to',
    s(to - vStart),
    '-i',
    video,
    if (audio != null) ...[
      '-ss',
      s(from - aStart),
      '-to',
      s(to - aStart),
      '-i',
      audio,
    ],
    '-map',
    '0:v:0',
    if (audio != null) ...['-map', '1:a:0'],
    '-c',
    'copy',
    if (hvc1) ...['-tag:v:0', 'hvc1'], // iPhone 只认这种标法
    '-avoid_negative_ts',
    'make_zero',
    '-movflags',
    '+faststart',
    out,
  ];
}

/// 「12:30」「1:02:03」→ 秒；看不懂返回 null
double? parseClock(String t) {
  final p = t.trim().split(':');
  if (p.isEmpty || p.length > 3) return null;
  var s = 0.0;
  for (final x in p) {
    final v = double.tryParse(x.trim());
    if (v == null || v < 0) return null;
    s = s * 60 + v;
  }
  return s;
}

/// 秒 → 「12:30」「1:02:03」
String clockOf(double sec) {
  final s = sec.round();
  String two(int x) => '$x'.padLeft(2, '0');
  if (s >= 3600) return '${s ~/ 3600}:${two(s % 3600 ~/ 60)}:${two(s % 60)}';
  return '${s ~/ 60}:${two(s % 60)}';
}

/// 文件名后面的「 [12m30s-15m00s]」
String clipTag(double from, double to) {
  String f(double x) {
    final s = x.round();
    return s >= 3600
        ? '${s ~/ 3600}h${'${s % 3600 ~/ 60}'.padLeft(2, '0')}m${'${s % 60}'.padLeft(2, '0')}s'
        : '${s ~/ 60}m${'${s % 60}'.padLeft(2, '0')}s';
  }

  return ' [${f(from)}-${f(to)}]';
}

/// 剪出来的片段对不对：空文件、比要的短太多都算失败（开头对齐关键帧，会比要的长几秒，不算错）
String? clipProblem({required int size, double? outSec, required double want}) {
  if (size <= 0) return '剪出的文件是空的';
  if (outSec == null || want < 5) return null;
  if (outSec < want * 0.8 - 2) {
    return '剪出的片段不完整（${outSec.round()} 秒，要的是 ${want.round()} 秒）';
  }
  return null;
}

/// AI 挑的一段
class ClipIdea {
  final double from;
  final double to;
  final String title;
  final String why;
  const ClipIdea(this.from, this.to, this.title, this.why);
}

/// 「[03:20-05:10] 名字｜为什么」→ 片段；时间看不懂、倒过来、超出 [duration] 的扔掉，按开头排好
List<ClipIdea> parseClipIdeas(String text, {double duration = 0}) {
  final re = RegExp(
    r'^\s*(?:[-*•]|\d+[.、])?\s*\[?\s*(\d{1,2}:\d{2}(?::\d{2})?)\s*[-–—~～至到]+\s*(\d{1,2}:\d{2}(?::\d{2})?)\s*\]?\s*[：:\-–]?\s*([^｜|]+?)\s*(?:[｜|]\s*(.*))?$',
  );
  final out = <ClipIdea>[];
  for (final raw in text.split('\n')) {
    final m = re.firstMatch(raw.trim());
    if (m == null) continue;
    var a = parseClock(m[1]!), b = parseClock(m[2]!);
    if (a == null || b == null || b <= a) continue;
    if (duration > 0) {
      if (a >= duration) continue;
      if (b > duration) b = duration;
    }
    if (out.any((c) => c.from == a)) continue;
    out.add(ClipIdea(a, b, m[3]!.trim(), (m[4] ?? '').trim()));
  }
  out.sort((x, y) => x.from.compareTo(y.from));
  return out;
}
