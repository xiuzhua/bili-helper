// 本地歌：把手机 / 电脑里本来就有的歌扫进来，按文件夹、歌手看，一键建歌单；也导入 m3u / m3u8 / pls 歌单文件。
// 扫描本身在 lib/local_songs.dart，这里只有界面。歌是用户的，只读，不移动、不改名、不删。
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../adapt.dart';
import '../desk_keys.dart';
import '../local_scan.dart' show localKey, songListExts;
import '../local_songs.dart';
import '../media.dart' show extOf;
import '../music.dart';
import '../native.dart';
import '../oops.dart';
import '../plat.dart';
import '../ui.dart';
import '../widgets.dart';
import 'music_page.dart';
import 'music_widgets.dart';
import 'study_page.dart' show errText;

/// 扫歌、挑文件、去系统设置这几样要碰系统的，都从这里走。测试里换成假的
class LocalTools {
  const LocalTools();
  static LocalTools I = const LocalTools();

  LocalSongs get src => LocalSongs.I;

  /// 下载过的和扫到的都在里面
  List<Song> library() => Music.I.library();

  Future<List<String>> files(String title) async {
    // 不限类型：有的手机给不出 m3u、flac 的类型，一限就整个选不了
    final fs = await FilePicker.pickFiles(dialogTitle: title);
    return [for (final f in fs) ?f.path];
  }

  Future<String?> dir() =>
      // ignore: deprecated_member_use
      FilePicker.getDirectoryPath(dialogTitle: '选放歌的文件夹');

  Future<String?> settings() => Native.appSettings();
}

/// 扫到多少首、在几个文件夹里
(int, int) localCount() {
  final s = LocalTools.I.src;
  return (s.songs.length, s.folders.length);
}

/// 歌单名：重名的后面自动加数字
String freeListName(String want) {
  final have = {for (final p in Music.I.playlists) p.name};
  final name = want.trim().isEmpty ? '本地歌单' : want.trim();
  if (!have.contains(name)) return name;
  for (var i = 2; ; i++) {
    if (!have.contains('$name $i')) return '$name $i';
  }
}

/// 打开本地歌。[pick]：新建歌单时来挑歌的，建好了返回歌单的 id；[into]：给这个歌单加歌
Future<String?> openLocalMusic(
  BuildContext context, {
  bool pick = false,
  Playlist? into,
}) => Navigator.push<String>(
  context,
  MaterialPageRoute(builder: (_) => LocalMusicPage(pick: pick, into: into)),
);

// =========================== 新建歌单的三种办法 ===========================

enum NewList { empty, local, file }

