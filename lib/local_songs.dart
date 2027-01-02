// 手机 / 电脑里本来就有的歌：扫出来，放进曲库、歌单（要是只认喵载自己下载的，原来存的歌一首都进不来）。
//  - 安卓：问系统的媒体库要（LocalMusic.kt），再翻用户自己加的文件夹
//  - Windows：翻「音乐」「下载」和用户自己加的文件夹
//  - iPhone：系统不让读「音乐」App 里的歌，只能扫「文件」App 里喵载自己的文件夹，或者用户手挑文件
// 文件是用户的，只读：不改、不挪、不删。扫到的结果单独存一个文件（几千首也不拖慢设置），开 App 不用重扫。
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'batch.dart';
import 'dl_recover.dart' show unmarkedSongs;
import 'local_scan.dart';
import 'media.dart' show extOf, isAudioPath;
import 'music.dart';
import 'native.dart';
import 'oops.dart';
import 'plat.dart';
import 'song_meta.dart' show cleanSongTitle;
import 'store.dart';
import 'win.dart';

/// 一个文件夹里的歌
class LocalFolder {
  final String path;
  final String name;
  final List<Song> songs;
  const LocalFolder(this.path, this.name, this.songs);
}

/// 一个歌单文件（m3u / m3u8 / pls）
class LocalList {
  final String path, name;
  final List<Song> songs;

  /// 写着、但是找不到文件的首数
  final int missing;

  /// 网上的地址、这里放不了的格式，各几条
  final int urls, bad;

  /// 文件本身读不了（没权限、太大）
  final bool failed;
  const LocalList(
    this.path,
    this.name,
    this.songs, {
    this.missing = 0,
    this.urls = 0,
    this.bad = 0,
    this.failed = false,
  });
}

/// 扫一遍的结果
class LocalScan {
  final List<Song> songs;
  final List<LocalFolder> folders;
  final List<LocalList> lists;

  /// 一共跳过几个。下面三个是分开的账：放不了的格式（和读不了的）、网易云这类加了密的、太短的
  final int skipped;
  final int bad, locked, short;

  /// 太多了没扫完 / 中途叫停的（叫停的不存）
  final bool full, cancelled;
  const LocalScan(
    this.songs, {
    this.folders = const [],
    this.lists = const [],
    this.bad = 0,
    this.locked = 0,
    this.short = 0,
    this.full = false,
    this.cancelled = false,
  }) : skipped = bad + locked + short;
}

class LocalSongs extends ChangeNotifier {
  LocalSongs._();
  static final I = LocalSongs._();

  /// 能不能扫整台机器。iPhone 是 false：那里 [scan] 只看得到喵载自己的文件夹，别的要手挑
  static bool get can => !Plat.ios;

  static const _rootsKey = 'localRoots', _shortKey = 'localSkipShort';

  List<LocalRec> _recs = [];
  List<String> _lists = [];
  Map<String, LocalRec> _byKey = {};

  /// 扫到过、现在不在了的（删了、拔了存储卡）。记录留着，卡插回来又有了
  Set<String> _gone = {};
  List<Song>? _songs;
  List<LocalFolder>? _folders;
  Future<void>? _loading;
  Future<LocalScan>? _scanning;
  Future<void> _saving = Future.value();

  /// 清过一次就加一：清之前开始扫的，扫完也不许再写回来
  int _gen = 0;
  DateTime? _checked;

  static String _key(String p) => localKey(p, win: Plat.desktop);
  static String _norm(String p) => Plat.desktop ? Plat.norm(p) : p;
  static Set<String> get _exts =>
      playableSongExts(win: Plat.desktop, ios: Plat.ios);

  /// 短于 30 秒的（铃声、提示音）跳过不要。改了要重新扫
  bool get skipShort => Store.I.flag(_shortKey, true);
  set skipShort(bool v) => unawaited(Store.I.setFlag(_shortKey, v));

  // ------------------------- 存档 -------------------------

