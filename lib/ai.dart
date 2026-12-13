import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'batch.dart';
import 'dsh.dart';
import 'mcp.dart';
import 'native.dart';
import 'plat.dart';
import 'runner.dart';
import 'store.dart';
import 'subs.dart';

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
  AiConfig({
    this.provider = AiProvider.openai,
    this.base = '',
    this.key = '',
    this.model = '',
    this.deployment = '',
    this.apiVersion = '2024-10-21',
  });

  bool get ready =>
      key.isNotEmpty &&
      base.isNotEmpty &&
      (provider == AiProvider.azure ? deployment.isNotEmpty : model.isNotEmpty);

  /// 输入框上那个模型标签
  String get label => provider == AiProvider.azure ? deployment : model;

  static AiConfig current = AiConfig();

  static Future<AiConfig> load() async {
    final st = Store.I;
    final c = AiConfig(
      provider: AiProvider.values.asNameMap()[st.str('aiProv')] ?? AiProvider.openai,
      base: st.str('aiBase'),
      model: st.str('aiModel'),
      deployment: st.str('aiDeploy'),
      apiVersion: st.str('aiVer', '2024-10-21'),
    );
    var k = st.str('aiKey');
    final enc = st.str('aiKeyEnc');
    if (enc.isNotEmpty) {
      try {
        k = utf8.decode(base64.decode(await Native.decrypt(enc)));
      } catch (_) {}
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
    var done = false;
    if (key.isNotEmpty && await Native.secureOk()) {
      try {
        await st.setStr('aiKeyEnc', await Native.encrypt(base64.encode(utf8.encode(key))));
        await st.drop('aiKey');
        done = true;
      } catch (_) {}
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
  factory AiCall.fromJson(Map<String, dynamic> j) =>
      AiCall('${j['i']}', '${j['n']}', (j['a'] as Map?)?.cast<String, dynamic>() ?? {});
}

/// role：user / assistant / tool / error（error 只给人看，不发给模型）
class AiMsg {
  final String role;
  String text;
  final List<AiCall> calls;
  final String callId;
  final String name;
  AiMsg(this.role, this.text, {this.calls = const [], this.callId = '', this.name = ''});

  Map<String, dynamic> toJson() => {
    'r': role,
    't': text,
    if (calls.isNotEmpty) 'c': calls.map((e) => e.toJson()).toList(),
    if (callId.isNotEmpty) 'id': callId,
    if (name.isNotEmpty) 'n': name,
  };
  factory AiMsg.fromJson(Map<String, dynamic> j) => AiMsg(
    '${j['r']}',
    '${j['t'] ?? ''}',
    calls: [
      for (final c in (j['c'] as List?) ?? const []) AiCall.fromJson(c as Map<String, dynamic>),
    ],
    callId: '${j['id'] ?? ''}',
    name: '${j['n'] ?? ''}',
  );
}

class AiChat {
  final String id;
  String title;
  int ts;
  final List<AiMsg> msgs;

  /// 自动压缩：msgs[0, cut) 已被总结进 summary，不再原样发给模型（界面上照常显示）
  String summary;
  int cut;
  AiChat(this.id, {this.title = '', int? ts, List<AiMsg>? msgs, this.summary = '', this.cut = 0})
    : ts = ts ?? DateTime.now().millisecondsSinceEpoch,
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
      for (final m in (j['m'] as List?) ?? const []) AiMsg.fromJson(m as Map<String, dynamic>),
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
        return Uri.parse(b).path.isEmpty ? '$b/v1/chat/completions' : '$b/chat/completions';
      case AiProvider.azure:
        if (b.contains('/chat/completions')) return b;
        return '$b/openai/deployments/${c.deployment.trim()}/chat/completions'
            '?api-version=${c.apiVersion.trim()}';
      case AiProvider.anthropic:
        if (b.endsWith('/messages')) return b;
        return b.endsWith('/v1') ? '$b/messages' : '$b/v1/messages';
    }
  }

  /// 发一轮对话，返回 (文字, 工具调用)
  Future<(String, List<AiCall>)> chat(
    String system,
    List<AiMsg> msgs,
    List<AiTool> tools, {
    CancelToken? cancel,
  }) async {
    final anth = c.provider == AiProvider.anthropic;
    final headers = <String, String>{
      if (c.provider == AiProvider.openai) 'Authorization': 'Bearer ${c.key}',
      if (c.provider == AiProvider.azure) 'api-key': c.key,
      if (anth) 'x-api-key': c.key,
      if (anth) 'anthropic-version': '2023-06-01',
      if (anth) 'anthropic-dangerous-direct-browser-access': 'true',
    };
    final body = anth ? _anthBody(system, msgs, tools) : _oaiBody(system, msgs, tools);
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
    return anth ? _anthParse(d) : _oaiParse(d);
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
    if (d is String && d.isNotEmpty) return d.length > 200 ? d.substring(0, 200) : d;
    return e.message ?? e.type.name;
  }

  Map<String, dynamic> _oaiBody(String system, List<AiMsg> msgs, List<AiTool> tools) => {
    if (c.provider == AiProvider.openai) 'model': c.model.trim(),
    'messages': [
      {'role': 'system', 'content': system},
      for (final m in msgs)
        switch (m.role) {
          'tool' => {'role': 'tool', 'tool_call_id': m.callId, 'content': m.text},
          'assistant' => {
            'role': 'assistant',
            'content': m.text,
            if (m.calls.isNotEmpty)
              'tool_calls': [
                for (final k in m.calls)
                  {
                    'id': k.id,
                    'type': 'function',
                    'function': {'name': k.name, 'arguments': jsonEncode(k.args)},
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
            'function': {'name': t.name, 'description': t.desc, 'parameters': t.schema},
          },
      ],
    'temperature': 0.3,
  };

  (String, List<AiCall>) _oaiParse(Map d) {
    final m = (d['choices'] as List?)?.firstOrNull?['message'] as Map?;
    if (m == null) throw ApiError(-1, '模型没有返回内容');
    final calls = <AiCall>[];
    for (final t in (m['tool_calls'] as List?) ?? const []) {
      final f = t['function'] as Map? ?? const {};
      calls.add(
        AiCall('${t['id'] ?? 'call_${calls.length}'}', '${f['name']}', _args(f['arguments'])),
      );
    }
    return ('${m['content'] ?? ''}'.trim(), calls);
  }

  Map<String, dynamic> _anthBody(String system, List<AiMsg> msgs, List<AiTool> tools) {
    final out = <Map<String, dynamic>>[];
    void push(String role, List<Map<String, dynamic>> blocks) {
      if (blocks.isEmpty) return;
      if (out.isNotEmpty && out.last['role'] == role) {
        (out.last['content'] as List).addAll(blocks); // 连着两条同角色的合并（Anthropic 要求交替）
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
            if (m.text.isNotEmpty) {'type': 'text', 'text': m.text},
            for (final k in m.calls)
              {'type': 'tool_use', 'id': k.id, 'name': k.name, 'input': k.args},
          ]);
        default:
          push('user', [
            {'type': 'text', 'text': m.text},
          ]);
      }
    }
    return {
      'model': c.model.trim(),
      'max_tokens': 4096,
      'system': system,
      'messages': out,
      if (tools.isNotEmpty)
        'tools': [
          for (final t in tools) {'name': t.name, 'description': t.desc, 'input_schema': t.schema},
        ],
    };
  }

  (String, List<AiCall>) _anthParse(Map d) {
    final text = StringBuffer();
    final calls = <AiCall>[];
    for (final b in (d['content'] as List?) ?? const []) {
      if (b['type'] == 'text') text.write(b['text'] ?? '');
      if (b['type'] == 'tool_use')
        calls.add(AiCall('${b['id']}', '${b['name']}', _args(b['input'])));
    }
    return (text.toString().trim(), calls);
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

// ----------------------------- 工具 -----------------------------

const _vidTargets = {
  'bvids': {
    'type': 'array',
    'items': {'type': 'string'},
    'description': '视频 BV 号列表',
  },
  'up_mid': {'type': 'integer', 'description': '指定 UP 的 mid：表示该 UP 的全部视频（App 会自己翻全）'},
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
  const AiTool('get_subtitles', '读取视频字幕全文（用于总结 / 回答内容问题）。没有字幕的视频会说明', {..._vidTargets}),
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
  const AiTool('coin', '给视频投币（每个视频的数量按 App 设置，单次最多 10 个视频）。App 会弹确认', {..._vidTargets}),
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
  const AiTool('get_settings', '读取 App 全部设置（自动点赞投币、巡检 / 自动轮询、批量间隔、下载画质编码码率字幕、目录、加速…），带可选值范围', {}),
  const AiTool(
    'set_setting',
    '修改 App 设置（key 用 get_settings 里的）。App 会弹确认',
    {
      'changes': {'type': 'object', 'description': '如 {"dlQn":116,"pollMin":30}'},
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
];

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
      if (opts.isNotEmpty ? !opts.contains(n) : (n < lo || n > hi)) return '$key 超出范围（$range）';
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
  AiSetting('autoLike', '巡检时自动点赞', () => Store.I.autoLike, (v) => Store.I.autoLike = v),
  AiSetting('autoCoin', '巡检时自动投币', () => Store.I.autoCoin, (v) => Store.I.autoCoin = v),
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
  AiSetting('atTemplate', '默认 @ 话术', () => Store.I.atTemplate, (v) => Store.I.atTemplate = v),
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
  AiSetting('dlHiRes', '优先无损 / 杜比音轨', () => Store.I.dlHiRes, (v) => Store.I.dlHiRes = v),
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
  AiSetting('dlAllParts', '多 P 视频全部下载', () => Store.I.dlAllParts, (v) => Store.I.dlAllParts = v),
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
  AiSetting('subUseAi', '没人工字幕时用 AI 字幕', () => Store.I.subUseAi, (v) => Store.I.subUseAi = v),
  AiSetting(
    'dlConcurrency',
    '同时下载几个',
    () => Store.I.dlConcurrency,
    (v) => Store.I.dlConcurrency = v,
    lo: 1,
    hi: 6,
  ),
  AiSetting('dlSkipExist', '已存在就跳过', () => Store.I.dlSkipExist, (v) => Store.I.dlSkipExist = v),
  AiSetting('dlSubDirs', '自定义目录时按类型分文件夹', () => Store.I.dlSubDirs, (v) => Store.I.dlSubDirs = v),
  AiSetting(
    'dlNaming',
    '文件命名（0 标题 / 1 UP主-标题 / 2 标题[BV]）',
    () => Store.I.dlNaming,
    (v) => Store.I.dlNaming = v,
    opts: const [0, 1, 2],
  ),
  AiSetting('dlConns', '每个文件几条连接', () => Store.I.dlConns, (v) => Store.I.dlConns = v, lo: 1, hi: 8),
  AiSetting('dlSpeedTest', '先测速再选 CDN', () => Store.I.dlSpeedTest, (v) => Store.I.dlSpeedTest = v),
  AiSetting(
    'dlAutoCodec',
    '按手机解码能力自动换编码',
    () => Store.I.dlAutoCodec,
    (v) => Store.I.dlAutoCodec = v,
  ),
  AiSetting('dlNotify', '后台下载通知', () => Store.I.dlNotify, (v) => Store.I.dlNotify = v),
  AiSetting(
    'dlContainer',
    '视频格式（mp4 兼容 / mkv 能内封字幕弹幕）',
    () => Store.I.dlContainer,
    (v) => Store.I.dlContainer = v,
    opts: const ['mp4', 'mkv'],
  ),
  AiSetting('mkvSubs', 'MKV 里封字幕', () => Store.I.mkvSubs, (v) => Store.I.mkvSubs = v),
  AiSetting('mkvDanmaku', 'MKV 里封弹幕轨', () => Store.I.mkvDanmaku, (v) => Store.I.mkvDanmaku = v),
  AiSetting('dlCoverEmbed', '封面嵌进视频', () => Store.I.dlCoverEmbed, (v) => Store.I.dlCoverEmbed = v),
  AiSetting('dlChapters', '把 UP 分的章节写进视频', () => Store.I.dlChapters, (v) => Store.I.dlChapters = v),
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
  AiSetting('dlNumber', '合集 / 收藏夹里的视频文件名前加序号', () => Store.I.dlNumber, (v) => Store.I.dlNumber = v),
  AiSetting('subsOn', '订阅 UP 自动下新视频（总开关）', () => Store.I.subsOn, (v) => Store.I.subsOn = v),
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
  AiSetting('clipDetect', '识别剪贴板里的 B站 链接', () => Store.I.clipDetect, (v) => Store.I.clipDetect = v),
  AiSetting(
    'aiCompress',
    'AI 对话自动压缩上下文',
    () => Store.I.flag('aiCompress', true),
    (v) => Store.I.setFlag('aiCompress', v),
  ),
];

String toolLabel(AiCall c) {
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
    'at_users' => '@ 人：${a['list'] ?? '${(a['mids'] as List?)?.length ?? 0} 人'}',
    'get_settings' => '读取设置',
    'set_setting' => '改设置：${((a['changes'] as Map?) ?? const {}).keys.join('、')}',
    'my_data' => '读我的数据：${a['kind'] ?? ''}',
    'manage_ups' => '调整关注的 UP',
    'queue' => '任务队列：${a['action'] ?? ''}',
    'dsh_plugins' => '搜 Dsh 插件：${a['keyword'] ?? '全部'}',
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
  AiAsk(this.title, this.detail);
}

class AiAgent extends ChangeNotifier {
  AiAgent._();
  static final AiAgent I = AiAgent._();

  final List<AiChat> chats = [];
  AiChat? cur;
  bool busy = false;
  String status = '';
  AiAsk? ask;
  String userName = '';

  bool _stop = false;
  CancelToken? _cancel;
  final _rand = Random();

  // 本次运行的缓存：BV → 视频，mid → 全部投稿，回复通知
  final Map<String, VideoItem> _vids = {};
  final Map<int, List<VideoItem>> _upAll = {};
  final Map<int, ReplyNotice> _notices = {};

  Future<void> load() async {
    chats.clear();
    try {
      final l = jsonDecode(Store.I.str('aiChats', '[]')) as List;
      chats.addAll(l.map((e) => AiChat.fromJson(e as Map<String, dynamic>)));
    } catch (_) {}
  }

  Future<void> _save() async {
    chats.sort((a, b) => b.ts.compareTo(a.ts));
    while (chats.length > 40) {
      chats.removeLast();
    }
    await Store.I.setStr('aiChats', jsonEncode(chats.map((e) => e.toJson()).toList()));
  }

  void newChat() {
    if (busy) return;
    cur = null;
    notifyListeners();
  }

  void open(AiChat c) {
    if (busy) return;
    cur = c;
    notifyListeners();
  }

  Future<void> remove(AiChat c) async {
    chats.remove(c);
    if (cur == c) cur = null;
    await _save();
    notifyListeners();
  }

  void answer(bool ok) {
    final a = ask;
    if (a != null && !a.done.isCompleted) a.done.complete(ok);
  }

  void stop() {
    _stop = true;
    _cancel?.cancel();
    answer(false);
    Batch.I.stopCollect();
  }

  Future<bool> _confirm(String title, String detail) async {
    final a = ask = AiAsk(title, detail);
    status = '等你确认…';
    notifyListeners();
    final ok = await a.done.future;
    ask = null;
    notifyListeners();
    return ok;
  }

  void _status(String s) {
    status = s;
    notifyListeners();
  }

  String _system() {
    final now = DateTime.now();
    return '''你是「B站小助手」App 里的 AI 助理，运行在用户手机上，用工具帮用户操作 B站${userName.isEmpty ? '' : '（当前登录账号：$userName）'}。
规则：
1. 需要信息就调用工具，不要编造 BV 号、mid、视频内容。用户说 UP 名字时先 find_up；有多个同名候选就选粉丝最像本人的第一个，并在回答里说明。
2. 对某 UP 的全部 / 最新 N 个视频批量操作时，直接用 up_mid（+ limit），不要逐个列 BV 号。
3. 下载、点赞、投币、评论、回复、巡检、动态原图，App 会弹确认卡片给用户，你直接调用工具即可，不要先用文字反问。
4. 总结视频：先 get_subtitles 拿字幕再总结；用户想保存时用 save_note。视频多时先概括每个视频一两句，再写总体结论。
5. 写评论 / 回复 / 私信要自然友善、简短、贴合内容，不发广告、不刷屏、不引战。
6. 一次能把用户的一句话拆成多个步骤连续完成；全部做完后用简体中文简短汇报结果。
7. @ 别人用 at_users（真正的 @，对方会收到提醒），不要在 comment 文字里手打 @昵称。私信用 dm_send。
8. 设置 / 自动轮询（pollMin、autoGapMin）/ 下载规格（dlQn、dlCodec、mp3Kbps、字幕格式…）先 get_settings 再 set_setting。
9. 用户问「你能做什么 / 有哪些功能」时，按类别完整列出你的全部工具能力（含插件），不要只挑几个。
App 功能一览：首页概览（等级、硬币、每日任务、巡检）、UP 主批量处理（点赞 / 投币 / 下载 / @ / 动态原图）、发现（推荐 / 热门 / 搜索）、任务队列、我的主页（历史 / 投币 / 点赞 / 收藏 / 合集）、已下载、B站 分享链接直达、设置。${Mcp.servers.any((s) => s.on && s.tools.isNotEmpty) ? '\n已接入插件：${Mcp.servers.where((s) => s.on && s.tools.isNotEmpty).map((s) => s.name).join('、')}（工具名以 mcp_ 开头）。' : ''}
今天是 ${now.year}-${now.month}-${now.day}。''';
  }

  static int _size(AiMsg m) =>
      m.text.length + m.calls.fold<int>(0, (s, k) => s + jsonEncode(k.args).length + 20);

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
      final calls = m.calls.map((k) => '${k.name}${jsonEncode(k.args)}').join('；');
      buf.writeln('${m.role}：$t${calls.isEmpty ? '' : '（调用：$calls）'}');
    }
    _status('对话太长，自动压缩上下文…');
    final (s, _) = await AiClient(AiConfig.current).chat(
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
    var l = c.msgs.skip(c.cut).where((m) => m.role != 'error' && m.role != 'note').toList();
    if (l.length > 40) l = l.sublist(l.length - 40);
    while (l.isNotEmpty && l.first.role != 'user') {
      l.removeAt(0);
    }
    if (c.summary.isNotEmpty && l.isNotEmpty) {
      l[0] = AiMsg('user', '（前面对话的摘要：${c.summary}）\n\n${l[0].text}');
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
    c.msgs.add(AiMsg('user', t));
    busy = true;
    _stop = false;
    _cancel = CancelToken();
    _status('思考中…');
    try {
      final tools = [
        // v1.4：电脑版不给 AI 批量互动类工具
        for (final t in aiTools)
          if (!Plat.desktop || !Plat.desktopSkipTools.contains(t.name)) t,
        ...Mcp.aiTools(),
      ];
      for (var round = 0; round < 12 && !_stop; round++) {
        try {
          await _compress(c);
        } on DioException catch (e) {
          if (e.type == DioExceptionType.cancel) rethrow;
        } catch (_) {} // 压缩失败不影响正常对话（退回按条数截断）
        _status('思考中…');
        final (reply, calls) = await AiClient(
          AiConfig.current,
        ).chat(_system(), _context(c), tools, cancel: _cancel);
        c.msgs.add(AiMsg('assistant', reply, calls: calls));
        notifyListeners();
        if (calls.isEmpty) break;
        for (final k in calls) {
          var out = '用户中止了';
          if (!_stop) {
            _status('${toolLabel(k)}…');
            try {
              out = await _run(k);
            } on ApiError catch (e) {
              out = e.isRiskControl ? '被 B站 风控拦截（${e.code}），请停止批量操作，过一阵再试' : '出错：$e';
            } on DioException catch (e) {
              out = '网络出错：${e.message ?? e.type.name}';
            } catch (e) {
              out = '出错：$e';
            }
          }
          if (out.length > 40000) out = '${out.substring(0, 40000)}…（太长已截断）';
          c.msgs.add(AiMsg('tool', out, callId: k.id, name: k.name));
          notifyListeners();
        }
      }
    } on DioException catch (e) {
      c.msgs.add(AiMsg('error', e.type == DioExceptionType.cancel ? '已停止' : '网络出错：${e.message}'));
    } on ApiError catch (e) {
      c.msgs.add(AiMsg('error', '模型接口出错（${e.code}）：${e.message}'));
    } catch (e) {
      c.msgs.add(AiMsg('error', '出错：$e'));
    } finally {
      // 模型发了工具调用但没来得及给结果（被停止）：补上，免得下次请求格式不对
      final last = c.msgs.lastWhere((m) => m.role != 'error', orElse: () => AiMsg('user', ''));
      if (last.role == 'assistant' && last.calls.isNotEmpty) {
        for (final k in last.calls) {
          c.msgs.add(AiMsg('tool', '用户中止了', callId: k.id, name: k.name));
        }
      }
      busy = false;
      status = '';
      ask = null;
      _cancel = null;
      await _save();
      notifyListeners();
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
    if (Plat.desktop && Plat.desktopSkipTools.contains(k.name)) {
      return '电脑版不带这个功能（批量点赞 / 投币 / 巡检 / 私信 / @），请用手机版';
    }
    switch (k.name) {
      case 'find_up':
        final name = '${a['name'] ?? ''}'.trim().toLowerCase();
        final mine = Store.I.selectedUps.where((u) => u.name.toLowerCase().contains(name)).toList();
        final found = await api.searchUser('${a['name']}');
        final all = {
          for (final u in [...mine, ...found.take(6)]) u.mid: u,
        }.values;
        if (all.isEmpty) return '没找到叫「${a['name']}」的 UP';
        return all
            .map((u) => 'mid=${u.mid} 名字=${u.name}${mine.contains(u) ? '（在我的关注列表里）' : ''}')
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
        return vs.map((v) => '${_line(v)} | UP:${v.upName}(mid ${v.upMid})').join('\n');

      case 'download':
        final kinds = {
          for (final s in (a['kinds'] as List?) ?? const ['video'])
            if (JobKind.values.asNameMap()['$s'] case final k?) k,
        };
        if (kinds.isEmpty) return 'kinds 不对';
        final vs = await _targets(a);
        if (vs.isEmpty) return '没有要下载的视频';
        final what = kinds.map((e) => e.label.replaceFirst('下载', '')).join(' + ');
        if (!await _confirm('下载 $what', _who(vs))) return '用户取消了';
        final n = Batch.I.addAll(vs, kinds);
        return '已加入 $n 个下载任务（${vs.length} 个视频 × $what），在后台慢慢下，「任务」页能看进度。';

      case 'dyn_images':
        final mid = toInt(a['mid']);
        final pages = a['pages'] == null ? 3 : toInt(a['pages']);
        _status('翻动态找图片…');
        final up = UpInfo(mid: mid, name: '这个 UP', face: '');
        final ps = await Batch.I.collectDyn(up, maxPages: pages);
        if (ps.isEmpty) return '最近${pages == 0 ? '' : ' $pages 页'}动态里没有带图的';
        final n = ps.fold<int>(0, (s, p) => s + p.pics.length);
        if (!await _confirm('下载动态原图', '「${ps.first.upName}」${ps.length} 条带图动态，共 $n 张原图')) {
          return '用户取消了';
        }
        Batch.I.addDyn(ps);
        return '已加入 ${ps.length} 条动态（$n 张原图）的下载任务。';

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
            await Future.delayed(Duration(milliseconds: 500 + _rand.nextInt(600)));
        }
        return buf.toString();

      case 'save_note':
        var d = await Batch.destDir(JobKind.subtitle);
        d = d.endsWith('/字幕') ? '${d.substring(0, d.length - 2)}AI总结' : '$d/AI总结';
        if (!await Batch.ensureWritable(d, ext: 'md')) return '没有存储权限，保存失败';
        final f = File('$d/${Batch.safeName('${a['filename']}')}.md');
        await f.writeAsString('${a['content'] ?? ''}');
        await Native.scan([f.path]);
        return '已保存到 ${await Batch.prettyDir(f.path)}';

      case 'like':
        final vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        if (!await _confirm('点赞', _who(vs))) return '用户取消了';
        return '已加入 ${Batch.I.add(vs, JobKind.like)} 个点赞任务（会间隔几秒一个）。';

      case 'coin':
        var vs = await _targets(a);
        if (vs.isEmpty) return '没有视频';
        if (vs.length > 10) vs = vs.sublist(0, 10);
        final per = Store.I.coinPerVideo;
        if (!await _confirm('投币（最多 ${vs.length * per} 个硬币）', _who(vs))) return '用户取消了';
        return '已加入 ${Batch.I.add(vs, JobKind.coin)} 个投币任务（硬币不够会自动停）。';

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
            if (_notices[toInt(r['id'])] case final n?) (n, '${r['text'] ?? ''}'.trim()),
        ].where((e) => e.$2.isNotEmpty).take(15).toList();
        if (rs.isEmpty) return '没有可回复的（先调用 reply_notices 拿 id）';
        final detail = rs.map((e) => '→ ${e.$1.user}：${e.$1.content}\n   回：${e.$2}').join('\n');
        if (!await _confirm('回复 ${rs.length} 条评论', detail)) return '用户取消了';
        var ok = 0;
        final fails = <String>[];
        for (var i = 0; i < rs.length && !_stop; i++) {
          final (n, t) = rs[i];
          _status('回复 ${i + 1}/${rs.length}');
          try {
            await api.replyTo(n.type, n.oid, n.root == 0 ? n.rpid : n.root, n.rpid, t);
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
        if (!await _confirm('巡检一次', '按设置给关注的 UP 最新视频点赞${Store.I.autoCoin ? ' / 投币' : ''}')) {
          return '用户取消了';
        }
        return await Runner.runOnce(onProgress: _status);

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
            if (m is Map && toInt(m['mid']) > 0 && '${m['text'] ?? ''}'.trim().isNotEmpty)
              (toInt(m['mid']), '${m['text']}'.trim()),
        ].take(10).toList();
        if (ms.isEmpty) return '没有要发的私信';
        final names = <int, String>{};
        for (final m in ms) {
          try {
            names[m.$1] ??= (await api.upCard(m.$1)).name;
          } catch (_) {}
        }
        final detail = ms.map((m) => '→ ${names[m.$1] ?? m.$1}：${m.$2}').join('\n');
        if (!await _confirm('发 ${ms.length} 条私信', '$detail\n\n给陌生人连发私信容易被限制，建议少量')) {
          return '用户取消了';
        }
        var ok = 0;
        final fails = <String>[];
        for (var i = 0; i < ms.length && !_stop; i++) {
          _status('发私信 ${i + 1}/${ms.length}');
          try {
            await api.dmSend(my, ms[i].$1, ms[i].$2);
            await Store.I.addLog('AI 私信「${names[ms[i].$1] ?? ms[i].$1}」：${ms[i].$2}');
            ok++;
          } on ApiError catch (e) {
            fails.add('${names[ms[i].$1] ?? ms[i].$1}：${e.message}');
            if (e.isRiskControl) break;
          }
          if (i < ms.length - 1) await Future.delayed(Duration(seconds: 8 + _rand.nextInt(8)));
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
        final list = ln.isEmpty ? null : Store.I.atLists.where((l) => l.name == ln).firstOrNull;
        if (ln.isNotEmpty && list == null) return '没有叫「$ln」的 @ 名单，先 at_lists 看看';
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
        final group = a['group'] != null ? toInt(a['group']) : (list?.group ?? 0);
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
          for (final s in aiSettings) '${s.key} = ${s.get()} | ${s.label} | ${s.range}',
          'dlDir = ${dir.isEmpty ? '（默认：视频 Movies/、MP3 Music/、图片 Pictures/ 下的 ${Batch.album}）' : dir} | 下载目录 | 只能在设置页里选',
          'AI 模型 = ${AiConfig.current.provider.label} · ${AiConfig.current.label} | 只能在设置页里改',
        ].join('\n');

      case 'set_setting':
        final ch = ((a['changes'] as Map?) ?? const {}).cast<String, dynamic>();
        final by = {for (final s in aiSettings) s.key: s};
        final bad = [
          for (final k in ch.keys)
            if (!by.containsKey(k)) k,
        ];
        if (bad.isNotEmpty) return '没有这些设置：${bad.join('、')}（先 get_settings 看 key）';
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
              : l.take(40).map((v) => '${_line(v)} | UP:${v.upName}').join('\n');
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
                : fs.map((f) => 'fav_id=${f.id} | ${f.title} | ${f.count} 个').join('\n');
          case 'fav_items':
            return vids((await api.favMedias(toInt(a['fav_id']), 1)).$1);
          case 'ups':
            final ups = Store.I.selectedUps;
            final nc = Store.I.noCoinMids;
            return ups.isEmpty
                ? 'App 里还没选要处理的 UP'
                : ups
                      .map((u) => 'mid=${u.mid} | ${u.name}${nc.contains(u.mid) ? '（只点赞不投币）' : ''}')
                      .join('\n');
          case 'downloads':
            final h = Store.I.dlHistory;
            return h.isEmpty
                ? '还没下载过'
                : h
                      .take(40)
                      .map((r) => '${r.kindLabel} | ${r.title} | ${r.upName} | ${r.label}')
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
        final rm = [for (final m in (a['remove'] as List?) ?? const []) toInt(m)].toSet();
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
        await Store.I.setSelectedUps([...cur.where((u) => !rm.contains(u.mid)), ...adds]);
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
          if (!await _confirm('取消订阅 ${rms.length} 位 UP', rms.map((s) => s.name).join('、'))) {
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
      if (s.perm != 'read' || !s.ro.contains(t)) {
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
