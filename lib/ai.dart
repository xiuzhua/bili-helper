import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'ai_assist.dart';
import 'ai_more.dart';
import 'ai_next.dart';
import 'ai_img.dart';
import 'ai_usage.dart';
import 'api.dart';
import 'batch.dart';
import 'dsh.dart';
import 'keep.dart';
import 'mcp.dart';
import 'media.dart';
import 'music.dart';
import 'notebook.dart';
import 'native.dart';
import 'oops.dart';
import 'plat.dart';
import 'runner.dart';
import 'store.dart';
import 'subs.dart';
import 'ai_text.dart';
import 'comments.dart';
import 'video_eye.dart';
import 'catfood.dart';

// =====================================================================
// AI 助手：全在手机上跑，App 直接请求用户自己填的模型接口，不经过任何中转服务器。
// 支持三种接口格式：OpenAI 兼容（DeepSeek / 通义 / Kimi / 硅基流动…都是这种）、
// Azure OpenAI、Anthropic。模型通过 function calling 调用下面的「工具」操作 App。
// =====================================================================

enum AiProvider { openai, azure, anthropic }

extension AiProviderName on AiProvider {
  String get label => switch (this) {
    AiProvider.openai => 'OpenAI 兼容',
    AiProvider.azure => 'Azure OpenAI',
    AiProvider.anthropic => 'Anthropic',
  };
}

class AiConfig {
  AiProvider provider;
  String base;
  String key;
  String model;
  String deployment; // Azure 部署名
  String apiVersion; // Azure api-version

  /// v1.3：同一个接口下存的其它模型（输入框上的标签点一下切换）
  List<String> models;

  /// v1.3：思考强度：'' 自动（不传）/ low / medium / high
  String effort;

  /// v1.4-C1：做小活（总结、翻译、压缩上下文、记忆）用的模型；空 = 和主模型一样。
  /// 同一个接口、同一个 Key，只换模型名（Azure 是部署名）
  String fastModel;
  AiConfig({
    this.provider = AiProvider.openai,
    this.base = '',
    this.key = '',
    this.model = '',
    this.deployment = '',
    this.apiVersion = '2024-10-21',
    List<String>? models,
    this.effort = '',
    this.fastModel = '',
  }) : models = models ?? [];

  AiConfig copy({String? model, String? deployment}) => AiConfig(
    provider: provider,
    base: base,
    key: key,
    model: model ?? this.model,
    deployment: deployment ?? this.deployment,
    apiVersion: apiVersion,
    models: List.of(models),
    effort: effort,
    fastModel: fastModel,
  );

  /// v1.4-C1：小活用的配置（没填小模型就是自己）
  AiConfig get light {
    final f = fastModel.trim();
    if (f.isEmpty) return this;
    return provider == AiProvider.azure ? copy(deployment: f) : copy(model: f);
  }

  /// 可切换的全部模型（当前的在第一个，去重）
  List<String> get allModels {
    final cur = provider == AiProvider.azure ? deployment.trim() : model.trim();
    return {
      if (cur.isNotEmpty) cur,
      for (final m in models)
        if (m.trim().isNotEmpty) m.trim(),
    }.toList();
  }

  static const efforts = {'': '自动', 'low': '低', 'medium': '中', 'high': '高'};

  /// Anthropic 思考预算（token）
  static int thinkBudget(String e) => switch (e) {
    'low' => 2048,
    'medium' => 8192,
    'high' => 16000,
    _ => 0,
  };

  bool get ready =>
      key.isNotEmpty &&
      base.isNotEmpty &&
      (provider == AiProvider.azure ? deployment.isNotEmpty : model.isNotEmpty);

  /// 输入框上那个模型标签
  String get label => provider == AiProvider.azure ? deployment : model;

  static AiConfig current = AiConfig();

  /// v1.4-B2：本机加密存的 AI Key 解不开了
  static bool keyLost = false;

  /// AI 用不了时给用户看的原因
  static String get notReadyWhy =>
      keyLost ? '本机存的 AI Key 解不开了（换过手机、恢复过系统或清过数据），请在设置里重新填 Key' : '还没配置 AI 模型';

  static Future<AiConfig> load() async {
    final st = Store.I;
    final c = AiConfig(
      provider:
          AiProvider.values.asNameMap()[st.str('aiProv')] ?? AiProvider.openai,
      base: st.str('aiBase'),
      model: st.str('aiModel'),
      deployment: st.str('aiDeploy'),
      apiVersion: st.str('aiVer', '2024-10-21'),
      models: st
          .str('aiModels')
          .split('\n')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      effort: efforts.containsKey(st.str('aiEffort')) ? st.str('aiEffort') : '',
      fastModel: st.str('aiFast'),
    );
    var k = st.str('aiKey');
    final enc = st.str('aiKeyEnc');
    if (enc.isNotEmpty) {
      try {
        k = utf8.decode(base64.decode(await Native.decrypt(enc)));
        keyLost = false;
      } catch (e) {
        // v1.4-B2：解不开（换过手机、恢复过系统、清过数据）时说清楚，别让人以为是 Key 填错了
        keyLost = true;
        await st.addLog('AI Key 解不开了，需要重新填：$e');
      }
    }
    c.key = k;
    return current = c;
  }

  /// Key 优先用 Android Keystore 加密存（同登录 Cookie）；手机不支持时才明文存
  Future<void> save() async {
    final st = Store.I;
    await st.setStr('aiProv', provider.name);
    await st.setStr('aiBase', base.trim());
    await st.setStr('aiModel', model.trim());
    await st.setStr('aiDeploy', deployment.trim());
    await st.setStr('aiVer', apiVersion.trim());
    await st.setStr(
      'aiModels',
      models.map((e) => e.trim()).where((e) => e.isNotEmpty).join('\n'),
    );
    await st.setStr('aiEffort', effort);
    await st.setStr('aiFast', fastModel.trim());
    var done = false;
    if (key.isNotEmpty && await Native.secureOk()) {
      try {
        await st.setStr(
          'aiKeyEnc',
          await Native.encrypt(base64.encode(utf8.encode(key))),
        );
        await st.drop('aiKey');
        done = true;
      } catch (e) {
        Oops.note('AI', 'Key 加密不了，先按普通方式存', e);
      }
    }
    if (!done) {
      await st.setStr('aiKey', key);
      await st.drop('aiKeyEnc');
    }
    current = this;
  }
}

// ----------------------------- 消息 -----------------------------

class AiCall {
  final String id;
  final String name;
  final Map<String, dynamic> args;
  const AiCall(this.id, this.name, this.args);
  Map<String, dynamic> toJson() => {'i': id, 'n': name, 'a': args};
  factory AiCall.fromJson(Map<String, dynamic> j) => AiCall(
    '${j['i']}',
    '${j['n']}',
    (j['a'] as Map?)?.cast<String, dynamic>() ?? {},
  );
}

/// role：user / assistant / tool / error（error 只给人看，不发给模型）
class AiMsg {
  /// [name] 是这个的用户消息：看着屏幕问的（陪刷），长记忆不看这一轮
  static const look = 'look';
  final String role;
  String text;
  final List<AiCall> calls;
  final String callId;
  final String name;

  /// v1.3：用户发的图片（本机文件路径）
  final List<String> imgs;

  /// 陪刷看的那一眼（JPEG）：只在内存里过一下，不写进文件，也不进 [toJson]
  final List<Uint8List> shots;

  /// v1.3：模型的思考过程（只给人看）
  String think;

  /// v1.3：Anthropic 的思考块（带签名，工具调用时要原样发回去）
  final List<Map<String, dynamic>> raw;

  /// 答完以后下面那三句能点的话（ai_next.dart）；只有最新那条回答有，不发给模型
  List<String> next = const [];
  AiMsg(
    this.role,
    this.text, {
    this.calls = const [],
    this.callId = '',
    this.name = '',
    this.imgs = const [],
    this.shots = const [],
    this.think = '',
    this.raw = const [],
  });

  Map<String, dynamic> toJson() => {
    'r': role,
    't': text,
    if (calls.isNotEmpty) 'c': calls.map((e) => e.toJson()).toList(),
    if (callId.isNotEmpty) 'id': callId,
    if (name.isNotEmpty) 'n': name,
    if (imgs.isNotEmpty) 'img': imgs,
    if (think.isNotEmpty) 'th': think,
    if (raw.isNotEmpty) 'raw': raw,
    if (next.isNotEmpty) 'nx': next,
  };
  factory AiMsg.fromJson(Map<String, dynamic> j) => AiMsg(
    '${j['r']}',
    '${j['t'] ?? ''}',
    calls: [
      for (final c in (j['c'] as List?) ?? const [])
        AiCall.fromJson(c as Map<String, dynamic>),
    ],
    callId: '${j['id'] ?? ''}',
    name: '${j['n'] ?? ''}',
    imgs: [for (final e in (j['img'] as List?) ?? const []) '$e'],
    think: '${j['th'] ?? ''}',
    raw: [
      for (final e in (j['raw'] as List?) ?? const [])
        if (e is Map) e.cast<String, dynamic>(),
    ],
  )..next = [for (final e in (j['nx'] as List?) ?? const []) '$e'];
}

/// v1.3：模型一轮的完整回答
class AiReply {
  final String text;
  final List<AiCall> calls;
  final String think;
  final List<Map<String, dynamic>> raw;

  /// v1.4-C1：接口报的用量（0 = 没报）
  final int inTok;
  final int outTok;
  const AiReply(
    this.text,
    this.calls, {
    this.think = '',
    this.raw = const [],
    this.inTok = 0,
    this.outTok = 0,
  });
}

/// v1.4-C1：从接口返回里读用量，OpenAI 兼容和 Anthropic 都认
(int, int) usageOf(Object? u) {
  if (u is! Map) return (0, 0);
  int n(Object? v) => v is num ? v.toInt() : 0;
  final i =
      n(u['prompt_tokens']) +
      n(u['input_tokens']) +
      n(u['cache_read_input_tokens']) +
      n(u['cache_creation_input_tokens']);
  final o = n(u['completion_tokens']) + n(u['output_tokens']);
  return (i, o);
}

class AiChat {
  final String id;
  String title;
  int ts;
  final List<AiMsg> msgs;

  /// 自动压缩：msgs[0, cut) 已被总结进 summary，不再原样发给模型（界面上照常显示）
  String summary;
  int cut;
  AiChat(
    this.id, {
    this.title = '',
    int? ts,
    List<AiMsg>? msgs,
    this.summary = '',
    this.cut = 0,
  }) : ts = ts ?? DateTime.now().millisecondsSinceEpoch,
       msgs = msgs ?? [];
  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'ts': ts,
    'm': msgs.map((e) => e.toJson()).toList(),
    if (summary.isNotEmpty) 's': summary,
    if (cut > 0) 'cut': cut,
  };
  factory AiChat.fromJson(Map<String, dynamic> j) => AiChat(
    '${j['id']}',
    title: '${j['title'] ?? ''}',
    ts: toInt(j['ts']),
    summary: '${j['s'] ?? ''}',
    cut: toInt(j['cut']),
    msgs: [
      for (final m in (j['m'] as List?) ?? const [])
        AiMsg.fromJson(m as Map<String, dynamic>),
    ],
  );
}

class AiTool {
  final String name;
  final String desc;
  final Map<String, dynamic> props;
  final List<String> required;
  const AiTool(this.name, this.desc, this.props, [this.required = const []]);
  Map<String, dynamic> get schema => {
    'type': 'object',
    'properties': props,
    if (required.isNotEmpty) 'required': required,
  };
}

// ----------------------------- 请求模型 -----------------------------

class AiClient {
  final AiConfig c;
  AiClient(this.c);

