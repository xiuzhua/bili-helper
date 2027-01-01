// v1.3.0：听音频时显示歌词。歌词从这几个地方找（按顺序）：
//  1. 你手动导入的 .lrc / .srt（会复制一份到 App 自己的目录）
//  2. 本地音频旁边同名的 .lrc / .srt（比如一起下载的字幕）
//  3. 在线听 B站 视频时，用它的 CC / AI 字幕
// 需求来自 BBPlayer#161 #114，LRC 格式照通行写法解析（代码是自己写的）。
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart';
import 'ios_home.dart';
import 'keep.dart';
import 'media.dart';
import 'store.dart';

typedef LyricLine = ({Duration at, String text});

final _tag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');

/// 解析 LRC：一行可以有多个时间标签；支持 [offset:+500]；[ti:] 这类信息行跳过
List<LyricLine> parseLrc(String text) {
  var offset = 0;
  final out = <LyricLine>[];
  for (final raw in const LineSplitter().convert(text)) {
    final l = raw.trim();
    final off = RegExp(
      r'^\[offset:\s*([+-]?\d+)\s*\]',
      caseSensitive: false,
    ).firstMatch(l);
    if (off != null) {
      offset = int.parse(off[1]!);
      continue;
    }
    final tags = _tag.allMatches(l).toList();
    if (tags.isEmpty) continue;
    final words = l.substring(tags.last.end).trim();
    for (final m in tags) {
      final frac = m[3] ?? '0';
      final ms = switch (frac.length) {
        1 => int.parse(frac) * 100,
        2 => int.parse(frac) * 10,
        _ => int.parse(frac),
      };
      final at = Duration(
        minutes: int.parse(m[1]!),
        seconds: int.parse(m[2]!),
        milliseconds: ms,
      );
      // LRC 规定 offset 为正表示歌词提前
      final t = at - Duration(milliseconds: offset);
      out.add((at: t.isNegative ? Duration.zero : t, text: words));
    }
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

/// 解析 SRT（用开始时间）
List<LyricLine> parseSrt(String text) {
  final out = <LyricLine>[];
  final re = RegExp(r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->');
  final blocks = text.replaceAll('\r', '').split(RegExp(r'\n\s*\n'));
  for (final b in blocks) {
    final lines = b.trim().split('\n');
    final i = lines.indexWhere(re.hasMatch);
    if (i < 0) continue;
    final m = re.firstMatch(lines[i])!;
    final at = Duration(
      hours: int.parse(m[1]!),
      minutes: int.parse(m[2]!),
      seconds: int.parse(m[3]!),
      milliseconds: int.parse(m[4]!.padRight(3, '0')),
    );
    final words = lines.skip(i + 1).join(' ').trim();
    if (words.isNotEmpty) out.add((at: at, text: words));
  }
  out.sort((a, b) => a.at.compareTo(b.at));
  return out;
}

/// 按扩展名 / 内容自动认
List<LyricLine> parseLyrics(String text) {
  final lrc = parseLrc(text);
  return lrc.isNotEmpty ? lrc : parseSrt(text);
}

List<LyricLine> lyricsFromSubs(List<SubLine> subs) => [
  for (final s in subs)
    (at: Duration(milliseconds: (s.from * 1000).round()), text: s.text),
];

/// 现在该亮第几句（还没到第一句 = -1）
int lyricIndexAt(List<LyricLine> lines, Duration pos) {
  var lo = 0, hi = lines.length - 1, ans = -1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    if (lines[mid].at <= pos) {
      ans = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return ans;
}

/// 本地音频旁边可能的歌词文件
List<String> sideLyricPaths(String audioPath) {
  final dot = audioPath.lastIndexOf('.');
  final stem = dot > audioPath.lastIndexOf('/')
      ? audioPath.substring(0, dot)
      : audioPath;
  return ['$stem.lrc', '$stem.srt'];
}

class Lyrics {
  // iPhone 上本地歌的路径里有一串编号，每次更新、重签都会换：先去掉再算，不然导入的歌词就找不到了
  static String _key(AudioEntry e) => sha1
      .convert(utf8.encode(IosHome.swap(e.id, '')))
      .toString()
      .substring(0, 16);

  static Map<String, String> _map() =>
      Keep.map('lrcMap', (j) => j is String ? j : null);

  /// 导入一份歌词给这首（复制进 App 目录），返回解析出的句数
  static Future<int> import(AudioEntry e, List<int> bytes, String name) async {
    final text = utf8.decode(bytes, allowMalformed: true);
    final lines = parseLyrics(text);
    if (lines.isEmpty) throw const FormatException('没认出歌词（要 .lrc 或 .srt）');
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/lyrics',
    );
    await dir.create(recursive: true);
    final f = File('${dir.path}/${_key(e)}.lrc');
    await f.writeAsString(text);
    final m = _map()..[_key(e)] = f.path;
    await Store.I.setStr('lrcMap', jsonEncode(m));
    return lines.length;
  }

  static Future<void> forget(AudioEntry e) async {
    final m = _map();
    final p = m.remove(_key(e));
    if (p != null) {
      try {
        await File(p).delete();
      } catch (_) {}
    }
    await Store.I.setStr('lrcMap', jsonEncode(m));
  }

  static bool imported(AudioEntry e) => _map().containsKey(_key(e));

  /// 找这首的歌词；返回 (歌词, 从哪来的)，没有返回空列表
  static Future<(List<LyricLine>, String)> load(AudioEntry e) async {
    final mine = _map()[_key(e)];
    if (mine != null && await File(mine).exists()) {
      return (parseLyrics(await File(mine).readAsString()), '导入的歌词');
    }
    if (e.path.isNotEmpty) {
      for (final p in sideLyricPaths(e.path)) {
        final f = File(p);
        if (await f.exists()) {
          final l = parseLyrics(await f.readAsString());
          if (l.isNotEmpty) return (l, '同名的 ${p.split('.').last} 文件');
        }
      }
    }
    if (e.bvid.isNotEmpty && e.cid > 0) {
      try {
        final tracks = await BiliApi.I.subtitles(e.bvid, e.cid);
        if (tracks.isNotEmpty) {
          final subs = await BiliApi.I.subtitleBody(tracks.first.url);
          if (subs.isNotEmpty) {
            return (
              lyricsFromSubs(subs),
              tracks.first.ai ? 'B站 AI 字幕' : 'B站 字幕',
            );
          }
        }
      } catch (_) {}
    }
    return (const <LyricLine>[], '');
  }
}
