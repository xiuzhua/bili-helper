// 扫本地歌的力气活：翻文件夹、读标签、认歌单文件、找封面。全是同步的，放在别的线程里跑，界面不卡。
// 只读：这里没有一行会改、会挪、会删用户的文件。界面那头用 local_songs.dart。
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'dl_recover.dart';
import 'gbk.dart';
import 'media.dart' show extOf;
import 'plat.dart';
import 'song_tags.dart';
import 'win.dart';

/// 扫到的一首
class LocalRec {
  final String path, title, artist, album;

  /// 封面图的位置：歌旁边同名的图，或者从歌里取出来存好的那份
  String cover;

  /// 什么时候进的这台机器（毫秒）、改动时间、多大、多少秒（0 = 不知道）
  final int ts, mtime, size, seconds;

  /// 自己一首首挑进来的：重新扫的时候留着
  final bool picked;

  /// 就是喵载下载的那个文件
  final bool own;

  /// 喵载下载过一模一样的，只是放在别处；这里是下载的那份的位置
  final String twin;

  LocalRec({
    required this.path,
    required this.title,
    this.artist = '',
    this.album = '',
    this.cover = '',
    this.ts = 0,
    this.mtime = 0,
    this.size = 0,
    this.seconds = 0,
    this.picked = false,
    this.own = false,
    this.twin = '',
  });

  LocalRec copy({String? cover, bool? picked, bool? own, String? twin}) =>
      LocalRec(
        path: path,
        title: title,
        artist: artist,
        album: album,
        cover: cover ?? this.cover,
        ts: ts,
        mtime: mtime,
        size: size,
        seconds: seconds,
        picked: picked ?? this.picked,
        own: own ?? this.own,
        twin: twin ?? this.twin,
      );

  Map<String, Object?> toJson() => {
    'p': path,
    't': title,
    if (artist.isNotEmpty) 'a': artist,
    if (album.isNotEmpty) 'l': album,
    if (cover.isNotEmpty) 'v': cover,
    'ts': ts,
    'm': mtime,
    'z': size,
    if (seconds > 0) 's': seconds,
    if (picked) 'k': 1,
    if (own) 'o': 1,
    if (twin.isNotEmpty) 'w': twin,
  };

  static LocalRec? fromJson(Object? j) {
    if (j is! Map || j['p'] is! String || j['p'] == '') return null;
    String s(String k) => j[k] is String ? j[k] as String : '';
    int n(String k) => j[k] is num ? (j[k] as num).toInt() : 0;
    return LocalRec(
      path: s('p'),
      title: s('t').isEmpty ? DlRecover.base(s('p')) : s('t'),
      artist: s('a'),
      album: s('l'),
      cover: s('v'),
      ts: n('ts'),
      mtime: n('m'),
      size: n('z'),
      seconds: n('s'),
      picked: n('k') == 1,
      own: n('o') == 1,
      twin: s('w'),
    );
  }
}

/// 比较两个位置是不是同一个：Windows 不分大小写、斜杠两种都认
String localKey(String p, {required bool win}) =>
    win ? Plat.norm(p).toLowerCase() : p;

/// 文件夹的位置（最后不带斜杠）
String localDirOf(String p) {
  final i = p.lastIndexOf('/');
  return i <= 0 ? '/' : p.substring(0, i);
}

/// 这台机器的播放器真能放的格式。
///  - 安卓（ExoPlayer）：没有 wma、ape。安卓 8.0 及以下的 flac 要看机器，原生那边会先问一声
///  - Windows：照微软写的「系统自带」来，没有 ogg / opus（要另装扩展）、ape
///  - iPhone：系统不认的 ogg / opus / wma，放的时候喵载会先转（见 ios_playable.dart）
Set<String> playableSongExts({required bool win, required bool ios}) => {
  'mp3',
  'm4a',
  'aac',
  'flac',
  'wav',
  if (!win) ...['ogg', 'opus'],
  if (win || ios) 'wma',
};

