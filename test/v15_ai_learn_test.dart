// v1.5：8 个 AI 学习改进的逻辑。AI 用本机假接口，不联网。
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_cache.dart';
import 'package:bili_helper/ai_learn.dart';
import 'package:bili_helper/ai_study.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/study_focus.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假的 OpenAI 兼容接口：记下每次请求，按顺序回 [replies]
class FakeAi {
  late HttpServer srv;
  final reqs = <Map<String, dynamic>>[];
  final paths = <String>[];
  final List<String> replies;
  FakeAi(this.replies);

  Future<AiConfig> start() async {
    srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      paths.add(req.uri.path);
      try {
        reqs.add(jsonDecode(body) as Map<String, dynamic>);
      } catch (_) {
        reqs.add({});
      }
      if (req.uri.path.endsWith('/audio/speech')) {
        req.response.headers.contentType = ContentType('audio', 'mpeg');
        req.response.add(List.filled(1000, 7));
      } else {
        final text = replies.isEmpty ? '' : replies.removeAt(0);
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {'content': text},
              },
            ],
          }),
        );
      }
      await req.response.close();
    });
    return AiConfig(
      base: 'http://127.0.0.1:${srv.port}/v1',
      key: 'k',
      model: 'm',
    );
  }

  Future<void> stop() => srv.close(force: true);
}

WrongQ wq(String q, {int wrong = 1, int right = 0}) => WrongQ(
  'BV1',
  1,
  '视频',
  QuizQ(q, const ['甲', '乙', '丙', '丁'], 0, '因为', null),
  0,
  wrong: wrong,
  right: right,
);