Future<NewList?> newPlaylistSheet(BuildContext context) =>
    showModalBottomSheet<NewList>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (ctx) {
        Widget row(IconData i, String t, String sub, NewList v) => MzRow(
          icon: i,
          hue: ctx.mz.music,
          title: t,
          sub: sub,
          onTap: () => Navigator.pop(ctx, v),
        );
        return SafeArea(
          child: SheetScroll(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Text('新建歌单', style: Ty.title(ctx, 21)),
                  ),
                  row(
                    Icons.library_music_outlined,
                    '从本地歌里挑',
                    Plat.words('手机里有的、喵载下载的都能挑'),
                    NewList.local,
                  ),
                  row(
                    Icons.file_open_outlined,
                    '导入歌单文件',
                    '别的播放器导出的 m3u / m3u8 / pls',
                    NewList.file,
                  ),
                  row(
                    Icons.playlist_add_rounded,
                    '空的歌单',
                    '先起个名字，歌以后再加',
                    NewList.empty,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

/// 挑一个（或几个）歌单文件来导入，返回建了几个歌单
Future<int> importListFile(BuildContext context) async {
  final src = LocalTools.I.src;
  try {
    final paths = await LocalTools.I.files('选歌单文件（m3u / m3u8 / pls）');
    if (paths.isEmpty) return 0;
    final lists = [
      for (final p in paths)
        if (songListExts.contains(extOf(p))) await src.readList(p),
    ];
    if (!context.mounted) return 0;
    if (lists.isEmpty) {
      toast(context, '要选 .m3u、.m3u8 或 .pls 的歌单文件');
      return 0;
    }
    return await importLists(context, lists);
  } catch (e) {
    if (context.mounted) toast(context, '没导入成：${errText(e)}');
    return 0;
  }
}

/// 把读好的歌单文件变成歌单；有没找到的就说清楚。返回建了几个
Future<int> importLists(BuildContext context, List<LocalList> lists) async {
  final lines = <String>[];
  var made = 0, lost = false;
  for (final l in lists) {
    if (l.failed) {
      lines.add('「${l.name}」读不了，文件可能坏了或者太大。');
      continue;
    }
    lost |= l.missing > 0;
    final left = listLeft(l);
    if (l.songs.isEmpty) {
      lines.add('「${l.name}」里没有能放的歌${left.isEmpty ? '' : '：$left'}。');
      continue;
    }
    final p = await Music.I.createPlaylist(
      freeListName(l.name),
      songs: l.songs,
    );
    made++;
    lines.add(
      '建好了「${p.name}」，${p.songs.length} 首${left.isEmpty ? '' : '；$left'}。',
    );
  }
  if (!context.mounted) return made;
  if (lists.length == 1 && made == 1 && listLeft(lists.first).isEmpty) {
    toast(context, lines.first.replaceAll('。', ''));
    return made;
  }
  if (lost) {
    lines.add(
      LocalTools.I.src.songs.isEmpty
          ? '先扫描一遍本地歌再导入，能多对上一些。'
          : '没找到的多半是挪了地方、改了名字，或者不在这台机器上。',
    );
  }
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(made > 0 ? '导入好了' : '没导入成'),
      content: Text(lines.join('\n\n')),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
  return made;
}

/// 歌单文件里没能放进来的：几首没找到、几个网址、几首放不了
String listLeft(LocalList l) => [
  if (l.missing > 0) '${l.missing} 首没找到',
  if (l.urls > 0) '${l.urls} 条是网址，跳过了',
  if (l.bad > 0) '${l.bad} 首的格式放不了',
].join('，');

// =========================== 听歌区首页的入口 ===========================

/// 没扫过：一行说明加按钮；扫过：有多少首
class LocalEntry extends StatelessWidget {
  final (int, int) count;
  final VoidCallback onTap;
  const LocalEntry({super.key, required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final (n, dirs) = count;
    final can = LocalSongs.can;
    return MzGroup(
      margin: EdgeInsets.zero,
      children: [
        MzRow(
          icon: Icons.library_music_rounded,
          hue: context.mz.music,
          title: n > 0 ? '本地歌' : (can ? '扫描本地歌' : '挑本地歌'),
          sub: n > 0
              ? '$n 首，在 $dirs 个文件夹里。能按文件夹一键建歌单'
              : can
              ? Plat.words('手机里本来就有的歌也能在这儿听、建歌单。只读，不动文件')
              : '从「文件」里挑歌进来，就能在这儿听、建歌单',
          onTap: onTap,
          trailing: n > 0 || tightText(context)
              ? null
              : FilledButton.tonal(
                  onPressed: onTap,
                  child: Text(can ? '扫描' : '去挑'),
                ),
        ),
      ],
    );
  }
}

// =========================== 本地歌页面 ===========================

enum LocalView { folder, artist, all, lists }

extension on LocalView {
  String get label => switch (this) {
    LocalView.folder => '文件夹',
    LocalView.artist => '歌手',
    LocalView.all => '全部',
    LocalView.lists => '歌单文件',
  };
}

/// 一个文件夹，或者一个歌手
class _Group {
  final String key, name, sub;
  final List<Song> songs;
  const _Group(this.key, this.name, this.sub, this.songs);
}

class LocalMusicPage extends StatefulWidget {
  /// 新建歌单时进来挑歌：一进来就是多选，下载过的歌也列出来
  final bool pick;

  /// 给这个歌单加歌
  final Playlist? into;
  const LocalMusicPage({super.key, this.pick = false, this.into});

  @override
  State<LocalMusicPage> createState() => _LocalMusicPageState();
}

class _LocalMusicPageState extends State<LocalMusicPage> {
  /// 正在扫：(找到几首, 正在看哪)。放在外面是因为扫到一半退出去再进来，还得看得见、停得了
  static final _prog = ValueNotifier<(int, String)?>(null);
  static bool _stop = false;

  final _src = LocalTools.I.src;
  final _search = TextEditingController();
  final _sc = ScrollController();
  late final AppLifecycleListener _life;
  bool _busy = _prog.value != null;

  LocalView _view = LocalView.folder;
  _Group? _open; // 点进去看的文件夹 / 歌手
  String _q = '';
  List<Song> _songs = const [];
  List<_Group> _folders = const [], _artists = const [];
  List<LocalList> _lists = const [];

  /// 眼前这一栏的行：_Group、Song、LocalList
  List<Object> _rows = const [];

  /// 搜文件夹、歌手时，下面顺带列出搜到的歌；放歌时就放这一串
  List<Song> _shown = const [];

  late bool _pick = _choosing;
  final _picked = <String, Song>{};
  late final _have = {...?widget.into?.songs.map((s) => s.id)};

  bool _scanned = false, _denied = false, _toSettings = false;
  String _err = '', _note = '';

  /// 进来就是为了挑歌的（新建歌单、给歌单加歌）
  bool get _choosing => widget.pick || widget.into != null;

  @override
  void initState() {
    super.initState();
    _src.addListener(_reload);
    _prog.addListener(_tick);
    // 从系统设置给完权限回来，接着扫，不用再点一次
    _life = AppLifecycleListener(
      onResume: () {
        if (!_toSettings) return;
        _toSettings = false;
        unawaited(_scan());
      },
    );
    _fill();
    unawaited(_readLists());
  }

  @override
  void dispose() {
    _src.removeListener(_reload);
    _prog.removeListener(_tick);
    _life.dispose();
    _search.dispose();
    _sc.dispose();
    super.dispose();
  }

  void _tick() {
    final b = _prog.value != null;
    if (b != _busy && mounted) setState(() => _busy = b);
  }

  void _reload() {
    if (mounted) setState(_fill);
  }

  /// 几千首分组、排序只在东西变了的时候算一次，不放在 build 里
  void _fill() {
    String key(String p) => localKey(p, win: Plat.desktop);
    final lib = {
      for (final s in LocalTools.I.library())
        if (s.local) key(s.path): s,
    };
    // 喵载下载过的，用下载时的名字和封面，和曲库里是同一首
    Song same(Song s) =>
        lib[key(s.path)] ?? lib[key(_src.info(s.path)?.twin ?? '')] ?? s;
    final all = <String, Song>{};
    for (final s in _src.songs) {
      final x = same(s);
      all[x.id] = x;
    }
    final dirs = <String, Map<String, Song>>{}, names = <String, String>{};
    for (final f in _src.folders) {
      names[f.path] = f.name;
      final m = dirs[f.path] ??= {};
      for (final s in f.songs) {
        final x = same(s);
        m[x.id] = x;
      }
    }
    if (_choosing) {
      for (final s in lib.values) {
        if (all.containsKey(s.id)) continue;
        all[s.id] = s;
        final i = s.path.lastIndexOf(RegExp(r'[/\\]'));
        (dirs[i <= 0 ? '/' : s.path.substring(0, i)] ??= {})[s.id] = s;
      }
    }
    int big(_Group a, _Group b) {
      final c = b.songs.length.compareTo(a.songs.length);
      return c != 0 ? c : a.name.compareTo(b.name);
    }

    _songs = all.values.toList()..sort((a, b) => a.title.compareTo(b.title));
    _folders = [
      for (final e in dirs.entries)
        if (e.value.isNotEmpty)
          _Group(
            'd:${e.key}',
            names[e.key] ?? e.value.values.first.folder,
            '${e.value.length} 首 · ${prettyPath(e.key)}',
            e.value.values.toList(),
          ),
    ]..sort(big);
    final by = <String, List<Song>>{};
    for (final s in _songs) {
      (by[s.artist] ??= []).add(s);
    }
    final none = by.remove('');
    _artists = [
      for (final e in by.entries)
        _Group('a:${e.key}', e.key, '${e.value.length} 首', e.value),
    ]..sort(big);
    if (none != null) {
      _artists.add(_Group('a:', '没写歌手的', '${none.length} 首', none));
    }
    _picked.removeWhere((id, _) => !all.containsKey(id));
    if (_view == LocalView.lists && _lists.isEmpty) _view = LocalView.folder;
    if (_open case final o?) {
      _open = [..._folders, ..._artists].where((g) => g.key == o.key).firstOrNull;
    }
    _filter();
  }

  /// 按眼前的一栏和搜索词，算出要列哪些行
  void _filter() {
    final q = _q.toLowerCase();
    bool hit(String s) => s.toLowerCase().contains(q);
    bool song(Song s) => hit(s.title) || hit(s.artist);
    final o = _open;
    if (o != null) {
      _rows = _shown = q.isEmpty ? o.songs : o.songs.where(song).toList();
      return;
    }
    _shown = switch (_view) {
      LocalView.lists => const [],
      _ when q.isNotEmpty => _songs.where(song).toList(),
      LocalView.all => _songs,
      _ => const [],
    };
    _rows = switch (_view) {
      LocalView.all => _shown,
      LocalView.lists => [
        for (final l in _lists)
          if (q.isEmpty || hit(l.name)) l,
      ],
      LocalView.folder || LocalView.artist => [
        for (final g in _view == LocalView.folder ? _folders : _artists)
          if (q.isEmpty || hit(g.name)) g,
        ..._shown,
      ],
    };
  }

  /// 上次扫到的歌单文件，重新读一遍（只存了在哪，没存里面有什么）
  Future<void> _readLists() async {
    try {
      await _src.load();
      final l = [for (final p in _src.listFiles) await _src.readList(p)];
      // 读的工夫里重新扫过了，以扫的为准
      if (!mounted || _scanned || l.isEmpty) return;
      setState(() {
        _lists = l;
        _filter();
      });
    } catch (e) {
      Oops.note('本地歌', '扫到过的歌单文件没读出来，重新扫一遍就有', e);
    }
  }

  void _show(VoidCallback f) {
    setState(() {
      f();
      _filter();
    });
    if (_sc.hasClients) _sc.jumpTo(0);
  }

  // ------------------------- 扫描、权限、文件夹 -------------------------

  Future<void> _scan() async {
    if (_prog.value != null) return;
    setState(() {
      _denied = false;
      _err = _note = '';
    });
    try {
      if (!await _src.askPermission()) {
        if (mounted) setState(() => _denied = true);
        return;
      }
      _stop = false;
      _prog.value = (0, '');
      final r = await _src.scan(
        onProgress: (n, dir) {
          if (_prog.value != null) _prog.value = (n, dir);
        },
        cancelled: () => _stop,
      );
      if (!mounted) return;
      if (r.cancelled) {
        toast(context, '停下了，这次扫到的不算');
        return;
      }
      _scanned = true;
      _lists = r.lists;
      _note = _noteOf(r);
      if (r.songs.isNotEmpty) toast(context, '扫好了，${r.songs.length} 首');
    } catch (e) {
      if (mounted) _err = errText(e);
    } finally {
      _prog.value = null;
      _reload();
    }
  }

  static String _noteOf(LocalScan r) => [
    if (r.full) '歌太多，没全扫完。可以在「扫描设置」里只留常听的文件夹。',
    if (r.short > 0) '跳过了 ${r.short} 个短于 30 秒的。',
    if (r.locked > 0) '有 ${r.locked} 首是网易云、QQ 音乐这类加了密的，只有它们自己的 App 能放。',
    if (r.bad > 0) '有 ${r.bad} 首的格式这里放不了。',
  ].join('\n');

  Future<void> _goSettings() async {
    _toSettings = true;
    final err = await LocalTools.I.settings();
    if (err != null && mounted) {
      _toSettings = false;
      toast(context, '打不开系统设置：$err');
    }
  }

  Future<void> _addDir() async {
    if (await _askDir(context) && mounted) await _scan();
  }

  Future<void> _options() async {
    final was = ([..._src.roots]..sort()).join('\n'), short = _src.skipShort;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (_) => const _ScanSettings(),
    );
    if (!mounted) return;
    final now = ([..._src.roots]..sort()).join('\n');
    if (now != was || _src.skipShort != short) await _scan();
  }

  Future<void> _pickFiles() async {
    try {
      final paths = await LocalTools.I.files('选歌，能一次选好几首');
      if (paths.isEmpty) return;
      final got = await _src.fromFiles(paths);
      if (!mounted) return;
      final no = paths.length - got.length;
      if (got.isEmpty) {
        toast(context, '选的文件都放不了，要选 mp3、m4a、flac 这些');
        return;
      }
      toast(
        context,
        '收进来 ${got.length} 首${no > 0 ? '，有 $no 个放不了或者重复了' : ''}',
      );
      // 刚挑的直接勾上，点一下就能建成歌单
      _show(() {
        _fill();
        _view = LocalView.all;
        _open = null;
        _pick = true;
        _q = '';
        _search.clear();
        final ids = {for (final s in got) s.id};
        for (final s in _songs) {
          if (ids.contains(s.id) && !_have.contains(s.id)) _picked[s.id] = s;
        }
      });
    } catch (e) {
      if (mounted) toast(context, '没选成：${errText(e)}');
    }
  }

  Future<void> _forget() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('清掉扫描结果？'),
        content: Text(
          Plat.words('只是让喵载忘掉扫到过哪些歌，手机里的文件一个都不会动。建好的歌单也还在，想要时再扫一遍就有。'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('不清'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清掉'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _src.forget();
    if (!mounted) return;
    setState(() {
      _lists = const [];
      _scanned = false;
      _note = _err = '';
      _open = null;
      if (!_choosing) _endPick();
      _fill();
    });
    toast(context, '清掉了，文件都还在');
  }

  // ------------------------- 多选、建歌单 -------------------------

  void _endPick() {
    _pick = false;
    _picked.clear();
  }

  List<Song> _free(List<Song> l) => [
    for (final s in l)
      if (!_have.contains(s.id)) s,
  ];

  void _toggle(List<Song> l) {
    final can = _free(l);
    if (can.isEmpty) {
      toast(context, '已经在这个歌单里了');
      return;
    }
    setState(() {
      _pick = true;
      if (can.every((s) => _picked.containsKey(s.id))) {
        for (final s in can) {
          _picked.remove(s.id);
        }
      } else {
        for (final s in can) {
          _picked[s.id] = s;
        }
      }
    });
  }

  /// 勾上的都来自同一个文件夹 / 歌手，就拿它当歌单名
  String _nameFor(Iterable<String> ids) {
    for (final g in [..._folders, ..._artists]) {
      if (g.key == 'a:') continue;
      final own = {for (final s in g.songs) s.id};
      if (ids.every(own.contains)) return g.name;
    }
    return '';
  }

  Future<void> _make(List<Song> songs, String name, {bool ask = false}) async {
    if (songs.isEmpty) return;
    if (ask) {
      final n = await askText(context, '新歌单的名字', init: name, hint: '比如：通勤路上');
      if (n == null || n.trim().isEmpty) return;
      name = n;
    }
    final p = await Music.I.createPlaylist(freeListName(name), songs: songs);
    if (!mounted) return;
    toast(context, '建好了「${p.name}」，${p.songs.length} 首');
    if (widget.pick) {
      Navigator.pop(context, p.id);
    } else {
      setState(_endPick);
    }
  }

  Future<void> _addTo() async {
    final songs = _picked.values.toList();
    final into = widget.into;
    if (into == null) {
      if (await addToPlaylistSheet(context, songs) && mounted) {
        setState(_endPick);
      }
      return;
    }
    try {
      final n = await Music.I.addTo(into.id, songs);
      if (!mounted) return;
      toast(context, '加进去 $n 首');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, errText(e));
    }
  }

  // ------------------------- 界面 -------------------------

  @override
  Widget build(BuildContext context) {
    final into = widget.into;
    final any = _songs.isNotEmpty;
    return PopScope(
      canPop: _open == null && (_choosing || !_pick),
      onPopInvokedWithResult: (did, _) {
        if (did) return;
        if (_open != null) {
          _show(() => _open = null);
        } else {
          setState(_endPick);
        }
      },
      child: Scaffold(
        appBar: HueBar(
          (z) => z.music,
          title: Text(
            into != null
                ? '给「${into.name}」加歌'
                : widget.pick
                ? '挑歌建歌单'
                : '本地歌',
          ),
          actions: [
            if (any && !_choosing)
              IconButton(
                tooltip: _pick ? '不选了' : '多选',
                icon: Icon(
                  _pick ? Icons.close_rounded : Icons.checklist_rounded,
                ),
                onPressed: () => setState(() {
                  if (_pick) {
                    _endPick();
                  } else {
                    _pick = true;
                  }
                }),
              ),
            _menu(any),
          ],
        ),
        bottomNavigationBar: _pick && any
            ? _PickBar(
                count: _picked.length,
                into: into != null,
                onAll: _pickAll,
                onMake: _picked.isEmpty
                    ? null
                    : () => _make(
                        _picked.values.toList(),
                        _nameFor(_picked.keys),
                        ask: true,
                      ),
                onAdd: _picked.isEmpty ? null : _addTo,
              )
            : const MiniPlayer(),
        // 套一层 Builder：底栏已经避让过的高度，里面就不再算一遍
        body: Builder(builder: any ? _list : _nothing),
      ),
    );
  }

  Widget _menu(bool any) => PopupMenuButton<VoidCallback>(
    tooltip: '更多',
    enabled: !_busy,
    onSelected: (f) => f(),
    itemBuilder: (_) => [
      PopupMenuItem(
        value: _scan,
        child: Text(
          _scanned || _src.songs.isNotEmpty ? '重新扫一遍' : '扫描本地歌',
        ),
      ),
      PopupMenuItem(value: _pickFiles, child: const Text('自己挑文件')),
      PopupMenuItem(
        value: () => importListFile(context),
        child: const Text('导入歌单文件'),
      ),
      PopupMenuItem(value: _options, child: const Text('扫描设置')),
      if (_src.songs.isNotEmpty)
        PopupMenuItem(value: _forget, child: const Text('清掉扫描结果')),
    ],
  );

  /// 眼前列出来的全勾上，已经全勾了就全去掉
  void _pickAll() {
    final l = _shown.isNotEmpty
        ? _shown
        : [
            for (final r in _rows)
              if (r is _Group) ...r.songs,
          ];
    if (l.isNotEmpty) _toggle(l);
  }

  /// 一首都没有的时候：正在扫 / 没权限 / 出错 / 没找到 / 还没扫过
  Widget _nothing(BuildContext context) {
    if (_busy) {
      return ListView(
        padding: padWide(context, const EdgeInsets.all(Sp.page)),
        children: [
          _scanning(context),
          const SizedBox(height: Sp.m),
          const MzListSkel(),
        ],
      );
    }
    final z = context.mz;
    final can = LocalSongs.can;
    final Widget main;
    var more = <(String, VoidCallback)>[];
    if (_denied) {
      final no = _src.blocked;
      main = MzEmpty(
        sad: true,
        icon: Icons.lock_outline_rounded,
        hue: z.music,
        title: '没给权限，看不到歌',
        sub: '要在系统设置里把喵载的「音乐和音频」（老系统叫「存储」）打开，才找得到手机里的歌。只读，不动文件。',
        action: no ? '去设置里打开' : '再问一次',
        actionIcon: no ? Icons.settings_rounded : Icons.refresh_rounded,
        onAction: no ? _goSettings : _scan,
      );
      more = [if (!no) ('去设置里打开', _goSettings), ('自己挑文件', _pickFiles)];
    } else if (_err.isNotEmpty) {
      main = MzEmpty(
        sad: true,
        icon: Icons.sync_problem_rounded,
        hue: z.music,
        title: '没扫成',
        sub: _err,
        action: '再扫一次',
        actionIcon: Icons.refresh_rounded,
        onAction: _scan,
      );
      more = [('自己挑文件', _pickFiles)];
    } else if (_scanned) {
      main = MzEmpty(
        sticker: 'search',
        icon: Icons.search_off_rounded,
        hue: z.music,
        title: '一首都没找到',
        sub: [
          can
              ? '歌放在别的文件夹里的话，把那个文件夹加进来再扫。'
              : '把歌放进「文件」App → 我的 iPhone → 喵载 里再扫，或者直接挑。',
          if (_note.isNotEmpty) _note,
        ].join('\n'),
        action: can ? '加文件夹' : '挑歌',
        actionIcon: can ? Icons.create_new_folder_outlined : Icons.add_rounded,
        onAction: can ? _addDir : _pickFiles,
      );
      more = [
        if (can) ('自己挑文件', _pickFiles),
        ('扫描设置', _options),
        ('重新扫一遍', _scan),
      ];
    } else if (can) {
      main = MzEmpty(
        sticker: 'audio',
        icon: Icons.library_music_rounded,
        hue: z.music,
        title: Plat.words('把手机里的歌叫过来'),
        sub: Plat.desktop
            ? '会翻一遍「音乐」和「下载」文件夹，别处的可以自己加。只读，不移动、不改名、不删你的文件。'
            : '找歌要看一眼手机里的音频，所以等下系统会问你给不给权限。只读，不移动、不改名、不删你的文件。',
        action: '开始扫描',
        actionIcon: Icons.search_rounded,
        onAction: _scan,
      );
      more = [
        ('自己挑文件', _pickFiles),
        if (Plat.desktop) ('先加文件夹', _addDir),
      ];
    } else {
      main = MzEmpty(
        sticker: 'audio',
        icon: Icons.library_music_rounded,
        hue: z.music,
        title: '挑几首歌进来',
        sub: 'iPhone 不让 App 自己翻别处的歌，要你从「文件」里挑。喵载留一份在自己的文件夹里，你原来的那首不动。',
        action: '挑歌',
        actionIcon: Icons.add_rounded,
        onAction: _pickFiles,
      );
      more = [('扫一下喵载自己的文件夹', _scan)];
    }
    return CenterScroll(
      child: Padding(
        padding: padSafe(context, const EdgeInsets.only(bottom: Sp.l)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            main,
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Sp.page),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 4,
                children: [
                  for (final (t, f) in more)
                    TextButton(onPressed: f, child: Text(t)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 正在扫的那张卡：找到几首、正在看哪、停下来
  Widget _scanning(BuildContext context) => MzCard(
    child: ValueListenableBuilder(
      valueListenable: _prog,
      builder: (context, p, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('找到 ${p?.$1 ?? 0} 首了', style: Ty.card(context)),
          const SizedBox(height: 4),
          Text(
            p == null || p.$2.isEmpty ? '正在找歌…' : prettyPath(p.$2),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Ty.sub(context),
          ),
          const SizedBox(height: 12),
          const MzBar(null),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => _stop = true,
              child: const Text('先停下'),
            ),
          ),
        ],
      ),
    ),
  );

  /// 列表上面的提示条：正在扫、没权限、没扫成、这次跳过了什么
  Widget? _strip(BuildContext context) {
    if (_busy) return _scanning(context);
    final z = context.mz;
    Widget row(IconData i, String t, String sub, [VoidCallback? f, Widget? x]) =>
        MzGroup(
          margin: EdgeInsets.zero,
          children: [
            MzRow(
              icon: i,
              hue: z.music,
              title: t,
              sub: sub,
              onTap: f,
              trailing: x,
            ),
          ],
        );
    if (_denied) {
      return row(
        Icons.lock_outline_rounded,
        '没给权限，扫不了',
        _src.blocked ? '点这里去系统设置里打开「音乐和音频」' : '点这里再问一次',
        _src.blocked ? _goSettings : _scan,
      );
    }
    if (_err.isNotEmpty) {
      return row(Icons.sync_problem_rounded, '没扫成，点这里再来', _err, _scan);
    }
    if (_note.isNotEmpty) {
      return row(
        Icons.info_outline_rounded,
        '有些没放进来',
        _note,
        null,
        IconButton(
          tooltip: '知道了',
          icon: const Icon(Icons.close_rounded, size: 20),
          onPressed: () => setState(() => _note = ''),
        ),
      );
    }
    if (_choosing && _src.songs.isEmpty) {
      final can = LocalSongs.can;
      return row(
        Icons.library_music_rounded,
        can ? '还没扫过本地歌' : '还没挑过本地歌',
        can
            ? Plat.words('下面只有喵载下载的。点这里扫一下，手机里别处的歌也能挑')
            : '下面只有喵载下载的。点这里从「文件」里挑',
        can ? _scan : _pickFiles,
      );
    }
    return null;
  }

  Widget _list(BuildContext context) {
    final o = _open;
    final strip = _strip(context);
    final side = padWide(context, EdgeInsets.zero);
    final pad = side + const EdgeInsets.symmetric(horizontal: Sp.page);
    return NowTiles(
      builder: (context, now, playing) => CustomScrollView(
        controller: _sc,
        slivers: [
          SliverPadding(
            padding: pad.copyWith(top: Sp.m, bottom: 0),
            sliver: SliverToBoxAdapter(child: _searchBox(context)),
          ),
          if (strip != null)
            SliverPadding(
              padding: pad.copyWith(top: Sp.m, bottom: 0),
              sliver: SliverToBoxAdapter(child: strip),
            ),
          SliverToBoxAdapter(
            child: o == null ? _tabs(context, pad) : _head(context, o, pad),
          ),
          if (_rows.isEmpty)
            SliverToBoxAdapter(
              child: MzEmpty(
                sticker: 'search',
                icon: Icons.search_off_rounded,
                hue: context.mz.music,
                title: '没搜到「$_q」',
                sub: '换个词试试，歌名、歌手、文件夹都能搜。',
              ),
            ),
          SliverPadding(
            padding: side.copyWith(
              left: side.left + 8,
              right: side.right + 8,
              bottom: side.bottom + 20,
            ),
            sliver: SliverList.builder(
              itemCount: _rows.length,
              itemBuilder: (context, i) => switch (_rows[i]) {
                final _Group g => _groupRow(context, g),
                final LocalList l => _fileRow(context, l),
                final Song s => _songRow(s, i, now, playing),
                _ => const SizedBox.shrink(),
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _searchBox(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    OutlineInputBorder line(Color c) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: c),
    );
    return TextField(
      controller: _search,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        hintText: tightText(context) ? '搜歌' : '搜歌名、歌手、文件夹',
        filled: true,
        fillColor: context.mz.card,
        isDense: true,
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: _q.isEmpty
            ? null
            : IconButton(
                tooltip: '清空',
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  _search.clear();
                  _show(() => _q = '');
                },
              ),
        border: line(context.mz.edge),
        enabledBorder: line(context.mz.edge),
        focusedBorder: line(cs.primary),
      ),
      onChanged: (v) => _show(() => _q = v.trim()),
    );
  }

  int _count(LocalView v) => switch (v) {
    LocalView.folder => _folders.length,
    LocalView.artist => _artists.length,
    LocalView.all => _songs.length,
    LocalView.lists => _lists.length,
  };

  Widget _tabs(BuildContext context, EdgeInsets pad) => Padding(
    padding: const EdgeInsets.only(top: Sp.m, bottom: Sp.s),
    child: HDrag(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.only(left: pad.left, right: pad.right),
        child: Row(
          children: [
            for (final v in LocalView.values)
              if (v != LocalView.lists || _lists.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: MzChip(
                    '${v.label} ${_count(v)}',
                    on: v == _view,
                    onTap: () => _show(() => _view = v),
                  ),
                ),
          ],
        ),
      ),
    ),
  );

  /// 点进一个文件夹 / 歌手：名字、几首、播放和建歌单
  Widget _head(BuildContext context, _Group g, EdgeInsets pad) => Padding(
    padding: pad.copyWith(left: pad.left - 8, top: Sp.m, bottom: Sp.s),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: '返回上一层',
              icon: const Icon(Icons.arrow_upward_rounded),
              onPressed: () => _show(() => _open = null),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    g.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Ty.card(context),
                  ),
                  Text(
                    g.sub,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Ty.sub(context),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (!_pick)
          Padding(
            padding: const EdgeInsets.only(left: 8, top: Sp.s),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                MzButton(
                  '播放',
                  icon: Icons.play_arrow_rounded,
                  onTap: () => playSongs(context, g.songs),
                ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.playlist_add_rounded, size: 20),
                  label: const Text('建成歌单'),
                  onPressed: () => _make(g.songs, g.name),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  Widget _groupRow(BuildContext context, _Group g) {
    final can = _pick ? _free(g.songs) : const <Song>[];
    final n = can.where((s) => _picked.containsKey(s.id)).length;
    void open() => _show(() {
      _open = g;
      _q = '';
      _search.clear();
    });
    return MzRow(
      leading: MixCover(songs: g.songs, size: 48, radius: 13),
      title: g.name,
      sub: _pick && n > 0 ? '勾了 $n 首 · ${g.sub}' : g.sub,
      onTap: _pick ? () => _toggle(g.songs) : open,
      onLongPress: () => _toggle(g.songs),
      trailing: _pick
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '看看「${g.name}」里有什么',
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: open,
                ),
                PickMark(
                  n == 0
                      ? false
                      : n == can.length
                      ? true
                      : null,
                ),
              ],
            )
          : _makeButton(
              context,
              '把「${g.name}」一键建成歌单',
              '建歌单',
              () => _make(g.songs, g.key == 'a:' ? '本地歌单' : g.name),
            ),
    );
  }

  /// 行尾的小按钮；屏幕窄、字又大的时候只留图标
  Widget _makeButton(
    BuildContext context,
    String tip,
    String label,
    VoidCallback? f,
  ) => tightText(context)
      ? IconButton(
          tooltip: tip,
          icon: const Icon(Icons.playlist_add_rounded),
          onPressed: f,
        )
      : Tooltip(
          message: tip,
          child: capText(
            FilledButton.tonal(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              onPressed: f,
              child: Text(label),
            ),
          ),
        );

  Widget _fileRow(BuildContext context, LocalList l) {
    final left = l.failed ? '读不了' : listLeft(l);
    return MzRow(
      icon: Icons.queue_music_rounded,
      hue: context.mz.music,
      title: l.name,
      sub: [
        '${l.songs.length} 首${left.isEmpty ? '' : '，$left'}',
        prettyPath(l.path),
      ].join('\n'),
      trailing: _makeButton(
        context,
        '导入「${l.name}」',
        '导入',
        l.songs.isEmpty ? null : () => importLists(context, [l]),
      ),
    );
  }

  Widget _songRow(Song s, int i, String now, bool playing) {
    final had = _have.contains(s.id);
    return SongTile(
      song: s,
      now: s.id == now,
      playing: playing,
      note: had ? '已经在歌单里' : '',
      picked: _pick ? had || _picked.containsKey(s.id) : null,
      onTap: _pick
          ? () => _toggle([s])
          // 前面可能有几个文件夹，歌从它们后面数起
          : () => playSongs(
              context,
              _shown,
              start: i - (_rows.length - _shown.length),
            ),
      onLongPress: () => _toggle([s]),
    );
  }
}

/// 选一个放歌的文件夹加进去。返回加没加上
Future<bool> _askDir(BuildContext context) async {
  try {
    final raw = await LocalTools.I.dir();
    if (raw == null || raw.isEmpty || !context.mounted) return false;
    final dir = Plat.norm(raw);
    if (dir.contains('://')) {
      toast(context, '这个位置拿不到真实路径，换成手机内部存储里的文件夹，或者用「自己挑文件」');
      return false;
    }
    final src = LocalTools.I.src;
    final was = src.roots.length;
    await src.addRoot(dir);
    if (src.roots.length > was) return true;
    if (context.mounted) toast(context, '这个文件夹已经加过了');
  } catch (e) {
    if (context.mounted) toast(context, '没选成：${errText(e)}');
  }
  return false;
}

/// 扫描设置：跳过短的、扫哪些文件夹。关掉后有改动就自动重新扫
class _ScanSettings extends StatefulWidget {
  const _ScanSettings();
  @override
  State<_ScanSettings> createState() => _ScanSettingsState();
}

class _ScanSettingsState extends State<_ScanSettings> {
  final _src = LocalTools.I.src;

  void _short(bool v) => setState(() => _src.skipShort = v);

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    return SafeArea(
      child: SheetScroll(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Sp.page, 0, Sp.page, Sp.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('扫描设置', style: Ty.title(context, 21)),
              const SizedBox(height: 4),
              Text('改了以后，关掉这里会自动重新扫一遍。', style: Ty.sub(context)),
              const SizedBox(height: Sp.m),
              MzGroup(
                children: [
                  MzRow(
                    icon: Icons.timer_outlined,
                    hue: z.music,
                    title: '跳过 30 秒以下的',
                    sub: '铃声、提示音这些不算歌',
                    trailing: Switch(value: _src.skipShort, onChanged: _short),
                    onTap: () => _short(!_src.skipShort),
                  ),
                ],
              ),
              if (LocalSongs.can) ...[
                MzSection(
                  '另外要扫的文件夹',
                  sub: Plat.desktop
                      ? '「音乐」和「下载」本来就会扫，放在别处的加进来'
                      : '系统认得的歌本来就会找到，漏掉的把文件夹加进来',
                ),
                MzGroup(
                  children: [
                    for (final d in _src.roots)
                      MzRow(
                        icon: Icons.folder_outlined,
                        hue: z.music,
                        title: prettyPath(d),
                        trailing: IconButton(
                          tooltip: '不扫这个文件夹了',
                          icon: const Icon(Icons.close_rounded, size: 20),
                          onPressed: () async {
                            await _src.removeRoot(d);
                            if (mounted) setState(() {});
                          },
                        ),
                      ),
                    MzRow(
                      icon: Icons.create_new_folder_outlined,
                      hue: z.music,
                      title: '加文件夹',
                      onTap: () async {
                        await _askDir(context);
                        if (mounted) setState(() {});
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 多选时底下的操作条
class _PickBar extends StatelessWidget {
  final int count;
  final bool into;
  final VoidCallback onAll;
  final VoidCallback? onMake, onAdd;
  const _PickBar({
    required this.count,
    required this.into,
    required this.onAll,
    required this.onMake,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: context.mz.card,
    shape: Border(top: BorderSide(color: context.mz.edge)),
    child: SafeArea(
      top: false,
      // 底栏给的高度上限是整页，不写 heightFactor 会撑满全屏
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Sp.page, 6, Sp.page, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: fitText(
                        Text(
                          count == 0 ? '勾几首歌或者文件夹' : '选了 $count 首',
                          style: Ty.row(context),
                        ),
                      ),
                    ),
                    capText(
                      TextButton(onPressed: onAll, child: const Text('全选')),
                    ),
                  ],
                ),
                Row(
                  children: [
                    if (into)
                      Expanded(
                        child: MzButton(
                          '加进歌单',
                          icon: Icons.playlist_add_rounded,
                          wide: true,
                          height: 46,
                          onTap: onAdd,
                        ),
                      )
                    else ...[
                      Expanded(
                        child: MzButton(
                          '建成歌单',
                          wide: true,
                          height: 46,
                          onTap: onMake,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 46),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          onPressed: onAdd,
                          child: fitText(
                            const Text('加到已有歌单', maxLines: 1),
                            at: Alignment.center,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
