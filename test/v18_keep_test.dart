// v1.8：存档读不出来时先留原件，绝不拿空的盖掉。
// 每个测试都先弄坏一份存档，再像平时那样接着用，看旧的还在不在。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_study.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/backup.dart';
import 'package:bili_helper/gaokao.dart';
import 'package:bili_helper/keep.dart';
import 'package:bili_helper/lesson.dart';
import 'package:bili_helper/mcp.dart';
import 'package:bili_helper/memory.dart';
import 'package:bili_helper/music.dart';
import 'package:bili_helper/notebook.dart';
import 'package:bili_helper/safe_prefs.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/store_file.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/study_merge.dart';
import 'package:bili_helper/subs.dart';
import 'package:bili_helper/words.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_windows/shared_preferences_windows.dart';

Future<void> _fresh([Map<String, Object> m = const {}]) async {
  SharedPreferences.setMockInitialValues(m);
  await Store.I.init();
}

/// 背过的 [n] 个词，格式和 App 存的一样
Map<String, dynamic> _prog(int n) => {
  for (final (i, c) in WordBook.I.builtin.take(n).indexed)
    c.key: WordProg(
      box: 1 + i % 5,
      due: '2026-12-${10 + i % 15}',
      last: '2026-12-0${1 + i % 9}',
      misses: i % 4,
      stab: 1.5 + i,
      diff: 5,
    ).toJson(),
};

List<String> _raws(String key) => [
  for (final k in Keep.all)
    if (k.key == key) k.raw,
];

/// 存不进去的存储（空间满了）
class _Full extends InMemorySharedPreferencesStore {
  _Full() : super.empty();
  @override
  Future<bool> setValue(String t, String k, Object v) async => false;
}

