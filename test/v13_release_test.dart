// v1.3 新功能的单元测试：流式解析、截图抽帧、记忆、首页灵感、评论区、字幕挑选、多模型
import 'dart:math';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_home.dart';
import 'package:bili_helper/ai_text.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/comments.dart';
import 'package:bili_helper/discover_filter.dart';
import 'package:bili_helper/dl_rules.dart';
import 'package:bili_helper/memory.dart';
import 'package:bili_helper/sched.dart';
import 'package:bili_helper/video_eye.dart';
import 'package:flutter_test/flutter_test.dart';

VideoItem _v(int i) => VideoItem(
  aid: 100 + i,
  bvid: 'BV1xx411c7m$i',
  title: '视频$i',
  upMid: 900 + i,
  upName: 'UP$i',
  pubTs: 0,
  cover: 'https://i0.hdslb.com/$i.jpg',
);

void main() {
  group('流式解析', () {
    test('OpenAI 兼容：文字、思考、工具调用分片', () {
      final a = AiStreamAcc(false);
      expect(
        a.feed('data: {"choices":[{"delta":{"reasoning_content":"想"}}]}'),
        '',
      );
      expect(a.feed('data: {"choices":[{"delta":{"content":"你"}}]}'), '你');
      a.feed('data: {"choices":[{"delta":{"content":"好"}}]}');
      a.feed(
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"find_up","arguments":"{\\"na"}}]}}]}',
      );
      a.feed(
        'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"me\\":\\"x\\"}"}}]}}]}',
      );
      a.feed('data: [DONE]');
      final r = a.reply();
      expect(r.text, '你好');
      expect(r.think, '想');
      expect(r.calls.single.name, 'find_up');
      expect(r.calls.single.args['name'], 'x');
      expect(a.done, isTrue);
    });

    test('Anthropic：thinking + text', () {
      final a = AiStreamAcc(true);
      a.feed(
        'data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}',
      );
      final (t1, th) = a.feed2(
        'data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"嗯"}}',
      );
      expect(t1, '');
      expect(th, '嗯');
      a.feed(
        'data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}',
      );
      expect(
        a.feed(
          'data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"喵"}}',
        ),
        '喵',
      );
      a.feed('data: {"type":"message_stop"}');
      expect(a.reply().text, '喵');
    });
  });

  group('看视频抽帧', () {
    final s = VideoShot.parse({
      'image': ['//i0.hdslb.com/a.jpg', 'http://i0.hdslb.com/b.jpg'],
      'img_x_len': 10,
      'img_y_len': 10,
      'img_x_size': 160,
      'img_y_size': 90,
      'index': [for (var i = 0; i < 150; i++) i * 2],
    });
    test('解析并补全 https', () {
      expect(s.ok, isTrue);
      expect(s.images, [
        'https://i0.hdslb.com/a.jpg',
        'https://i0.hdslb.com/b.jpg',
      ]);
      expect(s.perSheet, 100);
    });
    test('均匀抽帧、定位格子', () {
      final idx = pickFrames(150, 6);
      expect(idx.length, 6);
      expect(idx.first, greaterThan(0));
      expect(idx.last, lessThan(150));
      expect(pickFrames(3, 8), [0, 1, 2]);
      expect(cellOf(s, 0), (0, 0, 0));
      expect(cellOf(s, 11), (0, 160, 90));
      expect(cellOf(s, 105), (1, 800, 0));
      expect(mmss(75), '01:15');
      expect(mmss(3725), '1:02:05');
    });
  });

  group('记忆', () {
    test('增改删，挡住密钥和号码', () {
      final l = <MemItem>[MemItem('a', '喜欢猫娘题材')];
      final n = applyMemOps(l, '''好的
[{"op":"add","text":"下载默认 1080P"},
 {"op":"update","id":"a","text":"喜欢猫娘和萌系题材"},
 {"op":"add","text":"我的 key 是 sk-abcdefabcdefabcdefabcdef"},
 {"op":"add","text":"手机 13812345678"}]''');
      expect(n, 2);
      expect(l.map((e) => e.text), containsAll(['下载默认 1080P', '喜欢猫娘和萌系题材']));
      expect(applyMemOps(l, '[{"op":"delete","id":"a"}]'), 1);
      expect(l.length, 1);
      expect(applyMemOps(l, '不是 JSON'), 0);
    });
    test('相关度', () {
      expect(
        memScore('帮我下载视频', '下载默认 1080P'),
        greaterThan(memScore('帮我下载视频', '喜欢猫')),
      );
      expect(memLooksSecret('SESSDATA=xxx'), isTrue);
      expect(memLooksSecret('喜欢听歌'), isFalse);
    });
  });

  group('AI 首页', () {
    test('问候语不带名字、按时段换', () {
      final g = {
        for (var i = 0; i < 20; i++)
          aiGreeting(DateTime(2026, 12, 14, 8), Random(i)),
      };
      expect(g.length, greaterThan(1));
      expect(aiGreeting(DateTime(2026, 12, 14, 23), Random(1)), isNotEmpty);
    });
    test('灵感卡片用真实 BV 和 UP，样式不重复', () {
      final ideas = ideasFrom([for (var i = 0; i < 10; i++) _v(i)], Random(3));
      expect(ideas.length, 5);
      expect(ideas.map((e) => e.kind).toSet().length, greaterThanOrEqualTo(4));
      expect(
        ideas.where((e) => e.prompt.contains('BV1xx411c7m')).length,
        greaterThanOrEqualTo(3),
      );
      expect(ideasFrom(const []), isNotEmpty);
      expect(genericIdeas.length, 5);
    });
  });

  group('评论区', () {
    test('解析一页 + 给 AI 的文字', () {
      final (l, next, end, all) = parseCmtPage({
        'cursor': {
          'is_end': false,
          'all_count': 321,
          'pagination_reply': {'next_offset': 'abc'},
        },
        'top_replies': [
          {
            'rpid': 1,
            'root': 0,
            'mid': 5,
            'member': {'uname': '置顶君'},
            'content': {'message': '置顶'},
          },
        ],
        'replies': [
          {
            'rpid': 2,
            'root': 0,
            'like': 9,
            'rcount': 4,
            'member': {'uname': '甲'},
            'content': {'message': '好看'},
            'replies': [
              {
                'rpid': 3,
                'root': 2,
                'parent': 2,
                'member': {'uname': '乙'},
                'content': {'message': '同意'},
              },
            ],
          },
        ],
      });
      expect(l.length, 2);
      expect(l.first.top, isTrue);
      expect(next, 'abc');
      expect(end, isFalse);
      expect(all, 321);
      expect(l[1].subs.single.root, 2);
      final t = cmtsForAi(l);
      expect(t, contains('#2 甲（赞9，4条回复）：好看'));
      expect(t, contains('  ↳ #3 乙'));
      final (_, _, end2, _) = parseCmtPage({
        'cursor': {'is_end': true},
      });
      expect(end2, isTrue);
    });
  });

  test('字幕优先人工中文', () {
    const l = [
      SubtitleTrack('en-US', 'English', 'u1', false),
      SubtitleTrack('ai-zh', '中文（自动）', 'u2', true),
      SubtitleTrack('zh-CN', '中文', 'u3', false),
    ];
    expect(pickSubTrack(l)!.url, 'u3');
    expect(pickSubTrack(l.take(2).toList())!.url, 'u2');
    expect(pickSubTrack(const []), isNull);
  });

  test('多模型列表去重、当前在前', () {
    final c = AiConfig(
      model: 'deepseek-chat',
      models: ['qwen-vl-max', 'deepseek-chat', ' '],
    );
    expect(c.allModels, ['deepseek-chat', 'qwen-vl-max']);
    expect(AiConfig.efforts.keys, containsAll(['', 'low', 'medium', 'high']));
  });

  test('错误翻译成人话', () {
    expect(friendly(ApiError(-412, 'x')), contains('频繁'));
    expect(friendly(ApiError(12002, '')), '评论区已关闭');
  });

  test('按时刻定时巡检', () {
    const sc = PatrolSchedule(20 * 60, 0x40); // 周日 20:00
    final sun = DateTime(2026, 12, 13, 20, 5); // 2026-12-13 是周日
    expect(sc.due(sun, ''), isTrue);
    expect(sc.due(sun, PatrolSchedule.dayKey(sun)), isFalse);
    expect(sc.due(DateTime(2026, 12, 13, 19, 59), ''), isFalse);
    expect(sc.due(DateTime(2026, 12, 14, 21), ''), isFalse);
    expect(const PatrolSchedule(20 * 60, 0).label(), '每天 20:00');
    expect(const PatrolSchedule(8 * 60 + 5, 0x1f).label(), '工作日 08:05');
    expect(const PatrolSchedule(-1, 0).due(sun, ''), isFalse);
  });

  test('字幕找词', () {
    final l = <SubLine>[
      (from: 65.2, to: 68.0, text: '今天讲 Flutter 状态管理'),
      (from: 130.0, to: 132.0, text: '别的'),
    ];
    expect(subtitleHits(l, ['flutter', '状态']), ['[01:05] 今天讲 Flutter 状态管理']);
    expect(subtitleHits(l, ['没有']), isEmpty);
  });

  test('发布时间筛选', () {
    final now = DateTime(2026, 12, 14);
    final secs = now.millisecondsSinceEpoch ~/ 1000;
    VideoItem at(int daysAgo) => VideoItem(
      aid: 1,
      bvid: 'BV1',
      title: 't',
      upMid: 1,
      upName: 'u',
      pubTs: daysAgo < 0 ? 0 : secs - daysAgo * 86400 + 60,
    );
    const f = DiscoverFilter(days: 7);
    expect(f.isOn, isTrue);
    expect(f.keep(at(3), now), isTrue);
    expect(f.keep(at(10), now), isFalse);
    expect(f.keep(at(-1), now), isTrue); // 不知道发布时间的不筛掉
  });

  test('按 UP 分文件夹、时长排序用的秒数', () {
    expect(groupSubdir(group: '我的收藏', byUp: 'UP甲'), '我的收藏/UP甲');
    expect(groupSubdir(group: 'UP甲', byUp: 'UP甲'), 'UP甲');
    expect(groupSubdir(group: '收藏', on: false, byUp: 'UP乙'), 'UP乙');
    expect(Batch.durSecOf('1:02:03'), 3723);
    expect(Batch.durSecOf('12:34'), 754);
    expect(Batch.durSecOf(''), greaterThan(100000));
  });

  test('改标题只换标题，别的字段原样带回', () {
    final b = CreatorEdit.editBody({
      'archive': {
        'aid': 1,
        'title': '旧',
        'tag': 'a,b',
        'tid': 17,
        'desc': '简介',
      },
      'videos': [
        {'filename': 'f1', 'title': 'P1', 'desc': '', 'cid': 9, 'extra': 1},
      ],
    }, title: '新');
    expect(b['title'], '新');
    expect(b['tag'], 'a,b');
    expect(b['tid'], 17);
    expect(b['desc'], '简介');
    expect(b['videos'], [
      {'filename': 'f1', 'title': 'P1', 'desc': '', 'cid': 9},
    ]);
    expect(b.containsKey('cover'), isFalse);
  });
}
