import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_cache.dart';
import 'package:bili_helper/ai_usage.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/dl_meta.dart';
import 'package:bili_helper/dl_recover.dart';
import 'package:bili_helper/ff.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
  });

  group('C1 用量', () {
    setUp(() => AiUsage.memory = {});

    test('usageOf 认 OpenAI 和 Anthropic 两种格式', () {
      expect(usageOf({'prompt_tokens': 10, 'completion_tokens': 5}), (10, 5));
      expect(
        usageOf({
          'input_tokens': 7,
          'cache_read_input_tokens': 3,
          'output_tokens': 4,
        }),
        (10, 4),
      );
      expect(usageOf(null), (0, 0));
    });

    test('记一笔、按天按模型合计；没报用量时估一个', () async {
      final t = DateTime(2026, 12, 15, 9);
      await AiUsage.add('m1', inTok: 100, outTok: 20, at: t);
      await AiUsage.add('m1', inText: '你好世界', outText: 'hello', at: t);
      await AiUsage.add(
        'm2',
        inTok: 1,
        outTok: 1,
        at: t.subtract(const Duration(days: 1)),
      );
      final d = AiUsage.ofDay(t);
      expect(d['m1']!.calls, 2);
      expect(d['m1']!.est, 1);
      expect(d['m1']!.inTok, greaterThan(100));
      final days = AiUsage.lastDays(3, now: t);
      expect(days.length, 3);
      expect(days.last.$2.calls, 2);
      expect(days[1].$2.calls, 1);
      expect(AiUsage.byModel().keys, containsAll(['m1', 'm2']));
      expect(AiUsage.fmt(12345), '1.2 万');
    });

    test('只留最近 120 天', () async {
      final t = DateTime(2026, 1, 1);
      for (var i = 0; i < 125; i++) {
        await AiUsage.add(
          'm',
          inTok: 1,
          outTok: 1,
          at: t.add(Duration(days: i)),
        );
      }
      expect(AiUsage.load().length, AiUsage.keepDays);
    });

    test('流式输出里的用量也能拿到', () {
      final o = AiStreamAcc(false);
      o.feed('data: {"choices":[{"delta":{"content":"hi"}}]}');
      o.feed(
        'data: {"choices":[],"usage":{"prompt_tokens":12,"completion_tokens":3}}',
      );
      expect((o.reply().inTok, o.reply().outTok), (12, 3));
      final a = AiStreamAcc(true);
      a.feed(
        'data: {"type":"message_start","message":{"usage":{"input_tokens":30,"output_tokens":1}}}',
      );
      a.feed(
        'data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"x"}}',
      );
      a.feed('data: {"type":"message_delta","usage":{"output_tokens":9}}');
      expect((a.reply().inTok, a.reply().outTok), (30, 9));
    });
  });

  group('C1 模型分工 / 计划 / 重试', () {
    test('小活模型：空着就是自己，填了只换模型名', () {
      final c = AiConfig(
        base: 'b',
        key: 'k',
        model: 'big',
        models: ['x'],
        effort: 'high',
      );
      expect(identical(c.light, c), isTrue);
      c.fastModel = 'small';
      expect(c.light.model, 'small');
      expect(c.light.key, 'k');
      expect(c.light.effort, 'high');
      expect(c.model, 'big');
      final z = AiConfig(
        provider: AiProvider.azure,
        deployment: 'd1',
        fastModel: 'd2',
      );
      expect(z.light.deployment, 'd2');
    });

    test('会改东西的工具才进计划', () {
      expect(planWorthy(const AiCall('1', 'like', {})), isTrue);
      expect(planWorthy(const AiCall('1', 'download', {})), isTrue);
      expect(planWorthy(const AiCall('1', 'search_videos', {})), isFalse);
      expect(
        planWorthy(const AiCall('1', 'queue', {'action': 'status'})),
        isFalse,
      );
      expect(
        planWorthy(const AiCall('1', 'queue', {'action': 'clear'})),
        isTrue,
      );
      expect(
        planWorthy(const AiCall('1', 'subs', {'action': 'list'})),
        isFalse,
      );
      expect(planWorthy(const AiCall('1', 'subs', {'action': 'add'})), isTrue);
    });

    test('服务器忙（503）自动再试，成功后记用量', () async {
      AiUsage.memory = {};
      AiClient.backoff = (_) => Duration.zero;
      var hits = 0;
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((req) async {
        hits++;
        await req.drain<void>();
        if (hits == 1) {
          req.response.statusCode = 503;
          req.response.write('{"error":{"message":"busy"}}');
        } else {
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'ok'},
                },
              ],
              'usage': {'prompt_tokens': 5, 'completion_tokens': 2},
            }),
          );
        }
        await req.response.close();
      });
      final c = AiConfig(
        base: 'http://127.0.0.1:${srv.port}/v1',
        key: 'k',
        model: 'm',
      );
      final r = await AiClient(c).chatFull('s', [AiMsg('user', 'u')], const []);
      await srv.close(force: true);
      expect(r.text, 'ok');
      expect(hits, 2);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final u = AiUsage.ofDay(DateTime.now())['m']!;
      expect((u.calls, u.inTok, u.outTok, u.est), (1, 5, 2, 0));
    });

    test('400 这类错误不重试', () {
      expect(AiClient.temporary(ApiError(400, 'x')), isFalse);
      expect(AiClient.temporary(ApiError(429, 'x')), isTrue);
    });
  });

  group('C1 结果缓存', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('aicache');
      AiCache.dirOverride = tmp;
    });
    tearDown(() async {
      AiCache.dirOverride = null;
      await tmp.delete(recursive: true);
    });

    test('存、取、换模型或版本就不算、删', () async {
      expect(await AiCache.get('sum', 'BV1_1'), isNull);
      await AiCache.put('sum', 'BV1_1', '总结', model: 'm');
      expect(await AiCache.get('sum', 'BV1_1', model: 'm'), '总结');
      expect(await AiCache.get('sum', 'BV1_1', model: 'n'), isNull);
      expect(await AiCache.get('sum', 'BV1_1', model: 'm', ver: 2), isNull);
      expect((await AiCache.size()).$1, 1);
      await AiCache.drop('sum', 'BV1_1', model: 'm');
      expect(await AiCache.get('sum', 'BV1_1', model: 'm'), isNull);
    });

    test('坏文件当没有', () async {
      final f = File('${tmp.path}/${AiCache.name('sum', 'x')}');
      await f.writeAsString('{坏');
      expect(await AiCache.get('sum', 'x'), isNull);
    });
  });

  group('找回下载记录', () {
    test('按扩展名和文件夹分类，跳过临时文件', () {
      expect(DlRecover.kindOf('/d/视频/a.mp4'), 'video');
      expect(DlRecover.kindOf('/d/音乐/a.m4a'), 'mp3');
      expect(DlRecover.kindOf('/d/封面/a.jpg'), 'cover');
      expect(DlRecover.kindOf('/d/头像/a.jpg'), 'face');
      expect(DlRecover.kindOf('/d/动态图片/up/a.png'), 'dynImg');
      expect(DlRecover.kindOf('/d/字幕/a.srt'), 'subtitle');
      expect(DlRecover.kindOf('/d/弹幕/a.ass'), 'danmaku');
      expect(DlRecover.kindOf('/d/视频/a.xml'), 'danmaku');
      expect(DlRecover.kindOf('/d/视频/a.nfo'), isNull);
      expect(DlRecover.kindOf('/d/视频/a.mp4.part'), isNull);
      expect(DlRecover.kindOf('/d/视频/.hidden.mp4'), isNull);
      expect(DlRecover.kindOf('/d/视频/bili_probe_1.mp4'), isNull);
    });

    test('从文件名猜标题、UP、BV', () {
      final a = DlRecover.fromName('/d/某UP - 三角函数复习.mp4');
      expect((a.up, a.title), ('某UP', '三角函数复习'));
      final b = DlRecover.fromName('/d/03 - 某UP - 第三课.mp4');
      expect((b.up, b.title), ('某UP', '第三课'));
      final c = DlRecover.fromName('/d/英语听力 [BV1xx411c7mD].mp4', naming: 2);
      expect((c.title, c.bvid, c.up), ('英语听力', 'BV1xx411c7mD', ''));
      final d = DlRecover.fromName('/d/a - b.mp4', naming: 0);
      expect(d.title, 'a - b');
    });

    test('读 App 写的 nfo 和元数据', () {
      final x = buildNfo(
        const NfoInfo(
          title: '标题 & 1',
          bvid: 'BV1xx411c7mD',
          upName: 'UP<主>',
          cover: 'https://i0.hdslb.com/a.jpg',
        ),
      );
      final m = DlRecover.fromNfo(x);
      expect(
        (m.title, m.up, m.bvid, m.cover),
        ('标题 & 1', 'UP<主>', 'BV1xx411c7mD', 'https://i0.hdslb.com/a.jpg'),
      );
      final t = DlRecover.fromTags({
        'title': '歌',
        'artist': '唱的人',
        'comment': 'https://www.bilibili.com/video/BV1xx411c7mD',
      });
      expect((t.title, t.up, t.bvid), ('歌', '唱的人', 'BV1xx411c7mD'));
    });

    test('ffmpeg 输出里的元数据', () {
      const out = '''Input #0, mov,mp4,m4a,3gp,3g2,mj2, from 'a.mp4':
  Metadata:
    major_brand     : isom
    title           : 好听的歌
    artist          : 某UP
    comment         : https://www.bilibili.com/video/BV1xx411c7mD
  Duration: 00:03:10.00, start: 0.000000, bitrate: 128 kb/s
  Stream #0:0[0x1](und): Audio: aac
    Metadata:
      handler_name    : SoundHandler''';
      final t = Ff.tagsOf(out);
      expect(t['title'], '好听的歌');
      expect(t['artist'], '某UP');
      expect(t.containsKey('handler_name'), isFalse);
    });

    test('生成记录：已有的跳过，nfo 信息优先，新的在前', () {
      final now = DateTime(2026, 12, 15);
      final rs = DlRecover.build(
        [
          FoundFile(
            '/d/视频/A - 旧.mp4',
            10,
            now.subtract(const Duration(days: 2)),
          ),
          FoundFile('/d/视频/B - 新.mp4', 10, now),
          FoundFile('/d/视频/B - 新.nfo', 10, now),
          FoundFile('/d/视频/已有.mp4', 10, now),
          FoundFile('/d/视频/空.mp4', 0, now),
        ],
        known: {'/d/视频/已有.mp4'},
        metaOf: {
          '/d/视频/B - 新.mp4': const FoundMeta(
            title: '真标题',
            bvid: 'BV1xx411c7mD',
          ),
        },
      );
      expect(rs.length, 2);
      expect(rs.first.title, '真标题');
      expect(rs.first.upName, 'B');
      expect(rs.first.label, contains('BV1xx411c7mD'));
      expect(rs.last.title, '旧');
      expect(rs.first.id, DlRecover.idOf('/d/视频/B - 新.mp4'));
    });

    test('扫真的文件夹并加进已下载，再扫不重复', () async {
      final tmp = await Directory.systemTemp.createTemp('recover');
      await Directory('${tmp.path}/视频/sub').create(recursive: true);
      await File('${tmp.path}/视频/sub/UP - 课.mp4').writeAsString('x');
      await File('${tmp.path}/视频/UP - 歌.m4a').writeAsString('x');
      await File('${tmp.path}/视频/a.part.json').writeAsString('x');
      final files = await DlRecover.list([tmp.path]);
      expect(files.length, 3);
      final recs = DlRecover.build(files);
      expect(recs.length, 2);
      final before = Store.I.dlHistory.length;
      await Store.I.addDlRecords(recs);
      await Store.I.addDlRecords(recs);
      expect(Store.I.dlHistory.length, before + 2);
      await tmp.delete(recursive: true);
    });
  });
}
