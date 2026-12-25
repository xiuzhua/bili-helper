import 'dart:typed_data';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/cache_merge.dart';
import 'package:bili_helper/dl_rules.dart';
import 'package:bili_helper/subs.dart';
import 'package:flutter_test/flutter_test.dart';

VideoItem _v(int aid, {int ts = 1700000000, String bvid = ''}) => VideoItem(
  aid: aid,
  bvid: bvid.isEmpty ? 'BV$aid' : bvid,
  title: '视频$aid',
  upMid: 2,
  upName: 'up',
  pubTs: ts,
);

CacheSrc _f(String rel, {int size = 100}) => CacheSrc(
  rel: rel,
  size: size,
  path: '/x/$rel',
  open: () => const Stream.empty(),
);

void main() {
  group('封面格式按文件头认', () {
    test('jpg / png / webp / gif / 认不出', () {
      expect(imageKind([0xFF, 0xD8, 0xFF, 0xE0]), 'jpg');
      expect(
        imageKind([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0]),
        'png',
      );
      expect(
        imageKind([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits]),
        'webp',
      );
      expect(imageKind('GIF89a'.codeUnits), 'gif');
      expect(imageKind('<html>'.codeUnits), isNull);
      expect(imageKind(const []), isNull);
    });
  });

  group('画质被降的说明', () {
    const acc = [120, 80, 64, 32, 16];
    test('没被降、或视频本身没有更高的：不说', () {
      expect(qualityNote(want: 80, got: 80, accept: acc), isNull);
      expect(qualityNote(want: 80, got: 32, accept: const [32, 16]), isNull);
      expect(qualityNote(want: 80, got: 32, accept: const []), isNull);
    });
    test('有 720P 以上却只给 480P：多半登录掉了', () {
      expect(looksLoggedOut(want: 80, got: 32, accept: acc), isTrue);
      expect(qualityNote(want: 80, got: 32, accept: acc), contains('登录可能过期'));
      expect(
        qualityNote(want: 80, got: 32, accept: acc, loggedIn: false),
        contains('没登录'),
      );
    });
    test('4K 要大会员', () {
      expect(qualityNote(want: 120, got: 80, accept: acc), contains('要大会员'));
      expect(
        qualityNote(want: 120, got: 80, accept: acc, vip: true),
        contains('B站 没给'),
      );
    });
  });

  group('登录提醒', () {
    final now = DateTime(2026, 12, 12);
    test('没登录 / B站 说要刷新（不提醒）/ 已过期 / 快过期 / 没事', () {
      expect(
        loginWarning(const LoginHealth(loggedIn: false), now),
        contains('失效'),
      );
      expect(
        loginWarning(const LoginHealth(loggedIn: true, needRefresh: true), now),
        isNull, // 那是「该换新 Cookie 了」，登一个月就会来，离到期还远
      );
      expect(
        loginWarning(
          LoginHealth(
            loggedIn: true,
            expires: now.subtract(const Duration(hours: 1)),
          ),
          now,
        ),
        contains('已过期'),
      );
      expect(
        loginWarning(
          LoginHealth(
            loggedIn: true,
            expires: now.add(const Duration(days: 3, hours: 1)),
          ),
          now,
        ),
        contains('还有 3 天'),
      );
      expect(
        loginWarning(
          LoginHealth(
            loggedIn: true,
            expires: now.add(const Duration(days: 30)),
          ),
          now,
        ),
        isNull,
      );
    });
  });

  group('分文件夹和编号', () {
    test('文件名清理', () {
      expect(cleanName('a/b:c*?"<>|d'), 'a_b_c______d');
      expect(cleanName('合集...'), '合集');
      expect(cleanName('...'), 'untitled');
    });
    test('编号位数', () {
      expect(numberPrefix(7, 12), '07 - ');
      expect(numberPrefix(7, 150), '007 - ');
      expect(numberPrefix(12, 1200), '0012 - ');
      expect(numberPrefix(0, 10), '');
    });
    test('子文件夹', () {
      expect(groupSubdir(group: '我的收藏'), '我的收藏');
      expect(groupSubdir(group: '合集', multiPartTitle: '多P/视频'), '合集/多P_视频');
      expect(groupSubdir(group: '合集', on: false), '');
      expect(groupSubdir(group: ''), '');
    });
    test('按合集顺序编号，json 往返不丢', () {
      final all = [_v(1), _v(2), _v(3)];
      final t = tagGroup([all[2], all[0]], '合集A', order: all);
      expect(t.map((v) => v.no), [3, 1]);
      expect(t.first.of, 3);
      expect(t.first.group, '合集A');
      final back = VideoItem.fromJson(t.first.toJson());
      expect((back.group, back.no, back.of), ('合集A', 3, 3));
      expect(tagGroup(all, '').first.group, '');
      expect(tagGroup(all, '收藏夹').first.no, 0);
    });
  });

  group('订阅', () {
    final s = Sub(mid: 9, name: 'UP', since: 1000, seen: const ['BV3']);
    test('只要订阅之后发的、没下过的，从早到晚', () {
      final latest = [
        _v(4, ts: 3000),
        _v(3, ts: 2500),
        _v(2, ts: 1500),
        _v(1, ts: 900),
      ];
      expect(newUploads(latest, s).map((v) => v.aid), [2, 4]);
      expect(
        newUploads(
          [for (var i = 0; i < 20; i++) _v(100 + i, ts: 2000 + i)],
          s,
          max: 10,
        ).length,
        10,
      );
    });
    test('记过的 BV 只留最近的', () {
      final l = mergeSeen(List.generate(60, (i) => 'B$i'), ['N1', 'N2']);
      expect(l.length, 60);
      expect(l.last, 'N2');
      expect(l.first, 'B2');
    });
    test('被风控后越歇越久，最多一天', () {
      expect(subsBackoff(1).inHours, 2);
      expect(subsBackoff(2).inHours, 4);
      expect(subsBackoff(4).inHours, 16);
      expect(subsBackoff(9).inHours, 24);
    });
    test('到点才查，歇着时不查', () {
      const h = 3600000;
      expect(
        subsDue(nowMs: 7 * h, lastMs: 0, gapH: 6, blockUntilMs: 0),
        isTrue,
      );
      expect(
        subsDue(nowMs: 7 * h, lastMs: 2 * h, gapH: 6, blockUntilMs: 0),
        isFalse,
      );
      expect(
        subsDue(nowMs: 9 * h, lastMs: 2 * h, gapH: 6, blockUntilMs: 10 * h),
        isFalse,
      );
    });
    test('json 往返', () {
      final b = Sub.fromJson(s.toJson());
      expect((b.mid, b.name, b.since, b.on), (9, 'UP', 1000, true));
      expect(b.seen, ['BV3']);
    });
  });

  group('合并缓存', () {
    test('手机 App 缓存：entry.json + 清晰度文件夹，多 P 放一起编号', () {
      final files = [
        _f('170/c_1/entry.json'),
        _f('170/c_1/danmaku.xml'),
        _f('170/c_1/80/video.m4s', size: 900),
        _f('170/c_1/80/audio.m4s', size: 90),
        _f('170/c_1/80/index.json'),
        _f('170/c_2/entry.json'),
        _f('170/c_2/80/video.m4s'),
        _f('170/c_2/80/audio.m4s'),
      ];
      final meta = {
        '170/c_1/entry.json': parseEntryJson({
          'title': '教程',
          'avid': 170,
          'owner_name': 'UP',
          'page_data': {'page': 1, 'part': '开头'},
        }),
        '170/c_2/entry.json': parseEntryJson({
          'title': '教程',
          'avid': 170,
          'page_data': {'page': 2, 'part': '结尾'},
        }),
      };
      final p = planCache(
        files.where((f) => !f.rel.endsWith('index.json')).toList(),
        meta,
      );
      expect(p.length, 2);
      expect(p[0].fileName, '01 - 开头.mp4');
      expect(p[0].group, '教程');
      expect(p[0].video!.rel, '170/c_1/80/video.m4s');
      expect(p[0].audio!.rel, '170/c_1/80/audio.m4s');
      expect(p[0].danmaku!.rel, '170/c_1/danmaku.xml');
      expect(p[1].fileName, '02 - 结尾.mp4');
    });

    test('番剧：按第几话编号，放番剧名文件夹', () {
      final m = parseEntryJson({
        'title': '某番',
        'ep': {'index': '3', 'index_title': '重逢', 'bvid': 'BVx'},
      });
      expect(m.season, '某番');
      expect(m.title, '第3话 重逢');
      final p = planCache(
        [
          _f('s/e3/entry.json'),
          _f('s/e3/112/video.m4s'),
          _f('s/e3/112/audio.m4s'),
        ],
        {'s/e3/entry.json': m},
      );
      expect(p.single.group, '某番');
      expect(p.single.fileName, '03 - 第3话 重逢.mp4');
    });

    test('单个视频不分文件夹', () {
      final p = planCache(
        [_f('a/c/entry.json'), _f('a/c/64/video.m4s'), _f('a/c/64/audio.m4s')],
        {
          'a/c/entry.json': parseEntryJson({
            'title': '单个',
            'page_data': {'page': 1, 'part': '单个'},
          }),
        },
      );
      expect(p.single.group, '');
      expect(p.single.fileName, '单个.mp4');
    });

    test('老格式 blv 按数字顺序', () {
      final p = planCache(
        [
          _f('v/entry.json'),
          _f('v/lua/10.blv'),
          _f('v/lua/2.blv'),
          _f('v/lua/0.blv'),
        ],
        {
          'v/entry.json': parseEntryJson({'title': '老视频'}),
        },
      );
      expect(p.single.blv.map((f) => f.name), ['0.blv', '2.blv', '10.blv']);
      expect(p.single.video, isNull);
    });

    test('电脑版：按流 id 认音频，同一文件夹几个视频按 cid 分开', () {
      final p = planCache([
        _f('pc/111-1-30080.m4s', size: 9000),
        _f('pc/111-1-30280.m4s', size: 900),
        _f('pc/222-1-30064.m4s', size: 5000),
        _f('pc/222-1-30216.m4s', size: 500),
      ], const {});
      expect(p.length, 2);
      expect(p[0].video!.name, '111-1-30080.m4s');
      expect(p[0].audio!.name, '111-1-30280.m4s');
      expect(p[1].audio!.name, '222-1-30216.m4s');
    });

    test('电脑版说明文件', () {
      final m = parseVideoInfo({
        'title': '第一集',
        'groupTitle': '合集名',
        'uname': 'UP',
        'p': 1,
      });
      expect((m.title, m.season, m.owner, m.page), ('第一集', '合集名', 'UP', 1));
      expect(parseVideoInfo({'title': 'a', 'groupTitle': 'a'}).season, '');
    });

    test('选择器挑的文件都在同一层也能认', () {
      final p = planCache(
        [_f('entry.json'), _f('video.m4s'), _f('audio.m4s'), _f('danmaku.xml')],
        {
          'entry.json': parseEntryJson({'title': '挑的'}),
        },
      );
      expect(p.single.fileName, '挑的.mp4');
      expect(p.single.danmaku, isNotNull);
    });

    test('没有能合的就是空的', () {
      expect(planCache([_f('a/entry.json'), _f('a/x.txt')], const {}), isEmpty);
    });

    test('去掉电脑版的 9 个 0，分块也对', () async {
      final body = [0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70];
      final src = Stream<List<int>>.fromIterable([
        '00000'.codeUnits,
        [...'0000'.codeUnits, ...body.take(3)],
        body.skip(3).toList(),
      ]);
      final out = await stripPcHeader(
        src,
      ).fold<List<int>>([], (a, b) => a..addAll(b));
      expect(out, body);
      final plain = Uint8List.fromList(body);
      final out2 = await stripPcHeader(
        Stream.value(plain),
      ).fold<List<int>>([], (a, b) => a..addAll(b));
      expect(out2, body);
      final tiny = await stripPcHeader(
        Stream.value([1, 2]),
      ).fold<List<int>>([], (a, b) => a..addAll(b));
      expect(tiny, [1, 2]);
    });

    test('ffmpeg 参数', () {
      final a = cacheMuxArgs(video: 'v', audio: 'a', out: 'o.mp4', title: 't');
      expect(
        a,
        containsAllInOrder([
          '-i',
          'v',
          '-i',
          'a',
          '-map',
          '0:v:0',
          '-map',
          '1:a:0',
          '-c',
          'copy',
        ]),
      );
      expect(a.last, 'o.mp4');
      final b = cacheMuxArgs(concatList: 'l.txt', out: 'o.mp4');
      expect(
        b,
        containsAllInOrder(['-f', 'concat', '-safe', '0', '-i', 'l.txt']),
      );
    });
  });
}
