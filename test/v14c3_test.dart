import 'package:bili_helper/api.dart';
import 'package:bili_helper/md_view.dart';
import 'package:bili_helper/notebook.dart';
import 'package:bili_helper/pages/notebook_page.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem vid(String bv, String t, {String dur = '10:00'}) => VideoItem(
  aid: 1,
  bvid: bv,
  title: t,
  upMid: 0,
  upName: 'UP',
  pubTs: 0,
  duration: dur,
);

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
  });

  test('时长字符串', () {
    expect(durSec('12:34'), 754);
    expect(durSec('1:00:00'), 3600);
    expect(durSec(''), 0);
  });

  test('笔记本：新建去重、上限、存取、删除', () async {
    final nb = await Notebooks.create('力学', [
      vid('BV1', 'a'),
      vid('BV1', 'a'),
      vid('BV2', 'b', dur: '5:00'),
    ]);
    expect(nb.srcs.length, 2);
    expect(nb.totalSec, 900);
    final big = await Notebooks.create('大', [
      for (var i = 0; i < 70; i++) vid('BV$i', '$i'),
    ]);
    expect(big.srcs.length, Notebooks.maxSrcs);
    nb.name = '力学 2';
    nb.planMin = 30;
    await Notebooks.save(nb);
    final back = Notebooks.all().firstWhere((x) => x.id == nb.id);
    expect(back.name, '力学 2');
    expect(back.planMin, 30);
    expect(back.srcs[1].sec, 300);
    expect(back.srcKey, nb.srcKey);
    await Notebooks.remove(big.id);
    await Notebooks.remove(nb.id);
    expect(Notebooks.all(), isEmpty);
  });

  test('复习：第 1、2、4、7、15 天，复习完一轮往后推，拖下的也算', () async {
    final nb = await Notebooks.create('x', [vid('BV1', 'a'), vid('BV2', 'b')]);
    final day0 = DateTime(2026, 12, 1, 20);
    await Review.setLearned(nb, nb.srcs[0], true, now: day0);
    expect(Review.due([nb], now: DateTime(2026, 12, 1)), isEmpty);
    expect(
      Review.due([nb], now: DateTime(2026, 12, 2, 9)).single.$2.bvid,
      'BV1',
    );
    await Review.done(nb, nb.srcs[0]);
    expect(Review.nextDue(nb.learned['BV1']!, 1), DateTime(2026, 12, 3));
    expect(Review.due([nb], now: DateTime(2026, 12, 2)), isEmpty);
    expect(
      Review.due([nb], now: DateTime(2026, 12, 10)).length,
      1,
      reason: '过期没复习的还在',
    );
    expect(Review.nextDue(0, Review.gaps.length), isNull);
    await Review.setLearned(nb, nb.srcs[0], false);
    expect(Review.due([nb], now: DateTime(2026, 12, 10)), isEmpty);
    await Notebooks.remove(nb.id);
  });

  test('学习计划：按每天时间装箱，复习插在后面，学完的跳过', () {
    final srcs = [
      for (var i = 0; i < 5; i++) NbSrc('BV$i', 'v$i', sec: 600),
      const NbSrc('BVlong', '长', sec: 7200),
      const NbSrc('BVx', '不知道长度'),
    ];
    final p = makePlan(srcs, DateTime(2026, 12, 15, 13), 30, skip: {'BV0'});
    // 每天 30 分钟，10 分钟的视频 ×1.5 = 15 分钟，一天两个
    expect(p[0].day, DateTime(2026, 12, 15));
    expect(p[0].learn.map((s) => s.bvid), ['BV1', 'BV2']);
    expect(p[1].learn.map((s) => s.bvid), ['BV3', 'BV4']);
    expect(p[1].review.map((s) => s.bvid), ['BV1', 'BV2'], reason: '第二天复习第一天的');
    expect(p[2].learn.single.bvid, 'BVlong', reason: '太长的也占一天');
    expect(p[3].learn.single.bvid, 'BVx');
    final last = p.last;
    expect(last.learn, isEmpty);
    expect(last.day, DateTime(2026, 12, 15 + 3 + 15));
    expect(
      makePlan(
        srcs,
        DateTime(2026, 1, 1),
        30,
        skip: {for (final s in srcs) s.bvid},
      ),
      isEmpty,
    );
  });

  test('检索：切块、关键词、越相关越靠前', () {
    final l0 = [
      for (var i = 0; i < 6; i++)
        (
          from: i * 40.0,
          to: i * 40.0 + 40,
          text: i == 3 ? '牛顿第二定律 F=ma 加速度和合外力成正比' : '今天天气不错我们聊点别的',
        ),
    ];
    final l1 = [
      (from: 0.0, to: 30.0, text: '动量守恒定律在碰撞问题里用'),
      (from: 30.0, to: 60.0, text: '加速度的方向和合外力一样'),
    ];
    final c = [...chunksOf(0, l0), ...chunksOf(1, l1)];
    expect(chunksOf(0, l0).length, 2);
    expect(grams('牛顿F=ma'), containsAll(['牛顿', 'f=ma']));
    final hits = retrieve(c, '加速度和合外力是什么关系');
    expect(hits, isNotEmpty);
    expect(hits.any((h) => h.text.contains('牛顿第二定律')), isTrue);
    expect(hits.any((h) => h.src == 1), isTrue);
    expect(retrieve(c, '量子力学'), isEmpty);
    expect(retrieve(c, '加速度', maxChars: 30).length, lessThanOrEqualTo(1));
  });

  test('资料：放得下全放，放不下用要点 + 片段', () {
    final nb = Notebook('n', '物理', const [
      NbSrc('BV1', '牛顿'),
      NbSrc('BV2', '没字幕'),
    ]);
    final lines = [
      [
        (from: 0.0, to: 5.0, text: '惯性定律'),
        (from: 65.0, to: 70.0, text: '加速度定律'),
      ],
      <({double from, double to, String text})>[],
    ];
    final d = NbData(nb, lines, ['[00:00] 惯性', '']);
    expect(d.readable, 1);
    final full = d.context('惯性');
    expect(full, contains('V1：牛顿'));
    expect(full, contains('V2：没字幕（没有字幕'));
    expect(full, contains('===== V1 字幕'));
    final small = d.context('加速度', budget: 10);
    expect(small, contains('每个视频的要点'));
    expect(small, contains('[V1 00:00] 惯性定律 加速度定律'));
    expect(small, isNot(contains('===== V1')));
  });

  test('记忆卡片解析和引用格式', () {
    final c = parseCards(
      '```json\n[{"q":"F=ma 的 a","a":"加速度","at":"V2 03:21"},{"q":"","a":"x"},{"q":"无出处","a":"有"}]\n```',
    );
    expect(c.length, 2);
    expect(c[0].v, 2);
    expect(c[0].at, 201);
    expect(c[1].v, isNull);
    expect(parseCards('不是 JSON'), isEmpty);
    final m = citeRe.firstMatch('见 [V12 1:02:03]')!;
    expect(m[1], '12');
    expect(m[2], '1:02:03');
  });

  test('复习提醒：一天一条，没东西不发，能关', () async {
    final nb = await Notebooks.create('提醒', [vid('BV9', 'a')]);
    final d0 = DateTime(2026, 12, 1, 10);
    await Review.remindOnce(now: d0);
    expect(Store.I.str('studyRemindDay', ''), '', reason: '没东西不发');
    await Review.setLearned(nb, nb.srcs[0], true, now: d0);
    final d1 = DateTime(2026, 12, 2, 9);
    await Store.I.setFlag('studyRemind', false);
    await Review.remindOnce(now: d1);
    expect(Store.I.str('studyRemindDay', ''), '');
    await Store.I.setFlag('studyRemind', true);
    await Review.remindOnce(now: d1);
    expect(Store.I.str('studyRemindDay', ''), '2026-12-2');
    await Notebooks.remove(nb.id);
  });

  testWidgets('笔记本里的出处能点；学习首页空的时候有说明', (t) async {
    (int, int)? hit;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MdView(
            '惯性 [V2 03:21] 和 [00:05]',
            onCite: (v, s) => hit = (v, s),
          ),
        ),
      ),
    );
    await t.tap(find.text('▶ V2 03:21'));
    expect(hit, (2, 201));
    expect(
      find.textContaining('[00:05]', findRichText: true),
      findsOneWidget,
      reason: '没给 onTime 时普通时间点不变成按钮',
    );
    await t.pumpWidget(const MaterialApp(home: NotebooksPage()));
    expect(find.textContaining('还没有笔记本'), findsOneWidget);
    expect(find.text('今天没有要复习的'), findsOneWidget);
  });
}
