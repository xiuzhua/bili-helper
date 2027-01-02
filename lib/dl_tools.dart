// v1.3：下载记录的批量重命名、批量转 MP3。只改你勾选的文件，改完同步更新下载记录。
import 'dart:io';

import 'batch.dart';
import 'dl_rules.dart';
import 'ff.dart';
import 'local_songs.dart';
import 'plat.dart';
import 'store.dart';

/// 按格式生成新文件名（不含扩展名）。可用 {up} {title} {date} {label} {n}
String renameFor(String pattern, DlRecord r, int n) {
  final d = DateTime.fromMillisecondsSinceEpoch(r.ts);
  String two(int x) => x.toString().padLeft(2, '0');
  final s = pattern
      .replaceAll('{up}', r.upName)
      .replaceAll('{title}', r.title)
      .replaceAll('{date}', '${d.year}${two(d.month)}${two(d.day)}')
      .replaceAll('{label}', r.label)
      .replaceAll('{n}', n.toString().padLeft(2, '0'));
  var out = Batch.safeName(s.trim(), maxLen: 120);
  if (Plat.ios) out = cutBytes(out, 220).trim(); // 一个名字最多 255 个字节
  return out.isEmpty ? 'file$n' : out;
}

String _ext(String p) {
  final name = p.split(RegExp(r'[\\/]')).last;
  final i = name.lastIndexOf('.');
  return i > 0 ? name.substring(i) : '';
}

String _dir(String p) {
  final i = p.lastIndexOf(RegExp(r'[\\/]'));
  return i < 0 ? '' : p.substring(0, i + 1);
}

/// 不覆盖已有文件：重名时加 (2)(3)…
String freePath(
  String dir,
  String base,
  String ext, [
  bool Function(String)? exists,
]) {
  final ex = exists ?? (p) => File(p).existsSync();
  var p = '$dir$base$ext';
  for (var i = 2; ex(p); i++) {
    p = '$dir$base ($i)$ext';
  }
  return p;
}

class DlTools {
  /// 返回 (改成功个数, 失败个数)。用户自己的歌不改名，不算失败
  static Future<(int, int)> rename(List<DlRecord> rs, String pattern) async {
    var ok = 0, bad = 0;
    final mine = await LocalSongs.I.keep([for (final r in rs) ...r.paths]);
    final changed = <String, List<String>>{};
    for (var i = 0; i < rs.length; i++) {
      final r = rs[i];
      final base = renameFor(pattern, r, i + 1);
      final np = <String>[];
      for (final p in r.paths) {
        final ext = _ext(p);
        // 同一条记录里有多个文件（字幕、封面）时，扩展名不同就不会撞名
        final target = freePath(_dir(p), base, ext);
        try {
          if (target == p || mine.contains(p)) {
            np.add(p);
            continue;
          }
          await File(p).rename(target);
          np.add(target);
          ok++;
        } catch (_) {
          np.add(p);
          bad++;
        }
      }
      changed[r.id] = np;
    }
    await Store.I.setDlPaths(changed);
    return (ok, bad);
  }

  /// 把视频转成 MP3（原文件保留），新文件记成一条 MP3 记录
  static Future<(int, int)> toMp3(
    List<DlRecord> rs, {
    void Function(String)? onMsg,
  }) async {
    var ok = 0, bad = 0;
    final vids = [
      for (final r in rs)
        for (final p in r.paths)
          if (RegExp(
            r'\.(mp4|mkv|flv|m4a|webm|mov)$',
            caseSensitive: false,
          ).hasMatch(p))
            (r, p),
    ];
    for (var i = 0; i < vids.length; i++) {
      final (r, p) = vids[i];
      onMsg?.call('正在转 ${i + 1}/${vids.length}：${r.title}');
      final base = p.substring(_dir(p).length, p.length - _ext(p).length);
      final out = freePath(_dir(p), base, '.mp3');
      try {
        final t = await Ff.start([
          '-y',
          '-i',
          p,
          '-vn',
          '-c:a',
          'libmp3lame',
          '-q:a',
          '2',
          out,
        ]);
        final res = await t.done;
        if (res.ok && File(out).existsSync()) {
          ok++;
          await Store.I.addDlRecord(
            DlRecord(
              id: 'mp3_${DateTime.now().microsecondsSinceEpoch}',
              kind: 'mp3',
              title: r.title,
              upName: r.upName,
              cover: r.cover,
              label: '转换',
              paths: [out],
              ts: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        } else {
          bad++;
          try {
            File(out).deleteSync();
          } catch (_) {}
        }
      } catch (_) {
        bad++;
      }
    }
    return (ok, bad);
  }
}
