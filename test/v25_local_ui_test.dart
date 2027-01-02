// 本地歌的界面：一键建歌单、重名、多选、加到已有歌单、导入歌单文件、中途停下、没权限、
// 一首都没有、几千首、小屏大字。扫描换成假的，不碰真文件。
import 'dart:async';

import 'package:bili_helper/local_scan.dart';
import 'package:bili_helper/local_songs.dart';
import 'package:bili_helper/music.dart';
import 'package:bili_helper/pages/local_music_page.dart';
import 'package:bili_helper/pages/music_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _song(String dir, String title, [String artist = '']) =>
    Song(path: '$dir/$title.mp3', title: title, artist: artist);

final _hua = [
  _song('/sd/Music/华语', '晴天', '周杰伦'),
  _song('/sd/Music/华语', '夜曲', '周杰伦'),
  _song('/sd/Music/华语', '十年', '陈奕迅'),
];
final _quiet = [_song('/sd/Music/纯音乐', '雨声'), _song('/sd/Music/纯音乐', '海浪')];
final _all = [..._hua, ..._quiet];

List<LocalFolder> _foldersOf(List<Song> l) {
  final m = <String, List<Song>>{};
  for (final s in l) {
    (m[s.path.substring(0, s.path.lastIndexOf('/'))] ??= []).add(s);
  }
  return [
    for (final e in m.entries)
      LocalFolder(e.key, e.key.split('/').last, e.value),
  ];
}

/// 假的扫描：[next] 是这次会扫到的
class _Fake extends ChangeNotifier implements LocalSongs {
  List<Song> next = _all, now = [];
  List<LocalList> nextLists = [];
  int short = 0, locked = 0, asked = 0, scans = 0, forgot = 0;
  bool grant = true;
  Object? error;

  /// 不是 null 时扫描停在半路，等它放行
  Completer<void>? gate;

  @override
  bool blocked = false;
  @override
  bool skipShort = true;
  @override
  List<String> roots = [];
  @override
  List<String> listFiles = [];
  final files = <String, LocalList>{};

  void have(List<Song> l) {
    now = l;
    notifyListeners();
  }

  @override
  List<Song> get songs => now;
  @override
  List<LocalFolder> get folders => _foldersOf(now);
  @override
  LocalRec? info(String path) => null;
  @override
  Future<void> load() async {}

  @override
  Future<bool> askPermission() async {
    asked++;
    return grant;
  }

  @override
  Future<LocalScan> scan({
    void Function(int found, String dir)? onProgress,
    bool Function()? cancelled,
  }) async {
    scans++;
    onProgress?.call(12, '/sd/Music/华语');
    await gate?.future;
    if (error != null) throw error!;
    if (cancelled?.call() ?? false) {
      return LocalScan(next, cancelled: true);
    }
    have(next);
    return LocalScan(
      next,
      folders: _foldersOf(next),
      lists: nextLists,
      short: short,
      locked: locked,
    );
  }

  @override
  Future<void> addRoot(String dir) async => roots = [...roots, dir];
  @override
  Future<void> removeRoot(String dir) async =>
      roots = [...roots.where((x) => x != dir)];

  @override
  Future<List<Song>> fromFiles(List<String> paths) async {
    final l = [
      for (final p in paths)
        if (p.endsWith('.mp3')) Song(path: p, title: p.split('/').last),
    ];
    have([...now, ...l]);
    return l;
  }

  @override
  Future<LocalList> readList(String path) async => files[path]!;
  @override
  Future<List<LocalList>> readLists(List<String> paths) async => [
    for (final p in paths) files[p]!,
  ];

