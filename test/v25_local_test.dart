// 扫本地歌：真的在临时文件夹里造小文件（标签的字节自己拼），读标签、认乱码、认歌单文件、
// 扫描的上限和绕圈、去重、存档、不许删用户的文件。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/gbk.dart';
import 'package:bili_helper/local_scan.dart';
import 'package:bili_helper/local_songs.dart';
import 'package:bili_helper/media.dart';
import 'package:bili_helper/music.dart';
import 'package:bili_helper/native.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/song_tags.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 「周杰伦」「晴天」「范特西」的国标码
const zjl = [0xD6, 0xDC, 0xBD, 0xDC, 0xC2, 0xD7];
const qt = [0xC7, 0xE7, 0xCC, 0xEC];
const ftx = [0xB7, 0xB6, 0xCC, 0xD8, 0xCE, 0xF7];

List<int> be(int v, int n) => [for (var i = n - 1; i >= 0; i--) v >> (8 * i) & 255];
List<int> le(int v, int n) => be(v, n).reversed.toList();
List<int> syn(int v) => [for (var i = 3; i >= 0; i--) v >> (7 * i) & 127];
List<int> u16(String s, {bool big = false}) => [
  for (final c in s.codeUnits) ...big ? be(c, 2) : le(c, 2),
];

/// 一帧 MP3，里面写着一共放多少秒
List<int> mpeg([int seconds = 200]) => [
  0xFF, 0xFB, 0x90, 0, //
  ...List.filled(32, 0),
  ...latin1.encode('Xing'), 0, 0, 0, 1,
  ...be((seconds * 44100 / 1152).round(), 4),
  ...List.filled(417 - 48, 0),
];

List<int> id3(
  int ver,
  Map<String, List<int>> frames, {
  int flags = 0,
  bool plainSize = false,
}) {
  final body = [
    for (final e in frames.entries) ...[
      ...latin1.encode(e.key),
      ...switch (ver) {
        2 => be(e.value.length, 3),
        3 => [...be(e.value.length, 4), 0, 0],
        _ => [...plainSize ? be(e.value.length, 4) : syn(e.value.length), 0, 0],
      },
      ...e.value,
    ],
    ...List.filled(20, 0),
  ];
  return [...latin1.encode('ID3'), ver, 0, flags, ...syn(body.length), ...body];
}

List<int> box(String n, List<int> b) => [
  ...be(b.length + 8, 4),
  ...latin1.encode(n),
  ...b,
];

List<int> comments(List<String> l) => [
  ...le(3, 4), ...latin1.encode('abc'), //
  ...le(l.length, 4),
  for (final s in l) ...[...le(utf8.encode(s).length, 4), ...utf8.encode(s)],
];