class _FakeWinPath extends PathProviderWindows {
  _FakeWinPath(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationSupportPath() async => dir;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('从坏掉的 JSON 里捡', () {
    test('在任何一个字断掉，前面完整的条目一条不少', () {
      final m = _prog(40);
      final raw = jsonEncode(m);
      final keys = m.keys.toList();
      for (var cut = 1; cut < raw.length; cut++) {
        final (got, whole) = Salvage.map(raw.substring(0, cut));
        expect(whole, isFalse);
        // 断点之前已经写完整的有几条
        var full = 0;
        var at = 1;
        for (final k in keys) {
          at += jsonEncode(k).length + 1 + jsonEncode(m[k]).length;
          if (at > cut) break;
          full++;
          at++;
        }
        expect(got.keys, keys.take(full), reason: '断在第 $cut 个字');
        for (final k in got.keys) {
          expect(got[k], m[k]);
        }
      }
    });

    test('列表断掉也一样', () {
      final l = [
        for (var i = 0; i < 12; i++)
          {'id': 'm$i', 't': '第 $i 条，带引号 " 和 ] } 的\\话', 'ts': i},
      ];
      final raw = jsonEncode(l);
      var most = 0;
      for (var cut = 1; cut < raw.length; cut++) {
        final (got, _) = Salvage.list(raw.substring(0, cut));
        expect(got, l.take(got.length));
        expect(got.length, greaterThanOrEqualTo(most));
        most = got.length;
      }
      expect(most, 12);
    });

    test('断在最后一个数字中间，那条不能要（123 会变成 12）', () {
      expect(Salvage.map('{"a":10,"b":12').$1, {'a': 10});
    });

    test('中间一条坏了，后面的接着读', () {
      final m = _prog(20);
      final keys = m.keys.toList();
      final raw = jsonEncode(m);
      final bad = jsonEncode({keys[5]: m[keys[5]]});
      final piece = bad.substring(1, bad.length - 1);
      for (final junk in [
        piece.replaceFirst('"b":', '"b"'),
        piece.replaceFirst('}', '|'),
        '${keys[5]}#乱码',
        piece.replaceFirst('"d"', '"d'),
      ]) {
        final (got, whole) = Salvage.map(raw.replaceFirst(piece, junk));
        expect(whole, isFalse);
        final lost = keys.where((k) => !got.containsKey(k)).length;
        expect(lost, lessThanOrEqualTo(3), reason: junk);
        // 捡回来的都得是真的，不能把坏掉那条肚子里的东西当成词
        for (final k in got.keys) {
          expect(got[k], m[k], reason: '$junk → $k');
        }
      }
    });

    test('笔记本里的视频不会被当成笔记本', () {
      final one = {
        'id': 'nb1',
        'name': '力学',
        'srcs': [
          {'b': 'BV1', 't': '一'},
          {'b': 'BV2', 't': '二'},
          {'b': 'BV3', 't': '三'},
        ],
      };
      final raw = jsonEncode([one, one, one]);
      for (var cut = 1; cut < raw.length; cut++) {
        for (final j in Salvage.list(raw.substring(0, cut)).$1) {
          expect((j as Map)['id'], 'nb1', reason: '断在第 $cut 个字');
        }
      }
      // 第一本少了个括号
      final (got, _) = Salvage.list(raw.replaceFirst('}]', '}'));
      expect(got.length, 2);
      expect(got.every((j) => (j as Map)['id'] == 'nb1'), isTrue);
      // 头一本开头就坏了，后面两本还在
      expect(Salvage.list(raw.replaceFirst('"nb1"', '"nb1')).$1.length, 2);
    });

    test('随便怎么改几个字都不会崩，也不会卡住', () {
      final raw = jsonEncode(_prog(60));
      final r = Random(7);
      final sw = Stopwatch()..start();
      for (var i = 0; i < 1500; i++) {
        final u = raw.codeUnits.toList();
        for (var k = 0; k < 1 + r.nextInt(4); k++) {
          u[r.nextInt(u.length)] = r.nextInt(128);
        }
        Salvage.map(String.fromCharCodes(u));
        Salvage.list(String.fromCharCodes(u));
      }
      expect(sw.elapsed, lessThan(const Duration(seconds: 30)));
    });
  });

  group('单词进度', () {
    test('300 个词里坏了一条：再背一个，别的都在，原件一个字没动', () async {
      final m = _prog(300);
      final keys = m.keys.toList();
      m[keys[100]] = '坏了'; // 以前这一条会让整份变空
      final raw = jsonEncode(m);
      await _fresh({'wordProg': raw});

      expect(WordBook.I.prog.length, 299);
      await WordBook.I.grade('brandnew', false);

      final now = jsonDecode(Store.I.str('wordProg')) as Map;
      expect(now.length, 300, reason: '299 个旧的 + 刚背的这个');
      for (final k in keys.where((k) => k != keys[100])) {
        expect(now[k], m[k], reason: k);
      }
      expect(_raws('wordProg'), [raw]);

      // 接着背很多次，原件还是那一份，没被动过
      for (var i = 0; i < 50; i++) {
        await WordBook.I.grade('word$i', i.isEven);
      }
      expect(_raws('wordProg'), [raw]);
      expect((jsonDecode(Store.I.str('wordProg')) as Map).length, 350);
    });

    test('存到一半断了：前半截接着用，原件留好', () async {
      final m = _prog(300);
      final raw = jsonEncode(m);
      final half = raw.substring(0, raw.length ~/ 2);
      await _fresh({'wordProg': half});
      final n = WordBook.I.prog.length;
      expect(n, inInclusiveRange(140, 160));
      await WordBook.I.grade('brandnew', true);
      expect((jsonDecode(Store.I.str('wordProg')) as Map).length, n + 1);
      expect(_raws('wordProg'), [half]);
    });

    test('整份都是乱码：从头开始，但原件在', () async {
      await _fresh({'wordProg': '\u0000\u0000乱码'});
      expect(WordBook.I.prog, isEmpty);
      await WordBook.I.grade('brandnew', true);
      expect(_raws('wordProg'), ['\u0000\u0000乱码']);
    });

    test('写了日志，日志里没有存档的内容', () async {
      final m = _prog(5)..['secretword'] = 1;
      await _fresh({'wordProg': jsonEncode(m)});
      WordBook.I.prog;
      await Future<void>.delayed(Duration.zero);
      expect(Store.I.logs.single, contains('「单词进度」有 1 条读不出来，读出了 5 条'));
      expect(Store.I.logs.join(), isNot(contains('secretword')));
      WordBook.I.prog; // 界面会反复读，不能反复记
      WordBook.I.prog;
      await Future<void>.delayed(Duration.zero);
      expect(Store.I.logs.length, 1);
    });

    test('好好的存档不留原件、不写日志', () async {
      final raw = jsonEncode(_prog(300));
      await _fresh({'wordProg': raw});
      for (var i = 0; i < 20; i++) {
        await WordBook.I.grade('word$i', true);
      }
      expect(Keep.all, isEmpty);
      expect(Store.I.logs, isEmpty);
    });
  });

  group('别的存档也一样', () {
    final v = VideoItem(
      aid: 1,
      bvid: 'BV1xx',
      title: '圆周运动',
      upMid: 2,
      upName: '老师',
      pubTs: 3,
    );
    final song = Song(bvid: 'BV1song', title: '晴天', ts: 1);
    final q = QuizQ.open('为什么天是蓝的', '散射');

    // 键 → (坏掉的原件, 平时会触发保存的操作, 保存以后好的那条还在不在)
    final cases = <String, (Object, Future<void> Function(), bool Function())>{
      'wordCards': (
        '[{"w":"quark","m":"n. 夸克","src":"ai"},"坏"]',
        () => WordBook.I.add([const WordCard('gluon', 'n. 胶子')]),
        () => WordBook.I.extra.map((c) => c.w).join() == 'gluonquark',
      ),
      'studyWrong': (
        jsonEncode([
          WrongQ('BV1', 1, '一节课', q, 5).toJson(),
          {'q': null, 'bvid': 'BV2'},
        ]),
        () => WrongBook.answered('BV3', 1, '新课', QuizQ.open('新题', ''), false),
        () => WrongBook.all().length == 2,
      ),
      'notebooks': (
        jsonEncode([
          Notebook('nb1', '力学', [NbSrc.of(v)]).toJson(),
          {'id': 'nb2', 'name': 3, 'srcs': '坏'},
        ]),
        () async => Notebooks.create('电学', [v]),
        () => Notebooks.all().any((n) => n.name == '力学'),
      ),
      'lessonLog': (
        '[{"bvid":"BV1a","cid":1,"title":"老课","at":5},7]',
        () async => Lessons.log(v, 9),
        () => Lessons.all().length == 2,
      ),
      'aiMemory': (
        '[{"id":"1","t":"用户喜欢 1080P","ts":1},[]]',
        () async {
          AiMemory.I
            ..load()
            ..items.add(MemItem('2', '新的'));
          await AiMemory.I.save();
        },
        () {
          AiMemory.I.load();
          return AiMemory.I.items.map((e) => e.text).join('|') ==
              '用户喜欢 1080P|新的';
        },
      ),
      'aiChats': (
        '[{"id":"a","title":"第一个","ts":3,"m":[]},{"id":"b","m":[1]},{"id":"c","title":"第三个","ts":1,"m":[]}]',
        () async {
          await AiAgent.I.load();
          await AiAgent.I.remove(AiChat('x'));
        },
        () => AiAgent.I.chats.map((c) => c.id).join() == 'ac',
      ),
      'playlists': (
        jsonEncode([
          {
            'id': 'pl1',
            'name': '学习用',
            'songs': [song.toJson(), '坏的一首'],
          },
        ]),
        () async => Music.I.createPlaylist('新歌单'),
        () => Music.I.playlists.first.songs.single.title == '晴天',
      ),
      'musicLiked': (
        jsonEncode([song.toJson(), null]),
        () async =>
            Music.I.toggleLike(Song(bvid: 'BV1new', title: '新的', ts: 2)),
        () => Music.I.liked.length == 2,
      ),
      'musicPlays': (
        '{"b:1":12,"b:2":"坏"}',
        () => Music.I.played('b:3'),
        () => Music.I.plays['b:1'] == 12,
      ),
      'gkTicks': (
        '{"2026-12-20":["phy"],"2026-12-21":5}',
        () => Gaokao.tick('eng', true),
        () => Gaokao.ticks['2026-12-20']!.contains('phy'),
      ),
      'gkExams': (
        '[{"name":"期末","at":"2027-01-20T09:00:00"},{"name":"坏"}]',
        () => Gaokao.setExams([...Gaokao.exams, Gaokao.defaultExam]),
        () => Gaokao.exams.length == 2,
      ),
      'subs': (
        ['{"mid":1,"name":"甲"}', '{坏'],
        () async => SubWatch.I.add(UpInfo(mid: 2, name: '乙', face: '')),
        () => SubWatch.I.subs.map((s) => s.name).join() == '甲乙',
      ),
      'dlHist': (
        ['{"id":"1","title":"旧视频","paths":[]}', '断了'],
        () => Store.I.addDlRecord(
          DlRecord(
            id: '2',
            kind: 'video',
            title: '新视频',
            upName: '',
            cover: '',
            label: '',
            paths: const [],
            ts: 1,
          ),
        ),
        () => Store.I.dlHistory.length == 2,
      ),
      'atLists': (
        ['{"name":"同学","ups":[]}', '[]'],
        () => Store.I.setAtLists([
          ...Store.I.atLists,
          AtList(name: '新', ups: []),
        ]),
        () => Store.I.atLists.length == 2,
      ),
    };

    for (final e in cases.entries) {
      test('${Keep.labelOf(e.key)}：坏的跳过，好的还在，原件留着', () async {
        final (raw, act, ok) = e.value;
        await _fresh({e.key: raw});
        await act();
        expect(ok(), isTrue, reason: '好的那条丢了');
        expect(_raws(e.key), [raw is List ? jsonEncode(raw) : raw]);
        await act();
        expect(_raws(e.key).length, 1, reason: '同一份只留一次');
      });
    }

    test('凡是要护着的存档，断掉以后直接写新的，也会先留原件', () async {
      for (final k in Keep.names.keys) {
        if (k == 'mcpSecrets') continue; // 本来就不是 JSON，解密那里单独管
        await _fresh({k: '{"a":{"b":1},"c'});
        await Store.I.setStr(k, '{}');
        expect(_raws(k), ['{"a":{"b":1},"c'], reason: k);
      }
    });

    test('考试全删光了就是空的，读坏了才用默认的高考', () async {
      await _fresh({'gkExams': '[]'});
      expect(Gaokao.exams, isEmpty);
      await _fresh({'gkExams': '坏'});
      expect(Gaokao.exams.single.name, '高考');
    });
  });

  group('原件本身', () {
    test('同一份存档最多留 5 份，扔掉的是内容最少的', () async {
      await _fresh();
      for (final n in [5, 9, 2, 7, 6]) {
        expect(Keep.put('wordProg', 'x' * n), isTrue);
      }
      expect(Keep.put('wordProg', 'yyy'), isTrue, reason: '比最短的那份长');
      expect(_raws('wordProg').map((r) => r.length).toSet(), {5, 9, 7, 6, 3});
      expect(Keep.put('wordProg', 'z'), isFalse);
      expect(Keep.put('wordProg', 'x' * 9), isFalse, reason: '一样的不重复留');
    });

    test('不进备份，也不进局域网同步', () async {
      await _fresh({'wordProg': '{"bad'});
      WordBook.I.prog;
      expect(Keep.all, isNotEmpty);
      final text = utf8.decode(Backup.exportBytes());
      expect(text, isNot(contains(Keep.prefix)));
    });

    test('清空全部数据会一起删掉；内存里的下载记录也不会写回来', () async {
      await _fresh({
        'wordProg': '{"bad',
        'dlHist': ['{"id":"1","title":"旧视频","paths":[]}'],
      });
      WordBook.I.prog;
      expect(Store.I.dlHistory.length, 1);
      await Store.I.wipeAll();
      expect(Keep.all, isEmpty);
      expect(Store.I.dlHistory, isEmpty);
    });

    test('插件的 Key 解不开：换新的之前先留着旧的', () async {
      await _fresh({
        'mcpServers': '[{"id":"s1","name":"地图","url":"https://a.com/mcp"}]',
        'mcpSecrets': 'p:!!!不是 base64',
      });
      Mcp.load();
      await Mcp.loadSecrets(); // 里面会顺手存一次
      expect(_raws('mcpSecrets'), ['p:!!!不是 base64']);
      expect(Keep.all.single.secret, isTrue, reason: '带 Key 的不给导出');
    });

    test('导入备份：这台的坏了，也先留原件再合并，读得出来的不丢', () async {
      final mine = _prog(30);
      final half = jsonEncode(mine);
      await _fresh({'wordProg': half.substring(0, half.length - 40)});
      final theirs = jsonEncode({
        'zebra': WordProg(box: 2, due: '2026-12-20').toJson(),
      });
      final text = jsonEncode({
        'app': 'bili-helper',
        'kind': 'settings',
        'items': [
          {'k': 'wordProg', 't': 's', 'v': theirs},
        ],
      });
      await Backup.importText(text);
      final p = WordBook.I.prog;
      expect(p['zebra']!.box, 2);
      expect(p.length, greaterThanOrEqualTo(29));
      expect(_raws('wordProg').length, 1);
    });

    test('合并时也从断掉的那份里捡', () {
      final a = jsonEncode(_prog(10));
      final out = mergeStudy(
        'wordProg',
        a.substring(0, a.length - 20),
        jsonEncode({'zebra': WordProg(box: 1).toJson()}),
      );
      expect((jsonDecode('$out') as Map).length, 10);
    });
  });

  group('存储本身出问题', () {
    test('类型不对：当没有，不抛错，原件留着', () async {
      await _fresh({'wordProg': 5, 'dlQn': '80', 'autoLike': 'x', 'ups': 'y'});
      expect(WordBook.I.prog, isEmpty);
      expect(Store.I.dlQn, 80);
      expect(Store.I.autoLike, isFalse);
      expect(Store.I.selectedUps, isEmpty);
      expect(_raws('wordProg'), ['5']);
    });

    test('关注名单里坏一个，页面照样打得开', () async {
      await _fresh({
        'ups': ['{"mid":1,"name":"甲"}', '坏'],
        'noCoin': ['1', 'x'],
        'done': ['7', ''],
      });
      expect(Store.I.selectedUps.single.name, '甲');
      expect(Store.I.noCoinMids, {1});
      expect(Store.I.doneAids, {7});
    });

    test('没存上（空间满了）会说一声', () async {
      final keep = SharedPreferencesStorePlatform.instance;
      addTearDown(() => SharedPreferencesStorePlatform.instance = keep);
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = _Full();
      await Store.I.init();
      var told = 0;
      SafePrefs.onSaveFail = () => told++;
      addTearDown(() => SafePrefs.onSaveFail = null);
      await WordBook.I.grade('apple', true);
      expect(told, greaterThan(0));
    });
  });

  group('整个设置文件坏了', () {
    late Directory dir;
    final bus = TestDefaultBinaryMessengerBinding.instance;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('v18_');
      bus.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => dir.path,
      );
      Plat.desktop = true;
    });
    tearDown(() {
      Plat.desktop = false;
      dir.deleteSync(recursive: true);
    });

