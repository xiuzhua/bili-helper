// v1.4-C1：从下载目录找回「已下载」记录。
// 卸载重装、清了数据以后，下好的文件还在，但 App 里的记录没了。这里把下载目录扫一遍，
// 每个成品文件补一条记录：标题、UP、BV 号优先从旁边的 .nfo 读，其次读文件里写的元数据，最后看文件名。
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'dart:convert';

import 'batch.dart';
import 'dl_guard.dart';
import 'ff.dart';
import 'local_songs.dart';
import 'plat.dart';
import 'song_tags.dart';
import 'store.dart';
import 'win.dart';

/// 扫到的一个文件
class FoundFile {
  final String path;
  final int size;
  final DateTime modified;
  const FoundFile(this.path, this.size, this.modified);
}

/// 从文件旁边的 nfo / 文件里的元数据读到的信息
class FoundMeta {
  final String title;
  final String up;
  final String bvid;
  final String cover;
  const FoundMeta({
    this.title = '',
    this.up = '',
    this.bvid = '',
    this.cover = '',
  });
  bool get isEmpty => title.isEmpty && up.isEmpty && bvid.isEmpty;
}

/// 文件还在、里面又没有喵载记号的歌
Set<String> unmarkedSongs(List<String> paths) => {
  for (final p in paths)
    if (File(p).existsSync() && !DlRecover.songMark(p).$1) p,
};

class DlRecover {
  static const _video = {
    '.mp4',
    '.mkv',
    '.flv',
    '.webm',
    '.mov',
    '.m4v',
    '.ts',
  };
  static const _audio = {
    '.mp3',
    '.m4a',
    '.flac',
    '.opus',
    '.ogg',
    '.wav',
    '.aac',
  };
  static const _img = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.avif'};
  static const _sub = {'.srt', '.vtt', '.lrc', '.ass', '.ssa'};

  static String ext(String p) {
    final n = p.split(RegExp(r'[\\/]')).last;
    final i = n.lastIndexOf('.');
    return i <= 0 ? '' : n.substring(i).toLowerCase();
  }

  static String base(String p) {
    final n = p.split(RegExp(r'[\\/]')).last;
    final i = n.lastIndexOf('.');
    return i <= 0 ? n : n.substring(0, i);
  }

  static List<String> _dirs(String p) {
    final parts = p.split(RegExp(r'[\\/]'));
    return parts.length > 1 ? parts.sublist(0, parts.length - 1) : const [];
  }

  /// 按扩展名和所在文件夹判断是哪一类；null = 不是成品（临时文件、nfo、进度文件等）
  static String? kindOf(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    if (name.startsWith('.') ||
        name.contains('.part') ||
        name.startsWith('bili_probe_') ||
        name.endsWith('.tmp')) {
      return null;
    }
    final e = ext(path);
    final dirs = _dirs(path);
    bool inDir(String w) => dirs.any((d) => d.contains(w));
    if (_video.contains(e)) return 'video';
    if (_audio.contains(e)) return 'mp3';
    if (e == '.xml' || (e == '.ass' && inDir('弹幕'))) {
      return inDir('字幕') ? 'subtitle' : 'danmaku';
    }
    if (_sub.contains(e)) return 'subtitle';
    if (e == '.txt' && inDir('字幕')) return 'subtitle';
    if (_img.contains(e)) {
      if (inDir('头像')) return 'face';
      if (inDir('动态')) return 'dynImg';
      return 'cover';
    }
    return null;
  }

  static final _bv = RegExp(r'BV[0-9A-Za-z]{10}');

  /// 从文件名猜标题、UP、BV：去掉开头的「01 - 」编号和「[BV…]」，按命名方式拆「UP - 标题」
  static FoundMeta fromName(String path, {int naming = 1}) {
    var n = base(path);
    final bv = _bv.firstMatch(n)?.group(0) ?? '';
    n = n
        .replaceAll(RegExp(r'\s*\[BV[0-9A-Za-z]{10}\]\s*'), ' ')
        .replaceFirst(RegExp(r'^\d{2,4} - '), '')
        .replaceFirst(
          RegExp(r'\.(danmaku|zh-CN|zh-Hans|en|ai-zh|[a-z]{2}(-[A-Z]{2})?)$'),
          '',
        )
        .trim();
    var up = '';
    if (naming == 1) {
      final i = n.indexOf(' - ');
      if (i > 0 && i < n.length - 3) {
        up = n.substring(0, i).trim();
        n = n.substring(i + 3).trim();
      }
    }
    return FoundMeta(title: n.isEmpty ? base(path) : n, up: up, bvid: bv);
  }

