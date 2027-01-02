// 字变成声音：照 voice_cfg.dart 里填的那家去请求，拿回 16 位单声道的裸声音（或者 MP3）。
// 只管合成，不管播放，放在 speaker.dart。
//
// 各家的写法都照官方文档（地址在 voice_cfg.dart 每家旁边）：
//  OpenAI 格式：/audio/speech，直接回声音文件。要 wav 不要 pcm：wav 自己带着采样率，中转站给错了也能认
//  通义：回一个声音文件的地址，再去下一次
//  MiniMax：声音是十六进制的字，出错也回 200，要看 base_resp
//  豆包：一行行 JSON，声音一截截来，出错也可能是 200
//  MiMo、Gemini：聊天接口的样子，声音是 base64
// 万一回来的是 mp3、ogg，用自带的 FFmpeg 转。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'api.dart' show friendly;
import 'ff.dart';
import 'logsafe.dart';
import 'oops.dart';
import 'talk_voice.dart' show wavOf;
import 'voice_cfg.dart';

/// 裸声音：16 位、单声道、小端
class VoicePcm {
  final Uint8List pcm;
  final int rate;
  const VoicePcm(this.pcm, this.rate);

  int get ms => rate <= 0 ? 0 : pcm.length * 500 ~/ rate;
}

/// 按句子切成每段不超过 [max] 字
List<String> cutText(String text, {int max = 1200}) {
  final parts = text.split(RegExp(r'(?<=[。！？!?；;\n])'));
  final out = <String>[];
  var cur = StringBuffer();
  for (final p in parts) {
    if (cur.length + p.length > max && cur.isNotEmpty) {
      out.add(cur.toString().trim());
      cur = StringBuffer();
    }
    if (p.length > max) {
      for (var i = 0; i < p.length; i += max) {
        out.add(p.substring(i, (i + max).clamp(0, p.length)).trim());
      }
    } else {
      cur.write(p);
    }
  }
  if (cur.toString().trim().isNotEmpty) out.add(cur.toString().trim());
  return out.where((s) => s.isNotEmpty).toList();
}

bool _tagAt(Uint8List b, int at, String s) {
  if (b.length < at + s.length) return false;
  for (var i = 0; i < s.length; i++) {
    if (b[at + i] != s.codeUnitAt(i)) return false;
  }
  return true;
}

/// 拆 WAV。一块一块往后找，不假定声音从第 44 个字节开始；
/// 边合成边给的 WAV 长度常写成 0xFFFFFFFF 或 0，那就一直取到末尾。
/// 双声道混成单声道，8 / 24 / 32 位和浮点都转成 16 位。
/// 不是 WAV、或者里面是压缩过的格式，返回 null
VoicePcm? wavPcm(Uint8List b) {
  if (!_tagAt(b, 0, 'RIFF') || !_tagAt(b, 8, 'WAVE')) return null;
  final d = ByteData.sublistView(b);
  var at = 12, kind = 0, ch = 0, rate = 0, bits = 0;
  while (at + 8 <= b.length) {
    final body = at + 8;
    final n = d.getUint32(at + 4, Endian.little);
    if (_tagAt(b, at, 'fmt ') && body + 16 <= b.length) {
      kind = d.getUint16(body, Endian.little);
      ch = d.getUint16(body + 2, Endian.little);
      rate = d.getUint32(body + 4, Endian.little);
      bits = d.getUint16(body + 14, Endian.little);
      // 扩展格式：真正的格式写在后面
      if (kind == 0xFFFE && n >= 40 && body + 26 <= b.length) {
        kind = d.getUint16(body + 24, Endian.little);
      }
    } else if (_tagAt(b, at, 'data')) {
      if (ch < 1 || rate < 1) return null;
      final left = b.length - body;
      final size = n == 0 || n > left ? left : n;
      final pcm = _to16(
        Uint8List.sublistView(b, body, body + size),
        kind,
        ch,
        bits,
      );
      return pcm == null ? null : VoicePcm(pcm, rate);
    }
    at = body + n + (n & 1); // 每块都补齐到偶数
  }
  return null;
}

Uint8List? _to16(Uint8List b, int kind, int ch, int bits) {
  if (kind != 1 && kind != 3) return null;
  final d = ByteData.sublistView(b);
  final double Function(int at) one;
  switch ((kind, bits)) {
    case (1, 16):
      if (ch == 1) return b.sublist(0, b.length & ~1);
      one = (at) => d.getInt16(at, Endian.little).toDouble();
    case (1, 8):
      one = (at) => (d.getUint8(at) - 128) * 256.0;
    case (1, 24):
      one = (at) => d.getInt16(at + 1, Endian.little).toDouble();
    case (1, 32):
      one = (at) => d.getInt32(at, Endian.little) / 65536;
    case (3, 32):
      one = (at) => d.getFloat32(at, Endian.little) * 32767;
    case (3, 64):
      one = (at) => d.getFloat64(at, Endian.little) * 32767;
    default:
      return null;
  }
  final w = bits ~/ 8, n = b.length ~/ (w * ch);
  final out = ByteData(n * 2);
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    for (var c = 0; c < ch; c++) {
      s += one((i * ch + c) * w);
    }
    final v = s / ch;
    out.setInt16(
      i * 2,
      v.isNaN ? 0 : v.round().clamp(-32768, 32767),
      Endian.little,
    );
  }
  return out.buffer.asUint8List();
}

