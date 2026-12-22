// v1.2.0：转码进度 / 分段、发现页筛选、插件权限、自定义字体、分享卡片、课程、开发者选项
import 'dart:typed_data';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/app_font.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/devtools.dart';
import 'package:bili_helper/discover_filter.dart';
import 'package:bili_helper/mcp.dart';
import 'package:bili_helper/pages/discover_tab.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/pages/share_card_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/transcode.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem _v({
  String title = '标题',
  String up = 'UP',
  String dur = '12:34',
  String play = '',
}) => VideoItem(
  aid: 1,
  bvid: 'BV1xx',
  title: title,
  upMid: 2,
  upName: up,
  pubTs: 1700000000,
  duration: dur,
  play: play,
);

Widget _app(Widget child) =>
    MaterialApp(theme: appTheme(Brightness.light), home: child);

Future<void> _phone(WidgetTester t, {double w = 360, double h = 780}) async {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    Batch.I.jobs.clear();
  });

  group('转码', () {
    test('时长文字 → 秒', () {
      expect(durSec('12:34'), 754);
      expect(durSec('1:02:03'), 3723);
      expect(durSec('乱写'), 0);
    });

    test('10 分钟以下不分段，长音频最多 4 段，关了就 1 段', () {
      expect(autoParts(300, 8), 1);
      expect(autoParts(6000, 8), 4);
      expect(autoParts(6000, 2), 2);
      expect(autoParts(6000, 8, enabled: false), 1);
    });

    test('分段首尾相接，最后一段不限长度', () {
      final r = splitRanges(300, 3);
      expect(r.length, 3);
      expect(r[0], (0.0, 100.0));
      expect(r[1].$1, 100.0);
      expect(r.last.$2, isNull);
      expect(splitRanges(300, 1), [(0.0, null)]);
    });

    test('快速档 / 保持采样率 / 单声道 / 分段参数', () {
      final a = mp3Args('in.m4a', 'out.mp3', const AudioOpts(kbps: 128));
      expect(a, containsAllInOrder(['-c:a', 'libmp3lame', '-b:a', '128k']));
      expect(a, containsAllInOrder(['-compression_level', '7']));
      expect(a, containsAllInOrder(['-ar', '44100']));
      final b = mp3Args(
        'in.m4a',
        'p1.mp3',
        const AudioOpts(fast: false, keepRate: true, mono: true),
        ss: 100,
        t: 50,
      );
      expect(b, isNot(contains('-compression_level')));
      expect(b, isNot(contains('-ar')));
      expect(b, containsAllInOrder(['-ac', '1']));
      expect(b, containsAllInOrder(['-ss', '100.000']));
      expect(b, contains('-write_xing'));
      expect(
        m4aArgs('a.m4a', 'b.m4a', const {}),
        containsAllInOrder(['-c:a', 'copy']),
      );
    });

    test('进度文字：百分比、剩余时间、倍速', () {
      const p = TranscodeProgress(300, 1200, 100);
      expect(p.ratio, 0.25);
      expect(p.speed, 3);
      expect(p.left, 300);
      expect(p.text('转 MP3'), '转 MP3 25% · 还剩约 5 分钟 · 3.0 倍速');
      const start = TranscodeProgress(0, 1200, 0.5);
      expect(start.left, isNull);
      expect(start.text('转 MP3', guessSpeed: 4), '转 MP3 0% · 预计 5 分钟');
      expect(humanDur(30), '30 秒');
      expect(humanDur(3900), '1 小时 5 分');
    });
  });

  group('发现页筛选', () {
    test('播放量文字', () {
      expect(DiscoverFilter.parsePlay('12.3万'), 123000);
      expect(DiscoverFilter.parsePlay('1.2亿'), 120000000);
      expect(DiscoverFilter.parsePlay('5678'), 5678);
      expect(DiscoverFilter.parsePlay(''), -1);
    });

    test('时长、播放量、屏蔽词', () {
      final vs = [
        _v(title: '短视频', dur: '2:00', play: '50万'),
        _v(title: '中视频', dur: '10:00', play: '3000'),
        _v(title: '广告合集', dur: '10:00', play: '20万'),
        _v(title: '长讲座', up: '营销号', dur: '1:30:00', play: '15万'),
      ];
      expect(const DiscoverFilter().apply(vs).length, 4);
      expect(const DiscoverFilter(dur: 1).apply(vs).map((v) => v.title), [
        '短视频',
      ]);
      expect(const DiscoverFilter(dur: 4).apply(vs).map((v) => v.title), [
        '长讲座',
      ]);
      expect(const DiscoverFilter(minPlay: 100000).apply(vs).length, 3);
      expect(
        const DiscoverFilter(block: '广告，营销号').apply(vs).map((v) => v.title),
        ['短视频', '中视频'],
      );
    });

    testWidgets('发现页能打开筛选面板，改了就有小红点', (t) async {
      await _phone(t);
      await t.pumpWidget(_app(DiscoverTab(myMid: 1, onGoTasks: () {})));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.byKey(const ValueKey('dfButton')));
      await t.pumpAndSettle();
      await t.tap(find.text('5 分钟内'));
      await t.pump();
      expect(Store.I.dfDur, 1);
      await t.enterText(find.byKey(const ValueKey('dfBlock')), '广告');
      expect(Store.I.dfBlock, '广告');
      await t.ensureVisible(find.text('全部清掉')); // v1.3：多了「发布时间」，面板变长了
      await t.tap(find.text('全部清掉'));
      await t.pump();
      expect(Store.I.dfDur, 0);
      expect(Store.I.dfBlock, '');
      expect(t.takeException(), isNull);
    });
  });

  group('插件权限', () {
    McpServer s(String perm) =>
        McpServer(
            id: 'x',
            name: '测试',
            url: 'http://127.0.0.1:1/mcp',
            tools: const [
              AiTool('read_it', '读', {}),
              AiTool('write_it', '写', {}),
            ],
          )
          ..perm = perm
          ..ro = ['read_it']
          ..ok = ['read_it']; // v1.4：只读还要用户亲手勾过

    test('每次问：都给 AI；只读：只给只读工具；禁用：都不给', () {
      expect(Mcp.allowed(s('ask'), 'write_it'), isTrue);
      expect(Mcp.allowed(s('read'), 'read_it'), isTrue);
      expect(Mcp.allowed(s('read'), 'write_it'), isFalse);
      expect(Mcp.allowed(s('off'), 'read_it'), isFalse);
    });

    test('默认每次问，存取不丢', () {
      final a = McpServer(id: 'y', name: 'n', url: 'http://a');
      expect(a.perm, 'ask');
      final b = McpServer.fromJson(s('read').toJson());
      expect(b.perm, 'read');
      expect(b.ro, ['read_it']);
    });
  });

  group('字体', () {
    test('只认 TTF / OTF / 字体集合', () {
      Uint8List h(List<int> b) =>
          Uint8List.fromList([...b, ...List.filled(12, 0)]);
      expect(AppFont.looksLikeFont(h([0, 1, 0, 0])), isTrue);
      expect(AppFont.looksLikeFont(h('OTTO'.codeUnits)), isTrue);
      expect(AppFont.looksLikeFont(h('ttcf'.codeUnits)), isTrue);
      expect(AppFont.looksLikeFont(h('PK\x03\x04'.codeUnits)), isFalse);
      expect(AppFont.looksLikeFont(Uint8List(3)), isFalse);
    });

    testWidgets('外观页有「自定义字体」', (t) async {
      await _phone(t, h: 3000);
      await t.pumpWidget(
        _app(const SettingsCategoryPage(cat: SettingsCat.look)),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('fontEntry')), findsOneWidget);
      expect(find.text('恢复默认字体'), findsNothing);
    });
  });

  group('开发者选项', () {
    testWidgets('连点版本号 7 次打开', (t) async {
      await _phone(t, h: 1600);
      await t.pumpWidget(_app(const SettingsPage()));
      await t.pumpAndSettle();
      expect(Store.I.devMode, isFalse);
      for (var i = 0; i < 7; i++) {
        await t.tap(find.byKey(const ValueKey('aboutLine')));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(Store.I.devMode, isTrue);
      await t.pumpAndSettle();
    });

    test('导出的日志把登录信息打码', () async {
      await Store.I.addLog(
        '请求带了 SESSDATA=abcdef123456%2C99 和 bili_jct=0123456789abcdef',
      );
      final s = await exportText();
      expect(s, isNot(contains('abcdef123456')));
      expect(s, isNot(contains('0123456789abcdef')));
    });
  });

  group('分享卡片和课程', () {
    testWidgets('分享卡片画得出来（浅色 / 深色）', (t) async {
      await _phone(t);
      for (final dark in [false, true]) {
        await t.pumpWidget(
          _app(
            Scaffold(
              body: Center(
                child: ShareCard(
                  video: _v(title: '一个标题有点长的视频，看看两行会不会挤出去'),
                  dark: dark,
                ),
              ),
            ),
          ),
        );
        await t.pump();
        expect(find.textContaining('一个标题'), findsOneWidget);
        expect(t.takeException(), isNull);
      }
      expect(videoLink(_v()), 'https://b23.tv/BV1xx');
    });

    test('课程课时包成视频：按课程分文件夹、按课时编号', () {
      const c = Course(seasonId: 9, title: '某门课', total: 12);
      const e = CourseEp(
        epId: 77,
        aid: 5,
        cid: 6,
        index: 3,
        title: '第三讲',
        durSec: 600,
      );
      final v = VideoItem.courseOf(c, e);
      expect(v.isCourse, isTrue);
      expect(v.courseEp, 77);
      expect(v.group, '某门课');
      expect(v.no, 3);
      expect(v.of, 12);
      expect(v.cids, [6]);
      expect(v.asCourseEp.epId, 77);
      expect(_v().isCourse, isFalse);
      expect(videoLink(v), 'https://www.bilibili.com/cheese/play/ep77');
    });
  });
}
