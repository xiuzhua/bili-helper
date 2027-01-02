// 只有文字转语音模型也能用声音聊：陪刷把回的话念出来、念完接着听；AI 对话里的念出来、自动念；语音朗读设置页。
// 服务器都是在本机起的假的，不联网、不花钱。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/aloud.dart';
import 'package:bili_helper/catfood.dart';
import 'package:bili_helper/pages/ai_chat_page.dart';
import 'package:bili_helper/pages/talk_page.dart';
import 'package:bili_helper/pages/talk_panel.dart';
import 'package:bili_helper/pages/voice_page.dart';
import 'package:bili_helper/media.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/speaker.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/talk.dart';
import 'package:bili_helper/talk_cfg.dart';
import 'package:bili_helper/talk_host.dart';
import 'package:bili_helper/talk_voice.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/voice_cfg.dart';
import 'package:bili_helper/voice_out.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一段响的 / 安静的声音
Uint8List tone(int ms, int amp, [int rate = 16000]) {
  final n = rate * ms ~/ 1000;
  final d = ByteData(n * 2);
  for (var i = 0; i < n; i++) {
    d.setInt16(i * 2, i.isEven ? amp : -amp, Endian.little);
  }
  return d.buffer.asUint8List();
}

/// 假机器。[sys] = 有没有自带的朗读（电脑上没有）
class Fake extends TalkHost {
  Fake({this.sys = true});
  final bool sys;
  final said = <String>[];
  final played = <(int, int)>[];
  int stops = 0, sayStops = 0, mics = 0;
  bool micOn = false, talking = false;
  void Function(Uint8List)? pcm;
  final vms = <TalkVm>[];

  /// 放出来以后还要多久才放完，测试自己拨
  int leftMs = 0;

  @override
  Future<TalkShot> look(int side, {int max = 0}) =>
      throw const TalkFail('这里不看屏幕');
  @override
  Future<void> micOpen(
    int rate, {
    bool echo = false,
    bool hush = true,
    required void Function(Uint8List pcm) onPcm,
  }) async {
    mics++;
    micOn = true;
    pcm = onPcm;
  }

  @override
  Future<void> micClose() async {
    micOn = false;
    pcm = null;
  }

  @override
  Future<void> play(Uint8List pcm, int rate) async {
    played.add((pcm.length, rate));
  }

  @override
  Future<void> playStop() async {
    stops++;
    leftMs = 0;
  }

  @override
  Future<int> playLeft() async => leftMs;
  @override
  Future<void> say(String text) async => said.add(text);
  @override
  Future<void> sayStop() async {
    sayStops++;
    talking = false;
  }

  @override
  Future<bool> saying() async => talking;
  @override
  bool get canSay => sys;
  @override
  void show(TalkVm vm) =>
      vms.add(TalkVm.fromJson(jsonDecode(jsonEncode(vm.toJson())) as Map));

  /// 说一句，再停一会儿
  void speak() {
    for (var i = 0; i < 4; i++) {
      pcm?.call(tone(100, 20));
    }
    for (var i = 0; i < 8; i++) {
      pcm?.call(tone(100, 9000));
    }
    for (var i = 0; i < 16; i++) {
      pcm?.call(tone(100, 20));
    }
  }
}

/// 假服务器：聊天、听写、文字转语音都在这
class Api {
  late HttpServer s;
  List<String> reply = ['这道题先求导。', '再看正负就行了。'];
  String heard = '这题怎么做';

  /// 要念的字
  final tts = <String>[];
  int chats = 0, ttsCode = 200;
  Completer<void>? ttsGate;
  String get base => 'http://127.0.0.1:${s.port}/v1';

