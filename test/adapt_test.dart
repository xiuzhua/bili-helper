// 安卓适配：小屏、横屏、平板、大字号、导航条、刘海。不联网。
// 有布局溢出（黄黑条）或异常，flutter_test 会直接判失败。
import 'package:bili_helper/adapt.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/pages/guide_page.dart';
import 'package:bili_helper/pages/home_tab.dart';
import 'package:bili_helper/pages/study_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _screens = <(String, double, double, double)>[
  ('小屏', 320, 568, 1.0),
  ('小屏大字', 320, 568, 2.0),
  ('普通手机大字', 360, 780, 2.0),
  ('手机横屏', 780, 360, 1.3),
  ('折叠屏展开', 673, 841, 1.0),
  ('平板横屏', 1280, 800, 1.0),
];

void _screen(
  WidgetTester t,
  double w,
  double h, {
  FakeViewPadding padding = FakeViewPadding.zero,
}) {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  t.view.padding = padding;
  addTearDown(t.view.reset);
}

Widget _app(Widget home, {double scale = 1}) => MaterialApp(
  theme: appTheme(Brightness.light),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(scale)),
    child: SideInset(child: child!),
  ),
  home: home,
);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'totalLikes': 123456,
      'totalCoins': 789,
      'totalDownloads': 4321,
    });
    await Store.I.init();
    Batch.I.jobs.clear();
  });

  test('常驻侧栏：手机横屏不出现，平板横屏出现', () {
    expect(wideLayout(const Size(915, 412), desktop: false), isFalse);
    expect(wideLayout(const Size(800, 1280), desktop: false), isFalse);
    expect(wideLayout(const Size(1280, 800), desktop: false), isTrue);
    expect(wideLayout(const Size(899, 700), desktop: true), isFalse);
    expect(wideLayout(const Size(900, 400), desktop: true), isTrue);
  });

  test('视频网格列数', () {
    expect(CardGridDelegate.colsFor(200), 1);
    expect(CardGridDelegate.colsFor(296), 2);
    expect(CardGridDelegate.colsFor(336), 2);
    expect(CardGridDelegate.colsFor(650), 3);
    expect(CardGridDelegate.colsFor(1000), 4);
  });

  testWidgets('列表底部让开导航条，横条随字号长高但不缩小', (t) async {
    _screen(t, 360, 780, padding: const FakeViewPadding(bottom: 48));
    late EdgeInsets p;
    late double tall;
    Widget probe() => Builder(
      builder: (context) {
        p = padSafe(context, const EdgeInsets.fromLTRB(1, 2, 3, 4));
        tall = tallFor(context, 64);
        return const SizedBox();
      },
    );
    await t.pumpWidget(_app(probe(), scale: 2));
    expect(p, const EdgeInsets.fromLTRB(1, 2, 3, 52));
    expect(tall, 128);
    await t.pumpWidget(_app(probe(), scale: 0.8));
    expect(tall, 64);
  });

  testWidgets('横屏刘海：平时往里让，全屏时铺满', (t) async {
    _screen(
      t,
      800,
      360,
      padding: const FakeViewPadding(left: 40, right: 24),
    );
    const key = ValueKey('box');
    await t.pumpWidget(_app(const SizedBox.expand(key: key)));
    expect(t.getRect(find.byKey(key)), const Rect.fromLTWH(40, 0, 736, 360));
    SideInset.hold();
    await t.pump();
    expect(t.getRect(find.byKey(key)), const Rect.fromLTWH(0, 0, 800, 360));
    SideInset.release();
    await t.pump();
    expect(t.getSize(find.byKey(key)).width, 736);
  });

  testWidgets('横屏弹窗：最高八成，最后一项滚得到', (t) async {
    _screen(t, 780, 360);
    await t.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => SheetScroll(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < 12; i++)
                        ListTile(title: Text('选项$i')),
                    ],
                  ),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    expect(
      t.getSize(find.byType(SheetScroll)).height,
      lessThanOrEqualTo(360 * 0.8 + 0.01),
    );
    await t.ensureVisible(find.text('选项11'));
    await t.pumpAndSettle();
    expect(find.text('选项11').hitTestable(), findsOneWidget);
  });

  testWidgets('画面限高：横屏时不会比上限高', (t) async {
    _screen(t, 800, 360);
    const key = ValueKey('video');
    await t.pumpWidget(
      _app(
        ListView(
          children: const [
            LimitedAspect(
              aspectRatio: 16 / 9,
              maxHeight: 180,
              child: SizedBox.expand(key: key),
            ),
          ],
        ),
      ),
    );
    expect(t.getSize(find.byKey(key)), const Size(320, 180));
  });

  testWidgets('提示页：放得下居中，放不下能滚到按钮', (t) async {
    _screen(t, 320, 200);
    var hit = 0;
    await t.pumpWidget(
      _app(
        Scaffold(body: msgView('出错了，' * 40, retry: () => hit++)),
        scale: 2,
      ),
    );
    await t.ensureVisible(find.text('再试一次'));
    await t.pumpAndSettle();
    await t.tap(find.text('再试一次'));
    expect(hit, 1);
  });

  for (final (name, w, h, scale) in _screens) {
    testWidgets('$name ${w.toInt()}×${h.toInt()} 字号×$scale：概览页', (t) async {
      _screen(t, w, h, padding: const FakeViewPadding(top: 24, bottom: 48));
      await t.pumpWidget(
        _app(
          Scaffold(
            body: HomeDashboard(
              nav: NavInfo(
                true,
                123456789,
                '一头秀猪的小号名字有点长',
                1234.5,
                level: 5,
                vipStatus: 1,
                vipLabel: '年度大会员',
              ),
              reward: DailyReward(true, false, true, 20),
              status: '巡检中… 第 3 / 12 个视频，这一行状态文字也可能很长很长',
              onRefresh: () async {},
              onRun: () {},
              onSettings: () {},
              onTab: (_) {},
            ),
          ),
          scale: scale,
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      // 票在「在线看」下面，矮屏幕、大字时要先滚过去；等那一排定下来再滚
      await t.pump(const Duration(milliseconds: 300));
      await t.ensureVisible(
        find.byType(PageView, skipOffstage: false).first,
      );
      await t.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 5; i++) {
        await t.drag(find.byType(PageView).first, const Offset(-260, 0));
        await t.pump(const Duration(milliseconds: 700));
      }
      await t.pump(const Duration(seconds: 2));
      for (var i = 0; i < 6; i++) {
        await t.drag(find.byType(Scrollable).first, const Offset(0, -250));
        await t.pump(const Duration(milliseconds: 300));
      }
    });

    testWidgets('$name ${w.toInt()}×${h.toInt()} 字号×$scale：视频网格', (t) async {
      _screen(t, w, h);
      await t.pumpWidget(
        _app(
          Scaffold(
            body: Builder(
              builder: (context) => GridView.builder(
                padding: const EdgeInsets.all(12),
                gridDelegate: videoGridDelegate(context),
                itemCount: 8,
                itemBuilder: (_, i) => VideoCard(
                  VideoItem(
                    aid: 1000 + i,
                    bvid: 'BV1xx$i',
                    title: i.isEven ? '短标题' : '长' * 60,
                    upMid: 42,
                    upName: '一个名字很长很长的UP主',
                    pubTs: 1700000000,
                    duration: '12:34',
                    play: '1234567',
                  ),
                  showUp: true,
                  selected: i == 1,
                  onTap: () {},
                ),
              ),
            ),
          ),
          scale: scale,
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byType(VideoCard), findsWidgets);
    });

    testWidgets('$name ${w.toInt()}×${h.toInt()} 字号×$scale：新手教程', (t) async {
      _screen(t, w, h, padding: const FakeViewPadding(top: 24, bottom: 48));
      await t.pumpWidget(_app(const GuidePage(), scale: scale));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.byKey(const ValueKey('guideNext')));
      await t.pumpAndSettle();
      expect(find.text('上一步'), findsOneWidget);
    });
  }
}
