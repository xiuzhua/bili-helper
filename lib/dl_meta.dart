// 下载附加信息：章节（UP 分的段落）、写进视频的元数据、媒体库 NFO、FFmpeg 封装参数。
// 都是纯函数，方便测试；真正下载 / 调 FFmpeg 在 batch.dart。

/// 一个章节（秒）
class Chapter {
  final double from;
  final double to;
  final String title;
  const Chapter(this.from, this.to, this.title);
}

/// player/wbi/v2 的 view_points → 章节。type 2 才是 UP 手动分的章节；按时间排好、去掉坏数据。
/// [duration] 已知时长（秒）时，最后一段到不了结尾就补到结尾
List<Chapter> parseViewPoints(List<dynamic> raw, {double duration = 0}) {
  final out = <Chapter>[];
  for (final e in raw.whereType<Map>()) {
    final type = e['type'];
    if (type != null && '$type' != '2') continue;
    final from = (e['from'] as num?)?.toDouble() ?? -1;
    final to = (e['to'] as num?)?.toDouble() ?? -1;
    final title = '${e['content'] ?? ''}'.trim();
    if (from < 0 || to <= from || title.isEmpty) continue;
    out.add(Chapter(from, to, title));
  }
  out.sort((a, b) => a.from.compareTo(b.from));
  // 相邻章节不能重叠
  for (var i = 0; i < out.length - 1; i++) {
    if (out[i].to > out[i + 1].from) {
      out[i] = Chapter(out[i].from, out[i + 1].from, out[i].title);
    }
  }
  out.removeWhere((c) => c.to <= c.from);
  if (duration > 0 &&
      out.isNotEmpty &&
      out.last.to < duration &&
      duration - out.last.to < 30) {
    final l = out.removeLast();
    out.add(Chapter(l.from, duration, l.title));
  }
  return out;
}

/// FFmpeg ffmetadata 里的特殊字符要加反斜杠
String ffEsc(String s) => s.replaceAllMapped(
  RegExp(r'[=;#\\\n]'),
  (m) => m[0] == '\n' ? '\\\n' : '\\${m[0]}',
);

/// 生成 ffmetadata 文件内容：标题 / 作者 / 简介链接 + 章节
String ffMetadata({
  String title = '',
  String artist = '',
  String comment = '',
  String date = '',
  List<Chapter> chapters = const [],
}) {
  final b = StringBuffer()..writeln(';FFMETADATA1');
  if (title.isNotEmpty) b.writeln('title=${ffEsc(title)}');
  if (artist.isNotEmpty) b.writeln('artist=${ffEsc(artist)}');
  if (comment.isNotEmpty) b.writeln('comment=${ffEsc(comment)}');
  if (date.isNotEmpty) b.writeln('date=${ffEsc(date)}');
  for (final c in chapters) {
    b
      ..writeln('[CHAPTER]')
      ..writeln('TIMEBASE=1/1000')
      ..writeln('START=${(c.from * 1000).round()}')
      ..writeln('END=${(c.to * 1000).round()}')
      ..writeln('title=${ffEsc(c.title)}');
  }
  return b.toString();
}

// ---------------- NFO（Jellyfin / Emby / Kodi 刮削） ----------------

String _x(String s) => s
    .replaceAll(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f]'), '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _day(DateTime d) =>
    '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// 一个视频（或一个分P）的 NFO 信息
class NfoInfo {
  final String title;
  final String bvid;
  final int page; // 分P 序号，0 = 不分P
  final String plot;
  final String upName;
  final int upMid;
  final String upFace;
  final String cover;
  final String genre; // 分区
  final List<String> tags;
  final String season; // 所属合集
  final DateTime? pub;
  final int durationSec;

  const NfoInfo({
    required this.title,
    required this.bvid,
    this.page = 0,
    this.plot = '',
    this.upName = '',
    this.upMid = 0,
    this.upFace = '',
    this.cover = '',
    this.genre = '',
    this.tags = const [],
    this.season = '',
    this.pub,
    this.durationSec = 0,
  });

  String get url =>
      'https://www.bilibili.com/video/$bvid${page > 1 ? '?p=$page' : ''}';
}