/// 看着是歌，但放不了的：数一数告诉用户，不列出来
const _otherAudio = {
  'mp3', 'm4a', 'aac', 'flac', 'wav', 'ogg', 'opus', 'wma', //
  'ape', 'wv', 'tta', 'tak', 'dsf', 'dff', 'aif', 'aiff', 'mpc',
};

/// 网易云、QQ 音乐、酷狗、酷我加了密的，只有它们自己的 App 能放
const _locked = {
  'ncm', 'qmc0', 'qmc3', 'qmcflac', 'qmcogg', 'mflac', 'mflac0', 'mgg', //
  'mgg1', 'mmp4', 'kgm', 'kgma', 'vpr', 'kwm',
};

const songListExts = {'m3u', 'm3u8', 'pls'};

/// 系统的、程序的文件夹：里面不会有想听的歌，翻起来又慢
const _skipDirs = {
  'appdata', 'application data', 'programdata', 'program files', //
  'program files (x86)', 'windows', 'windows.old', 'recovery', 'perflogs',
  'msocache', 'system volume information', 'node_modules', 'lost.dir',
};

/// 一次扫描要知道的
class ScanAsk {
  /// 安卓系统媒体库给的（见 LocalMusic.kt）；别的平台是空的
  final List<Map<Object?, Object?>> rows;
  final List<String> roots;

  /// 上次扫到的：大小和改动时间都没变，标签就不用再读一遍
  final Map<String, LocalRec> known;

  /// 喵载下载过的音频
  final List<String> downloads;
  final Set<String> exts;
  final bool skipShort, win;
  final int depth, maxSongs, maxFiles;
  const ScanAsk({
    this.rows = const [],
    this.roots = const [],
    this.known = const {},
    this.downloads = const [],
    required this.exts,
    this.skipShort = true,
    this.win = false,
    this.depth = 10,
    this.maxSongs = 20000,
    this.maxFiles = 300000,
  });
}

/// 扫完的账
class ScanCount {
  /// 格式放不了、加密的、太短的，各跳过几个
  int bad = 0, locked = 0, short = 0;

  /// 没权限、读不了的文件夹
  int denied = 0;

  /// 太多了，没扫完
  bool full = false;

  /// 碰到的歌单文件
  final List<String> lists = [];
}

/// 短于这么多秒的当成铃声、提示音
const shortSeconds = 30;

class SongScanner {
  SongScanner(this.ask, {this.onSong, this.onDir});
  final ScanAsk ask;
  final void Function(LocalRec r)? onSong;
  final void Function(String dir)? onDir;
  final count = ScanCount();
  final _seen = <String>{}, _dirs = <String>{};
  final _own = <String>{}, _twins = <String, String>{};
  int _files = 0, _songs = 0;

  String _key(String p) => localKey(p, win: ask.win);

  void run() {
    for (final p in ask.downloads) {
      _own.add(_key(p));
      try {
        final n = File(p).statSync().size;
        if (n > 0) _twins['${_name(p).toLowerCase()}|$n'] = p;
      } catch (_) {
        // 删掉了的不用比
      }
    }
    for (final r in ask.rows) {
      _row(r);
    }
    for (final r in ask.roots) {
      _walk(r, _real(r), ask.depth, true);
    }
  }

  static String _name(String p) => p.substring(p.lastIndexOf('/') + 1);

  /// 去掉快捷方式以后真正的位置：两个起点其实是同一个文件夹时只翻一遍
  static String _real(String dir) {
    try {
      return Plat.norm(Directory(dir).resolveSymbolicLinksSync());
    } catch (_) {
      return dir;
    }
  }

