// 陪刷的声音：
//  - [Ear] 听写。先把话变成字，字出来了再去问模型（手机自带的，或者自己填的听写模型）
//  - [LiveTalk] 语音模型。声音直接送过去、声音直接回来，走 WebSocket，通义和 OpenAI 两家的格式
//
// 协议照官方文档写：
//  通义 Qwen-Omni-Realtime  https://help.aliyun.com/zh/model-studio/client-events
//  OpenAI Realtime          https://developers.openai.com/api/docs/guides/realtime-conversations
//  通义听写 qwen3-asr-flash https://help.aliyun.com/zh/model-studio/qwen-asr-api-reference
// 按一下说、再按一下停的状态怎么走，看了 RikkaHub（AGPL-3.0，只看思路没抄代码）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'oops.dart';
import 'talk.dart';
import 'talk_cfg.dart';

/// 裸的 16 位单声道声音套上 WAV 头（听写接口只认带头的）
Uint8List wavOf(Uint8List pcm, int rate) {
  final h = ByteData(44);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  h.setUint32(4, 36 + pcm.length, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little);
  h.setUint16(22, 1, Endian.little);
  h.setUint32(24, rate, Endian.little);
  h.setUint32(28, rate * 2, Endian.little);
  h.setUint16(32, 2, Endian.little);
  h.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  h.setUint32(40, pcm.length, Endian.little);
  return (BytesBuilder(copy: false)
        ..add(h.buffer.asUint8List())
        ..add(pcm))
      .toBytes();
}

/// 这一小段有多响，0~1（按人耳，不是线性的）
double loud(Uint8List pcm) {
  final n = pcm.length ~/ 2;
  if (n == 0) return 0;
  final d = ByteData.sublistView(pcm);
  var s = 0.0;
  for (var i = 0; i < n; i++) {
    final v = d.getInt16(i * 2, Endian.little).toDouble();
    s += v * v;
  }
  final rms = sqrt(s / n);
  if (rms < 1) return 0;
  // -60 分贝以下当没声音
  return ((20 * log(rms / 32768) / ln10 + 60) / 60).clamp(0.0, 1.0);
}

/// 说完了没有：听到过人声，又安静了一会儿，就算说完。
/// 底噪边听边学，风扇声、教室里嗡嗡的也不会一直不收
class Hush {
  Hush({this.wait = const Duration(milliseconds: 1500)});
  final Duration wait;
  double _floor = 1;
  int _talk = 0, _still = 0;

  bool get heard => _talk >= 250;

  /// [ms] 这段多长；返回 true = 该收了
  bool feed(double v, int ms) {
    // 底噪：往下马上跟，往上慢慢爬
    _floor = v < _floor ? v : min(1, _floor + 0.0004 * ms / 10);
    final speaking = v > _floor + 0.13 && v > 0.22;
    if (speaking) {
      _talk += ms;
      _still = 0;
    } else {
      _still += ms;
    }
    return heard && _still >= wait.inMilliseconds;
  }
}

// ----------------------------- 听写 -----------------------------

abstract class Ear {
  /// 一次最多说这么久
  static const longest = Duration(seconds: 60);

  Future<String> start({
    required void Function(String half) onHalf,
    required void Function(double v) onLevel,
    required void Function() onQuiet,
    required void Function() onAsr,
  });

  /// 说完了
  Future<void> finish();

  /// 听到过人声没有。手机自带的听写没人说话会自己收，当成听到了
  bool get heard => true;

  static Future<Ear?> pick(TalkHost h) async {
    final c = TalkCfg.ear;
    switch (TalkCfg.way) {
      case 'system':
        return await h.canHear() ? SystemEar(h) : null;
      case 'cloud':
        return c == null ? null : CloudEar(h, c);
    }
    if (c != null) return CloudEar(h, c);
    return await h.canHear() ? SystemEar(h) : null;
  }
}

/// 手机自带的听写：不花钱，边说边出字。国产手机不一定给别的 App 用
class SystemEar extends Ear {
  SystemEar(this.h);
  final TalkHost h;
  @override
  Future<String> start({
    required void Function(String half) onHalf,
    required void Function(double v) onLevel,
    required void Function() onQuiet,
    required void Function() onAsr,
  }) => h.hear(onHalf, onLevel);