  static final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 3),
      sendTimeout: const Duration(seconds: 30),
    ),
  );

  String _url() {
    var b = c.base.trim();
    while (b.endsWith('/')) {
      b = b.substring(0, b.length - 1);
    }
    switch (c.provider) {
      case AiProvider.openai:
        if (b.endsWith('/chat/completions')) return b;
        return Uri.parse(b).path.isEmpty
            ? '$b/v1/chat/completions'
            : '$b/chat/completions';
      case AiProvider.azure:
        if (b.contains('/chat/completions')) return b;
        return '$b/openai/deployments/${c.deployment.trim()}/chat/completions'
            '?api-version=${c.apiVersion.trim()}';
      case AiProvider.anthropic:
        if (b.endsWith('/messages')) return b;
        return b.endsWith('/v1') ? '$b/messages' : '$b/v1/messages';
    }
  }

  bool get _anth => c.provider == AiProvider.anthropic;

  (Map<String, String>, Map<String, dynamic>) _req(
    String system,
    List<AiMsg> msgs,
    List<AiTool> tools, {
    bool think = true,
  }) {
    final headers = <String, String>{
      if (c.provider == AiProvider.openai) 'Authorization': 'Bearer ${c.key}',
      if (c.provider == AiProvider.azure) 'api-key': c.key,
      if (_anth) 'x-api-key': c.key,
      if (_anth) 'anthropic-version': '2023-06-01',
      if (_anth) 'anthropic-dangerous-direct-browser-access': 'true',
    };
    final effort = think ? c.effort : '';
    final body = _anth
        ? _anthBody(system, msgs, tools, effort)
        : _oaiBody(system, msgs, tools, effort);
    return (headers, body);
  }

  /// 发一轮对话，返回 (文字, 工具调用)。[think] = false 时不带思考强度（压缩、总结这类小活）
  Future<(String, List<AiCall>)> chat(
    String system,
    List<AiMsg> msgs,
    List<AiTool> tools, {
    CancelToken? cancel,
    bool think = false,
  }) async {
    final r = await chatFull(system, msgs, tools, cancel: cancel, think: think);
    return (r.text, r.calls);
  }

  /// v1.4-C1：限流、服务器忙、超时这类临时错误自动再试（最多 [retries] 次，等 2 秒、6 秒）
  static int retries = 2;
  static Duration Function(int n) backoff = (n) =>
      Duration(seconds: n == 1 ? 2 : 6);

  static bool temporary(Object e) {
    if (e is DioException) {
      return const {
        DioExceptionType.connectionTimeout,
        DioExceptionType.receiveTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.connectionError,
      }.contains(e.type);
    }
    if (e is ApiError) {
      return const {
        408,
        409,
        425,
        429,
        500,
        502,
        503,
        504,
        529,
      }.contains(e.code);
    }
    return false;
  }

  Future<T> _retry<T>(
    Future<T> Function() f,
    CancelToken? cancel, {
    bool Function()? started,
  }) async {
    for (var n = 0; ; n++) {
      try {
        return await f();
      } catch (e) {
        final again =
            n < retries &&
            temporary(e) &&
            !(cancel?.isCancelled ?? false) &&
            !(started?.call() ?? false);
        if (!again) rethrow;
        await Future.delayed(backoff(n + 1));
        if (cancel?.isCancelled ?? false) rethrow;
      }
    }
  }

  void _record(String system, List<AiMsg> msgs, AiReply r) {
    unawaited(
      AiUsage.add(
        c.label,
        inTok: r.inTok,
        outTok: r.outTok,
        inText: () {
          final b = StringBuffer(system);
          for (final m in msgs) {
            b.write(m.text);
          }
          return b.toString();
        }(),
        outText:
            '${r.think}${r.text}${r.calls.map((k) => jsonEncode(k.args)).join()}',
      ).catchError((_) {}),
    );
  }

  Future<AiReply> chatFull(
    String system,
    List<AiMsg> msgs,
    List<AiTool> tools, {
    CancelToken? cancel,
    bool think = true,
  }) async {
    final r = await _retry(
      () => _chatFull(system, msgs, tools, cancel: cancel, think: think),
      cancel,
    );
    _record(system, msgs, r);
    return r;
  }

  Future<AiReply> _chatFull(
    String system,
    List<AiMsg> msgs,
    List<AiTool> tools, {
    CancelToken? cancel,
    bool think = true,
  }) async {
    final (headers, body) = _req(system, msgs, tools, think: think);
    Response r;
    try {
      r = await _dio.post(
        _url(),
        data: jsonEncode(body),
        cancelToken: cancel,
        options: Options(headers: headers, contentType: 'application/json'),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      throw ApiError(e.response?.statusCode ?? -1, _errText(e));
    }
    final d = r.data is String ? jsonDecode(r.data as String) : r.data;
    if (d is! Map) throw ApiError(-1, '模型返回格式看不懂');
    return _anth ? _anthParse(d) : _oaiParse(d);
  }

  /// v1.3：流式版，边生成边回调 [onText] / [onThink]。接口不认流式时自动退回普通请求。
  /// v1.4-C1：还没吐出字之前遇到临时错误会自动再试；记用量
  Future<AiReply> chatStream(
    String system,
    List<AiMsg> msgs,
    List<AiTool> tools, {
    CancelToken? cancel,
    bool think = true,
    required void Function(String delta) onText,
    void Function(String delta)? onThink,
  }) async {
    var got = false;
    final r = await _retry(
      () => _chatStream(
        system,
        msgs,
        tools,
        cancel: cancel,
        think: think,
        onText: (d) {
          got = true;
          onText(d);
        },
        onThink: (d) {
          got = true;
          onThink?.call(d);
        },
      ),
      cancel,
      started: () => got,
    );
    _record(system, msgs, r);
    return r;
  }

  Future<AiReply> _chatStream(
    String system,
    List<AiMsg> msgs,
    List<AiTool> tools, {
    CancelToken? cancel,
    bool think = true,
    required void Function(String delta) onText,
    void Function(String delta)? onThink,
  }) async {
    final (headers, body) = _req(system, msgs, tools, think: think);
    body['stream'] = true;
    Response<ResponseBody> r;
    try {
      r = await _dio.post<ResponseBody>(
        _url(),
        data: jsonEncode(body),
        cancelToken: cancel,
        options: Options(
          headers: {...headers, 'Accept': 'text/event-stream'},
          contentType: 'application/json',
          responseType: ResponseType.stream,
        ),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel) rethrow;
      final code = e.response?.statusCode ?? -1;
      final msg = await _errTextStream(e);
      // 有的中转站不认 stream 参数：退回普通请求
      if (const {400, 404, 405, 415, 422, 501}.contains(code) &&
          msg.contains('stream')) {
        final out = await _chatFull(
          system,
          msgs,
          tools,
          cancel: cancel,
          think: think,
        );
        if (out.think.isNotEmpty) onThink?.call(out.think);
        if (out.text.isNotEmpty) onText(out.text);
        return out;
      }
      throw ApiError(code, msg);
    }
    final ct = r.headers.value('content-type') ?? '';
    final lines = r.data!.stream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    if (!ct.contains('event-stream') && ct.contains('json')) {
      final d = jsonDecode(await lines.join('\n'));
      if (d is! Map) throw ApiError(-1, '模型返回格式看不懂');
      final out = _anth ? _anthParse(d) : _oaiParse(d);
      if (out.think.isNotEmpty) onThink?.call(out.think);
      if (out.text.isNotEmpty) onText(out.text);
      return out;
    }
    final acc = AiStreamAcc(_anth);
    await for (final l in lines) {
      final (t, th) = acc.feed2(l);
      if (th.isNotEmpty) onThink?.call(th);
      if (t.isNotEmpty) onText(t);
      if (acc.done) break;
    }
    if (acc.error != null) throw ApiError(-1, acc.error!);
    return acc.reply();
  }

  static Future<String> _errTextStream(DioException e) async {
    final d = e.response?.data;
    if (d is ResponseBody) {
      try {
        final s = await d.stream
            .cast<List<int>>()
            .transform(utf8.decoder)
            .join();
        return _errText(
          DioException(
            requestOptions: e.requestOptions,
            response: Response(requestOptions: e.requestOptions, data: s),
          ),
        );
      } catch (_) {}
      return e.message ?? e.type.name;
    }
    return _errText(e);
  }

  static String _errText(DioException e) {
    final d = e.response?.data;
    try {
      final m = d is String ? jsonDecode(d) : d;
      if (m is Map) {
        final err = m['error'];
        if (err is Map && err['message'] != null) return '${err['message']}';
        if (err != null) return '$err';
        if (m['message'] != null) return '${m['message']}';
      }
    } catch (_) {}
    if (d is String && d.isNotEmpty)
      return d.length > 200 ? d.substring(0, 200) : d;
    return e.message ?? e.type.name;
  }

  /// v1.3：图片转成 base64（读不到的跳过）
  static List<(String mime, String b64)> _imgData(AiMsg m) => [
    for (final b in m.shots) ('image/jpeg', base64Encode(b)),
    for (final p in m.imgs)
      if (File(p).existsSync())
        (
          p.toLowerCase().endsWith('.png')
              ? 'image/png'
              : p.toLowerCase().endsWith('.webp')
              ? 'image/webp'
              : p.toLowerCase().endsWith('.gif')
              ? 'image/gif'
              : 'image/jpeg',
          base64Encode(File(p).readAsBytesSync()),
        ),
  ];

  Map<String, dynamic> _oaiBody(
    String system,
    List<AiMsg> msgs,
    List<AiTool> tools,
    String effort,
  ) => {
    if (c.provider == AiProvider.openai) 'model': c.model.trim(),
    'messages': [
      {'role': 'system', 'content': system},
      for (final m in msgs)
        switch (m.role) {
          'tool' => {
            'role': 'tool',
            'tool_call_id': m.callId,
            'content': m.text,
          },
          'assistant' => {
            'role': 'assistant',
            'content': m.text,
            if (m.calls.isNotEmpty)
              'tool_calls': [
                for (final k in m.calls)
                  {
                    'id': k.id,
                    'type': 'function',
                    'function': {
                      'name': k.name,
                      'arguments': jsonEncode(k.args),
                    },
                  },
              ],
          },
          _ when m.imgs.isNotEmpty || m.shots.isNotEmpty => {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': m.text},
              for (final (mime, b64) in _imgData(m))
                {
                  'type': 'image_url',
                  'image_url': {'url': 'data:$mime;base64,$b64'},
                },
            ],
          },
          _ => {'role': 'user', 'content': m.text},
        },
    ],
    if (tools.isNotEmpty)
      'tools': [
        for (final t in tools)
          {
            'type': 'function',
            'function': {
              'name': t.name,
              'description': t.desc,
              'parameters': t.schema,
            },
          },
      ],
    if (effort.isNotEmpty) 'reasoning_effort': effort else 'temperature': 0.3,
  };

  AiReply _oaiParse(Map d) {
    final m = (d['choices'] as List?)?.firstOrNull?['message'] as Map?;
    if (m == null) throw ApiError(-1, '模型没有返回内容');
    final calls = <AiCall>[];
    for (final t in (m['tool_calls'] as List?) ?? const []) {
      final f = t['function'] as Map? ?? const {};
      calls.add(
        AiCall(
          '${t['id'] ?? 'call_${calls.length}'}',
          '${f['name']}',
          _args(f['arguments']),
        ),
      );
    }
    final (ti, to) = usageOf(d['usage']);
    return AiReply(
      '${m['content'] ?? ''}'.trim(),
      calls,
      think: '${m['reasoning_content'] ?? m['reasoning'] ?? ''}'.trim(),
      inTok: ti,
      outTok: to,
    );
  }

  Map<String, dynamic> _anthBody(
    String system,
    List<AiMsg> msgs,
    List<AiTool> tools,
    String effort,
  ) {
    final budget = AiConfig.thinkBudget(effort);
    final out = <Map<String, dynamic>>[];
    void push(String role, List<Map<String, dynamic>> blocks) {
      if (blocks.isEmpty) return;
      if (out.isNotEmpty && out.last['role'] == role) {
        (out.last['content'] as List).addAll(
          blocks,
        ); // 连着两条同角色的合并（Anthropic 要求交替）
      } else {
        out.add({'role': role, 'content': blocks});
      }
    }

    for (final m in msgs) {
      switch (m.role) {
        case 'tool':
          push('user', [
            {'type': 'tool_result', 'tool_use_id': m.callId, 'content': m.text},
          ]);
        case 'assistant':
          push('assistant', [
            if (budget > 0) ...m.raw,
            if (m.text.isNotEmpty) {'type': 'text', 'text': m.text},
            for (final k in m.calls)
              {'type': 'tool_use', 'id': k.id, 'name': k.name, 'input': k.args},
          ]);
        default:
          push('user', [
            for (final (mime, b64) in _imgData(m))
              {
                'type': 'image',
                'source': {'type': 'base64', 'media_type': mime, 'data': b64},
              },
            {'type': 'text', 'text': m.text},
          ]);
      }
    }
    return {
      'model': c.model.trim(),
      'max_tokens': 4096 + budget,
      if (budget > 0) 'thinking': {'type': 'enabled', 'budget_tokens': budget},
      'system': system,
      'messages': out,
      if (tools.isNotEmpty)
        'tools': [
          for (final t in tools)
            {'name': t.name, 'description': t.desc, 'input_schema': t.schema},
        ],
    };
  }

  AiReply _anthParse(Map d) {
    final text = StringBuffer();
    final think = StringBuffer();
    final raw = <Map<String, dynamic>>[];
    final calls = <AiCall>[];
    for (final b in (d['content'] as List?) ?? const []) {
      if (b is! Map) continue;
      if (b['type'] == 'text') text.write(b['text'] ?? '');
      if (b['type'] == 'thinking') {
        think.write(b['thinking'] ?? '');
        raw.add(b.cast<String, dynamic>());
      }
      if (b['type'] == 'redacted_thinking') raw.add(b.cast<String, dynamic>());
      if (b['type'] == 'tool_use') {
        calls.add(AiCall('${b['id']}', '${b['name']}', _args(b['input'])));
      }
    }
    final (ti, to) = usageOf(d['usage']);
    return AiReply(
      text.toString().trim(),
      calls,
      think: think.toString().trim(),
      raw: raw,
      inTok: ti,
      outTok: to,
    );
  }

  static Map<String, dynamic> _args(dynamic a) {
    if (a is Map) return a.cast<String, dynamic>();
    if (a is String && a.trim().isNotEmpty) {
      try {
        final m = jsonDecode(a);
        if (m is Map) return m.cast<String, dynamic>();
      } catch (_) {}
    }
    return {};
  }
}

/// v1.3：流式输出（SSE）拼装器，OpenAI 兼容和 Anthropic 两种格式都认
class AiStreamAcc {
  final bool anth;
  AiStreamAcc(this.anth);
  final _text = StringBuffer();
  final _think = StringBuffer();
  final _calls = <int, _Slot>{};
  final _blocks = <int, Map<String, dynamic>>{};
  String? error;
  bool done = false;

  /// v1.4-C1：流里带的用量（OpenAI 兼容最后一块的 usage；Anthropic 的 message_start / message_delta）
  int inTok = 0;
  int outTok = 0;

  /// 喂一行 SSE；返回这一行新增的文字
  String feed(String line) => feed2(line).$1;

  /// 喂一行 SSE；返回 (新增文字, 新增思考)
  (String, String) feed2(String line) {
    final l = line.trim();
    if (!l.startsWith('data:')) return ('', '');
    final p = l.substring(5).trim();
    if (p.isEmpty) return ('', '');
    if (p == '[DONE]') {
      done = true;
      return ('', '');
    }
    Object? j;
    try {
      j = jsonDecode(p);
    } catch (_) {
      return ('', '');
    }
    if (j is! Map) return ('', '');
    final err = j['error'];
    if (err != null) {
      error = err is Map ? '${err['message'] ?? err}' : '$err';
      done = true;
      return ('', '');
    }
    _usage(j);
    final (t, th) = anth ? _anthLine(j) : _oaiLine(j);
    _text.write(t);
    _think.write(th);
    return (t, th);
  }

  _Slot _slot(int i) => _calls.putIfAbsent(i, _Slot.new);

  void _usage(Map j) {
    final u =
        j['usage'] ??
        (j['message'] is Map ? (j['message'] as Map)['usage'] : null);
    final (i, o) = usageOf(u);
    if (i > inTok) inTok = i;
    if (o > outTok) outTok = o;
  }

  (String, String) _oaiLine(Map j) {
    final ch = (j['choices'] as List?)?.firstOrNull;
    if (ch is! Map) return ('', '');
    final d = (ch['delta'] ?? ch['message']) as Map? ?? const {};
    for (final tc in (d['tool_calls'] as List?) ?? const []) {
      if (tc is! Map) continue;
      final s = _slot(toInt(tc['index'] ?? _calls.length));
      final f = tc['function'] as Map? ?? const {};
      if (tc['id'] != null && s.id.isEmpty) s.id.write(tc['id']);
      if (f['name'] != null && s.name.isEmpty) s.name.write(f['name']);
      final a = f['arguments'];
      if (a is String) s.args.write(a);
      if (a is Map) s.args.write(jsonEncode(a));
    }
    final t = d['content'];
    final th = d['reasoning_content'] ?? d['reasoning'];
    return (t is String ? t : '', th is String ? th : '');
  }

  (String, String) _anthLine(Map j) {
    final i = toInt(j['index']);
    switch (j['type']) {
      case 'content_block_start':
        final b = (j['content_block'] as Map? ?? const {})
            .cast<String, dynamic>();
        if (b['type'] == 'tool_use') {
          final s = _slot(i);
          s.id.write(b['id'] ?? '');
          s.name.write(b['name'] ?? '');
          if (b['input'] is Map && (b['input'] as Map).isNotEmpty)
            s.input = b['input'] as Map;
        }
        if (b['type'] == 'thinking')
          _blocks[i] = {'type': 'thinking', 'thinking': '', 'signature': ''};
        if (b['type'] == 'redacted_thinking') _blocks[i] = Map.of(b);
        if (b['type'] == 'text' && b['text'] is String)
          return (b['text'] as String, '');
      case 'content_block_delta':
        final d = j['delta'] as Map? ?? const {};
        switch (d['type']) {
          case 'text_delta':
            return ('${d['text'] ?? ''}', '');
          case 'input_json_delta':
            _slot(i).args.write(d['partial_json'] ?? '');
          case 'thinking_delta':
            final t = '${d['thinking'] ?? ''}';
            final b = _blocks[i];
            if (b != null) b['thinking'] = '${b['thinking']}$t';
            return ('', t);
          case 'signature_delta':
            final b = _blocks[i];
            if (b != null)
              b['signature'] = '${b['signature']}${d['signature'] ?? ''}';
        }
      case 'message_stop':
        done = true;
    }
    return ('', '');
  }

  (String, List<AiCall>) result() {
    final r = reply();
    return (r.text, r.calls);
  }

  AiReply reply() {
    final keys = _calls.keys.toList()..sort();
    final calls = <AiCall>[
      for (final k in keys)
        if (_calls[k]!.name.isNotEmpty)
          AiCall(
            _calls[k]!.id.isEmpty ? 'call_$k' : '${_calls[k]!.id}',
            '${_calls[k]!.name}',
            _calls[k]!.args.isNotEmpty
                ? AiClient._args('${_calls[k]!.args}')
                : (_calls[k]!.input?.cast<String, dynamic>() ?? {}),
          ),
    ];
    final bk = _blocks.keys.toList()..sort();
    return AiReply(
      _text.toString().trim(),
      calls,
      think: _think.toString().trim(),
      raw: [for (final k in bk) _blocks[k]!],
      inTok: inTok,
      outTok: outTok,
    );
  }
}

class _Slot {
  final id = StringBuffer();
  final name = StringBuffer();
  final args = StringBuffer();
  Map? input;
}

// ----------------------------- 工具 -----------------------------

const _vidTargets = {
  'bvids': {
    'type': 'array',
    'items': {'type': 'string'},
    'description': '视频 BV 号列表',
  },
  'up_mid': {
    'type': 'integer',
    'description': '指定 UP 的 mid：表示该 UP 的全部视频（App 会自己翻全）',
  },
  'limit': {'type': 'integer', 'description': '只取最新的前 N 个；不填 = 全部'},
};

