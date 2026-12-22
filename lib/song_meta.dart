// v1.6：本地歌的「名片」：标题、UP、封面。
// 以前本地 MP3 交给系统的只有文件名，锁屏、通知、「正在听」都没有封面，
// 作者一栏是空的（系统就拿专辑名「喵载」顶上），标题还带着「UP - 」和「.mp3」。
// 现在按这个顺序找：下载记录（下载时存的视频标题、UP 主、封面）→ 同一个 BV 的其他下载记录
// → 文件名拆「UP - 标题」。封面下到本机缓存，没网时锁屏也有图。
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import 'dl_recover.dart';
import 'store.dart';

/// 一首本地歌查到的信息
class SongMeta {
  final String title;
  final String artist;
  final String cover; // http 地址或本机图片路径；空 = 没有
  final String bvid;
  const SongMeta({
    required this.title,
    this.artist = '',
    this.cover = '',
    this.bvid = '',
  });
}

const _mediaExt =
    r'mp3|m4a|aac|flac|ogg|opus|wav|m4s|mp4|mkv|flv|webm|mov|3gp|m4v';

/// 标题里不该给人看的尾巴：「.mp3」这类扩展名、多选下载时加的「 [M4A]」「 [720P]」、「[BV…]」
String cleanSongTitle(String t) {
  var s = t.trim();
  for (var i = 0; i < 3; i++) {
    final before = s;
    s = s
        .replaceFirst(RegExp('\\.($_mediaExt)\$', caseSensitive: false), '')
        .replaceFirst(
          RegExp(
            r'\s*\[(MP3|M4A|FLAC|AAC|OPUS|\d{3,4}P[^\]]*|4K[^\]]*|8K[^\]]*|HDR[^\]]*|杜比[^\]]*)\]$',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s*\[BV[0-9A-Za-z]{10}\]\s*'), ' ')
        .trim();
    if (s == before) break;
  }
  return s.isEmpty ? t.trim() : s;
}

class SongMetaFinder {
  SongMetaFinder._();

  /// 本地文件 → 标题 / UP / 封面。[history] 测试时换掉
  static SongMeta of(String path, {List<DlRecord>? history}) {
    final h = history ?? _safeHistory();
    final name = DlRecover.fromName(path);
    DlRecord? own;
    for (final r in h) {
      if (r.paths.contains(path)) {
        own = r;
        break;
      }
    }
    var title = own?.title ?? '';
    var artist = own?.upName ?? '';
    var cover = own?.cover ?? '';
    final bvid = name.bvid.isNotEmpty ? name.bvid : _bvOf(own);
    // 同一个视频别的下载记录（比如另外下过视频或封面）里可能有封面和 UP
    if ((cover.isEmpty || artist.isEmpty) && (bvid.isNotEmpty || own != null)) {
      for (final r in h) {
        if (identical(r, own)) continue;
        final same =
            (bvid.isNotEmpty && _sameVideo(r, bvid)) ||
            (own != null && own.title.isNotEmpty && r.title == own.title);
        if (!same) continue;
        if (cover.isEmpty) cover = r.cover;
        if (artist.isEmpty) artist = r.upName;
        if (title.isEmpty) title = r.title;
        if (cover.isNotEmpty && artist.isNotEmpty) break;
      }
    }
    if (title.isEmpty) title = name.title;
    if (artist.isEmpty) artist = name.up;
    // 下载记录的标题是「UP - 标题」那种（找回的老文件）时也拆开
    if (artist.isNotEmpty && title.startsWith('$artist - ')) {
      title = title.substring(artist.length + 3);
    }
    if (cover.isEmpty) cover = sideCover(path) ?? '';
    return SongMeta(
      title: cleanSongTitle(title),
      artist: artist.trim(),
      cover: cover,
      bvid: bvid,
    );
  }

  static List<DlRecord> _safeHistory() {
    try {
      return Store.I.dlHistory;
    } catch (_) {
      return const [];
    }
  }

  static String _bvOf(DlRecord? r) {
    if (r == null) return '';
    final m = RegExp(r'BV[0-9A-Za-z]{10}').firstMatch('${r.id} ${r.label}');
    return m?.group(0) ?? '';
  }

  static bool _sameVideo(DlRecord r, String bvid) =>
      r.id.contains(bvid) ||
      r.label.contains(bvid) ||
      r.paths.any((p) => p.contains(bvid));

  /// 歌旁边同名的封面图（下载时勾了「封面」并存在一起的情况）
  static String? sideCover(String path) {
    final dot = path.lastIndexOf('.');
    final slash = path.lastIndexOf(RegExp(r'[/\\]'));
    final stem = dot > slash ? path.substring(0, dot) : path;
    for (final e in const ['jpg', 'jpeg', 'png', 'webp']) {
      try {
        final f = File('$stem.$e');
        if (f.existsSync()) return f.path;
      } catch (_) {}
    }
    return null;
  }
}

/// v1.6：封面存到本机（锁屏、通知用；没网也有图）。B站 的图顺便要一张 480 宽的小图，
/// 交给系统的图片太大时，部分手机的锁屏会直接不显示
class CoverCache {
  CoverCache._();
  static final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
      responseType: ResponseType.bytes,
    ),
  );
  static final _busy = <String, Future<String?>>{};
  static String? _dir;

  static String _key(String url) =>
      sha1.convert(utf8.encode(url)).toString().substring(0, 20);

  /// B站 图床支持在地址后面加「@480w.jpg」要缩略图
  static String small(String url) {
    var u = url.startsWith('//') ? 'https:$url' : url;
    u = u.replaceFirst('http://', 'https://');
    final host = Uri.tryParse(u)?.host ?? '';
    if (host.endsWith('hdslb.com') && !u.contains('@')) return '$u@480w.jpg';
    return u;
  }

  static Future<String> _folder() async {
    if (_dir != null) return _dir!;
    final d = Directory(
      '${(await getApplicationSupportDirectory()).path}/covers',
    );
    await d.create(recursive: true);
    return _dir = d.path;
  }

  /// 已经存好的本机文件（同步，放歌时用）；没有返回 null
  static String? cachedSync(String url) {
    final d = _dir;
    if (d == null || url.isEmpty) return null;
    final f = File('$d/${_key(url)}.jpg');
    return f.existsSync() ? f.path : null;
  }

  /// App 启动时调一次，之后 cachedSync 才认得目录
  static Future<void> init() async {
    try {
      await _folder();
    } catch (_) {}
  }

  /// 下到本机，返回路径；下不了返回 null
  static Future<String?> fetch(String url) {
    if (!url.startsWith('http') && !url.startsWith('//')) {
      return Future.value(null);
    }
    return _busy[url] ??= () async {
      try {
        final d = await _folder();
        final f = File('$d/${_key(url)}.jpg');
        if (await f.exists() && await f.length() > 0) return f.path;
        final r = await _dio.get<List<int>>(
          small(url),
          options: Options(headers: {'Referer': 'https://www.bilibili.com/'}),
        );
        final b = r.data;
        if (b == null || b.length < 100) return null;
        final tmp = File('${f.path}.part');
        await tmp.writeAsBytes(b, flush: true);
        await tmp.rename(f.path);
        return f.path;
      } catch (_) {
        return null;
      } finally {
        unawaited(Future(() => _busy.remove(url)));
      }
    }();
  }
}
