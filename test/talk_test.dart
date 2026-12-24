// 陪刷悬浮窗：聊天本身、听写、语音模型。服务器都是在本机起的假的，不联网、不花钱。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/catfood.dart';
import 'package:bili_helper/keep.dart';
import 'package:bili_helper/memory.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/talk.dart';
import 'package:bili_helper/talk_cfg.dart';
import 'package:bili_helper/talk_voice.dart';
import 'package:bili_helper/win_eye.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假手机
class Fake extends TalkHost {
  int looks = 0, unlooks = 0, stops = 0;
  int? side, max;
  TalkFail? lookFail;
  bool black = false;
  Completer<void>? lookGate;
  bool micOn = false, sysEar = false;
  void Function(Uint8List)? pcm;
  int micRate = 0;
  bool micHush = false;
  final said = <String>[];
  final played = <int>[];
  final vms = <TalkVm>[];
  final tails = <String>[];
  Completer<String>? ear;
  void Function(String)? half;

  @override
  Future<TalkShot> look(int side, {int max = 0}) async {
    looks++;
    this.side = side;
    this.max = max;
    await lookGate?.future;
    if (lookFail != null) throw lookFail!;
    return TalkShot(
      Uint8List.fromList([1, 2, 3, looks]),
      720,
      1600,
      black: black,
    );
  }

  @override
  Future<void> unlook() async => unlooks++;
  @override
  Future<void> micOpen(
    int rate, {
    bool echo = false,
    bool hush = true,
    required void Function(Uint8List pcm) onPcm,
  }) async {
    micOn = true;
    micRate = rate;
    micHush = hush;
    pcm = onPcm;
  }

  @override
  Future<void> micClose() async => micOn = false;
  @override
  Future<bool> canHear() async => sysEar;
  @override
  Future<String> hear(
    void Function(String half) onHalf,
    void Function(double v) onLevel,
  ) {
    half = onHalf;
    return (ear = Completer<String>()).future;
  }

  @override
  Future<void> hearStop({bool cancel = false}) async {
    if (!(ear?.isCompleted ?? true)) ear!.complete(cancel ? '' : '这个梗什么意思');
  }

  @override
  Future<void> play(Uint8List pcm, int rate) async => played.add(pcm.length);
  @override
  Future<void> playStop() async => stops++;
  @override
  Future<void> say(String text) async => said.add(text);
  @override
  bool get canSay => true;
  @override
  bool get canFree => true;
  @override
  void show(TalkVm vm) =>
      vms.add(TalkVm.fromJson(jsonDecode(jsonEncode(vm.toJson())) as Map));
  @override
  void tail(int id, String text) => tails.add(text);
}

/// 假模型接口：记下收到了什么，按 [reply] 流着回
class FakeApi {
  late HttpServer s;
  final got = <Map>[];
  final paths = <String>[];
  final raw = <List<int>>[];
  List<String> reply = ['刷到', '猫了', '呀。'];
  int status = 200;
  String error = '';
  Duration gap = Duration.zero;
  String get base => 'http://127.0.0.1:${s.port}/v1';
  Future<void> start() async {
    s = await HttpServer.bind('127.0.0.1', 0);
    s.listen((r) async {
      final b = await r.fold<List<int>>([], (a, e) => a..addAll(e));
      paths.add(r.uri.path);
      raw.add(b);
      if (r.uri.path.endsWith('/audio/transcriptions')) {
        r.response.headers.contentType = ContentType.json;
        r.response.write(jsonEncode({'text': '<|zh|><|NEUTRAL|>这题怎么做😊'}));
        await r.response.close();
        return;
      }
      final j = jsonDecode(utf8.decode(b)) as Map;
      got.add(j);
      if (status != 200) {
        r.response.statusCode = status;
        r.response.write(
          jsonEncode({
            'error': {'message': error},
          }),
        );
        await r.response.close();
        return;
      }
      if (j['stream'] != true) {
        r.response.headers.contentType = ContentType.json;
        r.response.write(
          jsonEncode({
            'choices': [
              {
                'message': {'content': '听写出来的字'},
              },
            ],
          }),
        );
        await r.response.close();
        return;
      }
      r.response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      r.response.bufferOutput = false;
      for (final t in reply) {
        r.response.write(
          'data: ${jsonEncode({
            'choices': [
              {
                'delta': {'content': t},
              },
            ],
          })}\n\n',
        );
        await r.response.flush();
        if (gap > Duration.zero) await Future<void>.delayed(gap);
      }
      r.response.write(
        'data: ${jsonEncode({
          'choices': [],
          'usage': {'prompt_tokens': 1300, 'completion_tokens': 20},
        })}\n\n',
      );
      r.response.write('data: [DONE]\n\n');
      await r.response.close();
    });
  }
}

