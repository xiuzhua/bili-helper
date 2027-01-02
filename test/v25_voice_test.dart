// 文字转语音：各家的请求格式、出错说的话、WAV 怎么拆、一句一句念。
// 服务器都是在本机起的假的，照官方文档的样子回，不联网、不花钱。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/ai.dart';
import 'package:bili_helper/ai_learn.dart';
import 'package:bili_helper/aloud.dart' show PcmSink;
import 'package:bili_helper/backup.dart';
import 'package:bili_helper/ff.dart';
import 'package:bili_helper/keep.dart';
import 'package:bili_helper/oops.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/speaker.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/store_file.dart';
import 'package:bili_helper/talk.dart' show TalkFail, speakable;
import 'package:bili_helper/talk_voice.dart';
import 'package:bili_helper/voice_cfg.dart';
import 'package:bili_helper/voice_out.dart';
import 'package:bili_helper/win_ear.dart';
import 'package:dio/dio.dart' show CancelToken, DioException;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 一段认得出来的声音
final pcm0 = Uint8List.fromList([for (var i = 0; i < 480; i++) i & 0xFF]);

class Ask {
  final String path, query;
  final HttpHeaders head;
  final Map body;
  Ask(this.path, this.query, this.head, this.body);
}

class Srv {
  late HttpServer s;
  final asks = <Ask>[];

  /// 第几次来 → (状态码, 正文)
  (int, List<int>) Function(Ask a) reply = (_) => (200, wavOf(pcm0, 24000));
  Map<String, String> extra = {};

  /// 前几次不回，直接把线掐了
  int drop = 0;

  /// 不是 null 就一直等着，不回
  Completer<void>? gate;

