// 接着聊的三句、隔天推荐、自动看屏陪聊：看得见、点得动的部分。推荐和模型都是假的，不联网。
import 'dart:convert';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_daily.dart';
import 'package:bili_helper/ai_next.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/pages/ai_chat_page.dart';
import 'package:bili_helper/pages/chat_parts.dart';
import 'package:bili_helper/pages/daily_sheet.dart';
import 'package:bili_helper/pages/dev_page.dart';
import 'package:bili_helper/pages/talk_panel.dart';
import 'package:bili_helper/pages/watch_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/talk.dart';
import 'package:bili_helper/talk_cfg.dart';
import 'package:bili_helper/talk_host.dart';
import 'package:bili_helper/talk_watch.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem vid(int i, {String d = '12:00'}) => VideoItem(
  aid: i + 1,
  pubTs: 1750000000,
  bvid: 'BV1test$i',
  title: '第$i个视频',
  cover: '',
  upName: 'UP$i',
  upMid: 100 + i,
  duration: d,
);

Widget app(Widget w, {double text = 1, Size size = const Size(392, 850)}) =>
    MaterialApp(
      theme: appTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(text),
          disableAnimations: true,
        ),
        child: child!,
      ),
      home: w,
    );

Widget chat() => Scaffold(
  body: AiChatView(
    uname: '秀猪',
    onSettings: () {},
    onPlus: () {},
    onMode: () {},
  ),
);