/// movie 格式的 NFO（Jellyfin、Emby、Kodi 都认；放在视频旁边、和视频同名）
String buildNfo(NfoInfo n, {DateTime? added}) {
  final b = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..writeln('<movie>')
    ..writeln('  <title>${_x(n.title)}</title>')
    ..writeln('  <originaltitle>${_x(n.title)}</originaltitle>');
  final plot = [
    if (n.plot.trim().isNotEmpty) n.plot.trim(),
    n.url,
  ].join('\n\n');
  b
    ..writeln('  <plot>${_x(plot)}</plot>')
    ..writeln('  <outline>${_x(n.plot.trim().split('\n').first)}</outline>');
  if (n.durationSec > 0)
    b.writeln('  <runtime>${(n.durationSec / 60).ceil()}</runtime>');
  final p = n.pub;
  if (p != null) {
    b
      ..writeln('  <premiered>${_day(p)}</premiered>')
      ..writeln('  <releasedate>${_day(p)}</releasedate>')
      ..writeln('  <aired>${_day(p)}</aired>')
      ..writeln('  <year>${p.year}</year>');
  }
  b.writeln('  <studio>bilibili</studio>');
  if (n.upName.isNotEmpty) {
    b
      ..writeln('  <director>${_x(n.upName)}</director>')
      ..writeln('  <credits>${_x(n.upName)}</credits>');
  }
  if (n.genre.isNotEmpty) b.writeln('  <genre>${_x(n.genre)}</genre>');
  for (final t in n.tags.where((t) => t.trim().isNotEmpty).take(20)) {
    b.writeln('  <tag>${_x(t.trim())}</tag>');
  }
  if (n.season.isNotEmpty) {
    b
      ..writeln('  <set>')
      ..writeln('    <name>${_x(n.season)}</name>')
      ..writeln('  </set>');
  }
  b.writeln(
    '  <uniqueid type="bilibili" default="true">${_x(n.bvid)}</uniqueid>',
  );
  if (n.cover.isNotEmpty)
    b.writeln('  <thumb aspect="poster">${_x(n.cover)}</thumb>');
  if (n.upName.isNotEmpty) {
    b
      ..writeln('  <actor>')
      ..writeln('    <name>${_x(n.upName)}</name>')
      ..writeln('    <role>UP主</role>');
    if (n.upFace.isNotEmpty) b.writeln('    <thumb>${_x(n.upFace)}</thumb>');
    if (n.upMid > 0)
      b.writeln('    <profile>https://space.bilibili.com/${n.upMid}</profile>');
    b.writeln('  </actor>');
  }
  if (added != null) {
    String two(int x) => '$x'.padLeft(2, '0');
    b.writeln(
      '  <dateadded>${_day(added)} ${two(added.hour)}:${two(added.minute)}:${two(added.second)}</dateadded>',
    );
  }
  b.writeln('</movie>');
  return b.toString();
}

// ---------------- FFmpeg 封装参数 ----------------

class MuxAudio {
  final String path;
  final String title;
  final bool isDefault;
  const MuxAudio(this.path, {this.title = '', this.isDefault = true});
}

class MuxSub {
  final String path; // .srt / .ass
  final String title;
  final String lang; // ISO 639-2，如 chi / eng
  final bool isDefault;
  const MuxSub(
    this.path, {
    this.title = '',
    this.lang = 'und',
    this.isDefault = false,
  });
}

/// 一次封装要放进去的东西
class MuxPlan {
  final String video;
  final List<MuxAudio> audios;
  final String out;
  final bool mkv;
  final bool flac; // MP4 里放 FLAC 要 -strict -2
  final String? meta; // ffmetadata 文件（标题 / 章节）
  final String? cover; // 封面图（jpg / png）
  final List<MuxSub> subs; // 只有 MKV 才放

  /// HEVC 标成 hvc1（iPhone 只认这种）。画面不是 HEVC 时不能开，FFmpeg 会报错
  final bool hvc1;

  const MuxPlan({
    required this.video,
    required this.out,
    this.audios = const [],
    this.mkv = false,
    this.flac = false,
    this.meta,
    this.cover,
    this.subs = const [],
    this.hvc1 = false,
  });

  bool get hasExtras => meta != null || cover != null || subs.isNotEmpty;