  void _add(LocalRec r) {
    if (ask.skipShort && r.seconds > 0 && r.seconds < shortSeconds) {
      count.short++;
      return;
    }
    if (++_songs >= ask.maxSongs) count.full = true;
    final own = _own.contains(_key(r.path));
    final twin = own ? '' : _twins['${_name(r.path).toLowerCase()}|${r.size}'];
    onSong?.call(r.copy(own: own, twin: twin ?? '', picked: false));
  }

  void _row(Map<Object?, Object?> m) {
    if (count.full) return;
    final p = '${m['path'] ?? ''}';
    if (p.isEmpty || !_seen.add(_key(p))) return;
    if (!ask.exts.contains(extOf(p))) {
      count.bad++;
      return;
    }
    int n(String k) => m[k] is num ? (m[k] as num).toInt() : 0;
    final (title, artist) = songName(
      p,
      cleanTag('${m['title'] ?? ''}'),
      cleanTag('${m['artist'] ?? ''}'),
    );
    _add(
      LocalRec(
        path: p,
        title: title,
        artist: artist,
        album: _known(cleanTag('${m['album'] ?? ''}')),
        ts: n('added') * 1000,
        mtime: n('modified') * 1000,
        size: n('size'),
        seconds: (n('ms') / 1000).round(),
      ),
    );
  }

  /// [real] 是不带快捷方式的位置，只用来认「来过没有」
  void _walk(String dir, String real, int left, bool root) {
    if (count.full || !_dirs.add(_key(real))) return;
    onDir?.call(dir);
    final List<FileSystemEntity> all;
    try {
      all = Directory(dir).listSync(followLinks: false);
    } catch (_) {
      count.denied++;
      return;
    }
    final base = dir.endsWith('/') ? dir : '$dir/';
    final names = <(String, bool)>[];
    for (final e in all) {
      final n = _name(ask.win ? Plat.norm(e.path) : e.path);
      // 快捷方式（包括 Windows 的目录联接）不跟进去：会绕圈，也会翻到别处去。
      // OneDrive 里的东西看着也像快捷方式，要多问一句
      final d = e is Link
          ? (ask.win ? Win.behindLink('$base$n') : null)
          : e is Directory;
      if (d != null) names.add((n, d));
    }
    names.sort((a, b) => a.$1.compareTo(b.$1));
    // 放了这个的文件夹是说「别当媒体」（游戏音效这类）。用户自己指的那个照扫
    if (!root && names.any((x) => x.$1 == '.nomedia')) return;
    final pics = {
      for (final (n, d) in names)
        if (!d && _img.contains(extOf(n))) n.toLowerCase(): n,
    };
    final subs = <String>[];
    for (final (n, isDir) in names) {
      if (count.full) return;
      if (n.startsWith('.') || n.startsWith(r'$')) continue;
      final path = '$base$n';
      if (isDir) {
        if (left > 0 && !_skipDirs.contains(n.toLowerCase())) subs.add(n);
        continue;
      }
      if (++_files > ask.maxFiles) {
        count.full = true;
        return;
      }
      final ext = extOf(n);
      if (songListExts.contains(ext)) {
        if (count.lists.length < 300) count.lists.add(path);
      } else if (_locked.contains(ext)) {
        count.locked++;
      } else if (ask.exts.contains(ext)) {
        _file(path, n, pics);
      } else if (_otherAudio.contains(ext)) {
        count.bad++;
      }
    }
    for (final n in subs) {
      final path = '$base$n';
      if (ask.win && Win.hiddenDir(path)) continue;
      _walk(path, real.endsWith('/') ? '$real$n' : '$real/$n', left - 1, false);
    }
  }

  void _file(String path, String name, Map<String, String> pics) {
    // 下载时试写用的小文件
    if (name.startsWith('bili_probe_') || !_seen.add(_key(path))) return;
    final r = readRec(path, old: ask.known[_key(path)], win: ask.win);
    if (r == null) return;
    final stem = name.substring(0, name.lastIndexOf('.')).toLowerCase();
    for (final e in _img) {
      final pic = pics['$stem.$e'];
      if (pic != null) r.cover = '${localDirOf(path)}/$pic';
    }
    _add(r);
  }
}