void main() {
  late Directory tmp;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    tmp = await Directory.systemTemp.createTemp('ailearn');
    AiCache.dirOverride = tmp;
    AiClient.backoff = (_) => Duration.zero;
  });
  tearDown(() async {
    AiCache.dirOverride = null;
    AiConfig.current = AiConfig();
    await tmp.delete(recursive: true);
  });

  test('从 AI 的回话里挖 JSON', () {
    expect(looseJson('好的：```json\n{"a":1}\n```'), {'a': 1});
    expect(looseJson('[{"i":1}] 完', list: true), [
      {'i': 1},
    ]);
    expect(looseJson('没有'), isNull);
  });

  group('1 边看边问', () {
    const lines = <SubLine>[
      (from: 10, to: 12, text: '开头'),
      (from: 100, to: 104, text: '这里讲牛顿第二定律'),
      (from: 120, to: 122, text: '例题'),
      (from: 300, to: 302, text: '很后面'),
    ];
    test('只带当前时间附近的字幕', () {
      final t = LiveAsk.around(lines, 110);
      expect(t, contains('牛顿第二定律'));
      expect(t, contains('例题'));
      expect(t, isNot(contains('开头')));
      expect(t, isNot(contains('很后面')));
      final m = LiveAsk.material(
        title: 'T',
        at: 110,
        lines: lines,
        hasImg: true,
      );
      expect(m, contains('当前时间：01:50'));
      expect(m, contains('截图是当前画面'));
      expect(LiveAsk.material(title: 'T', at: 5), contains('没读到字幕'));
    });
  });

  group('2 读板书', () {
    test('有章节按章节开头后 20 秒截，没有就均匀截', () {
      expect(BoardReader.pickTimes(600, [0, 120, 300]), [20, 140, 320]);
      final even = BoardReader.pickTimes(800, const [], n: 4);
      expect(even.length, 4);
      expect(even.first, greaterThan(0));
      expect(even.last, lessThan(800));
      expect(BoardReader.pickTimes(0, const []), isEmpty);
      expect(
        BoardReader.pickTimes(3000, [
          for (var i = 0; i < 20; i++) i * 120.0,
        ], n: 8).length,
        8,
      );
    });

    test('读出来的段落：一段可以跨好几行，没有板书的不进提示词', () {
      final l = BoardReader.parse(
        '[00:20] F = m a\n例 1：小车…\n[02:20] （没有板书）\n[05:20] v = v0 + a t',
      );
      expect(l, [
        (20, 'F = m a\n例 1：小车…'),
        (140, '（没有板书）'),
        (320, 'v = v0 + a t'),
      ]);
      final shots = [for (final (s, t) in l) BoardShot(s, '', t)];
      final p = BoardReader.forPrompt(shots);
      expect(p, contains('[00:20] F = m a'));
      expect(p, isNot(contains('没有板书')));
      expect(BoardReader.forPrompt(const []), '');
    });

    test('读过的板书写笔记时自动带上', () async {
      final ai = FakeAi(['# 笔记']);
      AiConfig.current = await ai.start();
      final v = VideoItem(
        aid: 1,
        bvid: 'BV1',
        title: '动力学',
        upMid: 0,
        upName: '',
        pubTs: 0,
      );
      final src = StudySrc(v, 1, const [(from: 0, to: 2, text: '大家好')]);
      await AiCache.put('boardtxt', src.id, '\n\n板书 / PPT：\n[00:20] F = m a');
      final out = await Study.make('notes', src, fresh: true);
      await ai.stop();
      expect(out, '# 笔记');
      final sent = jsonEncode(ai.reqs.single);
      expect(sent, contains('F = m a'));
      expect(sent, contains('大家好'));
    });
  });

  group('3 错题诊断', () {
    test('解析考点，乱写的科目归到其他', () {
      final qs = [wq('a'), wq('b'), wq('c')];
      final m = Diagnosis.parseTags(
        '[{"i":1,"s":"物理","t":"动量守恒"},{"i":2,"s":"火星文","t":""},{"i":9,"s":"数学","t":"x"}]',
        qs,
      );
      expect(m.length, 2);
      expect(m[qs[0].key]!.topic, '动量守恒');
      expect(m[qs[1].key]!.subject, '其他');
      expect(m[qs[1].key]!.topic, '未分类');
    });

    test('按考点统计，错得多的在前；搜索词', () {
      final a = wq('a', wrong: 3), b = wq('b'), c = wq('c', wrong: 2);
      final tags = {
        a.key: const TopicTag('物理', '动量守恒'),
        b.key: const TopicTag('数学', '数列'),
        c.key: const TopicTag('物理', '动量守恒'),
      };
      final s = Diagnosis.stats([a, b, c], tags);
      expect(s.first.topic, '动量守恒');
      expect(s.first.qs.length, 2);
      expect(Diagnosis.searchWord(s.first), '动量守恒 物理高考');
    });

    test('只把没标过的送去标，标完存下来', () async {
      final ai = FakeAi([
        '[{"i":1,"s":"物理","t":"动量守恒"},{"i":2,"s":"英语","t":"定语从句"}]',
      ]);
      AiConfig.current = await ai.start();
      final qs = [wq('第一题'), wq('第二题')];
      final m = await Diagnosis.tagAll(qs);
      expect(m.length, 2);
      expect(Diagnosis.tags[qs[1].key]!.topic, '定语从句');
      await Diagnosis.tagAll(qs); // 都标过了，不再请求
      await ai.stop();
      expect(ai.reqs.length, 1);
    });
  });

  test('4 一步步讲：错题写成第一句', () {
    final t = Tutor.fromWrong(wq('1+1=?'));
    expect(t, contains('1+1=?'));
    expect(t, contains('A. 甲'));
    expect(t, contains('D. 丁'));
    expect(Tutor.sys, contains('不要一上来就给答案'));
  });

  group('5 字幕点词', () {
    test('切词、认英文字幕', () {
      expect(WordTap.tokens("It's a well-known fact."), [
        ("It's", true),
        (' ', false),
        ('a', true),
        (' ', false),
        ('well-known', true),
        (' ', false),
        ('fact', true),
        ('.', false),
      ]);
      expect(
        WordTap.isEnglish(const [
          (from: 0, to: 1, text: 'Hello world, this is English'),
        ]),
        isTrue,
      );
      expect(
        WordTap.isEnglish(const [(from: 0, to: 1, text: '这是中文字幕 OK')]),
        isFalse,
      );
    });

    test('词形还原后查自带词表', () {
      expect(WordTap.stems('abilities'), contains('ability'));
      expect(WordTap.stems('accepted'), contains('accept'));
      expect(WordTap.local('Accepted')?.w, 'accept');
      expect(WordTap.local('abilities')?.w, 'ability');
      expect(WordTap.local('zzzz'), isNull);
    });

    test('AI 查词的结果拆开；读音地址', () {
      expect(WordTap.parseLookup('run|/rʌn/|v. 经营（这里）；跑', 'running'), (
        'run',
        '/rʌn/',
        'v. 经营（这里）；跑',
      ));
      expect(WordTap.parseLookup('就是跑', 'run'), ('run', '', '就是跑'));
      expect(
        WordVoice.url('look up'),
        'https://dict.youdao.com/dictvoice?audio=look+up&type=2',
      );
    });
  });

  group('6 拍题', () {
    test('解析结果', () {
      final r = SnapResult.parse(
        '```json\n{"subject":"物理","topic":"动量守恒","question":"两球碰撞…","idea":"先判断系统合外力","keywords":["动量守恒 碰撞","高考物理 碰撞"]}\n```',
      )!;
      expect((r.subject, r.topic, r.keywords.length), ('物理', '动量守恒', 2));
      expect(SnapResult.parse('{"topic":"导数"}')!.keywords, ['导数 高考']);
      expect(SnapResult.parse('看不清'), isNull);
    });

    test('图片会发给模型', () async {
      final img = File('${tmp.path}/q.jpg')
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
      final ai = FakeAi([
        '{"subject":"数学","topic":"等差数列","idea":"用通项公式","keywords":["等差数列"]}',
      ]);
      AiConfig.current = await ai.start();
      final r = await Snap.solve(img.path);
      await ai.stop();
      expect(r.topic, '等差数列');
      expect(jsonEncode(ai.reqs.single), contains('image'));
    });
  });

  group('7 复习音频', () {
    test('语音合成地址和切段', () {
      expect(
        Tts.url(AiConfig(base: 'https://api.x.com')),
        'https://api.x.com/v1/audio/speech',
      );
      expect(
        Tts.url(AiConfig(base: 'https://api.x.com/v1/')),
        'https://api.x.com/v1/audio/speech',
      );
      expect(
        Tts.url(AiConfig(base: 'https://api.x.com/v1/chat/completions')),
        'https://api.x.com/v1/audio/speech',
      );
      final text = List.generate(50, (i) => '这是第$i句话，讲一个知识点。').join();
      final c = Tts.chunks(text, max: 100);
      expect(c.every((s) => s.length <= 100), isTrue);
      expect(c.join(), text);
    });

    test('没设语音合成模型就说清楚', () async {
      AiConfig.current = AiConfig(
        base: 'http://127.0.0.1:1/v1',
        key: 'k',
        model: 'm',
      );
      await expectLater(
        Tts.speak('你好'),
        throwsA(
          isA<StateError>().having((e) => e.message, 'm', contains('语音合成模型')),
        ),
      );
    });

    test('发给 /audio/speech，拿回音频', () async {
      final ai = FakeAi([]);
      AiConfig.current = await ai.start();
      await Store.I.setStr('aiTtsModel', 'tts-1');
      await Store.I.setStr('aiTtsVoice', 'nova');
      final b = await Tts.speak('今天复习牛顿第二定律。');
      await ai.stop();
      expect(b.length, 1000);
      expect(ai.paths.single, '/v1/audio/speech');
      expect(ai.reqs.single, {
        'model': 'tts-1',
        'voice': 'nova',
        'input': '今天复习牛顿第二定律。',
        'response_format': 'mp3',
      });
    });
  });

  group('8 收藏夹整理', () {
    VideoItem v(int i, String t) => VideoItem(
      aid: i,
      bvid: 'BV$i',
      title: t,
      upMid: 0,
      upName: 'up',
      pubTs: 0,
    );
    test('解析分类、按科目分组、网课在前', () {
      final vs = [v(1, '高考物理动量'), v(2, '某首歌'), v(3, '物理趣味实验'), v(4, '没分到')];
      final l = FavSort.parse(
        '[{"i":1,"s":"物理","c":true},{"i":2,"s":"音乐","c":false},{"i":3,"s":"物理","c":false},{"i":4,"s":"乱写"}]',
        vs,
      );
      expect(l.map((x) => x.subject), ['物理', '音乐', '物理', '其他']);
      final g = FavSort.group(l);
      expect(g.keys, ['物理', '音乐', '其他']);
      expect(g['物理']!.first.course, isTrue);
    });

    test('放进我的网课：不重复，能拿掉', () async {
      final n = await StudyFocus.I.addCourseVids({
        '物理': [v(1, 'a'), v(2, 'b')],
        '数学': [v(1, 'a')],
      });
      expect(n, 2);
      expect(StudyFocus.I.courseVids['物理']!.length, 2);
      expect(StudyFocus.I.courseVids.containsKey('数学'), isFalse);
      await StudyFocus.I.removeCourseVid('BV1');
      expect(StudyFocus.I.courseVids['物理']!.single.bvid, 'BV2');
    });

    test('分批送给便宜的模型', () async {
      final ai = FakeAi(['[{"i":1,"s":"数学","c":true}]']);
      AiConfig.current = await ai.start();
      final l = await FavSort.sort([v(1, '数列')]);
      await ai.stop();
      expect(l.single.subject, '数学');
      expect(jsonEncode(ai.reqs.single), contains('数列｜up'));
    });
  });

  // 截一帧：在线地址（本机起个 HTTP 服务）和本机文件都试。没装 FFmpeg 就跳过
  final hasFf = () {
    try {
      return Process.runSync('ffmpeg', ['-version']).exitCode == 0;
    } catch (_) {
      return false;
    }
  }();

  test('截一帧画面（本机文件和 HTTP 地址）', () async {
    final dir = await Directory.systemTemp.createTemp('frame');
    HttpServer? srv;
    try {
      final mp4 = '${dir.path}/v.mp4';
      final g = await Process.run('ffmpeg', [
        '-loglevel',
        'error',
        '-y',
        '-f',
        'lavfi',
        '-i',
        'testsrc=size=640x360:rate=25:duration=20',
        '-c:v',
        'libx264',
        '-g',
        '50',
        '-movflags',
        '+faststart',
        mp4,
      ]);
      expect(g.exitCode, 0, reason: '${g.stderr}');
      String? referer;
      srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((req) async {
        referer = req.headers.value('referer');
        final f = File(mp4);
        final len = await f.length();
        final range = req.headers.value('range');
        req.response.headers.set('accept-ranges', 'bytes');
        req.response.headers.contentType = ContentType('video', 'mp4');
        if (range != null) {
          final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
          final a = int.parse(m[1]!);
          final b = m[2]!.isEmpty ? len - 1 : int.parse(m[2]!);
          req.response.statusCode = 206;
          req.response.headers.set('content-range', 'bytes $a-$b/$len');
          req.response.contentLength = b - a + 1;
          await req.response.addStream(f.openRead(a, b + 1));
        } else {
          req.response.contentLength = len;
          await req.response.addStream(f.openRead());
        }
        await req.response.close();
      });
      for (final input in [mp4, 'http://127.0.0.1:${srv.port}/v.mp4']) {
        final out = '${dir.path}/f_${input.hashCode}.jpg';
        final r = await Process.run('ffmpeg', [
          '-loglevel',
          'error',
          ...FrameGrab.args(input, 12.5, out),
        ]);
        expect(r.exitCode, 0, reason: '${r.stderr}');
        final b = await File(out).readAsBytes();
        expect(b.sublist(0, 2), [0xFF, 0xD8]);
      }
      expect(referer, 'https://www.bilibili.com/');
    } finally {
      await srv?.close(force: true);
      await dir.delete(recursive: true);
    }
  }, skip: hasFf ? false : '没装 FFmpeg');
}