  /// 去掉封面 / 字幕 / 元数据，只留音视频（封装失败时退一步再试）
  MuxPlan plain({List<MuxAudio>? audios}) => MuxPlan(
    video: video,
    out: out,
    audios: audios ?? this.audios,
    mkv: mkv,
    flac: flac,
    hvc1: hvc1,
  );
}

String coverMime(String path) =>
    path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';

/// B站 字幕语言 → ISO 639-2（播放器按这个显示语言名）
String isoLang(String lan) {
  final l = lan.toLowerCase().replaceFirst('ai-', '');
  if (l.startsWith('zh')) return 'chi';
  if (l.startsWith('en')) return 'eng';
  if (l.startsWith('ja')) return 'jpn';
  if (l.startsWith('ko')) return 'kor';
  if (l.startsWith('es')) return 'spa';
  if (l.startsWith('fr')) return 'fre';
  if (l.startsWith('de')) return 'ger';
  if (l.startsWith('ru')) return 'rus';
  if (l.startsWith('ar')) return 'ara';
  if (l.startsWith('pt')) return 'por';
  return 'und';
}

/// 把 MuxPlan 变成 FFmpeg 参数（不含 -hide_banner / -loglevel，_ffmpeg 会加）。
/// 全程 -c copy，不重新编码
List<String> muxArgs(MuxPlan p) {
  final a = <String>['-y', '-i', p.video];
  var idx = 1;
  final audioIdx = <int>[];
  for (final x in p.audios) {
    a.addAll(['-i', x.path]);
    audioIdx.add(idx++);
  }
  int? metaIdx;
  if (p.meta != null) {
    a.addAll(['-i', p.meta!]);
    metaIdx = idx++;
  }
  final subs = p.mkv ? p.subs : const <MuxSub>[];
  final subIdx = <int>[];
  for (final s in subs) {
    a.addAll(['-i', s.path]);
    subIdx.add(idx++);
  }
  int? coverIdx;
  if (p.cover != null && !p.mkv) {
    a.addAll(['-i', p.cover!]);
    coverIdx = idx++;
  }

  a.addAll(['-map', '0:v:0']);
  for (final i in audioIdx) {
    a.addAll(['-map', '$i:a:0']);
  }
  for (final i in subIdx) {
    a.addAll(['-map', '$i:s:0']);
  }
  if (coverIdx != null) a.addAll(['-map', '$coverIdx:v:0']);
  if (metaIdx != null)
    a.addAll(['-map_metadata', '$metaIdx', '-map_chapters', '$metaIdx']);

  a.addAll(['-c', 'copy']);
  // 只标画面那条：封面图也算一条「视频」，一起标会出错
  if (p.hvc1 && !p.mkv) a.addAll(['-tag:v:0', 'hvc1']);
  if (p.flac && !p.mkv) a.addAll(['-strict', '-2']);

  if (p.audios.length > 1) {
    for (var i = 0; i < p.audios.length; i++) {
      a.addAll(['-disposition:a:$i', p.audios[i].isDefault ? 'default' : '0']);
    }
  }
  for (var i = 0; i < p.audios.length; i++) {
    if (p.audios[i].title.isNotEmpty)
      a.addAll(['-metadata:s:a:$i', 'title=${p.audios[i].title}']);
  }
  for (var i = 0; i < subs.length; i++) {
    a.addAll(['-metadata:s:s:$i', 'language=${subs[i].lang}']);
    if (subs[i].title.isNotEmpty)
      a.addAll(['-metadata:s:s:$i', 'title=${subs[i].title}']);
    a.addAll(['-disposition:s:$i', subs[i].isDefault ? 'default' : '0']);
  }
  if (coverIdx != null) a.addAll(['-disposition:v:1', 'attached_pic']);
  if (p.cover != null && p.mkv) {
    final ext = coverMime(p.cover!) == 'image/png' ? 'png' : 'jpg';
    a.addAll([
      '-attach',
      p.cover!,
      '-metadata:s:t',
      'mimetype=${coverMime(p.cover!)}',
      '-metadata:s:t',
      'filename=cover.$ext',
    ]);
  }
  if (!p.mkv) a.addAll(['-movflags', '+faststart']);
  a.add(p.out);
  return a;
}