    File file() => File('${dir.path}/shared_preferences.json');

    /// 用真的电脑版存储插件，从磁盘上重新打开一次
    Future<void> reopen({bool guard = true}) async {
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = SharedPreferencesWindows()
        ..pathProvider = _FakeWinPath(dir.path);
      if (guard) await StoreFile.before();
      await Store.I.init();
      if (guard) await StoreFile.after();
    }

    Future<void> fill() async {
      await reopen();
      await Store.I.setStr('wordProg', jsonEncode(_prog(200)));
      await Store.I.setFlag('devMode', true);
      await Store.I.setList('planWeak', ['物理', '英语']);
      await Store.I.setStr('aiKey', 'sk-should-not-be-copied');
      Store.I.mp3SpeedX = 2; // 小数存成 2，读回来要认得
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    test('以前：文件断一截，App 根本打不开', () async {
      await fill();
      final s = file().readAsStringSync();
      file().writeAsStringSync(s.substring(0, s.length ~/ 2));
      await expectLater(reopen(guard: false), throwsFormatException);
    });

    test('断一截：原件留着，读得出来的接着用，缺的用上次抄的补', () async {
      await fill();
      await StoreFile.snapshot(force: true);
      await WordBook.I.grade('zebra', true); // 抄完以后又背了一个
      final s = file().readAsStringSync();
      final broken = s.substring(0, s.length ~/ 2);
      file().writeAsStringSync(broken);

      await reopen();
      expect(WordBook.I.prog.length, greaterThanOrEqualTo(200));
      expect(Store.I.devMode, isTrue);
      expect(Store.I.list('planWeak'), ['物理', '英语']);
      expect(Store.I.mp3SpeedX, 2.0);
      expect(StoreFile.fixed, isNotEmpty);
      final kept = await StoreFile.files();
      expect(kept.single.readAsStringSync(), broken);
      expect(jsonDecode(file().readAsStringSync()), isA<Map>());
      expect(Store.I.logs.join(), contains('设置文件坏了'));
    });

    test('变成空文件（断电常见）：用上次抄的补回来', () async {
      for (final bad in ['', '\u0000' * 4096]) {
        await fill();
        await StoreFile.snapshot(force: true);
        file().writeAsStringSync(bad);
        await reopen();
        expect(WordBook.I.prog.length, 200, reason: '${bad.length} 字');
      }
    });

    test('抄的那份不带 Key，也不带原件', () async {
      await fill();
      await Keep.put('wordProg', '坏的') ? null : fail('没留上');
      await StoreFile.snapshot(force: true);
      final s = File('${dir.path}/settings_good.json').readAsStringSync();
      expect(s, isNot(contains('sk-should-not')));
      expect(s, isNot(contains(Keep.prefix)));
      expect(s, contains('wordProg'));
    });

    test('一天只抄一次，换新的时上一份还在', () async {
      await fill();
      await StoreFile.snapshot();
      final f = File('${dir.path}/settings_good.json');
      final t = f.lastModifiedSync();
      await StoreFile.snapshot();
      expect(f.lastModifiedSync(), t);
      f.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
      await StoreFile.snapshot();
      expect(File('${dir.path}/settings_good_old.json').existsSync(), isTrue);
    });

    test('只有一份存档剩半截：缺的从抄的那份里补，原件留着', () async {
      await fill();
      await StoreFile.snapshot(force: true);
      final half = Store.I.str('wordProg').substring(0, 3000);
      await Store.I.setStr('wordProg', half);
      await reopen();
      expect(WordBook.I.prog.length, 200);
      expect(_raws('wordProg'), [half]);
    });

    test('刚装好、或者清空过数据：不会冒出旧东西', () async {
      await reopen();
      expect(Store.I.rawAll(), isEmpty);
      expect(StoreFile.fixed, isEmpty);
    });

    test('手机上：系统把坏文件当成空的，也补得回来，坏的那份留着', () async {
      await fill();
      await StoreFile.snapshot(force: true);
      Plat.desktop = false;
      final app = Directory('${dir.path}/files')..createSync();
      File(
        '${dir.path}/settings_good.json',
      ).copySync('${app.path}/settings_good.json');
      Directory('${dir.path}/shared_prefs').createSync();
      File(
        '${dir.path}/shared_prefs/FlutterSharedPreferences.xml',
      ).writeAsStringSync('<map><string name="flutter.wordP');
      bus.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => app.path,
      );
      await _fresh();
      await StoreFile.after();
      expect(WordBook.I.prog.length, 200);
      expect((await StoreFile.files()).single.path, endsWith('.xml'));
    });
  });
}