  Future<void> start() async {
    s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((r) async {
      final b = await r.fold<List<int>>([], (a, e) => a..addAll(e));
      final w = r.response;
      try {
        if (r.uri.path.endsWith('/audio/transcriptions')) {
          w.headers.contentType = ContentType.json;
          w.write(jsonEncode({'text': heard}));
        } else if (r.uri.path.endsWith('/audio/speech')) {
          tts.add('${(jsonDecode(utf8.decode(b)) as Map)['input']}');
          await ttsGate?.future;
          w.statusCode = ttsCode;
          ttsCode == 200
              ? w.add(wavOf(tone(200, 3000, 22050), 22050))
              : w.write('{"error":{"message":"bad key"}}');
        } else {
          chats++;
          w.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          for (final t in reply) {
            w.write(
              'data: ${jsonEncode({
                'choices': [
                  {
                    'delta': {'content': t},
                  },
                ],
              })}\n\n',
            );
          }
          w.write('data: [DONE]\n\n');
        }
        await w.close();
      } catch (_) {
        // 那头取消了
      }
    });
  }
}

/// 假喇叭
class Mouth extends VoiceSink {
  final played = <int>[];
  int stops = 0, leftMs = 0;
  @override
  Future<void> play(Uint8List pcm, int rate) async => played.add(pcm.length);
  @override
  Future<void> stop() async {
    stops++;
    leftMs = 0;
  }

  @override
  Future<int> left() async => leftMs;
}

