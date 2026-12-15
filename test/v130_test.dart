// v1.3.0：定时关闭、设置备份、AI 总结、投屏、双语字幕、歌词、番剧下载（都不联网）
import 'dart:convert';

import 'package:bili_helper/ai_text.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/backup.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/cast.dart';
import 'package:bili_helper/lyrics.dart';
import 'package:bili_helper/pages/backup_page.dart';
import 'package:bili_helper/pages/pgc_page.dart';
import 'package:bili_helper/pages/sleep_sheet.dart';
import 'package:bili_helper/pgc.dart';
import 'package:bili_helper/sleep_timer.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/subs_bilingual.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

SubLine _s(double a, double b, String t) => (from: a, to: b, text: t);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    Batch.I.jobs.clear();
  });

  group('定时关闭', () {
    test('到点把登记的播放器都停掉', () async {
      final t = SleepTimer(tick: const Duration(milliseconds: 10));
      var stopped = 0;
      t.register('a', () async => stopped++);
      t.register('b', () async => stopped++);
      t.startTimer(const Duration(milliseconds: 50));
      expect(t.mode, SleepMode.timer);
      expect(t.label, contains('后停'));
      await Future.delayed(const Duration(milliseconds: 200));
      expect(stopped, 2);
      expect(t.active, isFalse);
    });

    test('播完这一个就停：只在播完时停，取消后不停', () async {
      final t = SleepTimer();
      var stopped = 0;
      t.register('a', () async => stopped++);
      await t.itemEnded();
      expect(stopped, 0); // 没开定时
      t.startEndOfItem();
      expect(t.label, '播完这一个就停');
      await t.itemEnded();
      expect(stopped, 1);
      expect(t.active, isFalse);
      t.startEndOfItem();
      t.cancel();
      await t.itemEnded();
      expect(stopped, 1);
    });
  });

  group('设置备份', () {
    test('只备份设置，Key / 日志 / 记录 / 插件请求头都不进去', () {
      final raw = <String, Object>{
        'dlQn': 80,
        'themeMode': 'dark',
        'pureBlack': true,
        'dfBlock': '广告',
        'aiKey': 'sk-secret',
        'aiKeyEnc': 'xxx',
        'davPass': 'p',
        'davPassEnc': 'p2',
        'logs': ['a'],
        'done': ['1'],
        'aiChats': '[]',
        'fold_x': true,
        'mcpServers': jsonEncode([
          {
            'id': '1',
            'name': 'n',
            'url': 'u',
            'h': {'Authorization': 'Bearer t0ken'},
          },
        ]),
      };
      final b = buildBackup(raw);
      final text = jsonEncode(b);
      expect(text, isNot(contains('sk-secret')));
      expect(text, isNot(contains('t0ken')));
      expect(text, isNot(contains('davPass')));
      final keys = [for (final e in b['items'] as List) e['k']];
      expect(
        keys,
        containsAll([
          'dlQn',
          'themeMode',
          'pureBlack',
          'dfBlock',
          'fold_x',
          'mcpServers',
        ]),
      );
      expect(keys, isNot(contains('aiKey')));
      expect(keys, isNot(contains('logs')));
      expect(keys, isNot(contains('done')));
    });

    test('导入只写认识的设置，类型不对的丢掉', () {
      final text = jsonEncode({
        'app': 'bili-helper',
        'kind': 'settings',
        'items': [
          {'k': 'dlQn', 't': 'i', 'v': 112},
          {'k': 'dlCodec', 't': 'i', 'v': 7}, // 类型不对
          {'k': 'aiKey', 't': 's', 'v': 'evil'}, // 不认识
          {'k': 'dfBlock', 't': 's', 'v': 'a b'},
          {'k': 'mcpServers', 't': 's', 'v': '[{"id":"1","h":{"X":"y"}}]'},
        ],
      });
      final m = parseBackup(text);
      expect(m['dlQn'], 112);
      expect(m.containsKey('dlCodec'), isFalse);
      expect(m.containsKey('aiKey'), isFalse);
      expect(m['dfBlock'], 'a b');
      expect(m['mcpServers'], isNot(contains('"y"')));
      expect(() => parseBackup('{"app":"x"}'), throwsFormatException);
      for (final k in backupKeys) {
        expect(backupTypeOf(k), isNotNull, reason: k);
      }
    });

    test('导出再导入，设置回来', () async {
      Store.I.dlQn = 116;
      Store.I.dfBlock = '剧透';
      await Store.I.setStr('aiKey', 'sk');
      final bytes = Backup.exportBytes();
      SharedPreferences.setMockInitialValues({});
      await Store.I.init();
      final n = await Backup.importText(utf8.decode(bytes));
      expect(n, greaterThanOrEqualTo(2));
      expect(Store.I.dlQn, 116);
      expect(Store.I.dfBlock, '剧透');
      expect(Store.I.str('aiKey'), '');
    });

    test('WebDAV 地址拼接', () {
      expect(
        Backup.davFileUrl('https://dav.x.com/dav/bili/'),
        'https://dav.x.com/dav/bili/${Backup.fileName}',
      );
    });
  });

  group('AI 总结', () {
    test('B站 官方总结解析', () {
      final s = AiSummary.parse({
        'code': 0,
        'model_result': {
          'summary': '讲了怎么做饭',
          'outline': [
            {
              'title': '准备',
              'timestamp': 0,
              'part_outline': [
                {'timestamp': 12, 'content': '切菜'},
                {'timestamp': 65, 'content': '热锅'},
              ],
            },
          ],
        },
      });
      expect(s.ok, isTrue);
      expect(s.summary, '讲了怎么做饭');
      expect(s.outline.single.points.last.at, 65);
      expect(AiSummary.parse({'code': 1}).ok, isFalse);
      expect(AiSummary.parse({'code': -1}).why, contains('不给'));
    });

    test('自己的 AI 回的文字拆成总结 + 带时间的要点', () {
      final s = parseMySummary(
        '总结：这期讲显卡。\n比较了两张卡。\n[01:02] 开箱\n- [1:02:03] 跑分',
      );
      expect(s.ok, isTrue);
      expect(s.mine, isTrue);
      expect(s.summary, '这期讲显卡。\n比较了两张卡。');
      expect(s.outline.single.points.map((p) => p.at), [62, 3723]);
    });

    test('字幕太长会抽样', () {
      final lines = [
        for (var i = 0; i < 2000; i++) _s(i.toDouble(), i + 1.0, '第 $i 句字幕内容'),
      ];
      final p = subsForPrompt(lines, maxChars: 3000);
      expect(p.length, lessThanOrEqualTo(3200));
      expect(p, startsWith('[00:00]'));
    });
  });

  group('双语字幕', () {
    test('语言归类和配对', () {
      expect(langKey('zh-CN'), 'zh');
      expect(langKey('ai-en'), 'en');
      expect(secondLangFor('ai-zh', 'auto'), 'en');
      expect(secondLangFor('en-US', 'auto'), 'zh');
      expect(secondLangFor('zh-CN', 'ja'), 'ja');
      const zh = SubtitleTrack('zh-CN', '中文', 'u1', false);
      const enAi = SubtitleTrack('ai-en', '英文', 'u2', true);
      const en = SubtitleTrack('en-US', '英文', 'u3', false);
      expect(findSecond([zh, enAi, en], zh, 'en')!.url, 'u3'); // 人工的优先
      expect(findSecond([zh], zh, 'en'), isNull);
    });

    test('按时间重叠配句', () {
      final a = [_s(0, 2, '你好'), _s(2, 4, '再见'), _s(10, 12, '没人配')];
      final b = [_s(0.1, 1.9, 'Hello'), _s(2.2, 4.5, 'Bye'), _s(20, 21, 'x')];
      final m = mergeBilingual(a, b);
      expect(m.map((l) => l.text), ['你好\nHello', '再见\nBye', '没人配']);
    });

    test('机翻结果按编号放回', () {
      expect(parseNumbered('1|one\n3｜three\n乱写\n9|越界', 3), [
        'one',
        '',
        'three',
      ]);
      final m = mergeTranslated([_s(0, 1, '一'), _s(1, 2, '二')], ['one', '']);
      expect(m.map((l) => l.text), ['一\none', '二']);
    });
  });

  group('歌词', () {
    test('LRC：多个时间标签、offset、信息行', () {
      final l = parseLrc(
        '[ti:歌]\n[offset:+500]\n[00:01.50][00:10.00]副歌\n[00:05.2]第二句\n',
      );
      expect(l.map((x) => x.text), ['副歌', '第二句', '副歌']);
      expect(l.first.at, const Duration(seconds: 1)); // 1.5s - 0.5s
      expect(l[1].at, const Duration(milliseconds: 4700));
    });

    test('SRT 和当前句', () {
      final l = parseLyrics(
        '1\n00:00:01,000 --> 00:00:02,000\n一\n\n2\n00:00:03,500 --> 00:00:04,000\n二\n',
      );
      expect(l.length, 2);
      expect(lyricIndexAt(l, Duration.zero), -1);
      expect(lyricIndexAt(l, const Duration(seconds: 2)), 0);
      expect(lyricIndexAt(l, const Duration(seconds: 9)), 1);
      expect(sideLyricPaths('/a/b/歌.mp3'), ['/a/b/歌.lrc', '/a/b/歌.srt']);
    });
  });

  group('投屏', () {
    test('SSDP 回复和设备描述', () {
      final h = parseSsdp(
        'HTTP/1.1 200 OK\r\nLOCATION: http://192.168.1.5:49152/desc.xml\r\nST: x\r\n\r\n',
      );
      expect(h['location'], 'http://192.168.1.5:49152/desc.xml');
      const xml =
          '''<root><device><friendlyName>客厅电视 &amp; 盒子</friendlyName><serviceList>
<service><serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType><controlURL>/rc</controlURL></service>
<service><serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType><controlURL>/upnp/control/AVTransport1</controlURL></service>
</serviceList></device></root>''';
      final d = parseDescription(xml, 'http://192.168.1.5:49152/desc.xml')!;
      expect(d.name, '客厅电视 & 盒子');
      expect(
        d.controlUrl,
        'http://192.168.1.5:49152/upnp/control/AVTransport1',
      );
      expect(parseDescription('<root></root>', 'http://x/'), isNull);
    });

    test('SOAP、时间、Range', () {
      final e = soapEnvelope('Seek', {'InstanceID': '0', 'Target': '00:01:00'});
      expect(e, contains('<u:Seek xmlns:u="$avTransport">'));
      expect(e, contains('<Target>00:01:00</Target>'));
      expect(
        didlFor('A<B', 'http://x/v?a=1&b=2', 'video/mp4'),
        contains('A&lt;B'),
      );
      expect(hms(const Duration(seconds: 3723)), '01:02:03');
      expect(parseHms('01:02:03.000'), const Duration(seconds: 3723));
      expect(parseRange('bytes=100-'), (100, null));
      expect(parseRange('bytes=0-99'), (0, 99));
      expect(parseRange('bytes=-500'), (-500, null));
      expect(parseRange('items=1-2'), isNull);
      expect(mimeOfVideo('/a/b.MKV'), 'video/x-matroska');
    });
  });

  group('番剧', () {
    final season = {
      'season_id': 33,
      'season_title': '某番',
      'cover': 'c',
      'type_name': '番剧',
      'episodes': [
        {
          'ep_id': 1,
          'aid': 11,
          'cid': 111,
          'title': '1',
          'long_title': '开始',
          'status': 2,
          'duration': 1440000,
        },
        {
          'id': 2,
          'aid': 12,
          'cid': 112,
          'title': '2',
          'long_title': '',
          'status': 13,
          'badge': '会员',
        },
        {
          'ep_id': 3,
          'aid': 13,
          'cid': 113,
          'title': '3',
          'status': 2,
          'badge_info': {'text': '付费'},
        },
      ],
      'section': [
        {
          'title': 'PV',
          'episodes': [
            {'ep_id': 9, 'aid': 19, 'cid': 119, 'title': 'PV1', 'status': 2},
          ],
        },
      ],
    };

    test('集数解析、能不能下', () {
      final (s, eps) = parsePgcSeason(season);
      expect(s.title, '某番');
      expect(s.total, 3);
      expect(eps.map((e) => e.epId), [1, 2, 3, 9]);
      expect(eps[0].display, '第 1 话 开始');
      expect(eps[0].durSec, 1440);
      expect(eps[1].access, PgcAccess.vip);
      expect(eps[2].access, PgcAccess.pay);
      expect(eps[3].section, 'PV');
      expect(pgcBlockReason(eps[0], vip: false, loggedIn: false), isNull);
      expect(
        pgcBlockReason(eps[1], vip: false, loggedIn: true),
        contains('不是大会员'),
      );
      expect(pgcBlockReason(eps[1], vip: true, loggedIn: true), isNull);
      expect(pgcBlockReason(eps[2], vip: true, loggedIn: true), contains('付费'));
      expect(pgcAccessOf(13, '限免'), PgcAccess.free);
    });

    test('DRM / 试看 / 没地址都不下，正常的能挑流', () {
      expect(pgcPlayBlock({'is_drm': true}), contains('DRM'));
      expect(
        pgcPlayBlock({
          'dash': {
            'video': [
              {'id': 80, 'drm_type': 1},
            ],
          },
        }),
        contains('DRM'),
      );
      expect(
        pgcPlayBlock({
          'is_preview': 1,
          'durl': [{}],
        }),
        contains('试看'),
      );
      expect(pgcPlayBlock({}), contains('拿不到'));
      expect(pgcErrorText(-10403, '大会员专享限制'), contains('大会员'));
      expect(pgcErrorText(-10403, '抱歉您所在地区不可观看！'), contains('地区'));
      final ok = {
        'accept_quality': [80, 64],
        'dash': {
          'video': [
            {
              'id': 80,
              'codecs': 'avc1.640032',
              'baseUrl': 'https://v/80',
              'width': 1920,
              'height': 1080,
            },
            {'id': 64, 'codecs': 'avc1.64001F', 'baseUrl': 'https://v/64'},
          ],
          'audio': [
            {
              'id': 30280,
              'codecs': 'mp4a.40.2',
              'bandwidth': 300,
              'baseUrl': 'https://a/1',
            },
          ],
        },
      };
      expect(pgcPlayBlock(ok), isNull);
      final p = pickFromPlayData(ok, 80);
      expect(p.qn, 80);
      expect(p.videoUrls, ['https://v/80']);
      expect(p.audioUrls, ['https://a/1']);
    });

    test('包成下载任务、链接识别', () {
      final (s, eps) = parsePgcSeason(season);
      final v = VideoItem.pgcOf(s, eps.first);
      expect(v.isPgc, isTrue);
      expect(v.isEpisode, isTrue);
      expect(v.pgcEp, 1);
      expect(v.cids, [111]);
      expect(v.group, '某番');
      expect(v.no, 1);
      expect(v.webUrl, 'https://www.bilibili.com/bangumi/play/ep1');
      expect(VideoItem.fromJson(v.toJson()).isPgc, isTrue);
      final pv = VideoItem.pgcOf(s, eps.last);
      expect(pv.group, '某番 PV');
      expect(pv.no, 0);
      expect(pgcIdsOf('https://www.bilibili.com/bangumi/play/ep12345?x=1'), (
        ep: 12345,
        ss: 0,
      ));
      expect(pgcIdsOf('看这个 ss4567'), (ep: 0, ss: 4567));
      expect(pgcIdsOf('BV1xx411c7mD'), isNull);
    });
  });

  group('界面', () {
    Future<void> phone(WidgetTester t) async {
      t.view.physicalSize = const Size(360 * 3, 780 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
    }

    testWidgets('备份页', (t) async {
      await phone(t);
      await t.pumpWidget(
        MaterialApp(
          theme: appTheme(Brightness.light),
          home: const BackupPage(),
        ),
      );
      expect(find.text('导出到文件'), findsOneWidget);
      expect(find.text('从 WebDAV 恢复'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('定时关闭按钮和选项', (t) async {
      await phone(t);
      await t.pumpWidget(
        MaterialApp(
          theme: appTheme(Brightness.light),
          home: Scaffold(appBar: AppBar(actions: const [SleepButton()])),
        ),
      );
      await t.tap(find.byIcon(Icons.bedtime_outlined));
      await t.pumpAndSettle();
      expect(find.text('播完这一个就停'), findsOneWidget);
      await t.tap(find.text('30 分钟后'));
      await t.pumpAndSettle();
      expect(SleepTimer.I.mode, SleepMode.timer);
      SleepTimer.I.cancel();
      await t.pump();
      expect(t.takeException(), isNull);
    });
  });
}
