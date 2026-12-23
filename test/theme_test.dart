// 主题风格测试：各风格 × 亮暗 × 纯黑 的配色能算出来、字看得清；
// 暖纸风格和原来一模一样；设置能存能读；外观页和几个主要页面在每种风格下都画得出来。
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/pages/home_tab.dart';
import 'package:bili_helper/pages/tasks_tab.dart';
import 'package:bili_helper/pages/theme_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/theme_ctl.dart';
import 'package:bili_helper/ui.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

Future<void> _phone(WidgetTester t, {double w = 360, double h = 780}) async {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

final _combos = [
  for (final s in AppStyle.values)
    for (final b in Brightness.values)
      for (final black in [false, true])
        if (!(black && b == Brightness.light)) (s, b, black),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    Batch.I.jobs.clear();
  });

  group('配色', () {
    for (final (s, b, black) in _combos) {
      test('${s.name} · ${b.name}${black ? ' · 纯黑' : ''}：字看得清', () {
        final l = lookOf(ThemePrefs(style: s, pureBlack: black), b);
        expect(
          _contrast(l.text, l.bg),
          greaterThanOrEqualTo(4.5),
          reason: '正文 / 底色',
        );
        expect(
          _contrast(l.text, l.card),
          greaterThanOrEqualTo(4.5),
          reason: '正文 / 卡片',
        );
        expect(
          _contrast(l.accent, l.onAccent),
          greaterThanOrEqualTo(3.0),
          reason: '按钮',
        );
        expect(
          _contrast(l.sub, l.card),
          greaterThanOrEqualTo(3.0),
          reason: '副标题',
        );
        // 渐变卡片、色块上压的是白字
        expect(
          _contrast(l.tints.indigo, Colors.white),
          greaterThanOrEqualTo(3.0),
        );
        final th = appTheme(
          b,
          prefs: ThemePrefs(style: s, pureBlack: black),
        );
        expect(th.extension<Tints>(), isNotNull);
        expect(th.brightness, b);
      });
    }

    test('暖纸风格和 v1.2.0 一样', () {
      final l = appTheme(Brightness.light);
      expect(l.scaffoldBackgroundColor, const Color(0xFFF5F4ED));
      expect(l.colorScheme.primary, const Color(0xFFC96442));
      expect(l.cardTheme.color, const Color(0xFFFAF9F5));
      expect(l.drawerTheme.backgroundColor, const Color(0xFFEFEDE4));
      expect(l.extension<Tints>()!.indigo, Pal.indigo);
      expect(l.extension<Tints>()!.lavender, Pal.lavender);
      final d = appTheme(Brightness.dark);
      expect(d.scaffoldBackgroundColor, const Color(0xFF262624));
      expect(d.colorScheme.primary, const Color(0xFFD97757));
      expect(d.extension<Tints>()!.sheet, const Color(0xFF1E1E21));
      expect(d.extension<Tints>()!.band, const Color(0xFF2C2E4A));
    });

    test('纯黑只管深色', () {
      const p = ThemePrefs(pureBlack: true);
      expect(
        appTheme(Brightness.dark, prefs: p).scaffoldBackgroundColor,
        Colors.black,
      );
      expect(
        appTheme(Brightness.light, prefs: p).scaffoldBackgroundColor,
        const Color(0xFFF5F4ED),
      );
    });

    test('拿不到壁纸色（安卓 7 / 8.0、部分鸿蒙）时用自选色', () {
      const seed = Color(0xFF00AEEC);
      final a = lookOf(
        const ThemePrefs(style: AppStyle.wallpaper, seed: seed),
        Brightness.light,
      );
      final b = lookOf(
        const ThemePrefs(style: AppStyle.custom, seed: seed),
        Brightness.light,
      );
      expect(a.accent, b.accent);
      final c = lookOf(
        const ThemePrefs(style: AppStyle.wallpaper, seed: seed),
        Brightness.light,
        wallpaper: const Color(0xFF2BB673),
      );
      expect(c.accent, isNot(b.accent));
    });

    test('自选色每个候选都能用', () {
      for (final (_, c) in kSeedPresets) {
        for (final b in Brightness.values) {
          final l = lookOf(ThemePrefs(style: AppStyle.custom, seed: c), b);
          expect(_contrast(l.accent, l.onAccent), greaterThanOrEqualTo(3.0));
        }
      }
    });
  });

  test('换新默认风格只做一次：老默认换成橘猫，自己挑过的不动，换回暖纸不会再被改', () async {
    final t = ThemeCtl.I;
    await Store.I.setStr('themeStyle', 'warm');
    await t.load();
    expect(t.prefs.style, AppStyle.miao);
    await t.update(t.prefs.copyWith(style: AppStyle.warm));
    await t.load();
    expect(t.prefs.style, AppStyle.warm);

    SharedPreferences.setMockInitialValues({'themeStyle': 'catppuccin'});
    await Store.I.init();
    await t.load();
    expect(t.prefs.style, AppStyle.catppuccin);
    await t.update(const ThemePrefs());
  });

  test('设置能存能读', () async {
    final t = ThemeCtl.I;
    await t.load();
    // v1.8：没换过风格的，第一次打开是新默认「橘猫」
    expect(t.prefs, const ThemePrefs(style: AppStyle.miao));
    await t.update(
      const ThemePrefs(
        style: AppStyle.catppuccin,
        mode: ThemeMode.dark,
        pureBlack: true,
        seed: Color(0xFF7E57C2),
      ),
    );
    expect(Store.I.str('themeStyle'), 'catppuccin');
    expect(Store.I.str('themeMode'), 'dark');
    expect(Store.I.flag('pureBlack'), isTrue);
    await t.update(t.prefs.copyWith(style: AppStyle.wallpaper));
    // 测试里没有原生端：等同于系统不支持，退回自选色，不报错
    expect(t.wallpaperChecked, isTrue);
    expect(t.wallpaper, isNull);
    await t.load();
    expect(t.prefs.style, AppStyle.wallpaper);
    expect(t.prefs.mode, ThemeMode.dark);
    expect(t.prefs.seed.toARGB32(), 0xFF7E57C2);
    await t.update(const ThemePrefs());
  });

  for (final b in Brightness.values) {
    testWidgets('外观页（${b.name}）：切风格 / 自选色 / 纯黑', (t) async {
      await _phone(t);
      final ctl = ThemeCtl.I;
      await ctl.update(const ThemePrefs());
      await t.pumpWidget(
        ListenableBuilder(
          listenable: ctl,
          builder: (_, _) => MaterialApp(
            theme: ctl.theme(Brightness.light),
            darkTheme: ctl.theme(Brightness.dark),
            themeMode: b == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
            home: const ThemePage(),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Catppuccin'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('style-custom')));
      await t.pumpAndSettle();
      expect(ctl.prefs.style, AppStyle.custom);
      await t.tap(find.text('葡萄'));
      await t.pumpAndSettle();
      expect(ctl.prefs.seed.toARGB32(), 0xFF7E57C2);
      await t.tap(find.byKey(const ValueKey('style-catppuccin')));
      await t.pumpAndSettle();
      expect(ctl.prefs.style, AppStyle.catppuccin);
      await t.scrollUntilVisible(find.byKey(const ValueKey('pureBlack')), 200);
      await t.tap(find.byKey(const ValueKey('pureBlack')));
      await t.pumpAndSettle();
      expect(ctl.prefs.pureBlack, isTrue);
      await t.tap(find.text('暗色'));
      await t.pumpAndSettle();
      expect(ctl.prefs.mode, ThemeMode.dark);
      await ctl.update(const ThemePrefs());
    });
  }

  // 主要页面在每种风格下都要画得出来（不溢出、不崩）
  for (final (s, b, black) in _combos) {
    testWidgets('概览 + 任务页：${s.name} · ${b.name}${black ? ' · 纯黑' : ''}', (
      t,
    ) async {
      await _phone(t);
      final theme = appTheme(
        b,
        prefs: ThemePrefs(style: s, pureBlack: black),
      );
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: HomeDashboard(
              nav: NavInfo(
                true,
                1,
                '秀猪',
                12.5,
                level: 4,
                curExp: 100,
                nextExp: 200,
              ),
              reward: DailyReward(true, false, true, 20),
              status: '',
              onRefresh: () async {},
              onRun: () {},
              onSettings: () {},
              onTab: (_) {},
            ),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 600));
      expect(find.text('自动巡检'), findsOneWidget);
      await t.drag(find.byType(Scrollable).first, const Offset(0, -2000));
      await t.pump(const Duration(milliseconds: 300));

      for (final st in JobState.values) {
        final j = Job(
          VideoItem(
            aid: st.index,
            bvid: 'BV$st',
            title: '视频 $st',
            upMid: 1,
            upName: 'UP',
            pubTs: 1700000000,
            duration: '1:00',
            play: '1',
          ),
          JobKind.video,
        );
        j.state = st;
        Batch.I.jobs.add(j);
      }
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          home: const Scaffold(body: TasksTab()),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('任务'), findsOneWidget);
      Batch.I.jobs.clear();
    });
  }
}