  @override
  Future<void> finish() => h.hearStop();
}

/// 自己填的听写模型：录完一句整段送过去
class CloudEar extends Ear {
  CloudEar(this.h, this.c, {Dio? dio}) : _dio = dio ?? _shared;
  final TalkHost h;
  final ({String base, String key, String model}) c;
  final Dio _dio;
  static final _shared = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 40),
      receiveTimeout: const Duration(seconds: 60),
    ),
  );
  static const rate = 16000;

  final _buf = BytesBuilder(copy: false);
  final _done = Completer<void>();
  bool _spoke = false;

  @override
  bool get heard => _spoke;

  @override
  Future<String> start({
    required void Function(String half) onHalf,
    required void Function(double v) onLevel,
    required void Function() onQuiet,
    required void Function() onAsr,
  }) async {
    final q = Hush();
    var told = false;
    await h.micOpen(
      rate,
      hush: TalkCfg.hush,
      onPcm: (p) {
        if (_done.isCompleted) return;
        _buf.add(p);
        final v = loud(p);
        onLevel(v);
        final end = q.feed(v, p.length * 1000 ~/ (rate * 2));
        _spoke = q.heard;
        if (end && !told) {
          told = true;
          onQuiet();
        }
      },
    );
    await _done.future;
    await h.micClose();
    final pcm = _buf.takeBytes();
    // 一点人声都没有就别送了，省一次钱
    if (!_spoke || pcm.length < rate) return '';
    onAsr();
    return ask(wavOf(pcm, rate));
  }

  @override
  Future<void> finish() async {
    if (!_done.isCompleted) _done.complete();
  }

  /// 通义的听写走聊天接口，别家走 /audio/transcriptions
  bool get byChat => c.model.toLowerCase().startsWith('qwen');

  static String root(String base) {
    var b = base.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    if (b.endsWith('/chat/completions')) b = b.substring(0, b.length - 17);
    if (b.endsWith('/audio/transcriptions')) b = b.substring(0, b.length - 21);
    return (Uri.tryParse(b)?.path ?? '').isEmpty ? '$b/v1' : b;
  }

  Future<String> ask(Uint8List wav) async {
    final auth = {'Authorization': 'Bearer ${c.key}'};
    try {
      final Response<Object?> r;
      if (byChat) {
        r = await _dio.post<Object?>(
          '${root(c.base)}/chat/completions',
          data: {
            'model': c.model,
            'messages': [
              {
                'role': 'user',
                'content': [
                  {
                    'type': 'input_audio',
                    'input_audio': {
                      'data': 'data:audio/wav;base64,${base64Encode(wav)}',
                    },
                  },
                ],
              },
            ],
            'stream': false,
            'asr_options': {'enable_itn': true},
          },
          options: Options(headers: auth),
        );
      } else {
        r = await _dio.post<Object?>(
          '${root(c.base)}/audio/transcriptions',
          data: FormData.fromMap({
            'model': c.model,
            'file': MultipartFile.fromBytes(wav, filename: 'say.wav'),
          }),
          options: Options(headers: auth),
        );
      }
      return textOf(r.data);
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      if (code == null) rethrow; // 没网、超时，外面会说人话
      throw TalkFail(switch (code) {
        401 || 403 => '听写接口不认这个 Key（$code），看看填对没有',
        404 || 400 || 422 => '听写没成功（$code）：地址或者模型名「${c.model}」多半不对，或者这家不支持听写',
        429 => '听写接口说太快了，等一会儿再说（429）',
        _ => '听写接口出错（$code），再说一遍试试',
      });
    }
  }

  static String textOf(Object? d) {
    if (d is String) {
      try {
        d = jsonDecode(d);
      } catch (_) {
        return _clean('$d');
      }
    }
    if (d is! Map) return '';
    final ch = d['choices'];
    if (ch is List && ch.isNotEmpty && ch.first is Map) {
      final m = (ch.first as Map)['message'];
      return _clean('${m is Map ? m['content'] ?? '' : ''}');
    }
    return _clean('${d['text'] ?? ''}');
  }

  /// SenseVoice 会在结尾带一个表示情绪、背景声的表情，还有 <|zh|> 这种标签
  static String _clean(String s) => s
      .replaceAll(RegExp(r'<\|[^|]*\|>'), '')
      .replaceAll(
        RegExp(
          r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{FE0F}]',
          unicode: true,
        ),
        '',
      )
      .trim();
}