final aiTools = <AiTool>[
  const AiTool(
    'find_up',
    '按名字找 UP 主，返回 mid。用户提到 UP 名字时先调用它',
    {
      'name': {'type': 'string'},
    },
    ['name'],
  ),
  const AiTool(
    'list_videos',
    '列出某 UP 的投稿（新的在前）',
    {
      'mid': {'type': 'integer'},
      'all': {'type': 'boolean', 'description': 'true = 翻完全部投稿；默认只看第一页约 30 个'},
    },
    ['mid'],
  ),
  const AiTool(
    'search_videos',
    '按关键词搜 B站 视频',
    {
      'keyword': {'type': 'string'},
    },
    ['keyword'],
  ),
  const AiTool(
    'download',
    '批量下载。kinds 可多选：video 视频 / mp3 音频 / cover 封面原图 / subtitle 字幕文本 / danmaku 弹幕（ASS / XML）。App 会弹确认',
    {
      ..._vidTargets,
      'kinds': {
        'type': 'array',
        'items': {
          'type': 'string',
          'enum': ['video', 'mp3', 'cover', 'subtitle', 'danmaku'],
        },
      },
    },
    ['kinds'],
  ),
  const AiTool(
    'dyn_images',
    '下载某 UP 动态（图文）里的全部原图。App 会弹确认',
    {
      'mid': {'type': 'integer'},
      'pages': {'type': 'integer', 'description': '翻几页动态，每页约 12 条；0 = 全部。默认 3'},
    },
    ['mid'],
  ),
  const AiTool(
    'watch_video',
    '「看」一个视频：按时间均匀抽几张截图（带时间点）连同字幕、点赞最多的 5 条热评一起给你看。用户想知道画面内容、'
        '视频里出现了什么、没有字幕的视频讲了什么时用。需要当前模型能看图片',
    {
      'bvid': {'type': 'string'},
      'frames': {'type': 'integer', 'description': '抽几帧，4～16，不填用用户设置的数'},
    },
    ['bvid'],
  ),
  const AiTool(
    'play_video',
    '在 App 里直接打开并播放一个视频（在线播放）。用户说「打开 / 放 / 看一下 / 跳到第几分钟」时用，'
        '别只回一个 BV 号',
    {
      'bvid': {'type': 'string'},
      'start': {'type': 'integer', 'description': '从第几秒开始放，可不填'},
    },
    ['bvid'],
  ),
  const AiTool(
    'read_comments',
    '读一个视频的评论区（自动翻页，含楼中楼），用于总结评论、回答「大家怎么说」。返回每条的 #rpid',
    {
      'bvid': {'type': 'string'},
      'max': {'type': 'integer', 'description': '最多读多少条主楼，默认 100，最多 300'},
      'order': {
        'type': 'string',
        'enum': ['hot', 'time'],
        'description': '按热度还是按时间，默认 hot',
      },
    },
    ['bvid'],
  ),
  const AiTool(
    'reply_comment',
    '替用户回复评论区里的「一条」评论（rpid 来自 read_comments）。一次只能回一条，App 会把原评论和'
        '回复内容给用户看，用户按「发送」才会发出',
    {
      'bvid': {'type': 'string'},
      'rpid': {'type': 'integer'},
      'text': {'type': 'string'},
    },
    ['bvid', 'rpid', 'text'],
  ),
  const AiTool(
    'up_profile',
    '读 UP 主的公开资料：签名、粉丝数、关注数、投稿数、获赞、等级、认证，外加最近几个投稿。只读',
    {
      'mid': {'type': 'integer'},
    },
    ['mid'],
  ),
  const AiTool(
    'search_subtitles',
    '在一批视频的字幕里搜关键词，返回哪个视频、第几分几秒说了什么。用户问「哪一期讲过 xx」时用。'
        '没字幕的视频会跳过；一次最多查 40 个视频',
    {
      ..._vidTargets,
      'keyword': {'type': 'string', 'description': '要找的词，多个词用空格分开（都出现才算）'},
    },
    ['keyword'],
  ),
  const AiTool(
    'edit_my_title',
    '帮用户改「自己投稿」的标题（一次一个）。App 会把原标题和新标题给用户看，用户按确认才提交；'
        '改完 B站 会重新审核。换封面请让用户长按视频 →「改标题 / 封面」自己选图',
    {
      'bvid': {'type': 'string'},
      'title': {'type': 'string', 'description': '新标题，80 字以内'},
    },
    ['bvid', 'title'],
  ),
  const AiTool('get_subtitles', '读取视频字幕全文（用于总结 / 回答内容问题）。没有字幕的视频会说明', {
    ..._vidTargets,
  }),
  const AiTool(
    'save_note',
    '把文字（如总结）存成 Markdown 文件到手机 Documents/B站小助手/AI总结',
    {
      'filename': {'type': 'string', 'description': '文件名，不含扩展名'},
      'content': {'type': 'string'},
    },
    ['filename', 'content'],
  ),
  const AiTool('like', '给视频点赞（已赞的自动跳过）。App 会弹确认', {..._vidTargets}),
  const AiTool('unlike', '取消点赞（投币撤不回）。App 会弹确认', {..._vidTargets}),
  const AiTool('to_view', '把视频加到「稍后再看」（最多 30 个）。App 会弹确认', {..._vidTargets}),
  const AiTool('coin', '给视频投币（每个视频的数量按 App 设置，单次最多 10 个视频）。App 会弹确认', {
    ..._vidTargets,
  }),
  const AiTool(
    'comment',
    '在视频下发评论（会排队慢慢发，单次最多 20 条）。App 会弹确认',
    {
      ..._vidTargets,
      'text': {'type': 'string'},
    },
    ['text'],
  ),
  const AiTool('reply_notices', '读取最近别人回复我的评论（含 id，回复时用）', {}),
  const AiTool(
    'reply',
    '回复别人的评论（逐条间隔发送）。App 会弹确认',
    {
      'replies': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'id': {'type': 'integer', 'description': 'reply_notices 返回的 id'},
            'text': {'type': 'string'},
          },
          'required': ['id', 'text'],
        },
      },
    },
    ['replies'],
  ),
  const AiTool('my_status', '查看我的账号（昵称、等级、硬币、大会员）和任务队列进度', {}),
  const AiTool('patrol', '立即巡检一次：给关注的 UP 最新视频自动点赞 / 投币（按设置）。App 会弹确认', {}),
  // ---- 1.0 新增：私信 / @ / 设置 / 我的数据 / 队列 ----
  const AiTool('dm_sessions', '读私信会话列表（对方 mid、名字、未读数、最后一条）', {}),
  const AiTool(
    'dm_read',
    '读和某人的最近私信',
    {
      'mid': {'type': 'integer'},
    },
    ['mid'],
  ),
  const AiTool(
    'dm_send',
    '给别人发私信（文字，单次最多 10 条，间隔发送）。App 会弹确认',
    {
      'messages': {
        'type': 'array',
        'items': {
          'type': 'object',
          'properties': {
            'mid': {'type': 'integer'},
            'text': {'type': 'string'},
          },
          'required': ['mid', 'text'],
        },
      },
    },
    ['messages'],
  ),
  const AiTool('at_lists', '读我在 App 里建的 @ 名单（名单名、成员、每条 @ 几人、话术）', {}),
  const AiTool(
    'at_users',
    '在视频评论区 @ 别人（真正的 @，对方会收到提醒）。人来自 @ 名单 list 或 mids（先 find_up 拿 mid）。会排队按「评论 @ 间隔」慢慢发，单次最多 20 条。App 会弹确认',
    {
      ..._vidTargets,
      'list': {'type': 'string', 'description': '@ 名单的名字'},
      'mids': {
        'type': 'array',
        'items': {'type': 'integer'},
      },
      'text': {'type': 'string', 'description': '评论文字；不填用名单话术 / 默认话术'},
      'group': {'type': 'integer', 'description': '每条评论 @ 几人；0 = 全部放一条（默认）'},
    },
  ),
  const AiTool(
    'get_settings',
    '读取 App 全部设置（自动点赞投币、巡检 / 自动轮询、批量间隔、下载画质编码码率字幕、目录、加速…），带可选值范围',
    {},
  ),
  const AiTool(
    'set_setting',
    '修改 App 设置（key 用 get_settings 里的）。App 会弹确认',
    {
      'changes': {
        'type': 'object',
        'description': '如 {"dlQn":116,"pollMin":30}',
      },
    },
    ['changes'],
  ),
  const AiTool(
    'my_data',
    '读我的数据：history 播放历史 / toview 稍后再看 / coin 投币过的 / like 点赞过的 / fav 收藏夹列表 / fav_items 某收藏夹内容 / ups App 里选中的 UP / downloads 已下载记录 / logs 运行日志 / stats 累计统计',
    {
      'kind': {
        'type': 'string',
        'enum': [
          'history',
          'toview',
          'coin',
          'like',
          'fav',
          'fav_items',
          'ups',
          'downloads',
          'logs',
          'stats',
        ],
      },
      'fav_id': {'type': 'integer', 'description': 'kind=fav_items 时填收藏夹 id'},
    },
    ['kind'],
  ),
  const AiTool('manage_ups', '增删 App 里「关注要处理的 UP」（巡检只处理这些人）。App 会弹确认', {
    'add': {
      'type': 'array',
      'items': {'type': 'integer'},
    },
    'remove': {
      'type': 'array',
      'items': {'type': 'integer'},
    },
  }),
  const AiTool(
    'subs',
    '订阅 UP 自动下新视频（只下载，不点赞不投币）：list 看订阅 / add 订阅 / remove 取消订阅。'
        '增删 App 会弹确认；检查间隔、下视频还是 MP3、总开关用 set_setting 的 subsGapH / subsKind / subsOn',
    {
      'action': {
        'type': 'string',
        'enum': ['list', 'add', 'remove'],
      },
      'mids': {
        'type': 'array',
        'items': {'type': 'integer'},
        'description': 'add / remove 用：UP 的 mid（UID），一次最多 20 个',
      },
    },
    ['action'],
  ),
  const AiTool(
    'queue',
    '任务队列：status 看详情 / pause 暂停下载 / resume 继续（含风控暂停）/ retry 重试失败 / clear 清掉已完成',
    {
      'action': {
        'type': 'string',
        'enum': ['status', 'pause', 'resume', 'retry', 'clear'],
      },
    },
    ['action'],
  ),
  const AiTool(
    'dsh_plugins',
    '在 Dsh 插件库（DeepSeek Harness 社区插件市场 dsh-plugin.org）里搜插件：返回名字、简介、Star、仓库、电脑上的安装命令。'
        'DSH 插件跑在电脑上，手机装不了；标了「MCP 桥接」的装到电脑后，可以在 App 里连过来给你用',
    {
      'keyword': {'type': 'string', 'description': '关键词，空格分隔多个；不填 = 全部'},
      'filter': {
        'type': 'string',
        'enum': ['all', 'bili', 'bridge'],
        'description': 'bili = 只看 B站 相关；bridge = 只看能让手机连电脑 DSH 的 MCP 桥接插件',
      },
    },
  ),
  // ---------------- v1.4-C4：听歌、学习、调研 ----------------
  const AiTool('music_library', '看听歌区：曲库有几首（喵载下载的，加上扫到的本地歌）、自动合集和歌单的名字与首数', {}),
  const AiTool(
    'music_play',
    '在 App 里放歌：按歌单 / 合集的名字放，或者按心情、场景让 AI 从曲库和歌单里挑（mood）。会直接开始播放',
    {
      'name': {
        'type': 'string',
        'description': '歌单或合集的名字，比如「我喜欢」「最近下载」「学习时听」「今日推荐」；和 mood 二选一',
      },
      'mood': {'type': 'string', 'description': '想听的心情或场景，比如「写作业听的纯音乐」'},
      'mode': {
        'type': 'string',
        'enum': ['order', 'loopAll', 'loopOne', 'shuffle'],
        'description': '播放方式；不填 = 用上次的',
      },
    },
  ),
  const AiTool(
    'add_to_playlist',
    '把视频（当在线的歌）加到听歌区的歌单；没有这个名字的歌单就新建一个',
    {
      'playlist': {'type': 'string', 'description': '歌单名字'},
      ..._vidTargets,
    },
    ['playlist'],
  ),
  const AiTool(
    'search_downloads',
    '按意思在已下载里找（歌、视频、字幕等），返回标题、类型、UP、文件名',
    {
      'query': {'type': 'string', 'description': '要找什么，比如「放松的歌」「讲导数的」'},
    },
    ['query'],
  ),
  const AiTool(
    'make_notebook',
    '把几个视频做成学习笔记本（能跨视频问答带出处、排学习计划、复习提醒），用户在「学习」里打开',
    {
      'name': {'type': 'string', 'description': '笔记本名字'},
      ..._vidTargets,
    },
    ['name'],
  ),
  const AiTool(
    'research',
    '深度调研：拆搜索词搜 B站、挑有字幕的视频做成笔记本、写带出处的调研报告（要一两分钟）。报告全文会返回',
    {
      'topic': {'type': 'string', 'description': '调研题目'},
      'n': {'type': 'integer', 'description': '读几个视频，4～8，默认 6'},
    },
    ['topic'],
  ),
  const AiTool('up_digest', '做一次「关注更新摘要」：关注的人上次之后新发的视频，每个读字幕写几句话', {}),
  // ---------------- v1.6：歌单、播放器、学习、打开页面、按组加载（ai_more.dart） ----------------
  ...aiMoreTools,
];

/// 这台设备上真能用的工具。电脑版、iPhone 版不带批量互动那几样；
/// 说明里提到的安卓文件夹、巡检，在 iPhone 上换成那边的说法，免得 AI 照着说错
List<AiTool> get aiToolsHere => [
  for (final t in aiTools)
    if (!Plat.skips(t.name))
      if (Plat.ios && _iosDesc.containsKey(t.name))
        AiTool(t.name, _iosDesc[t.name]!, t.props, t.required)
      else
        t,
];

const _iosDesc = {
  'save_note': '把文字（如总结）存成 Markdown 文件，用户在系统的「文件」App → 我的 iPhone → 喵载 里能找到',
  'get_settings': '读取 App 全部设置（批量间隔、下载画质编码码率字幕、加速、睡前提醒…），带可选值范围',
  'dsh_plugins':
      '在 Dsh 插件库（DeepSeek Harness 社区插件市场 dsh-plugin.org）里搜插件：返回名字、简介、Star、仓库、电脑上的安装命令。'
      'DSH 插件跑在电脑上，iPhone 装不了；标了「MCP 桥接」的装到电脑后，可以在 App 里连过来给你用',
};

// ----------------------------- 可被 AI 读写的设置 -----------------------------

class AiSetting {
  final String key;
  final String label;
  final Object Function() get;
  final void Function(dynamic) set;
  final int lo, hi;
  final List<Object> opts; // 非空 = 只能选这些
  const AiSetting(
    this.key,
    this.label,
    this.get,
    this.set, {
    this.lo = 0,
    this.hi = 0,
    this.opts = const [],
  });

  String get range => opts.isNotEmpty
      ? '可选 ${opts.join('/')}'
      : get() is bool
      ? 'true/false'
      : get() is int
      ? '$lo~$hi'
      : '文字';

  /// 校验后写入，返回错误说明（null = 成功）
  String? apply(dynamic v) {
    final cur = get();
    if (cur is bool) {
      if (v is! bool) return '$key 要 true/false';
      set(v);
    } else if (cur is int) {
      final n = v is num ? v.toInt() : int.tryParse('$v');
      if (n == null) return '$key 要数字';
      if (opts.isNotEmpty ? !opts.contains(n) : (n < lo || n > hi))
        return '$key 超出范围（$range）';
      set(n);
    } else {
      final s = '$v'.trim();
      if (opts.isNotEmpty && !opts.contains(s)) return '$key 只能 $range';
      set(s);
    }
    return null;
  }
}

