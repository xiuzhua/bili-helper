// v1.5：新页面在小屏手机上画一遍，不能溢出、不能报错。不联网。
import 'package:bili_helper/api.dart';
import 'package:bili_helper/lesson.dart';
import 'package:bili_helper/pages/bedtime_page.dart';
import 'package:bili_helper/pages/discover_tab.dart';
import 'package:bili_helper/pages/focus_page.dart';
import 'package:bili_helper/pages/gaokao_page.dart';
import 'package:bili_helper/pages/lesson_page.dart';
import 'package:bili_helper/pages/notebook_page.dart';
import 'package:bili_helper/pages/words_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/words.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget child, {Brightness b = Brightness.light}) =>
    MaterialApp(theme: appTheme(b), home: child);

Future<void> _phone(WidgetTester t, {double w = 360, double h = 780}) async {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    WordBook.I.clock = DateTime.now;
  });

  for (final b in Brightness.values) {
    testWidgets('专注主页（${b.name}）', (t) async {
      await _phone(t);
      await Store.I.setFlag('focusOn', true);
      await Store.I.setInteger(
        'focusStart',
        DateTime.now()
            .subtract(const Duration(minutes: 12))
            .millisecondsSinceEpoch,
      );
      await Store.I.setInteger('focusPlan', 45);
      await Store.I.setStr(
        'focusFolders',
        '[{"id":1,"title":"一个名字很长很长很长很长很长的高中物理网课收藏夹"},{"id":2,"title":"英语","season":true}]',
      );
      await t.pumpWidget(
        _app(
          Scaffold(body: FocusHome(myMid: 1, onSearch: () {})),
          b: b,
        ),
      );
      await t.pump();
      expect(find.text('专注中'), findsOneWidget);
      expect(find.textContaining('距离高考'), findsOneWidget);
      await t.drag(find.byType(ListView), const Offset(0, -600));
      await t.pump();
      expect(find.text('网课笔记'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('开始专注的面板', (t) async {
    await _phone(t);
    await t.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => showFocusStart(c),
              child: const Text('开'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('开'));
    await t.pumpAndSettle();
    expect(find.text('开始专注'), findsOneWidget);
    await t.tap(find.text('25 分钟'));
    await t.pump();
    expect(find.text('开始专注 25 分钟'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('高考打卡页：打勾、格子', (t) async {
    await _phone(t);
    await t.pumpWidget(_app(const GaokaoPage()));
    await t.pump();
    expect(find.text('物理 40 分钟'), findsOneWidget);
    await t.tap(find.text('物理 40 分钟'));
    await t.pumpAndSettle();
    expect(find.text('今天 1 / 5'), findsOneWidget);
    await t.drag(find.byType(ListView).first, const Offset(0, -500));
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('单词卡页 + 翻卡 + 四选一 + 错词本', (t) async {
    await _phone(t);
    await t.pumpWidget(_app(const WordsPage()));
    await t.pump();
    expect(find.textContaining('今天的新词：0 / 20'), findsOneWidget);
    // 翻卡
    await t.tap(find.textContaining('翻卡背新词'));
    await t.pumpAndSettle();
    await t.tap(find.text('看意思'));
    await t.pump();
    await t.tap(find.text('没记住'));
    await t.pumpAndSettle();
    expect(find.textContaining('今天的新词 · 2 / 21'), findsOneWidget);
    expect(t.takeException(), isNull);
    // 四选一
    final cards = WordBook.I.todayNew().take(3).toList();
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(
      _app(WordSessionPage(cards: cards, quiz: true, title: '自测')),
    );
    await t.pump();
    final opt = find.byType(OutlinedButton).first;
    await t.tap(opt);
    await t.pumpAndSettle();
    expect(find.text('下一个'), findsOneWidget);
    expect(t.takeException(), isNull);
    // 错词本
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app(const WrongWordsPage()));
    await t.pump();
    expect(find.textContaining('错词本 · '), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('网课笔记列表：空的 / 有记录', (t) async {
    await _phone(t);
    await t.pumpWidget(_app(const LessonsPage()));
    await t.pump();
    expect(find.textContaining('还没有网课笔记'), findsOneWidget);
    await Lessons.log(
      VideoItem(
        aid: 1,
        bvid: 'BV1',
        title: '一个标题很长很长很长很长很长很长很长很长很长很长很长很长的高中物理网课：动量守恒定律',
        upMid: 2,
        upName: '物理老师',
        pubTs: 0,
      ),
      11,
    );
    await Lessons.score('BV1', 11, 4, 6);
    await t.pumpWidget(_app(const LessonsPage(key: ValueKey(2))));
    await t.pump();
    expect(find.textContaining('小测 4/6'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('学习页最上面那张卡', (t) async {
    await _phone(t, w: 320);
    await t.pumpWidget(
      _app(Scaffold(body: ListView(children: const [StudyHubCard()]))),
    );
    await t.pump();
    expect(find.text('专注模式'), findsOneWidget);
    expect(find.text('单词卡'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('睡前模式面板 + 提醒设置', (t) async {
    await _phone(t);
    await t.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (c) => TextButton(
              onPressed: () => showBedtimeSheet(c, const []),
              child: const Text('开'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('开'));
    await t.pumpAndSettle();
    expect(find.text('睡前模式'), findsOneWidget);
    await t.tap(find.text('45 分钟'));
    await t.pump();
    expect(find.text('开始，45 分钟后停'), findsOneWidget);
    await t.tap(find.text('每晚提醒放下手机'));
    await t.pumpAndSettle();
    expect(find.text('几点提醒'), findsOneWidget);
    expect(find.text('23:00'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('专注时「发现」页只留搜索', (t) async {
    await _phone(t);
    await Store.I.setFlag('focusOn', true);
    await t.pumpWidget(
      _app(Scaffold(body: DiscoverTab(myMid: 1, onGoTasks: () {}))),
    );
    await t.pump();
    expect(find.text('推荐'), findsNothing);
    expect(find.text('热门'), findsNothing);
    expect(find.text('专注中：推荐、热门先藏起来了'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