/// 换个采样率。念话用的，两点之间连直线就够了
Uint8List reRate(Uint8List pcm, int from, int to) {
  final n = pcm.length ~/ 2;
  if (from == to || from < 1 || to < 1 || n == 0) return pcm;
  final d = ByteData.sublistView(pcm);
  int at(int i) => d.getInt16(min(i, n - 1) * 2, Endian.little);
  final m = n * to ~/ from;
  final out = ByteData(m * 2);
  for (var i = 0; i < m; i++) {
    final x = i * from, k = x ~/ to;
    final a = at(k);
    out.setInt16(
      i * 2,
      a + (at(k + 1) - a) * (x % to) ~/ to,
      Endian.little,
    );
  }
  return out.buffer.asUint8List();
}

/// 拿回来的东西
class _Got {
  final Uint8List b;

  /// 不是 null = 说好了是裸声音，这是采样率
  final int? raw;
  const _Got(this.b, [this.raw]);
}

/// 说太快了 / 那边挤满了，等一下能再试一次的
class _Busy implements Exception {
  final String why;
  final Duration? wait;
  const _Busy(this.why, [this.wait]);
}

/// 就这一段念不了（那边嫌内容敏感、全是怪字），别的段不受影响
class VoiceSkip extends StateError {
  VoiceSkip(super.message);
}

/// 出错以后怎么办：算了 / 等一下再试一次 / 跳过这一段
enum _Act { stop, again, skip }

class VoiceOut {
  VoiceOut._();

  /// 填好了，能用
  static bool get ready => VoiceSet.use != null;

  /// 「通义千问 · qwen3-tts-flash」
  static String get label => VoiceSet.use?.label ?? '';

  /// 填的模型名；没填好是空的
  static String get model => VoiceSet.use?.model ?? '';

  /// 一次最多送几个字
  static int get max => VoiceSet.use?.maker.max ?? 1200;

  /// 一句句念的时候凑到几个字才送
  static int get enough => VoiceSet.use?.maker.enough ?? 14;

  /// 说太快了，歇多久再试那一次
  @visibleForTesting
  static Duration rest = const Duration(milliseconds: 1500);