// ----------------------------- 语音模型 -----------------------------

typedef WsOpen =
    Future<WebSocket> Function(String url, Map<String, String> headers);

class LiveTalk {
  LiveTalk(
    this.c,
    this.h, {
    required this.system,
    required this.onMe,
    required this.onAi,
    required this.onPhase,
    required this.onTurn,
    required this.onUse,
    required this.onEnd,
    required this.onLevel,
    WsOpen? connect,
  }) : _connect = connect ?? _dial;

  final VoiceCfg c;
  final TalkHost h;
  final String system;

  /// 听出来你说了什么（整句，会越来越全）
  final void Function(String) onMe;

  /// 它说的话，一点点来
  final void Function(String) onAi;
  final void Function(TalkPhase) onPhase;

  /// 一轮说完了；true = 这轮带着屏幕
  final void Function(bool look) onTurn;
  final void Function(int inTok, int outTok) onUse;

  /// 断了；空串 = 正常关的
  final void Function(String why) onEnd;
  final void Function(double) onLevel;
  final WsOpen _connect;

  static Future<WebSocket> _dial(String url, Map<String, String> hd) =>
      WebSocket.connect(url, headers: hd).timeout(const Duration(seconds: 15));

  /// 没人说话这么久就挂断：前面说过的话每轮都要重新算钱，挂断就清零
  static Duration idleFor = const Duration(minutes: 3);

  WebSocket? _ws;
  bool _open = false, _dead = false, _talking = false;
  bool get ready => _open && !_dead;

  /// 麦克风开着
  bool get talking => _talking;
  Completer<void>? _wait;
  Timer? _idle;
  int _sent = 0;

  Uint8List? _img;
  bool _imgSent = false, _turnLook = false;
  bool get hasImage => _img != null || _turnLook;
  void setImage(Uint8List jpg) {
    _img = jpg;
    _imgSent = false;
  }

  void dropImage() => _img = null;

  bool get _oai => c.kind == 'openai';

