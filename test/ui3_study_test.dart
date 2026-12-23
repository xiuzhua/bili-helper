// 新前端（3 号台）：学习首页、翻卡、错题一道一道来、Markdown 代码块和表格、AI 步骤、宽屏设置
import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_study.dart';
import 'package:bili_helper/md_view.dart';
import 'package:bili_helper/pages/chat_parts.dart';
import 'package:bili_helper/pages/notebook_page.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/pages/study_home.dart';
import 'package:bili_helper/pages/study_kit.dart';
import 'package:bili_helper/pages/words_page.dart';
import 'package:bili_helper/pages/wrong_review_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/words.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget child, {bool still = false, double text = 1}) => MaterialApp(
  theme: appTheme(Brightness.light),
  builder: (c, w) => MediaQuery(
    data: MediaQuery.of(
      c,
    ).copyWith(disableAnimations: still, textScaler: TextScaler.linear(text)),
    child: w!,
  ),
  home: child,
);

void _size(WidgetTester t, double w, double h) {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

const _q = QuizQ('楞次定律说的是', ['阻碍变化', '阻止变化', '方向相反', '方向相同'], 0, '增反减同', null);

Future<void> _oldWrong(QuizQ q, {String bvid = 'BV1'}) => WrongBook.answered(
  bvid,
  1,
  '电磁感应',
  q,
  false,
  now: DateTime.now().subtract(const Duration(days: 2)),
);

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    WordBook.I.clock = DateTime.now;
  });

  group('今天的清单', () {
    test('只有新词时只列新词；背完就算做完', () async {
      var l = todayTasks();
      expect(l.map((t) => t.id), ['words']);
      expect(l.single.finished, isFalse);
      for (final c in WordBook.I.todayNew()) {
        await WordBook.I.grade(c.w, true);
      }
      l = todayTasks();
      expect(l.single.finished, isTrue);
      expect(l.single.ratio, 1);
    });

    test('到期的错题排最前；做掉一道进度就动，今天新错的不算', () async {
      await _oldWrong(_q);
      await _oldWrong(const QuizQ('b', ['1', '2'], 0, '', null), bvid: 'BV2');
      await WrongBook.answered(
        'BV3',
        1,
        '今天刚错的',
        const QuizQ('c', ['1', '2'], 0, '', null),
        false,
      );
      var t = todayTasks().first;
      expect((t.id, t.done, t.total), ('wrong', 0, 2));
      await WrongBook.answered('BV1', 1, '电磁感应', _q, true);
      t = todayTasks().first;
      expect((t.id, t.done, t.total), ('wrong', 1, 2));
    });
  });

  testWidgets('学习首页：大按钮一点就进复习，回来进度跟着变', (t) async {
    _size(t, 392, 850);
    await _oldWrong(_q);
    await t.pumpWidget(_app(const NotebooksPage()));
    await t.pumpAndSettle();
    expect(find.text('今天有 2 件小事'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('studyNext')));
    await t.pumpAndSettle();
    expect(find.byType(WrongReviewPage), findsOneWidget);
    await t.tap(find.text('阻碍变化'));
    await t.pumpAndSettle();
    expect(find.text('对了 ✓'), findsOneWidget);
    await t.tap(find.text('看结果'));
    await t.pumpAndSettle();
    expect(find.text('这一轮做完了'), findsOneWidget);
    await t.tap(find.text('好'));
    await t.pumpAndSettle();
    expect(find.text('今天有 1 件小事'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('错题：跳过不记分；做错能标错因', (t) async {
    _size(t, 392, 850);
    await _oldWrong(_q);
    final before = WrongBook.all().single;
    await t.pumpWidget(_app(const WrongReviewPage()));
    await t.pumpAndSettle();
    await t.tap(find.text('先跳过'));
    await t.pumpAndSettle();
    expect(find.text('先看到这'), findsOneWidget);
    expect(WrongBook.all().single.last, before.last);
    expect(WrongBook.due().length, 1);

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app(const WrongReviewPage()));
    await t.pumpAndSettle();
    await t.tap(find.text('方向相反'));
    await t.pumpAndSettle();
    expect(find.textContaining('错了，正确答案是'), findsOneWidget);
    await t.ensureVisible(find.text('看错题'));
    await t.tap(find.text('看错题'));
    await t.pumpAndSettle();
    expect(WrongBook.all().single.why, '看错题');
    expect(WrongBook.all().single.wrong, 2);
  });

  testWidgets('翻卡：看意思前不能甩；往右甩 = 记住了，往左 = 没记住', (t) async {
    _size(t, 392, 850);
    final cards = WordBook.I.todayNew().take(2).toList();
    await t.pumpWidget(
      _app(WordSessionPage(cards: cards, quiz: false, title: '新词')),
    );
    await t.pumpAndSettle();
    final card = find.byKey(const ValueKey('wordCard'));
    await t.drag(card, const Offset(220, 0));
    await t.pumpAndSettle();
    expect(find.text('新词 · 1 / 2'), findsOneWidget, reason: '还没看意思');
    expect(WordBook.I.gradedToday, isEmpty);

    // 点单词上方的空白（正中间是读音按钮）
    await t.tapAt(t.getTopLeft(card) + const Offset(60, 60));
    await t.pumpAndSettle();
    expect(find.text('记住了'), findsOneWidget);
    await t.drag(card, const Offset(40, 0));
    await t.pumpAndSettle();
    expect(find.text('新词 · 1 / 2'), findsOneWidget, reason: '甩得不够远会弹回来');
    await t.drag(card, const Offset(200, 0));
    await t.pumpAndSettle();
    expect(find.text('新词 · 2 / 2'), findsOneWidget);
    expect(WordBook.I.wrongList(), isEmpty);

    await t.tap(find.text('看意思'));
    await t.pumpAndSettle();
    await t.drag(card, const Offset(-200, 0));
    await t.pumpAndSettle();
    expect(find.text('新词 · 3 / 3'), findsOneWidget, reason: '忘了的末尾再来一次');
    expect(WordBook.I.wrongList().length, 1);
  });

  testWidgets('翻卡：连点两下只记一次，做完能只练忘了的', (t) async {
    _size(t, 392, 850);
    final cards = WordBook.I.todayNew().take(1).toList();
    await t.pumpWidget(
      _app(WordSessionPage(cards: cards, quiz: false, title: '新词')),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('看意思'));
    await t.pumpAndSettle();
    await t.tap(find.text('没记住'));
    await t.tap(find.text('没记住'), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(find.text('新词 · 2 / 2'), findsOneWidget);
    expect(WordBook.I.wrongList().single.$2.misses, 1);
    await t.tap(find.text('看意思'));
    await t.pumpAndSettle();
    await t.tap(find.text('记住了'));
    await t.pumpAndSettle();
    expect(find.text('这一轮过完了'), findsOneWidget);
    expect(find.byType(PaperBurst), findsOneWidget);
    await t.tap(find.text('忘了的再过一遍'));
    await t.pumpAndSettle();
    expect(find.text('新词 · 1 / 1'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final (w, h, k) in [
    (320.0, 560.0, 1.6),
    (740.0, 340.0, 1.0),
    (740.0, 340.0, 1.5),
    (1000.0, 720.0, 1.0),
  ]) {
    testWidgets('小屏、横屏、平板、大字号都放得下：$w×$h 字号 $k', (t) async {
      _size(t, w, h);
      await _oldWrong(_q);
      final cards = WordBook.I.todayNew().take(2).toList();
      for (final p in <Widget>[
        const NotebooksPage(),
        const WordsPage(),
        const WrongReviewPage(),
        WordSessionPage(cards: cards, quiz: false, title: '新词'),
        WordSessionPage(cards: cards, quiz: true, title: '自测'),
        const SettingsPage(),
      ]) {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(_app(p, text: k));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '${p.runtimeType}');
      }
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(
        _app(
          WordSessionPage(cards: cards, quiz: false, title: '新词'),
          text: k,
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('看意思'));
      await t.tap(find.text('看意思'));
      await t.pumpAndSettle();
      expect(find.text('没记住'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('关了动画：直接翻面，做完不撒纸片', (t) async {
    _size(t, 392, 850);
    final cards = WordBook.I.todayNew().take(1).toList();
    await t.pumpWidget(
      _app(
        WordSessionPage(cards: cards, quiz: false, title: '新词'),
        still: true,
      ),
    );
    await t.pump();
    await t.tap(find.text('看意思'));
    await t.pump();
    expect(find.text('记住了'), findsOneWidget);
    await t.tap(find.text('记住了'));
    await t.pump();
    await t.pump();
    expect(find.text('全都记得'), findsOneWidget);
    expect(t.hasRunningAnimations, isFalse);
  });

  group('Markdown', () {
    Future<void> show(WidgetTester t, String s) => t.pumpWidget(
      _app(Scaffold(body: SingleChildScrollView(child: MdView(s)))),
    );

    testWidgets('代码块原样显示，里面的 # 和 \$ 不当标题和公式；没写完的也行', (t) async {
      await show(t, '前面\n```python\n# 注释\ncost = "\$5"\n```\n后面');
      expect(find.byType(CodeBlock), findsOneWidget);
      expect(find.text('# 注释\ncost = "\$5"'), findsOneWidget);
      expect(find.text('python'), findsOneWidget);
      expect(find.textContaining('后面', findRichText: true), findsOneWidget);
      await show(t, '```\nprint(1)');
      expect(find.text('print(1)'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('表格、引用、分割线', (t) async {
      await show(
        t,
        '| 模型 | 动量 |\n| --- | :-: |\n| 弹性 | 守恒 |\n\n> 易错点\n\n---\n| 不是表格',
      );
      expect(find.byType(Table), findsOneWidget);
      expect(find.textContaining('守恒', findRichText: true), findsOneWidget);
      expect(find.textContaining('---', findRichText: true), findsNothing);
      expect(find.byType(Divider), findsOneWidget);
      expect(find.textContaining('| 不是表格', findRichText: true), findsOneWidget);
    });

    testWidgets('文字变了会重新排，时间点按最新的回调走', (t) async {
      var a = 0, b = 0;
      Widget v(String s, void Function(int) f) =>
          _app(Scaffold(body: MdView(s, onTime: f)));
      await t.pumpWidget(v('看 [00:05]', (s) => a = s));
      await t.pumpWidget(v('看 [00:05]', (s) => b = s));
      await t.tap(find.text('▶ 00:05'));
      expect((a, b), (0, 5));
      await t.pumpWidget(v('换了 [00:09]', (s) => b = s));
      await t.tap(find.text('▶ 00:09'));
      expect(b, 9);
    });
  });

  testWidgets('AI 步骤：少的全列出来，多的先收起；出错的看得出', (t) async {
    _size(t, 392, 850);
    ChatStep step(int i, String r) =>
        ChatStep.call(AiCall('c$i', 'find_up', {'name': 'UP$i'}), r);
    Future<void> show(List<ChatStep> l) => t.pumpWidget(
      _app(Scaffold(body: SingleChildScrollView(child: ChatSteps(l)))),
    );
    await show([step(1, 'mid=1'), step(2, '出错：找不到')]);
    await t.pumpAndSettle();
    expect(find.text('找 UP：UP1'), findsOneWidget);
    expect(find.byIcon(Icons.do_not_disturb_on_outlined), findsOneWidget);
    await t.tap(find.text('找 UP：UP2'));
    await t.pumpAndSettle();
    expect(find.text('出错：找不到'), findsOneWidget);

    await t.pumpWidget(const SizedBox());
    await show([for (var i = 0; i < 6; i++) step(i, 'ok')]);
    await t.pumpAndSettle();
    expect(find.text('做了 6 步'), findsOneWidget);
    expect(find.text('找 UP：UP3'), findsNothing);
    await t.tap(find.text('做了 6 步'));
    await t.pumpAndSettle();
    expect(find.text('找 UP：UP3'), findsOneWidget);
  });

  testWidgets('宽屏设置：点左边，右边直接换；搜索时回到一栏', (t) async {
    _size(t, 1100, 760);
    await t.pumpWidget(_app(const SettingsPage()));
    await t.pumpAndSettle();
    expect(find.text('猫粮模式'), findsWidgets);
    await t.tap(find.byKey(const ValueKey('cat_download')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('settingsSearch')), findsOneWidget);
    expect(find.text('清晰度'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('settingsSearch')), '投币');
    await t.pumpAndSettle();
    expect(find.text('清晰度'), findsNothing);
    expect(find.text('自动投币'), findsOneWidget);
  });
}
