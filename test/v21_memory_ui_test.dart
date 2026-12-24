// v1.8：AI 记忆页。看、改、删了放回去、整篇改、退回旧版本、开关；小屏大字和电脑大窗口不溢出
import 'package:bili_helper/ai.dart';
import 'package:bili_helper/mem_doc.dart';
import 'package:bili_helper/memory.dart';
import 'package:bili_helper/pages/memory_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final m = AiMemory.I;

Future<void> _open(
  WidgetTester t, {
  double w = 390,
  double h = 1400,
  double text = 1,
  bool dark = false,
}) async {
  t.view.physicalSize = Size(w * 2, h * 2);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: appTheme(dark ? Brightness.dark : Brightness.light),
      builder: (c, ch) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          disableAnimations: true,
          textScaler: TextScaler.linear(text),
        ),
        child: ch!,
      ),
      home: const MemoryPage(),
    ),
  );
  await t.pumpAndSettle();
}

void _fill() => m.items.addAll([
  MemItem('a', '叫我秀猪', 1766500000000, MemDoc.base, true),
  MemItem('b', '数学月考 84 分，最怕圆锥曲线', 1766500000000, MemDoc.study),
  for (var i = 0; i < 15; i++)
    MemItem('r$i', '第 $i 次聊了学习安排', 1766500000000 + i * 86400000, MemDoc.recent),
]);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    AiAgent.I.chats.clear();
    AiConfig.current = AiConfig();
    m.resetForTest();
    m.load();
  });
  tearDown(m.resetForTest);

  testWidgets('空的时候说清楚会记什么；自己能先写一句', (t) async {
    await _open(t);
    expect(find.text('小本本还是空的'), findsOneWidget);
    await t.tap(find.text('自己先写一句'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '我的密码是 abc');
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(find.textContaining('这类不记'), findsOneWidget);
    expect(m.items, isEmpty);
    await t.enterText(find.byType(TextField), '睡前听雨声');
    await t.tap(find.widgetWithText(MzChip, MemDoc.taste));
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(m.items.single.text, '睡前听雨声');
    expect(m.items.single.sec, MemDoc.taste);
    expect(m.items.single.own, isTrue);
    expect(find.text('睡前听雨声'), findsOneWidget);
  });

  testWidgets('点一句能改；删掉能放回原处', (t) async {
    _fill();
    await _open(t);
    await t.tap(find.textContaining('84 分'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '数学月考 96 分');
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(m.items[1].text, '数学月考 96 分');
    expect(m.items[1].own, isTrue);
    await t.tap(find.text('数学月考 96 分'));
    await t.pumpAndSettle();
    await t.tap(find.text('删掉'));
    await t.pumpAndSettle();
    expect(m.items.any((e) => e.id == 'b'), isFalse);
    await t.tap(find.text('放回去'));
    await t.pumpAndSettle();
    expect(m.items[1].text, '数学月考 96 分');
  });

  testWidgets('最近聊过：新的在上，长了先收着', (t) async {
    _fill();
    await _open(t, h: 2600);
    expect(find.text('第 14 次聊了学习安排'), findsOneWidget);
    expect(find.text('第 0 次聊了学习安排'), findsNothing);
    await t.tap(find.text('展开全部 15 句'));
    await t.pumpAndSettle();
    expect(find.text('第 0 次聊了学习安排'), findsOneWidget);
  });

  testWidgets('整篇改：存之前拦一下密码；存完能退回改之前', (t) async {
    _fill();
    await _open(t);
    await t.tap(find.byTooltip('整篇改'));
    await t.pumpAndSettle();
    final was = t.widget<TextField>(find.byType(TextField)).controller!.text;
    await t.enterText(find.byType(TextField), '$was\n- 手机 13812345678');
    await t.pump();
    await t.tap(find.text('保存'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('这类不记'), findsOneWidget);
    expect(m.items.length, 17);
    await t.enterText(find.byType(TextField), '## 我的猫\n- 叫橘子');
    await t.pump();
    await t.pump(const Duration(seconds: 3));
    await t.tap(find.text('保存'));
    await t.pumpAndSettle();
    expect(m.items.single.sec, '我的猫');
    expect(find.text('叫橘子'), findsOneWidget);

    await t.tap(find.byTooltip('以前的版本'));
    await t.pumpAndSettle();
    expect(find.textContaining('你整篇改之前'), findsOneWidget);
    await t.tap(find.text('退回'));
    await t.pumpAndSettle();
    await t.tap(find.text('退回去'));
    await t.pumpAndSettle();
    expect(m.items.length, 17);
  });

  testWidgets('整篇改到一半按返回：先问一句', (t) async {
    _fill();
    await _open(t);
    await t.tap(find.byTooltip('整篇改'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '改了一点');
    await t.pump();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('不存就走？'), findsOneWidget);
    await t.tap(find.text('算了'));
    await t.pumpAndSettle();
    expect(find.text('改了一点'), findsOneWidget);
    expect(m.items.length, 17);
  });

  testWidgets('开关、上限、带多少都存得住', (t) async {
    _fill();
    await _open(t, h: 2600);
    await t.tap(find.text('10000'));
    await t.tap(find.text('整本带'));
    await t.pumpAndSettle();
    expect(m.limit, 10000);
    expect(m.full, isTrue);
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(m.on, isFalse);
    expect(m.items.length, 17); // 关掉只是不写不带，本子还在
  });

  testWidgets('全部清空要问一句', (t) async {
    _fill();
    await _open(t);
    await t.tap(find.byTooltip('更多'));
    await t.pumpAndSettle();
    await t.tap(find.text('全部清空'));
    await t.pumpAndSettle();
    await t.tap(find.text('算了'));
    await t.pumpAndSettle();
    expect(m.items.length, 17);
    await t.tap(find.byTooltip('更多'));
    await t.pumpAndSettle();
    await t.tap(find.text('全部清空'));
    await t.pumpAndSettle();
    await t.tap(find.text('清空'));
    await t.pumpAndSettle();
    expect(m.items, isEmpty);
  });

  testWidgets('要花钱的先说要多少，不点开始不花', (t) async {
    _fill();
    AiConfig.current = AiConfig(base: 'http://x', key: 'k', model: 'm');
    AiAgent.I.chats.add(
      AiChat('1766500000000000')
        ..msgs.addAll([AiMsg('user', '我想考一本'), AiMsg('assistant', '好')]),
    );
    await _open(t);
    expect(find.text('以前的聊天还没写进来'), findsOneWidget);
    await t.tap(find.text('写进来'));
    await t.pumpAndSettle();
    expect(find.textContaining('token，按你自己的 Key 计费'), findsOneWidget);
    await t.tap(find.text('算了'));
    await t.pumpAndSettle();
    expect(m.busy, isFalse);
    expect(m.cost, (0, 0, 0));
  });

  for (final (n, w, h, s, d) in [
    ('小屏加大字', 320.0, 600.0, 2.0, false),
    ('横屏', 800.0, 360.0, 1.0, true),
    ('电脑大窗口', 1600.0, 900.0, 1.0, false),
  ]) {
    testWidgets('$n：三个页面都不溢出', (t) async {
      _fill();
      m.queue.add(MemTurn.of('float', '我想考一本', '好'));
      await _open(t, w: w, h: h, text: s, dark: d);
      expect(t.takeException(), isNull);
      for (var i = 0; i < 12; i++) {
        await t.drag(
          find.byType(Scrollable).first,
          const Offset(0, -500),
          warnIfMissed: false,
        );
        await t.pump();
        expect(t.takeException(), isNull);
      }
      for (final p in ['整篇改', '以前的版本']) {
        await t.tap(find.byTooltip(p));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      }
    });
  }
}