  static Future<File> _file() async =>
      File('${(await getApplicationSupportDirectory()).path}/local_songs.json');

  static Future<String> _coverDir() async =>
      '${(await getApplicationSupportDirectory()).path}/local_covers';

  /// 读上次扫到的。打开 App 时调一次，没扫过就什么都不做
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final gen = _gen;
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final (recs, lists) = await compute(decodeLocal, await f.readAsString());
      if (gen != _gen) return;
      _use(recs, lists);
      notifyListeners();
      await refresh();
    } catch (e) {
      // 这份坏了不要紧，歌都在，再扫一遍就有
      Oops.note('本地歌', '上次扫到的没读出来，重新扫一遍就好', e);
    }
  }

  void _use(List<LocalRec> recs, List<String> lists) {
    _recs = recs;
    _lists = lists;
    _byKey = {for (final r in recs) _key(r.path): r};
    _drop();
  }

  void _drop() {
    _songs = null;
    _folders = null;
  }

  Future<void> _save() {
    final gen = _gen;
    return _saving = _saving.then((_) async {
      if (gen != _gen) return;
      try {
        final text = await compute(encodeLocal, (_recs, _lists));
        final f = await _file();
        if (gen != _gen) return;
        await f.parent.create(recursive: true);
        // 先写临时的再改名，写到一半断电也不会留下半截
        final t = File('${f.path}.tmp');
        await t.writeAsString(text, flush: true);
        await t.rename(f.path);
      } catch (e) {
        Oops.note('本地歌', '扫到的歌没存上，下次打开要重新扫', e);
      }
    });
  }

  /// 看看扫到过的文件还在不在。几千个挨个问会卡，放别的线程里
  Future<void> refresh() async {
    if (_recs.isEmpty) return;
    _checked = DateTime.now();
    final recs = _recs;
    final gone = await compute(missingFiles, [
      for (final r in recs) r.path,
      for (final r in recs)
        if (r.cover.isNotEmpty) r.cover,
    ]);
    if (!identical(recs, _recs) || setEquals(gone, _gone)) return;
    _gone = gone;
    _drop();
    notifyListeners();
  }

  // ------------------------- 给曲库用 -------------------------

  /// 扫到的、文件还在的。一模一样的文件存了两份只算一首（按文件夹看时两份都在）
  List<Song> get songs => _songs ??= List.unmodifiable(_unique(_recs));

  List<Song> _unique(Iterable<LocalRec> recs) {
    final seen = <String>{};
    return [
      for (final r in recs)
        if (!_gone.contains(r.path) &&
            // 有的老系统不给大小，那就只能各算各的
            seen.add(
              r.size > 0
                  ? '${r.path.split('/').last.toLowerCase()}|${r.size}'
                  : r.path,
            ))
          _song(r),
    ];
  }

  Song _song(LocalRec r) => Song(
    path: r.path,
    title: cleanSongTitle(r.title),
    artist: r.artist,
    cover: _gone.contains(r.cover) ? '' : r.cover,
    ts: r.ts,
  );

  /// 曲库里要添上哪些：[have] 是喵载下载的、已经在曲库里的位置，这些和它们的复制品不再出现一遍
  List<Song> extra(Iterable<String> have) {
    if (_recs.isEmpty) return const [];
    final t = _checked;
    if (t != null && DateTime.now().difference(t).inMinutes >= 5) {
      unawaited(refresh());
    }
    final had = {for (final p in have) _key(p)};
    return [
      for (final s in songs)
        if (!had.contains(_key(s.path)) && !had.contains(_twin(s.path))) s,
    ];
  }

  String _twin(String path) {
    final t = _byKey[_key(path)]?.twin ?? '';
    return t.isEmpty ? '' : _key(t);
  }

  /// 按文件夹分好，照位置排。没有下载记录的喵载文件夹也在里面
  List<LocalFolder> get folders =>
      _folders ??= List.unmodifiable(_group(_recs, const {}));

  List<LocalFolder> _group(Iterable<LocalRec> recs, Map<String, Song> lib) {
    final m = <String, List<LocalRec>>{};
    for (final r in recs) {
      if (_gone.contains(r.path)) continue;
      m.putIfAbsent(localDirOf(r.path), () => []).add(r);
    }
    return [
      for (final d in m.keys.toList()..sort())
        LocalFolder(d, d.split('/').last.isEmpty ? d : d.split('/').last, [
          for (final r in m[d]!..sort((a, b) => a.path.compareTo(b.path)))
            lib[_key(r.path)] ?? _song(r),
        ]),
    ];
  }

  /// 一首歌的专辑、多少秒、多大；不是扫到的返回 null
  LocalRec? info(String path) => _byKey[_key(path)];

  /// 扫到的歌名、歌手、封面。喵载自己下载的不在这里问（下载记录里的更全）
  Song? songAt(String path) {
    final r = info(path);
    return r == null || r.own ? null : _song(r);
  }

  /// 喵载下载记录里的位置。「找回记录」是照文件夹翻的，以前会把用户放在下载目录里的歌也记进来：
  /// 那样找回的、歌里又没有喵载写的专辑名的，不算喵载的
  Set<String> _downloads() => {
    for (final r in Store.I.dlHistory)
      for (final p in r.paths)
        if (r.label != '找回' || (info(p)?.album ?? Batch.album) == Batch.album)
          _key(p),
  };

  /// 这一串里，哪些是用户自己的文件（扫到的，又不是喵载下载的）
  List<Song> mineOf(List<Song> l) {
    if (_recs.isEmpty) return const [];
    final dl = _downloads();
    return [
      for (final s in l)
        if (s.local)
          if (_key(s.path) case final k when _byKey.containsKey(k))
            if (!dl.contains(k)) s,
    ];
  }

  /// 是不是用户自己的文件。是的话喵载哪里都不许删它、改它的名
  bool isMine(String path) => mineIn([path]).isNotEmpty;

  /// 这些位置里，哪些是用户自己的文件
  Set<String> mineIn(Iterable<String> paths) {
    if (_recs.isEmpty) return const {};
    final dl = _downloads();
    return {
      for (final p in paths)
        if (_key(p) case final k when _byKey.containsKey(k) && !dl.contains(k))
          p,
    };
  }

  /// 删、改名之前问：这些里哪些不能动。除了扫到过的，「找回记录」翻出来的歌也要看一眼文件，
  /// 里面没有喵载留的记号，就当是用户自己放在那儿的
  Future<Set<String>> keep(Iterable<String> paths) async {
    await load(); // 刚打开 App 时可能还没读完，那会儿分不清是谁的
    final out = {...mineIn(paths)};
    final found = {
      for (final r in Store.I.dlHistory)
        if (r.label == '找回') ...r.paths,
    };
    final ask = [
      for (final p in paths)
        if (isAudioPath(p) && found.contains(p) && !out.contains(p)) p,
    ];
    if (ask.isNotEmpty) out.addAll(await compute(unmarkedSongs, ask));
    return out;
  }

  /// 两个位置是不是同一个文件（Windows 不分大小写）
  static bool same(String a, String b) => _key(a) == _key(b);

  // ------------------------- 文件夹、权限 -------------------------

  /// 用户自己加的文件夹
  List<String> get roots => Store.I.list(_rootsKey);

  Future<void> addRoot(String dir) async {
    var d = _norm(dir.trim());
    while (d.length > 1 && d.endsWith('/') && !d.endsWith(':/')) {
      d = d.substring(0, d.length - 1);
    }
    // 安卓选文件夹有时只给一个 content:// 的号，不是真的位置，扫不了
    if (d.isEmpty || d.contains('://')) return;
    final l = roots;
    if (l.any((x) => _key(x) == _key(d))) return;
    await Store.I.setList(_rootsKey, [...l, d]);
    notifyListeners();
  }

  /// 不再扫这个文件夹。已经扫到的要重新扫一遍才会少
  Future<void> removeRoot(String dir) async {
    final k = _key(dir);
    await Store.I.setList(_rootsKey, [
      for (final x in roots)
        if (_key(x) != k) x,
    ]);
    notifyListeners();
  }

  /// 问过、用户选了「不再询问」：系统不会再弹框，只能去设置里开（[Native.appSettings]）
  bool blocked = false;

  static Future<Permission?> _need() async {
    if (Plat.desktop || Plat.ios) return null;
    return (await Native.device()).sdk >= 33
        ? Permission.audio
        : Permission.storage;
  }

  /// 有没有权限（不弹框）。给过「所有文件访问」的也算
  Future<bool> hasPermission() async {
    final p = await _need();
    if (p == null) return true;
    if (await p.isGranted) return true;
    return Permission.manageExternalStorage.isGranted;
  }

  /// 要读歌的权限。电脑、iPhone 不用要
  Future<bool> askPermission() async {
    if (await hasPermission()) return true;
    final st = await (await _need())!.request();
    blocked = st.isPermanentlyDenied;
    return st.isGranted;
  }

  // ------------------------- 扫 -------------------------

  /// 测试里换掉默认扫的文件夹
  @visibleForTesting
  static List<String>? testRoots;

  static Future<List<String>> _defaultRoots() async {
    if (testRoots != null) return testRoots!;
    if (Plat.ios) return [(await getApplicationDocumentsDirectory()).path];
    if (!Plat.desktop) return const []; // 安卓问媒体库
    String? music;
    try {
      music = Win.musicDir();
    } catch (e) {
      Oops.note('本地歌', '没问到「音乐」文件夹在哪，按老地方找', e);
    }
    final home = Platform.environment['USERPROFILE'] ?? 'C:';
    final down = (await getDownloadsDirectory())?.path;
    return [
      Plat.norm(music ?? '$home/Music'),
      Plat.norm(down ?? '$home/Downloads'),
    ];
  }

  /// 扫一遍，存下来，曲库里马上就有。正在扫时再点，等的是同一遍。
  /// [onProgress] 报「找到几首、正在看哪个文件夹」；[cancelled] 返回 true 就停，停了的不存
  Future<LocalScan> scan({
    void Function(int found, String dir)? onProgress,
    bool Function()? cancelled,
  }) => _scanning ??= _scan(onProgress, cancelled).whenComplete(() {
    _scanning = null;
  });

  Future<LocalScan> _scan(
    void Function(int, String)? onProgress,
    bool Function()? cancelled,
  ) async {
    await load();
    final gen = _gen;
    var exts = _exts;
    var rows = const <Map<Object?, Object?>>[];
    var lists = const <String>[];
    var unread = 0; // 媒体库里有、位置却读不了的
    if (!Plat.desktop && !Plat.ios) {
      // 没权限时系统不报错、只给一张空单子：不能拿它把上次扫到的盖掉
      if (!await hasPermission()) throw StateError('还没让喵载读手机里的歌');
      onProgress?.call(0, '');
      final m = await Native.localSongs();
      if (m == null) throw StateError('系统的媒体库没读出来，过会儿再试');
      rows = [
        for (final x in m['songs'] as List? ?? const [])
          if (x is Map<Object?, Object?>) x,
      ];
      lists = [for (final x in m['lists'] as List? ?? const []) '$x'];
      if (m['blocked'] case final int n) unread = n;
      if (m['flac'] == false) exts = exts.difference(const {'flac'});
    }
    final ask = ScanAsk(
      rows: rows,
      roots: [...await _defaultRoots(), ...roots],
      known: _byKey,
      downloads: [
        for (final r in Store.I.dlHistory)
          for (final p in r.paths)
            if (isAudioPath(p)) p,
      ],
      exts: exts,
      skipShort: skipShort,
      win: Plat.desktop,
    );
    final recs = <LocalRec>[];
    final count = await _run(ask, recs, onProgress, cancelled);
    if (count == null || gen != _gen) {
      return LocalScan(_withLib(recs).$1, cancelled: true);
    }

    // 手挑的留着；扫过的里面，以前取好的封面接着用
    final now = {for (final r in recs) _key(r.path)};
    final all = [
      for (final r in recs) _merge(r, _byKey[_key(r.path)]),
      for (final r in _recs)
        if (r.picked && !now.contains(_key(r.path))) r,
    ];
    // 自己加的文件夹这会儿不在（U 盘、移动硬盘没插）：上次扫到的留着，插回来就又有了
    final off = [
      for (final d in roots)
        if (!await Directory(d).exists())
          _key(d).endsWith('/') ? _key(d) : '${_key(d)}/',
    ];
    final have = {for (final r in all) _key(r.path)};
    final away = [
      for (final r in _recs)
        if (_key(r.path) case final k
            when !have.contains(k) && off.any(k.startsWith))
          r,
    ];
    lists = {...lists, ...count.lists}.toList();
    final found = await compute(
      resolveLists,
      ListAsk(
        lists,
        {for (final r in all) _key(r.path): r},
        exts,
        Plat.desktop,
      ),
    );
    if (gen != _gen) return LocalScan(_withLib(recs).$1, cancelled: true);
    all.addAll(_fresh(all, [for (final f in found) ...f.songs]));
    _gone = {for (final r in away) r.path};
    _use(
      [...all, ...away],
      [
        for (final f in found)
          if (!f.failed) f.path,
      ],
    );
    _checked = DateTime.now();
    await _save();
    notifyListeners();
    final (songs, lib) = _withLib(all);
    return LocalScan(
      songs,
      folders: _group(all, lib),
      lists: [for (final f in found) _list(f, lib)],
      bad: count.bad + unread,
      locked: count.locked,
      short: count.short,
      full: count.full,
    );
  }

  static LocalRec _merge(LocalRec now, LocalRec? old) {
    if (old == null) return now;
    final keep = now.cover.isEmpty && old.mtime == now.mtime ? old.cover : null;
    return keep == null && !old.picked
        ? now
        : now.copy(cover: keep, picked: old.picked);
  }

  /// [l] 里还不在 [all] 里的，当成手挑的收进来（下次扫的文件夹不一定包括它们）
  List<LocalRec> _fresh(List<LocalRec> all, List<LocalRec> l) {
    final have = {for (final r in all) _key(r.path)};
    final dl = _downloads();
    return [
      for (final r in l)
        if (have.add(_key(r.path)))
          r.copy(picked: true, own: dl.contains(_key(r.path))),
    ];
  }

  /// 在别的线程里扫。返回 null = 中途叫停了
  static Future<ScanCount?> _run(
    ScanAsk ask,
    List<LocalRec> out,
    void Function(int, String)? onProgress,
    bool Function()? cancelled,
  ) async {
    final port = ReceivePort();
    final done = Completer<ScanCount?>();
    port.listen((m) {
      if (done.isCompleted) return;
      switch (m) {
        case (int n, String dir, List<LocalRec> l):
          out.addAll(l);
          onProgress?.call(n, dir);
        case ScanCount c:
          done.complete(c);
        case [Object? e, _]:
          done.completeError(StateError('扫的时候出错了：${Oops.text('$e')}'));
        case null:
          done.completeError(StateError('扫到一半停了，再扫一次试试'));
      }
    });
    Isolate? iso;
    Timer? watch;
    try {
      iso = await Isolate.spawn(
        scanMain,
        (port.sendPort, ask),
        onError: port.sendPort,
        onExit: port.sendPort,
      );
      if (cancelled != null) {
        watch = Timer.periodic(const Duration(milliseconds: 150), (_) {
          if (!done.isCompleted && cancelled()) done.complete(null);
        });
      }
      return await done.future;
    } finally {
      watch?.cancel();
      iso?.kill(priority: Isolate.immediate);
      port.close();
    }
  }

  /// 给界面看的一串：喵载下载过的用下载时的名字、封面，和曲库里是同一首
  (List<Song>, Map<String, Song>) _withLib(List<LocalRec> recs) {
    final lib = {
      for (final s in Music.I.library())
        if (s.local) _key(s.path): s,
    };
    final ids = <String>{};
    final out = <Song>[];
    for (final s in _unique(recs)) {
      final x = lib[_key(s.path)] ?? lib[_twin(s.path)] ?? s;
      if (ids.add(x.id)) out.add(x);
    }
    return (out, lib);
  }

  LocalList _list(ListFound f, Map<String, Song> lib) => LocalList(
    f.path,
    f.name,
    [for (final r in f.songs) lib[_key(r.path)] ?? _song(r)],
    missing: f.missing,
    urls: f.urls,
    bad: f.bad,
    failed: f.failed,
  );

  /// 上次扫到的歌单文件在哪。要里面的歌用 [readList]
  List<String> get listFiles => List.unmodifiable(_lists);

  // ------------------------- 手挑的 -------------------------

  /// 用户手挑的文件 → 歌（顺序不变），也放进曲库。放不了的格式、读不了的不在结果里
  Future<List<Song>> fromFiles(List<String> paths) async {
    await load();
    final exts = _exts;
    final l = <String>[];
    for (final p in paths) {
      if (!exts.contains(extOf(p))) continue;
      final q = await _settle(_norm(p));
      if (q != null && !l.contains(q)) l.add(q);
    }
    if (l.isEmpty) return const [];
    final recs = [
      for (final r in await compute(readPicked, (l, _byKey, Plat.desktop))) ?r,
    ];
    await _take(recs);
    final (_, lib) = _withLib(recs);
    return [for (final r in recs) lib[_key(r.path)] ?? _song(r)];
  }

  /// 读一个歌单文件
  Future<LocalList> readList(String path) async =>
      (await readLists([path])).first;

  /// 一次读好几个。歌曲表只往那边线程拷一遍，别一个歌单拷一次
  Future<List<LocalList>> readLists(List<String> paths) async {
    if (paths.isEmpty) return const [];
    await load();
    final l = await compute(
      resolveLists,
      ListAsk([for (final p in paths) _norm(p)], _byKey, _exts, Plat.desktop),
    );
    final recs = [for (final f in l) ...f.songs];
    await _take(recs);
    final lib = _withLib(recs).$2;
    return [for (final f in l) _list(f, lib)];
  }

  Future<void> _take(List<LocalRec> recs) async {
    final add = _fresh(_recs, recs);
    if (add.isEmpty) return;
    _use([..._recs, ...add], _lists);
    await _save();
    notifyListeners();
  }

  /// 手机上选文件，给的是拷在临时文件夹里的一份，清缓存就没了。
  /// 扫到过同一个文件就用原来的位置，不然在喵载自己的文件夹里留一份。存不下返回 null
  Future<String?> _settle(String p) async {
    if (Plat.desktop) return p;
    try {
      // iPhone 上同一个地方有两种写法：/var/… 和 /private/var/…
      String bare(String s) => s.startsWith('/private/') ? s.substring(8) : s;
      final temps = [
        (await getTemporaryDirectory()).path,
        Directory.systemTemp.path,
      ];
      if (!temps.any((t) => bare(p).startsWith('${bare(t)}/'))) return p;
      final f = File(p), name = p.split('/').last, size = await f.length();
      for (final r in _recs) {
        if (r.size == size && r.path.endsWith('/$name')) return r.path;
      }
      final dir = await keepDir();
      await Directory(dir).create(recursive: true);
      final stem = name.substring(0, name.length - extOf(name).length - 1);
      for (var i = 1; ; i++) {
        final to = File('$dir/$stem${i == 1 ? '' : ' ($i)'}.${extOf(name)}');
        if (!await to.exists()) return (await f.copy(to.path)).path;
        if (await to.length() == size) return to.path; // 以前挑过
      }
    } catch (e) {
      Oops.note('本地歌', '挑的歌没留下来，看看空间是不是满了', e);
      return null;
    }
  }

  /// 手挑的歌留的那份放哪。iPhone 放在「文件」App 看得到的地方
  static Future<String> keepDir() async {
    if (Plat.ios) return '${await Batch.destDir(JobKind.mp3)}/自己挑的';
    final d = await getExternalStorageDirectory();
    return '${(d ?? await getApplicationSupportDirectory()).path}/picked_songs';
  }

  /// 清掉扫描结果，曲库回到只有喵载下载的样子。歌的文件、歌单都不动
  Future<void> forget() async {
    _gen++;
    _use([], []);
    _gone = {};
    _checked = null;
    _coverOf.clear();
    notifyListeners();
    try {
      await _saving;
      final f = await _file();
      if (await f.exists()) await f.delete();
      final d = Directory(await _coverDir());
      if (await d.exists()) await d.delete(recursive: true);
    } catch (e) {
      Oops.note('本地歌', '扫描结果没清干净', e);
    }
  }

  // ------------------------- 封面 -------------------------

  /// 找过封面的：位置 → 图（空串 = 没有）
  final _coverOf = <String, String>{};
  final _want = <String, Completer<String>>{};
  bool _finding = false;

  /// 现在就知道的封面，不去找
  String coverNow(Song s) {
    if (s.cover.isNotEmpty || !s.local) return s.cover;
    final k = _key(s.path), c = _coverOf[k] ?? _byKey[k]?.cover ?? '';
    return _gone.contains(c) ? '' : c;
  }

  /// 歌里带的封面，要用时才取（扫的时候不取）。没有返回空串
  Future<String> coverOf(Song s) {
    final had = coverNow(s);
    if (had.isNotEmpty || !s.local || _coverOf.containsKey(_key(s.path))) {
      return Future.value(had);
    }
    final c = _want[s.path] ??= Completer<String>();
    unawaited(_find());
    return c.future;
  }

  Future<void> _find() async {
    if (_finding) return;
    _finding = true;
    final gen = _gen;
    var changed = false;
    try {
      while (_want.isNotEmpty) {
        // 一次拿一把：列表划过去时一首首开线程太费
        final l = _want.keys.take(24).toList();
        var got = const <String, String>{};
        try {
          got = await compute(findCovers, (l, await _coverDir()));
        } catch (_) {
          // 没取到就当没有
        }
        for (final p in l) {
          final c = got[p] ?? '', k = _key(p);
          if (gen == _gen) {
            _coverOf[k] = c;
            _gone.remove(c); // 清过的封面又取了一份
            if (_byKey[k] case final r? when c.isNotEmpty) {
              r.cover = c;
              changed = true;
            }
          }
          _want.remove(p)?.complete(c);
        }
        _drop();
      }
      if (changed) await _save();
    } finally {
      _finding = false;
    }
  }

  /// 放之前给本地歌配上封面（锁屏、通知要用）。只管从 [start] 起的几十首，最多等一秒多
  Future<List<Song>> withCovers(List<Song> l, int start) async {
    if (_recs.isEmpty) return l;
    final need = [
      for (final s in l.skip(start).take(30))
        if (s.cover.isEmpty && s.local && info(s.path) != null) s,
    ];
    if (need.isNotEmpty) {
      await Future.wait([
        for (final s in need) coverOf(s),
      ]).timeout(const Duration(milliseconds: 1500), onTimeout: () => const []);
    }
    return [
      for (final s in l)
        if (coverNow(s) case final c when c != s.cover)
          Song.fromJson({...s.toJson(), 'v': c})!
        else
          s,
    ];
  }
}