  @override
  Future<void> forget() async {
    forgot++;
    have([]);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Tools extends LocalTools {
  _Tools(this.src);
  @override
  final _Fake src;
  List<String> picks = [];
  String? folder;
  List<Song> downloads = [];
  int opened = 0;

  @override
  List<Song> library() => [...downloads, ...src.now];
  @override
  Future<List<String>> files(String title) async => picks;
  @override
  Future<String?> dir() async => folder;
  @override
  Future<String?> settings() async {
    opened++;
    return null;
  }
}

late _Fake _fake;
late _Tools _tools;

Future<void> _some(WidgetTester t, [int n = 4]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _open(
  WidgetTester t,
  Widget page, {
  double w = 392,
  double h = 850,
  double scale = 1,
  Brightness b = Brightness.light,
}) async {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: appTheme(b),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: page,
    ),
  );
  await _some(t);
}

/// 点一下，再等弹窗、提示条都走完
Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await _some(t);
}

/// 提示条两秒多才收，挡着底下的按钮
Future<void> _quietDown(WidgetTester t) => _some(t, 10);

Future<void> _menu(WidgetTester t, String item) async {
  await _tap(t, find.byTooltip('更多'));
  await _tap(t, find.text(item));
}

Playlist _named(String n) => Music.I.playlists.firstWhere((p) => p.name == n);
List<String> _titles(Playlist p) => [for (final s in p.songs) s.title];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    _fake = _Fake();
    LocalTools.I = _tools = _Tools(_fake);
  });
  tearDown(() {
    LocalTools.I = const LocalTools();
    Plat.desktop = false;
    Plat.ios = false;
  });

  test('歌单重名自动加数字，空名字也有得叫', () async {
    expect(freeListName(' 华语 '), '华语');
    await Music.I.createPlaylist('华语');
    expect(freeListName('华语'), '华语 2');
    await Music.I.createPlaylist('华语 2');
    expect(freeListName('华语'), '华语 3');
    expect(freeListName('  '), '本地歌单');
  });

  group('建歌单', () {
    testWidgets('一个文件夹一键建成歌单，再点一次自动叫「2」', (t) async {
      _fake.now = _all;
      await _open(t, const LocalMusicPage());
      final btn = find.byTooltip('把「华语」一键建成歌单');
      await _tap(t, btn);
      expect(find.textContaining('建好了「华语」，3 首'), findsOneWidget);
      expect(_titles(_named('华语')).toSet(), {'晴天', '夜曲', '十年'});
      await _quietDown(t);
      await _tap(t, btn);
      expect(_named('华语 2').songs.length, 3);
      expect(Music.I.playlists.length, 2);
    });

    testWidgets('歌手那栏也能一键建', (t) async {
      _fake.now = _all;
      await _open(t, const LocalMusicPage());
      await _tap(t, find.text('歌手 3'));
      expect(find.text('没写歌手的'), findsOneWidget);
      await _tap(t, find.byTooltip('把「周杰伦」一键建成歌单'));
      expect(_titles(_named('周杰伦')).toSet(), {'晴天', '夜曲'});
    });

    testWidgets('长按勾一个文件夹，再勾一首歌，建成一个歌单', (t) async {
      _fake.now = _all;
      await _open(t, const LocalMusicPage());
      await t.longPress(find.text('纯音乐'));
      await _some(t);
      expect(find.text('选了 2 首'), findsOneWidget);
      await _tap(t, find.text('全部 5'));
      expect(find.text('选了 2 首'), findsOneWidget, reason: '换一栏不能把勾丢了');
      await _tap(t, find.text('晴天'));
      expect(find.text('选了 3 首'), findsOneWidget);
      await _tap(t, find.text('建成歌单'));
      await t.enterText(find.byType(TextField).last, '睡前');
      await _tap(t, find.text('好'));
      expect(_titles(_named('睡前')).toSet(), {'雨声', '海浪', '晴天'});
      expect(find.textContaining('选了'), findsNothing, reason: '建完就不在多选了');
    });

    testWidgets('再点一下就去掉；一首没勾时按钮按不动', (t) async {
      _fake.now = _all;
      await _open(t, const LocalMusicPage());
      await _tap(t, find.byTooltip('多选'));
      await _tap(t, find.text('华语'));
      expect(find.text('选了 3 首'), findsOneWidget);
      await _tap(t, find.text('华语'));
      expect(find.text('勾几首歌或者文件夹'), findsOneWidget);
      await _tap(t, find.text('建成歌单'));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('勾几首加到已有的歌单，已经有的不加第二遍', (t) async {
      final p = await Music.I.createPlaylist('通勤', songs: [_hua.first]);
      _fake.now = _all;
      await _open(t, const LocalMusicPage());
      await t.longPress(find.text('华语'));
      await _some(t);
      await _tap(t, find.text('加到已有歌单'));
      await _tap(t, find.text('通勤'));
      expect(find.text('加进去 2 首'), findsOneWidget);
      expect(Music.I.playlists.single.id, p.id);
      expect(Music.I.playlists.single.songs.length, 3);
      expect(find.textContaining('选了'), findsNothing);
    });

    testWidgets('搜歌名：在文件夹那栏也搜得到歌，勾的是搜到的那首', (t) async {
      _fake.now = _all;
      await _open(t, const LocalMusicPage());
      await t.enterText(find.byType(TextField), '夜曲');
      await _some(t);
      expect(find.text('华语'), findsNothing);
      await t.longPress(find.text('夜曲').last);
      await _some(t);
      expect(find.text('选了 1 首'), findsOneWidget);
      await t.enterText(find.byType(TextField), '没有这首');
      await _some(t);
      expect(find.text('没搜到「没有这首」'), findsOneWidget);
    });

    testWidgets('点进文件夹看得到里面的歌，按返回回到文件夹', (t) async {
      _fake.now = _all;
      await _open(t, const LocalMusicPage());
      await _tap(t, find.text('华语'));
      expect(find.text('晴天'), findsOneWidget);
      expect(find.text('纯音乐'), findsNothing);
      await t.binding.handlePopRoute();
      await _some(t);
      expect(find.byType(LocalMusicPage), findsOneWidget);
      expect(find.text('纯音乐'), findsOneWidget);
    });

    testWidgets('电脑上右键等于长按', (t) async {
      Plat.desktop = true;
      _fake.now = _all;
      await _open(t, const LocalMusicPage(), w: 1400, h: 900);
      await t.tap(
        find.text('华语'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await _some(t);
      expect(find.text('选了 3 首'), findsOneWidget);
      Plat.desktop = false;
    });
  });

  group('从歌单、听歌区进来', () {
    testWidgets('歌单里点「加歌」：下载过的也列着，已经有的不重复加', (t) async {
      final p = await Music.I.createPlaylist('通勤', songs: [_hua.first]);
      _fake.now = _all;
      _tools.downloads = [_song('/sd/Music/B站小助手', '下载的歌')];
      await _open(t, PlaylistPage(id: p.id));
      await _tap(t, find.text('加歌'));
      expect(find.text('给「通勤」加歌'), findsOneWidget);
      await _tap(t, find.text('全部 6'));
      expect(find.textContaining('已经在歌单里'), findsOneWidget);
      await _tap(t, find.text('晴天').last);
      expect(find.textContaining('选了'), findsNothing);
      await _quietDown(t);
      await _tap(t, find.text('下载的歌'));
      await _tap(t, find.text('夜曲'));
      await _tap(t, find.text('加进歌单'));
      expect(find.byType(LocalMusicPage), findsNothing);
      expect(_titles(Music.I.playlists.single), ['晴天', '下载的歌', '夜曲']);
      expect(find.text('夜曲'), findsOneWidget, reason: '回来就看得到');
    });

    testWidgets('新建有三种：空的、从本地歌里挑、导入歌单文件', (t) async {
      _fake.now = _all;
      await _open(t, const MusicHomePage());
      await _tap(t, find.text('新建'));
      expect(find.text('空的歌单'), findsOneWidget);
      expect(find.text('导入歌单文件'), findsOneWidget);
      await _tap(t, find.text('从本地歌里挑'));
      await _tap(t, find.text('华语'));
      await _tap(t, find.text('建成歌单'));
      await _tap(t, find.text('好')); // 名字已经填好了文件夹名
      expect(_named('华语').songs.length, 3);
      expect(find.byType(PlaylistPage), findsOneWidget, reason: '建好就进去看');
    });

    testWidgets('听歌区的入口：没扫过有按钮，扫过显示多少首', (t) async {
      await _open(t, const MusicHomePage());
      expect(find.text('扫描本地歌'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '扫描'), findsOneWidget);
      _fake.have(_all);
      await _some(t);
      expect(find.text('扫描本地歌'), findsNothing);
      expect(find.textContaining('5 首，在 2 个文件夹里'), findsOneWidget);
    });
  });

  group('扫描', () {
    testWidgets('先说清楚，点了才要权限；扫完列出来', (t) async {
      await _open(t, const LocalMusicPage());
      expect(find.textContaining('只读'), findsOneWidget);
      expect((_fake.asked, _fake.scans), (0, 0));
      _fake
        ..short = 7
        ..locked = 2;
      await _tap(t, find.text('开始扫描'));
      expect((_fake.asked, _fake.scans), (1, 1));
      expect(find.text('华语'), findsOneWidget);
      expect(find.textContaining('7 个短于 30 秒'), findsOneWidget);
      expect(find.textContaining('2 首是网易云'), findsOneWidget);
    });

    testWidgets('没给权限：不扫，说清楚怎么办，能再问', (t) async {
      _fake.grant = false;
      await _open(t, const LocalMusicPage());
      await _tap(t, find.text('开始扫描'));
      expect(_fake.scans, 0);
      expect(find.text('没给权限，看不到歌'), findsOneWidget);
      _fake.grant = true;
      await _tap(t, find.text('再问一次'));
      expect(find.text('华语'), findsOneWidget);
    });

    testWidgets('系统不再弹框了：带去设置，回来接着扫', (t) async {
      _fake
        ..grant = false
        ..blocked = true;
      await _open(t, const LocalMusicPage());
      await _tap(t, find.text('开始扫描'));
      expect(find.text('再问一次'), findsNothing);
      await _tap(t, find.text('去设置里打开'));
      expect(_tools.opened, 1);
      _fake.grant = true;
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        t.binding.handleAppLifecycleStateChanged(s);
      }
      await _some(t);
      expect(_fake.scans, 1);
      expect(find.text('华语'), findsOneWidget);
    });

    testWidgets('扫到一半停下：看得到进度，停了不留半截', (t) async {
      _fake.gate = Completer();
      await _open(t, const LocalMusicPage());
      await _tap(t, find.text('开始扫描'));
      expect(find.text('找到 12 首了'), findsOneWidget);
      await _tap(t, find.text('先停下'));
      _fake.gate!.complete();
      await _some(t);
      expect(find.text('停下了，这次扫到的不算'), findsOneWidget);
      expect(find.text('华语'), findsNothing);
      expect(find.text('开始扫描'), findsOneWidget);
    });

    testWidgets('扫到一半退出去再进来，还停得了', (t) async {
      _fake.gate = Completer();
      await _open(t, const LocalMusicPage());
      await _tap(t, find.text('开始扫描'));
      await t.pumpWidget(const SizedBox());
      await _open(t, const LocalMusicPage());
      expect(find.text('找到 12 首了'), findsOneWidget);
      await _tap(t, find.text('先停下'));
      _fake.gate!.complete();
      await _some(t);
      expect(find.text('开始扫描'), findsOneWidget);
    });

    testWidgets('一首都没找到：加文件夹再扫', (t) async {
      _fake.next = [];
      await _open(t, const LocalMusicPage());
      await _tap(t, find.text('开始扫描'));
      expect(find.text('一首都没找到'), findsOneWidget);
      _tools.folder = 'content://tree/abc';
      await _tap(t, find.text('加文件夹'));
      expect(_fake.roots, isEmpty);
      expect(_fake.scans, 1);
      await _quietDown(t);
      _tools.folder = '/sd/我的歌';
      _fake.next = _all;
      await _tap(t, find.text('加文件夹'));
      expect(_fake.roots, ['/sd/我的歌']);
      expect(find.text('华语'), findsOneWidget);
    });

    testWidgets('扫的时候出错：说出来，能再扫', (t) async {
      _fake.error = StateError('系统的媒体库没读出来');
      await _open(t, const LocalMusicPage());
      await _tap(t, find.text('开始扫描'));
      expect(find.text('系统的媒体库没读出来'), findsOneWidget);
      _fake.error = null;
      await _tap(t, find.text('再扫一次'));
      expect(find.text('华语'), findsOneWidget);
    });

    testWidgets('关掉「跳过 30 秒以下的」，关上设置就重新扫；没改就不扫', (t) async {
      _fake.now = _all;
      await _open(t, const LocalMusicPage());
      await _menu(t, '扫描设置');
      await t.tapAt(const Offset(10, 10));
      await _some(t);
      expect(_fake.scans, 0);
      await _menu(t, '扫描设置');
      await _tap(t, find.byType(Switch));
      await t.tapAt(const Offset(10, 10));
      await _some(t);
      expect(_fake.skipShort, isFalse);
      expect(_fake.scans, 1);
    });

    testWidgets('清掉扫描结果要先问，说明不删文件', (t) async {
      _fake.now = _all;
      await _open(t, const LocalMusicPage());
      await _menu(t, '清掉扫描结果');
      expect(find.textContaining('文件一个都不会动'), findsOneWidget);
      await _tap(t, find.text('不清'));
      expect(_fake.forgot, 0);
      await _menu(t, '清掉扫描结果');
      await _tap(t, find.text('清掉'));
      expect(_fake.forgot, 1);
      expect(find.text('开始扫描'), findsOneWidget);
    });

    testWidgets('iPhone：自己挑文件，挑完就勾好了', (t) async {
      Plat.ios = true;
      _tools.picks = ['/x/a.mp3', '/x/b.mp3', '/x/说明.txt'];
      await _open(t, const LocalMusicPage());
      expect(find.text('开始扫描'), findsNothing);
      await _tap(t, find.text('挑歌'));
      expect(find.textContaining('收进来 2 首，有 1 个'), findsOneWidget);
      expect(find.text('选了 2 首'), findsOneWidget);
      Plat.ios = false;
    });
  });

  group('歌单文件', () {
    final some = LocalList('/sd/开车.m3u8', '开车', _hua, missing: 2, urls: 1);
    final none = LocalList('/sd/旧的.pls', '旧的', const [], missing: 9);

    testWidgets('扫到的单独一栏，导入时说有几首没找到', (t) async {
      _fake.nextLists = [some, none];
      await _open(t, const LocalMusicPage());
      await _tap(t, find.text('开始扫描'));
      await _tap(t, find.text('歌单文件 2'));
      expect(find.textContaining('3 首，2 首没找到'), findsOneWidget);
      // 一首都对不上的导不了
      await _tap(t, find.byTooltip('导入「旧的」'));
      expect(Music.I.playlists, isEmpty);
      await _quietDown(t);
      await _tap(t, find.byTooltip('导入「开车」'));
      expect(find.text('导入好了'), findsOneWidget);
      expect(find.textContaining('2 首没找到，1 条是网址'), findsWidgets);
      expect(_titles(_named('开车')), ['晴天', '夜曲', '十年']);
    });

    testWidgets('重开页面，上次扫到的歌单文件还在', (t) async {
      _fake
        ..now = _all
        ..listFiles = [some.path]
        ..files[some.path] = some;
      await _open(t, const LocalMusicPage());
      expect(find.text('歌单文件 1'), findsOneWidget);
    });

    testWidgets('从「新建」里导入：挑错文件会说；没扫过就提醒先扫', (t) async {
      await _open(t, const MusicHomePage());
      _tools.picks = ['/sd/照片.jpg'];
      await _tap(t, find.text('新建'));
      await _tap(t, find.text('导入歌单文件'));
      expect(find.textContaining('.m3u8'), findsOneWidget);
      expect(Music.I.playlists, isEmpty);
      await _quietDown(t);
      _tools.picks = [none.path];
      _fake.files[none.path] = none;
      await _tap(t, find.text('新建'));
      await _tap(t, find.text('导入歌单文件'));
      expect(find.text('没导入成'), findsOneWidget);
      expect(find.textContaining('先扫描一遍本地歌'), findsOneWidget);
      expect(Music.I.playlists, isEmpty);
    });
  });

  testWidgets('几千首只画看得见的那些', (t) async {
    _fake.now = [
      for (var i = 0; i < 4000; i++)
        _song('/sd/Music/$i', '歌$i', '人${i % 900}'),
    ];
    await _open(t, const LocalMusicPage());
    await _tap(t, find.text('全部 4000'));
    expect(find.byType(SongTile).evaluate().length, lessThan(40));
    await _tap(t, find.text('歌手 900'));
    expect(t.takeException(), isNull);
  });

  const long = '一个名字特别特别特别特别特别特别特别长的文件夹';
  final longs = [
    for (var i = 0; i < 6; i++)
      _song('/sd/Music/$long$i', '一首名字很长很长很长很长很长很长的歌$i', '名字也很长很长很长的歌手$i'),
  ];
  for (final (w, h, scale) in [
    (320.0, 568.0, 2.0),
    (568.0, 320.0, 2.0),
    (1400.0, 900.0, 1.0),
  ]) {
    for (final b in Brightness.values) {
      testWidgets('${w.round()}×${h.round()}、字号 ×$scale、${b.name}：哪种样子都不溢出', (
        t,
      ) async {
        void fine(String what) =>
            expect(t.takeException(), isNull, reason: what);
        Future<void> see(Widget p, String what) async {
          await t.pumpWidget(const SizedBox());
          await _open(t, p, w: w, h: h, scale: scale, b: b);
          fine(what);
        }

        await see(const LocalMusicPage(), '没扫过');
        await see(const MusicHomePage(), '首页没扫过');
        _fake
          ..grant = false
          ..blocked = true;
        await see(const LocalMusicPage(), '没扫过');
        await _tap(t, find.text('开始扫描'));
        fine('没权限');
        _fake
          ..grant = true
          ..next = [];
        await see(const LocalMusicPage(), '没扫过');
        await _tap(t, find.text('开始扫描'));
        fine('没找到');
        _fake
          ..next = longs
          ..short = 3
          ..nextLists = [
            LocalList(
              '/sd/$long.m3u',
              long,
              longs,
              missing: 3,
              urls: 2,
              bad: 1,
            ),
          ]
          ..gate = Completer();
        await see(const LocalMusicPage(), '没扫过');
        await _tap(t, find.text('开始扫描'));
        fine('正在扫');
        _fake.gate!.complete();
        await _some(t, 10);
        fine('扫完了');
        await _tap(t, find.text('歌单文件 1'));
        fine('歌单文件');
        await _tap(t, find.text('全部 6'));
        fine('全部');
        await _tap(t, find.byTooltip('多选'));
        await _tap(t, find.text('全选'));
        fine('多选');
        await _menu(t, '扫描设置');
        fine('扫描设置');
        await see(const MusicHomePage(), '首页扫过');
        await _tap(t, find.text('新建'));
        fine('新建');
        final p = await Music.I.createPlaylist(long, songs: [longs.first]);
        await see(PlaylistPage(id: p.id), '歌单页');
        await see(LocalMusicPage(into: p), '给歌单加歌');
      });
    }
  }
}