/// 走几百毫秒，让弹窗、定时器都过去
Future<void> go(WidgetTester t, [int n = 12]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 120));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final native = <String>[];
  var usage = false;
  var day = DateTime(2026, 12, 25, 20);

  setUp(() async {
    native.clear();
    usage = false;
    day = DateTime(2026, 12, 25, 20);
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await TalkCfg.load();
    WatchUse.reset();
    AiConfig.current = AiConfig();
    AiAgent.I.forgetAll();
    AiDaily.I.forget();
    AiDaily.clock = () => day;
    AiDaily.feed = () async => [for (var i = 0; i < 9; i++) vid(i)];
    for (final c in ['files', 'player', 'share']) {
      m.setMockMethodCallHandler(
        MethodChannel('bili_helper/$c'),
        (c) async => null,
      );
    }
    m.setMockMethodCallHandler(TalkCtl.ch, (c) async {
      native.add(c.method);
      return c.method == 'state'
          ? {
              'sdk': 28,
              'brand': 'xiaomi xiaomi',
              'overlay': true,
              'mic': false,
              'hear': true,
              'bili': true,
              'usage': usage,
            }
          : null;
    });
  });
  tearDown(() {
    AiDaily.clock = DateTime.now;
    m.setMockMethodCallHandler(TalkCtl.ch, null);
  });

  void size(WidgetTester t, Size s) {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  AiChat talked({List<String> next = const ['问深一点', '出两道题考考我', '找相似的']}) {
    final c = AiChat('1', title: '导数')
      ..ts = day.millisecondsSinceEpoch
      ..msgs.addAll([
        AiMsg('user', '讲讲导数'),
        AiMsg('assistant', '先求导，再看符号。')..next = next,
      ]);
    AiAgent.I.chats.add(c);
    return AiAgent.I.cur = c;
  }

  group('接着聊的三句', () {
    testWidgets('在回答下面，点一下就当成我说的发出去；长按放进输入框改', (t) async {
      size(t, const Size(392, 850));
      final c = talked();
      await t.pumpWidget(app(chat()));
      await go(t);
      for (final s in c.msgs.last.next) {
        expect(find.text(s), findsOneWidget);
      }
      expect(
        t.getTopLeft(find.text('问深一点')).dy,
        greaterThan(
          t.getBottomLeft(find.textContaining('先求导', findRichText: true)).dy,
        ),
      );
      await t.longPress(find.text('找相似的'));
      await go(t, 3);
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        '找相似的',
      );
      expect(c.msgs, hasLength(2), reason: '长按不发');
      await t.tap(find.text('出两道题考考我'));
      await go(t);
      expect(c.msgs[2].role, 'user');
      expect(c.msgs[2].text, '出两道题考考我');
      expect(find.byType(FollowUps), findsNothing, reason: '说了话，旧的三句就收走');
    });

    testWidgets('关掉开关就没有；正在想的时候先占好位置', (t) async {
      size(t, const Size(392, 850));
      talked();
      await Store.I.setFlag(AiNext.key, false);
      await t.pumpWidget(app(chat()));
      await go(t);
      expect(find.byType(FollowUps), findsNothing);
      await t.pumpWidget(
        app(
          Scaffold(
            body: FollowUps(items: const [], waiting: true, onTap: (_) {}),
          ),
        ),
      );
      final h = t.getSize(find.byType(FollowUps)).height;
      await t.pumpWidget(
        app(
          Scaffold(
            body: FollowUps(items: const ['一一', '二二', '三三'], onTap: (_) {}),
          ),
        ),
      );
      await go(t);
      expect(
        t.getSize(find.byType(FollowUps)).height,
        h,
        reason: '出来的时候上面的字不跳',
      );
    });

    testWidgets('小屏大字也放得下，三句都看得全', (t) async {
      size(t, const Size(320, 640));
      await t.pumpWidget(
        app(
          Scaffold(
            body: FollowUps(
              items: const ['照这个思路给我出两道题考考我吧', '端点效应是什么', '把这三步整理成笔记存下来'],
              onTap: (_) {},
            ),
          ),
          text: 1.8,
          size: const Size(320, 640),
        ),
      );
      await go(t);
      expect(t.takeException(), isNull);
      for (final e in t.widgetList<Text>(
        find.descendant(
          of: find.byType(FollowUps),
          matching: find.byType(Text),
        ),
      )) {
        expect(e.maxLines, 2);
      }
    });
  });

  group('隔天推荐', () {
    testWidgets('头一天不弹；隔天进来自己弹出三个；点一个就替我去问', (t) async {
      size(t, const Size(392, 850));
      await t.pumpWidget(app(chat()));
      await go(t);
      expect(find.byType(DailySheet), findsNothing, reason: '头一回用');
      await t.pumpWidget(const SizedBox());
      day = day.add(const Duration(days: 1));
      await t.pumpWidget(app(chat()));
      await go(t, 20);
      expect(find.byType(DailySheet), findsOneWidget);
      expect(find.text('又是新的一天'), findsOneWidget);
      final cards = find.descendant(
        of: find.byType(DailySheet),
        matching: find.textContaining(RegExp(r'^第\d个视频$')),
      );
      expect(cards, findsNWidgets(3));
      final title = t.widget<Text>(cards.first).data!;
      await t.tap(cards.first);
      await go(t, 20);
      expect(find.byType(DailySheet), findsNothing);
      final said = AiAgent.I.cur!.msgs.firstWhere((x) => x.role == 'user').text;
      expect(said, startsWith('分析一下「$title」'));
      expect(said, contains('BV1test'));
    });

    testWidgets('一天只弹一次；关了弹窗，开始页上还能再打开', (t) async {
      size(t, const Size(392, 850));
      await Store.I.setStr('aiDay', jsonEncode({'s': AiDaily.dayOf(day)}));
      day = day.add(const Duration(days: 3));
      await t.pumpWidget(app(chat()));
      await go(t, 20);
      expect(find.text('3 天没见啦'), findsOneWidget);
      await t.tap(find.text('先不看'));
      await go(t, 20);
      expect(find.byType(DailySheet), findsNothing);
      expect(AiAgent.I.cur, isNull, reason: '没点就什么都不问');
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(app(chat()));
      await go(t, 20);
      expect(find.byType(DailySheet), findsNothing);
      await t.tap(find.byKey(const ValueKey('dailyAgain')));
      await go(t);
      expect(find.byType(DailySheet), findsOneWidget);
    });

    testWidgets('一直开着没关，第二天从后台切回来也弹；开关关着就不弹', (t) async {
      size(t, const Size(392, 850));
      await t.pumpWidget(app(chat()));
      await go(t);
      Future<void> back() async {
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          t.binding.handleAppLifecycleStateChanged(s);
        }
        await go(t, 20);
      }

      await back();
      expect(find.byType(DailySheet), findsNothing, reason: '同一天');
      day = DateTime(2026, 12, 26, 1, 30);
      await back();
      expect(find.byType(DailySheet), findsNothing, reason: '熬到一点半不算第二天');
      await Store.I.setFlag(AiDaily.key, false);
      day = DateTime(2026, 12, 26, 9);
      await back();
      expect(find.byType(DailySheet), findsNothing);
      await Store.I.setFlag(AiDaily.key, true);
      day = DateTime(2026, 12, 27, 9);
      await back();
      expect(find.byType(DailySheet), findsOneWidget);
    });

    testWidgets('正打着字不打断；推荐拿不到就不弹，再进来接着试', (t) async {
      size(t, const Size(392, 850));
      await Store.I.setStr('aiDay', jsonEncode({'s': AiDaily.dayOf(day)}));
      day = day.add(const Duration(days: 1));
      AiDaily.feed = () async => throw '没网';
      await t.pumpWidget(app(chat()));
      await go(t, 20);
      expect(find.byType(DailySheet), findsNothing);
      await t.pumpWidget(const SizedBox());
      AiDaily.feed = () async {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        return [for (var i = 0; i < 9; i++) vid(i)];
      };
      await t.pumpWidget(app(chat()));
      await t.pump();
      await t.tap(find.byType(TextField));
      await go(t, 30);
      expect(find.byType(DailySheet), findsNothing, reason: '光标还在输入框里');
      FocusManager.instance.primaryFocus?.unfocus();
      await go(t, 20);
      expect(find.byType(DailySheet), findsOneWidget);
    });
  });

  group('自动看屏陪聊', () {
    setUp(() => Store.I.devMode = true);
    testWidgets('默认关着；先把话说清楚，点了「知道了」才算开', (t) async {
      size(t, const Size(392, 2400));
      await t.pumpWidget(app(const WatchPage()));
      await go(t);
      expect(TalkCfg.auto, isFalse);
      expect(find.text('开始，去 B站'), findsNothing);
      await t.tap(find.byKey(const ValueKey('watchSwitch')));
      await go(t);
      expect(find.textContaining('付钱、输密码、看别人的私信之前'), findsOneWidget);
      await t.tap(find.text('先不开'));
      await go(t);
      expect(TalkCfg.auto, isFalse);
      await t.tap(find.byKey(const ValueKey('watchSwitch')));
      await go(t);
      await t.tap(find.text('知道了，打开'));
      await go(t);
      expect(TalkCfg.auto, isTrue);
      expect(native, isNot(contains('open')), reason: '打开开关不等于开始看');
      expect(Talk.I.watch.on, isFalse);
    });

    testWidgets('没给「使用情况访问」就先带你去开；改成哪儿都看就不用', (t) async {
      size(t, const Size(392, 2400));
      await TalkCfg.set('auto', true);
      await t.pumpWidget(app(const WatchPage()));
      await go(t);
      await t.tap(find.text('先打开「使用情况访问」'));
      await go(t);
      expect(native, contains('usage'));
      expect(native, isNot(contains('open')));
      await t.tap(find.byKey(const ValueKey('watchOnly')));
      await go(t);
      expect(TalkCfg.autoOnly, isFalse);
      expect(find.text('开始，去 B站'), findsOneWidget);
      expect(find.textContaining('切到哪儿它都看'), findsOneWidget);
    });

    testWidgets('花了多少写在页面上；上限能改', (t) async {
      size(t, const Size(392, 2400));
      await TalkCfg.set('auto', true);
      WatchUse.look();
      WatchUse.send(26000, 800);
      await t.pumpWidget(app(const WatchPage()));
      await go(t);
      expect(find.text('今天看了 1 眼，发了 1 次'), findsOneWidget);
      expect(
        t.widget<Text>(find.byKey(const ValueKey('watchToday'))).data,
        WatchUse.yuan(WatchUse.today),
      );
      await t.tap(find.text('5 毛'));
      await go(t, 3);
      expect(TalkCfg.autoCap, 50);
    });

    testWidgets('关掉开发者选项，自动看也跟着关', (t) async {
      size(t, const Size(392, 2400));
      await TalkCfg.set('auto', true);
      await t.pumpWidget(app(const DevPage()));
      await go(t);
      expect(find.text('自动看屏陪聊'), findsOneWidget);
      expect(find.textContaining('打开了：'), findsOneWidget);
      Store.I.devMode = false;
      expect(TalkCfg.auto, isFalse, reason: '开关还记着，但不算数了');
    });

    testWidgets('面板：绿条一直在最上面，点「停」就停；自己说的话前面有眼睛', (t) async {
      size(t, const Size(392, 850));
      final acts = <(String, Object?)>[];
      final f = TalkFeed()
        ..set(
          TalkVm(
            auto: true,
            autoOk: true,
            autoTxt: '今天约 3.4 分钱，看了 428 眼，发了 14 次',
            lines: [
              TalkLine(1, 'ai', '这雨下得真大', look: true, auto: true),
              TalkLine(2, 'me', '是啊'),
              TalkLine(3, 'ai', '伞都吹翻了'),
            ],
            next: const ['他们去哪', '找相似的', '这是哪部片'],
            nextId: 3,
            nextOn: true,
          ),
        );
      await t.pumpWidget(
        app(
          Center(
            child: SizedBox(
              width: 316,
              height: 420,
              child: TalkPanel(
                feed: f,
                onAct: (a, [b]) => acts.add((a, b)),
                onMini: () {},
              ),
            ),
          ),
        ),
      );
      await go(t, 4);
      expect(find.textContaining('今天约 3.4 分钱'), findsOneWidget);
      await t.tap(find.text('找相似的'));
      expect(acts, [('send', '找相似的')]);
      acts.clear();
      await t.tap(find.byKey(const ValueKey('autoStop')));
      expect(acts, [('auto', null)]);
      f.set(const TalkVm());
      await go(t, 4);
      expect(find.byKey(const ValueKey('autoStop')), findsNothing);
    });
  });
}
