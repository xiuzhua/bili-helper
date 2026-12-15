import 'package:bili_helper/ai_assist.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/pages/assist_page.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem vid(String bv, String t, {String dur = '10:00', int ts = 0}) =>
    VideoItem(
      aid: 1,
      bvid: bv,
      title: t,
      upMid: 0,
      upName: 'UP',
      pubTs: ts,
      duration: dur,
    );

DlRecord rec(String id, String title, String up, String kind, String path) =>
    DlRecord(
      id: id,
      kind: kind,
      title: title,
      upName: up,
      cover: '',
      label: '',
      paths: [path],
      ts: int.parse(id),
    );

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await Store.I.addDlRecords([
      rec('1', '【钢琴】雨天治愈纯音乐合集', '琴房', 'mp3', '/m/rain.mp3'),
      rec('2', '导数的几何意义 高考数学', '数学老师', 'video', '/v/d.mp4'),
      rec('3', 'Lofi hip hop 学习用', 'Chill', 'mp3', '/m/lofi.mp3'),
      rec('4', '英语听力 30 分钟', '英语角', 'mp3', '/m/en.mp3'),
    ]);
  });

  test('从 AI 回答里抠字符串数组', () {
    expect(parseStrList('好的 ["a"," b ","a",3,""]'), ['a', 'b']);
    expect(parseStrList('没有'), isEmpty);
    expect(parseStrList('["x","y","z"]', max: 2), ['x', 'y']);
  });

  test('调研：几个搜索结果轮流取、去重、太短的放后面', () {
    final l = Research.interleave([
      [vid('A', 'a'), vid('B', 'b'), vid('S', 'short', dur: '0:30')],
      [vid('B', 'b'), vid('C', 'c')],
    ]);
    expect(l.map((v) => v.bvid), ['A', 'B', 'C', 'S']);
  });

  test('按意思搜：原词优先，扩出来的词也能找到', () {
    final recs = Store.I.dlHistory;
    final a = LocalSearch.rank(recs, '导数', const []);
    expect(a.first.rec.title, contains('导数'));
    expect(a.length, 1);
    // 「放松的歌」本身搜不到，扩成纯音乐 / lofi 就能找到
    expect(LocalSearch.rank(recs, '放松的歌', const []), isEmpty);
    final b = LocalSearch.rank(recs, '放松的歌', const ['纯音乐', 'lofi', '钢琴']);
    expect(b.map((h) => h.rec.id).toSet(), {'1', '3'});
    expect(b.first.why, isNotEmpty);
    expect(b.first.path, startsWith('/m/'));
    expect(LocalSearch.rank(recs, '', const []), isEmpty);
  });

  test('关注摘要：只挑新的、最新在前、限数量；第一次看两天', () {
    final now = DateTime(2026, 12, 15, 18);
    final t = now.millisecondsSinceEpoch ~/ 1000;
    final feed = [
      vid('A', 'a', ts: t - 100),
      vid('B', 'b', ts: t - 5 * 86400),
      vid('C', 'c', ts: t - 50),
      vid('A', 'a', ts: t - 100),
    ];
    expect(UpDigest.pick(feed, 0, now).map((v) => v.bvid), ['C', 'A']);
    expect(UpDigest.pick(feed, t - 60, now).map((v) => v.bvid), ['C']);
    expect(UpDigest.pick(feed, 0, now, maxN: 1).length, 1);
  });

  test('关注摘要：到点没、拼 Markdown', () async {
    final now = DateTime(2026, 12, 15, 18, 30);
    expect(UpDigest.due(now), isFalse);
    await UpDigest.setAt(18 * 60);
    expect(UpDigest.due(now), isTrue);
    expect(UpDigest.due(DateTime(2026, 12, 15, 17, 59)), isFalse);
    await Store.I.setStr('digestDay', UpDigest.dayKey(now));
    expect(UpDigest.due(now), isFalse);
    await UpDigest.setAt(-1);
    final md = UpDigest.toMarkdown([
      DigestItem(vid('BV1', '标题', ts: 1765800000), '讲了导数\n- 要点', false),
    ], now);
    expect(md, contains('## 标题'));
    expect(md, contains('没字幕'));
    expect(UpDigest.toMarkdown(const [], now), contains('没有发新视频'));
  });

  test('没到点不做摘要', () async {
    expect(await digestIfDue(now: DateTime(2026, 12, 16, 9)), isFalse);
  });

  testWidgets('AI 工具箱、搜索页、摘要页能打开', (t) async {
    await t.pumpWidget(const MaterialApp(home: AssistHubPage()));
    expect(find.text('深度调研'), findsOneWidget);
    expect(find.text('搜我下过的'), findsOneWidget);
    expect(find.text('关注更新摘要'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(home: LocalSearchPage(query: '导数')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('导数的几何意义'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(home: DigestPage()));
    expect(find.text('每天自动做一次'), findsOneWidget);
    expect(find.text('还没做过'), findsOneWidget);
    await t.pumpWidget(const MaterialApp(home: ResearchPage(topic: '洛必达')));
    expect(find.text('开始'), findsOneWidget);
  });
}