final aiSettings = <AiSetting>[
  AiSetting(
    'autoLike',
    '巡检时自动点赞',
    () => Store.I.autoLike,
    (v) => Store.I.autoLike = v,
  ),
  AiSetting(
    'autoCoin',
    '巡检时自动投币',
    () => Store.I.autoCoin,
    (v) => Store.I.autoCoin = v,
  ),
  AiSetting(
    'coinPerDay',
    '每天最多自动投币数',
    () => Store.I.coinPerDay,
    (v) => Store.I.coinPerDay = v,
    hi: 9999,
  ),
  AiSetting(
    'coinPerVideo',
    '每个视频投几个币',
    () => Store.I.coinPerVideo,
    (v) => Store.I.coinPerVideo = v,
    lo: 1,
    hi: 2,
  ),
  AiSetting(
    'coinReserve',
    '账户保留硬币数',
    () => Store.I.coinReserve,
    (v) => Store.I.coinReserve = v,
    hi: 9999,
  ),
  AiSetting(
    'perUp',
    '巡检：每位 UP 看最新几个',
    () => Store.I.perUp,
    (v) => Store.I.perUp = v,
    lo: 1,
    hi: 10,
  ),
  AiSetting(
    'maxPerRun',
    '巡检：每次最多处理几个',
    () => Store.I.maxPerRun,
    (v) => Store.I.maxPerRun = v,
    lo: 1,
    hi: 50,
  ),
  AiSetting(
    'autoGapMin',
    '打开 App 时自动巡检间隔（分钟，0=关）',
    () => Store.I.autoGapMin,
    (v) => Store.I.autoGapMin = v,
    hi: 1440,
  ),
  AiSetting(
    'pollMin',
    '开着 App 时定时巡检 / 自动轮询（分钟，0=关）',
    () => Store.I.pollMin,
    (v) => Store.I.pollMin = v,
    hi: 1440,
  ),
  AiSetting(
    'dailyTask',
    '巡检顺手做每日任务（观看 / 分享）',
    () => Store.I.dailyTask,
    (v) => Store.I.dailyTask = v,
  ),
  AiSetting(
    'batchGapSec',
    '批量操作间隔（秒）',
    () => Store.I.batchGapSec,
    (v) => Store.I.batchGapSec = v,
    lo: 1,
    hi: 120,
  ),
  AiSetting(
    'atGapSec',
    '评论 / @ 间隔（秒）',
    () => Store.I.atGapSec,
    (v) => Store.I.atGapSec = v,
    lo: 10,
    hi: 600,
  ),
  AiSetting(
    'atTemplate',
    '默认 @ 话术',
    () => Store.I.atTemplate,
    (v) => Store.I.atTemplate = v,
  ),
  AiSetting(
    'dlQn',
    '下载清晰度 qn（127 8K/126 杜比视界/125 HDR/120 4K/116 1080P60/112 1080P+/80 1080P/64 720P/32 480P/16 360P；>80 要大会员）',
    () => Store.I.dlQn,
    (v) => Store.I.dlQn = v,
    opts: const [127, 126, 125, 120, 116, 112, 80, 64, 32, 16],
  ),
  AiSetting(
    'dlCodec',
    '视频编码',
    () => Store.I.dlCodec,
    (v) => Store.I.dlCodec = v,
    opts: const ['avc', 'hevc', 'av1'],
  ),
  AiSetting(
    'dlHiRes',
    '优先无损 / 杜比音轨',
    () => Store.I.dlHiRes,
    (v) => Store.I.dlHiRes = v,
  ),
  AiSetting(
    'dlAacCompat',
    '无损时顺带 AAC 兼容音轨',
    () => Store.I.dlAacCompat,
    (v) => Store.I.dlAacCompat = v,
  ),
  AiSetting(
    'mp3Kbps',
    'MP3 码率',
    () => Store.I.mp3Kbps,
    (v) => Store.I.mp3Kbps = v,
    opts: const [128, 192, 256, 320],
  ),
  AiSetting(
    'dlAllParts',
    '多 P 视频全部下载',
    () => Store.I.dlAllParts,
    (v) => Store.I.dlAllParts = v,
  ),
  AiSetting(
    'subFormats',
    '字幕格式（逗号分隔 txt,md,srt）',
    () => (Store.I.subFormats.toList()..sort()).join(','),
    (v) {
      final s = '$v'
          .split(RegExp(r'[,，\s]+'))
          .map((e) => e.toLowerCase())
          .where(const {'txt', 'md', 'srt'}.contains)
          .toSet();
      if (s.isNotEmpty) Store.I.subFormats = s;
    },
  ),
  AiSetting(
    'subUseAi',
    '没人工字幕时用 AI 字幕',
    () => Store.I.subUseAi,
    (v) => Store.I.subUseAi = v,
  ),
  AiSetting(
    'dlConcurrency',
    '同时下载几个',
    () => Store.I.dlConcurrency,
    (v) => Store.I.dlConcurrency = v,
    lo: 1,
    hi: 6,
  ),
  AiSetting(
    'dlSkipExist',
    '已存在就跳过',
    () => Store.I.dlSkipExist,
    (v) => Store.I.dlSkipExist = v,
  ),
  AiSetting(
    'dlSubDirs',
    '自定义目录时按类型分文件夹',
    () => Store.I.dlSubDirs,
    (v) => Store.I.dlSubDirs = v,
  ),
  AiSetting(
    'dlNaming',
    '文件命名（0 标题 / 1 UP主-标题 / 2 标题[BV]）',
    () => Store.I.dlNaming,
    (v) => Store.I.dlNaming = v,
    opts: const [0, 1, 2],
  ),
  AiSetting(
    'dlConns',
    '每个文件几条连接',
    () => Store.I.dlConns,
    (v) => Store.I.dlConns = v,
    lo: 1,
    hi: 8,
  ),
  AiSetting(
    'dlSpeedTest',
    '先测速再选 CDN',
    () => Store.I.dlSpeedTest,
    (v) => Store.I.dlSpeedTest = v,
  ),
  AiSetting(
    'dlAutoCodec',
    '按手机解码能力自动换编码',
    () => Store.I.dlAutoCodec,
    (v) => Store.I.dlAutoCodec = v,
  ),
  AiSetting(
    'dlNotify',
    '后台下载通知',
    () => Store.I.dlNotify,
    (v) => Store.I.dlNotify = v,
  ),
  AiSetting(
    'dlContainer',
    '视频格式（mp4 兼容 / mkv 能内封字幕弹幕）',
    () => Store.I.dlContainer,
    (v) => Store.I.dlContainer = v,
    opts: const ['mp4', 'mkv'],
  ),
  AiSetting(
    'mkvSubs',
    'MKV 里封字幕',
    () => Store.I.mkvSubs,
    (v) => Store.I.mkvSubs = v,
  ),
  AiSetting(
    'mkvDanmaku',
    'MKV 里封弹幕轨',
    () => Store.I.mkvDanmaku,
    (v) => Store.I.mkvDanmaku = v,
  ),
  AiSetting(
    'dlCoverEmbed',
    '封面嵌进视频',
    () => Store.I.dlCoverEmbed,
    (v) => Store.I.dlCoverEmbed = v,
  ),
  AiSetting(
    'dlChapters',
    '把 UP 分的章节写进视频',
    () => Store.I.dlChapters,
    (v) => Store.I.dlChapters = v,
  ),
  AiSetting(
    'dlNfo',
    '视频旁写 NFO + 海报（Jellyfin/Emby/Kodi）',
    () => Store.I.dlNfo,
    (v) => Store.I.dlNfo = v,
  ),
  AiSetting(
    'dlRetry',
    '下载失败自动重试次数（0=不重试）',
    () => Store.I.dlRetry,
    (v) => Store.I.dlRetry = v,
    lo: 0,
    hi: 10,
  ),
  AiSetting(
    'dmFormats',
    '弹幕格式（逗号分隔 ass,xml）',
    () => (Store.I.dmFormats.toList()..sort()).join(','),
    (v) {
      final s = '$v'
          .split(RegExp(r'[,，\s]+'))
          .map((e) => e.toLowerCase())
          .where(const {'ass', 'xml'}.contains)
          .toSet();
      if (s.isNotEmpty) Store.I.dmFormats = s;
    },
  ),
  AiSetting(
    'dmBesideVideo',
    '弹幕存到视频旁边',
    () => Store.I.dmBesideVideo,
    (v) => Store.I.dmBesideVideo = v,
  ),
  AiSetting(
    'dmArea',
    '弹幕显示区域（百分比）',
    () => Store.I.dmArea,
    (v) => Store.I.dmArea = v,
    opts: const [25, 50, 75, 100],
  ),
  AiSetting(
    'dmOpacity',
    '弹幕不透明度（百分比）',
    () => Store.I.dmOpacity,
    (v) => Store.I.dmOpacity = v,
    opts: const [40, 60, 80, 100],
  ),
  AiSetting(
    'dmSpeed',
    '弹幕滚动一条要几秒',
    () => Store.I.dmSpeed,
    (v) => Store.I.dmSpeed = v,
    opts: const [6, 8, 10, 12],
  ),
  AiSetting(
    'dmFontPct',
    '弹幕字号（百分比）',
    () => Store.I.dmFontPct,
    (v) => Store.I.dmFontPct = v,
    opts: const [80, 100, 120, 150],
  ),
  AiSetting(
    'dlGroupDirs',
    '按收藏夹 / 合集 / 订阅 UP 分文件夹',
    () => Store.I.dlGroupDirs,
    (v) => Store.I.dlGroupDirs = v,
  ),
  AiSetting(
    'dlNumber',
    '合集 / 收藏夹里的视频文件名前加序号',
    () => Store.I.dlNumber,
    (v) => Store.I.dlNumber = v,
  ),
  AiSetting(
    'subsOn',
    '订阅 UP 自动下新视频（总开关）',
    () => Store.I.subsOn,
    (v) => Store.I.subsOn = v,
  ),
  AiSetting(
    'subsGapH',
    '订阅多久检查一次（小时）',
    () => Store.I.subsGapH,
    (v) => Store.I.subsGapH = v,
    opts: const [3, 6, 12, 24],
  ),
  AiSetting(
    'subsKind',
    '订阅的新视频下成什么',
    () => Store.I.subsKind,
    (v) => Store.I.subsKind = v,
    opts: const ['video', 'mp3'],
  ),
  AiSetting(
    'clipDetect',
    '识别剪贴板里的 B站 链接',
    () => Store.I.clipDetect,
    (v) => Store.I.clipDetect = v,
  ),
  AiSetting(
    'aiCompress',
    'AI 对话自动压缩上下文',
    () => Store.I.flag('aiCompress', true),
    (v) => Store.I.setFlag('aiCompress', v),
  ),
  AiSetting(
    'aiToolGroups',
    'AI 工具按组按需加载（省 token，工具多时更不容易挑错）',
    () => Store.I.flag('aiToolGroups', true),
    (v) => Store.I.setFlag('aiToolGroups', v),
  ),
  // v1.6：睡前和单词卡也让 AI 能改
  AiSetting(
    'bedOn',
    '每晚提醒放下手机',
    () => Store.I.flag('bedOn', true),
    (v) => Store.I.setFlag('bedOn', v),
  ),
  AiSetting(
    'bedAt',
    '睡前提醒时间（从 0 点起的分钟数，23:00 = 1380）',
    () => Store.I.integer('bedAt', 23 * 60),
    (v) => Store.I.setInteger('bedAt', v),
    lo: 0,
    hi: 24 * 60 - 1,
  ),
  AiSetting(
    'bedAutoSleep',
    '到点还在听歌时自动定时关闭几分钟（0 = 只提醒）',
    () => Store.I.integer('bedAutoSleep', 15),
    (v) => Store.I.setInteger('bedAutoSleep', v),
    hi: 180,
  ),
  AiSetting(
    'sleepFade',
    '定时关闭最后慢慢变小声几秒（0 = 直接停）',
    () => Store.I.integer('sleepFade', 60),
    (v) => Store.I.setInteger('sleepFade', v),
    hi: 600,
  ),
  AiSetting(
    'wordDaily',
    '每天几个新单词',
    () => Store.I.integer('wordDaily', 20),
    (v) => Store.I.setInteger('wordDaily', v),
    lo: 5,
    hi: 100,
  ),
  AiSetting(
    'notifStyle',
    '通知栏 / 锁屏的播放卡片：auto 自动（安卓 9 及以下用喵载样式）/ custom 喵载样式（带进度条）/ system 系统样式',
    () => NotifStyle.value,
    (v) => NotifStyle.set('$v'),
    opts: NotifStyle.values,
  ),
  AiSetting(
    'aiPlan',
    'AI 一次要改好几样东西时先列计划给我看',
    () => Store.I.flag('aiPlan', true),
    (v) => Store.I.setFlag('aiPlan', v),
  ),
];

/// iPhone 版没有的设置：巡检、自动点赞投币、安卓的播放卡片样式；
/// 还有 iPhone 放不了的 MKV、换不了的下载目录、关不掉的自动换编码
const _notOnIos = {
  'autoLike',
  'autoCoin',
  'coinPerDay',
  'coinPerVideo',
  'coinReserve',
  'perUp',
  'maxPerRun',
  'autoGapMin',
  'pollMin',
  'dailyTask',
  'atTemplate',
  'notifStyle',
  'dlContainer',
  'mkvSubs',
  'mkvDanmaku',
  'dlSubDirs',
  'dlAutoCodec',
};

List<AiSetting> get aiSettingsHere => [
  for (final s in aiSettings)
    if (!Plat.ios || !_notOnIos.contains(s.key)) s,
];

String toolLabel(AiCall c) {
  final more = moreToolLabel(c);
  if (more != null) return more;
  final a = c.args;
  String t() {
    final b = (a['bvids'] as List?)?.length ?? 0;
    if (toInt(a['up_mid']) > 0)
      return a['limit'] != null ? '该 UP 最新 ${a['limit']} 个视频' : '该 UP 全部视频';
    return '$b 个视频';
  }

  return switch (c.name) {
    'find_up' => '找 UP：${a['name'] ?? ''}',
    'list_videos' => a['all'] == true ? '列出全部投稿' : '列出投稿',
    'search_videos' => '搜视频：${a['keyword'] ?? ''}',
    'download' => '下载 ${t()}',
    'dyn_images' => '下载动态原图',
    'get_subtitles' => '读字幕：${t()}',
    'watch_video' => '看视频：${a['bvid'] ?? ''}',
    'play_video' => '打开播放：${a['bvid'] ?? ''}',
    'up_profile' => '看 UP 资料',
    'edit_my_title' => '改投稿标题',
    'search_subtitles' => '在字幕里找：${a['keyword'] ?? ''}',
    'read_comments' => '读评论区：${a['bvid'] ?? ''}',
    'reply_comment' => '回复一条评论',
    'save_note' => '保存：${a['filename'] ?? ''}.md',
    'like' => '点赞 ${t()}',
    'coin' => '投币 ${t()}',
    'comment' => '评论 ${t()}',
    'reply_notices' => '看看谁回复了我',
    'reply' => '回复 ${(a['replies'] as List?)?.length ?? 0} 条评论',
    'my_status' => '查看账号状态',
    'patrol' => '巡检一次',
    'dm_sessions' => '看私信列表',
    'dm_read' => '读私信',
    'dm_send' => '发 ${(a['messages'] as List?)?.length ?? 0} 条私信',
    'at_lists' => '看 @ 名单',
    'at_users' =>
      '@ 人：${a['list'] ?? '${(a['mids'] as List?)?.length ?? 0} 人'}',
    'get_settings' => '读取设置',
    'set_setting' =>
      '改设置：${((a['changes'] as Map?) ?? const {}).keys.join('、')}',
    'my_data' => '读我的数据：${a['kind'] ?? ''}',
    'manage_ups' => '调整关注的 UP',
    'queue' => '任务队列：${a['action'] ?? ''}',
    'dsh_plugins' => '搜 Dsh 插件：${a['keyword'] ?? '全部'}',
    'music_library' => '看听歌区',
    'music_play' => '放歌：${a['name'] ?? a['mood'] ?? ''}',
    'add_to_playlist' => '加到歌单「${a['playlist'] ?? ''}」',
    'search_downloads' => '搜下过的：${a['query'] ?? ''}',
    'make_notebook' => '做学习笔记本「${a['name'] ?? ''}」',
    'research' => '深度调研：${a['topic'] ?? ''}',
    'up_digest' => '关注更新摘要',
    'subs' => switch ('${a['action']}') {
      'add' => '订阅 UP（${(a['mids'] as List?)?.length ?? 0} 位）',
      'remove' => '取消订阅（${(a['mids'] as List?)?.length ?? 0} 位）',
      _ => '看订阅',
    },
    _ when c.name.startsWith('mcp_') => '插件：${Mcp.find(c.name)?.$2 ?? c.name}',
    _ => c.name,
  };
}

// ----------------------------- 对话 + 执行 -----------------------------

class AiAsk {
  final String title;
  final String detail;
  final Completer<bool> done = Completer<bool>();

  /// v1.3：批量操作前列出会影响的每一项，用户可以取消勾选
  final List<String> items;
  final Set<int> picked;
  AiAsk(this.title, this.detail, {this.items = const []})
    : picked = {for (var i = 0; i < items.length; i++) i};
}

/// v1.3：一个对话的一次运行（停止、取消、进度、等确认）
class AiRun {
  /// 工具结果之后要补发的消息（比如看视频抽的截图）
  final List<AiMsg> extra = [];
  bool stop = false;
  final CancelToken cancel = CancelToken();
  String status = '';
  AiAsk? ask;
}

/// v1.3：只读模式下不让 AI 用的工具（会改动账号的）
const readOnlyBlocked = {
  'like',
  'unlike',
  'coin',
  'comment',
  'reply',
  'reply_comment',
  'dm_send',
  'at_users',
  'patrol',
  'manage_ups',
  'edit_my_title',
  'to_view',
  'follow',
  'fav',
};

