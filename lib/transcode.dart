// v1.2.0：音频转码的参数和进度 / 剩余时间计算（纯函数，方便测试）
//
// 老手机转几百分钟的 MP3 慢，主要慢在 LAME 编码（单线程）。这里能做的提速：
//  1. 直接存 M4A：B站 音轨本来就是 AAC，不重新编码，几秒就好（老 MP3 机可能放不了）
//  2. 快速编码：LAME 算法质量从默认档降到 7（-compression_level 7），同码率下快一截，听感几乎没差
//  3. 保持原采样率：不从 48kHz 重采样到 44.1kHz，省一道运算
//  4. 单声道：讲课 / 有声书够用，编码量减半
//  5. 分段并行：长音频切成几段同时编码再拼起来，多核手机快 2～4 倍（接缝处可能有极短停顿）
// 安卓没有 MP3 硬件编码器，硬件加速帮不上 MP3。

/// 一种转码要用到的设置
class AudioOpts {
  final int kbps;
  final bool fast;
  final bool keepRate;
  final bool mono;
  const AudioOpts({
    this.kbps = 192,
    this.fast = true,
    this.keepRate = false,
    this.mono = false,
  });
}

/// 转 MP3 的 FFmpeg 参数。ss / t 给了就只转这一段（分段并行用），段内不写 ID3 和 Xing 头，拼好后再统一写
List<String> mp3Args(
  String src,
  String out,
  AudioOpts o, {
  double? ss,
  double? t,
  Map<String, String> meta = const {},
}) {
  final seg = ss != null;
  return [
    '-y',
    if (seg) ...['-ss', secArg(ss)],
    if (t != null) ...['-t', secArg(t)],
    '-i', src,
    '-vn', '-sn', '-dn',
    '-map_metadata', '-1',
    '-c:a', 'libmp3lame',
    '-b:a', '${o.kbps}k', // 固定码率（CBR），老设备最稳
    if (o.fast) ...['-compression_level', '7'], // LAME -q 7：快，听感差别很小
    if (!o.keepRate) ...['-ar', '44100'], // 44.1kHz：所有 MP3 设备都支持
    '-ac', o.mono ? '1' : '2',
    if (seg) ...[
      '-write_xing',
      '0',
      '-id3v2_version',
      '0',
      '-write_id3v1',
      '0',
    ] else ...[
      '-id3v2_version', '3', // ID3v2.3：老设备认得，中文标题不乱码
      for (final e in meta.entries) ...['-metadata', '${e.key}=${e.value}'],
    ],
    out,
  ];
}

/// 把分段编码好的 MP3 拼起来（不重新编码），顺便写标签
List<String> concatArgs(
  String listFile,
  String out,
  Map<String, String> meta,
) => [
  '-y',
  '-f',
  'concat',
  '-safe',
  '0',
  '-i',
  listFile,
  '-c',
  'copy',
  '-id3v2_version',
  '3',
  for (final e in meta.entries) ...['-metadata', '${e.key}=${e.value}'],
  out,
];

/// concat 列表文件内容
String concatList(List<String> files) =>
    files.map((f) => "file '${f.replaceAll("'", r"'\''")}'").join('\n');

/// 直接存 M4A：AAC 原样封装，不重新编码
List<String> m4aArgs(String src, String out, Map<String, String> meta) => [
  '-y',
  '-i',
  src,
  '-vn',
  '-sn',
  '-dn',
  '-map_metadata',
  '-1',
  '-c:a',
  'copy',
  '-movflags',
  '+faststart',
  for (final e in meta.entries) ...['-metadata', '${e.key}=${e.value}'],
  out,
];

String secArg(double s) => s.toStringAsFixed(3);

/// 分几段并行：短于 10 分钟不分；其余按 CPU 核数，最多 4 段（老手机核多但内存小）
int autoParts(double totalSec, int cores, {bool enabled = true}) {
  if (!enabled || totalSec < 600) return 1;
  return cores.clamp(1, 4);
}

/// 平均切成 n 段：[(开始秒, 长度秒)]，最后一段不给长度（一直到结尾，免得掉尾巴）
List<(double, double?)> splitRanges(double total, int n) {
  if (n <= 1 || total <= 0) return [(0, null)];
  final len = total / n;
  return [for (var i = 0; i < n; i++) (i * len, i == n - 1 ? null : len)];
}

/// 「12:34」「1:02:03」→ 秒；看不懂返回 0
int durSec(String s) {
  final p = s.trim().split(':');
  if (p.isEmpty || p.length > 3) return 0;
  var t = 0;
  for (final x in p) {
    final n = int.tryParse(x.trim());
    if (n == null) return 0;
    t = t * 60 + n;
  }
  return t;
}

/// 秒 → 「3 分 20 秒」「1 小时 5 分」
String humanDur(double sec) {
  final s = sec.isFinite ? sec.round().clamp(0, 1 << 31) : 0;
  if (s < 60) return '$s 秒';
  final m = s ~/ 60;
  if (m < 60) return s % 60 == 0 || m >= 10 ? '$m 分钟' : '$m 分 ${s % 60} 秒';
  return '${m ~/ 60} 小时${m % 60 == 0 ? '' : ' ${m % 60} 分'}';
}

/// 转码进度：done / total 是已转 / 总共的音频秒数，wall 是已经花的真实秒数
class TranscodeProgress {
  final double done;
  final double total;
  final double wall;
  const TranscodeProgress(this.done, this.total, this.wall);

  double get ratio => total <= 0 ? 0 : (done / total).clamp(0, 1);

  /// 倍速（音频秒 / 真实秒），刚开始数据不稳返回 0
  double get speed => wall < 2 || done <= 0 ? 0 : done / wall;

  /// 剩余真实秒数；算不出来返回 null
  double? get left {
    final sp = speed;
    if (sp <= 0 || total <= 0) return null;
    return ((total - done) / sp).clamp(0, double.infinity);
  }

  /// 「转 MP3 45% · 还剩约 6 分钟 · 3.2 倍速」
  String text(String what, {double guessSpeed = 0}) {
    final pct = '${(ratio * 100).floor()}%';
    final l = left;
    if (l != null)
      return '$what $pct · 还剩约 ${humanDur(l)} · ${speed.toStringAsFixed(1)} 倍速';
    if (guessSpeed > 0 && total > 0)
      return '$what $pct · 预计 ${humanDur(total / guessSpeed)}';
    return '$what $pct';
  }
}

/// 开转之前的估计：按这台手机上次的速度
String? guessText(double totalSec, double speed) =>
    totalSec > 0 && speed > 0 ? '预计 ${humanDur(totalSec / speed)}' : null;