Future<void> until(bool Function() f, [String why = '']) async {
  for (var i = 0; i < 500; i++) {
    if (f()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('等了 5 秒也没等到：$why');
}

Future<void> nap(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var sysTts = false;

  /// 歌在不在放、被停过几次、接着放过几次
  var song = false;
  var paused = 0, resumed = 0;

  setUp(() async {
    sysTts = false;
    song = false;
    paused = resumed = 0;
    SongHush.playing = () => song;
    SongHush.pause = () async {
      song = false;
      paused++;
    };
    SongHush.resume = () async {
      song = true;
      resumed++;
    };
    m.setMockMethodCallHandler(
      const MethodChannel('bili_helper/files'),
      (c) async => switch (c.method) {
        'ttsStatus' => {'ok': sysTts, 'zh': sysTts},
        'secureOk' => true,
        'encrypt' || 'decrypt' =>
          (c.arguments as Map)['data'].toString().split('').reversed.join(),
        _ => null,
      },
    );
    m.setMockMethodCallHandler(TalkCtl.ch, (c) async => null);
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await TalkCfg.load();
    await VoiceSet.load();
    CatFood.on = false;
    AiConfig.current = AiConfig();
  });
  tearDown(() {
    Aloud.I
      ..stop()
      ..make = null
      ..sink = mouthHere;
    m.setMockMethodCallHandler(TalkCtl.ch, null);
    AiConfig.current = AiConfig();
    Plat.desktop = false;
  });

  /// 填一家文字转语音
  Future<void> voice(String base) => VoiceSet.save(
    VoiceChoice(
      same: false,
      maker: 'openai',
      base: base,
      key: 'k',
      model: 'my-tts',
      voice: 'v',
    ),
  );

  group('陪刷', () {
    late Api api;
    late Fake h;
    late Talk t;
    HttpOverrides? net;

    Future<void> begin({bool sys = true, bool tts = true}) async {
      AiConfig.current = AiConfig(base: api.base, key: 'k', model: 'chat');
      if (tts) await voice(api.base);
      h = Fake(sys: sys);
      t = Talk.test()..start(h);
    }

    setUp(() async {
      net = HttpOverrides.current;
      HttpOverrides.global = null; // 要真连本机的假服务器
      api = Api();
      await api.start();
      Talk.loopGap = const Duration(milliseconds: 20);
      Talk.blankWait = const Duration(seconds: 8);
    });
    tearDown(() async {
      await t.stop();
      TalkCfg.earSet = SideModel();
      await api.s.close(force: true);
      HttpOverrides.global = net;
    });

    test('填了语音模型：声音从它来，不用系统的；采样率原样给喇叭', () async {
      await begin();
      await TalkCfg.setSay(true);
      await t.send('讲讲');
      expect(api.tts.join(), allOf(contains('先求导'), contains('再看正负')));
      expect(h.played, isNotEmpty);
      expect(h.played.every((p) => p.$2 == 22050), isTrue);
      expect(h.said, isEmpty);
      expect(t.phase, TalkPhase.idle);
    });

    test('没填：还用系统的，念着的时候面板写着在说', () async {
      await begin(tts: false);
      await TalkCfg.setSay(true);
      h.talking = true;
      final f = t.send('讲讲');
      await until(() => t.phase == TalkPhase.speaking, '在说');
      expect(h.said.join(), contains('先求导'));
      expect(h.played, isEmpty);
      h.talking = false;
      await f;
      expect(t.phase, TalkPhase.idle);
    });

    test('电脑没有自带的：填了就能念，没填点开会说去哪儿填', () async {
      await begin(sys: false, tts: false);
      expect(t.vm().canSay, isFalse);
      await t.act('say', true);
      expect(t.lines.last.text, contains('语音朗读'));
      await voice(api.base);
      expect(t.vm().canSay, isTrue);
      await t.send('讲讲');
      expect(h.played, isNotEmpty);
    });

    test('念到一半点停：马上闭嘴，后面的不再出声', () async {
      await begin();
      await TalkCfg.setSay(true);
      h.leftMs = 60000;
      unawaited(t.send('讲讲'));
      await until(
        () => t.phase == TalkPhase.speaking && h.played.isNotEmpty,
        '在说',
      );
      expect(t.vm().busy, isTrue);
      final s = h.stops;
      await t.halt();
      expect(h.stops, greaterThan(s));
      expect(t.phase, TalkPhase.idle);
      final n = h.played.length;
      await nap(200);
      expect(h.played.length, n);
    });

    test('还在合成就点停：合成好了也不放', () async {
      await begin();
      await TalkCfg.setSay(true);
      api.ttsGate = Completer();
      unawaited(t.send('讲讲'));
      await until(() => api.tts.isNotEmpty, '去合成了');
      await t.halt();
      api.ttsGate!.complete();
      await nap(200);
      expect(h.played, isEmpty);
    });

    test('它在说，你又问一句：先闭嘴再回', () async {
      await begin();
      await TalkCfg.setSay(true);
      h.leftMs = 60000;
      unawaited(t.send('一'));
      await until(() => t.phase == TalkPhase.speaking, '在说');
      final s = h.stops;
      await t.send('二');
      expect(h.stops, greaterThan(s));
      expect(t.lines.where((l) => l.who == 'ai'), hasLength(2));
    });

    test('关了念出来：正说着的停下，接着听也跟着关', () async {
      await begin();
      await t.act('loop', true);
      expect((TalkCfg.say, TalkCfg.loop), (true, true));
      h.leftMs = 60000;
      unawaited(t.send('讲讲'));
      await until(() => t.phase == TalkPhase.speaking, '在说');
      await t.act('say', false);
      expect(t.phase, TalkPhase.idle);
      expect(TalkCfg.loop, isFalse);
    });

    test('合成不了：面板上说一次，字照样都在', () async {
      await begin();
      await TalkCfg.setSay(true);
      api.ttsCode = 401;
      await t.send('讲讲');
      final e = t.lines.where((l) => l.who == 'err').toList();
      expect(e, hasLength(1));
      expect(e.single.text, startsWith('没念出来'));
      expect(t.lines.firstWhere((l) => l.who == 'ai').text, '这道题先求导。再看正负就行了。');
      expect(t.phase, TalkPhase.idle);
    });

    test('自动看屏自己接的话也走语音模型', () async {
      await begin();
      await TalkCfg.setSay(true);
      t.chime('这个转场绝了。');
      await until(() => h.played.isNotEmpty, '念了');
      expect(api.tts.single, contains('转场绝了'));
      expect(h.said, isEmpty);
      await until(() => t.phase == TalkPhase.idle, '念完');
    });

    test('正在听歌：念的时候歌停着，念完接着放', () async {
      await begin();
      await TalkCfg.setSay(true);
      song = true;
      h.leftMs = 60000;
      final f = t.send('讲讲');
      await until(() => t.phase == TalkPhase.speaking, '在说');
      expect((song, paused), (false, 1));
      h.leftMs = 0;
      await f;
      await until(() => song, '歌接着放');
      expect(resumed, 1);
    });

    test('说完接着听：听 → 回 → 念 → 又开麦；没人说话两次就关掉', () async {
      await begin();
      TalkCfg.earSet = SideModel(model: 'my-asr');
      await TalkCfg.setLoop(true);
      unawaited(t.mic());
      await until(() => h.micOn, '第一次开麦');
      expect(t.vm().mic, isTrue, reason: '开着麦一定要看得见');
      h.speak();
      await until(() => h.mics == 2 && h.micOn, '念完自己又开麦');
      expect(h.played, isNotEmpty);
      expect(t.vm().mic, isTrue);
      expect(t.lines.map((l) => l.who), ['me', 'ai']);

      // 第二轮接着来
      Talk.blankWait = const Duration(milliseconds: 60);
      h.speak();
      // 这之后两次都没人说话
      await until(() => h.mics == 4 && !h.micOn, '第三、四次');
      await until(() => t.lines.last.text.contains('麦克风先关了'), '说一声关了');
      await nap(150);
      expect(h.mics, 4);
      expect(h.micOn, isFalse);
      expect(t.phase, TalkPhase.idle);
      expect(api.chats, 2);
    });

    test('「AI 对话」要念了：这边正听着的关麦，正念着的闭嘴', () async {
      await begin();
      await TalkCfg.setSay(true);
      TalkCfg.earSet = SideModel(
        same: false,
        base: api.base,
        key: 'k',
        model: 'w',
      );
      unawaited(t.mic());
      await until(() => h.micOn);
      await t.makeWay();
      expect(h.micOn, isFalse);
      expect(t.phase, TalkPhase.idle);
      h.leftMs = 60000;
      unawaited(t.send('这题怎么做'));
      await until(() => t.phase == TalkPhase.speaking && h.played.isNotEmpty);
      await t.makeWay();
      expect(h.leftMs, 0);
      expect(t.phase, TalkPhase.idle);
    });

    test('它还在念就不开麦，免得听到自己', () async {
      await begin();
      TalkCfg.earSet = SideModel(model: 'my-asr');
      await TalkCfg.setLoop(true);
      unawaited(t.mic());
      await until(() => h.micOn);
      h.leftMs = 60000;
      h.speak();
      await until(() => t.phase == TalkPhase.speaking, '在说');
      await nap(150);
      expect(h.mics, 1);
      h.leftMs = 0;
      await until(() => h.mics == 2, '念完才开');
    });

    test('念着的时候点停：不会再自己开麦', () async {
      await begin();
      TalkCfg.earSet = SideModel(model: 'my-asr');
      await TalkCfg.setLoop(true);
      unawaited(t.mic());
      await until(() => h.micOn);
      h.leftMs = 60000;
      h.speak();
      await until(() => t.phase == TalkPhase.speaking, '在说');
      await t.halt();
      await nap(200);
      expect(h.mics, 1);
    });

    test('自己按的「说完了」、打字问的、没开接着听：都不自己开麦', () async {
      await begin();
      TalkCfg.earSet = SideModel(model: 'my-asr');
      await TalkCfg.setLoop(true);
      await t.send('打字问的');
      unawaited(t.mic());
      await until(() => h.micOn);
      await t.mic(); // 一个字没说就按了说完
      await nap(150);
      expect(h.mics, 1);
      expect(t.lines.last.text, contains('没听清'));

      await TalkCfg.setLoop(false);
      unawaited(t.mic());
      await until(() => h.mics == 2 && h.micOn);
      h.speak();
      await until(() => t.lines.last.who == 'ai', '回了');
      await until(() => t.phase == TalkPhase.idle);
      await nap(150);
      expect(h.mics, 2);
    });
  });

  group('面板', () {
    Future<List<(String, Object?)>> panel(WidgetTester t, TalkVm v) async {
      final acts = <(String, Object?)>[];
      await t.pumpWidget(
        MaterialApp(
          theme: appTheme(Brightness.light),
          home: Center(
            child: SizedBox(
              width: 316,
              height: 440,
              child: TalkPanel(
                feed: TalkFeed()..set(v),
                onAct: (a, [b]) => acts.add((a, b)),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.byIcon(Icons.tune_rounded));
      await t.pump();
      return acts;
    }

    testWidgets('接着听的开关传得过去，也点得着', (t) async {
      final v = TalkVm.fromJson(
        jsonDecode(jsonEncode(const TalkVm(say: true, loop: true).toJson()))
            as Map,
      );
      expect(v.loop, isTrue);
      expect(v.lite(1, '').loop, isTrue);
      final acts = await panel(t, v);
      await t.tap(find.text('接着听'));
      await t.tap(find.text('念出来'));
      expect(acts, [('loop', false), ('say', false)]);
      expect(t.takeException(), isNull);
    });

    testWidgets('还没有能念的：念出来照样摆着', (t) async {
      final acts = await panel(t, const TalkVm(say: true, canSay: false));
      expect(find.text('接着听'), findsNothing);
      await t.tap(find.text('念出来'));
      expect(acts, [('say', true)]);
    });
  });

  group('AI 对话', () {
    late Mouth mouth;
    late List<String> made;

    setUp(() {
      mouth = Mouth();
      made = [];
      Aloud.I
        ..sink = (() => mouth)
        ..make = (s, {cancel}) async {
          made.add(s);
          return VoicePcm(Uint8List(960), 24000);
        };
      AiAgent.I.forgetAll();
    });
    tearDown(() => AiAgent.I.forgetAll());

    Widget app({bool on = true}) => MaterialApp(
      theme: appTheme(Brightness.light),
      home: TickerMode(
        enabled: on,
        child: Scaffold(
          body: AiChatView(
            uname: '秀猪',
            onSettings: () {},
            onPlus: () {},
            onMode: () {},
          ),
        ),
      ),
    );

    AiChat talked() {
      final c = AiChat('1', title: '导数')
        ..msgs.addAll([
          AiMsg('user', '讲讲导数'),
          AiMsg('assistant', '先求导，再看**符号**。'),
        ]);
      AiAgent.I.chats.add(c);
      return AiAgent.I.cur = c;
    }

    Future<void> go(WidgetTester t, [int n = 6]) async {
      for (var i = 0; i < n; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('点喇叭就念，再点就停；念完自己变回来', (t) async {
      sysTts = true;
      talked();
      await t.pumpWidget(app());
      await go(t);
      mouth.leftMs = 60000;
      await t.tap(find.byTooltip('念出来'));
      await go(t);
      expect(made.join(), contains('先求导'));
      expect(made.join(), isNot(contains('*')));
      expect(mouth.played, isNotEmpty);
      await t.tap(find.byTooltip('停'));
      await go(t);
      expect(mouth.stops, greaterThan(0));
      expect(find.byTooltip('念出来'), findsOneWidget);
      // 这次让它念完
      await t.tap(find.byTooltip('念出来'));
      await go(t, 10);
      expect(find.byTooltip('念出来'), findsOneWidget);
      expect(Aloud.I.on, isFalse);
      await t.pumpWidget(const SizedBox());
      await go(t);
    });

    testWidgets('什么都没有：带去语音朗读那页', (t) async {
      talked();
      await t.pumpWidget(app());
      await go(t);
      await t.tap(find.byTooltip('念出来'));
      await go(t, 10);
      expect(find.byType(VoicePage), findsOneWidget);
      expect(mouth.played, isEmpty);
      await t.pumpWidget(const SizedBox());
      await go(t, 30);
    });

    testWidgets('填好回来：刚才点的那条自己念出来，不用再点', (t) async {
      talked();
      await t.pumpWidget(app());
      await go(t);
      await t.tap(find.byTooltip('念出来'));
      await go(t, 10);
      expect(find.byType(VoicePage), findsOneWidget);
      await VoiceSet.save(VoiceChoice(same: false, maker: 'zhipu', key: 'k'));
      await t.binding.handlePopRoute();
      await go(t, 10);
      expect(find.byType(VoicePage), findsNothing);
      expect(made.join(), contains('先求导'));
      await t.pumpWidget(const SizedBox());
      await go(t, 30);
    });

    testWidgets('切到别的页面、换个对话：闭嘴', (t) async {
      sysTts = true;
      talked();
      await t.pumpWidget(app());
      await go(t);
      mouth.leftMs = 60000;
      await t.tap(find.byTooltip('念出来'));
      await go(t);
      expect(Aloud.I.on, isTrue);
      await t.pumpWidget(app(on: false));
      await go(t, 2);
      expect(Aloud.I.on, isFalse);

      await t.pumpWidget(app());
      await go(t);
      mouth.leftMs = 60000;
      await t.tap(find.byTooltip('念出来'));
      await go(t);
      expect(Aloud.I.on, isTrue);
      AiAgent.I.newChat();
      await go(t, 2);
      expect(Aloud.I.on, isFalse);
      await t.pumpWidget(const SizedBox());
      await go(t);
    });

    testWidgets('自动念：开关记得住，开着时写到哪儿念到哪儿，用工具也接得上', (t) async {
      sysTts = true;
      final c = talked();
      await t.pumpWidget(app());
      await go(t);
      await t.tap(find.byKey(const ValueKey('autoSay')));
      await go(t);
      expect(Aloud.I.auto, isTrue);
      expect(Store.I.flag(Aloud.key, false), isTrue);

      final ag = AiAgent.I;
      final run = ag.runs[c] = AiRun();
      c.msgs.add(AiMsg('user', '再讲一个'));
      ag.notifyListeners();
      await go(t, 2);
      final a = AiMsg('assistant', '好的秀猪等一下，我先去查一下资料');
      c.msgs.add(a);
      ag.notifyListeners();
      await go(t, 2);
      expect(made.join(), contains('秀猪等一下'), reason: '没写完就该开始念了');
      expect(made.join(), isNot(contains('先求导')), reason: '老的不念');
      // 写完时换成定稿，接着用了工具
      c.msgs[c.msgs.length - 1] = AiMsg(
        'assistant',
        '好的秀猪等一下，我先去查一下资料',
        calls: [const AiCall('1', 'find_up', {})],
      );
      ag.notifyListeners();
      await go(t, 10);
      expect(made.join(), contains('查一下资料'), reason: '工具要跑很久，最后半句别压着');
      c.msgs.add(AiMsg('tool', '查到了一堆', callId: '1', name: 'find_up'));
      ag.notifyListeners();
      // 压缩上下文会在前面插一行，位置挪了也不能念第二遍
      c.msgs.insert(1, AiMsg('note', ''));
      ag.notifyListeners();
      await go(t, 2);
      final b = AiMsg('assistant', '查到了，最大值是三。');
      c.msgs.add(b);
      ag.runs.remove(c);
      ag.notifyListeners();
      await go(t, 8);
      final all = made.join();
      expect(all, contains('最大值是三'));
      expect(all, isNot(contains('查到了一堆')));
      expect('查一下资料'.allMatches(all), hasLength(1));
      expect(Aloud.I.following(run), isFalse);
      expect(Aloud.I.on, isFalse);

      // 关了就不念
      await t.tap(find.byKey(const ValueKey('autoSay')));
      await go(t);
      made.clear();
      ag.runs[c] = AiRun();
      c.msgs.add(AiMsg('user', '还有吗'));
      ag.notifyListeners();
      c.msgs.add(AiMsg('assistant', '没有了。'));
      ag.runs.remove(c);
      ag.notifyListeners();
      await go(t);
      expect(made, isEmpty);
      await t.pumpWidget(const SizedBox());
      await go(t, 30);
    });

    testWidgets('又发一句：上一句马上停', (t) async {
      sysTts = true;
      final c = talked();
      await t.pumpWidget(app());
      await go(t);
      mouth.leftMs = 60000;
      await t.tap(find.byTooltip('念出来'));
      await go(t);
      expect(Aloud.I.on, isTrue);
      AiAgent.I.runs[c] = AiRun();
      c.msgs.add(AiMsg('user', '等等'));
      AiAgent.I.notifyListeners();
      await go(t, 2);
      expect(Aloud.I.on, isFalse);
      AiAgent.I.runs.remove(c);
      await t.pumpWidget(const SizedBox());
      await go(t);
    });
  });

  test('说到一半才响起来的歌也停一下；用户又自己点开的不抢', () async {
    final s = PcmSink(
      play: (_, _) async {},
      stop: () async {},
      left: () async => 0,
    );
    SongHush.hold();
    song = true;
    await s.play(Uint8List(480), 24000);
    expect((song, paused), (false, 1));
    song = true;
    await s.play(Uint8List(480), 24000);
    expect((song, paused), (true, 1));
    SongHush.release();
    await nap(1300);
    expect(resumed, 0, reason: '本来就在放，不用再点一次');
  });

  test('念的时候点开视频、AI 按暂停、定时到点：念完歌不再自己响', () async {
    song = true;
    SongHush.hold();
    expect((song, paused), (false, 1));
    await AudioHub.I.halt();
    SongHush.release();
    await nap(1300);
    expect(resumed, 0);
    // 念完、还没接着放的那一下空当里喊停，也算
    song = true;
    SongHush.hold();
    SongHush.release();
    await AudioHub.I.halt();
    await nap(1300);
    expect(resumed, 0);
  });

  test('喇叭一直说没放完：到点就当放完了，不会卡住', () async {
    final s = PcmSink(
      play: (_, _) async {},
      stop: () async {},
      left: () async => 99999,
    );
    expect(await s.left(), 0, reason: '什么都没放过');
    await s.play(Uint8List(4800), 24000); // 0.1 秒
    expect(await s.left(), inInclusiveRange(1, 700));
    await nap(750);
    expect(await s.left(), 0);
  });

  group('设置', () {
    Future<void> page(
      WidgetTester t,
      Widget w, {
      Size size = const Size(392, 3600),
      double text = 1,
      Brightness b = Brightness.light,
      GlobalKey<NavigatorState>? nav,
    }) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      t.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpWidget(
        MaterialApp(navigatorKey: nav, theme: appTheme(b), home: w),
      );
      await t.pump();
      await t.pump();
    }

    testWidgets('换一家：推荐的模型摆好，填过的 Key 换回来还在；试听时存下来，缺什么说什么', (t) async {
      AiConfig.current = AiConfig(
        base: 'https://api.deepseek.com/v1',
        key: 'chat-key',
        model: 'deepseek-chat',
      );
      final nav = GlobalKey<NavigatorState>();
      await page(t, const SizedBox(), nav: nav);
      unawaited(
        nav.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => const VoicePage()),
        ),
      );
      await t.pumpAndSettle();
      // DeepSeek 没有语音，一进来就是单独填
      expect(find.byKey(const ValueKey('voiceKey')), findsOneWidget);
      await t.tap(find.text('硅基流动'));
      await t.pump();
      final model = VoiceSet.makerOf('siliconflow').models.first;
      expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('voiceModel')))
            .controller!
            .text,
        model,
      );
      await t.tap(find.text('试听'));
      await t.pumpAndSettle();
      expect(
        t.widget<SelectableText>(find.byKey(const ValueKey('voiceMsg'))).data,
        allOf(startsWith('✗'), contains('Key')),
      );
      await t.enterText(find.byKey(const ValueKey('voiceKey')), 'sk-mine');
      await t.tap(find.text('通义千问'));
      await t.pump();
      await t.tap(find.text('硅基流动'));
      await t.pump();
      expect(
        t
            .widget<TextField>(find.byKey(const ValueKey('voiceKey')))
            .controller!
            .text,
        'sk-mine',
      );
      // 没点试听就走，也得存下来
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byType(VoicePage), findsNothing);
      expect(VoiceOut.ready, isTrue);
      expect(VoiceOut.label, contains(model));
      expect(Store.I.str('voiceCfg'), isNot(contains('sk-mine')));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('海螺：什么都没填时摆的就是它，国内、国际一点就换，走到哪边写着哪边', (t) async {
      AiConfig.current = AiConfig(
        base: 'https://api.deepseek.com/v1',
        key: 'chat-key',
        model: 'deepseek-chat',
      );
      final nav = GlobalKey<NavigatorState>();
      await page(t, const SizedBox(), nav: nav);
      unawaited(
        nav.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => const VoicePage()),
        ),
      );
      await t.pumpAndSettle();
      final base = t
          .widget<TextField>(find.byKey(const ValueKey('voiceBase')))
          .controller!;
      expect(find.textContaining('platform.minimax.cn'), findsOneWidget);
      await t.tap(find.text('国际'));
      await t.pump();
      expect(base.text, 'https://api.minimax.io/v1');
      expect(find.textContaining('platform.minimax.io'), findsOneWidget);
      await t.tap(find.text('国内'));
      await t.pump();
      expect(base.text, '');
      await t.tap(find.text('国际'));
      await t.enterText(find.byKey(const ValueKey('voiceKey')), 'mm-key');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      final u = VoiceSet.use!;
      expect(
        (u.maker.id, u.base, u.key, u.model),
        ('minimax', 'https://api.minimax.io/v1', 'mm-key', 'speech-2.8-turbo'),
      );
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('小屏、大字、深色，都不溢出', (t) async {
      for (final (w, x, b) in [
        (320.0, 2.0, Brightness.light),
        (320.0, 1.0, Brightness.dark),
        (1200.0, 1.3, Brightness.light),
      ]) {
        for (final maker in voiceMakers) {
          await VoiceSet.save(VoiceChoice(same: false, maker: maker.id));
          await page(t, const VoicePage(), size: Size(w, 9000), text: x, b: b);
          expect(t.takeException(), isNull, reason: '${maker.name} $w 字 $x');
          final more = find.textContaining('还有 ');
          if (more.evaluate().isNotEmpty) {
            await t.tap(more.first);
            await t.pump();
            expect(t.takeException(), isNull, reason: '${maker.name} 展开');
          }
          await t.pumpWidget(const SizedBox());
        }
      }
    });

    testWidgets('AI 模型、陪刷两页都有入口，写着现在用谁', (t) async {
      AiConfig.current = AiConfig(base: 'http://x/v1', key: 'k', model: 'm');
      await voice('http://y/v1');
      await page(
        t,
        const AiSettingsPage(),
        size: const Size(320, 3600),
        text: 1.6,
      );
      expect(t.takeException(), isNull);
      expect(find.textContaining('my-tts'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('aiVoice')));
      await t.pumpAndSettle();
      expect(find.byType(VoicePage), findsOneWidget);
      await t.pumpWidget(const SizedBox());

      Plat.desktop = true;
      await page(t, const TalkPage(), size: const Size(900, 4200));
      expect(t.takeException(), isNull);
      expect(find.byKey(const ValueKey('talkVoice')), findsOneWidget);
      expect(find.text('把回的话念出来'), findsOneWidget);
      await t.tap(find.text('说完接着听'));
      await t.pump();
      await t.pump();
      expect((TalkCfg.say, TalkCfg.loop), (true, true));
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
    });
  });
}