final jpg = [0xFF, 0xD8, 0xFF, 0xE0, ...List.filled(60, 7)];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  late String dir; // 「用户的文件夹」
  final me = LocalSongs.I;

  File put(String name, List<int> b) => File('$dir/$name')
    ..createSync(recursive: true)
    ..writeAsBytesSync(b);

  SongTags read(String name, List<int> b, {bool picture = false}) =>
      readSongTags(put(name, b).path, picture: picture);

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('local_songs');
    dir = '${tmp.path}/music';
    Directory(dir).createSync();
    Directory('${tmp.path}/app').createSync();
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => '${tmp.path}/app',
    );
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    Plat.desktop = true;
    LocalSongs.testRoots = [dir];
    await me.forget();
  });
  tearDown(() async {
    await me.forget();
    LocalSongs.testRoots = null;
    Plat.desktop = false;
    tmp.deleteSync(recursive: true);
  });

  group('读标签', () {
    test('ID3 2.3：西文栏里塞的国标码、带标记的 UTF-16、时长', () {
      final t = read('a.mp3', [
        ...id3(3, {
          'TIT2': [0, ...qt, 0],
          'TPE1': [1, 0xFF, 0xFE, ...u16('周杰伦'), 0, 0],
          'TALB': [0, ...ftx],
        }),
        ...mpeg(269),
      ]);
      expect((t.title, t.artist, t.album), ('晴天', '周杰伦', '范特西'));
      expect(t.seconds, 269);
    });

    test('ID3 2.2、2.4（几个歌手、长度写错的）、整块去同步', () {
      var t = read('b.mp3', [
        ...id3(2, {
          'TT2': [0, ...latin1.encode('Hello')],
          'TP1': [2, 0xFE, 0xFF, ...u16('周杰伦', big: true)],
        }),
        ...mpeg(),
      ]);
      expect((t.title, t.artist), ('Hello', '周杰伦'));
      final long = 'x' * 150; // 超过 127 才看得出长度写没写错
      t = read('c.mp3', [
        ...id3(4, {
          'TXXX': [3, ...utf8.encode(long)],
          'TIT2': [3, ...utf8.encode('晴天')],
          'TPE1': [3, ...utf8.encode('甲\u0000乙')],
        }, plainSize: true),
        ...mpeg(),
      ]);
      expect((t.title, t.artist), ('晴天', '甲/乙'));
      // FF 后面多塞的 0 要去掉，不然这里的 UTF-16 就错位了
      t = read('d.mp3', [
        ...latin1.encode('ID3'), 3, 0, 0x80, ...syn(10 + 7 + 1), //
        ...latin1.encode('TIT2'), ...be(7, 4), 0, 0,
        1, 0xFF, 0, 0xFE, ...u16('晴天'),
        ...mpeg(),
      ]);
      expect(t.title, '晴天');
    });

    test('只有最老的标签：30 个字节切掉了半个字', () {
      final field = [for (var i = 0; i < 8; i++) ...qt].sublist(0, 29);
      final t = read('e.mp3', [
        ...mpeg(),
        ...latin1.encode('TAG'), 0x41, ...field, //
        ...zjl, ...List.filled(24, 0),
        ...List.filled(128 - 3 - 60, 0),
      ]);
      expect(t.title, 'A${'晴天' * 7}');
      expect(t.artist, '周杰伦');
    });

    test('真的西文不会被认成汉字', () {
      for (final s in ['Beyoncé', 'Größenwahn', 'Motörhead', 'Canção', 'Ágætis']) {
        expect(fixMojibake(s), s);
      }
      expect(fixMojibake(latin1.decode(zjl)), '周杰伦');
      expect(fixMojibake(latin1.decode(utf8.encode('晴天'))), '晴天');
    });

    test('国标码的对照表：常用字、符号、生僻字、没有的', () {
      expect(Gbk.decode([...zjl, 0x41, ...qt]), '周杰伦A晴天');
      expect(Gbk.decode([0xA1, 0xB6, 0xCC, 0xD5, 0x86, 0xB4, 0xA1, 0xB7]), '《陶喆》');
      expect(Gbk.decode([0xB0, 0xA1, 0xF7, 0xFE]), '啊齄'); // 一级第一个、二级最后一个
      expect(Gbk.decode([0x81, 0x40, 0x81, 0x80, 0xFE, 0x4F]), '丂亐\uFA29');
      expect(Gbk.decode([0xD6, 0x41, 0xFF]), contains('\uFFFD'));
      expect(Gbk.guess([0xD6]), isNull);
    });

    test('FLAC、OGG、Opus、M4A、WAV、WMA', () {
      final info = [
        ...List.filled(10, 0), //
        ...be(44100 << 4, 3), 0, ...be(44100 * 100, 4),
        ...List.filled(16, 0),
      ];
      final c = comments(['TITLE=晴天', 'artist=周杰伦', 'ALBUM=叶惠美']);
      var t = read('a.flac', [
        ...latin1.encode('fLaC'), 0, ...be(info.length, 3), ...info, //
        0x84, ...be(c.length, 3), ...c,
      ]);
      expect((t.title, t.artist, t.album, t.seconds), ('晴天', '周杰伦', '叶惠美', 100));

      List<int> page(List<int> pack, int granule) => [
        ...latin1.encode('OggS'), 0, 0, ...le(granule, 8), ...le(9, 4), //
        ...le(0, 8),
        pack.length ~/ 255 + 1,
        ...List.filled(pack.length ~/ 255, 255), pack.length % 255,
        ...pack,
      ];
      t = read('a.ogg', [
        ...page([
          1, ...latin1.encode('vorbis'), 0, 0, 0, 0, 2, ...le(44100, 4), //
          ...List.filled(14, 0),
        ], 0),
        ...page([3, ...latin1.encode('vorbis'), ...c, ...List.filled(300, 0)], 0),
        ...page([1, 2, 3], 44100 * 50),
      ]);
      expect((t.title, t.artist, t.seconds), ('晴天', '周杰伦', 50));
      t = read('a.opus', [
        ...page([
          ...latin1.encode('OpusHead'), 1, 2, ...le(312, 2), ...le(44100, 4), //
          0, 0, 0,
        ], 0),
        ...page([...latin1.encode('OpusTags'), ...c], 0),
        ...page([1, 2, 3], 48000 * 60 + 312),
      ]);
      expect((t.title, t.seconds), ('晴天', 60));

      List<int> item(String n, int type, List<int> v) =>
          box(n, box('data', [...be(type, 4), 0, 0, 0, 0, ...v]));
      t = read('a.m4a', [
        ...box('ftyp', latin1.encode('M4A isom')),
        ...box('mdat', List.filled(20000, 1)),
        ...box('moov', [
          ...box('mvhd', [
            ...List.filled(12, 0), ...be(1000, 4), ...be(123000, 4), //
            ...List.filled(80, 0),
          ]),
          ...box(
            'udta',
            box('meta', [
              0, 0, 0, 0, //
              ...box('hdlr', List.filled(25, 0)),
              ...box('ilst', [
                ...item('\u00A9nam', 1, utf8.encode('晴天')),
                ...item('aART', 1, utf8.encode('群星')),
                ...item('\u00A9alb', 1, utf8.encode('叶惠美')),
                ...item('covr', 13, jpg),
              ]),
            ]),
          ),
        ]),
      ], picture: true);
      expect((t.title, t.artist, t.album, t.seconds), ('晴天', '群星', '叶惠美', 123));
      expect(t.picture, jpg);

      final wav = [
        ...latin1.encode('fmt '), ...le(16, 4), 1, 0, 1, 0, ...le(8000, 4), //
        ...le(1000, 4), 1, 0, 8, 0,
        ...latin1.encode('LIST'), ...le(4 + 8 + 4, 4),
        ...latin1.encode('INFOINAM'), ...le(4, 4), ...qt,
        ...latin1.encode('data'), ...le(40000, 4), ...List.filled(40000, 0),
      ];
      t = read('a.wav', [
        ...latin1.encode('RIFF'), ...le(wav.length + 4, 4), //
        ...latin1.encode('WAVE'), ...wav,
      ]);
      expect((t.title, t.seconds), ('晴天', 40));

      final tail = [0xCF, 0x11, 0xA6, 0xD9, 0, 0xAA, 0, 0x62, 0xCE, 0x6C];
      final ti = u16('晴天'), ar = u16('周杰伦');
      final objs = [
        0xA1, 0xDC, 0xAB, 0x8C, 0x47, 0xA9, ...tail, ...le(104, 8), //
        ...List.filled(40, 0), ...le(93 * 10000000, 8), ...le(0, 8),
        ...le(3000, 8), ...List.filled(16, 0),
        0x33, 0x26, 0xB2, 0x75, 0x8E, 0x66, ...tail,
        ...le(34 + ti.length + ar.length, 8),
        ...le(ti.length, 2), ...le(ar.length, 2), 0, 0, 0, 0, 0, 0, ...ti, ...ar,
      ];
      t = read('a.wma', [
        0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, ...tail, //
        ...le(30 + objs.length, 8), ...le(2, 4), 1, 2, ...objs,
      ]);
      expect((t.title, t.artist, t.seconds), ('晴天', '周杰伦', 90));
    });

    test('乱七八糟的文件不报错', () {
      expect(read('x.mp3', [1, 2, 3]).title, '');
      expect(read('y.mp3', id3(3, {'TIT2': [0, 65]}).sublist(0, 15)).title, '');
      expect(read('z.m4a', [...be(4, 4), ...latin1.encode('ftypxxxxxxxx')]).title, '');
      expect(readSongTags('$dir/没有这个.mp3').seconds, 0);
    });

    test('没写标签的拆文件名，不乱编', () {
      expect(songName('/m/周杰伦 - 晴天.mp3', '', ''), ('晴天', '周杰伦'));
      expect(songName('/m/01. 周杰伦 - 晴天.mp3', '', ''), ('晴天', '周杰伦'));
      expect(songName('/m/晴天 - 周杰伦.mp3', '', '周杰伦'), ('晴天', '周杰伦'));
      expect(songName('/m/周杰伦 - 晴天.mp3', '晴天', '<unknown>'), ('晴天', '周杰伦'));
      // 安卓没读到标签时拿文件名当歌名
      expect(
        songName('/m/周杰伦 - 晴天.mp3', '周杰伦 - 晴天', '<unknown>'),
        ('晴天', '周杰伦'),
      );
      expect(songName('/m/7.11.mp3', '', ''), ('7.11', ''));
      expect(songName('/m/录音.mp3', 'Track 01', ''), ('录音', ''));
    });
  });

  group('扫', () {
    ScanCount walk(ScanAsk a, List<LocalRec> out) =>
        (SongScanner(a, onSong: out.add)..run()).count;
    const exts = {'mp3', 'flac'};

    test('跳过隐藏的、系统的、短的、放不了的、加密的，各记各的数', () {
      put('周杰伦 - 晴天.mp3', mpeg());
      put('周杰伦 - 晴天.jpg', jpg);
      put('.藏/a.mp3', mpeg());
      put('AppData/a.mp3', mpeg());
      put('游戏/.nomedia', []);
      put('游戏/枪声.mp3', mpeg());
      put('叮.mp3', mpeg(3));
      put('无损.ape', [1]);
      put('网易.ncm', [1]);
      put('单.m3u', []);
      put('空的.mp3', []);
      put('封面.txt', [1]);
      final out = <LocalRec>[];
      final c = walk(ScanAsk(exts: exts, roots: [dir]), out);
      expect(out.single.title, '晴天');
      expect(out.single.cover, '$dir/周杰伦 - 晴天.jpg');
      expect((c.short, c.bad, c.locked), (1, 1, 1));
      expect(c.lists, ['$dir/单.m3u']);
      out.clear();
      walk(ScanAsk(exts: exts, roots: [dir], skipShort: false), out);
      expect(out.length, 2);
    });

    test('快捷方式绕圈、两个起点重了、太深、太多', () {
      put('a/1.mp3', mpeg());
      put('a/b/2.mp3', mpeg());
      Link('$dir/a/b/回去').createSync(dir);
      Link('${tmp.path}/另一个名字').createSync(dir);
      var out = <LocalRec>[];
      walk(
        ScanAsk(exts: exts, roots: [dir, '$dir/a', '${tmp.path}/另一个名字', '/没有']),
        out,
      );
      expect(out.map((r) => r.path), ['$dir/a/1.mp3', '$dir/a/b/2.mp3']);
      out = [];
      walk(ScanAsk(exts: exts, roots: [dir], depth: 1), out);
      expect(out.length, 1);
      out = [];
      for (var i = 0; i < 9; i++) {
        put('多/$i.mp3', mpeg());
      }
      final c = walk(ScanAsk(exts: exts, roots: [dir], maxSongs: 5), out);
      expect(out.length, 5);
      expect(c.full, isTrue);
    });

    test('安卓媒体库给的：时间换成毫秒，乱码和没歌手的收拾好', () {
      final out = <LocalRec>[];
      final c = walk(
        ScanAsk(
          exts: exts,
          rows: [
            {
              'path': '/s/a.mp3', 'title': latin1.decode(qt), 'artist': '<unknown>', //
              'album': '叶惠美', 'ms': 269400, 'added': 1700000000, 'size': 9,
            },
            {'path': '/s/a.mp3', 'title': '重的'},
            {'path': '/s/b.amr', 'title': '录音'},
          ],
        ),
        out,
      );
      final r = out.single;
      expect((r.title, r.artist, r.seconds, r.ts), ('晴天', '', 269, 1700000000000));
      expect(c.bad, 1);
    });
  });

  group('歌单文件', () {
    test('m3u：标题、网址、带标记的 UTF-8、国标码', () {
      final t = parseSongList(
        Uint8List.fromList([
          0xEF, 0xBB, 0xBF, //
          ...utf8.encode(
            '#EXTM3U\r\n#PLAYLIST:跑步\r\n#EXTINF:269,周杰伦 - 晴天\r\n.\\歌\\a.mp3\r\n'
            'http://x.com/a.mp3\r\n\r\nb.mp3\r\n',
          ),
        ]),
      );
      expect(t.name, '跑步');
      expect(t.urls, 1);
      expect([for (final l in t.lines) (l.where, l.title)], [
        (r'.\歌\a.mp3', '周杰伦 - 晴天'),
        ('b.mp3', ''), // 上一首的名字不能串到这首
      ]);
      final g = parseSongList(
        Uint8List.fromList([...qt, ...latin1.encode('.mp3\n')]),
      );
      expect(g.lines.single.where, '晴天.mp3');
    });

    test('pls 按编号来', () {
      final t = parseSongList(
        Uint8List.fromList(
          utf8.encode('[playlist]\nFile2=b.mp3\nFile1=a.mp3\nTitle1=甲\nFile10=c.mp3'),
        ),
        pls: true,
      );
      expect([for (final l in t.lines) l.where], ['a.mp3', 'b.mp3', 'c.mp3']);
      expect(t.lines.first.title, '甲');
    });

    test('位置怎么换算', () {
      expect(listTargets(r'..\歌\a.mp3', 'D:/单'), contains('D:/歌/a.mp3'));
      expect(listTargets(r'\歌\a.mp3', 'D:/单'), contains('D:/歌/a.mp3'));
      expect(listTargets(r'C:\歌\a.mp3', 'D:/单'), contains('C:/歌/a.mp3'));
      expect(listTargets('file:///C:/a%20b.mp3', 'D:/单'), ['C:/a b.mp3']);
      expect(listTargets('file:///s/%E6%99%B4.mp3', '/x'), ['/s/晴.mp3']);
      expect(listTargets('../a.mp3', '/x/y'), ['/x/a.mp3']);
    });

    test('对到真的文件：找得到、找不到、别的电脑拷来的、分不清的不瞎猜', () async {
      put('歌/a.mp3', mpeg());
      put('歌/晴天.mp3', [...mpeg(), 1]);
      put('左/同名.mp3', [...mpeg(), 1, 2]);
      put('右/同名.mp3', [...mpeg(), 1, 2, 3]);
      final l = put(
        '单/跑步.m3u8',
        utf8.encode(
          '#EXTINF:1,周杰伦 - 稻香\n../歌/a.mp3\n'
          'E:\\音乐\\晴天.mp3\n没有.mp3\nE:\\音乐\\同名.mp3\nE:\\右\\同名.mp3\n'
          '../歌/a.mp3\nx.ape\nhttps://x.com/y\n',
        ),
      );
      await me.scan();
      final r = await me.readList(l.path);
      expect(r.name, '跑步');
      expect([for (final s in r.songs) s.path], [
        '$dir/歌/a.mp3',
        '$dir/歌/晴天.mp3',
        '$dir/右/同名.mp3',
      ]);
      expect((r.missing, r.urls, r.bad, r.failed), (2, 1, 1, false));
      expect((await me.readList('$dir/没有.m3u')).failed, isTrue);
    });

    test('不在扫的文件夹里的歌，靠歌单认出来，歌手用歌单写的', () async {
      final out = Directory('${tmp.path}/别处')..createSync();
      File('${out.path}/a.mp3').writeAsBytesSync(mpeg());
      put('单.m3u', utf8.encode('#EXTINF:1,周杰伦 - 稻香\n../别处/a.mp3\n'));
      final r = await me.scan();
      expect(r.lists.single.songs.single.title, '稻香');
      expect(r.lists.single.songs.single.artist, '周杰伦');
      expect(Music.I.library().single.title, '稻香');
      expect(me.listFiles, ['$dir/单.m3u']);
    });
  });

  group('进曲库', () {
    Future<void> download(String path, {String title = '下载的'}) =>
        Store.I.addDlRecords([
          DlRecord(
            id: path,
            kind: 'mp3',
            title: title,
            upName: 'UP',
            cover: 'https://i0.hdslb.com/x.jpg',
            label: '',
            paths: [path],
            ts: DateTime.now().millisecondsSinceEpoch,
          ),
        ]);

    test('没扫过就和以前一样；扫完合集、文件夹、歌手都有', () async {
      final d = put('B站小助手/下载.mp3', [...mpeg(), 9]);
      await download(d.path);
      final before = Music.I.library();
      expect(before.length, 1);
      expect(
        Music.I.autoMixes(before).any((x) => x.key == 'local'),
        isFalse,
      );
      for (final (i, n) in ['晴天', '稻香', '七里香'].indexed) {
        put('周杰伦/周杰伦 - $n.mp3', [...mpeg(), ...List.filled(i, 1)]);
      }
      final r = await me.scan();
      expect(r.songs.length, 4);
      expect([for (final f in r.folders) f.name], ['B站小助手', '周杰伦']);
      // 喵载下载的那首还是下载时的名字，没有变成两首
      final lib = Music.I.library();
      expect(lib.length, 4);
      expect(lib.where((s) => s.path == d.path).single.title, '下载的');
      final mix = {for (final x in Music.I.autoMixes(lib)) x.key: x};
      expect(mix['local']!.songs.length, 3);
      expect(mix['recent']!.songs.single.path, d.path); // 扫来的不算「最近下载」
      expect(mix['up:周杰伦']!.songs.length, 3);
      expect(mix['dir:周杰伦']!.songs.length, 3);
      expect(lib.first.id, startsWith('f:'));
      // 放歌时用读好的名字
      final e = AudioEntry(id: 'x', title: '', path: '$dir/周杰伦/周杰伦 - 晴天.mp3');
      expect((e.filled().title, e.filled().artist), ('晴天', '周杰伦'));
    });

    test('下载的又拷了一份、自己存了两份：都只出现一次，按文件夹看两份都在', () async {
      final d = File('${tmp.path}/down/歌.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync([...mpeg(), 5]);
      await download(d.path);
      put('拷的/歌.mp3', [...mpeg(), 5]);
      put('左/同一首.mp3', mpeg());
      put('右/同一首.mp3', mpeg());
      final r = await me.scan();
      final lib = Music.I.library();
      expect(lib.length, 2);
      expect(lib.where((s) => s.path == d.path).length, 1);
      expect({for (final s in r.songs) s.id}, {for (final s in lib) s.id});
      expect(r.folders.length, 3);
      // 下载的那份删了，自己拷的那份就该出来了
      d.deleteSync();
      expect(Music.I.library().any((s) => s.path == '$dir/拷的/歌.mp3'), isTrue);
    });

    test('存档：没变过的文件不重读标签；删掉的文件不再出现；清掉就没了', () async {
      final a = put('a.mp3', [
        ...id3(3, {'TIT2': [0, ...latin1.encode('One')]}),
        ...mpeg(),
      ]);
      final t = DateTime(2026, 1, 1); // 整秒：系统只记得到秒
      a.setLastModifiedSync(t);
      final b = put('b.mp3', mpeg());
      await me.scan();
      final saved = File('${tmp.path}/app/local_songs.json');
      final (recs, _) = decodeLocal(saved.readAsStringSync());
      expect([for (final r in recs) (r.title, r.seconds)], [('One', 200), ('b', 200)]);
      // 内容换了、大小和时间没变：说明用的是存下来的
      a.writeAsBytesSync([
        ...id3(3, {'TIT2': [0, ...latin1.encode('Two')]}),
        ...mpeg(),
      ]);
      a.setLastModifiedSync(t);
      await me.scan();
      expect(me.songs.first.title, 'One');
      b.deleteSync();
      await me.refresh();
      expect([for (final s in Music.I.library()) s.title], ['One']);
      await me.forget();
      expect(Music.I.library(), isEmpty);
      expect(saved.existsSync(), isFalse);
      expect(a.existsSync(), isTrue);
    });

    test('中途叫停：上次扫到的还在', () async {
      put('a.mp3', mpeg());
      await me.scan();
      put('b.mp3', mpeg());
      final r = await me.scan(cancelled: () => true);
      // 太快时可能已经扫完了，两种都对，但不能变成空的
      expect(me.songs.length, r.cancelled ? 1 : 2);
    });

    test('手挑的：放不了的不收，重新扫也留着', () async {
      final f = File('${tmp.path}/x/甲 - 乙.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(mpeg());
      put('a.mp3', [...mpeg(), 1]);
      final l = await me.fromFiles([f.path, '$dir/没有.mp3', '$dir/b.ape']);
      expect((l.single.title, l.single.artist), ('乙', '甲'));
      await me.scan();
      expect({for (final s in Music.I.library()) s.title}, {'乙', 'a'});
    });

    test('自己加的文件夹：去掉最后的斜杠、不重复、也会扫', () async {
      final more = Directory('${tmp.path}/更多')..createSync();
      File('${more.path}/c.mp3').writeAsBytesSync(mpeg());
      await me.addRoot('${more.path}/');
      await me.addRoot(more.path);
      await me.addRoot('content://com.android.externalstorage/tree/x');
      expect(me.roots, [more.path]);
      expect((await me.scan()).songs.single.title, 'c');
      await me.removeRoot(more.path);
      expect(me.roots, isEmpty);
    });

    test('封面要用时才取，取过的记着', () async {
      put('a.mp3', [
        ...id3(3, {
          'APIC': [0, ...latin1.encode('image/jpeg'), 0, 3, 0, ...jpg],
        }),
        ...mpeg(),
      ]);
      put('b/b.mp3', [...mpeg(), 1]);
      await me.scan();
      expect(me.songs.every((s) => s.cover.isEmpty), isTrue);
      final l = await me.withCovers(me.songs, 0);
      final c = l.firstWhere((s) => s.title == 'a').cover;
      expect(File(c).readAsBytesSync(), jpg);
      expect(l.firstWhere((s) => s.title == 'b').cover, '');
      expect(me.songs.firstWhere((s) => s.title == 'a').cover, c);
    });
  });

  test('用户自己的歌删不掉，喵载下载的照样能删', () async {
    final mine = put('我的.mp3', [...mpeg(), 1]);
    final ours = put('下载.mp3', [...mpeg(), 2]);
    await Store.I.addDlRecords([
      DlRecord(
        id: '1',
        kind: 'mp3',
        title: '下载',
        upName: '',
        cover: '',
        label: '',
        paths: [ours.path],
        ts: 1,
      ),
    ]);
    await me.scan();
    expect(me.isMine(mine.path), isTrue);
    expect(me.isMine(ours.path), isFalse);
    expect(await Native.delete([mine.path, ours.path]), 1);
    expect(mine.existsSync(), isTrue);
    expect(ours.existsSync(), isFalse);
  });
}