  static final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 60),
      responseType: ResponseType.bytes,
      validateStatus: (_) => true, // 出错的原话在正文里，自己看
    ),
  );

  static VoiceUse _need() {
    final u = VoiceSet.use;
    if (u == null) throw StateError(VoiceSet.notReadyWhy);
    return u;
  }

  /// 已经取消了就抛 dio 的取消错误，和请求半路取消时一个样
  static void _gone(CancelToken? c) {
    final e = c?.cancelError;
    if (e != null) throw e;
  }

  /// 一段字变成裸声音。太长会切开来要、再接上。
  /// 失败抛 [StateError]，话能直接给人看；取消抛 dio 的取消错误。
  /// [patient] = 那边嫌请求太快时多等几回（最多半分钟）：念到一半，停一会儿接着念比断掉强
  static Future<VoicePcm> pcm(
    String text, {
    CancelToken? cancel,
    bool patient = false,
  }) async {
    final u = _need();
    final parts = cutText(text, max: u.maker.max);
    if (parts.isEmpty) throw StateError('没有能念的字');
    final all = <VoicePcm>[];
    for (final p in parts) {
      all.add(
        await _pcmOf(
          u,
          await _ask(u, p, false, cancel, patient: patient),
          cancel,
        ),
      );
    }
    if (all.length == 1) return all.single;
    // 同一家、同一个模型，采样率都一样
    final b = BytesBuilder(copy: false);
    for (final v in all) {
      b.add(v.pcm);
    }
    return VoicePcm(b.toBytes(), all.first.rate);
  }

  /// 一段字变成 MP3（复习音频用）
  static Future<Uint8List> mp3(String text, {CancelToken? cancel}) async {
    final u = _need();
    if (cutText(text, max: u.maker.max).length == 1 && _givesMp3(u)) {
      final g = await _ask(u, text.trim(), true, cancel);
      if (!_tagAt(g.b, 0, 'RIFF')) {
        if (g.b.length < 200) throw StateError('${u.maker.name}回来的不是声音');
        return g.b;
      }
      final v = await _pcmOf(u, g, cancel); // 要的是 mp3，给的是 wav
      return _toMp3(v, cancel);
    }
    return _toMp3(await pcm(text, cancel: cancel), cancel);
  }

  static Future<Uint8List> _toMp3(VoicePcm v, CancelToken? cancel) => _ff(
    wavOf(v.pcm, v.rate),
    const [],
    const ['-c:a', 'libmp3lame', '-q:a', '5'],
    'mp3',
    cancel,
  );

  /// 这几家不会直接给 MP3
  static bool _givesMp3(VoiceUse u) => switch (u.maker.wire) {
    VoiceWire.mimo || VoiceWire.gemini => false,
    VoiceWire.qwen => !_qwenChat(u),
    _ => u.maker.id != 'zhipu',
  };

  /// 这几家的接口没有语速，拿回来自己调
  static bool _noSpeed(VoiceUse u) => switch (u.maker.wire) {
    VoiceWire.mimo || VoiceWire.gemini => true,
    VoiceWire.qwen => _qwenChat(u),
    _ => false,
  };

  static Future<VoicePcm> _pcmOf(VoiceUse u, _Got g, CancelToken? c) async {
    final b = g.b;
    VoicePcm v;
    final wav = wavPcm(b);
    if (wav != null) {
      v = wav;
    } else if (g.raw != null && !_tagAt(b, 0, 'RIFF')) {
      v = VoicePcm(
        b.length.isEven ? b : b.sublist(0, b.length - 1),
        g.raw!,
      );
    } else if (_packed(b)) {
      const rate = 24000;
      v = VoicePcm(
        await _ff(
          b,
          const [],
          const ['-vn', '-ac', '1', '-ar', '$rate', '-f', 's16le'],
          'pcm',
          c,
        ),
        rate,
      );
    } else {
      throw StateError('${u.maker.name}回来的不是声音，看看模型名「${u.model}」是不是语音合成的');
    }
    if (v.pcm.isEmpty) throw StateError('${u.maker.name}回来的声音是空的，再试一次');
    if (u.speed == 1 || !_noSpeed(u)) return v;
    try {
      return VoicePcm(
        await _ff(
          v.pcm,
          ['-f', 's16le', '-ar', '${v.rate}', '-ac', '1'],
          ['-af', 'atempo=${u.speed.toStringAsFixed(2)}', '-f', 's16le'],
          'pcm',
          c,
        ),
        v.rate,
      );
    } on StateError catch (e) {
      // 调不了语速就照原样念，总比不出声好
      Oops.note('语音朗读', '语速没调成', e.message);
      return v;
    }
  }

  /// 看开头认出来是压缩过的声音：mp3、aac、ogg、flac、m4a，还有内容是压缩过的 wav
  static bool _packed(Uint8List b) =>
      _tagAt(b, 0, 'ID3') ||
      b.length > 1 && b[0] == 0xFF && b[1] & 0xE0 == 0xE0 ||
      _tagAt(b, 0, 'OggS') ||
      _tagAt(b, 0, 'fLaC') ||
      _tagAt(b, 4, 'ftyp') ||
      _tagAt(b, 0, 'RIFF');

  /// 过一遍 FFmpeg：[pre] 说清楚进来的是什么，[mid] 说要变成什么
  static Future<Uint8List> _ff(
    Uint8List b,
    List<String> pre,
    List<String> mid,
    String ext,
    CancelToken? cancel,
  ) async {
    _gone(cancel);
    final dir = await (await getTemporaryDirectory()).createTemp('voice_');
    try {
      final src = File('${dir.path}/in'), out = File('${dir.path}/out.$ext');
      await src.writeAsBytes(b);
      final t = await Ff.start([
        '-y',
        ...pre,
        '-i',
        src.path,
        ...mid,
        out.path,
      ], stall: const Duration(seconds: 30));
      unawaited(cancel?.whenCancel.then((_) => t.cancel()));
      final r = await t.done;
      _gone(cancel);
      if (!r.ok) throw StateError('声音转不过来：${r.tail}');
      return await out.readAsBytes();
    } on FileSystemException catch (e) {
      throw StateError('声音转换时${friendly(e)}');
    } finally {
      try {
        await dir.delete(recursive: true);
      } catch (_) {
        // 临时文件夹，删不掉系统会清
      }
    }
  }

  // ---------------- 请求 ----------------

  static Future<_Got> _ask(
    VoiceUse u,
    String text,
    bool mp3,
    CancelToken? cancel, {
    bool patient = false,
  }) async {
    final waits = patient ? const [1, 3, 6, 10] : const [1];
    for (var i = 0; ; i++) {
      final again = i > 0;
      _gone(cancel);
      try {
        return await switch (u.maker.wire) {
          VoiceWire.openai || VoiceWire.azure => _openai(u, text, mp3, cancel),
          VoiceWire.qwen => _qwen(u, text, mp3, cancel),
          VoiceWire.minimax => _minimax(u, text, mp3, cancel),
          VoiceWire.volc => _volc(u, text, mp3, cancel),
          VoiceWire.mimo => _mimo(u, text, cancel),
          VoiceWire.gemini => _gemini(u, text, cancel),
        };
      } on _Busy catch (e) {
        if (i >= waits.length) throw StateError(e.why);
        final t = Future<void>.delayed(e.wait ?? rest * waits[i]);
        await (cancel == null ? t : Future.any([t, cancel.whenCancel]));
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel) rethrow;
        // 网抖了一下、连着的线被那边掐了：再来一次多半就好，别为这个把后面的都丢了
        final blip =
            e.type == DioExceptionType.connectionError || e.error is IOException;
        if (again || !blip) throw StateError(_netWhy(u, e));
        final t = Future<void>.delayed(rest);
        await (cancel == null ? t : Future.any([t, cancel.whenCancel]));
      } on FormatException catch (e) {
        // 报错里会带着原文，可能还抄着 Key
        Oops.note(
          '语音朗读',
          '${u.maker.name}回来的东西看不懂',
          _mask(e.message, u.key),
        );
        throw StateError('${u.maker.name}回来的东西看不懂，看看地址填对没有');
      }
    }
  }

  static String _netWhy(VoiceUse u, DioException e) {
    final c = e.error;
    if (c is FormatException || c is ArgumentError) {
      return '${u.maker.name}的地址或者 Key 里有不该有的字，重新复制一遍';
    }
    return '${u.maker.name}：${friendly(e)}';
  }

  static Future<Response<List<int>>> _post(
    String url,
    Map<String, Object?> body,
    Map<String, String> headers,
    CancelToken? cancel, {
    bool slow = false,
  }) => _dio.post<List<int>>(
    url,
    data: body,
    cancelToken: cancel,
    options: Options(
      headers: headers,
      contentType: 'application/json',
      // 复习音频一段有上千字，等久一点
      receiveTimeout: slow ? const Duration(minutes: 3) : null,
    ),
  );

  static Uint8List _bytes(Response<List<int>> r) {
    final d = r.data ?? const <int>[];
    return d is Uint8List ? d : Uint8List.fromList(d);
  }

  static String _textOf(Response<List<int>> r) =>
      utf8.decode(_bytes(r), allowMalformed: true);

  /// 回来的是 JSON：出错就抛，没错就给出来
  static Map _json(VoiceUse u, Response<List<int>> r) {
    final j = _read(_textOf(r));
    _check(u, r, j);
    if (j is! Map) throw const FormatException('不是一份 JSON');
    return j;
  }

  /// 正文读成 JSON；读不成就原样给，网页不要（不把一整页甩给人看）
  static Object? _read(String t) {
    try {
      return jsonDecode(t);
    } catch (_) {
      // 豆包 3.0 出错时也是一行行的，第一行就够看了
      for (final j in t.startsWith('{') ? _jsons(t) : const <Map>[]) {
        return j;
      }
      return t.trimLeft().startsWith('<') ? '' : t;
    }
  }

  /// 网址整理：去掉空格、末尾的斜杠、多贴进来的接口名
  static String _root(String base, {bool gemini = false}) {
    var b = base.trim();
    if (!b.contains('://')) b = 'https://$b';
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    for (final t in [
      '/chat/completions',
      '/audio/speech',
      if (gemini) '/openai', // 它给聊天用的地址多这一截
    ]) {
      if (b.endsWith(t)) b = b.substring(0, b.length - t.length);
    }
    return b;
  }

  static String _origin(String base) {
    final u = Uri.parse(_root(base));
    return '${u.scheme}://${u.authority}';
  }

  /// 请求哪个地址
  static String urlOf(VoiceUse u) {
    final m = Uri.encodeComponent(u.model);
    switch (u.maker.wire) {
      case VoiceWire.azure:
        final b = _root(u.base);
        return '$b/openai/deployments/${u.model}/audio/speech?api-version=${u.apiVersion}';
      case VoiceWire.openai:
        final b = _root(u.base);
        return Uri.parse(b).path.isEmpty
            ? '$b/v1/audio/speech'
            : '$b/audio/speech';
      case VoiceWire.qwen:
        // 聊天用的是 /compatible-mode/v1，语音在同一个网站的 /api/v1 下面
        return '${_origin(u.base)}/api/v1/services/'
            '${_qwenChat(u) ? 'aigc/multimodal-generation/generation' : 'audio/tts/SpeechSynthesizer'}';
      case VoiceWire.minimax:
        return '${_origin(u.base)}/v1/t2a_v2';
      case VoiceWire.volc:
        final b = u.base.isEmpty ? null : _origin(u.base);
        return _volc3(u)
            ? '${b ?? 'https://voice.cn-beijing.volces.com'}'
                  '/api/v3/text-to-speech/${Uri.encodeComponent(u.voice)}/streaming'
            : '${b ?? 'https://openspeech.bytedance.com'}/api/v3/tts/unidirectional';
      case VoiceWire.mimo:
        final b = _root(u.base);
        return Uri.parse(b).path.isEmpty
            ? '$b/v1/chat/completions'
            : '$b/chat/completions';
      case VoiceWire.gemini:
        return '${_root(u.base, gemini: true)}/models/$m:generateContent';
    }
  }

  static Map<String, String> _bearer(VoiceUse u) => {
    if (u.key.isNotEmpty) 'Authorization': 'Bearer ${u.key}',
  };

  static Future<_Got> _openai(
    VoiceUse u,
    String text,
    bool mp3,
    CancelToken? cancel,
  ) async {
    final id = u.maker.id;
    var voice = u.voice;
    // 硅基流动的音色要写成「模型名:音色」
    if (id == 'siliconflow' && !voice.contains(':')) {
      voice = '${u.model}:$voice';
    }
    // 阶跃把括号里的字当成「怎么念」的指示，不念出来：(x+1) 就没声了
    if (id == 'step') text = text.replaceAll(RegExp(r'[()（）]'), ' ');
    final r = await _post(
      urlOf(u),
      {
        'model': u.model,
        'voice': voice,
        'input': text,
        'response_format': mp3 ? 'mp3' : 'wav',
        if (u.speed != 1) 'speed': u.speed,
        if (id == 'siliconflow') ...{
          'stream': false,
          // 不说的话 wav 给 44100，白白大一倍
          if (!mp3) 'sample_rate': 24000,
        },
      },
      u.maker.wire == VoiceWire.azure ? {'api-key': u.key} : _bearer(u),
      cancel,
      slow: mp3,
    );
    final b = _bytes(r);
    // 有的中转站出错也回 200，正文是一段 JSON 或网页
    final odd = b.isNotEmpty && (b[0] == 0x7B || b[0] == 0x3C);
    if (r.statusCode != 200 || odd) {
      _check(u, r, _read(_textOf(r)));
      throw StateError('${u.maker.name}回来的不是声音，看看地址和模型名');
    }
    return _Got(b);
  }

  /// qwen3-tts 和 qwen-audio / cosyvoice 是两个接口
  static bool _qwenChat(VoiceUse u) =>
      u.model.startsWith('qwen3-tts') || u.model.startsWith('qwen-tts');

  static Future<_Got> _qwen(
    VoiceUse u,
    String text,
    bool mp3,
    CancelToken? cancel,
  ) async {
    final j = _json(
      u,
      await _post(
        urlOf(u),
        {
          'model': u.model,
          'input': {
            'text': text,
            'voice': u.voice,
            if (!_qwenChat(u)) ...{
              'format': mp3 ? 'mp3' : 'wav',
              'sample_rate': 24000,
              if (u.speed != 1) 'rate': u.speed,
            },
          },
        },
        _bearer(u),
        cancel,
        slow: mp3,
      ),
    );
    final out = j['output'];
    final a = out is Map ? out['audio'] : null;
    final url = a is Map ? '${a['url'] ?? ''}' : '';
    if (url.isEmpty) throw StateError('${u.maker.name}没给声音，再试一次');
    var at = Uri.parse(url);
    // 它给的是 http 的，同一个文件 https 也能下
    if (at.scheme == 'http' && at.host.endsWith('.aliyuncs.com')) {
      at = at.replace(scheme: 'https');
    }
    // 临时下载地址，不用、也不能带 Key
    final r = await _dio.get<List<int>>('$at', cancelToken: cancel);
    if (r.statusCode != 200) {
      throw StateError('${u.maker.name}的声音做好了，没下载下来（${r.statusCode}），再试一次');
    }
    return _Got(_bytes(r));
  }

  static Future<_Got> _minimax(
    VoiceUse u,
    String text,
    bool mp3,
    CancelToken? cancel,
  ) async {
    const rate = 24000;
    // 看不见的字、自造的字多了（超过一成）它整段不念
    text = text
        .replaceAll(
          RegExp(
            r'[\u0000-\u0008\u000b-\u001f\u007f\u200b-\u200f\u2028-\u202e'
            r'\u2060-\u206f\ue000-\uf8ff\ufe00-\ufe0f\ufeff]',
          ),
          '',
        )
        // 英文括号里的拼音、(laughs) 这些它当成「怎么念」，不念出来；换成中文括号就没事了
        .replaceAll('(', '（')
        .replaceAll(')', '）');
    if (text.trim().isEmpty) throw VoiceSkip('没有能念的字');
    final j = _json(
      u,
      await _post(
        urlOf(u),
        {
          'model': u.model,
          'text': text,
          'stream': false,
          'voice_setting': {
            'voice_id': u.voice,
            'speed': u.speed,
            'vol': 1,
            'pitch': 0,
          },
          'audio_setting': {
            'sample_rate': mp3 ? 32000 : rate,
            'format': mp3 ? 'mp3' : 'pcm',
            'channel': 1,
          },
          'language_boost': 'auto',
          'output_format': 'hex',
        },
        _bearer(u),
        cancel,
        slow: mp3,
      ),
    );
    final d = j['data'];
    final hex = d is Map ? '${d['audio'] ?? ''}' : '';
    if (hex.isEmpty) throw StateError('${u.maker.name}没给声音，再试一次');
    // 中转站有时不照着要的给：以它自己报的格式、采样率为准，不然会变成一阵噪音
    final x = j['extra_info'];
    final kind = x is Map ? '${x['audio_format'] ?? ''}' : '';
    final hz = x is Map ? x['audio_sample_rate'] : null;
    return _Got(
      _unhex(hex),
      mp3 || kind.isNotEmpty && kind != 'pcm'
          ? null
          : hz is int && hz >= 8000
          ? hz
          : rate,
    );
  }

  static Uint8List _unhex(String s) {
    int one(int c) => switch (c) {
      >= 0x30 && <= 0x39 => c - 0x30,
      >= 0x61 && <= 0x66 => c - 0x57,
      >= 0x41 && <= 0x46 => c - 0x37,
      _ => throw const FormatException('不是十六进制'),
    };
    final b = Uint8List(s.length ~/ 2);
    for (var i = 0; i < b.length; i++) {
      b[i] = one(s.codeUnitAt(i * 2)) << 4 | one(s.codeUnitAt(i * 2 + 1));
    }
    return b;
  }

  /// 3.0 换了一套接口
  static bool _volc3(VoiceUse u) => u.model.contains('tts-3');

  static Future<_Got> _volc(
    VoiceUse u,
    String text,
    bool mp3,
    CancelToken? cancel,
  ) async {
    final fmt = {'format': mp3 ? 'mp3' : 'pcm', 'sample_rate': 24000};
    final three = _volc3(u);
    // 老控制台给的是两样：应用编号（全是数字）和 Access Token
    final old = RegExp(r'^(\d+):(.+)$').firstMatch(u.key);
    final r = await _post(
      urlOf(u),
      three
          ? {
              'text': text,
              'model_id': u.model,
              'output_format': fmt,
              if (u.speed != 1) 'voice_settings': {'speed': u.speed},
            }
          : {
              'req_params': {
                'text': text,
                'speaker': u.voice,
                'audio_params': {
                  ...fmt,
                  // -50 是一半，0 是原速，100 是两倍
                  'speech_rate': ((u.speed - 1) * 100).round(),
                },
              },
            },
      {
        if (old != null && !three) ...{
          'X-Api-App-Id': old[1]!,
          'X-Api-Access-Key': old[2]!,
        } else
          'X-Api-Key': u.key,
        if (three)
          'X-Request-Id': _uuid()
        else ...{
          'X-Api-Resource-Id': u.model,
          'X-Api-Request-Id': _uuid(),
        },
      },
      cancel,
      slow: mp3,
    );
    final t = _textOf(r);
    if (r.statusCode != 200) _check(u, r, _read(t));
    final out = BytesBuilder(copy: false);
    for (final j in _jsons(t)) {
      final code = '${j['code'] ?? 0}';
      if (j['error'] != null || code != '0' && code != '20000000') {
        _check(u, r, j, bad: true);
      }
      final a = j[three ? 'audio' : 'data'];
      if (a is String && a.isNotEmpty) out.add(base64Decode(a));
    }
    if (out.isEmpty) throw StateError('${u.maker.name}没给声音，再试一次');
    return _Got(out.toBytes(), mp3 ? null : 24000);
  }

  /// 一串 JSON 挨个拿出来。文档没说 2.0 那个接口中间用什么隔开，所以自己数括号
  static Iterable<Map> _jsons(String s) sync* {
    var depth = 0, from = 0;
    var str = false;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (str) {
        if (c == 0x5C) {
          i++;
        } else if (c == 0x22) {
          str = false;
        }
      } else if (c == 0x22 && depth > 0) {
        str = true;
      } else if (c == 0x7B) {
        if (depth++ == 0) from = i;
      } else if (c == 0x7D && depth > 0 && --depth == 0) {
        final j = jsonDecode(s.substring(from, i + 1));
        if (j is Map) yield j;
      }
    }
  }

  static String _uuid() {
    final r = Random.secure();
    final b = [for (var i = 0; i < 16; i++) r.nextInt(256)];
    b[6] = b[6] & 0x0F | 0x40;
    b[8] = b[8] & 0x3F | 0x80;
    final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}'
        '-${h.substring(16, 20)}-${h.substring(20)}';
  }

  static Future<_Got> _mimo(
    VoiceUse u,
    String text,
    CancelToken? cancel,
  ) async {
    final j = _json(
      u,
      await _post(
        urlOf(u),
        {
          'model': u.model,
          // 要念的字放在 assistant 里；放在 user 里会被当成「怎么念」的要求
          'messages': [
            {'role': 'assistant', 'content': text},
          ],
          'audio': {
            'format': 'wav',
            if (u.voice.isNotEmpty) 'voice': u.voice,
          },
        },
        // 官方例子用 api-key，中转站多半只认 Bearer，两个都带上
        {'api-key': u.key, ..._bearer(u)},
        cancel,
      ),
    );
    final l = j['choices'];
    final m = l is List && l.isNotEmpty && l.first is Map
        ? (l.first as Map)['message']
        : null;
    final a = m is Map ? m['audio'] : null;
    final d = a is Map ? '${a['data'] ?? ''}' : '';
    if (d.isEmpty) throw StateError('${u.maker.name}没给声音，再试一次');
    return _Got(base64Decode(d));
  }

  static Future<_Got> _gemini(
    VoiceUse u,
    String text,
    CancelToken? cancel,
  ) async {
    final j = _json(
      u,
      await _post(
        urlOf(u),
        {
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': text},
              ],
            },
          ],
          'generationConfig': {
            'responseModalities': ['AUDIO'],
            'speechConfig': {
              'voiceConfig': {'voice': u.voice},
            },
          },
        },
        {'x-goog-api-key': u.key},
        cancel,
      ),
    );
    final l = j['candidates'];
    final c = l is List && l.isNotEmpty && l.first is Map
        ? (l.first as Map)['content']
        : null;
    final ps = c is Map && c['parts'] is List ? c['parts'] as List : const [];
    for (final p in ps) {
      final a = p is Map ? p['inlineData'] : null;
      if (a is! Map || '${a['data'] ?? ''}'.isEmpty) continue;
      // 平常给 wav；给裸声音的话，采样率写在类型里（audio/L16;rate=24000）
      final t = '${a['mimeType'] ?? ''}'.toLowerCase();
      final rate = RegExp(r'rate=(\d+)').firstMatch(t)?[1];
      return _Got(
        base64Decode('${a['data']}'),
        t.contains('l16') || rate != null ? int.parse(rate ?? '24000') : null,
      );
    }
    throw StateError('${u.maker.name}没给声音，换句话试试');
  }

  // ---------------- 出错了说人话 ----------------

  /// 看状态码和正文，出错就抛。[bad] = 已经知道是错的
  static void _check(
    VoiceUse u,
    Response<List<int>> r,
    Object? j, {
    bool bad = false,
  }) {
    final http = r.statusCode ?? 0;
    var code = '', msg = '';
    if (j is Map) {
      final e = j['error'], b = j['base_resp'];
      if (b is Map) {
        code = '${b['status_code'] ?? ''}';
        msg = '${b['status_msg'] ?? ''}';
        if (code != '0' && code.isNotEmpty) bad = true;
      } else if (e is Map) {
        code = '${e['code'] ?? e['type'] ?? ''}';
        msg = '${e['type'] ?? ''} ${e['message'] ?? ''}'.trim();
        bad = true;
      } else if (e is String) {
        msg = e;
        bad = true;
      } else {
        code = '${j['code'] ?? ''}';
        msg = '${j['message'] ?? j['msg'] ?? j['detail'] ?? ''}';
      }
    } else if (j is String) {
      msg = j;
    }
    if (http == 200 && !bad) return;
    final after = int.tryParse(r.headers.value('retry-after') ?? '');
    final (act, why) = _why(u, http, code, _mask(msg, u.key));
    if (act == _Act.skip) throw VoiceSkip(why);
    if (act == _Act.again) {
      throw _Busy(
        why,
        // 让等太久就不等了，那不是「说快了」
        after == null || after < 1 ? null : Duration(seconds: min(after, 5)),
      );
    }
    throw StateError(why);
  }

  /// 原话里可能把 Key 抄了一遍
  static String _mask(String s, String key) {
    var t = s;
    if (key.length >= 6) {
      t = t.replaceAll(key, '***');
      // 老控制台的「编号:Token」会分开抄
      for (final p in key.split(':')) {
        if (p.length >= 6) t = t.replaceAll(p, '***');
      }
    }
    t = redact(t)
        .replaceAll(RegExp(r'[A-Za-z0-9_\-.]{28,}'), '***')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return t.length > 100 ? '${t.substring(0, 100)}…' : t;
  }

  /// Key 不认。分国内、国际的，最常见的是两边弄混了，直接说点哪个
  static String _keyWhy(VoiceUse u, String no) {
    final m = u.maker, at = m.siteOf(u.base);
    final other = at == null
        ? null
        : m.sites.where((s) => s.name != at.name).firstOrNull;
    if (at == null || other == null) {
      return '${m.name}不认这个 Key（$no），看看是不是复制漏了，地址和 Key 是不是同一家的';
    }
    return '${m.name}不认这个 Key（$no）。现在连的是${at.name}的地址，'
        'Key 要是在${other.name}站（${other.home}）拿的，把地址点成「${other.name}」再试；'
        '不是的话看看是不是复制漏了';
  }

  /// MiniMax 自己的编号，一个个说清楚。认不出来的返回 null
  static (_Act, String)? _mini(VoiceUse u, String code) {
    final n = u.maker.name, v = '「${u.voice}」', m = '「${u.model}」';
    return switch (code) {
      '1004' || '2049' => (_Act.stop, _keyWhy(u, code)),
      '2057' => (_Act.stop, '$n说这种 Key 用不了（$code），要用套餐的那个 Key'),
      '2072' || '2073' => (_Act.stop, '$n说这是临时的 Key，过期了或者不让念（$code），换一个长期的'),
      '1008' => (_Act.stop, '$n那边没钱了（$code），去开放平台充一点，或者换一家'),
      '2053' ||
      '2067' => (_Act.stop, '$n那边没钱了：套餐、积分用完了（$code），充一点或者换一家'),
      '2056' => (_Act.stop, '$n的套餐这几个小时的额度用完了（$code），等下一个时段，或者换一家'),
      '1002' => (
        _Act.again,
        '$n说请求太快（$code）：没充过值的一分钟只让念 10 次，充过的 20 次。歇一分钟再试',
      ),
      '1039' ||
      '1041' ||
      '1045' ||
      '2045' ||
      '2046' ||
      '2047' ||
      '2062' ||
      '2064' => (_Act.again, '$n那边太挤了或者请求太快（$code），过一会儿再试'),
      '1000' ||
      '1001' ||
      '1024' ||
      '1033' ||
      '2066' => (_Act.again, '$n那边出毛病了（$code），过一会儿再试'),
      '1026' || '1027' => (_Act.skip, '$n不肯念这段话（$code）'),
      '1042' || '2014' => (_Act.skip, '这段话里没有$n能念的字（$code）'),
      '2054' ||
      '20132' => (_Act.stop, '$n那边没有$v这个音色（$code），在音色里换一个，自己填的看看是不是抄错了'),
      '2042' => (_Act.stop, '$v这个音色是别人的，你的 Key 用不了（$code），换一个'),
      '2043' => (_Act.stop, '$m念不了$v这个音色（$code），音色或者模型换一个'),
      '2022' => (_Act.stop, '$n那边没找到$m，要么是还没开通（$code），换一个模型'),
      '2069' => (_Act.stop, '$m已经下线了（$code），换一个新的模型'),
      '2061' ||
      '2068' => (_Act.stop, '你的$n套餐不带$m（$code），换一个模型，或者用按量付费的 Key'),
      _ => null,
    };
  }

  /// 那边回了这个，会跟人怎么说（测试）
  @visibleForTesting
  static String whyOf(VoiceUse u, int http, Map j) {
    try {
      _check(
        u,
        Response(requestOptions: RequestOptions(), statusCode: http),
        j,
      );
    } on _Busy catch (e) {
      return e.why;
    } on StateError catch (e) {
      return e.message;
    }
    return '';
  }

  /// (接下来怎么办, 给人看的话)
  static (_Act, String) _why(VoiceUse u, int http, String code, String msg) {
    final n = u.maker.name, low = '$code $msg'.toLowerCase();
    bool has(List<String> l) => l.any(low.contains);
    final no = code.isEmpty || code == '$http'
        ? '$http'
        : http == 200
        ? code
        : '$http，$code';
    final said = msg.isEmpty ? '' : '。它说：$msg';

    if (u.maker.wire == VoiceWire.minimax) {
      final w = _mini(u, code);
      if (w != null) return w;
    }
    // 没钱要放在「太快」前面看：智谱欠费也回 429
    if (http == 402 ||
        u.maker.id == 'zhipu' && code == '1113' ||
        has(const ['arrearage', 'insufficient balance', '余额', '欠费']) ||
        // 阿里拿同一个词说「太快了」
        u.maker.id != 'qwen' && has(const ['insufficient_quota'])) {
      return (_Act.stop, '$n那边没钱了或者额度用完了（$no），充一点或者换一家');
    }
    if (http == 401 ||
        has(const ['api key not valid', 'invalidapikey', 'authentication'])) {
      return (_Act.stop, _keyWhy(u, no));
    }
    if (http == 429 ||
        http == 503 ||
        has(const ['concurrency', 'throttling'])) {
      return (_Act.again, '$n那边太挤了或者请求太快（$no），过一会儿再试');
    }
    if (has(const ['exceededtextlimit', '40402003', 'input length'])) {
      return (_Act.stop, '$n说这段太长了（$no）');
    }
    if (has(const ['voice', 'speaker', '音色', 'error code: 418'])) {
      return (
        _Act.stop,
        '$n用不了「${u.voice}」这个音色（$no），多半是和模型「${u.model}」对不上，换一个$said',
      );
    }
    if (http == 404) {
      return (
        _Act.stop,
        '$n那边没找到（$no）：地址或者模型名「${u.model}」不对，要么就是这家没有语音合成',
      );
    }
    if (http == 403) {
      return (_Act.stop, '$n不让用「${u.model}」（$no），多半是还没开通$said');
    }
    if (http == 421) return (_Act.skip, '$n不肯念这段话（$no）');
    if (http >= 500 || code.startsWith('55')) {
      return (_Act.stop, '$n那边出毛病了（$no），过一会儿再试');
    }
    return (
      _Act.stop,
      '$n没念成（$no）：模型名「${u.model}」、音色「${u.voice}」或者地址多半有一个不对$said',
    );
  }
}