const _img = {'webp', 'png', 'jpeg', 'jpg'};

/// 读一个文件。空的、读不了的返回 null；[old] 没变过就直接用
LocalRec? readRec(String path, {LocalRec? old, bool win = false}) {
  final FileStat st;
  try {
    st = File(path).statSync();
  } catch (_) {
    return null;
  }
  if (st.type != FileSystemEntityType.file || st.size <= 0) return null;
  final m = st.modified.millisecondsSinceEpoch;
  if (old != null && old.size == st.size && old.mtime == m) return old;
  // 只在网盘上、没下到电脑里的（OneDrive）：一打开就会整首拖下来，只看名字
  final t = win && Win.cloudOnly(path) ? SongTags() : readSongTags(path);
  final (title, artist) = songName(path, t.title, t.artist);
  return LocalRec(
    path: path,
    title: title,
    artist: artist,
    album: _known(t.album),
    ts: m,
    mtime: m,
    size: st.size,
    seconds: t.seconds,
  );
}

final _unknown = RegExp(
  r'^(<unknown>|unknown( artist| album)?|未知|未知(歌手|艺术家|专辑)|佚名)$',
  caseSensitive: false,
);
final _track = RegExp(r'^(track|音轨|轨道|曲目)\s*\d+$', caseSensitive: false);
final _no = RegExp(r'^\d{1,3}[.、．]\s*(?=\D)');

String _known(String s) => _unknown.hasMatch(s) ? '' : s;

/// 歌名和歌手：标签里有就用标签的，没有的按「歌手 - 歌名.mp3」拆文件名
(String, String) songName(String path, String title, String artist) {
  title = _known(title);
  artist = _known(artist);
  final stem = DlRecover.base(path);
  // 安卓的媒体库没读到标签时拿文件名当歌名；「音轨 01」也等于没写
  if (title == stem || _track.hasMatch(title)) title = '';
  if (title.isNotEmpty && artist.isNotEmpty) return (title, artist);
  final m = DlRecover.fromName(path);
  final up = m.up.replaceFirst(_no, '');
  if (title.isEmpty) {
    title = up.isEmpty ? m.title.replaceFirst(_no, '') : m.title;
    // 文件名是「歌名 - 歌手」反着写的
    if (artist.isNotEmpty && m.title == artist && up.isNotEmpty) title = up;
    return (title, artist.isEmpty ? up : artist);
  }
  if (m.title == title) return (title, up);
  return (title, up == title ? m.title : '');
}

// ------------------------- 在别的线程里跑 -------------------------

/// Isolate 的入口。往回送：(找到几首, 正在看哪, 新找到的几首)，最后送 [ScanCount]
void scanMain((SendPort, ScanAsk) a) {
  final (port, ask) = a;
  var fresh = <LocalRec>[];
  var n = 0, dir = '';
  final watch = Stopwatch()..start();
  void send() {
    port.send((n, dir, fresh));
    fresh = [];
    watch.reset();
  }

  final s = SongScanner(
    ask,
    onDir: (d) {
      dir = d;
      if (watch.elapsedMilliseconds > 120) send();
    },
    onSong: (r) {
      fresh.add(r);
      n++;
      if (watch.elapsedMilliseconds > 120) send();
    },
  );
  s.run();
  send();
  port.send(s.count);
}

/// 存档 ↔ 文字
String encodeLocal((List<LocalRec>, List<String>) a) => jsonEncode({
  'v': 1,
  'songs': [for (final r in a.$1) r.toJson()],
  'lists': a.$2,
});

(List<LocalRec>, List<String>) decodeLocal(String s) {
  final j = jsonDecode(s) as Map;
  return (
    [for (final x in j['songs'] as List) ?LocalRec.fromJson(x)],
    [
      for (final x in j['lists'] as List? ?? const [])
        if (x is String) x,
    ],
  );
}

