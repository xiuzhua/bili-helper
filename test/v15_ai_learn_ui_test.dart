// v1.5：AI 学习的新页面在小屏手机上画一遍，不能溢出、不能报错。不联网。
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/ai_cache.dart';
import 'package:bili_helper/ai_learn.dart';
import 'package:bili_helper/ai_study.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/pages/ai_learn_pages.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/study_focus.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget child, {Brightness b = Brightness.light}) =>
    MaterialApp(theme: appTheme(b), home: child);

Future<void> _phone(WidgetTester t) async {
  t.view.physicalSize = const Size(360 * 3, 780 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

VideoItem _v(int i, String title) => VideoItem(
  aid: i,
  bvid: 'BV$i',
  title: title,
  upMid: 0,
  upName: 'UP',
  pubTs: 0,
);

void main() {
  late Directory tmp;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    tmp = await Directory.systemTemp.createTemp('ailearnui');
    AiCache.dirOverride = tmp;
  });
  tearDown(() async {
    AiCache.dirOverride = null;
    await tmp.delete(recursive: true);
  });

  for (final b in Brightness.values) {
    testWidgets('入口卡片和几个页面（${b.name}）', (t) async {
      await _phone(t);
      await t.pumpWidget(
        _app(
          const Scaffold(body: SingleChildScrollView(child: AiLearnCard())),
          b: b,
        ),
      );
      expect(find.text('拍题找视频'), findsOneWidget);
      expect(find.text('收藏夹整理'), findsOneWidget);
      for (final page in <Widget>[
        const SnapPage(),
        const TutorPage(),
        const ReviewAudioPage(),
        const DiagnosisPage(),
        const CourseVidsPage(),
      ]) {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(_app(page, b: b));
        await t.pump(const Duration(milliseconds: 100));
        expect(t.takeException(), isNull, reason: '${page.runtimeType}');
      }
    });
  }

  testWidgets('错题诊断：标过考点的按考点列出来', (t) async {
    await _phone(t);
    final q1 = WrongQ(
      'BV1',
      1,
      '视频',
      const QuizQ('动量题', ['a', 'b'], 0, '', null),
      0,
      wrong: 3,
    );
    final q2 = WrongQ(
      'BV1',
      1,
      '视频',
      const QuizQ('数列题', ['a', 'b'], 0, '', null),
      0,
    );
    await Store.I.setStr('studyWrong', jsonEncode([q1.toJson(), q2.toJson()]));
    await Store.I.setStr(
      'wrongTopics',
      jsonEncode({
        q1.key: {'s': '物理', 't': '动量守恒'},
        q2.key: {'s': '数学', 't': '等差数列'},
      }),
    );
    await t.pumpWidget(_app(const DiagnosisPage()));
    await t.pump();
    expect(find.text('一共 2 道错题'), findsOneWidget);
    expect(find.text('物理 · 动量守恒'), findsOneWidget);
    expect(find.text('找讲解视频'), findsNWidgets(2));
    expect(t.takeException(), isNull);
  });

  testWidgets('整理出的网课按科目列出', (t) async {
    await _phone(t);
    await StudyFocus.I.addCourseVids({
      '物理': [_v(1, '动量守恒精讲')],
      '数学': [_v(2, '数列')],
    });
    await t.pumpWidget(_app(const CourseVidsPage()));
    await t.pump();
    expect(find.text('物理（1）'), findsOneWidget);
    expect(find.text('动量守恒精讲'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('读板书：读过的显示出来', (t) async {
    await _phone(t);
    final src = StudySrc(_v(1, '动力学'), 1, const [
      (from: 0, to: 2, text: 'hi'),
    ], duration: 600);
    await t.runAsync(
      () => AiCache.put(
        'board',
        src.id,
        jsonEncode([const BoardShot(20, '', 'F = m a').toJson()]),
      ),
    );
    await t.runAsync(() async {
      await t.pumpWidget(_app(Scaffold(body: BoardView(src))));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    expect(find.text('F = m a'), findsOneWidget);
    expect(find.text('重新读'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('字幕面板：英文的词能点，点了弹出查词', (t) async {
    await _phone(t);
    const lines = <SubLine>[
      (from: 0, to: 2, text: 'Welcome back everyone'),
      (from: 2, to: 5, text: 'Your ability matters most'),
      (from: 5, to: 8, text: 'See you next time'),
    ];
    await t.pumpWidget(
      _app(
        Scaffold(
          body: SubtitlePanel(lines: lines, pos: 3, seek: (_) {}),
        ),
      ),
    );
    expect(find.textContaining('点英文单词'), findsOneWidget);
    await t.tap(find.text('ability'));
    await t.pumpAndSettle();
    expect(find.text('n. 能力；才能'), findsOneWidget);
    expect(find.text('加进单词卡'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('边看边问的面板能打开', (t) async {
    await _phone(t);
    await t.pumpWidget(
      _app(
        Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showLiveAsk(
                  c,
                  title: 'T',
                  at: 75,
                  frames: () async => const <String>[],
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('边看边问 · 停在 01:15'), findsOneWidget);
    expect(find.text('带上当前画面'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
