// v1.6：锁屏 / 通知的歌信息和按钮、清晰度旁的大小、AI 的歌单 / 播放器工具、工具按组加载
import 'package:audio_service/audio_service.dart';
import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_more.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/lyrics.dart';
import 'package:bili_helper/media.dart';
import 'package:bili_helper/music.dart';
import 'package:bili_helper/pages/ai_open.dart' show aiPageNames;
import 'package:bili_helper/song_meta.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/third_party/just_audio_bg.dart' show compactIndices;
import 'package:bili_helper/widgets.dart' show pickDlPlan;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

DlRecord rec(
  String id,
  String kind,
  String title,
  String up,
  List<String> paths, {
  String cover = '',
}) => DlRecord(
  id: id,
  kind: kind,
  title: title,
  upName: up,
  cover: cover,
  label: '',
  paths: paths,
  ts: 1,
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
  });

  group('本地歌的标题 / UP / 封面', () {
    test('标题去掉扩展名、多选下载的尾巴、BV 号', () {
      expect(cleanSongTitle('晴天.mp3'), '晴天');
      expect(cleanSongTitle('晴天 [M4A].m4a'), '晴天');
      expect(cleanSongTitle('晴天 [1080P 高清]'), '晴天');
      expect(cleanSongTitle('晴天 [BV1xx411c7mD].mp3'), '晴天');
      expect(cleanSongTitle('【2026冬日】这个冬天'), '【2026冬日】这个冬天');
      expect(cleanSongTitle('.mp3'), '.mp3'); // 拆完是空的就留着原样
    });

    test('有下载记录：用记录里的视频标题、UP、封面', () {
      final h = [
        rec('a', 'mp3', '这个冬天，你那里下雪了吗', '摸鱼点歌机', [
          '/m/摸鱼点歌机 - 这个冬天.mp3',
        ], cover: 'https://i0.hdslb.com/x.jpg'),
      ];
      final m = SongMetaFinder.of('/m/摸鱼点歌机 - 这个冬天.mp3', history: h);
      expect(m.title, '这个冬天，你那里下雪了吗');
      expect(m.artist, '摸鱼点歌机');
      expect(m.cover, 'https://i0.hdslb.com/x.jpg');
    });

    test('没有下载记录：从文件名拆「UP - 标题」，不带 .mp3', () {
      final m = SongMetaFinder.of(
        '/m/摸鱼点歌机 - 【2026冬日超长宝藏歌单】“这个冬天，你那里下雪了吗”.mp3',
        history: const [],
      );
      expect(m.artist, '摸鱼点歌机');
      expect(m.title, '【2026冬日超长宝藏歌单】“这个冬天，你那里下雪了吗”');
      expect(m.title.endsWith('.mp3'), isFalse);
    });

    test('音频记录没封面：从同一个视频的其他下载记录里拿', () {
      final h = [
        rec('a', 'mp3', '夜曲', '', ['/m/夜曲.mp3']),
        rec('b', 'video', '夜曲', '周同学', [
          '/v/夜曲.mp4',
        ], cover: 'https://i0.hdslb.com/y.jpg'),
      ];
      final m = SongMetaFinder.of('/m/夜曲.mp3', history: h);
      expect(m.cover, 'https://i0.hdslb.com/y.jpg');
      expect(m.artist, '周同学');
    });

    test('交给系统的那份：没作者时专辑留空（不会显示「喵载」），有作者时带上', () {
      const noUp = AudioEntry(id: '1', title: '歌', path: '/m/歌.mp3');
      final a = mediaItemOf(noUp);
      expect(a.artist, isNull);
      expect(a.album, isNull);
      const withUp = AudioEntry(
        id: '2',
        title: '歌',
        artist: 'UP',
        cover: 'https://i0.hdslb.com/z.jpg',
      );
      final b = mediaItemOf(withUp);
      expect(b.artist, 'UP');
      expect(b.album, '喵载');
      expect('${b.artUri}', 'https://i0.hdslb.com/z.jpg@480w.jpg');
    });

    test('B站 图床要缩略图，别家的图不动', () {
      expect(
        CoverCache.small('//i0.hdslb.com/a.jpg'),
        'https://i0.hdslb.com/a.jpg@480w.jpg',
      );
      expect(
        CoverCache.small('https://i0.hdslb.com/a.jpg@100w.jpg'),
        'https://i0.hdslb.com/a.jpg@100w.jpg',
      );
      expect(CoverCache.small('https://x.com/a.jpg'), 'https://x.com/a.jpg');
    });
  });

  test('通知收起时：上一首 / 暂停 / 下一首', () {
    final controls = [
      MediaControl.skipToPrevious,
      MediaControl.rewind,
      MediaControl.pause,
      MediaControl.fastForward,
      MediaControl.skipToNext,
      MediaControl.stop,
    ];
    expect(compactIndices(controls), [0, 2, 4]);
  });

  group('清晰度旁的大小', () {
    final data = {
      'timelength': 200000,
      'dash': {
        'duration': 200,
        'video': [
          {'id': 80, 'codecs': 'avc1.640032', 'bandwidth': 2000000},
          {'id': 80, 'codecs': 'hev1.1.6', 'bandwidth': 1000000},
          {'id': 64, 'codecs': 'avc1.64001F', 'bandwidth': 1000000},
        ],
        'audio': [
          {'id': 30280, 'bandwidth': 320000},
          {'id': 30216, 'bandwidth': 64000},
        ],
      },
    };

    test('码率 × 时长 / 8，按下载设置的编码挑', () {
      final s = estimateSizes(data, mp3Kbps: 320)!;
      expect(s.seconds, 200);
      expect(s.video[80], (2320000 * 200 / 8).round());
      expect(s.video[64], (1320000 * 200 / 8).round());
      expect(s.m4a, (320000 * 200 / 8).round());
      expect(s.mp3, (320000 * 200 / 8).round());
      final h = estimateSizes(data, codec: 'hevc')!;
      expect(h.video[80], (1320000 * 200 / 8).round());
      expect(estimateSizes({'durl': []}), isNull);
    });

    test('文字', () {
      expect(sizeText(58000000), '约 55 MB');
      expect(sizeText(3 * 1024 * 1024), '约 3.0 MB');
      expect(sizeText(2 * 1024 * 1024 * 1024), '约 2.0 GB');
      expect(sizeText(0), '');
    });
  });

  group('AI 工具按组加载', () {
    test('每个工具都有归属（常用或某一组），组名不重复', () {
      final grouped = {for (final g in aiToolGroups) ...g.tools};
      for (final t in aiTools) {
        expect(
          aiCoreTools.contains(t.name) || grouped.contains(t.name),
          isTrue,
          reason: '${t.name} 没分组',
        );
      }
      final keys = aiToolGroups.map((g) => g.key).toList();
      expect(keys.toSet().length, keys.length);
      expect(aiTools.map((t) => t.name).toSet().length, aiTools.length);
    });

    test('没打开的组不带，打开了才带；关掉的组少很多', () {
      final none = pickTools(aiTools, {});
      final names = none.map((t) => t.name).toSet();
      expect(names.containsAll(aiCoreTools), isTrue);
      expect(names.contains('like'), isFalse);
      expect(names.contains('playlist'), isFalse);
      expect(none.length, lessThan(aiTools.length ~/ 2));
      final music = pickTools(aiTools, {'music'}).map((t) => t.name).toSet();
      expect(
        music.containsAll({'playlist', 'playlist_auto', 'lyrics'}),
        isTrue,
      );
      expect(music.contains('coin'), isFalse);
    });

    test('按用户的话和用过的工具猜要开哪组', () {
      expect(guessGroups('暂停一下', const []), contains('music'));
      expect(guessGroups('帮我建个歌单', const []), contains('music'));
      expect(guessGroups('给这个视频点赞', const []), contains('interact'));
      expect(guessGroups('下载 1080P', const []), contains('download'));
      expect(guessGroups('今天打卡了吗', const []), contains('study'));
      expect(guessGroups('你好', const []), isEmpty);
      expect(guessGroups('你好', const ['coin']), contains('interact'));
    });

    test('open_page 能选的页面和真正能打开的一一对应', () {
      final t = aiMoreTools.firstWhere((t) => t.name == 'open_page');
      final opts = ((t.props['page'] as Map)['enum'] as List).toSet();
      expect(opts, aiPageNames.keys.toSet());
    });

    test('目录里每组都有，打开的标出来', () {
      final t = toolCatalog({'music'});
      for (final g in aiToolGroups) {
        expect(t.contains(g.key), isTrue);
      }
      expect(t.contains('听歌，已打开'), isTrue);
    });
  });

  group('AI 的歌单工具', () {
    Future<String> run(
      String name,
      Map<String, dynamic> args, {
      bool ok = true,
    }) async => (await AiMore.run(
      AiCall('1', name, args),
      confirm: (_, _) async => ok,
    ))!;

    setUp(() async {
      for (final p in Music.I.playlists) {
        await Music.I.deletePlaylist(p.id);
      }
      await Music.I.createPlaylist(
        '学习',
        songs: const [
          Song(path: '/m/a.mp3', title: '钢琴 雨夜', artist: '琴房'),
          Song(path: '/m/b.mp3', title: '晴天', artist: '周同学'),
          Song(path: '/m/c.mp3', title: '夜曲', artist: '周同学'),
        ],
      );
    });

    test('看、建、加（模糊找歌）、删、挪、排序、改名、删歌单', () async {
      expect(await run('playlist', {'action': 'list'}), contains('学习（3 首）'));
      final show = await run('playlist', {'action': 'show', 'name': '学习'});
      expect(show, contains('1. 钢琴 雨夜 — 琴房'));
      expect(
        await run('playlist', {
          'action': 'create',
          'name': '周同学',
          'songs': ['晴天', '夜曲', '不存在的歌'],
        }),
        allOf(contains('放进 2 首'), contains('没找到：不存在的歌')),
      );
      expect(
        await run('playlist', {
          'action': 'add',
          'name': '周同学',
          'songs': ['钢琴'],
        }),
        contains('加到「周同学」1 首'),
      );
      expect(
        await run('playlist', {
          'action': 'remove',
          'name': '周同学',
          'indexes': [1],
        }),
        contains('拿掉了 1 首：晴天'),
      );
      expect(
        await run('playlist', {
          'action': 'move',
          'name': '学习',
          'from': 3,
          'to': 1,
        }),
        contains('《夜曲》挪到了第 1 首'),
      );
      expect(
        Music.I.playlists.firstWhere((p) => p.name == '学习').songs.first.title,
        '夜曲',
      );
      expect(
        await run('playlist', {
          'action': 'sort',
          'name': '学习',
          'sort': 'title',
        }),
        contains('按歌名'),
      );
      expect(
        await run('playlist', {
          'action': 'rename',
          'name': '学习',
          'new_name': '刷题时听',
        }),
        contains('改名叫「刷题时听」'),
      );
      expect(
        await run('playlist', {'action': 'delete', 'name': '刷题时听'}, ok: false),
        '用户取消了',
      );
      expect(Music.I.playlists.any((p) => p.name == '刷题时听'), isTrue);
      expect(
        await run('playlist', {'action': 'delete', 'name': '刷题时听'}),
        contains('删掉了歌单'),
      );
      expect(Music.I.playlists.any((p) => p.name == '刷题时听'), isFalse);
    });

    test('「我喜欢」：加和拿掉', () async {
      expect(
        await run('playlist', {
          'action': 'add',
          'name': '我喜欢',
          'songs': ['晴天'],
        }),
        contains('加到「我喜欢」1 首'),
      );
      expect(Music.I.isLiked('f:/m/b.mp3'), isTrue);
      expect(
        await run('playlist', {
          'action': 'remove',
          'name': '我喜欢',
          'songs': ['晴天'],
        }),
        contains('拿掉了 1 首'),
      );
      expect(Music.I.isLiked('f:/m/b.mp3'), isFalse);
    });

    test('没在放歌时播放器、歌词好好说', () async {
      expect(await run('player', {'action': 'status'}), '现在没有在放歌');
      expect(await run('player', {'action': 'pause'}), contains('music_play'));
      expect(await run('lyrics', {'action': 'status'}), contains('没有在放歌'));
    });

    test('单词卡：加词只收「word|意思」', () async {
      final r = await run('words', {
        'action': 'add',
        'items': ['serendipity|意外发现好东西', '中文|不行', 'novel'],
      });
      expect(r, contains('加了 1 个新词'));
      expect(r, contains('格式不对没加'));
    });

    test('不是这里的工具交回去', () async {
      expect(
        await AiMore.run(
          AiCall('1', 'like', const {}),
          confirm: (_, _) async => true,
        ),
        isNull,
      );
    });
  });

  test('找歌、读时间、写 LRC', () {
    const pool = [
      Song(path: '/1', title: '晴天（钢琴版）合集 一小时', artist: 'A'),
      Song(path: '/2', title: '晴天', artist: '周同学'),
      Song(path: '/3', title: '夜曲', artist: '周同学'),
    ];
    expect(matchSong(pool, '晴天')!.path, '/2');
    expect(matchSong(pool, '周同学 夜曲')!.path, '/3');
    expect(matchSong(pool, '稻香'), isNull);
    expect(parsePos('1:23'), const Duration(seconds: 83));
    expect(parsePos('1:02:03'), const Duration(seconds: 3723));
    expect(parsePos(90), const Duration(seconds: 90));
    expect(parsePos('abc'), isNull);
    final lrc = toLrc([(at: const Duration(milliseconds: 61500), text: '第一句')]);
    expect(lrc.trim(), '[01:01.50]第一句');
    expect(parseLyrics(lrc).first.text, '第一句');
  });

  testWidgets('下载面板：清晰度和音频格式旁标上大小', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await Store.I.setList('dlLastKinds', ['video', 'mp3']);
    final sizes = Future.value(
      const DlSizes(
        {80: 58000000, 64: 30 * 1024 * 1024},
        8000000,
        8000000,
        200,
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => pickDlPlan(c, sizes: sizes),
              child: const Text('开'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('开'));
    await t.pumpAndSettle();
    expect(find.text('1080P · 约 55 MB'), findsOneWidget);
    expect(find.text('720P · 约 30 MB'), findsOneWidget);
    expect(find.text('360P'), findsOneWidget); // 拿不到的档不标
    expect(find.textContaining('M4A（不转码，最快） · 约 7.6 MB'), findsOneWidget);
    expect(find.textContaining('大小按 B站 给的码率估算'), findsOneWidget);
  });
}