  Future<void> start() async {
    s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen((r) async {
      final t = await utf8.decoder.bind(r).join();
      final a = Ask(
        r.uri.path,
        r.uri.query,
        r.headers,
        t.isEmpty ? {} : jsonDecode(t) as Map,
      );
      asks.add(a);
      await gate?.future;
      if (drop > 0) {
        drop--;
        (await r.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      try {
        final (code, b) = reply(a);
        r.response.statusCode = code;
        extra.forEach(r.response.headers.set);
        r.response.add(b);
        await r.response.close();
      } catch (_) {
        // 那头已经挂了
      }
    });
  }

  String get url => 'http://127.0.0.1:${s.port}';
}

List<int> js(Object j) => utf8.encode(jsonEncode(j));

/// 手工拼一个 WAV：[pre] 是 data 前面塞的块，[size] 是 data 块自称多长
Uint8List wav({
  int kind = 1,
  int ch = 1,
  int rate = 16000,
  int bits = 16,
  required List<int> data,
  List<int> pre = const [],
  List<int> post = const [],
  int? size,
  int? sub,
}) {
  List<int> u(int v, int n) => [
    for (var i = 0; i < n; i++) (v >> (8 * i)) & 0xFF,
  ];
  final fmt = [
    ...u(sub == null ? kind : 0xFFFE, 2),
    ...u(ch, 2),
    ...u(rate, 4),
    ...u(rate * ch * bits ~/ 8, 4),
    ...u(ch * bits ~/ 8, 2),
    ...u(bits, 2),
    if (sub != null) ...[
      ...u(22, 2),
      ...u(bits, 2),
      ...u(0, 4),
      ...u(sub, 2),
      ...List.filled(14, 0),
    ],
  ];
  return Uint8List.fromList([
    ...ascii.encode('RIFF'),
    ...u(0xFFFFFFFF, 4),
    ...ascii.encode('WAVEfmt '),
    ...u(fmt.length, 4),
    ...fmt,
    ...pre,
    ...ascii.encode('data'),
    ...u(size ?? data.length, 4),
    ...data,
    ...post,
  ]);
}

List<int> samples(Uint8List b) => [
  for (var i = 0; i + 1 < b.length; i += 2)
    ByteData.sublistView(b).getInt16(i, Endian.little),
];

class FakeSink extends VoiceSink {
  final played = <int>[];
  int stops = 0, ms = 0;
  Completer<void>? gate;
  @override
  Future<void> play(Uint8List pcm, int rate) async {
    await gate?.future;
    played.add(pcm[0]);
  }

  @override
  Future<void> stop() async {
    stops++;
    ms = 0;
  }

  @override
  Future<int> left() async => ms;
}

/// 假的 Windows 喇叭：自己拨哪几段放完了
class FakeWave implements WaveOut {
  final log = <String>[];
  final over = <Object>{};
  int n = 0, openErr = 0, pushErr = 0;
  @override
  (int, int) open(int rate) {
    log.add('open $rate');
    return (openErr == 0 ? 7 : 0, openErr);
  }

  @override
  (Object, int) push(int h, Uint8List pcm) {
    log.add('push ${pcm.length}');
    return (++n, pushErr);
  }

  @override
  bool done(Object p) => over.contains(p);
  @override
  void drop(int h, Object p) => log.add('drop $p');
  @override
  void reset(int h) => log.add('reset');
  @override
  void close(int h) => log.add('close');
}

/// 假的合成：记下要念什么，第几次来就给第几号声音
class FakeMake {
  final said = <String>[];
  final cancels = <CancelToken?>[];

  /// 第几次 → 先等它
  final gates = <int, Completer<void>>{};
  int? failAt;
  Set<int> skipAt = {};
  Future<VoicePcm> call(String t, {CancelToken? cancel}) async {
    final i = said.length;
    said.add(t);
    cancels.add(cancel);
    await gates[i]?.future;
    if (i == failAt) throw StateError('坏了$i');
    if (skipAt.contains(i)) throw VoiceSkip('不肯念');
    return VoicePcm(Uint8List.fromList([i, 0]), 24000);
  }
}

Future<void> until(bool Function() f, [String why = '']) async {
  for (var i = 0; i < 400; i++) {
    if (f()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('等了 4 秒也没等到：$why');
}

Future<void> rest([int ms = 40]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Srv srv;
  late Directory tmp;
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    HttpOverrides.global = null; // 要真连本机的假服务器
    tmp = await Directory.systemTemp.createTemp('v25_voice');
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => tmp.path,
    );
    m.setMockMethodCallHandler(
      const MethodChannel('bili_helper/files'),
      (c) async => switch (c.method) {
        'secureOk' => true,
        'encrypt' || 'decrypt' =>
          (c.arguments as Map)['data'].toString().split('').reversed.join(),
        _ => null,
      },
    );
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await VoiceSet.load();
    AiConfig.current = AiConfig();
    VoiceOut.rest = const Duration(milliseconds: 20);
    srv = Srv();
    await srv.start();
  });
  tearDown(() async {
    if (!(srv.gate?.isCompleted ?? true)) srv.gate!.complete();
    await srv.s.close(force: true);
    AiConfig.current = AiConfig();
    await tmp.delete(recursive: true);
  });

  Future<void> fill(
    String maker, {
    String model = '',
    String voice = '',
    String path = '',
    String key = 'key-123456',
    double speed = 1,
  }) => VoiceSet.save(
    VoiceChoice(
      same: false,
      maker: maker,
      base: '${srv.url}$path',
      key: key,
      model: model,
      voice: voice,
      speed: speed,
    ),
  );

  Future<String> fails([String text = '你好']) async {
    try {
      await VoiceOut.pcm(text);
    } on StateError catch (e) {
      return e.message;
    }
    fail('应该报错的');
  }

  group('各家的格式', () {
    test('硅基流动：音色前面补上模型名，要 24000 的 wav', () async {
      await fill('siliconflow', path: '/v1', voice: 'claire', speed: 1.5);
      final v = await VoiceOut.pcm('你好');
      expect(v.rate, 24000);
      expect(v.pcm, pcm0);
      final a = srv.asks.single;
      expect(a.path, '/v1/audio/speech');
      expect(a.head.value('authorization'), 'Bearer key-123456');
      expect(a.body, {
        'model': 'FunAudioLLM/CosyVoice2-0.5B',
        'voice': 'FunAudioLLM/CosyVoice2-0.5B:claire',
        'input': '你好',
        'response_format': 'wav',
        'speed': 1.5,
        'stream': false,
        'sample_rate': 24000,
      });
      expect(VoiceOut.label, '硅基流动 · FunAudioLLM/CosyVoice2-0.5B');
    });

    test('智谱：模型、音色空着就用推荐的', () async {
      await fill('zhipu', path: '/api/paas/v4');
      await VoiceOut.pcm('你好');
      expect(srv.asks.single.path, '/api/paas/v4/audio/speech');
      expect(srv.asks.single.body, {
        'model': 'glm-tts',
        'voice': 'tongtong',
        'input': '你好',
        'response_format': 'wav',
      });
    });

    test('阶跃：括号里的字不能丢', () async {
      await fill('step', path: '/v1');
      await VoiceOut.pcm('f(x)等于(x+1)');
      expect(srv.asks.single.body['input'], 'f x 等于 x+1 ');
    });

    test('自己搭的 OpenAI 格式：不填 Key 也能用，不带空的 Key', () async {
      await fill('openai', key: '', model: 'my-tts');
      await VoiceOut.pcm('你好');
      expect(srv.asks.single.path, '/v1/audio/speech');
      expect(srv.asks.single.head.value('authorization'), isNull);
      expect(srv.asks.single.body['voice'], 'alloy');
    });

    test('通义 qwen3-tts：先拿地址再下载，下载时不带 Key', () async {
      await fill('qwen', path: '/compatible-mode/v1', voice: 'Momo');
      srv.reply = (a) => a.path == '/f.wav'
          ? (200, wavOf(pcm0, 24000))
          : (
              200,
              js({
                'code': '',
                'message': '',
                'output': {
                  'audio': {'data': '', 'url': '${srv.url}/f.wav?sign=1'},
                },
              }),
            );
      expect((await VoiceOut.pcm('你好')).pcm, pcm0);
      expect(
        srv.asks.first.path,
        '/api/v1/services/aigc/multimodal-generation/generation',
      );
      expect(srv.asks.first.body, {
        'model': 'qwen3-tts-flash',
        'input': {'text': '你好', 'voice': 'Momo'},
      });
      expect(srv.asks.last.query, 'sign=1');
      expect(srv.asks.last.head.value('authorization'), isNull);
    });

    test('通义 qwen-audio、cosyvoice：另一个接口，语速能直接给', () async {
      await fill('qwen', model: 'cosyvoice-v3-flash', speed: 1.2);
      srv.reply = (a) => a.path == '/f.wav'
          ? (200, wavOf(pcm0, 24000))
          : (
              200,
              js({
                'output': {
                  'audio': {'url': '${srv.url}/f.wav'},
                },
              }),
            );
      await VoiceOut.pcm('你好');
      expect(
        srv.asks.first.path,
        '/api/v1/services/audio/tts/SpeechSynthesizer',
      );
      expect(srv.asks.first.body['input'], {
        'text': '你好',
        'voice': 'longanhuan_v3',
        'format': 'wav',
        'sample_rate': 24000,
        'rate': 1.2,
      });
    });

    test('MiniMax：十六进制的声音', () async {
      await fill('minimax', path: '/v1', voice: 'female-yujie', speed: 0.8);
      srv.reply = (_) => (
        200,
        js({
          'data': {
            'audio': pcm0
                .map((b) => b.toRadixString(16).padLeft(2, '0'))
                .join()
                .toUpperCase(),
            'status': 2,
          },
          'base_resp': {'status_code': 0, 'status_msg': 'success'},
        }),
      );
      final v = await VoiceOut.pcm('你好');
      expect(v.pcm, pcm0);
      expect(v.rate, 24000);
      final a = srv.asks.single;
      expect(a.path, '/v1/t2a_v2');
      expect(a.body['voice_setting'], {
        'voice_id': 'female-yujie',
        'speed': 0.8,
        'vol': 1,
        'pitch': 0,
      });
      expect(a.body['audio_setting'], {
        'sample_rate': 24000,
        'format': 'pcm',
        'channel': 1,
      });
      expect(a.body['output_format'], 'hex');
    });

    test('MiniMax：看不见的字去掉，英文括号换成中文的（不然 (x+1) 会被当成怎么念）；全是怪字就不去问', () async {
      await fill('minimax');
      srv.reply = (_) => (
        200,
        js({
          'data': {'audio': '01000200'},
          'extra_info': {'audio_sample_rate': 32000, 'audio_format': 'pcm'},
          'base_resp': {'status_code': 0},
        }),
      );
      final v = await VoiceOut.pcm('f\u200b(x)\ufeff等于(x+1)');
      expect(srv.asks.single.body['text'], 'f（x）等于（x+1）');
      expect(samples(v.pcm), [1, 2]);
      expect(v.rate, 32000, reason: '以它自己报的采样率为准');
      await expectLater(
        VoiceOut.pcm('\u200b\ue000'),
        throwsA(isA<VoiceSkip>()),
      );
      expect(srv.asks.length, 1);
    });

    test('头一个就是海螺；国内、国际认得出来，老地址也算国内，中转站哪边都不算', () {
      final m = voiceMakers.first;
      expect(m.name, contains('海螺'));
      expect(VoiceChoice.first, m.id);
      expect(VoiceChoice().maker, m.id);
      String? at(String b) => m.siteOf(b)?.name;
      expect(at(''), '国内');
      expect(at('https://api.minimaxi.com/v1'), '国内');
      expect(at('api-bj.minimaxi.com'), '国内');
      expect(at('https://api.minimax.io/v1'), '国际');
      expect(at('https://minimax.io.example.com/v1'), isNull);
      for (final s in m.sites) {
        expect(
          VoiceOut.urlOf(
            VoiceSet.fill(
              VoiceChoice(same: false, maker: m.id, base: s.base),
              AiConfig(),
            ),
          ),
          '${s.base}/t2a_v2',
        );
      }
    });

    test('聊天用的是 MiniMax、通义的 Anthropic 写法：语音照样能用同一个 Key', () async {
      await Store.I.setStr('aiTtsModel', 'speech-2.8-turbo');
      AiConfig c(String base) => AiConfig(
        provider: AiProvider.anthropic,
        base: base,
        key: 'k',
        model: 'm',
      );
      AiConfig.current = c('https://api.minimaxi.com/anthropic');
      expect(VoiceOut.ready, isTrue);
      expect(
        VoiceOut.urlOf(VoiceSet.use!),
        'https://api.minimaxi.com/v1/t2a_v2',
      );
      AiConfig.current = c('https://api.anthropic.com');
      expect(VoiceSet.notReadyWhy, contains('单独填一家'));
    });

    test('豆包 3.0：一行行 JSON 拼起来', () async {
      await fill('volc', voice: 'multi_female_tuanzi_v3_uranus_bigtts');
      srv.reply = (_) => (
        200,
        utf8.encode(
          [
            {'event': 'ready', 'session_id': 's'},
            {'event': 'audio', 'audio': base64Encode(pcm0.sublist(0, 101))},
            {'event': 'audio', 'audio': base64Encode(pcm0.sublist(101))},
            {'event': 'final', 'is_final': true, 'reason': 'x'},
          ].map(jsonEncode).join('\n'),
        ),
      );
      expect((await VoiceOut.pcm('你好')).pcm, pcm0);
      final a = srv.asks.single;
      expect(
        a.path,
        '/api/v3/text-to-speech/multi_female_tuanzi_v3_uranus_bigtts/streaming',
      );
      expect(a.head.value('x-api-key'), 'key-123456');
      expect(a.body, {
        'text': '你好',
        'model_id': 'doubao-seed-tts-3.0',
        'output_format': {'format': 'pcm', 'sample_rate': 24000},
      });
    });

    test('豆包 2.0：JSON 之间没有换行也拆得开；老控制台的两样 Key', () async {
      await fill('volc', model: 'seed-tts-2.0', key: '12345:tok-abcdef');
      srv.reply = (_) => (
        200,
        utf8.encode(
          [
            {'code': 0, 'message': '', 'data': base64Encode(pcm0)},
            {
              'code': 0,
              'data': null,
              'sentence': {'text': '带括号 } 和引号 " 的'},
            },
            {'code': 20000000, 'message': 'ok', 'data': null},
          ].map(jsonEncode).join(),
        ),
      );
      expect((await VoiceOut.pcm('你好')).pcm, pcm0);
      final a = srv.asks.single;
      expect(a.path, '/api/v3/tts/unidirectional');
      expect(a.head.value('x-api-app-id'), '12345');
      expect(a.head.value('x-api-access-key'), 'tok-abcdef');
      expect(a.head.value('x-api-resource-id'), 'seed-tts-2.0');
      expect(
        a.head.value('x-api-request-id'),
        matches(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      );
      expect((a.body['req_params'] as Map)['audio_params'], {
        'format': 'pcm',
        'sample_rate': 24000,
        'speech_rate': 0,
      });
    });

    test('豆包不填地址：3.0 和 2.0 各去各的网站', () {
      String at(String model) => Uri.parse(
        VoiceOut.urlOf(
          VoiceSet.fill(
            VoiceChoice(same: false, maker: 'volc', model: model),
            AiConfig(),
          ),
        ),
      ).host;
      expect(at('doubao-seed-tts-3.0'), 'voice.cn-beijing.volces.com');
      expect(at('seed-tts-2.0'), 'openspeech.bytedance.com');
    });

    test('小米 MiMo：要念的字放在 assistant 里', () async {
      await fill('mimo', path: '/v1', voice: '茉莉');
      srv.reply = (_) => (
        200,
        js({
          'choices': [
            {
              'message': {
                'audio': {'data': base64Encode(wavOf(pcm0, 24000))},
              },
            },
          ],
        }),
      );
      expect((await VoiceOut.pcm('你好')).pcm, pcm0);
      final a = srv.asks.single;
      expect(a.path, '/v1/chat/completions');
      expect(a.head.value('api-key'), 'key-123456');
      expect(a.body, {
        'model': 'mimo-v2.5-tts',
        'messages': [
          {'role': 'assistant', 'content': '你好'},
        ],
        'audio': {'format': 'wav', 'voice': '茉莉'},
      });
    });

    test('Gemini：聊天用的那个地址也认；给裸声音时看类型里的采样率', () async {
      await fill('gemini', path: '/v1beta/openai/');
      srv.reply = (_) => (
        200,
        js({
          'candidates': [
            {
              'content': {
                'parts': [
                  {
                    'inlineData': {
                      'mimeType': 'audio/L16;codec=pcm;rate=16000',
                      'data': base64Encode(pcm0),
                    },
                  },
                ],
              },
            },
          ],
        }),
      );
      final v = await VoiceOut.pcm('你好');
      expect(v.pcm, pcm0);
      expect(v.rate, 16000);
      expect(
        srv.asks.single.path,
        '/v1beta/models/gemini-3.8-flash-tts:generateContent',
      );
      expect(srv.asks.single.head.value('x-goog-api-key'), 'key-123456');
    });

    test('Azure：老写法不变', () async {
      AiConfig.current = AiConfig(
        provider: AiProvider.azure,
        base: srv.url,
        key: 'az',
        deployment: 'gpt',
        apiVersion: 'v9',
      );
      await Store.I.setStr('aiTtsModel', 'my-tts');
      await VoiceOut.pcm('你好');
      final a = srv.asks.single;
      expect(a.path, '/openai/deployments/my-tts/audio/speech');
      expect(a.query, 'api-version=v9');
      expect(a.head.value('api-key'), 'az');
    });

    test('太长的切开来要，再接成一段', () async {
      await fill('zhipu');
      final long = List.filled(150, '这是一句十个字的话呀。').join();
      final v = await VoiceOut.pcm(long);
      expect(srv.asks.length, 2);
      expect(
        srv.asks.map((a) => '${a.body['input']}').join(),
        long,
        reason: '一个字都不能少',
      );
      expect(srv.asks.every((a) => '${a.body['input']}'.length <= 1000), isTrue);
      expect(v.pcm.length, pcm0.length * 2);
    });

    test('每家都有名字、音色、上限；推荐的模型找得到音色', () {
      expect(
        voiceMakers.map((m) => m.id).toSet().length,
        voiceMakers.length,
      );
      for (final k in voiceMakers) {
        expect(k.name, isNotEmpty);
        expect(k.max, greaterThanOrEqualTo(Speaker.cap));
        for (final l in k.models) {
          expect(k.voicesFor(l), isNotEmpty, reason: '${k.name} $l');
        }
      }
    });
  });

  group('出错', () {
    test('Key 不对、没钱、没这个模型、音色不对，说的都不一样，还不露 Key', () async {
      await fill('siliconflow', key: 'sk-verysecret1234');
      srv.reply = (_) => (401, utf8.encode('"Invalid token"'));
      expect(await fails(), contains('不认这个 Key（401）'));
      srv.reply = (_) => (402, js({'message': 'pay'}));
      expect(await fails(), contains('没钱了'));
      srv.reply = (_) => (404, utf8.encode('404 page not found'));
      expect(await fails(), contains('没有语音合成'));
      srv.reply = (_) => (
        400,
        js({
          'code': 20012,
          'message': 'bad voice for key sk-verysecret1234',
        }),
      );
      final t = await fails();
      expect(t, contains('音色'));
      expect(t, isNot(contains('verysecret')));
      srv.reply = (_) => (502, utf8.encode('<html>一大页</html>'));
      expect(await fails(), allOf(contains('出毛病了'), isNot(contains('html'))));
      expect(srv.asks.length, 5, reason: '这些再试也没用，不重试');
    });

    test('老控制台的 Token 单独出现在原话里也打码', () async {
      await fill('volc', model: 'seed-tts-2.0', key: '12345:tok-abcdef');
      srv.reply = (_) => (
        400,
        js({'code': 45000000, 'message': '奇怪的 tok-abcdef 不行'}),
      );
      final t = await fails();
      expect(t, contains('不行'));
      expect(t, isNot(contains('tok-abcdef')));
    });

    test('太快了：等一下再试一次，第二次还不行才报', () async {
      await fill('zhipu');
      srv.reply = (_) => srv.asks.length == 1
          ? (429, js({'error': {'code': '1302', 'message': '并发'}}))
          : (200, wavOf(pcm0, 24000));
      expect((await VoiceOut.pcm('你好')).pcm, pcm0);
      expect(srv.asks.length, 2);
      srv.asks.clear();
      srv.reply = (_) => (429, utf8.encode('{}'));
      expect(await fails(), contains('过一会儿再试'));
      expect(srv.asks.length, 2);
    });

    test('智谱欠费也回 429：不重试，直说没钱', () async {
      await fill('zhipu');
      srv.reply = (_) =>
          (429, js({'error': {'code': '1113', 'message': '账户已欠费'}}));
      expect(await fails(), contains('没钱了'));
      expect(srv.asks.length, 1);
    });

    test('MiniMax 出错也回 200', () async {
      await fill('minimax');
      (int, List<int>) err(int c, String s) =>
          (200, js({'data': null, 'base_resp': {'status_code': c, 'status_msg': s}}));
      srv.reply = (_) => err(2049, 'invalid api key');
      expect(await fails(), contains('不认这个 Key（2049）'));
      srv.reply = (_) => err(1008, 'insufficient balance');
      expect(await fails(), contains('没钱了'));
      srv.reply = (_) => err(2054, 'voice id not exist');
      expect(await fails(), contains('音色'));
      srv.asks.clear();
      srv.reply = (_) => err(1002, 'rate limit');
      await fails();
      expect(srv.asks.length, 2);
    });

    test('MiniMax：两边弄混了、没这个音色、套餐没有、内容不念，各说各的', () async {
      Future<String> say(String base, int c, [String m = 'x']) async {
        final u = VoiceSet.fill(
          VoiceChoice(same: false, maker: 'minimax', base: base, key: 'kkkkkk'),
          AiConfig(),
        );
        return VoiceOut.whyOf(u, 200, {
          'base_resp': {'status_code': c, 'status_msg': m},
        });
      }

      expect(
        await say('', 2049),
        allOf(contains('国内的地址'), contains('platform.minimax.io')),
      );
      expect(
        await say('https://api.minimax.io/v1', 1004),
        allOf(contains('国际的地址'), contains('platform.minimax.cn')),
      );
      expect(await say('https://a.b/v1', 1004), isNot(contains('国际')));
      expect(
        await say('', 2054),
        allOf(contains('没有「female-shaonv」这个音色'), contains('2054')),
      );
      expect(await say('', 2043), contains('念不了'));
      expect(await say('', 2056), contains('等下一个时段'));
      expect(await say('', 2061), contains('套餐不带「speech-2.8-turbo」'));
      expect(await say('', 2069), contains('下线'));
      expect(await say('', 2013, 'bad voice_id'), contains('音色'));
      await fill('minimax');
      srv.reply = (_) =>
          (200, js({'base_resp': {'status_code': 1026, 'status_msg': 'x'}}));
      await expectLater(VoiceOut.pcm('你好'), throwsA(isA<VoiceSkip>()));
      expect(srv.asks.length, 1, reason: '内容的问题再试也没用');
      srv.asks.clear();
      srv.reply = (_) =>
          (200, js({'base_resp': {'status_code': 1000, 'status_msg': 'x'}}));
      await fails();
      expect(srv.asks.length, 2);
    });

    test('连着的线被掐了：自己再来一次', () async {
      await fill('zhipu');
      srv.drop = 1;
      expect((await VoiceOut.pcm('你好')).pcm, pcm0);
      expect(srv.asks.length, 2);
      srv.asks.clear();
      srv.drop = 9;
      await fails();
      expect(srv.asks.length, 2, reason: '只多试一次');
    });

    test('Key 里混进了中文：说清楚，出错记录里也没有 Key', () async {
      final log = <String>[];
      final old = Oops.sink;
      Oops.sink = log.add;
      addTearDown(() => Oops.sink = old);
      for (final m in ['zhipu', 'minimax', 'gemini', 'volc']) {
        await fill(m, key: 'abc密钥verysecret99');
        expect(await fails(), isNot(contains('verysecret')), reason: m);
      }
      expect(log.join('\n'), isNot(contains('verysecret')));
      await fill('zhipu', key: 'abc\u200bdef\ufeff');
      expect(VoiceSet.cur.key, 'abcdef', reason: '看不见的字直接去掉');
    });

    test('豆包出错也可能回 200', () async {
      await fill('volc', model: 'seed-tts-2.0');
      srv.reply = (_) => (
        200,
        js({'code': 45000000, 'message': 'speaker permission denied'}),
      );
      expect(await fails(), contains('zh_female_vv_uranus_bigtts'));
      await fill('volc');
      srv.reply = (_) => (
        401,
        js({
          'event': 'error',
          'error': {'type': 'authentication_error', 'code': 'x', 'message': ''},
        }),
      );
      expect(await fails(), contains('不认这个 Key'));
    });

    test('中转站回 200 却给了一段 JSON，当出错', () async {
      await fill('openai', model: 'tts-1');
      srv.reply = (_) => (200, js({'error': {'message': 'no channel'}}));
      expect(await fails(), contains('no channel'));
      srv.reply = (_) => (200, utf8.encode('什么都不是的一串字'));
      expect(await fails(), contains('不是声音'));
    });

    test('连不上说人话', () async {
      await fill('zhipu');
      await srv.s.close(force: true);
      expect(await fails(), '智谱：连不上网络');
    });

    test('半路取消：马上停，抛的是取消', () async {
      await fill('zhipu');
      srv.gate = Completer();
      final c = CancelToken();
      final f = VoiceOut.pcm('你好', cancel: c);
      await until(() => srv.asks.isNotEmpty);
      c.cancel();
      await expectLater(
        f.timeout(const Duration(seconds: 2)),
        throwsA(isA<DioException>().having(CancelToken.isCancel, '取消', isTrue)),
      );
      // 等着重试的时候也停得下来
      srv.gate = null;
      srv.asks.clear();
      srv.reply = (_) => (429, utf8.encode('{}'));
      VoiceOut.rest = const Duration(seconds: 30);
      final d = CancelToken();
      final g = VoiceOut.pcm('你好', cancel: d);
      await until(() => srv.asks.isNotEmpty);
      await rest();
      d.cancel();
      await expectLater(
        g.timeout(const Duration(seconds: 2)),
        throwsA(isA<DioException>()),
      );
      expect(srv.asks.length, 1);
    });
  });

  group('WAV', () {
    test('data 前面有别的块、长度是单数要补齐', () {
      final v = wavPcm(
        wav(
          data: [1, 0, 2, 0],
          pre: [...ascii.encode('LIST'), 3, 0, 0, 0, 9, 9, 9, 0],
          post: [...ascii.encode('LIST'), 2, 0, 0, 0, 7, 7],
        ),
      )!;
      expect(samples(v.pcm), [1, 2]);
      expect(v.rate, 16000);
    });

    test('边合成边给的：长度是 0xFFFFFFFF、是 0、比实际长，都取到末尾', () {
      for (final n in [0xFFFFFFFF, 0, 9999]) {
        final v = wavPcm(wav(data: [1, 0, 2, 0, 3], size: n))!;
        expect(samples(v.pcm), [1, 2], reason: '$n');
      }
    });

    test('双声道混成一个；24 位、8 位、浮点、扩展格式都转成 16 位', () {
      expect(
        samples(wavPcm(wav(ch: 2, data: [100, 0, 200, 0, 10, 0, 20, 0]))!.pcm),
        [150, 15],
      );
      expect(
        samples(wavPcm(wav(bits: 24, data: [0xFF, 1, 0, 0, 0, 0x80]))!.pcm),
        [1, -32768],
      );
      expect(samples(wavPcm(wav(bits: 8, data: [128, 0]))!.pcm), [0, -32768]);
      final f = ByteData(8)
        ..setFloat32(0, 1, Endian.little)
        ..setFloat32(4, -9, Endian.little);
      final fl = f.buffer.asUint8List();
      expect(samples(wavPcm(wav(kind: 3, bits: 32, data: fl))!.pcm), [
        32767,
        -32768,
      ]);
      expect(samples(wavPcm(wav(sub: 3, bits: 32, data: fl))!.pcm), [
        32767,
        -32768,
      ]);
    });

    test('压缩过的、不是 WAV 的、断在半截的，不乱认', () {
      expect(wavPcm(wav(kind: 7, bits: 8, data: [1, 2])), isNull);
      expect(wavPcm(Uint8List.fromList([1, 2, 3])), isNull);
      expect(wavPcm(wav(data: [1, 0]).sublist(0, 30)), isNull);
      expect(wavPcm(wavOf(pcm0, 22050))!.rate, 22050);
    });
  });

  final ff = ['/usr/local/bin/ffmpeg', '/usr/bin/ffmpeg']
      .where((p) => File(p).existsSync())
      .firstOrNull;

  group('要过 FFmpeg 的', () {
    setUp(() async {
      Plat.desktop = true;
      await Store.I.setStr(Ff.prefKey, ff!);
      await Ff.exe(fresh: true);
    });
    tearDown(() => Plat.desktop = false);

    /// 一秒 24000 的声音
    final sec = Uint8List(48000);

    test('中转站不管要什么都给 mp3：转成裸声音', () async {
      await fill('zhipu');
      final v0 = File('${tmp.path}/a.wav');
      await v0.writeAsBytes(wavOf(sec, 24000));
      await Process.run(ff!, ['-i', v0.path, '${tmp.path}/a.mp3']);
      final mp3 = await File('${tmp.path}/a.mp3').readAsBytes();
      srv.reply = (_) => (200, mp3);
      final v = await VoiceOut.pcm('你好');
      expect(v.rate, 24000);
      expect(v.ms, inInclusiveRange(950, 1150));
      // 临时文件都收拾了
      expect(
        tmp.listSync().where((e) => e.path.contains('voice_')),
        isEmpty,
      );
    });

    test('接口没有语速的，自己调快；复习音频能转出 mp3', () async {
      await fill('mimo', speed: 2);
      srv.reply = (_) => (
        200,
        js({
          'choices': [
            {
              'message': {
                'audio': {'data': base64Encode(wavOf(sec, 24000))},
              },
            },
          ],
        }),
      );
      expect((await VoiceOut.pcm('你好')).ms, inInclusiveRange(450, 560));
      final b = await VoiceOut.mp3('你好');
      expect(
        b[0] == 0xFF || ascii.decode(b.sublist(0, 3)) == 'ID3',
        isTrue,
      );
    });
  }, skip: ff == null);

  group('设置', () {
    test('老用户填过的接着能用，不用重填；是哪家看聊天的地址', () async {
      await Store.I.setStr('aiTtsModel', 'glm-tts');
      await Store.I.setStr('aiTtsVoice', 'jam');
      expect(VoiceOut.ready, isFalse, reason: '聊天模型还没填');
      AiConfig.current = AiConfig(
        base: 'https://open.bigmodel.cn/api/paas/v4',
        key: 'k',
        model: 'glm',
      );
      expect(VoiceOut.ready, isTrue);
      expect(VoiceOut.label, '智谱 · glm-tts');
      final c = VoiceSet.cur;
      expect((c.same, c.model, c.voice), (true, 'glm-tts', 'jam'));
      await VoiceSet.save(c..voice = 'kazi');
      expect(Store.I.str('aiTtsVoice'), 'kazi');
    });

    test('缺什么说什么', () async {
      expect(VoiceSet.notReadyWhy, AiConfig.notReadyWhy);
      AiConfig.current = AiConfig(base: 'https://a.b', key: 'k', model: 'm');
      expect(VoiceSet.notReadyWhy, contains('语音合成模型'));
      AiConfig.current = AiConfig(
        provider: AiProvider.anthropic,
        base: 'https://a.b',
        key: 'k',
        model: 'm',
      );
      expect(VoiceSet.notReadyWhy, contains('单独填一家'));
      await VoiceSet.save(VoiceChoice(same: false, maker: 'qwen'));
      expect(VoiceSet.notReadyWhy, contains('通义千问的 Key'));
      await VoiceSet.save(
        VoiceChoice(
          same: false,
          maker: 'qwen',
          key: 'k',
          model: 'qwen3-tts-flash-realtime',
        ),
      );
      expect(VoiceSet.notReadyWhy, contains('实时通话'));
      await VoiceSet.save(
        VoiceChoice(same: false, maker: 'qwen', key: 'k', model: 'cosyvoice-v9'),
      );
      expect(VoiceSet.notReadyWhy, contains('音色还没填'));
      await VoiceSet.save(VoiceChoice(same: false, maker: 'openai', key: 'k'));
      expect(VoiceSet.notReadyWhy, contains('地址'));
      expect(await fails(), VoiceSet.notReadyWhy);
    });

    test('Key 一家一把：换一家不会把这家的送过去，换回来还在', () async {
      await fill('zhipu', key: ' Bearer zhipu-\n key-1 ');
      expect(VoiceSet.cur.key, 'zhipu-key-1');
      await VoiceSet.save(
        VoiceSet.cur
          ..maker = 'step'
          ..key = VoiceSet.keyOf('step'),
      );
      expect(VoiceOut.ready, isFalse);
      await VoiceSet.load();
      expect(VoiceSet.cur.maker, 'step');
      expect(VoiceSet.keyOf('zhipu'), 'zhipu-key-1');
    });

    test('Key 加密存，不进备份、不进抄的那份；换 Key 不会把旧的当坏存档留着', () async {
      await fill('zhipu', key: 'secret-key-1');
      final raw = Store.I.str('voiceKeys');
      expect(raw, startsWith('e:'));
      expect(Store.I.str('voiceCfg'), isNot(contains('secret-key-1')));
      expect(Keep.secret, contains('voiceKeys'));
      await fill('zhipu', key: 'secret-key-2');
      expect(Keep.all, isEmpty);
      final now = Store.I.str('voiceKeys');
      expect(now, isNot(raw));
      final out = utf8.decode(Backup.exportBytes());
      expect(out, isNot(contains('voiceKeys')));
      expect(out, isNot(contains(now)));
      await StoreFile.snapshot(force: true);
      final copies = [
        for (final f in tmp.listSync(recursive: true).whereType<File>())
          if (f.path.contains('settings_good')) f.readAsStringSync(),
      ];
      expect(copies, isNotEmpty);
      expect(copies.join(), isNot(contains('voiceKeys')));
      await Store.I.wipeAll();
      await VoiceSet.load();
      expect(VoiceSet.keyOf('zhipu'), '');
    });

    test('Key 解不开了：说清楚，原件留着', () async {
      await fill('zhipu');
      await Store.I.setStr('voiceKeys', 'p:坏的');
      await VoiceSet.load();
      expect(VoiceSet.keyLost, isTrue);
      expect(VoiceSet.notReadyWhy, contains('解不开'));
      expect(Keep.all.single.secret, isTrue);
    });

    test('复习音频：切段不超过那家的上限', () async {
      expect(ReviewAudio.useSystem, isTrue);
      await fill('qwen');
      expect(ReviewAudio.useSystem, isFalse);
      expect(Tts.max, 300);
      await fill('openai', model: 'tts-1');
      expect(Tts.max, 1200);
    });
  });

  group('Windows 的喇叭', () {
    late FakeWave w;
    late WinMouth out;
    setUp(() => out = WinMouth(w = FakeWave()));
    tearDown(() => out.stop());
    final sec = Uint8List(48000); // 24000 的一秒

    test('一段段排队，只开一次；喇叭没说放完就不算完，放完还留一点尾巴', () async {
      out
        ..play(sec, 24000)
        ..play(Uint8List(4800), 24000);
      expect(w.log, ['open 24000', 'push 48000', 'push 4800']);
      expect(out.left, inInclusiveRange(1100, 1220));
      w.over.add(1);
      expect(out.left, inInclusiveRange(150, 220));
      await rest(150); // 算着早该放完了，可它还没说
      expect(out.left, greaterThan(0));
      w.over.add(2);
      expect(out.left, inInclusiveRange(1, 120));
      await rest(140);
      expect(out.left, 0);
      expect(w.log.where((l) => l.startsWith('drop')), ['drop 1', 'drop 2']);
    });

    test('停：马上静下来、内存都还掉；停了还能再放', () {
      out
        ..play(sec, 24000)
        ..stop();
      expect(w.log.sublist(2), ['reset', 'drop 1', 'close']);
      expect(out.left, 0);
      out
        ..stop()
        ..play(sec, 32000);
      expect(w.log.sublist(5), ['open 32000', 'push 48000']);
    });

    test('没喇叭、半路拔了耳机：说人话，再点能重开', () {
      w.openErr = 2;
      expect(
        () => out.play(sec, 24000),
        throwsA(isA<TalkFail>().having((e) => e.why, '', contains('没找到喇叭'))),
      );
      w
        ..openErr = 0
        ..pushErr = 6;
      expect(() => out.play(sec, 24000), throwsA(isA<TalkFail>()));
      expect(w.log.last, 'close');
      w
        ..pushErr = 0
        ..log.clear();
      out.play(sec, 24000);
      expect(w.log.first, 'open 24000');
    });

    test('念到一半采样率变了：没放完的不丢，新的换成一样的接着放', () async {
      final s = PcmSink(
        play: (p, r) async => out.play(p, r),
        stop: () async => out.stop(),
        left: () async => out.left,
      );
      await s.play(sec, 24000);
      await s.play(Uint8List(64000), 32000); // 也是一秒
      expect(w.log, ['open 24000', 'push 48000', 'push 48000']);
      await s.stop();
      w.log.clear();
      await s.play(Uint8List(64000), 32000);
      expect(w.log, ['open 32000', 'push 64000'], reason: '前面没东西就照原样');
      await s.stop();
      final a = ByteData(4)
        ..setInt16(0, 0, Endian.little)
        ..setInt16(2, 100, Endian.little);
      expect(samples(reRate(a.buffer.asUint8List(), 1, 2)), [0, 50, 100, 100]);
    });
  });

  group('一句一句念', () {
    late FakeSink sink;
    late FakeMake make;
    late List<String> errs;
    late Speaker sp;
    setUp(() {
      sink = FakeSink();
      make = FakeMake();
      errs = [];
      sp = Speaker(sink, make: make.call, onError: errs.add);
    });
    tearDown(() => sp.stop());

    test('后一句先合成好也不插队', () async {
      make.gates[0] = Completer();
      sp.feed('第一句话先来。');
      sp.feed('第二句话要长一点才单独去合成呀。');
      sp.end();
      await until(() => make.said.length == 2, '第二句提前合成');
      await rest();
      expect(sink.played, isEmpty);
      expect(sp.busy, isTrue);
      make.gates[0]!.complete();
      await sp.done;
      expect(sink.played, [0, 1]);
      expect(sp.busy, isFalse);
    });

    test('头一句到逗号就念，后面短的并到一起', () async {
      const all = '今天我们来看看，牛顿第二定律。很简单。就这个。力等于质量乘加速度。完。';
      for (final c in all.split('')) {
        sp.feed(c);
      }
      // 都还没等到 end
      expect(make.said, ['今天我们来看看，', '牛顿第二定律。很简单。就这个。力等于质量乘加速度。']);
      sp.end();
      await sp.done;
      expect(make.said.join(), all);
    });

    test('同时最多合成两段；攒够几秒先停手', () async {
      final long = [for (var i = 0; i < 9; i++) '第$i段${'讲' * 80}。'].join();
      make.gates[0] = Completer();
      sp.feed(long);
      sp.end();
      await rest();
      expect(make.said.length, 2);
      sink.ms = 60000; // 手上攒了一分钟
      make.gates[0]!.complete();
      await rest(100);
      expect(make.said.length, 2);
      expect(sink.played, [0]);
      sink.ms = 0;
      await sp.done;
      expect(make.said.length, 9);
      expect(sink.played, [0, 1, 2, 3, 4, 5, 6, 7, 8]);
    });

    test('没边的长句也切得开，一个字不少', () async {
      final s = '${'没有标点的字' * 60}，${'还是没有' * 50}';
      sp
        ..feed(s)
        ..end();
      await sp.done;
      expect(make.said.join(), s);
      expect(make.said.every((t) => t.length <= Speaker.cap), isTrue);
    });

    test('代码块不念（``` 拆成几截来也认得），Markdown、贴纸、颜文字、表情也不念', () async {
      for (final d in [
        '看这段**代码**：`',
        '``py\nprint("别念我。")\n``',
        '`\n就这样[喵:开心] (｡•ω•｡)😀。',
        '\n- 第一条\n- 第二条\n',
      ]) {
        sp.feed(d);
      }
      sp.end();
      await sp.done;
      final t = make.said.join();
      expect(t, isNot(contains('print')));
      expect(t, isNot(matches(r'[*`\[\]•😀-]')));
      expect(t, contains('看这段代码'));
      expect(t, contains('就这样'));
      expect(t, contains('第一条。第二条'), reason: '列表一条一停');
    });

    test('颜文字整个去掉，连胳膊带星星；算式、音标、链接的字留着', () {
      for (final (a, b) in [
        ('好呀(｡•ω•｡)ﾉ♡ 我来啦', '好呀 我来啦'),
        ('哼ヾ(≧▽≦*)o 才不是', '哼 才不是'),
        ('(づ￣3￣)づ 抱抱', '抱抱'),
        ('呜(T_T)', '呜'),
        ('(>_<) 算错了 QAQ', '算错了'),
        ('(๑•̀ㅂ•́)و✧ 加油', '加油'),
        ('f(x)=(x+1)(α+β)', 'f(x)=(x+1)(α+β)'),
        ('区间 (0, +∞)', '区间 (0, +∞)'),
        ('(△ABC∽△DEF)', '(△ABC∽△DEF)'),
        ('live 念 (lɪv)', 'live 念 (lɪv)'),
        ('看[这篇](https://a.b/c)就行', '看这篇就行'),
      ]) {
        expect(speakable(a), b);
      }
    });

    test('小数、公式不切成两半', () async {
      final s = r'圆周率约等于 3.14，代入 $\frac{a，b}{2}$ 就行了。';
      for (final c in s.split('')) {
        sp.feed(c);
      }
      sp.end();
      await sp.done;
      final t = make.said.join();
      expect(t, contains('3.14'));
      expect(t, contains('2分之a，b'));
    });

    test('剩下的半句没有新字来，快没声了就先念掉', () async {
      sp.feed('好的我这就去查。');
      await until(() => sink.played.length == 1);
      sp.feed('稍等一下。');
      await until(() => make.said.length == 2, '没等到 end 也念了');
      expect(make.said.last, '稍等一下。');
    });

    test('停：在路上的取消，之后喂什么都不出声', () async {
      make.gates[0] = Completer();
      sp.feed('第一句话先来。第二句话要长一点才单独去合成呀。');
      await rest();
      final st = sp.stop();
      expect(make.cancels.every((c) => c!.isCancelled), isTrue);
      await st;
      await sp.done;
      make.gates[0]!.complete();
      sp.feed('不该念的一句话。');
      sp.end();
      await rest();
      expect(sink.played, isEmpty);
      expect(make.said.length, lessThanOrEqualTo(2));
      expect(sink.stops, greaterThan(0));
      expect(errs, isEmpty);
      expect(sp.busy, isFalse);
    });

    test('停的时候正好有一段在往喇叭里送：送完再停一次', () async {
      sink.gate = Completer();
      sp.feed('第一句话先来。');
      await rest();
      var over = false;
      final st = sp.stop().then((_) => over = true);
      await rest();
      expect(sink.stops, 1);
      expect(over, isFalse);
      sink.gate!.complete();
      await st;
      expect(sink.stops, 2);
    });

    test('念完以后再喊停，不动喇叭（可能是别人在用了）', () async {
      sp
        ..feed('就一句话。')
        ..end();
      await sp.done;
      await sp.stop();
      expect(sink.stops, 0);
    });

    test('出错只报一次，前面的放完，后面的不念了', () async {
      make.failAt = 1;
      sp.feed('第一句话先来。');
      for (var i = 0; i < 6; i++) {
        sp.feed('后面还有好多好多好多好多的话要说$i。');
      }
      sp.end();
      await sp.done;
      expect(errs, ['坏了1']);
      expect(sink.played, [0]);
      expect(make.said.length, lessThanOrEqualTo(3));
      expect(sink.stops, 0, reason: '已经出声的让它放完');
    });

    test('有一段那边不肯念：跳过它，别的照念；一段都没念成才说', () async {
      make.skipAt = {0, 2};
      for (var i = 0; i < 4; i++) {
        sp.feed('这是第$i句，${'长' * 70}。');
      }
      sp.end();
      await sp.done;
      expect(make.said.length, greaterThanOrEqualTo(4));
      expect(sink.played, isNot(contains(0)));
      expect(sink.played, contains(1));
      expect(sink.played, contains(3));
      expect(errs, isEmpty);
      final e = Speaker(sink, make: (make..skipAt = {99, ...List.generate(50, (i) => i)}).call, onError: errs.add)
        ..feed('就一句话。')
        ..end();
      await e.done;
      expect(errs, ['不肯念']);
    });

    test('放完才算完；没有能念的字马上就完', () async {
      sink.ms = 500;
      var over = false;
      unawaited(sp.done.then((_) => over = true));
      sp
        ..feed('就一句话。')
        ..end();
      await rest(100);
      expect(over, isFalse);
      sink.ms = 0;
      await sp.done;
      final e = Speaker(sink, make: make.call)
        ..feed('（｡•ω•｡）！\n')
        ..end();
      await e.done.timeout(const Duration(seconds: 1));
      expect(e.busy, isFalse);
    });

    test('忙不忙变了会通知', () async {
      final seen = <bool>[];
      sp.addListener(() => seen.add(sp.busy));
      sp
        ..feed('就一句话。')
        ..end();
      await sp.done;
      expect(seen, [true, false]);
    });

    test('海螺一分钟只让请求十来次：短句凑多点再送；嫌太快就多等几回，不断在半路', () async {
      await fill('minimax');
      (int, List<int>) ok() => (
        200,
        js({
          'data': {'audio': '0100'},
          'base_resp': {'status_code': 0},
        }),
      );
      srv.reply = (_) => srv.asks.length > 1 && srv.asks.length < 5
          ? (200, js({'base_resp': {'status_code': 1002, 'status_msg': 'x'}}))
          : ok();
      final s = Speaker(sink, onError: errs.add);
      sink.ms = 5000; // 手上还有声音，不急
      for (var i = 0; i < 9; i++) {
        s.feed('这是十来个字的第$i句。');
      }
      await until(() => srv.asks.length == 5, '等了三回才成');
      expect(srv.asks.last.body['text'].toString().length, greaterThan(40));
      sink.ms = 0;
      s.end();
      await s.done;
      expect(errs, isEmpty);
      expect(srv.asks.length, lessThanOrEqualTo(7), reason: '九句话不能请求九次');
      // 试听不跟着等，第二次还不行就说，还说清楚为什么
      srv.asks.clear();
      srv.reply = (_) =>
          (200, js({'base_resp': {'status_code': 1002, 'status_msg': 'x'}}));
      expect(await fails(), contains('一分钟只让念 10 次'));
      expect(srv.asks.length, 2);
    });

    test('不给 make 就用填的那家', () async {
      await fill('zhipu');
      final s = Speaker(sink, onError: errs.add)
        ..feed('就一句话。')
        ..end();
      await s.done;
      expect(errs, isEmpty);
      expect(srv.asks.single.body['input'], '就一句话。');
      expect(sink.played.length, 1);
    });
  });
}