/// 哪些文件不在了
Set<String> missingFiles(List<String> paths) => {
  for (final p in paths)
    if (!File(p).existsSync()) p,
};

/// 用户手挑的几个文件
List<LocalRec?> readPicked((List<String>, Map<String, LocalRec>, bool) a) {
  final (paths, known, win) = a;
  return [
    for (final p in paths)
      readRec(p, old: known[localKey(p, win: win)], win: win),
  ];
}

// ------------------------- 歌单文件 -------------------------

/// 歌单文件里的一行
class ListLine {
  final String where;

  /// #EXTINF 里写的名字，多半是「歌手 - 歌名」
  final String title;
  const ListLine(this.where, this.title);
}

class ListText {
  /// 歌单自己写的名字（#PLAYLIST:），没写就是空
  String name = '';
  final List<ListLine> lines = [];

  /// 网上的地址：跳过，只数数
  int urls = 0;
}

/// 读歌单文件里的字（m3u / m3u8 / pls），不管文件在不在
ListText parseSongList(Uint8List bytes, {bool pls = false}) {
  final out = ListText();
  void add(String where, String title) {
    final w = where.trim().replaceAll(RegExp(r'^"|"$'), '');
    if (w.isEmpty) return;
    final m = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.\-]+)://').firstMatch(w);
    if (m != null && m.group(1)!.toLowerCase() != 'file') {
      out.urls++;
    } else if (out.lines.length < 20000) {
      out.lines.add(ListLine(w, cleanTag(title)));
    }
  }

  final text = Gbk.text(bytes).split(RegExp(r'\r\n|\n|\r'));
  if (pls) {
    final file = <int, String>{}, title = <int, String>{};
    final re = RegExp(r'^\s*(File|Title)(\d+)\s*=(.*)$', caseSensitive: false);
    for (final l in text) {
      final m = re.firstMatch(l);
      final n = int.tryParse(m?.group(2) ?? '');
      if (m == null || n == null) continue;
      (m.group(1)!.toLowerCase() == 'file' ? file : title)[n] = m.group(3)!;
    }
    for (final n in file.keys.toList()..sort()) {
      add(file[n]!, title[n] ?? '');
    }
    return out;
  }
  var title = '';
  for (final raw in text) {
    final l = raw.trim();
    final up = l.length > 12 ? l.substring(0, 12).toUpperCase() : l.toUpperCase();
    if (up.startsWith('#EXTINF:')) {
      final i = l.indexOf(',');
      title = i < 0 ? '' : l.substring(i + 1);
    } else if (up.startsWith('#PLAYLIST:')) {
      out.name = cleanTag(l.substring(10));
    } else if (l.isNotEmpty && !l.startsWith('#')) {
      add(l, title);
      title = '';
    }
  }
  return out;
}

/// 歌单里写的位置 → 可能在哪（按先后试）。[dir] 是歌单文件自己所在的文件夹。
/// Windows 上反斜杠一定是分隔号；别的系统上文件名里可以真有反斜杠，先照原样试
List<String> listTargets(String where, String dir, {bool win = false}) {
  var w = where;
  final out = <String>[];
  if (w.toLowerCase().startsWith('file://')) {
    w = w.substring(7).replaceFirst(RegExp('^localhost/', caseSensitive: false), '/');
    String un(String s) {
      try {
        return Uri.decodeComponent(s);
      } catch (_) {
        return s; // 没按规矩写的就照原样
      }
    }

    w = un(w);
    if (RegExp(r'^/[A-Za-z]:').hasMatch(w)) {
      w = w.substring(1); // file:///C:/…
    } else if (!w.startsWith('/') && !RegExp(r'^[A-Za-z]:').hasMatch(w)) {
      w = '//$w'; // file://别的电脑/…
    }
  }
  String join(String p) {
    final drive = RegExp(r'^[A-Za-z]:').firstMatch(dir)?.group(0);
    if (RegExp(r'^[A-Za-z]:/').hasMatch(p) || p.startsWith('//')) return p;
    // 「\音乐\晴天.mp3」：从歌单所在的盘算起
    if (p.startsWith('/')) return drive == null ? p : '$drive$p';
    return '$dir/$p';
  }

  if (!win) out.add(tidyPath(join(w)));
  final n = tidyPath(join(Plat.norm(w)));
  if (!out.contains(n)) out.add(n);
  return out;
}

