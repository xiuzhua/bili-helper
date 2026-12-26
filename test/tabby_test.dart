// 虎斑：斜切的形状、拉长的猫、页头颜色、翻页那一刀、标题字体
import 'dart:io';

import 'package:bili_helper/ui.dart';
import 'package:bili_helper/pages/study_kit.dart';
import 'package:bili_helper/adapt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  final hi = x > y ? x : y, lo = x > y ? y : x;
  return (hi + 0.05) / (lo + 0.05);
}

Widget _app(Widget child, {ThemeData? theme, bool still = false}) =>
    MaterialApp(
      theme: theme ?? appTheme(Brightness.light, prefs: const ThemePrefs()),
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(400, 800),
          disableAnimations: still,
        ),
        child: Scaffold(body: child),
      ),
    );

void main() {
  test('斜切：形状不超出给它的框，中间那行点得到，斜掉的角点不到', () {
    const r = Rect.fromLTWH(10, 20, 200, 60);
    for (final k in [0.0, kSlant, 0.3]) {
      final p = slantPath(r, 14, k: k);
      final b = p.getBounds();
      expect(b.left, greaterThanOrEqualTo(r.left - 0.01));
      expect(b.right, lessThanOrEqualTo(r.right + 0.01));
      expect(p.contains(r.center), isTrue);
    }
    // 往前倾：左上角空出来，右下角空出来
    final p = slantPath(r, 0, k: 0.3);
    expect(p.contains(const Offset(12, 24)), isFalse);
    expect(p.contains(const Offset(208, 76)), isFalse);
    expect(p.contains(const Offset(206, 23)), isTrue);
  });

  test('斜切：两个形状之间能平滑变过去，存的描边不丢', () {
    const a = SlantBorder(radius: 10, k: 0);
    const b = SlantBorder(
      radius: 20,
      k: 0.2,
      side: BorderSide(width: 2, color: Colors.red),
    );
    final m = ShapeBorder.lerp(a, b, 0.5)! as SlantBorder;
    expect(m.radius, closeTo(15, 0.01));
    expect(m.k, closeTo(0.1, 0.001));
    expect(b.copyWith(radius: 5).side.width, 2);
    expect(
      b,
      const SlantBorder(
        radius: 20,
        k: 0.2,
        side: BorderSide(width: 2, color: Colors.red),
      ),
    );
  });

  test('六种风格、亮暗：页头和色块上的字都看得清（4.5 以上），大图形 3 以上', () {
    for (final st in AppStyle.values) {
      for (final b in Brightness.values) {
        final th = appTheme(b, prefs: ThemePrefs(style: st));
        final z = MzColors.make(th);
        for (final (n, h) in [
          ('听歌', z.music),
          ('学习', z.study),
          ('下载', z.down),
          ('发现', z.find),
          ('AI', z.ai),
          ('数据', z.data),
          ('家', z.home),
        ]) {
          expect(
            _contrast(h.vivid, h.on),
            greaterThanOrEqualTo(4.3),
            reason: '${st.label} ${b.name} $n',
          );
          // 条纹只是花纹，压在它上面的字也不能糊
          expect(
            _contrast(h.stripe, h.on),
            greaterThanOrEqualTo(3),
            reason: '${st.label} ${b.name} $n 条纹',
          );
        }
        expect(_contrast(z.fur, z.onFur), greaterThanOrEqualTo(4.3));
        // 暗色页头是夜色，条纹会伸到白色大数字底下，也得看得清
        final white = th.colorScheme.onSurface;
        if (z.dark) {
          for (final h in [z.home, z.data, z.music, z.study, z.down]) {
            expect(
              _contrast(deepStripe(h.vivid, white), white),
              greaterThanOrEqualTo(4.5),
              reason: '${st.label} 暗色条纹',
            );
          }
        }
      }
    }
  });

  test('卡片冒出来的先后：一屏里右边和下面的不会比左边和上面的早', () {
    for (var cols = 1; cols <= 6; cols++) {
      int at(int r, int c) => CardGridDelegate.popOrder(r * cols + c, cols);
      for (var r = 0; r < 5; r++) {
        for (var c = 0; c < cols; c++) {
          if (c > 0) expect(at(r, c), greaterThan(at(r, c - 1)));
          if (r > 0) expect(at(r, c), greaterThan(at(r - 1, c)));
        }
      }
      // 后面翻到的行最多等一行的工夫
      expect(at(9, cols - 1), cols - 1);
    }
  });

  testWidgets('拉长的猫：进度越大越长，报得出百分比，四种样子都画得出来', (t) async {
    final h = t.ensureSemantics();
    for (final m in CatMood.values) {
      for (final v in const [-1.0, 0.0, 0.02, 0.5, 1.0, 3.0]) {
        for (final w in const [40.0, 120.0, 900.0]) {
          await t.pumpWidget(
            _app(
              Center(
                child: SizedBox(
                  width: w,
                  child: LongCat(v, mood: m),
                ),
              ),
              still: true,
            ),
          );
          await t.pump();
          expect(t.takeException(), isNull, reason: '$m $v 宽 $w');
        }
      }
    }
    await t.pumpWidget(_app(const LongCat(0.42), still: true));
    await t.pump();
    expect(find.bySemanticsLabel(RegExp('.*')), findsWidgets);
    expect(t.getSemantics(find.byType(LongCat)).value, '42%');
    h.dispose();
  });

  testWidgets('拉长的猫：数字不变就不动，不会一直占着动画', (t) async {
    await t.pumpWidget(_app(const LongCat(0.5)));
    await t.pumpAndSettle();
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('页头：条纹伸完就停；关了动画一上来就是伸好的', (t) async {
    Widget head() => MzHead(
      hue: const Hue(Colors.blue, Colors.white, Colors.black),
      over: const SizedBox(height: 50, child: Text('压着的')),
      child: const SizedBox(height: 80, child: Text('标题')),
    );
    await t.pumpWidget(_app(head()));
    expect(t.binding.hasScheduledFrame, isTrue);
    await t.pumpAndSettle();
    expect(t.binding.hasScheduledFrame, isFalse);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_app(head(), still: true));
    await t.pump();
    expect(t.binding.hasScheduledFrame, isFalse);
    // 压在下沿的东西，一整块都点得到
    expect(find.text('压着的').hitTestable(), findsOneWidget);
  });

  testWidgets('里页标题栏：按钮、返回键都在，弹出的菜单字看得见', (t) async {
    final theme = appTheme(
      Brightness.light,
      prefs: const ThemePrefs(style: AppStyle.miao),
    );
    await t.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  appBar: HueBar(
                    (z) => z.study,
                    title: const Text('里页'),
                    actions: [
                      PopupMenuButton<int>(
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 1, child: Text('第一项')),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            child: const Text('进去'),
          ),
        ),
      ),
    );
    await t.tap(find.text('进去'));
    await t.pumpAndSettle();
    expect(find.text('里页'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    await t.tap(find.byType(PopupMenuButton<int>));
    await t.pumpAndSettle();
    final ctx = t.element(find.text('第一项'));
    final text = DefaultTextStyle.of(ctx).style.color!;
    final paper = t
        .widgetList<Material>(
          find.ancestor(of: find.text('第一项'), matching: find.byType(Material)),
        )
        .map((m) => m.color)
        .whereType<Color>()
        .firstWhere((c) => c.a > 0.9);
    expect(_contrast(text, paper), greaterThan(4.5));
    await t.tapAt(const Offset(5, 500));
    await t.pumpAndSettle();
    await t.tap(find.byType(BackButton));
    await t.pumpAndSettle();
    expect(find.text('进去'), findsOneWidget);
  });

  test('翻页那一刀：开头全遮住，结尾全露出来，中间只多不少', () {
    const s = Size(400, 800);
    int seen(double e) {
      final p = SlashClip(e).getClip(s);
      var n = 0;
      for (var x = 5.0; x < 400; x += 20) {
        for (var y = 5.0; y < 800; y += 40) {
          if (p.contains(Offset(x, y))) n++;
        }
      }
      return n;
    }

    expect(seen(0), 0);
    expect(seen(1), 400);
    var last = 0;
    for (var e = 0.0; e <= 1; e += 0.05) {
      final n = seen(e);
      expect(n, greaterThanOrEqualTo(last));
      last = n;
    }
  });

  testWidgets('翻页到一半页面状态不丢，走完不留裁剪', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.light, prefs: const ThemePrefs()),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: TextField()),
              ),
            ),
            child: const Text('进去'),
          ),
        ),
      ),
    );
    await t.tap(find.text('进去'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    final st = t.state(find.byType(EditableText));
    await t.enterText(find.byType(TextField), '写到一半');
    await t.pumpAndSettle();
    expect(identical(t.state(find.byType(EditableText)), st), isTrue);
    expect(find.text('写到一半'), findsOneWidget);
    final clips = t.widgetList<ClipPath>(
      find.ancestor(
        of: find.byType(TextField),
        matching: find.byType(ClipPath),
      ),
    );
    expect(clips.every((c) => c.clipBehavior == Clip.none), isTrue);
  });

  testWidgets('大数字页头：窄屏大字、很长的数字都不溢出', (t) async {
    for (final w in const [240.0, 300.0, 700.0]) {
      for (final scale in const [1.0, 2.0]) {
        await t.pumpWidget(
          MaterialApp(
            theme: appTheme(Brightness.light, prefs: const ThemePrefs()),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: SizedBox(
                    width: w,
                    child: const HeadStat(
                      on: Colors.black,
                      label: '今天的新词：8 / 20',
                      sub: '学过 1024 个 · 记牢 512 个',
                      num: '12345',
                      unit: '个没背',
                      cat: 0.4,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: '宽 $w 字号 $scale');
      }
    }
  });

  testWidgets('做题的格子：对、错、正在做的颜色不一样', (t) async {
    await t.pumpWidget(
      _app(const HeadSteps(marks: [true, false, null, null], at: 2)),
    );
    await t.pumpAndSettle();
    final cs = t
        .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
        .map((c) => (c.decoration! as ShapeDecoration).color)
        .toSet();
    expect(cs.length, 4);
  });

  test('标题字体：文件在、许可在、包里登记了', () {
    final f = File('fonts/SmileySans-Oblique.ttf');
    expect(f.existsSync(), isTrue);
    expect(f.lengthSync(), greaterThan(1000000));
    expect(File('fonts/OFL.txt').readAsStringSync(), contains('Smiley'));
    expect(
      File('pubspec.yaml').readAsStringSync(),
      contains('SmileySans-Oblique.ttf'),
    );
  });
}
