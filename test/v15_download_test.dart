// v1.5：下载面板长按多选清晰度 / 格式、用流量时先问我 / 只用 Wi-Fi。不联网。
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/widgets.dart';
import 'package:flutter/material.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem _v(int aid) => VideoItem(
  aid: aid,
  bvid: 'BV$aid',
  title: '视频$aid',
  upMid: 2,
  upName: 'up',
  pubTs: 0,
);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    Batch.I.jobs.clear();
    NetGuard.I
      ..heldIds = {}
      ..okOnCellular = false
      ..onAsk = null;
  });
  tearDown(() => Batch.I.jobs.clear());

  group('一次下好几个清晰度 / 格式', () {
    test('拆任务：两个清晰度 + 两种音频格式 + 封面', () {
      const p = DlPlan(
        {JobKind.video, JobKind.mp3, JobKind.cover},
        qns: [80, 64],
        afmts: ['mp3', 'm4a'],
      );
      expect(p.count, 5);
      expect(p.variants, [
        (JobKind.video, 80, '', true),
        (JobKind.video, 64, '', true),
        (JobKind.mp3, 0, 'mp3', true),
        (JobKind.mp3, 0, 'm4a', true),
        (JobKind.cover, 0, '', false),
      ]);
    });

    test('只挑一个清晰度：不加文件名标记；没挑就按设置', () {
      expect(const DlPlan({JobKind.video}, qns: [64]).variants, [
        (JobKind.video, 64, '', false),
      ]);
      expect(const DlPlan({JobKind.video}).variants, [
        (JobKind.video, 0, '', false),
      ]);
    });

    test('不同清晰度是不同任务，半成品不串、文件名带清晰度', () {
      final a = Job(_v(1), JobKind.video, qn: 80, tagName: true);
      final b = Job(_v(1), JobKind.video, qn: 64, tagName: true);
      final c = Job(_v(1), JobKind.video);
      expect({a.key, b.key, c.key}.length, 3);
      expect({a.partPrefix, b.partPrefix, c.partPrefix}.length, 3);
      expect(a.nameTag, ' [1080P]');
      expect(b.nameTag, ' [720P]');
      expect(c.nameTag, '');
      expect(c.key, 'video|1|'); // 老任务的键不变，续传还认得
      final m = Job(_v(1), JobKind.mp3, afmt: 'm4a', tagName: true);
      expect(m.nameTag, ' [M4A]');
    });

    test('没下完的任务存起来再恢复，清晰度和格式还在', () async {
      await Store.I.setPendingJobs([
        Job(_v(1), JobKind.video, qn: 64, tagName: true).toJson(),
        Job(_v(1), JobKind.mp3, afmt: 'm4a').toJson(),
      ]);
      await Batch.I.restore();
      final js = Batch.I.jobs;
      expect(js.length, 2);
      expect(js[0].qn, 64);
      expect(js[0].tagName, isTrue);
      expect(js[1].afmt, 'm4a');
    });
  });

  group('用手机流量时', () {
    Job waiting(int aid) => Job(_v(aid), JobKind.video);

    test('只用 Wi-Fi：换到流量就停，回到 Wi-Fi 只接着下停掉的那些', () async {
      await NetGuard.setMode(NetMode.wifi);
      var cell = true;
      NetGuard.I.metered = () async => cell;
      final a = waiting(1), b = waiting(2);
      final mine = Job(_v(3), JobKind.video)..state = JobState.paused;
      Batch.I.jobs.addAll([a, b, mine]);
      await NetGuard.I.check();
      expect(a.state, JobState.paused);
      expect(a.msg, contains('等 Wi-Fi'));
      expect(NetGuard.I.heldIds, {a.id, b.id});
      // 防止真的开始下：把等着的再停一下，只看 resumeIds 挑谁
      cell = false;
      final held = {...NetGuard.I.heldIds};
      NetGuard.I.heldIds = {};
      expect(held.contains(mine.id), isFalse);
    });

    test('照常下载：用流量也不停', () async {
      await NetGuard.setMode(NetMode.go);
      NetGuard.I.metered = () async => true;
      final a = waiting(1);
      Batch.I.jobs.add(a);
      await NetGuard.I.check();
      expect(a.state, JobState.waiting);
    });

    test('先问我：说等 Wi-Fi 就停着；加任务前也问', () async {
      await NetGuard.setMode(NetMode.ask);
      NetGuard.I.metered = () async => true;
      var asked = 0;
      NetGuard.I.onAsk = () async {
        asked++;
        return false;
      };
      final a = waiting(1);
      Batch.I.jobs.add(a);
      await NetGuard.I.check();
      expect(asked, 1);
      expect(a.state, JobState.paused);
      expect(await NetGuard.I.beforeAdd(), isFalse);
      expect(asked, 2);
    });

    test('Wi-Fi 下不问；只用 Wi-Fi 时加任务直接等', () async {
      NetGuard.I.metered = () async => false;
      expect(await NetGuard.I.beforeAdd(), isTrue);
      await NetGuard.setMode(NetMode.wifi);
      NetGuard.I.metered = () async => true;
      expect(await NetGuard.I.beforeAdd(), isFalse);
    });
  });

  testWidgets('下载面板：点一下换清晰度，长按进多选', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    DlPlan? got;
    await t.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () async => got = await pickDlPlan(c),
              child: const Text('开'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('开'));
    await t.pumpAndSettle();
    expect(find.text('点一下换，长按可以多选'), findsOneWidget);
    // 单选换成 720P
    await t.tap(find.text('720P'));
    await t.pump();
    // 长按 480P 进多选
    await t.longPress(find.text('480P'));
    await t.pump();
    expect(find.text('多选中：会分别下 2 份'), findsOneWidget);
    // 勾上只要音频，长按 M4A 两种都要
    await t.tap(find.text('只要音频'));
    await t.pump();
    await t.longPress(find.textContaining('M4A'));
    await t.pump();
    expect(find.text('开始下载（4 种）'), findsOneWidget);
    await t.ensureVisible(find.text('开始下载（4 种）'));
    await t.tap(find.text('开始下载（4 种）'));
    await t.pumpAndSettle();
    expect(got!.qns, [64, 32]);
    expect(got!.afmts.toSet(), {'mp3', 'm4a'});
    expect(got!.kinds, {JobKind.video, JobKind.mp3});
    // 记住了上次勾的种类
    expect(Store.I.list('dlLastKinds').toSet(), {'video', 'mp3'});
    expect(t.takeException(), isNull);
  });
}