/// 去掉路径里的 . 和 ..
String tidyPath(String p) {
  final m = RegExp(r'^(//|/|[A-Za-z]:/)?').firstMatch(p)!.group(0)!;
  final out = <String>[];
  for (final x in p.substring(m.length).split('/')) {
    if (x.isEmpty || x == '.') continue;
    if (x == '..' && out.isNotEmpty && out.last != '..') {
      out.removeLast();
    } else if (x != '..' || m.isEmpty) {
      out.add(x);
    }
  }
  return '$m${out.join('/')}';
}

/// 一个歌单文件对出来的结果
class ListFound {
  final String path, name;
  final List<LocalRec> songs;

  /// 找不到的、网址、格式放不了的，各几首
  final int missing, urls, bad;

  /// 文件太大、读不了
  final bool failed;
  const ListFound(
    this.path,
    this.name, {
    this.songs = const [],
    this.missing = 0,
    this.urls = 0,
    this.bad = 0,
    this.failed = false,
  });
}

class ListAsk {
  final List<String> lists;
  final Map<String, LocalRec> known;
  final Set<String> exts;
  final bool win;
  const ListAsk(this.lists, this.known, this.exts, this.win);
}

/// 把几个歌单文件对到真的文件上
List<ListFound> resolveLists(ListAsk a) {
  // 歌单是从别的机器、别的盘拷来的，位置全对不上：按文件名在扫到的歌里找
  final byName = <String, List<LocalRec>>{};
  for (final r in a.known.values) {
    byName.putIfAbsent(SongScanner._name(r.path).toLowerCase(), () => []).add(r);
  }
  final read = <String, LocalRec>{};
  return [for (final l in a.lists) _resolve(l, a, byName, read)];
}

ListFound _resolve(
  String path,
  ListAsk a,
  Map<String, List<LocalRec>> byName,
  Map<String, LocalRec> read,
) {
  final own = DlRecover.base(path);
  final ListText t;
  try {
    final f = File(path);
    if (f.lengthSync() > 8 * 1048576) return ListFound(path, own, failed: true);
    t = parseSongList(f.readAsBytesSync(), pls: extOf(path) == 'pls');
  } catch (_) {
    return ListFound(path, own, failed: true);
  }
  final songs = <LocalRec>[];
  final seen = <String>{};
  var missing = 0, bad = 0;
  for (final l in t.lines) {
    if (!a.exts.contains(extOf(l.where))) {
      bad++;
      continue;
    }
    LocalRec? r;
    for (final p in listTargets(l.where, localDirOf(path), win: a.win)) {
      final k = localKey(p, win: a.win);
      final old = a.known[k] ?? read[k];
      r = readRec(p, old: old, win: a.win);
      if (r == null) continue;
      if (old == null) r = read[k] = _named(r, l.title);
      break;
    }
    r ??= _sameName(byName, l.where);
    if (r == null) {
      missing++;
    } else if (seen.add(localKey(r.path, win: a.win))) {
      songs.add(r);
    }
  }
  return ListFound(
    path,
    t.name.isEmpty ? own : t.name,
    songs: songs,
    missing: missing,
    urls: t.urls,
    bad: bad,
  );
}