  static String _tag(String xml, String t) {
    final m = RegExp('<$t>([\\s\\S]*?)</$t>').firstMatch(xml);
    return m == null ? '' : _unx(m.group(1)!.trim());
  }

  static String _unx(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');

  /// 读 App 下载时写的 .nfo
  static FoundMeta fromNfo(String xml) {
    final id = RegExp(r'<uniqueid[^>]*>([\s\S]*?)</uniqueid>').firstMatch(xml);
    final thumb = RegExp(r'<thumb[^>]*>([\s\S]*?)</thumb>').firstMatch(xml);
    return FoundMeta(
      title: _tag(xml, 'title'),
      up: _tag(xml, 'director'),
      bvid: id == null ? '' : _unx(id.group(1)!.trim()),
      cover: thumb == null ? '' : _unx(thumb.group(1)!.trim()),
    );
  }

  /// 读文件里写的元数据（title / artist / comment 里的视频链接）
  static FoundMeta fromTags(Map<String, String> t) {
    final link =
        '${t['comment'] ?? ''} ${t['description'] ?? ''} ${t['purl'] ?? ''}';
    return FoundMeta(
      title: t['title'] ?? '',
      up: t['artist'] ?? t['album_artist'] ?? '',
      bvid: _bv.firstMatch(link)?.group(0) ?? '',
    );
  }

  /// 几处来源合起来：前面的优先
  static FoundMeta merge(List<FoundMeta> l) {
    String pick(String Function(FoundMeta) f) =>
        l.map(f).firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');
    return FoundMeta(
      title: pick((m) => m.title),
      up: pick((m) => m.up),
      bvid: pick((m) => m.bvid),
      cover: pick((m) => m.cover),
    );
  }

  static String idOf(String path) =>
      'found_${sha1.convert(utf8.encode(path)).toString().substring(0, 16)}';

  /// 一首歌是不是喵载存的：下载、转换时写进去的专辑名，或者视频链接。
  /// 返回 (是喵载的, 标签里的专辑)。看不出来时是 (false, '')
  static (bool, String) songMark(String path) {
    // 还在网盘上的，一读就会整首下回来
    if (Win.cloudOnly(path)) return (false, '');
    final album = readSongTags(path).album;
    if (album == Batch.album) return (true, album);
    RandomAccessFile? f;
    try {
      f = File(path).openSync();
      final head = latin1.decode(f.readSync(131072));
      return (head.contains(RegExp(r'video/BV[0-9A-Za-z]{10}')), album);
    } catch (_) {
      return (false, album);
    } finally {
      f?.closeSync();
    }
  }

  static Map<String, (bool, String)> _marks(List<String> paths) => {
    for (final p in paths) p: songMark(p),
  };

  /// 下载目录里混着的、用户自己的歌：不能记成喵载下的，不然会跟着被改名、被删。
  /// 写着别的专辑的肯定不是；什么都没写的，在「本地歌」里扫到过的也不算
  static Future<Set<String>> theirSongs(List<String> paths) async {
    if (paths.isEmpty) return const {};
    await LocalSongs.I.load();
    final marks = await compute(_marks, paths);
    return {
      for (final MapEntry(key: p, value: (ours, album)) in marks.entries)
        if (!ours && (album.isNotEmpty || LocalSongs.I.info(p) != null)) p,
    };
  }

  /// 纯函数：扫到的文件 → 新记录（已经有记录的路径跳过）。
  /// [metaOf] 给出某个文件的已知信息（nfo、元数据），没有就只看文件名
  static List<DlRecord> build(
    List<FoundFile> files, {
    Set<String> known = const {},
    int naming = 1,
    Map<String, FoundMeta> metaOf = const {},
  }) {
    final out = <DlRecord>[];
    for (final f in files) {
      if (known.contains(f.path) || f.size <= 0) continue;
      final k = kindOf(f.path);
      if (k == null) continue;
      final m = merge([
        metaOf[f.path] ?? const FoundMeta(),
        fromName(f.path, naming: naming),
      ]);
      out.add(
        DlRecord(
          id: idOf(f.path),
          kind: k,
          title: m.title,
          upName: m.up,
          cover: m.cover,
          label: m.bvid.isEmpty ? '找回' : '找回 · ${m.bvid}',
          paths: [f.path],
          ts: f.modified.millisecondsSinceEpoch,
        ),
      );
    }
    out.sort((a, b) => b.ts.compareTo(a.ts));
    return out;
  }

  /// 要扫哪些文件夹：设了下载目录就扫它，没设就扫各类默认文件夹
  static Future<List<String>> roots() async {
    final st = Store.I;
    if (st.dlDir.isNotEmpty) return [st.dlDir];
    final out = <String>{};
    for (final k in const [
      JobKind.video,
      JobKind.mp3,
      JobKind.cover,
      JobKind.face,
      JobKind.subtitle,
      JobKind.danmaku,
      JobKind.dynImg,
    ]) {
      try {
        out.add(await Batch.destDir(k, beside: false));
      } catch (_) {}
    }
    return out.toList();
  }

  /// 列出文件夹里的文件（最多往下 [depth] 层，最多 [limit] 个）
  static Future<List<FoundFile>> list(
    List<String> roots, {
    int depth = 4,
    int limit = 5000,
  }) async {
    final out = <FoundFile>[];
    final seen = <String>{};
    Future<void> walk(Directory d, int left) async {
      if (out.length >= limit) return;
      try {
        await for (final e in d.list(followLinks: false)) {
          if (out.length >= limit) return;
          if (e is File) {
            if (!seen.add(e.path)) continue;
            try {
              final s = await e.stat();
              out.add(FoundFile(e.path, s.size, s.modified));
            } catch (_) {}
          } else if (e is Directory && left > 0) {
            final n = e.path.split(RegExp(r'[\\/]')).last;
            if (n.startsWith('.')) continue;
            await walk(e, left - 1);
          }
        }
      } catch (e) {
        DlGuard.warn('找回记录 读目录 ${d.path}', e);
      }
    }

    for (final r in roots) {
      final d = Directory(r);
      if (await d.exists()) await walk(d, depth);
    }
    return out;
  }

  /// 找回的结果：新加了几条；[seen] 一共看到几个文件；[blind] 目录在但一个文件都看不到（多半是没权限）
  static Future<({int added, int seen, bool blind})> run({
    void Function(String)? onStatus,
  }) async {
    final st = Store.I;
    final rs = await roots();
    onStatus?.call('在扫下载目录…');
    final files = await list(rs);
    var dirExists = false;
    for (final r in rs) {
      if (await Directory(r).exists()) dirExists = true;
    }
    final known = {for (final h in st.dlHistory) ...h.paths};
    final todo = [
      for (final f in files)
        if (!known.contains(f.path) && kindOf(f.path) != null && f.size > 0) f,
    ];
    final theirs = await theirSongs([
      for (final f in todo)
        if (kindOf(f.path) == 'mp3' && fromName(f.path).bvid.isEmpty) f.path,
    ]);
    todo.removeWhere((f) => theirs.contains(f.path));
    final meta = <String, FoundMeta>{};
    final byBase = <String, String>{};
    for (final f in files) {
      if (ext(f.path) == '.nfo') {
        byBase['${File(f.path).parent.path}/${base(f.path)}'] = f.path;
      }
    }
    var n = 0;
    for (final f in todo) {
      final k = kindOf(f.path);
      final parts = <FoundMeta>[];
      final nfo = byBase['${File(f.path).parent.path}/${base(f.path)}'];
      if (nfo != null) {
        try {
          parts.add(fromNfo(await File(nfo).readAsString()));
        } catch (_) {}
      }
      // 元数据只读视频和音频，最多 400 个，免得太慢
      if ((k == 'video' || k == 'mp3') &&
          n < 400 &&
          (parts.isEmpty || parts.first.bvid.isEmpty)) {
        n++;
        if (n % 20 == 0) onStatus?.call('在读文件信息… $n');
        final t = await Ff.tags(f.path);
        if (t.isNotEmpty) parts.add(fromTags(t));
      }
      if (parts.isNotEmpty) meta[f.path] = merge(parts);
    }
    final recs = build(todo, known: known, naming: st.dlNaming, metaOf: meta);
    if (recs.isNotEmpty) await st.addDlRecords(recs);
    return (
      added: recs.length,
      seen: files.length,
      blind: files.isEmpty && dirExists && !Plat.desktop && !Plat.ios,
    );
  }

  /// 重装后第一次打开：已下载是空的就悄悄找一次（不弹权限），只做一次
  static Future<int> autoOnce() async {
    final st = Store.I;
    if (st.flag('dlRecoverAuto')) return 0;
    await st.setFlag('dlRecoverAuto', true);
    if (st.dlHistory.isNotEmpty) return 0;
    try {
      final r = await run();
      return r.added;
    } catch (e) {
      DlGuard.warn('找回记录', e);
      return 0;
    }
  }
}