/// v1.4-C1：会改东西的工具。一轮里有两个以上时，先给用户看计划
bool planWorthy(AiCall k) {
  if (readOnlyBlocked.contains(k.name)) return true;
  final act = '${k.args['action'] ?? ''}';
  return switch (k.name) {
    'download' || 'dyn_images' || 'save_note' || 'set_setting' => true,
    'subs' => act == 'add' || act == 'remove',
    'queue' => act.isNotEmpty && act != 'status',
    _ => false,
  };
}

class AiAgent extends ChangeNotifier {
  AiAgent._();
  static final AiAgent I = AiAgent._();

  final List<AiChat> chats = [];
  AiChat? cur;
  String userName = '';

  /// v1.3：每个对话各自在后台跑，切到别的对话不影响；回来时接着显示进度
  final Map<AiChat, AiRun> runs = {};
  final _cmts = <int, (VideoItem, Cmt)>{};

  /// v1.3：AI 想在 App 里打开播放一个视频（main.dart 设置）
  void Function(VideoItem v, int start)? onPlay;

  /// 当前这段代码属于哪个对话的运行（用 Zone 传，工具实现里不用到处带参数）
  AiRun? get _rc => Zone.current[#aiRun] as AiRun?;
  bool get _stop => _rc?.stop ?? false;
  CancelToken? get _cancel => _rc?.cancel;

  /// 正在看的这个对话是不是在跑
  bool get busy => cur != null && runs.containsKey(cur);
  String get status => runs[cur]?.status ?? '';

  /// 正在看的这个对话里等用户确认的卡片（测试可以直接塞一个）
  AiAsk? _askOverride;
  AiAsk? get ask => runs[cur]?.ask ?? _askOverride;
  set ask(AiAsk? a) => _askOverride = a;
  bool running(AiChat c) => runs.containsKey(c);

  /// 回复写完时调用（v1.3 全局记忆用）
  Future<void> Function(AiChat c)? onTurnDone;

  /// 正在想那三句「接着聊」的回答；想好了或者你先开口了就拿掉
  final Map<AiMsg, CancelToken> _nexting = {};
  bool nexting(AiMsg m) => _nexting.containsKey(m);

  /// 换成假的客户端（测试）
  AiClient Function(AiConfig c) client = AiClient.new;

  void _dropNext(AiChat c) {
    for (final m in c.msgs) {
      _nexting.remove(m)?.cancel();
      if (m.next.isNotEmpty) m.next = const [];
    }
  }

  /// 答完了，想三句接下来能说的。放在后台，不挡你打字
  Future<void> _next(AiChat c, AiMsg m, CancelToken cancel) async {
    final at = c.msgs.lastIndexWhere((x) => x.role == 'user');
    final l = await AiNext.make(
      client(AiConfig.current.light),
      at < 0 ? '' : c.msgs[at].text,
      m.text,
      tools: [
        for (final x in c.msgs.skip(at < 0 ? 0 : at))
          for (final k in x.calls) k.name,
      ],
      cancel: cancel,
    );
    // 等的时候你已经接着说了、删了这个对话：不要了
    if (!identical(_nexting[m], cancel)) return;
    _nexting.remove(m);
    m.next = l;
    await _save();
    notifyListeners();
  }

  /// 流式输出时节流刷新界面
  DateTime _lastPaint = DateTime(0);
  final _rand = Random();

  // 本次运行的缓存：BV → 视频，mid → 全部投稿，回复通知
  final Map<String, VideoItem> _vids = {};
  final Map<int, List<VideoItem>> _upAll = {};
  final Map<int, ReplyNotice> _notices = {};

  /// v1.4「清空全部数据」：停掉所有对话，内存里的对话和缓存也清掉（不再写回存储）
  void forgetAll() {
    for (final r in runs.values.toList()) {
      _stopRun(r);
    }
    runs.clear();
    chats.forEach(_dropNext);
    chats.clear();
    cur = null;
    _vids.clear();
    _upAll.clear();
    _notices.clear();
    userMid = 0;
    notifyListeners();
  }

  Future<void> load() async {
    chats
      ..clear()
      ..addAll(
        // 一个对话坏了不影响别的（以前坏的那个后面的全没了）
        Keep.list('aiChats', (j) => AiChat.fromJson(j as Map<String, dynamic>)),
      );
  }

  Future<void> _save() async {
    chats.sort((a, b) => b.ts.compareTo(a.ts));
    while (chats.length > 40) {
      chats.removeLast();
    }
    await Store.I.setStr(
      'aiChats',
      jsonEncode(chats.map((e) => e.toJson()).toList()),
    );
  }

  /// 陪刷悬浮窗的聊天也放进列表里，和别的对话一样能翻、能接着聊、能删
  Future<void> keepChat(AiChat c) async {
    if (!chats.contains(c)) chats.add(c);
    await _save();
    notifyListeners();
  }

  void newChat() {
    cur = null;
    notifyListeners();
  }

  void open(AiChat c) {
    cur = c;
    notifyListeners();
  }

  Future<void> remove(AiChat c) async {
    final r = runs[c];
    if (r != null) _stopRun(r);
    _dropNext(c);
    chats.remove(c);
    AiImages.deleteAll(c.msgs.expand((m) => m.imgs));
    if (cur == c) cur = null;
    await _save();
    notifyListeners();
  }

  void answer(bool ok) {
    final a = ask;
    if (a != null && !a.done.isCompleted) a.done.complete(ok);
  }

  /// 停掉正在看的这个对话
  void stop() {
    final r = runs[cur];
    if (r != null) _stopRun(r);
  }

  void _stopRun(AiRun r) {
    r.stop = true;
    r.cancel.cancel();
    final a = r.ask;
    if (a != null && !a.done.isCompleted) a.done.complete(false);
    Batch.I.stopCollect();
  }

  /// v1.3：批量确认，列出每个视频，可取消勾选；返回勾上的（null = 用户不要）
  Future<List<VideoItem>?> _confirmPick(
    String title,
    String detail,
    List<VideoItem> vs,
  ) async {
    final r = _rc;
    if (r == null) return null;
    final done = {for (final h in Store.I.dlHistory) h.title};
    final a = AiAsk(
      title,
      detail,
      items: [
        for (final v in vs)
          '${done.contains(v.title) ? '【已下过】' : ''}${v.title} · ${v.upName}',
      ],
    );
    r.ask = a;
    r.status = '等你确认…';
    notifyListeners();
    final ok = await a.done.future;
    r.ask = null;
    notifyListeners();
    if (!ok) return null;
    return [
      for (var i = 0; i < vs.length; i++)
        if (a.picked.contains(i)) vs[i],
    ];
  }

  Future<bool> _confirm(String title, String detail) async {
    final r = _rc;
    final a = AiAsk(title, detail);
    if (r == null) return false;
    r.ask = a;
    r.status = '等你确认…';
    notifyListeners();
    final ok = await a.done.future;
    r.ask = null;
    notifyListeners();
    return ok;
  }

  /// v1.4-C1：一轮里要改两样以上东西时，先列计划让用户勾选；返回被去掉的调用 id。
  /// 每一步自己的确认（点赞、投币、下载清单等）照样会再问。
  Future<Set<String>> _plan(List<AiCall> calls) async {
    final steps = [
      for (final k in calls)
        if (planWorthy(k)) k,
    ];
    if (steps.length < 2 || _stop || !Store.I.flag('aiPlan', true)) return {};
    final r = _rc;
    if (r == null) return {};
    final a = AiAsk(
      '接下来要做 ${steps.length} 件事',
      '先看一眼计划，不想做的可以去掉。每一步该确认的地方还会单独问你。',
      items: [for (final k in steps) toolLabel(k)],
    );
    r.ask = a;
    r.status = '等你看计划…';
    notifyListeners();
    final ok = await a.done.future;
    r.ask = null;
    notifyListeners();
    return {
      for (var i = 0; i < steps.length; i++)
        if (!ok || !a.picked.contains(i)) steps[i].id,
    };
  }

  void _status(String s) {
    final r = _rc;
    if (r == null) return;
    r.status = s;
    notifyListeners();
  }

  void _paint() {
    final now = DateTime.now();
    if (now.difference(_lastPaint).inMilliseconds < 50) return;
    _lastPaint = now;
    notifyListeners();
  }

  /// 问一轮模型：默认流式（设置里可关），边生成边往 [m] 里写
  Future<AiReply> _ask(AiChat c, List<AiTool> tools, AiMsg m) {
    final cli = AiClient(AiConfig.current);
    if (!Store.I.flag('aiStream', true)) {
      return cli.chatFull(_system(c), _context(c), tools, cancel: _cancel);
    }
    return cli.chatStream(
      _system(c),
      _context(c),
      tools,
      cancel: _cancel,
      onThink: (d) {
        if (m.think.isEmpty) _status('深度思考中…');
        m.think += d;
        _paint();
      },
      onText: (d) {
        if (m.text.isEmpty) _status('回答中…');
        m.text += d;
        _paint();
      },
    );
  }

  /// v1.6：每个对话打开了哪些工具组（只在这次运行里记，重开 App 会按对话内容重新猜）
  final _openGroups = <String, Set<String>>{};

  Set<String> _groups(AiChat c) {
    final set = _openGroups.putIfAbsent(c.id, () => <String>{});
    final lastUser = c.msgs.lastWhere(
      (m) => m.role == 'user',
      orElse: () => AiMsg('user', ''),
    );
    final used = [
      for (final m in c.msgs.skip(c.cut))
        for (final k in m.calls) k.name,
    ];
    set.addAll(guessGroups(lastUser.text, used));
    return set;
  }

  /// v1.8：长记忆（由 main.dart 接上 AiMemory）。[memoryPrompt] 放进系统提示，同一个对话里不换；
  /// [turnMemory] 是和某一句话有关的几句，跟在那句后面，以后也一直在那儿：
  /// 前面的聊天和上次发的一模一样，接口才能按缓存价算
  String Function(String query, [AiChat? c])? memoryPrompt;
  String Function(AiChat c, AiMsg m)? turnMemory;

  AiMsg _withMemory(AiChat c, AiMsg m) {
    if (m.role != 'user' || m.name == 'frames') return m;
    final mem = turnMemory?.call(c, m) ?? '';
    return mem.isEmpty ? m : AiMsg('user', '${m.text}\n\n$mem', imgs: m.imgs);
  }

  String _system([AiChat? c]) {
    final now = DateTime.now();
    final lastUser =
        c?.msgs
            .lastWhere((m) => m.role == 'user', orElse: () => AiMsg('user', ''))
            .text ??
        '';
    final mem = memoryPrompt?.call(lastUser, c) ?? '';
    final ios = Plat.ios, pc = Plat.desktop;
    return '''你是「喵载」App 里的 AI 助理，运行在用户${ios ? '的 iPhone ' : pc ? '电脑' : '手机'}上，用工具帮用户操作 B站${userName.isEmpty ? '' : '（当前登录账号：$userName）'}。
规则：
1. 需要信息就调用工具，不要编造 BV 号、mid、视频内容。用户说 UP 名字时先 find_up；有多个同名候选就选粉丝最像本人的第一个，并在回答里说明。
2. 对某 UP 的全部 / 最新 N 个视频批量操作时，直接用 up_mid（+ limit），不要逐个列 BV 号。
3. ${ios ? '下载、回复评论、动态原图' : pc ? '下载、评论、回复、动态原图' : '下载、点赞、投币、评论、回复、巡检、动态原图'}，App 会弹确认卡片给用户，你直接调用工具即可，不要先用文字反问。
4. 总结视频：先 get_subtitles 拿字幕再总结；用户想保存时用 save_note。视频多时先概括每个视频一两句，再写总体结论。
5. 写${ios ? '回复' : pc ? '评论 / 回复' : '评论 / 回复 / 私信'}要自然友善、简短、贴合内容，不发广告、不刷屏、不引战。
6. 一次能把用户的一句话拆成多个步骤连续完成；全部做完后用简体中文简短汇报结果。
7. ${ios ? '这是 iPhone 版，没有：点赞、投币、发新评论（只能回复已有的评论）、巡检、发私信、批量 @、陪刷悬浮窗、自动看屏、在 App 里装更新。用户要这些就直说没有，别用别的工具凑，也不要在回复里手打 @昵称。' : pc ? '这是电脑版，没有：点赞、投币、巡检、发私信、批量 @。用户要这些就直说没有，别用别的工具凑，也不要在评论里手打 @昵称。' : '@ 别人用 at_users（真正的 @，对方会收到提醒），不要在 comment 文字里手打 @昵称。私信用 dm_send。'}
8. 设置 / ${ios ? '' : '自动轮询（pollMin、autoGapMin）/ '}下载规格（dlQn、dlCodec、mp3Kbps、字幕格式…）先 get_settings 再 set_setting。
9. 用户问「你能做什么 / 有哪些功能」时，按类别完整列出你的全部工具能力（含插件），不要只挑几个。
10. 听歌：用户说「暂停」「下一首」「放我喜欢的」这类，直接用 player / music_play；建歌单、加歌、删歌、排顺序用 playlist（先 show 看序号再删 / 挪）；按心情建歌单用 playlist_auto。只动本机歌单，删歌单会问用户。${ios ? '想听手机里别处的歌' : '想听${pc ? '电脑' : '手机'}里本来就有的歌、按文件夹建歌单'}、导入 m3u / pls 歌单文件：open_page 打开 local_music，让用户点「${ios ? '挑本地歌' : '扫描'}」，扫完就在曲库里。
11. 只有页面能做的事（只下载一段、抓取评论、主题、备份、切换账号…）用 open_page 打开，告诉用户点哪里。视频点一下就是在线看，不用先下载；勾封面右上角的小框才是选中，能一次下好几个；别的操作${pc ? '右键点' : '长按'}视频。
12. 用户想听你说话：点回答下面的小喇叭念那一条，打开输入框里的喇叭以后每条都自动念。声音在「语音朗读」页填（open_page 打开 voice），要的是文字转语音的模型，不是实时语音模型${pc ? '；电脑没有自带的朗读，要先填' : '；不填就用${ios ? '系统' : '手机'}自带的'}。你自己开不了这个开关，别说已经开了。
App 功能一览：首页概览（等级、硬币${ios ? '' : '、每日任务、巡检'}）、UP 主批量处理（${Plat.noBulk ? '下载 / 动态原图' : '点赞 / 投币 / 下载 / @ / 动态原图'}）、发现（推荐 / 热门 / 搜索）、任务队列、我的主页（历史 / 投币 / 点赞 / 收藏 / 合集）、已下载、听歌区（歌单、自动合集、本地歌、睡前模式、歌词）、学习（专注模式、高考打卡、单词卡、网课笔记、学习笔记本、错题本、AI 帮你学）、只下载一段、抓取评论、B站 分享链接直达、设置。${Mcp.servers.any((s) => s.on && s.tools.isNotEmpty) ? '\n已接入插件：${Mcp.servers.where((s) => s.on && s.tools.isNotEmpty).map((s) => s.name).join('、')}（工具名以 mcp_ 开头）。' : ''}
${Store.I.flag('aiToolGroups', true) && c != null ? toolCatalog(_groups(c)) : ''}
今天是 ${now.year}-${now.month}-${now.day}。$mem${CatFood.on ? CatFood.aiPersona : ''}''';
  }

  static int _size(AiMsg m) =>
      m.text.length +
      m.calls.fold<int>(0, (s, k) => s + jsonEncode(k.args).length + 20);

  /// 自动压缩：没压缩的部分超过约 2.4 万字时，让模型把较早的对话总结成一段摘要，
  /// 之后只发「摘要 + 最近几轮」。界面上的消息全保留，只是不再发给模型。
  Future<void> _compress(AiChat c) async {
    if (!Store.I.flag('aiCompress', true)) return;
    final live = [
      for (var i = c.cut; i < c.msgs.length; i++) i,
    ].where((i) => c.msgs[i].role != 'error');
    final total = live.fold<int>(0, (s, i) => s + _size(c.msgs[i]));
    if (total < 24000 && live.length < 60) return;
    // 留最近 3 次用户提问开始的部分；切点必须落在 user 消息上（工具调用和结果不能拆开）
    var users = 0, keepFrom = c.msgs.length;
    for (var i = c.msgs.length - 1; i > c.cut; i--) {
      if (c.msgs[i].role == 'user' && ++users == 3) {
        keepFrom = i;
        break;
      }
    }
    if (keepFrom <= c.cut || keepFrom >= c.msgs.length) return;
    final buf = StringBuffer();
    if (c.summary.isNotEmpty) buf.writeln('【之前的摘要】\n${c.summary}\n');
    for (var i = c.cut; i < keepFrom; i++) {
      final m = c.msgs[i];
      if (m.role == 'error') continue;
      var t = m.text;
      if (m.role == 'tool' && t.length > 1500) t = '${t.substring(0, 1500)}…';
      final calls = m.calls
          .map((k) => '${k.name}${jsonEncode(k.args)}')
          .join('；');
      buf.writeln('${m.role}：$t${calls.isEmpty ? '' : '（调用：$calls）'}');
    }
    _status('对话太长，自动压缩上下文…');
    final (s, _) = await AiClient(AiConfig.current.light).chat(
      '你负责压缩对话记录。用简体中文写一份不超过 800 字的摘要，保留：用户的目标和偏好、'
      '已经做完的操作及结果、提到过的 UP 名字和 mid、BV 号、收藏夹 / 名单名字、未完成的事。不要客套。',
      [AiMsg('user', buf.toString())],
      const [],
      cancel: _cancel,
    );
    if (s.trim().isEmpty) return;
    c.summary = s.trim();
    c.msgs.insert(keepFrom, AiMsg('note', '以上对话已自动压缩成摘要，AI 仍记得要点'));
    c.cut = keepFrom + 1;
  }

  /// 发给模型的上下文：摘要 + 压缩点之后的消息；去掉 error / note，最多 40 条，旧的工具结果截短省 token
  List<AiMsg> _context(AiChat c) {
    var l = c.msgs
        .skip(c.cut)
        .where((m) => m.role != 'error' && m.role != 'note')
        .map((m) => _withMemory(c, m))
        .toList();
    if (l.length > 40) l = l.sublist(l.length - 40);
    while (l.isNotEmpty && l.first.role != 'user') {
      l.removeAt(0);
    }
    if (c.summary.isNotEmpty && l.isNotEmpty) {
      l[0] = AiMsg(
        'user',
        '（前面对话的摘要：${c.summary}）\n\n${l[0].text}',
        imgs: l[0].imgs,
      );
    }
    // 图片只带最近两条（旧的换成文字说明，省 token）
    var pics = 0;
    for (var i = l.length - 1; i >= 0; i--) {
      if (l[i].imgs.isEmpty) continue;
      if (++pics > 2)
        l[i] = AiMsg('user', '${l[i].text}\n（这里原本附了 ${l[i].imgs.length} 张图）');
    }
    final keep = l.length - 8;
    return [
      for (var i = 0; i < l.length; i++)
        l[i].role == 'tool' && i < keep && l[i].text.length > 600
            ? AiMsg(
                'tool',
                '${l[i].text.substring(0, 600)}…（已截短）',
                callId: l[i].callId,
                name: l[i].name,
              )
            : l[i],
    ];
  }

  Future<void> send(String text) async {
    final t = text.trim();
    if (t.isEmpty || busy) return;
    final c = cur ??= AiChat('${DateTime.now().microsecondsSinceEpoch}');
    if (!chats.contains(c)) chats.insert(0, c);
    if (c.title.isEmpty) c.title = t.length > 20 ? '${t.substring(0, 20)}…' : t;
    c.ts = DateTime.now().millisecondsSinceEpoch;
    _dropNext(c);
    final imgs = AiImages.pending.value;
    AiImages.pending.value = const [];
    c.msgs.add(AiMsg('user', t, imgs: imgs));
    final r = runs[c] = AiRun();
    await runZoned(() => _loop(c, r), zoneValues: {#aiRun: r});
  }

  Future<void> _loop(AiChat c, AiRun r) async {
    var ok = false;
    _status('思考中…');
    try {
      // v1.4：电脑版、iPhone 版不给 AI 批量互动类工具
      final all = aiToolsHere;
      // v1.6：工具按组按需加载。用户这句话的意思、这段对话用过的工具会自动打开对应的组；
      // 其它组模型要用时先 open_tools。关掉开关就和以前一样全带上
      final open = _groups(c);
      for (var round = 0; round < 12 && !_stop; round++) {
        final tools = [
          ...(Store.I.flag('aiToolGroups', true) ? pickTools(all, open) : all),
          ...Mcp.aiTools(),
        ];
        try {
          await _compress(c);
        } on DioException catch (e) {
          if (e.type == DioExceptionType.cancel) rethrow;
        } catch (_) {} // 压缩失败不影响正常对话（退回按条数截断）
        _status('思考中…');
        final m = AiMsg('assistant', '');
        c.msgs.add(m);
        notifyListeners();
        final AiReply out;
        try {
          out = await _ask(c, tools, m);
        } catch (_) {
          if (m.text.trim().isEmpty && m.think.trim().isEmpty) c.msgs.remove(m);
          rethrow;
        }
        final calls = out.calls;
        final i = c.msgs.indexOf(m);
        final done = AiMsg(
          'assistant',
          out.text,
          calls: calls,
          think: out.think.isNotEmpty ? out.think : m.think.trim(),
          raw: out.raw,
        );
        if (i >= 0) {
          c.msgs[i] = done;
        } else {
          c.msgs.add(done);
        }
        notifyListeners();
        if (calls.isEmpty) {
          ok = true;
          break;
        }
        final cut = await _plan(calls);
        for (final k in calls) {
          var out = '用户中止了';
          if (!_stop && cut.contains(k.id)) {
            out = '用户在计划里去掉了这一步，不要再做';
          } else if (!_stop) {
            _status('${toolLabel(k)}…');
            try {
              out = await _run(k);
            } on ApiError catch (e) {
              out = e.isRiskControl
                  ? '被 B站 风控拦截（${e.code}），请停止批量操作，过一阵再试'
                  : '出错：$e';
            } on DioException catch (e) {
              out = friendly(e);
            } catch (e) {
              out = '出错：$e';
            }
          }
          if (out.length > 40000) out = '${out.substring(0, 40000)}…（太长已截断）';
          c.msgs.add(AiMsg('tool', out, callId: k.id, name: k.name));
          notifyListeners();
        }
        if (r.extra.isNotEmpty) {
          c.msgs.addAll(r.extra);
          r.extra.clear();
          notifyListeners();
        }
      }
    } on DioException catch (e) {
      c.msgs.add(
        AiMsg('error', e.type == DioExceptionType.cancel ? '已停止' : friendly(e)),
      );
    } on ApiError catch (e) {
      final pic = c.msgs.any((m) => m.imgs.isNotEmpty);
      c.msgs.add(
        AiMsg(
          'error',
          pic && e.code >= 400 && e.code < 500
              ? '这个模型（${AiConfig.current.label}）可能看不了图片。换一个能看图的模型再试，'
                    '比如通义 qwen-vl、智谱 glm-4v、Kimi 视觉版、GPT-4o 或 Claude。\n原始错误（${e.code}）：${e.message}'
              : '模型接口出错（${e.code}）：${e.message}',
        ),
      );
    } catch (e) {
      c.msgs.add(AiMsg('error', '出错：$e'));
    } finally {
      // 模型发了工具调用但没来得及给结果（被停止）：补上，免得下次请求格式不对
      final last = c.msgs.lastWhere(
        (m) => m.role != 'error',
        orElse: () => AiMsg('user', ''),
      );
      if (last.role == 'assistant' && last.calls.isNotEmpty) {
        for (final k in last.calls) {
          c.msgs.add(AiMsg('tool', '用户中止了', callId: k.id, name: k.name));
        }
      }
      final a = r.ask;
      if (a != null && !a.done.isCompleted) a.done.complete(false);
      runs.remove(c);
      // 先占好位置再刷新，三句话出来时上面的字不会跳
      if (ok && !r.stop && AiNext.on && c.msgs.last.text.trim().isNotEmpty) {
        final m = c.msgs.last, k = CancelToken();
        _nexting[m] = k;
        unawaited(_next(c, m, k));
      }
      await _save();
      notifyListeners();
    }
    // 写记忆放在后台，不挡下一句
    if (ok && !r.stop) {
      unawaited(
        onTurnDone
            ?.call(c)
            .catchError((Object e) => Oops.note('AI', '这轮对话没能写进记忆', e)),
      );
    }
  }

  // ----------------------------- 工具实现 -----------------------------

  static String _date(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
    return '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
  }

  String _line(VideoItem v) => '${v.bvid} | ${_date(v.pubTs)} | ${v.title}';

  Future<List<VideoItem>> _allOf(int mid) async {
    final c = _upAll[mid];
    if (c != null) return c;
    _status('收集该 UP 的全部视频…');
    final list = await VideoPager(
      mid,
    ).all(cancelled: () => _stop, onProgress: (n) => _status('收集视频：已找到 $n 个'));
    for (final v in list) {
      _vids[v.bvid] = v;
    }
    if (!_stop) _upAll[mid] = list;
    return list;
  }

  Future<List<VideoItem>> _targets(Map<String, dynamic> a) async {
    final out = <VideoItem>[];
    final mid = toInt(a['up_mid']);
    if (mid > 0) out.addAll(await _allOf(mid));
    for (final b in (a['bvids'] as List?) ?? const []) {
      final s = '$b'.trim();
      if (s.isEmpty) continue;
      final v = _vids[s] ??= await BiliApi.I.videoInfo(bvid: s);
      if (!out.any((e) => e.aid == v.aid)) out.add(v);
    }
    final lim = toInt(a['limit']);
    return lim > 0 && out.length > lim ? out.sublist(0, lim) : out;
  }

  String _who(List<VideoItem> vs) {
    final ups = vs.map((v) => v.upName).toSet();
    final head = vs.take(3).map((v) => '·${v.title}').join('\n');
    return '${ups.length == 1 ? '「${ups.first}」的' : '${ups.length} 位 UP 的'} ${vs.length} 个视频：\n$head${vs.length > 3 ? '\n…' : ''}';
  }

  Future<String> _run(AiCall k) async {
    final a = k.args;
    final api = BiliApi.I;
    if (Plat.skips(k.name)) {
      return Plat.desktop
          ? '电脑版不带这个功能（批量点赞 / 投币 / 巡检 / 私信 / @），请用手机版'
          : 'iPhone 版不带这个功能（批量点赞 / 投币 / 发评论 / 巡检 / 私信 / @）。告诉用户没做，别换别的工具绕';
    }
    if (Store.I.readOnly && readOnlyBlocked.contains(k.name)) {
      return '只读模式开着，这一步会改动账号，没做。要用的话请用户去 设置 → 只读模式 关掉';
    }
    if (k.name == 'open_tools') {
      final rc = _rc;
      final c =
          runs.entries.where((e) => identical(e.value, rc)).firstOrNull?.key ??
          cur;
      final got = <String>[];
      for (final g in (a['groups'] as List?) ?? const []) {
        final grp = aiGroupOf('$g');
        if (grp == null) continue;
        if (c != null) _groups(c).add(grp.key);
        got.add('${grp.name}：${grp.here.join('、')}');
      }
      if (got.isEmpty) {
        return '没有这样的组。有：${aiToolGroups.map((g) => g.key).join('、')}';
      }
      return '打开了，下一步就能用：\n${got.join('\n')}';
    }
    final more = await AiMore.run(
      k,
      confirm: _confirm,
      status: _status,
      cancel: _cancel,
    );
    if (more != null) return more;
    switch (k.name) {
      case 'unlike':
        final vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        final un = await _confirmPick('取消点赞（只能撤销赞，投出去的硬币撤不回）', _who(vs), vs);
        if (un == null || un.isEmpty) return '用户取消了';
        var ok = 0;
        for (final v in un) {
          try {
            await api.unlike(v.aid);
            ok++;
          } catch (e) {
            Oops.note('AI', '取消点赞', e);
          }
          await Future.delayed(const Duration(milliseconds: 1500));
        }
        return '已取消 $ok 个赞${ok < un.length ? '，${un.length - ok} 个没成功' : ''}';

      case 'to_view':
        var vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        if (vs.length > 30) vs = vs.sublist(0, 30);
        final tv = await _confirmPick('加到稍后再看', _who(vs), vs);
        if (tv == null || tv.isEmpty) return '用户取消了';
        var ok = 0;
        for (final v in tv) {
          try {
            await api.toViewAdd(v.aid);
            ok++;
          } catch (e) {
            Oops.note('AI', '加到稍后再看', e);
          }
          await Future.delayed(const Duration(milliseconds: 800));
        }
        return '已把 $ok 个视频加到稍后再看${ok < tv.length ? '，${tv.length - ok} 个没成功' : ''}';

      case 'find_up':
        final name = '${a['name'] ?? ''}'.trim().toLowerCase();
        final mine = Store.I.selectedUps
            .where((u) => u.name.toLowerCase().contains(name))
            .toList();
        final found = await api.searchUser('${a['name']}');
        final all = {
          for (final u in [...mine, ...found.take(6)]) u.mid: u,
        }.values;
        if (all.isEmpty) return '没找到叫「${a['name']}」的 UP';
        return all
            .map(
              (u) =>
                  'mid=${u.mid} 名字=${u.name}${mine.contains(u) ? '（在我的关注列表里）' : ''}',
            )
            .join('\n');

      case 'list_videos':
        final mid = toInt(a['mid']);
        List<VideoItem> vs;
        int? total;
        if (a['all'] == true) {
          vs = await _allOf(mid);
          total = vs.length;
        } else {
          final p = VideoPager(mid);
          vs = await p.next();
          total = p.total;
          for (final v in vs) {
            _vids[v.bvid] = v;
          }
        }
        if (vs.isEmpty) return '这个 UP 没有视频';
        final shown = vs.take(80).map(_line).join('\n');
        return 'UP：${vs.first.upName}，共 ${total ?? '?'} 个投稿，下面列出 ${min(80, vs.length)} 个（BV | 日期 | 标题）：\n$shown';

      case 'search_videos':
        final vs = await api.search('${a['keyword']}', 1);
        for (final v in vs) {
          _vids[v.bvid] = v;
        }
        if (vs.isEmpty) return '没搜到';
        return vs
            .map((v) => '${_line(v)} | UP:${v.upName}(mid ${v.upMid})')
            .join('\n');

      case 'download':
        final kinds = {
          for (final s in (a['kinds'] as List?) ?? const ['video'])
            if (JobKind.values.asNameMap()['$s'] case final k?) k,
        };
        if (kinds.isEmpty) return 'kinds 不对';
        final vs = await _targets(a);
        if (vs.isEmpty) return '没有要下载的视频';
        final what = kinds
            .map((e) => e.label.replaceFirst('下载', ''))
            .join(' + ');
        final got = await _confirmPick('下载 $what', _who(vs), vs);
        if (got == null || got.isEmpty) return '用户取消了';
        final n = Batch.I.addAll(got, kinds);
        return '已加入 $n 个下载任务（${got.length} 个视频 × $what${got.length < vs.length ? '，用户去掉了 ${vs.length - got.length} 个' : ''}），在后台慢慢下，聊天框上面和「任务」页都能看进度。';

      case 'dyn_images':
        final mid = toInt(a['mid']);
        final pages = a['pages'] == null ? 3 : toInt(a['pages']);
        _status('翻动态找图片…');
        final up = UpInfo(mid: mid, name: '这个 UP', face: '');
        final ps = await Batch.I.collectDyn(up, maxPages: pages);
        if (ps.isEmpty) return '最近${pages == 0 ? '' : ' $pages 页'}动态里没有带图的';
        final n = ps.fold<int>(0, (s, p) => s + p.pics.length);
        if (!await _confirm(
          '下载动态原图',
          '「${ps.first.upName}」${ps.length} 条带图动态，共 $n 张原图',
        )) {
          return '用户取消了';
        }
        Batch.I.addDyn(ps);
        return '已加入 ${ps.length} 条动态（$n 张原图）的下载任务。';

      case 'watch_video':
        final bv = '${a['bvid'] ?? ''}'.trim();
        if (!bv.startsWith('BV')) return '要给 BV 号';
        final n =
            (a['frames'] == null
                    ? Store.I.integer('aiFrames', 8)
                    : toInt(a['frames']))
                .clamp(4, 16);
        final v = _vids[bv] ??= await api.videoInfo(bvid: bv);
        final pages = await api.videoPages(v.aid);
        if (pages.isEmpty) return '没拿到分P信息';
        final cid = pages.first.$1;
        final ok = await _confirm(
          '看视频截图',
          '「${v.title}」\n抽 $n 张截图（每 4 张拼成一张，共 ${(n + 3) ~/ 4} 张图，约 ${(n + 3) ~/ 4 * 60} KB），'
              '加上字幕和点赞最多的 5 条热评一起发给模型。\n每张图大约消耗几百到一千多 token；模型要支持看图。',
        );
        if (!ok) return '用户没同意看截图';
        _status('抽截图…');
        final (paths, secs) = await VideoEye.frames(bv, cid, n);
        final buf = StringBuffer(
          '【${v.title}】($bv)\n已抽 ${secs.length} 帧，时间点：${secs.map(mmss).join('、')}。截图紧跟在下一条消息里。\n',
        );
        try {
          final tracks = await api.subtitles(bv, cid);
          if (tracks.isNotEmpty) {
            final lines = await api.subtitleBody(tracks.first.url);
            var t = lines
                .map((e) => '[${mmss(e.from.round())}] ${e.text}')
                .join('\n');
            if (t.length > 6000) t = '${t.substring(0, 6000)}…';
            buf.writeln('字幕：\n$t');
          } else {
            buf.writeln('这个视频没有字幕，只能看截图。');
          }
        } catch (_) {
          buf.writeln('字幕没读到，只能看截图。');
        }
        // v1.4：顺带读第一页热评，挑点赞最多的 5 条一起给模型（只多一次请求）
        _status('读热评…');
        try {
          final (l, _, _, all) = parseCmtPage(
            await api.replyMainRaw(v.aid, ''),
          );
          final top = topLiked(l);
          for (final c in top) {
            _cmts[c.rpid] = (v, c);
          }
          buf.writeln(
            top.isEmpty
                ? '评论区：还没有评论，或者评论区关了。'
                : '评论区共约 $all 条，点赞最多的 ${top.length} 条：\n${topCmtsText(top)}',
          );
        } on ApiError catch (e) {
          buf.writeln(
            '评论区没读到：${e.isRiskControl ? '被 B站 风控拦了' : e.message}（${e.code}）。',
          );
        } catch (e) {
          buf.writeln('评论区没读到：$e');
        }
        _rc?.extra.add(
          AiMsg(
            'user',
            '（App 自动附上「${v.title}」的截图，左上角是时间点）',
            imgs: paths,
            name: 'frames',
          ),
        );
        return buf.toString();
      case 'up_profile':
        final mid = toInt(a['mid']);
        if (mid <= 0) return '缺 mid（先用 find_up 找）';
        final p = await api.upProfile(mid);
        final (vs, _) = await api.spaceVideos(mid, 1, ps: 5);
        for (final v in vs) {
          _vids[v.bvid] = v;
        }
        return [
          '${p['name']}（mid $mid，Lv${p['level']}${'${p['official']}'.isEmpty ? '' : '，认证：${p['official']}'}）',
          '签名：${'${p['sign']}'.isEmpty ? '（没写）' : p['sign']}',
          '粉丝 ${p['fans']} · 关注 ${p['following']} · 投稿 ${p['videos']} · 获赞 ${p['likes']}',
          if (vs.isNotEmpty)
            '最近投稿：\n${vs.map((v) => '${v.bvid} | ${v.title} | 播放 ${v.play}').join('\n')}',
        ].join('\n');

      case 'search_subtitles':
        final words = '${a['keyword'] ?? ''}'.trim().toLowerCase().split(
          RegExp(r'\s+'),
        )..removeWhere((w) => w.isEmpty);
        if (words.isEmpty) return '缺关键词';
        var vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        if (vs.length > 40) vs = vs.sublist(0, 40);
        final hits = <String>[];
        var noSub = 0;
        for (var i = 0; i < vs.length && !_stop; i++) {
          final v = vs[i];
          _status('翻字幕 ${i + 1}/${vs.length}');
          try {
            final cid = v.cids.isNotEmpty
                ? v.cids.first
                : (await api.videoPages(v.aid)).first.$1;
            final t = pickSubTrack(await api.subtitles(v.bvid, cid));
            if (t == null) {
              noSub++;
              continue;
            }
            final lines = await api.subtitleBody(t.url);
            final found = subtitleHits(lines, words);
            if (found.isNotEmpty) {
              hits.add('${v.bvid}《${v.title}》\n${found.take(5).join('\n')}');
            }
          } catch (_) {
            noSub++;
          }
          await Future.delayed(const Duration(milliseconds: 300));
        }
        final tail = noSub > 0 ? '\n（$noSub 个视频没字幕或读不到，跳过了）' : '';
        if (hits.isEmpty)
          return '这 ${vs.length} 个视频的字幕里没找到「${words.join(' ')}」$tail';
        return '在 ${hits.length} 个视频里找到：\n\n${hits.join('\n\n')}$tail';

      case 'edit_my_title':
        final bv = '${a['bvid'] ?? ''}'.trim();
        final t = '${a['title'] ?? ''}'.trim();
        if (bv.isEmpty || t.isEmpty) return '缺 bvid 或标题';
        if (t.length > 80) return '标题超过 80 字了，短一点';
        final me = await _myMid();
        final v = _vids[bv] ??= await api.videoInfo(bvid: bv);
        if (me <= 0 || v.upMid != me) return '这不是当前账号自己的投稿，不能改';
        if (!await _confirm(
          '改投稿标题',
          '原标题：${v.title}\n新标题：$t\n\n用的是创作中心的非公开接口，改完 B站 会重新审核。',
        )) {
          return '用户没改';
        }
        await CreatorEdit.edit(bv, title: t);
        return '已提交，标题改成「$t」，等 B站 审核';

      case 'play_video':
        final bv = '${a['bvid'] ?? ''}'.trim();
        if (bv.isEmpty) return '缺 bvid';
        final v = _vids[bv] ??= await api.videoInfo(bvid: bv);
        final play = onPlay;
        if (play == null) return '这里打不开播放器';
        play(v, toInt(a['start']));
        return '已在 App 里打开《${v.title}》${toInt(a['start']) > 0 ? '，从 ${toInt(a['start'])} 秒开始' : ''}';

      case 'read_comments':
        final bv = '${a['bvid'] ?? ''}'.trim();
        if (bv.isEmpty) return '缺 bvid';
        final v = _vids[bv] ??= await api.videoInfo(bvid: bv);
        final max = (toInt(a['max']) <= 0 ? 100 : toInt(a['max'])).clamp(
          10,
          300,
        );
        _status('读评论区…');
        final (l, total) = await Comments.fetch(
          v.aid,
          maxTop: max,
          hot: '${a['order']}' != 'time',
          cancelled: () => _stop,
          onProgress: (n) => _status('读评论区… $n 条'),
        );
        for (final c in l) {
          _cmts[c.rpid] = (v, c);
          for (final sub in c.subs) {
            _cmts[sub.rpid] = (v, sub);
          }
        }
        if (l.isEmpty) return '《${v.title}》还没有评论（或评论区关了）';
        return '《${v.title}》评论区共约 $total 条，读了 ${l.length} 条主楼：\n${cmtsForAi(l)}';

      case 'reply_comment':
        final hit = _cmts[toInt(a['rpid'])];
        final text = '${a['text'] ?? ''}'.trim();
        if (hit == null) return '没找到这条评论（先调用 read_comments）';
        if (text.isEmpty) return '回复内容是空的';
        final (v, c) = hit;
        if (!await _confirm(
          '发送这条回复？',
          '《${v.title}》\n→ ${c.uname}：${c.text}\n\n回：$text',
        )) {
          return '用户没发';
        }
        await api.replyTo(
          1,
          v.aid,
          c.root == 0 ? c.rpid : c.root,
          c.rpid,
          text,
        );
        return '已回复 ${c.uname}';

      case 'get_subtitles':
        var vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        if (vs.length > 30) vs = vs.sublist(0, 30);
        final per = min(8000, 48000 ~/ vs.length);
        final buf = StringBuffer();
        for (var i = 0; i < vs.length && !_stop; i++) {
          final v = vs[i];
          _status('读字幕 ${i + 1}/${vs.length}');
          buf.writeln('【${v.title}】(${v.bvid}，${_date(v.pubTs)})');
          try {
            final pages = await api.videoPages(v.aid);
            final tracks = await api.subtitles(v.bvid, pages.first.$1);
            if (tracks.isEmpty) {
              buf.writeln('（这个视频没有字幕）');
            } else {
              final lines = await api.subtitleBody(tracks.first.url);
              var s = lines.map((e) => e.text).join('，');
              if (s.length > per) s = '${s.substring(0, per)}…（后面省略）';
              buf.writeln(s);
            }
          } on ApiError catch (e) {
            if (e.isRiskControl) rethrow;
            buf.writeln('（读取失败：${e.message}）');
          }
          buf.writeln();
          if (i < vs.length - 1)
            await Future.delayed(
              Duration(milliseconds: 500 + _rand.nextInt(600)),
            );
        }
        return buf.toString();

      case 'save_note':
        var d = await Batch.destDir(JobKind.subtitle);
        d = d.endsWith('/字幕')
            ? '${d.substring(0, d.length - 2)}AI总结'
            : '$d/AI总结';
        if (!await Batch.ensureWritable(d, ext: 'md')) return '没有存储权限，保存失败';
        final f = File('$d/${Batch.safeName('${a['filename']}')}.md');
        await f.writeAsString('${a['content'] ?? ''}');
        await Native.scan([f.path]);
        return '已保存到 ${await Batch.prettyDir(f.path)}';

      case 'like':
        final vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        final likes = await _confirmPick('点赞', _who(vs), vs);
        if (likes == null || likes.isEmpty) return '用户取消了';
        return '已加入 ${Batch.I.add(likes, JobKind.like)} 个点赞任务（会间隔几秒一个）。';

      case 'coin':
        var vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        if (vs.length > 10) vs = vs.sublist(0, 10);
        final per = Store.I.coinPerVideo;
        final coins = await _confirmPick(
          '投币（每个 $per 个，最多 ${vs.length * per} 个硬币）',
          _who(vs),
          vs,
        );
        if (coins == null || coins.isEmpty) return '用户取消了';
        return '已加入 ${Batch.I.add(coins, JobKind.coin)} 个投币任务（硬币不够会自动停）。';

      case 'comment':
        var vs = await _targets(a);
        final text = '${a['text'] ?? ''}'.trim();
        if (vs.isEmpty || text.isEmpty) return '没有视频或评论内容为空';
        if (vs.length > 20) vs = vs.sublist(0, 20);
        if (!await _confirm(
          '发评论',
          '内容：$text\n\n${_who(vs)}\n\n每条间隔约 ${Store.I.atGapSec} 秒，刷太快可能被风控',
        )) {
          return '用户取消了';
        }
        return '已排队 ${Batch.I.addComments(vs, text, const {})} 条评论，会慢慢发。';

      case 'reply_notices':
        final l = await api.replyNotices();
        for (final n in l) {
          _notices[n.id] = n;
        }
        if (l.isEmpty) return '最近没人回复你';
        return l
            .take(20)
            .map(
              (n) =>
                  'id=${n.id} | ${n.user} 在《${n.title}》说：${n.content}'
                  '${n.myContent.isEmpty ? '' : '（回复的是我：${n.myContent}）'}',
            )
            .join('\n');

      case 'reply':
        final rs = [
          for (final r in (a['replies'] as List?) ?? const [])
            if (_notices[toInt(r['id'])] case final n?)
              (n, '${r['text'] ?? ''}'.trim()),
        ].where((e) => e.$2.isNotEmpty).take(15).toList();
        if (rs.isEmpty) return '没有可回复的（先调用 reply_notices 拿 id）';
        final detail = rs
            .map((e) => '→ ${e.$1.user}：${e.$1.content}\n   回：${e.$2}')
            .join('\n');
        if (!await _confirm('回复 ${rs.length} 条评论', detail)) return '用户取消了';
        var ok = 0;
        final fails = <String>[];
        for (var i = 0; i < rs.length && !_stop; i++) {
          final (n, t) = rs[i];
          _status('回复 ${i + 1}/${rs.length}');
          try {
            await api.replyTo(
              n.type,
              n.oid,
              n.root == 0 ? n.rpid : n.root,
              n.rpid,
              t,
            );
            await Store.I.addLog('AI 回复「${n.user}」：$t');
            ok++;
          } on ApiError catch (e) {
            fails.add('${n.user}：${e.message}');
            if (e.isRiskControl) break;
          }
          if (i < rs.length - 1) {
            final gap = max(15, Store.I.atGapSec);
            await Future.delayed(Duration(seconds: gap + _rand.nextInt(10)));
          }
        }
        return '已回复 $ok 条${fails.isEmpty ? '' : '，失败：${fails.join('；')}'}';

      case 'my_status':
        final n = await api.nav();
        final jobs = Batch.I.jobs;
        int cnt(JobState s) => jobs.where((j) => j.state == s).length;
        return '昵称 ${n.uname}，LV${n.level}，硬币 ${n.money}，${n.vipStatus == 1 ? n.vipLabel : '不是大会员'}。'
            '任务队列：等待 ${cnt(JobState.waiting)}，进行中 ${cnt(JobState.running)}，'
            '完成 ${cnt(JobState.done)}，失败 ${cnt(JobState.failed)}，暂停 ${cnt(JobState.paused)}。';

      case 'patrol':
        // v1.4：先列清单，用户看过同意了才点赞 / 投币
        return await Runner.runOnce(
          onProgress: _status,
          confirm: (plan) => _confirm(
            '巡检：要处理这 ${plan.length} 个视频',
            plan.length > 30
                ? '${plan.take(30).join('\n')}\n…还有 ${plan.length - 30} 个'
                : plan.join('\n'),
          ),
        );

      // ---------------- 私信 ----------------
      case 'dm_sessions':
        final l = await api.dmSessions();
        if (l.isEmpty) return '没有私信';
        return l
            .map(
              (s) =>
                  'mid=${s.$1} | ${s.$2}${s.$3 > 0 ? '（未读 ${s.$3}）' : ''} | ${_date(s.$5)} | ${s.$4}',
            )
            .join('\n');

      case 'dm_read':
        final l = await api.dmMessages(toInt(a['mid']), await _myMid());
        if (l.isEmpty) return '没有消息';
        return l.map((m) => '${m.$1 ? '我' : '对方'}：${m.$2}').join('\n');

      case 'dm_send':
        final my = await _myMid();
        final ms = [
          for (final m in (a['messages'] as List?) ?? const [])
            if (m is Map &&
                toInt(m['mid']) > 0 &&
                '${m['text'] ?? ''}'.trim().isNotEmpty)
              (toInt(m['mid']), '${m['text']}'.trim()),
        ].take(10).toList();
        if (ms.isEmpty) return '没有要发的私信';
        final names = <int, String>{};
        for (final m in ms) {
          try {
            names[m.$1] ??= (await api.upCard(m.$1)).name;
          } catch (_) {}
        }
        final detail = ms
            .map((m) => '→ ${names[m.$1] ?? m.$1}：${m.$2}')
            .join('\n');
        if (!await _confirm(
          '发 ${ms.length} 条私信',
          '$detail\n\n给陌生人连发私信容易被限制，建议少量',
        )) {
          return '用户取消了';
        }
        var ok = 0;
        final fails = <String>[];
        for (var i = 0; i < ms.length && !_stop; i++) {
          _status('发私信 ${i + 1}/${ms.length}');
          try {
            await api.dmSend(my, ms[i].$1, ms[i].$2);
            await Store.I.addLog(
              'AI 私信「${names[ms[i].$1] ?? ms[i].$1}」：${ms[i].$2}',
            );
            ok++;
          } on ApiError catch (e) {
            fails.add('${names[ms[i].$1] ?? ms[i].$1}：${e.message}');
            if (e.isRiskControl) break;
          }
          if (i < ms.length - 1)
            await Future.delayed(Duration(seconds: 8 + _rand.nextInt(8)));
        }
        return '已发 $ok 条私信${fails.isEmpty ? '' : '，失败：${fails.join('；')}'}';

      // ---------------- @ ----------------
      case 'at_lists':
        final ls = Store.I.atLists;
        if (ls.isEmpty) return '还没有 @ 名单（可以在 UP 主页的「@」里建，或直接用 at_users 的 mids）';
        return ls
            .map(
              (l) =>
                  '「${l.name}」${l.ups.length} 人：${l.ups.map((u) => '${u.name}(${u.mid})').join('、')}'
                  ' | 每条 @ ${l.group == 0 ? '全部' : l.group} 人 | 话术：${l.text.isEmpty ? '（默认）' : l.text.replaceAll('\n', ' / ')}',
            )
            .join('\n');

      case 'at_users':
        var vs = await _targets(a);
        if (vs.isEmpty) return '没有视频（给 bvids 或 up_mid）';
        final ln = '${a['list'] ?? ''}'.trim();
        final list = ln.isEmpty
            ? null
            : Store.I.atLists.where((l) => l.name == ln).firstOrNull;
        if (ln.isNotEmpty && list == null)
          return '没有叫「$ln」的 @ 名单，先 at_lists 看看';
        final ups = <UpInfo>[...?list?.ups];
        for (final m in (a['mids'] as List?) ?? const []) {
          final mid = toInt(m);
          if (mid <= 0 || ups.any((u) => u.mid == mid)) continue;
          ups.add(await api.upCard(mid));
        }
        if (ups.isEmpty) return '没有要 @ 的人';
        final t = '${a['text'] ?? ''}'.trim();
        final texts = t.isNotEmpty
            ? [t]
            : (list?.text ?? '')
                  .split('\n')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty)
                  .toList();
        if (texts.isEmpty) texts.add(Store.I.atTemplate);
        final group = a['group'] != null
            ? toInt(a['group'])
            : (list?.group ?? 0);
        final g = group <= 0 ? ups.length : group;
        final per = (ups.length + g - 1) ~/ g;
        if (vs.length * per > 20) vs = vs.sublist(0, max(1, 20 ~/ per));
        if (!await _confirm(
          '@ ${ups.length} 人（共 ${vs.length * per} 条评论）',
          '@：${ups.map((u) => u.name).join('、')}\n内容：${texts.join(' / ')}\n\n${_who(vs)}\n\n每条间隔约 ${Store.I.atGapSec} 秒',
        )) {
          return '用户取消了';
        }
        return '已排队 ${Batch.I.addAt(vs, ups, group, texts)} 条 @ 评论，会按间隔慢慢发，「任务」页看进度。';

      // ---------------- 设置 ----------------
      case 'get_settings':
        final dir = Store.I.dlDir;
        return [
          for (final s in aiSettingsHere)
            '${s.key} = ${s.get()} | ${s.label} | ${s.range}',
          if (Plat.ios)
            '下载目录 = 喵载自己的文件夹（系统「文件」App → 我的 iPhone → 喵载），换不了'
          else
            'dlDir = ${dir.isEmpty ? '（默认：视频 Movies/、MP3 Music/、图片 Pictures/ 下的 ${Batch.album}）' : dir} | 下载目录 | 只能在设置页里选',
          'AI 模型 = ${AiConfig.current.provider.label} · ${AiConfig.current.label} | 只能在设置页里改',
        ].join('\n');

      case 'set_setting':
        final ch = ((a['changes'] as Map?) ?? const {}).cast<String, dynamic>();
        final by = {for (final s in aiSettingsHere) s.key: s};
        final bad = [
          for (final k in ch.keys)
            if (!by.containsKey(k)) k,
        ];
        if (bad.isNotEmpty)
          return '没有这些设置：${bad.join('、')}（先 get_settings 看 key）';
        if (ch.isEmpty) return '没给要改的设置';
        final detail = ch.entries
            .map((e) => '${by[e.key]!.label}：${by[e.key]!.get()} → ${e.value}')
            .join('\n');
        if (!await _confirm('修改 ${ch.length} 项设置', detail)) return '用户取消了';
        final errs = <String>[];
        for (final e in ch.entries) {
          final err = by[e.key]!.apply(e.value);
          if (err != null) errs.add(err);
        }
        onSettingsChanged?.call();
        return errs.isEmpty ? '已修改' : '部分没改成：${errs.join('；')}';

      // ---------------- 我的数据 ----------------
      case 'my_data':
        final my = await _myMid();
        String vids(List<VideoItem> l) {
          for (final v in l) {
            _vids[v.bvid] = v;
          }
          return l.isEmpty
              ? '空的'
              : l
                    .take(40)
                    .map((v) => '${_line(v)} | UP:${v.upName}')
                    .join('\n');
        }

        switch ('${a['kind']}') {
          case 'history':
            return vids((await api.historyPage(0, 0)).$1);
          case 'toview':
            return vids((await api.toView()).$1);
          case 'coin':
            return vids(await api.coinArc(my));
          case 'like':
            return vids(await api.likeArc(my));
          case 'fav':
            final fs = await api.favFolders(my);
            return fs.isEmpty
                ? '没有收藏夹'
                : fs
                      .map((f) => 'fav_id=${f.id} | ${f.title} | ${f.count} 个')
                      .join('\n');
          case 'fav_items':
            return vids((await api.favMedias(toInt(a['fav_id']), 1)).$1);
          case 'ups':
            final ups = Store.I.selectedUps;
            final nc = Store.I.noCoinMids;
            return ups.isEmpty
                ? 'App 里还没选要处理的 UP'
                : ups
                      .map(
                        (u) =>
                            'mid=${u.mid} | ${u.name}${nc.contains(u.mid) ? '（只点赞不投币）' : ''}',
                      )
                      .join('\n');
          case 'downloads':
            final h = Store.I.dlHistory;
            return h.isEmpty
                ? '还没下载过'
                : h
                      .take(40)
                      .map(
                        (r) =>
                            '${r.kindLabel} | ${r.title} | ${r.upName} | ${r.label}',
                      )
                      .join('\n');
          case 'logs':
            final l = Store.I.logs;
            return l.isEmpty ? '没有日志' : l.take(40).join('\n');
          case 'stats':
            final st = Store.I;
            return '累计：巡检 ${st.totalRuns} 次、点赞 ${st.totalLikes}、投币 ${st.totalCoins}、下载 ${st.totalDownloads}；'
                '今天已自动投币 ${st.coinsUsedToday}/${st.coinPerDay}；上次巡检 '
                '${st.lastRunMs == 0 ? '从没跑过' : DateTime.fromMillisecondsSinceEpoch(st.lastRunMs).toString().substring(0, 16)}';
        }
        return 'kind 不对';

      case 'manage_ups':
        final add = [
          for (final m in (a['add'] as List?) ?? const []) toInt(m),
        ].where((e) => e > 0).toSet();
        final rm = [
          for (final m in (a['remove'] as List?) ?? const []) toInt(m),
        ].toSet();
        final cur = Store.I.selectedUps;
        final adds = <UpInfo>[];
        for (final m in add) {
          if (!cur.any((u) => u.mid == m)) adds.add(await api.upCard(m));
        }
        final rms = cur.where((u) => rm.contains(u.mid)).toList();
        if (adds.isEmpty && rms.isEmpty) return '没有变化';
        if (!await _confirm(
          '调整关注的 UP',
          [
            if (adds.isNotEmpty) '加入：${adds.map((u) => u.name).join('、')}',
            if (rms.isNotEmpty) '移出：${rms.map((u) => u.name).join('、')}',
          ].join('\n'),
        )) {
          return '用户取消了';
        }
        await Store.I.setSelectedUps([
          ...cur.where((u) => !rm.contains(u.mid)),
          ...adds,
        ]);
        onSettingsChanged?.call();
        return '已更新，现在共 ${Store.I.selectedUps.length} 位 UP';

      case 'subs':
        final w = SubWatch.I;
        final act = '${a['action']}';
        if (act == 'list') {
          final l = w.subs;
          final st = Store.I;
          return '${st.subsOn ? '自动下载开着' : '自动下载关着'}，每 ${st.subsGapH} 小时查一次，'
              '下成${st.subsKind == 'mp3' ? ' MP3' : '视频'}\n'
              '${l.isEmpty ? '还没订阅任何 UP' : l.map((s) => 'mid=${s.mid} | ${s.name}${s.on ? '' : '（暂停中）'}').join('\n')}';
        }
        final mids = [
          for (final m in (a['mids'] as List?) ?? const []) toInt(m),
        ].where((e) => e > 0).toSet().take(20).toList();
        if (mids.isEmpty) return 'mids 为空：要给 UP 的 mid';
        if (act == 'add') {
          final adds = <UpInfo>[];
          for (final m in mids) {
            if (!w.has(m)) adds.add(await api.upCard(m));
          }
          if (adds.isEmpty) return '这些 UP 都已经订阅了';
          if (!await _confirm(
            '订阅 ${adds.length} 位 UP',
            '${adds.map((u) => u.name).join('、')}\n\n从现在起，他们发的新视频会自动下载（只下载，不点赞不投币），老视频不下',
          )) {
            return '用户取消了';
          }
          for (final u in adds) {
            w.add(u);
          }
          onSettingsChanged?.call();
          return '已订阅 ${adds.map((u) => u.name).join('、')}，现在共 ${w.subs.length} 位';
        }
        if (act == 'remove') {
          final rms = w.subs.where((s) => mids.contains(s.mid)).toList();
          if (rms.isEmpty) return '这些 UP 本来就没订阅';
          if (!await _confirm(
            '取消订阅 ${rms.length} 位 UP',
            rms.map((s) => s.name).join('、'),
          )) {
            return '用户取消了';
          }
          for (final s in rms) {
            w.remove(s.mid);
          }
          onSettingsChanged?.call();
          return '已取消订阅 ${rms.map((s) => s.name).join('、')}，还剩 ${w.subs.length} 位';
        }
        return 'action 不对';

      case 'queue':
        final b = Batch.I;
        switch ('${a['action']}') {
          case 'pause':
            b.pauseDownloads();
            return '已暂停下载';
          case 'resume':
            b.resumePaused();
            if (b.actPaused) b.resume();
            return '已继续';
          case 'retry':
            b.retryFailed();
            return '失败的任务已重新排队';
          case 'clear':
            b.clearFinished();
            return '已清掉完成的任务';
        }
        final js = b.jobs;
        if (js.isEmpty) return '队列是空的';
        return '${b.actPaused ? '（点赞 / 评论类因风控暂停中）\n' : ''}'
            '${js.reversed.take(30).map((j) => '${j.kind.label} | ${j.state.name}${j.msg.isEmpty ? '' : '（${j.msg}）'} | ${j.v.title}').join('\n')}';

      // ---------------- v1.4-C4 ----------------
      case 'music_library':
        final lib = Music.I.library();
        final mixes = Music.I.autoMixes(lib);
        final pls = Music.I.playlists;
        return '曲库 ${lib.length} 首。\n自动合集：${mixes.map((m) => '${m.name}（${m.songs.length}）').join('、')}\n'
            '歌单：${pls.isEmpty ? '还没有' : pls.map((p) => '${p.name}（${p.songs.length}）').join('、')}';

      case 'music_play':
        final lib = Music.I.library();
        final mode = PlayMode.values
            .where((m) => m.name == '${a['mode']}')
            .firstOrNull;
        final name = '${a['name'] ?? ''}'.trim();
        final mood = '${a['mood'] ?? ''}'.trim();
        if (name.isNotEmpty) {
          final pl = Music.I.playlists.where((p) => p.name == name).firstOrNull;
          final mix = Music.I
              .autoMixes(lib)
              .where((m) => m.name == name)
              .firstOrNull;
          final songs =
              pl?.sorted(Music.I.plays) ?? mix?.songs ?? const <Song>[];
          if (songs.isEmpty)
            return '没有叫「$name」的歌单或合集（或者是空的），先用 music_library 看看有哪些';
          await Music.I.play(songs, mode: mode);
          return '开始放「$name」，${songs.length} 首${AudioHub.I.lastSkipped > 0 ? '（跳过了 ${AudioHub.I.lastSkipped} 首放不了的）' : ''}';
        }
        if (mood.isEmpty) return '要说歌单名字（name）或想听什么（mood）';
        final pool = <String, Song>{for (final x in lib) x.id: x};
        for (final p in Music.I.playlists) {
          for (final x in p.songs) {
            pool.putIfAbsent(x.id, () => x);
          }
        }
        _status('挑歌…');
        final (pn, songs, why) = await Music.I.aiPick(
          pool.values.toList(),
          mood,
          cancel: _cancel,
        );
        await Music.I.play(songs, mode: mode);
        return '挑了 ${songs.length} 首，正在放「$pn」：$why\n${songs.take(20).map((x) => x.title).join('、')}\n'
            '想留着的话，用户可以在听歌区说同样的话，挑出来后点「存成歌单」';

      case 'add_to_playlist':
        final plName = '${a['playlist'] ?? ''}'.trim();
        if (plName.isEmpty) return '歌单名字是空的';
        var vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        if (vs.length > 50) vs = vs.sublist(0, 50);
        final songs = <Song>[];
        for (final v in vs) {
          var cid = v.cids.isEmpty ? 0 : v.cids.first;
          if (cid == 0) {
            try {
              final pages = await api.videoPages(v.aid);
              if (pages.isNotEmpty) cid = pages.first.$1;
            } on ApiError catch (e) {
              if (e.isRiskControl) rethrow;
            }
          }
          if (cid > 0) songs.add(Song.ofVideo(v, cid: cid));
        }
        final pl = Music.I.playlists.where((p) => p.name == plName).firstOrNull;
        if (pl == null) {
          await Music.I.createPlaylist(plName, songs: songs);
          return '新建了歌单「$plName」，放进 ${songs.length} 首';
        }
        final n = await Music.I.addTo(pl.id, songs);
        return '加到「$plName」$n 首（重复的跳过了）';

      case 'search_downloads':
        _status('在已下载里找…');
        final (hits, more) = await LocalSearch.search('${a['query'] ?? ''}');
        if (hits.isEmpty)
          return '已下载里没找到${more.isEmpty ? '' : '（还试了：${more.join('、')}）'}';
        return '找到 ${hits.length} 条${more.isEmpty ? '' : '（还试了：${more.join('、')}）'}：\n'
            '${hits.take(20).map((h) => '${h.rec.kindLabel} | ${h.rec.title} | ${h.rec.upName} | ${h.path.split('/').last}').join('\n')}';

      case 'make_notebook':
        var vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        final nb = await Notebooks.create('${a['name'] ?? '笔记本'}'.trim(), vs);
        return '建好了学习笔记本「${nb.name}」，${nb.srcs.length} 个视频。用户在 首页 → 学习 里打开，能跨视频问答、做学习指南和计划';

      case 'research':
        final want = toInt(a['n']);
        final r = await Research.run(
          '${a['topic'] ?? ''}',
          n: want == 0 ? 6 : want.clamp(4, 8),
          onStep: _status,
          cancel: _cancel,
        );
        return '做好了，笔记本「${r.nb.name}」（${r.nb.srcs.length} 个视频）在「学习」里，报告也存在笔记本的「指南 → 调研报告」。\n\n${r.report}';

      case 'up_digest':
        final (md, items) = await UpDigest.run(
          onStep: _status,
          cancel: _cancel,
        );
        return items.isEmpty ? '上次之后关注的人没有发新视频' : md;
    }
    // ---------------- Dsh 插件库 ----------------
    if (k.name == 'dsh_plugins') {
      _status('查 Dsh 插件库…');
      final all = await Dsh.catalog();
      final f = DshFilter.values.firstWhere(
        (e) => e.name == '${a['filter'] ?? 'all'}',
        orElse: () => DshFilter.all,
      );
      return Dsh.describe(Dsh.search(all, '${a['keyword'] ?? ''}', f));
    }
    // ---------------- 插件 ----------------
    if (Mcp.find(k.name) case (final s, final t)?) {
      if (!Mcp.trustedRead(s, t)) {
        final args = const JsonEncoder.withIndent(' ').convert(a);
        if (!await _confirm(
          '让插件「${s.name}」执行 $t',
          '${args.length > 600 ? '${args.substring(0, 600)}…' : args}\n\n插件权限可在 AI 设置 → 插件里改',
        )) {
          return '用户取消了';
        }
      }
      _status('调用插件「${s.name}」…');
      final out = await Mcp.call(s, t, a);
      return out.length > 12000 ? '${out.substring(0, 12000)}…（太长已截断）' : out;
    }
    return '没有这个工具：${k.name}';
  }

  /// 设置被 AI 改了：主页据此刷新定时巡检等
  VoidCallback? onSettingsChanged;
  int userMid = 0;

  Future<int> _myMid() async {
    if (userMid > 0) return userMid;
    return userMid = (await BiliApi.I.nav()).mid;
  }
}
