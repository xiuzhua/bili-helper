// 陪刷看得见的部分：面板、小球、开关页，还有悬浮窗那头的整个 App（假装成 Kotlin 跟它说话）
import 'dart:convert';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/bigfish.dart';
import 'package:bili_helper/catfood.dart';
import 'package:bili_helper/float_main.dart';
import 'package:bili_helper/pages/talk_page.dart';
import 'package:bili_helper/pages/talk_panel.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/talk.dart';
import 'package:bili_helper/talk_cfg.dart';
import 'package:bili_helper/talk_host.dart';
import 'package:bili_helper/talk_skin.dart';
import 'package:bili_helper/theme_ctl.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ch = MethodChannel('bili_helper/float');

Widget host(
  Widget w, {
  double width = 316,
  double height = 400,
  double text = 1,
}) => MaterialApp(
  theme: appTheme(Brightness.light),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(392, 850),
      textScaler: TextScaler.linear(text),
      disableAnimations: true,
    ),
    child: Center(
      child: SizedBox(width: width, height: height, child: w),
    ),
  ),
);

void main() {
  final acts = <(String, Object?)>[];
  final native = <MethodCall>[];
  late TalkFeed feed;
  TestWidgetsFlutterBinding.ensureInitialized();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Map<String, Object?> state = {};
  String open = '';
  setUp(() async {
    acts.clear();
    native.clear();
    feed = TalkFeed();
    state = {
      'sdk': 28,
      'brand': 'xiaomi xiaomi',
      'overlay': true,
      'mic': false,
      'hear': true,
      'bili': true,
    };
    open = '';
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await TalkCfg.load();
    m.setMockMethodCallHandler(
      const MethodChannel('bili_helper/files'),
      (c) async => null,
    );
    m.setMockMethodCallHandler(ch, (c) async {
      native.add(c);
      return switch (c.method) {
        'state' => state,
        'open' => open,
        'ready' => {'vm': '{}', 'mode': 'ball', 'left': true},
        'focus' || 'askMic' || 'bili' || 'takeStart' => true,
        _ => null,
      };
    });
  });
  tearDown(() {
    m.setMockMethodCallHandler(ch, null);
    CatFood.on = false;
    AiConfig.current = AiConfig();
    Plat.desktop = false;
  });

  Widget panel({Future<void> Function(bool)? focus}) => TalkPanel(
    feed: feed,
    onAct: (a, [b]) => acts.add((a, b)),
    onMini: () => acts.add(('mini', null)),
    onFocus: focus,
  );

  group('面板', () {
    testWidgets('空着的时候：四个起头，点了才看', (t) async {
      await t.pumpWidget(host(panel()));
      expect(acts, isEmpty);
      await t.tap(find.text('这题怎么做'));
      expect(acts.single.$1, 'look');
      expect('${acts.single.$2}', contains('一步一步'));
    });

    testWidgets('打字：先要到键盘再亮光标，发出去就清空', (t) async {
      final f = <bool>[];
      await t.pumpWidget(host(panel(focus: (on) async => f.add(on))));
      await t.tap(find.byType(TextField), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(f, [true]);
      await t.enterText(find.byType(TextField), '这猫好胖');
      await t.pump();
      expect(find.byIcon(Icons.mic_rounded), findsNothing);
      await t.tap(find.byIcon(Icons.arrow_upward_rounded));
      await t.pump();
      expect(acts, [('send', '这猫好胖')]);
      expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
      // 打了字再点眼睛：带着这句话去看
      await t.enterText(find.byType(TextField), '这是谁');
      await t.pump();
      await t.tap(find.bySemanticsLabel('看一眼屏幕'));
      expect(acts.last, ('look', '这是谁'));
    });

    testWidgets('一点点吐字，跟着变；停得下来', (t) async {
      feed.set(
        TalkVm(
          lines: [TalkLine(1, 'me', '嗨'), TalkLine(2, 'ai', '在')],
          phase: TalkPhase.answering,
        ),
      );
      await t.pumpWidget(host(panel()));
      feed.tail(2, '在呢，刷到啥了');
      await t.pump();
      expect(find.textContaining('刷到啥了', findRichText: true), findsOneWidget);
      await t.tap(find.byIcon(Icons.stop_rounded));
      expect(acts.single.$1, 'halt');
    });

    testWidgets('麦克风开着：看得见，说完、不说了各一个钮', (t) async {
      feed.set(const TalkVm(phase: TalkPhase.hearing, mic: true));
      await t.pumpWidget(host(panel()));
      expect(find.text('在听你说'), findsOneWidget);
      feed.lite(.6, '这题怎么');
      await t.pump();
      expect(find.text('这题怎么'), findsOneWidget);
      await t.tap(find.byIcon(Icons.check_rounded));
      await t.tap(find.bySemanticsLabel('不说了'));
      expect(acts.map((a) => a.$1), ['mic', 'halt']);
    });

    testWidgets('免提时它在说话，也留着关麦克风的钮', (t) async {
      feed.set(
        const TalkVm(
          phase: TalkPhase.speaking,
          mic: true,
          live: true,
          hands: true,
        ),
      );
      await t.pumpWidget(host(panel()));
      await t.tap(find.byIcon(Icons.mic_off_rounded));
      expect(acts.single.$1, 'mic');
    });

    testWidgets('还记着那一眼：能忘掉', (t) async {
      feed.set(TalkVm(lines: [TalkLine(1, 'ai', '是导数')], shot: true));
      await t.pumpWidget(host(panel()));
      await t.tap(find.text('忘掉'));
      expect(acts.single.$1, 'forget');
    });

    testWidgets('小窗、大字、出错的长话，都不溢出', (t) async {
      for (final (w, h, x) in [
        (280.0, 320.0, 1.0),
        (300.0, 260.0, 2.0),
        (360.0, 520.0, 1.6),
      ]) {
        for (final v in [
          const TalkVm(),
          const TalkVm(cant: '还没填好 AI 模型。打开喵载 → 设置 → AI 助手 → AI 模型'),
          TalkVm(lines: [TalkLine(1, 'err', '出错' * 60)], shot: true),
          TalkVm(phase: TalkPhase.hearing, mic: true, draft: '说了很多很多话' * 20),
          TalkVm(
            lines: [
              TalkLine(1, 'me', '长' * 200),
              TalkLine(
                2,
                'ai',
                '# 标题\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```\ncode\n```',
              ),
            ],
            phase: TalkPhase.thinking,
          ),
        ]) {
          feed.set(v);
          await t.pumpWidget(host(panel(), width: w, height: h, text: x));
          await t.pump();
          expect(t.takeException(), isNull, reason: '$w×$h 字 $x');
        }
        await t.tap(find.byIcon(Icons.tune_rounded));
        await t.pump();
        expect(t.takeException(), isNull);
        await t.tap(find.byIcon(Icons.expand_less_rounded));
      }
    });

    testWidgets('看板娘的贴纸也认', (t) async {
      CatFood.on = true;
      feed.set(
        TalkVm(lines: [TalkLine(1, 'ai', '哼，这猫还挺可爱 [喵:开心]')], cat: true),
      );
      await t.pumpWidget(host(panel()));
      expect(find.byType(CatSticker), findsWidgets);
      expect(find.textContaining('[喵', findRichText: true), findsNothing);
    });
  });

  group('悬浮窗那头', () {
    Future<void> say(String method, Object? a) => m.handlePlatformMessage(
      'bili_helper/float',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, a)),
      (_) {},
    );

    testWidgets('球 → 冒一小条 → 八秒后收 → 点开是面板', (t) async {
      t.view.physicalSize = const Size(60 * 3, 60 * 3);
      addTearDown(t.view.reset);
      await t.pumpWidget(const FloatApp());
      await t.pump();
      expect(find.byType(TalkBall), findsOneWidget);
      await say(
        'vm',
        jsonEncode(
          TalkVm(
            lines: [TalkLine(1, 'me', '嗨'), TalkLine(2, 'ai', '在呢')],
          ).toJson(),
        ),
      );
      await t.pump();
      expect(native.where((c) => c.method == 'strip').single.arguments, true);
      t.view.physicalSize = const Size(292 * 3, 104 * 3);
      await say('mode', {'mode': 'strip', 'left': false});
      await t.pump();
      expect(find.text('在呢'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 9));
      expect(native.where((c) => c.method == 'strip').last.arguments, false);
      t.view.physicalSize = const Size(324 * 3, 440 * 3);
      await say('mode', {'mode': 'panel', 'left': false});
      await t.pump();
      expect(find.byType(TalkPanel), findsOneWidget);
      await say('tail', {'i': 2, 't': '在呢，你说'});
      await t.pump();
      expect(find.textContaining('你说', findRichText: true), findsWidgets);
      await t.tap(find.bySemanticsLabel('看一眼屏幕'));
      expect(native.last.method, 'act');
      expect((native.last.arguments as Map)['a'], 'look');
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('配色、看板娘跟着主界面变；那头不碰存档', (t) async {
      await t.pumpWidget(const FloatApp());
      await say(
        'vm',
        jsonEncode(
          const TalkVm(
            cat: true,
            fish: true,
            skin: {'style': 'miao', 'mode': 'dark', 'seed': 0xFF112233},
          ).toJson(),
        ),
      );
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(BigFish.on, isTrue);
      expect(
        Theme.of(t.element(find.byType(TalkBall))).brightness,
        Brightness.dark,
      );
      await say('vm', jsonEncode(const TalkVm().toJson()));
      await t.pump();
      expect(CatFood.on, isFalse);
      await t.pumpWidget(const SizedBox());
    });

    test('主题传过去再搭出来，一个颜色都不差', () {
      for (final s in AppStyle.values) {
        for (final b in Brightness.values) {
          final p = ThemePrefs(
            style: s,
            seed: const Color(0xFF3A73D9),
            pureBlack: true,
          );
          final a = appTheme(b, prefs: p);
          final c = TalkSkin.theme(
            jsonDecode(
                  jsonEncode({
                    'style': s.name,
                    'mode': 'system',
                    'black': true,
                    'seed': 0xFF3A73D9,
                  }),
                )
                as Map<String, Object?>,
            b,
          );
          expect(c.colorScheme.primary, a.colorScheme.primary, reason: '$s $b');
          expect(c.scaffoldBackgroundColor, a.scaffoldBackgroundColor);
        }
      }
    });
  });

  group('开关页', () {
    Future<void> page(
      WidgetTester t, {
      Size size = const Size(392, 3200),
      double text = 1,
    }) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeCtl.I.theme(Brightness.light),
          home: const TalkPage(),
        ),
      );
      await t.pump();
      await t.pump();
    }

    testWidgets('没填模型：先带去填；填了但没悬浮窗权限：带去开', (t) async {
      await page(t);
      expect(find.text('先填 AI 模型'), findsOneWidget);
      AiConfig.current = AiConfig(base: 'http://x', key: 'k', model: 'm');
      state['overlay'] = false;
      await t.pumpWidget(const SizedBox());
      await page(t);
      await t.tap(find.text('先打开悬浮窗权限'));
      await t.pump();
      expect(native.any((c) => c.method == 'overlay'), isTrue);
      expect(native.any((c) => c.method == 'open'), isFalse);
      // 从系统设置回来：马上能开
      state['overlay'] = true;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pump();
      await t.pump();
      expect(find.text('开始，去 B站'), findsOneWidget);
    });

    testWidgets('开始 → 浮着 → 收起来', (t) async {
      AiConfig.current = AiConfig(base: 'http://x', key: 'k', model: 'm');
      await page(t);
      await t.tap(find.text('开始，去 B站'));
      await t.pump();
      await t.pump();
      expect(TalkCtl.on.value, isTrue);
      expect(native.map((c) => c.method), containsAllInOrder(['open', 'bili']));
      await t.pump();
      await t.tap(find.text('收起来'));
      await t.pump();
      expect(TalkCtl.on.value, isFalse);
      expect(Talk.I.on, isFalse);
      expect(native.last.method, anyOf('close', 'state'));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('没开起来：把系统的话告诉人', (t) async {
      AiConfig.current = AiConfig(base: 'http://x', key: 'k', model: 'm');
      open = '系统不让起悬浮窗';
      await page(t);
      await t.tap(find.text('开始，去 B站'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('系统不让起悬浮窗'), findsOneWidget);
      expect(TalkCtl.on.value, isFalse);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('小米这类会拦弹窗的，多提醒一项；别家不提醒', (t) async {
      await page(t);
      expect(find.text('后台弹出界面'), findsOneWidget);
      state['brand'] = 'google google';
      await t.pumpWidget(const SizedBox());
      await page(t);
      expect(find.text('后台弹出界面'), findsNothing);
    });

    testWidgets('清晰度换一档，一眼花多少跟着变', (t) async {
      await page(t);
      expect(find.textContaining('一眼大约'), findsOneWidget);
      final a = t.widget<Text>(find.textContaining('一眼大约')).data!;
      await t.tap(find.text('看小字'));
      await t.pump();
      expect(TalkCfg.side, 1080);
      expect(t.widget<Text>(find.textContaining('一眼大约')).data, isNot(a));
    });

    testWidgets('填听写模型：点一下就填好，存得下来', (t) async {
      await page(t);
      await t.tap(find.byKey(const ValueKey('talkEar')));
      await t.pumpAndSettle();
      await t.tap(find.text('硅基流动'));
      await t.pump();
      expect(find.text('FunAudioLLM/SenseVoiceSmall'), findsOneWidget);
      await t.enterText(
        find.widgetWithText(TextField, 'Key（加密存在这台手机里）'),
        'sk-1',
      );
      await t.ensureVisible(find.text('存好'));
      await t.tap(find.text('存好'));
      await t.pumpAndSettle();
      expect(TalkCfg.ear, (
        base: 'https://api.siliconflow.cn/v1',
        key: 'sk-1',
        model: 'FunAudioLLM/SenseVoiceSmall',
      ));
      TalkCfg.earSet = SideModel();
      await TalkCfg.saveModels();
    });

    testWidgets('三张填写的单子，小屏大字也不溢出', (t) async {
      for (final k in ['talkEye', 'talkEar', 'talkLive']) {
        await page(t, size: const Size(320, 3600), text: 1.6);
        await t.tap(find.byKey(ValueKey(k)));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull, reason: k);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('电脑上：没有权限那一块，说的是电脑', (t) async {
      Plat.desktop = true;
      AiConfig.current = AiConfig(base: 'http://x', key: 'k', model: 'm');
      await page(t, size: const Size(900, 2600));
      expect(find.text('显示在其他应用上层'), findsNothing);
      expect(find.textContaining('置顶小窗'), findsOneWidget);
      expect(find.text('开始陪刷'), findsOneWidget);
    });
  });
}
