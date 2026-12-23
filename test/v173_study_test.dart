// v1.7.3：复习间隔、错题归档、大题、选项打乱、公式、学习数据备份合并。不联网。
import 'dart:convert';

import 'package:bili_helper/ai_study.dart';
import 'package:bili_helper/backup.dart';
import 'package:bili_helper/md_view.dart';
import 'package:bili_helper/pages/import_confirm.dart';
import 'package:bili_helper/pages/study_page.dart';
import 'package:bili_helper/spaced.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/study_merge.dart';
import 'package:bili_helper/tex.dart';
import 'package:bili_helper/tex_view.dart';
import 'package:bili_helper/words.dart';
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

QuizQ _q(String q, {String explain = '因为'}) =>
    QuizQ(q, const ['甲', '乙', '丙', '丁'], 1, explain, null);

int _ms(int day, [int hour = 20]) =>
    DateTime(2026, 12, day, hour).millisecondsSinceEpoch;

String _book(List<WrongQ> l) => WrongBook.encode(l);

List<WrongQ> _read(Object? s) => [
  for (final e in jsonDecode(s! as String) as List) WrongQ.fromJson(e)!,
];

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    WordBook.I.clock = DateTime.now;
  });

  group('复习间隔', () {
    test('一直答对隔得越来越久，最多半年；答错第二天再来', () {
      var day = DateTime(2026, 12, 1, 23, 50);
      var r = Spaced.next(now: day, ok: false);
      expect(r.days, 1);
      final gaps = <int>[];
      for (var i = 0; i < 12; i++) {
        final last = day;
        day = DateTime(day.year, day.month, day.day + r.days, 6);
        r = Spaced.next(
          stab: r.stab,
          diff: r.diff,
          last: last,
          now: day,
          ok: true,
        );
        gaps.add(r.days);
      }
      expect(gaps.first, 2);
      for (var i = 1; i < gaps.length; i++) {
        expect(gaps[i], greaterThanOrEqualTo(gaps[i - 1]), reason: '$gaps');
      }
      expect(gaps.last, lessThanOrEqualTo(Spaced.maxDays));
      final bad = Spaced.next(
        stab: r.stab,
        diff: r.diff,
        last: day,
        now: day.add(const Duration(days: 30)),
        ok: false,
      );
      expect(bad.days, 1);
      expect(bad.stab, lessThan(r.stab));
    });

    test('老单词进度接着用：原来隔 7 天的，答对后隔得更久', () async {
      final wb = WordBook.I..clock = () => DateTime(2026, 12, 20, 8);
      final w = wb.builtin.first;
      await Store.I.setStr(
        'wordProg',
        jsonEncode({
          w.key: {'b': 4, 'd': '2026-12-20'},
        }),
      );
      expect(wb.prog[w.key]!.lastDay, DateTime(2026, 12, 13));
      await wb.grade(w.w, true);
      final p = wb.prog[w.key]!;
      expect(p.box, 5);
      expect(p.last, '2026-12-20');
      expect(
        DateTime.parse(p.due).difference(DateTime(2026, 12, 20)).inDays,
        greaterThan(7),
      );
    });

    test('老错题（没有难度、没有上次时间）也能接着排', () {
      final w = WrongQ(
        'BV1',
        1,
        't',
        _q('a'),
        _ms(1),
        right: 1,
        due: _ms(5, 0),
      );
      w.grade(true, DateTime(2026, 12, 5, 9));
      expect(w.right, 2);
      expect(w.stab, greaterThan(0));
      expect(w.dueDay.isAfter(DateTime(2026, 12, 6)), isTrue);
      expect(w.archived, isFalse);
    });
  });

  group('错题本', () {
    test('收起来、找回来、标错因', () async {
      final now = DateTime(2026, 12, 20, 21);
      await WrongBook.add(_q('a'), title: 't', why: '算错', now: now);
      final k = WrongBook.all().single.key;
      expect(WrongBook.all().single.why, '算错');
      await WrongBook.setWhy(k, '算错');
      expect(WrongBook.all().single.why, '', reason: '再点一次是取消');
      await WrongBook.archive(k, now: now);
      expect(WrongBook.all(), isEmpty);
      expect(WrongBook.due(now: DateTime(2027, 6, 1)), isEmpty);
      await WrongBook.restore(k, now: now);
      expect(WrongBook.archived(), isEmpty);
      expect(WrongBook.all().single.dueDay, DateTime(2026, 12, 21));
    });

    test('大题能存能读；AI 出的题没选项还是不要', () async {
      final now = DateTime(2026, 12, 20);
      const q = QuizQ.open('求证 a=b', '两边相减');
      expect(await WrongBook.add(q, img: '/x.jpg', now: now), isTrue);
      expect(await WrongBook.add(q, now: now), isFalse, reason: '已经有了');
      final w = WrongBook.all().single;
      expect(w.q.isOpen, isTrue);
      expect(w.q.explain, '两边相减');
      expect(w.q.answerText, '');
      expect(w.img, '/x.jpg');
      expect(parseQuiz('[{"q":"x","options":[],"answer":0}]'), isEmpty);
    });
  });

  group('选项打乱', () {
    test('同一次不变，换一次会变，一个不少', () {
      final q = _q('动量守恒的条件');
      expect(quizOrder(q, 7), quizOrder(q, 7));
      expect(quizOrder(q, 7).toSet(), {0, 1, 2, 3});
      final seen = {for (var s = 0; s < 50; s++) quizOrder(q, s).join()};
      expect(seen.length, greaterThan(5));
    });

    test('解析点名了字母、选项有「以上都对」的不打乱', () {
      for (var s = 0; s < 20; s++) {
        expect(quizOrder(_q('a', explain: '所以选 B'), s), [0, 1, 2, 3]);
        expect(quizOrder(_q('a', explain: 'C 项没考虑摩擦'), s), [0, 1, 2, 3]);
        expect(
          quizOrder(const QuizQ('a', ['x', 'y', '以上都对'], 2, '', null), s),
          [0, 1, 2],
        );
      }
    });

    testWidgets('选的和对错按原来的选项算，不按显示的位置', (t) async {
      int? got;
      Widget card(int? picked) => MaterialApp(
        home: Scaffold(
          body: QuizCard(
            no: 1,
            q: _q('a'),
            seed: 3,
            picked: picked,
            onPick: (k) => got = k,
          ),
        ),
      );
      await t.pumpWidget(card(null));
      await t.tap(find.textContaining('乙'));
      expect(got, 1);
      await t.pumpWidget(card(1));
      expect(find.text('对了 ✓'), findsOneWidget);
      await t.pumpWidget(card(0));
      final at = 'ABCD'[quizOrder(_q('a'), 3).indexOf(1)];
      expect(find.text('错了，正确答案是 $at'), findsOneWidget);
      // 新样子把字母放进圆圈里，和选项文字分开了：看「乙」那一行是不是这个字母
      final row = find.byKey(const ValueKey('opt_1_1'));
      expect(find.descendant(of: row, matching: find.text(at)), findsOneWidget);
      expect(
        find.descendant(of: row, matching: find.text('乙')),
        findsOneWidget,
      );
    });

    testWidgets('大题：先看思路，再自己说会不会', (t) async {
      int? got;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: QuizCard(
              no: 1,
              q: const QuizQ.open('求证 a=b', '两边相减'),
              seed: 1,
              picked: null,
              onPick: (k) => got = k,
            ),
          ),
        ),
      );
      expect(find.textContaining('两边相减'), findsNothing);
      await t.tap(find.text('先自己做一遍，做完看思路'));
      await t.pump();
      expect(find.textContaining('两边相减', findRichText: true), findsOneWidget);
      await t.tap(find.text('还不会'));
      expect(got, isNot(-1));
      await t.tap(find.text('我做对了'));
      expect(got, -1);
    });
  });

  group('公式', () {
    test('认得出公式，不把价钱当公式', () {
      expect(hasTex(r'由 $F=ma$ 得'), isTrue);
      expect(hasTex(r'$$\frac{1}{2}mv^2$$'), isTrue);
      expect(hasTex(r'\(x^2\)'), isTrue);
      expect(hasTex(r'买了 $5 的和 $10 的'), isFalse);
      expect(hasTex('没有公式 [03:20]'), isFalse);
      expect(texBody(r'$F=ma$'), 'F=ma');
      expect(texBody(r'$$x$$'), 'x');
      expect(texBody(r'\(x\)'), 'x');
      expect(texBlockOf(joinTexBlocks('\$\$\na+b\n\$\$').trim()), 'a+b');
    });

    test('AI 在 JSON 里少写一个反斜杠也能读对', () {
      String q(String raw) =>
          (jsonDecode(fixTexJson(raw)) as Map)['q'] as String;
      expect(q(r'{"q":"$\frac{1}{2}$"}'), r'$\frac{1}{2}$');
      expect(q(r'{"q":"$\\frac{1}{2}$"}'), r'$\frac{1}{2}$');
      expect(q(r'{"q":"$2\times3$"}'), r'$2\times3$');
      expect(q(r'{"q":"$\alpha\neq0$"}'), r'$\alpha\neq0$');
      expect(q(r'{"q":"第一行\n第二行"}'), '第一行\n第二行');
      expect(q(r'{"q":"他说\"好\""}'), '他说"好"');
    });

    testWidgets('排得出来就显示公式，写错的退回文字，都不报错', (t) async {
      await t.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  TexText(r'由 $F=ma$ 得加速度'),
                  MdView(
                    '- **动能** \$E_k=\\frac{1}{2}mv^2\$ [01:05]\n\n'
                    '\$\$\n\\sqrt{x^2+y^2}\n\$\$',
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byType(Math), findsNWidgets(3));
      expect(t.takeException(), isNull);

      await t.pumpWidget(
        const MaterialApp(home: Scaffold(body: TexText(r'坏的 $\frac{1$ 公式'))),
      );
      expect(find.byType(Math), findsNothing);
      expect(find.textContaining(r'\frac{1', findRichText: true), findsWidgets);
      expect(t.takeException(), isNull);
    });

    testWidgets('小屏加大字号，长公式不溢出', (t) async {
      t.view.physicalSize = const Size(320 * 3, 640 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      const long =
          r'x=\frac{-b\pm\sqrt{b^2-4ac}}{2a}+\frac{-b\pm\sqrt{b^2-4ac}}{2a}+\sum_{i=1}^{n}a_i';
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 640),
              textScaler: TextScaler.linear(1.6),
            ),
            child: Scaffold(
              body: SingleChildScrollView(
                child: Column(
                  children: [
                    const TexText('行内 \$$long\$ 结束'),
                    const MdView('\$\$$long\$\$'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(Math), findsNWidgets(2));
      expect(t.takeException(), isNull);
    });
  });

  group('学习数据进备份', () {
    test('同一道题听最近做的，独有的都留着，对方的照片路径不要', () {
      final mine = _book([
        WrongQ(
          'BV1',
          1,
          't',
          _q('两边都有'),
          _ms(1), //
          wrong: 3,
          right: 0,
          due: _ms(11),
          last: _ms(10),
          img: '/mine.jpg',
        ),
        WrongQ('BV1', 1, 't', _q('只有这台有'), _ms(2)),
      ]);
      final theirs = _book([
        WrongQ(
          'BV1',
          1,
          't',
          _q('两边都有'),
          _ms(1), //
          wrong: 1,
          right: 2,
          due: _ms(20),
          last: _ms(15),
          why: '算错',
        ),
        WrongQ('BV2', 1, 't', _q('只有备份有'), _ms(3), img: '/theirs.jpg'),
      ]);
      final l = _read(mergeStudy('studyWrong', mine, theirs));
      expect(l.map((w) => w.q.q).toSet(), {'两边都有', '只有这台有', '只有备份有'});
      final both = l.firstWhere((w) => w.q.q == '两边都有');
      expect(both.right, 2);
      expect(both.wrong, 3);
      expect(both.why, '算错');
      expect(both.img, '/mine.jpg');
      expect(l.firstWhere((w) => w.q.q == '只有备份有').img, '');
    });

    test('单词进度听最近的；打卡并在一起；坏数据不动这台的', () {
      final p =
          jsonDecode(
                mergeStudy(
                      'wordProg',
                      jsonEncode({
                        'a': {'b': 3, 'd': '2026-12-20', 'l': '2026-12-16'},
                        'b': {'b': 1, 'd': '2026-12-20', 'l': '2026-12-19'},
                      }),
                      jsonEncode({
                        'a': {
                          'b': 1,
                          'd': '2026-12-02',
                          'l': '2026-12-01',
                          'n': 4,
                        },
                        'c': {'b': 2, 'd': '2026-12-20', 'l': '2026-12-18'},
                      }),
                    )!
                    as String,
              )
              as Map;
      expect(p.keys.toSet(), {'a', 'b', 'c'});
      expect(p['a']['b'], 3);
      expect(p['a']['n'], 4);
      final t =
          jsonDecode(
                mergeStudy(
                      'gkTicks',
                      '{"2026-12-20":["phy"]}',
                      '{"2026-12-20":["eng"],"2026-12-19":["phy"]}',
                    )!
                    as String,
              )
              as Map;
      expect((t['2026-12-20'] as List).toSet(), {'phy', 'eng'});
      expect(t['2026-12-19'], ['phy']);
      const mine = '{"2026-12-20":30}';
      expect(mergeStudy('focusDays', mine, '不是 JSON'), mine);
      expect(mergeStudy('focusDays', mine, mine), mine);
      expect(mergeStudy('planWeak', ['物理'], ['物理', '英语']), ['物理', '英语']);
    });

    test('导出 → 新手机导入，学习数据都在；再导一次没有变化', () async {
      await WrongBook.add(
        const QuizQ.open('大题', '思路'),
        why: '不会',
        now: DateTime(2026, 12, 20),
      );
      await Store.I.setStr('gkTicks', '{"2026-12-20":["phy"]}');
      final text = utf8.decode(Backup.exportBytes());
      SharedPreferences.setMockInitialValues({});
      await Store.I.init();
      await WrongBook.add(_q('新手机上的'), now: DateTime(2026, 12, 21));
      await Backup.importText(text);
      expect(WrongBook.all().map((w) => w.q.q).toSet(), {'大题', '新手机上的'});
      expect(WrongBook.all().firstWhere((w) => w.q.q == '大题').why, '不会');
      expect(Store.I.str('gkTicks'), contains('phy'));
      final again = backupDiff(parseBackup(text), Store.I.rawAll());
      expect(again.where((d) => d.study), isEmpty);
    });

    testWidgets('导入前说清楚学习数据是合并', (t) async {
      final text = jsonEncode(
        buildBackup({'gkTicks': '{"2026-12-20":["phy"]}'}),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () => confirmAndImport(c, text),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('importStudy')), findsOneWidget);
      expect(find.textContaining('会改 0 项'), findsNothing);
    });
  });

  testWidgets('错题本页：收起来 → 已学会 → 找回来', (t) async {
    t.view.physicalSize = const Size(360 * 3, 780 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await WrongBook.add(_q('会了的题'), title: '拍题');
    await t.pumpWidget(const MaterialApp(home: WrongBookPage()));
    await t.tap(find.text('学会了，收起来'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('错题本（0）'), findsOneWidget);
    await t.tap(find.text('已学会'));
    await t.pump();
    expect(find.text('已学会（1）'), findsOneWidget);
    expect(find.textContaining('会了的题'), findsOneWidget);
    await t.tap(find.text('找回来再练'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(WrongBook.all(), hasLength(1));
    expect(WrongBook.archived(), isEmpty);
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 5));
  });
}