/// 文件里没写歌手时，用歌单里写的「歌手 - 歌名」
LocalRec _named(LocalRec r, String title) {
  final i = title.indexOf(' - ');
  if (r.artist.isNotEmpty || i <= 0 || i + 3 >= title.length) return r;
  return LocalRec(
    path: r.path,
    title: title.substring(i + 3).trim(),
    artist: title.substring(0, i).trim(),
    album: r.album,
    cover: r.cover,
    ts: r.ts,
    mtime: r.mtime,
    size: r.size,
    seconds: r.seconds,
  );
}

/// 按文件名找：有好几个同名的，要上面的文件夹也对得上；还分不出来就算找不到，不瞎猜
LocalRec? _sameName(Map<String, List<LocalRec>> byName, String where) {
  final want = Plat.norm(where).toLowerCase().split('/');
  final l = byName[want.last] ?? const <LocalRec>[];
  if (l.length < 2) return l.firstOrNull;
  int score(LocalRec r) {
    final have = r.path.toLowerCase().split('/');
    var n = 0;
    while (n < min(want.length, have.length) &&
        want[want.length - 1 - n] == have[have.length - 1 - n]) {
      n++;
    }
    return n;
  }

  final s = [for (final r in l) score(r)];
  final best = s.reduce(max);
  final top = [
    for (var i = 0; i < l.length; i++)
      if (s[i] == best) l[i],
  ];
  final same = top.every((r) => r.size == top.first.size);
  return top.length == 1 || same ? top.first : null;
}

// ------------------------- 封面 -------------------------

/// 取出来的封面最多占这么多，多了从最早的删起
const _coversMax = 80 * 1048576;

/// 找几首歌的封面：先看歌里带的（存一份到 [a] 的文件夹），再看旁边的图。没有的是空串。
/// 还在网盘上的歌只看旁边：列表划过去时不能把整首整首的歌拖下来
Map<String, String> findCovers((List<String>, String) a) {
  final (paths, dir) = a;
  final out = <String, String>{};
  var wrote = false;
  for (final p in paths) {
    var hit = '';
    try {
      final b = Win.cloudOnly(p)
          ? null
          : readSongTags(p, picture: true).picture;
      if (b != null) {
        final name = sha1.convert(utf8.encode(p)).toString().substring(0, 24);
        final f = File('$dir/$name.${pictureExt(b)}');
        Directory(dir).createSync(recursive: true);
        File('${f.path}.part')
          ..writeAsBytesSync(b)
          ..renameSync(f.path);
        hit = f.path;
        wrote = true;
      }
    } catch (_) {
      // 存满了之类：当没封面，歌照样能听
    }
    out[p] = hit.isNotEmpty ? hit : _besideCover(p);
  }
  if (wrote) _trimCovers(dir);
  return out;
}

/// 歌旁边的图：同名的，或者这个文件夹的封面
String _besideCover(String path) {
  final dir = localDirOf(path);
  final own = DlRecover.base(path);
  for (final n in [own, 'cover', 'folder', 'front', 'Cover', 'Folder']) {
    for (final e in const ['jpg', 'png', 'jpeg', 'webp']) {
      final f = File('$dir/$n.$e');
      RandomAccessFile? r;
      try {
        if (!f.existsSync() || Win.cloudOnly(f.path)) continue;
        // 安卓 13 起只给了「音乐」权限时，图片看得到、打不开
        r = f.openSync();
        if (pictureExt(r.readSync(16)) != null) return f.path;
      } catch (_) {
        // 打不开就看下一个
      } finally {
        r?.closeSync();
      }
    }
  }
  return '';
}

void _trimCovers(String dir) {
  try {
    final l = [
      for (final e in Directory(dir).listSync())
        if (e is File) (e, e.statSync()),
    ];
    var all = l.fold(0, (n, x) => n + x.$2.size);
    l.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
    for (final (f, st) in l) {
      if (all <= _coversMax) break;
      f.deleteSync();
      all -= st.size;
    }
  } catch (_) {
    // 下次再清
  }
}