  Future<void> open() async {
    final w = _wait = Completer<void>();
    final WebSocket ws;
    try {
      ws = await _connect(c.url, {'Authorization': 'Bearer ${c.key}'});
    } on WebSocketException catch (e) {
      throw TalkFail('实时语音模型不让连：Key、地址或者模型名「${c.model}」有一个不对（${e.message}）');
    } on TimeoutException {
      throw const TalkFail('连实时语音模型超时了，看看网络');
    } on SocketException {
      throw const TalkFail('连不上实时语音模型的服务器，看看网络');
    }
    if (_dead) {
      unawaited(ws.close());
      throw const TalkFail('已经关了', quiet: true);
    }
    _ws = ws;
    ws.listen(
      _onMsg,
      onError: (Object e) => _end('语音断了：${Oops.text(e)}'),
      onDone: () => _end(_closeWhy(ws)),
      cancelOnError: true,
    );
    _send(_session());
    await w.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => throw const TalkFail('实时语音模型接通了却没回话，换个模型名试试'),
    );
    _open = true;
    _stir();
  }

  String _closeWhy(WebSocket ws) {
    if (_dead) return '';
    final r = ws.closeReason ?? '';
    return '语音那头挂断了${r.isEmpty ? '' : '：$r'}。再按一下麦克风会重新接通';
  }

  Map<String, dynamic> _session() {
    // 免提：让服务器听你说完没有；平时由你按一下开始、再按一下结束
    final vad = TalkCfg.hands
        ? {'type': 'server_vad', 'threshold': 0.5, 'silence_duration_ms': 800}
        : null;
    return {
      'type': 'session.update',
      'session': _oai
          ? {
              'type': 'realtime',
              'model': c.model,
              'output_modalities': ['audio'],
              'instructions': system,
              'audio': {
                'input': {
                  'format': {'type': 'audio/pcm', 'rate': c.inRate},
                  'turn_detection': vad,
                  'transcription': {'model': 'gpt-4o-mini-transcribe'},
                },
                'output': {
                  'format': {'type': 'audio/pcm', 'rate': c.outRate},
                  if (c.voice.isNotEmpty) 'voice': c.voice,
                },
              },
            }
          : {
              'modalities': ['text', 'audio'],
              if (c.voice.isNotEmpty) 'voice': c.voice,
              'input_audio_format': 'pcm',
              'output_audio_format': 'pcm',
              'instructions': system,
              'turn_detection': vad,
              'input_audio_transcription': {
                'model': 'qwen3-asr-flash-realtime',
              },
            },
    };
  }

  void _send(Map<String, dynamic> m) {
    if (_dead) return;
    try {
      _ws?.add(jsonEncode(m));
    } catch (_) {
      // 正好断了，onDone 会报
    }
  }

  /// 一有动静就重新计时
  void _stir() {
    _idle?.cancel();
    _idle = Timer(idleFor, () => _end('', byIdle: true));
  }

  // ---------------- 你说 ----------------

  Future<void> beginTalk() async {
    _stir();
    _sent = 0;
    _talking = true;
    await _shutUp();
    onPhase(TalkPhase.hearing);
    try {
      await h.micOpen(
        c.inRate,
        echo: true,
        // 免提时一直开着麦，不能一直让 B站 停着
        hush: TalkCfg.hush && !TalkCfg.hands,
        onPcm: (p) {
          if (!_talking || _dead) return;
          _sent += p.length;
          _send({
            'type': 'input_audio_buffer.append',
            'audio': base64Encode(p),
          });
          if (TalkCfg.hands) _giveImage();
          onLevel(loud(p));
        },
      );
    } catch (_) {
      _talking = false;
      rethrow;
    }
  }

  /// 说完了：把这段交上去，要它回
  Future<void> endTalk() async {
    if (!_talking) return;
    _talking = false;
    await h.micClose();
    if (TalkCfg.hands) {
      // 免提时再按一下 = 不聊了，闭麦
      onPhase(TalkPhase.idle);
      return;
    }
    if (_sent < c.inRate * 2 * 3 ~/ 10) {
      // 不到 0.3 秒，多半是点错了
      _send({'type': 'input_audio_buffer.clear'});
      onPhase(TalkPhase.idle);
      return;
    }
    _giveImage();
    _send({'type': 'input_audio_buffer.commit'});
    _send({'type': 'response.create'});
    onPhase(TalkPhase.thinking);
    _stir();
  }

  /// 通义规定：先送过一段声音才能送图
  void _giveImage() {
    final i = _img;
    if (i == null || _imgSent || _sent == 0) return;
    _imgSent = true;
    _turnLook = true;
    _img = null;
    if (_oai) {
      _send({
        'type': 'conversation.item.create',
        'item': {
          'type': 'message',
          'role': 'user',
          'content': [
            {
              'type': 'input_image',
              'image_url': 'data:image/jpeg;base64,${base64Encode(i)}',
            },
          ],
        },
      });
    } else {
      _send({'type': 'input_image_buffer.append', 'image': base64Encode(i)});
    }
  }

  // ---------------- 它说 ----------------

  bool _replying = false, _drop = false;

  /// 让它闭嘴（你开口了，或者点了停）
  Future<void> _shutUp() async {
    if (_replying) {
      _drop = true;
      _send({'type': 'response.cancel'});
    }
    await h.playStop();
  }

  void cancel() {
    if (_talking) {
      _talking = false;
      unawaited(h.micClose().catchError((_) {}));
      _send({'type': 'input_audio_buffer.clear'});
    }
    unawaited(_shutUp());
  }

  void _onMsg(dynamic raw) {
    if (raw is! String || _dead) return;
    final Map j;
    try {
      j = jsonDecode(raw) as Map;
    } catch (_) {
      return;
    }
    _stir();
    switch ('${j['type']}') {
      case 'session.updated':
        if (!(_wait?.isCompleted ?? true)) _wait!.complete();
      case 'error':
        _onErr(j['error']);
      case 'input_audio_buffer.speech_started':
        // 免提时你一开口，它就停
        if (TalkCfg.hands) {
          unawaited(_shutUp());
          onPhase(TalkPhase.hearing);
        }
      case 'conversation.item.input_audio_transcription.delta':
        // 通义给「定了的 + 还没定的」整句；OpenAI 给一小截一小截的
        if (j['text'] != null || j['stash'] != null) {
          _heard = '${j['text'] ?? ''}${j['stash'] ?? ''}';
        } else {
          _heard += '${j['delta'] ?? ''}';
        }
        if (_heard.isNotEmpty) onMe(_heard);
      case 'conversation.item.input_audio_transcription.completed':
        final t = '${j['transcript'] ?? ''}'.trim();
        if (t.isNotEmpty) onMe(t);
        _heard = '';
      case 'response.created':
        _replying = true;
        _drop = false;
        _spoken = false;
        onPhase(TalkPhase.thinking);
      case 'response.audio_transcript.delta' ||
          'response.output_audio_transcript.delta' ||
          'response.text.delta' ||
          'response.output_text.delta':
        if (!_drop) onAi('${j['delta'] ?? ''}');
      case 'response.audio.delta' || 'response.output_audio.delta':
        if (_drop) return;
        if (!_spoken) {
          _spoken = true;
          onPhase(TalkPhase.speaking);
        }
        unawaited(
          h
              .play(base64Decode('${j['delta'] ?? ''}'), c.outRate)
              .catchError((_) {}),
        );
      case 'response.done':
        unawaited(_replyDone(j['response']));
    }
  }

  String _heard = '';
  bool _spoken = false;

  Future<void> _replyDone(Object? r) async {
    _replying = false;
    final look = _turnLook;
    _turnLook = false;
    if (r is Map) {
      final u = r['usage'];
      if (u is Map) {
        int n(Object? v) => v is num ? v.toInt() : 0;
        onUse(n(u['input_tokens']), n(u['output_tokens']));
      }
      if (r['status'] == 'failed') {
        final e = (r['status_details'] as Map?)?['error'];
        _onErr(e ?? const {'message': '这句没回出来'});
        return;
      }
    }
    onTurn(look);
    if (_drop) return;
    // 声音还没播完，等它说完再算完
    final left = await h.playLeft();
    if (left > 0) await Future<void>.delayed(Duration(milliseconds: left));
    if (_dead || _replying || (_talking && !TalkCfg.hands)) return;
    onPhase(_talking ? TalkPhase.hearing : TalkPhase.idle);
  }

  void _onErr(Object? e) {
    final m = e is Map ? '${e['message'] ?? ''}' : '';
    final code = e is Map ? '${e['code'] ?? ''}' : '';
    // 它已经说完了我们才喊停，服务器会报「没有可取消的」，不算事
    if (code.contains('cancel') || m.contains('cancel')) return;
    final w = _wait;
    if (w != null && !w.isCompleted) {
      w.completeError(TalkFail('实时语音模型不肯开始：$m'));
      return;
    }
    _end('实时语音模型报错：${m.isEmpty ? code : m}');
  }

  void _end(String why, {bool byIdle = false}) {
    if (_dead) return;
    _dead = true;
    _idle?.cancel();
    final w = _wait;
    if (w != null && !w.isCompleted) {
      w.completeError(TalkFail(why.isEmpty ? '语音断了' : why));
    }
    _talking = false;
    unawaited(h.micClose().catchError((_) {}));
    unawaited(_ws?.close().catchError((_) {}) ?? Future.value());
    onEnd(byIdle ? '' : why);
  }

  Future<void> close() async {
    if (_dead) return;
    _dead = true;
    _idle?.cancel();
    if (_talking) {
      _talking = false;
      try {
        await h.micClose();
      } catch (_) {}
    }
    try {
      await h.playStop();
      await _ws?.close();
    } catch (_) {}
  }
}