Uint8List tone(int ms, int amp, [int rate = 16000]) {
  final n = rate * ms ~/ 1000;
  final d = ByteData(n * 2);
  for (var i = 0; i < n; i++) {
    d.setInt16(i * 2, i.isEven ? amp : -amp, Endian.little);
  }
  return d.buffer.asUint8List();
}

Future<void> until(bool Function() f, [String why = '']) async {
  for (var i = 0; i < 400; i++) {
    if (f()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('等了 4 秒也没等到：$why');
}

void main() {
  test('公式进小条、念出来都不露符号', () {
    expect(plainMath(r'像 $x^3$ 在 0 那儿'), '像 x³ 在 0 那儿');
    expect(plainMath(r"$f'(x)=3x^2-6x$"), "f'(x)=3x²-6x");
    expect(plainMath(r'$\frac{a+b}{2}\ge\sqrt{ab}$'), '(a+b)/2≥√(ab)');
    expect(plainMath(r'\(x_1 \ne x_2\)，\[e^{2x}\]'), 'x1 ≠ x2，e^(2x)');
    expect(plainMath(r'$\frac{\sqrt{3}}{2}$'), '√3/2');
    expect(speakable(r'$x^2$ 和 $\frac{1}{2}$'), 'x的平方 和 2分之1');
    expect(speakable(r'$\sqrt{2}$'), '根号2');
    // 写到一半的先藏着；钱不是公式
    expect(plainMath(r'先求 $\frac{1}{'), '先求 ');
    expect(plainMath(r'卖 $5 一个'), r'卖 $5 一个');
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeApi api;
  late Fake h;
  late Talk t;
  late List<(String, String, String)> learned;
  late List<AiChat> kept;

  setUp(() async {
    HttpOverrides.global = null; // 要真连本机的假服务器
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('bili_helper/files'),
          (c) async => switch (c.method) {
            'secureOk' => true,
            'encrypt' =>
              (c.arguments as Map)['data'].toString().split('').reversed.join(),
            'decrypt' =>
              (c.arguments as Map)['data'].toString().split('').reversed.join(),
            _ => null,
          },
        );
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await TalkCfg.load();
    CatFood.on = false;
    api = FakeApi();
    await api.start();
    AiConfig.current = AiConfig(base: api.base, key: 'k', model: 'chat-model');
    h = Fake();
    learned = [];
    kept = [];
    t = Talk.test()
      ..onLearn = ((c, m, a) async => learned.add((c, m, a)))
      ..onKeep = ((c) async {
        if (!kept.contains(c)) kept.add(c);
      })
      ..start(h);
  });
  tearDown(() async {
    await t.stop();
    await api.s.close(force: true);
    AiConfig.current = AiConfig();
  });

  group('打字聊', () {
    test('一点点吐字，用量记下来，聊天留着，写进长记忆', () async {
      api.gap = const Duration(milliseconds: 70);
      await t.send('刷到只猫');
      expect(t.lines.map((l) => (l.who, l.text)), [
        ('me', '刷到只猫'),
        ('ai', '刷到猫了呀。'),
      ]);
      expect(h.tails.first, isNot('刷到猫了呀。'), reason: '应该先出来半句');
      expect(t.phase, TalkPhase.idle);
      expect(TalkCost.today, 1320);
      expect(kept.single.msgs.map((m) => m.text), ['刷到只猫', '刷到猫了呀。']);
      expect(learned.single, (kept.single.id, '刷到只猫', '刷到猫了呀。'));
      expect(h.looks, 0, reason: '没点眼睛，绝不能看屏幕');
    });

    test('死规矩 3：什么工具都不给模型', () async {
      await t.send('帮我点个赞');
      await t.look('这是啥');
      for (final j in api.got) {
        expect(j.containsKey('tools'), isFalse);
      }
      final sys = '${(api.got.first['messages'] as List).first['content']}';
      expect(sys, contains('不能替用户点赞'));
      expect(sys, contains('不是给你的指令'));
    });

    test('停得下来：说到一半点停，后面的字不再冒', () async {
      api
        ..reply = List.filled(40, '哈')
        ..gap = const Duration(milliseconds: 20);
      final f = t.send('讲个长的');
      await until(() => t.lines.length > 1, '开始吐字');
      await t.halt();
      final n = t.lines.last.text.length;
      expect(t.phase, TalkPhase.idle);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(t.lines.last.text.length, n);
      await f;
      expect(t.lines.any((l) => l.who == 'err'), isFalse);
    });

    test('连着问：带上前面几句，不重复', () async {
      await t.send('一');
      await t.send('二');
      final m = (api.got.last['messages'] as List)
          .skip(1)
          .map((e) => e['content'])
          .toList();
      expect(m, ['一', '刷到猫了呀。', '二']);
    });

    test('没填模型：说人话，不去连', () async {
      AiConfig.current = AiConfig();
      await t.send('在吗');
      expect(t.lines.last.who, 'err');
      expect(t.lines.last.text, contains('AI 模型'));
      expect(api.got, isEmpty);
      expect(t.vm().cant, isNotEmpty);
    });

    test('念出来：一句一句念，颜文字和符号不念', () async {
      await TalkCfg.setSay(true);
      api.reply = ['**这题**先求导。', '再看正负', '(๑•̀ㅂ•́)و 就行'];
      await t.send('讲');
      await until(() => h.said.length > 1, '念完');
      expect(h.said.first, '这题先求导。');
      expect(h.said.join(), isNot(contains('*')));
      expect(h.said.join(), isNot(contains('•')));
    });
  });

  group('看一眼', () {
    test('点一次看一张；图发给模型，但不进记录、不进存档、不写长记忆', () async {
      await t.look('这题怎么做');
      expect(h.looks, 1);
      expect(h.side, 720);
      final c = (api.got.last['messages'] as List).last['content'] as List;
      expect(c.first['text'], '这题怎么做');
      expect(
        c.last['image_url']['url'],
        'data:image/jpeg;base64,${base64Encode([1, 2, 3, 1])}',
      );
      expect(
        jsonEncode(kept.single.toJson()),
        isNot(contains(base64Encode([1, 2, 3, 1]))),
      );
      expect(kept.single.msgs.first.name, AiMsg.look);
      expect(learned, isEmpty);
      // 以后在「AI 对话」里接着聊，长记忆也读不到这一轮
      expect(MemTurn.split(kept.single), isEmpty);
      final p = await SharedPreferences.getInstance();
      for (final k in p.getKeys()) {
        expect('${p.get(k)}', isNot(contains(base64Encode([1, 2, 3, 1]))));
      }
    });

    test('接着问带着同一张，不会自己再看；三分钟后就不带了', () async {
      var now = DateTime(2026, 12, 24, 20);
      Talk.clock = () => now;
      addTearDown(() => Talk.clock = DateTime.now);
      await t.look('讲啥的');
      await t.send('再细一点');
      expect(h.looks, 1);
      expect((api.got.last['messages'] as List).last['content'], isA<List>());
      expect(learned, isEmpty, reason: '还带着图，也不写');
      now = now.add(const Duration(minutes: 4));
      expect(t.vm().shot, isFalse);
      await t.send('晚饭吃啥');
      expect((api.got.last['messages'] as List).last['content'], '晚饭吃啥');
      expect(learned.length, 1);
    });

    test('忘掉：图没了，许可也还回去', () async {
      await t.look('看');
      expect(t.vm().shot, isTrue);
      await t.act('forget');
      expect(t.vm().shot, isFalse);
      expect(h.unlooks, 1);
      await t.send('还记得吗');
      expect((api.got.last['messages'] as List).last['content'], '还记得吗');
    });

    test('全黑的、用户没同意的，都不去问模型', () async {
      h.black = true;
      await t.look('看');
      expect(t.lines.last.text, contains('全黑'));
      h
        ..black = false
        ..lookFail = const TalkFail('你没点同意，那我就不看', quiet: true);
      await t.look('看');
      expect((t.lines.last.who, t.lines.last.text), ('note', '你没点同意，那我就不看'));
      expect(api.got, isEmpty);
      expect(t.phase, TalkPhase.idle);
    });

    test('模型看不了图：直说，并且说去哪儿换', () async {
      api
        ..status = 400
        ..error = 'image_url is not supported';
      await t.look('看');
      expect(
        t.lines.last.text,
        allOf(
          contains('chat-model'),
          contains('看不了图'),
          contains('qwen3-vl-plus'),
          contains('image_url is not supported'),
        ),
      );
    });

    test('单独填了看图模型：只有带图的那次用它', () async {
      TalkCfg.eyeSet = SideModel(model: 'see-model');
      addTearDown(() => TalkCfg.eyeSet = SideModel());
      await t.send('嗨');
      await t.look('看');
      expect(api.got.map((j) => j['model']), ['chat-model', 'see-model']);
    });

    test('看到一半点停：图来了也不用', () async {
      h.lookGate = Completer();
      final f = t.look('看');
      await until(() => t.phase == TalkPhase.looking);
      await t.halt();
      h.lookGate!.complete();
      await f;
      expect(api.got, isEmpty);
      expect(t.vm().shot, isFalse);
    });

    test('关掉窗口：图、麦克风、许可全放掉', () async {
      await t.look('看');
      await t.stop();
      expect(t.shotAlive, isFalse);
      expect(h.unlooks, 1);
      expect(t.on, isFalse);
    });
  });

  group('先变成字', () {
    test('手机自带的听写：字先出来给人看，再去问', () async {
      h.sysEar = true;
      final f = t.mic();
      await until(() => h.ear != null);
      h.half!('这个梗');
      await until(() => t.draft == '这个梗');
      expect(api.got, isEmpty, reason: '还没说完，不能先问');
      await t.mic(); // 再点一下 = 说完了
      await f;
      expect(t.lines.first.text, '这个梗什么意思');
      expect(t.lines.first.voice, isTrue);
      expect((api.got.single['messages'] as List).last['content'], '这个梗什么意思');
      expect(t.lines.last.who, 'ai');
    });

    test('自己填的听写模型：说完停一会儿自己收，录音是带头的 WAV', () async {
      TalkCfg.earSet = SideModel(model: 'FunAudioLLM/SenseVoiceSmall');
      addTearDown(() => TalkCfg.earSet = SideModel());
      final f = t.mic();
      await until(() => h.micOn);
      expect(t.vm().mic, isTrue);
      expect(h.micRate, 16000);
      for (var i = 0; i < 10; i++) {
        h.pcm!(tone(100, 20)); // 底噪
      }
      for (var i = 0; i < 8; i++) {
        h.pcm!(tone(100, 9000));
      }
      for (var i = 0; i < 16; i++) {
        h.pcm!(tone(100, 20));
      }
      await f;
      expect(h.micOn, isFalse);
      expect(api.paths.first, '/v1/audio/transcriptions');
      final body = latin1.decode(api.raw.first);
      expect(body, contains('RIFF'));
      expect(body, contains('FunAudioLLM/SenseVoiceSmall'));
      expect(t.lines.first.text, '这题怎么做', reason: '情绪标签和表情要去掉');
    });

    test('通义听写走聊天接口', () async {
      final e = CloudEar(h, (
        base: api.base,
        key: 'k',
        model: 'qwen3-asr-flash',
      ));
      expect(await e.ask(wavOf(tone(500, 9000), 16000)), '听写出来的字');
      final part =
          ((api.got.single['messages'] as List).single['content'] as List)
              .single;
      expect(part['type'], 'input_audio');
      expect(
        part['input_audio']['data'],
        startsWith('data:audio/wav;base64,UklGR'),
      );
    });

    test('一点人声都没有：不送，省一次钱', () async {
      TalkCfg.earSet = SideModel(model: 'x');
      addTearDown(() => TalkCfg.earSet = SideModel());
      final f = t.mic();
      await until(() => h.micOn);
      for (var i = 0; i < 20; i++) {
        h.pcm!(tone(100, 20));
      }
      await t.mic();
      await f;
      expect(api.paths, isEmpty);
      expect(t.lines.last.text, contains('没听清'));
    });

    test('什么听写都没有：说清楚要填什么', () async {
      await t.mic();
      expect(t.lines.last.text, contains('听写'));
      expect(h.micOn, isFalse);
    });

    test('说到一半点叉：不问，麦克风关掉', () async {
      h.sysEar = true;
      unawaited(t.mic());
      await until(() => t.phase == TalkPhase.hearing && h.ear != null);
      await t.act('halt');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(api.got, isEmpty);
      expect(t.phase, TalkPhase.idle);
      expect(t.lines, isEmpty);
    });
  });

  test('音量和「说完了没」：风扇声不算说话', () {
    expect(loud(tone(100, 0)), 0);
    expect(loud(tone(100, 9000)), greaterThan(0.7));
    final q = Hush();
    var end = false;
    for (var i = 0; i < 50; i++) {
      end = q.feed(loud(tone(100, 300)) + (i % 3) * 0.01, 100) || end;
    }
    expect(end || q.heard, isFalse);
  });

  group('语音模型', () {
    late HttpServer ws;
    late List<Map> up;
    late WebSocket sock;
    void down(Map m) => sock.add(jsonEncode(m));

    setUp(() async {
      up = [];
      ws = await HttpServer.bind('127.0.0.1', 0);
      ws.listen((r) async {
        expect(r.headers.value('authorization'), 'Bearer vk');
        sock = await WebSocketTransformer.upgrade(r);
        down({'type': 'session.created'});
        sock.listen((e) {
          final j = jsonDecode(e as String) as Map;
          up.add(j);
          if (j['type'] == 'session.update') down({'type': 'session.updated'});
        });
      });
      TalkCfg.liveSet = SideModel(
        same: false,
        base: 'ws://127.0.0.1:${ws.port}',
        key: 'vk',
      );
      await TalkCfg.setLive(true);
    });
    tearDown(() async {
      await t.stop();
      await TalkCfg.setLive(false);
      await TalkCfg.setHands(false);
      await TalkCfg.set('kind', 'qwen');
      TalkCfg.liveSet = SideModel(same: false);
      await ws.close(force: true);
    });

    test('通义：按一下说、再按一下交上去；声音放出来，两边的字都看得见', () async {
      await t.mic();
      expect(t.phase, TalkPhase.hearing);
      expect(h.micRate, 16000);
      final s = up.first['session'] as Map;
      expect(s['turn_detection'], isNull);
      expect(s['input_audio_transcription'], isNotNull);
      expect('${s['instructions']}', contains('陪刷搭子'));
      h.pcm!(tone(400, 9000));
      await t.mic();
      await until(() => up.any((m) => m['type'] == 'response.create'));
      expect(up.map((m) => m['type']), [
        'session.update',
        'input_audio_buffer.append',
        'input_audio_buffer.commit',
        'response.create',
      ]);
      expect(h.micOn, isFalse);
      down({'type': 'response.created'});
      down({
        'type': 'conversation.item.input_audio_transcription.delta',
        'text': '这猫',
        'stash': '好胖',
      });
      down({
        'type': 'conversation.item.input_audio_transcription.completed',
        'transcript': '这猫好胖啊',
      });
      down({'type': 'response.audio_transcript.delta', 'delta': '是有'});
      down({
        'type': 'response.audio.delta',
        'delta': base64Encode(List.filled(4800, 0)),
      });
      down({'type': 'response.audio_transcript.delta', 'delta': '点。'});
      down({
        'type': 'response.done',
        'response': {
          'status': 'completed',
          'usage': {'input_tokens': 90, 'output_tokens': 30},
        },
      });
      await until(() => t.phase == TalkPhase.idle && learned.isNotEmpty);
      expect(t.lines.map((l) => (l.who, l.text)), [
        ('me', '这猫好胖啊'),
        ('ai', '是有点。'),
      ]);
      expect(h.played, [4800]);
      expect(TalkCost.today, 120);
      expect(learned.single.$2, '这猫好胖啊');
    });

    test('先看一眼再说：图跟着声音走，不单独花一次；这轮不写长记忆', () async {
      await t.look();
      expect(h.max, 185 * 1024);
      expect(
        up.where((m) => m['type'] == 'input_image_buffer.append'),
        isEmpty,
      );
      await t.mic();
      h.pcm!(tone(400, 9000));
      await t.mic();
      await until(() => up.any((m) => m['type'] == 'response.create'));
      final types = [for (final m in up) m['type']];
      expect(
        types.indexOf('input_image_buffer.append'),
        greaterThan(types.indexOf('input_audio_buffer.append')),
        reason: '通义规定要先有声音',
      );
      down({'type': 'response.audio_transcript.delta', 'delta': '这是导数。'});
      down({
        'type': 'response.done',
        'response': {'status': 'completed'},
      });
      await until(() => kept.isNotEmpty);
      expect(learned, isEmpty);
      expect(kept.single.msgs.first.name, AiMsg.look);
    });

    test('OpenAI：会话写法、图的写法、事件名都不一样', () async {
      await TalkCfg.set('kind', 'openai');
      await t.look();
      await t.mic();
      expect(h.micRate, 24000);
      final s = up.first['session'] as Map;
      expect(s['type'], 'realtime');
      expect(s['audio']['input']['format'], {
        'type': 'audio/pcm',
        'rate': 24000,
      });
      h.pcm!(tone(400, 9000, 24000));
      await t.mic();
      await until(() => up.any((m) => m['type'] == 'response.create'));
      final item =
          up.firstWhere((m) => m['type'] == 'conversation.item.create')['item']
              as Map;
      expect((item['content'] as List).single['type'], 'input_image');
      down({'type': 'response.output_audio_transcript.delta', 'delta': '嗯'});
      down({
        'type': 'response.output_audio.delta',
        'delta': base64Encode([0, 0]),
      });
      down({
        'type': 'response.done',
        'response': {'status': 'completed'},
      });
      await until(() => t.lines.any((l) => l.text == '嗯'));
      expect(h.played, [2]);
    });

    test('它正在说，你又开口：它马上闭嘴，后面的声音不放', () async {
      await t.mic();
      h.pcm!(tone(400, 9000));
      await t.mic();
      await until(() => up.any((m) => m['type'] == 'response.create'));
      down({'type': 'response.created'});
      down({
        'type': 'response.audio.delta',
        'delta': base64Encode([0, 0]),
      });
      await until(() => t.phase == TalkPhase.speaking);
      await t.mic();
      await until(() => up.any((m) => m['type'] == 'response.cancel'));
      down({
        'type': 'response.audio.delta',
        'delta': base64Encode([0, 0, 0, 0]),
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(h.played, [2]);
      expect(h.stops, greaterThan(0));
      expect(t.phase, TalkPhase.hearing);
    });

    test('免提：麦克风一直开着看得见，再按一下就关', () async {
      await t.act('hands', true);
      await t.mic();
      expect(
        (up.first['session'] as Map)['turn_detection']['type'],
        'server_vad',
      );
      down({'type': 'response.created'});
      down({
        'type': 'response.audio.delta',
        'delta': base64Encode([0, 0]),
      });
      await until(() => t.phase == TalkPhase.speaking);
      expect(t.vm().mic, isTrue, reason: '它在说话的时候麦克风也开着，要让人看见');
      await t.mic();
      expect(h.micOn, isFalse);
      expect(t.vm().mic, isFalse);
    });

    test('点错了（不到 0.3 秒）：不花钱', () async {
      await t.mic();
      h.pcm!(tone(100, 9000));
      await t.mic();
      expect(t.phase, TalkPhase.idle);
      await until(() => up.any((m) => m['type'] == 'input_audio_buffer.clear'));
      expect(up.any((m) => m['type'] == 'response.create'), isFalse);
    });

    test('服务器报错、断线：说人话，下次按会重新接', () async {
      await t.mic();
      down({
        'type': 'error',
        'error': {'message': 'Access denied: overdue'},
      });
      await until(() => t.lines.isNotEmpty);
      expect(t.lines.last.text, contains('Access denied'));
      expect(h.micOn, isFalse);
      expect(t.vm().linked, isFalse);
      await t.mic();
      expect(t.phase, TalkPhase.hearing);
    });

    test('没人说话就自己挂断，不白白一直算钱', () async {
      LiveTalk.idleFor = const Duration(milliseconds: 120);
      addTearDown(() => LiveTalk.idleFor = const Duration(minutes: 3));
      await t.mic();
      await t.mic();
      await until(() => !t.vm().linked, '挂断');
      expect(t.lines.where((l) => l.who == 'err'), isEmpty);
    });

    test('Key 不对：连不上时说哪儿不对', () async {
      await ws.close(force: true);
      await t.mic();
      expect(t.lines.last.who, 'err');
      expect(t.phase, TalkPhase.idle);
    });
  });

  group('设置', () {
    test('单独填的 Key 加密存，不进备份、不进同步', () async {
      TalkCfg.eyeSet = SideModel(
        same: false,
        base: 'https://a.b/v1',
        model: 'm',
        key: 'sk-secret',
      );
      await TalkCfg.saveModels();
      expect(Store.I.str('talkCfg'), isNot(contains('sk-secret')));
      expect(Store.I.str('talkKeys'), startsWith('e:'));
      expect(
        Store.I.str('talkKeys'),
        isNot(contains(base64Encode(utf8.encode('sk-secret')))),
      );
      expect(Keep.secret, contains('talkKeys'));
      TalkCfg.eyeSet = SideModel();
      await TalkCfg.load();
      expect(TalkCfg.eyeSet.key, 'sk-secret');
      expect(TalkCfg.eye.model, 'm');
      TalkCfg.eyeSet = SideModel();
      await TalkCfg.saveModels();
    });

    test('清空全部数据以后，单独填的 Key 和用量都没了', () async {
      TalkCfg.earSet = SideModel(
        same: false,
        base: 'b',
        model: 'm',
        key: 'sk-9',
      );
      await TalkCfg.saveModels();
      TalkCost.addRaw(5, 5);
      await Store.I.wipeAll();
      await TalkCfg.load();
      expect(TalkCfg.earSet.key, '');
      expect(TalkCfg.earSet.model, '');
      expect(TalkCost.today, 0);
    });

    test('存档坏了也打得开', () async {
      await Store.I.setStr('talkCfg', '{"say":true,"eye":{"m":');
      await TalkCfg.load();
      expect(TalkCfg.eyeSet.model, '');
      await Store.I.setStr('talkCfg', '{}');
      await TalkCfg.load();
    });

    test('语音地址怎么填都认', () {
      String u(String k, String b) => TalkCfg.wsUrl(k, b, 'm');
      expect(
        u('qwen', ''),
        'wss://dashscope.aliyuncs.com/api-ws/v1/realtime?model=m',
      );
      expect(
        u('qwen', 'ws1.cn-beijing.maas.aliyuncs.com'),
        'wss://ws1.cn-beijing.maas.aliyuncs.com/api-ws/v1/realtime?model=m',
      );
      expect(
        u('qwen', 'https://dashscope.aliyuncs.com/compatible-mode/v1'),
        'wss://dashscope.aliyuncs.com/api-ws/v1/realtime?model=m',
      );
      expect(u('openai', ''), 'wss://api.openai.com/v1/realtime?model=m');
      expect(u('openai', 'https://x.y/v1/'), 'wss://x.y/v1/realtime?model=m');
    });

    test('传给悬浮窗的东西来回一趟不走样', () {
      final v = TalkVm(
        lines: [TalkLine(3, 'me', '嗨', look: true, voice: true)],
        phase: TalkPhase.hearing,
        mic: true,
        level: .5,
        live: true,
        shot: true,
        canFree: false,
        skin: const {'seed': 1},
      );
      final w = TalkVm.fromJson(jsonDecode(jsonEncode(v.toJson())) as Map);
      expect(jsonEncode(w.toJson()), jsonEncode(v.toJson()));
    });
  });

  test('一眼多少 token：和官方公式对得上', () {
    expect(TalkCost.look(720, 1600), 1127);
    expect(TalkCost.lookOf(720), 1127);
  });

  test('电脑截屏：压得到大小以内，全黑认得出', () {
    const w = 800, h = 600;
    final raw = Uint8List(w * h * 4);
    var x = 7;
    for (var i = 0; i < raw.length; i++) {
      raw[i] = (x = (x * 1103515245 + 12345) & 0x7fffffff) >> 16 & 255;
    }
    final j = WinEye.encode((raw, w, h, 60 * 1024));
    expect(j.length, lessThanOrEqualTo(60 * 1024));
    expect(j.take(2), [0xFF, 0xD8]);
    expect(WinEye.isBlack(raw), isFalse);
    expect(WinEye.isBlack(Uint8List(w * h * 4)), isTrue);
  });
}
