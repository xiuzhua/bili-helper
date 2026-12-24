import 'dart:convert';

import 'package:dio/dio.dart';

import 'ai.dart';
import 'api.dart';
import 'backup.dart' show mcpUrlNoSecret, mcpUrlSecret;
import 'dsh.dart';
import 'keep.dart';
import 'native.dart';
import 'oops.dart';
import 'store.dart';
import 'version.dart';

// =====================================================================
// AI 插件：MCP（Model Context Protocol）远程服务器，Streamable HTTP 传输。
// 手机上不跑 node / python，所以只支持「填个网址就能连」的远程插件。
// 工具列表连上时拉一次存起来，聊天时直接带给模型，不用每次请求都问一遍。
// =====================================================================

class McpServer {
  final String id;
  String name;
  String url;
  Map<String, String> headers;
  bool on;
  List<AiTool> tools;
  String src; // 'dsh' = 电脑上 DeepSeek Harness 经 MCP 桥暴露的工具
  List<String> blocked; // 按约定没交给 AI 的工具名

  /// v1.2.0 插件权限：ask 每次问（默认）/ read 只读（只给标了只读的工具，不用问）/ off 禁用
  String perm;

  /// 服务器标了 readOnlyHint 的工具名（只是插件自己说的，不能全信）
  List<String> ro;

  /// v1.4：用户亲手确认过的只读工具。「只读」模式只放 ro 和 ok 都有的，调用才不问
  List<String> ok;
  McpServer({
    required this.id,
    required this.name,
    required this.url,
    this.headers = const {},
    this.on = true,
    this.tools = const [],
    this.src = '',
    this.blocked = const [],
    this.perm = 'ask',
    this.ro = const [],
    this.ok = const [],
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'h': headers,
    'on': on,
    if (src.isNotEmpty) 's': src,
    if (blocked.isNotEmpty) 'x': blocked,
    if (perm != 'ask') 'pm': perm,
    if (ro.isNotEmpty) 'ro': ro,
    if (ok.isNotEmpty) 'ok': ok,
    't': [
      for (final t in tools)
        {'n': t.name, 'd': t.desc, 'p': t.props, 'r': t.required},
    ],
  };

  factory McpServer.fromJson(Map<String, dynamic> j) => McpServer(
    id: '${j['id']}',
    name: '${j['name'] ?? ''}',
    url: '${j['url'] ?? ''}',
    headers: ((j['h'] as Map?) ?? const {}).map((k, v) => MapEntry('$k', '$v')),
    on: j['on'] != false,
    src: '${j['s'] ?? ''}',
    blocked: [for (final x in (j['x'] as List?) ?? const []) '$x'],
    perm: McpPerm.of('${j['pm'] ?? 'ask'}'),
    ro: [for (final x in (j['ro'] as List?) ?? const []) '$x'],
    ok: [for (final x in (j['ok'] as List?) ?? const []) '$x'],
    tools: [
      for (final t in (j['t'] as List?) ?? const [])
        AiTool(
          '${t['n']}',
          '${t['d'] ?? ''}',
          ((t['p'] as Map?) ?? const {}).cast<String, dynamic>(),
          [for (final r in (t['r'] as List?) ?? const []) '$r'],
        ),
    ],
  );
}

/// 插件权限（v1.2.0）
class McpPerm {
  static const labels = {'ask': '每次问', 'read': '只读', 'off': '禁用'};
  static const help = {
    'ask': 'AI 每次调用这个插件的工具都先弹确认',
    'read': '只给你亲手勾过的只读工具，调用不用问；其它工具 AI 看不到',
    'off': 'AI 用不了这个插件的任何工具',
  };
  static String of(String v) => labels.containsKey(v) ? v : 'ask';
}

/// 插件市场条目：{key} 会替换成用户填的 Key
class McpPreset {
  final String name;
  final String desc;
  final String url;
  final String header; // 形如 'Authorization: Bearer {key}'；空 = 不用
  final String keyHint; // 空 = 不用填 Key
  final String help;
  const McpPreset(
    this.name,
    this.desc,
    this.url, {
    this.header = '',
    this.keyHint = '',
    this.help = '',
  });
}

/// 国内能直连的远程 MCP（不用梯子）；更多去魔搭 MCP 广场复制地址
const mcpMarket = <McpPreset>[
  McpPreset(
    '百度地图',
    '地点搜索、路线规划、天气、IP 定位',
    'https://mcp.map.baidu.com/mcp?ak={key}',
    keyHint: '百度地图开放平台 AK',
    help: 'lbsyun.baidu.com 控制台 → 创建应用（服务端）拿 AK',
  ),
  McpPreset(
    '高德地图',
    '地点搜索、路线规划、天气、周边',
    'https://mcp.amap.com/mcp?key={key}',
    keyHint: '高德开放平台 Key',
    help: 'lbs.amap.com 控制台 → 创建 Key（Web 服务）',
  ),
  McpPreset(
    '智谱 联网搜索',
    '让 AI 能上网查资料（适合总结前查背景）',
    'https://open.bigmodel.cn/api/mcp/web_search_prime/mcp',
    header: 'Authorization: Bearer {key}',
    keyHint: '智谱 API Key',
    help: 'bigmodel.cn → API Keys',
  ),
  McpPreset(
    '阿里云百炼 联网搜索',
    '通义的联网搜索插件',
    'https://dashscope.aliyuncs.com/api/v1/mcps/WebSearch/mcp',
    header: 'Authorization: Bearer {key}',
    keyHint: '百炼 API Key（sk-…）',
    help: 'bailian.console.aliyun.com → API-KEY；先在「MCP 广场」开通 WebSearch',
  ),
  McpPreset(
    '魔搭 MCP 广场',
    '上千个插件（网页抓取、12306、天气…），选一个点「连接」复制 Streamable HTTP 地址',
    '{key}',
    keyHint: '粘贴魔搭给的地址 https://mcp.api-inference.modelscope.net/…/mcp',
    help: 'modelscope.cn/mcp → 选插件 → 右侧「服务配置」→ 连接 → 复制 URL',
  ),
  McpPreset(
    'DeepWiki',
    '问任意 GitHub 开源仓库怎么用（海外服务，可能慢）',
    'https://mcp.deepwiki.com/mcp',
  ),
];

class Mcp {
  Mcp._();
  static final List<McpServer> servers = [];
  static final Map<String, String> _sess = {};
  static int _seq = 0;

  static final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 90),
      responseType: ResponseType.plain,
      validateStatus: (c) => c != null && c < 600,
    ),
  );

  static void load() {
    servers
      ..clear()
      ..addAll(
        Keep.list(
          'mcpServers',
          (j) => McpServer.fromJson(j as Map<String, dynamic>),
        ),
      );
  }

  /// v1.4：插件的 Key（地址里的 ?key= 和请求头里的 Token）单独加密存在 mcpSecrets，
  /// mcpServers 里只留去掉 Key 的配置（备份 / 局域网同步也只拿得到这份）
  static Future<void> save() async {
    final secrets = <String, dynamic>{
      for (final s in servers)
        if (s.headers.isNotEmpty || mcpUrlSecret(s.url))
          s.id: {'u': s.url, 'h': s.headers},
    };
    await Store.I.setStr(
      'mcpServers',
      jsonEncode([
        for (final s in servers)
          {
            ...s.toJson(),
            'url': mcpUrlNoSecret(s.url),
            'h': <String, String>{},
          },
      ]),
    );
    if (secrets.isEmpty) {
      await Store.I.drop('mcpSecrets');
      return;
    }
    final b64 = base64Encode(utf8.encode(jsonEncode(secrets)));
    var blob = 'p:$b64';
    if (await Native.secureOk()) {
      try {
        blob = 'e:${await Native.encrypt(b64)}';
      } catch (e) {
        Oops.note('AI', '插件的 Key 加密不了，先按普通方式存', e);
      }
    }
    await Store.I.setStr('mcpSecrets', blob);
  }

  /// 启动时在 [load] 之后调用：把加密存的 Key 合回去；老版本明文存的顺手迁移
  static Future<void> loadSecrets() async {
    final blob = Store.I.str('mcpSecrets');
    if (blob.length > 2) {
      try {
        final b64 = blob.startsWith('e:')
            ? await Native.decrypt(blob.substring(2))
            : blob.substring(2);
        final m = jsonDecode(utf8.decode(base64Decode(b64))) as Map;
        for (final s in servers) {
          final x = m[s.id];
          if (x is! Map) continue;
          s.url = '${x['u'] ?? s.url}';
          s.headers = ((x['h'] as Map?) ?? const {}).map(
            (k, v) => MapEntry('$k', '$v'),
          );
        }
      } catch (e) {
        // 解不开（换机 / 恢复系统）：插件 Key 要重新填。
        // 也可能只是系统密钥库一时抽风，下面 save() 会把它盖掉，所以先留原件
        Keep.put('mcpSecrets', blob);
        Oops.note('AI', '插件的 Key 解不开了，要重新填', e);
      }
    }
    if (!Store.I.flag('mcpSecretsV1')) {
      await save(); // 老版本：mcpServers 里还有明文 Key，迁移一次
      await Store.I.setFlag('mcpSecretsV1', true);
    }
  }

  static String newId() =>
      DateTime.now().millisecondsSinceEpoch.toRadixString(36).substring(3);

  /// 'Authorization: Bearer x' 一行一个 → Map
  static Map<String, String> parseHeaders(String s) => {
    for (final l in s.split('\n'))
      if (l.indexOf(':') case final i when i > 0)
        l.substring(0, i).trim(): l.substring(i + 1).trim(),
  };

  static Future<dynamic> _rpc(
    McpServer s,
    String method,
    Map<String, dynamic> params, {
    bool notify = false,
  }) async {
    final sid = _sess[s.id] ?? '';
    final r = await _dio.post<String>(
      s.url,
      data: jsonEncode({
        'jsonrpc': '2.0',
        if (!notify) 'id': ++_seq,
        'method': method,
        'params': params,
      }),
      options: Options(
        contentType: 'application/json',
        headers: {
          ...s.headers,
          'Accept': 'application/json, text/event-stream',
          'MCP-Protocol-Version': '2025-03-26',
          if (sid.isNotEmpty) 'Mcp-Session-Id': sid,
        },
      ),
    );
    final nsid = r.headers.value('mcp-session-id');
    if (nsid != null && nsid.isNotEmpty) _sess[s.id] = nsid;
    if (notify) return null;
    final body = r.data ?? '';
    final code = r.statusCode ?? 0;
    if (code >= 400) {
      if (code == 404 && sid.isNotEmpty) _sess.remove(s.id); // 会话过期
      throw ApiError(code, body.length > 160 ? body.substring(0, 160) : body);
    }
    Map? msg;
    if ((r.headers.value('content-type') ?? '').contains('event-stream')) {
      for (final line in const LineSplitter().convert(body)) {
        if (!line.startsWith('data:')) continue;
        try {
          final j = jsonDecode(line.substring(5).trim());
          if (j is Map && (j.containsKey('result') || j.containsKey('error')))
            msg = j;
        } catch (_) {}
      }
    } else {
      final j = jsonDecode(body);
      if (j is Map) msg = j;
    }
    if (msg == null) throw ApiError(-1, '插件返回看不懂');
    final err = msg['error'];
    if (err != null)
      throw ApiError(-1, err is Map ? '${err['message'] ?? err}' : '$err');
    final res = msg['result'];
    // 有的服务（如高德）Key 不对时直接回 {status:0, info:...}
    if (res == null && msg['info'] != null)
      throw ApiError(-1, '${msg['info']}');
    return res;
  }

  static final Map<String, String> _srvName = {};

  static Future<void> _init(McpServer s) async {
    if (_sess.containsKey(s.id)) return;
    final res = await _rpc(s, 'initialize', {
      'protocolVersion': '2025-03-26',
      'capabilities': {},
      'clientInfo': {'name': 'bili-helper', 'version': appVersion},
    });
    final info = res is Map ? res['serverInfo'] : null;
    _srvName[s.id] = info is Map ? '${info['name'] ?? ''}' : '';
    _sess[s.id] ??= '';
    try {
      await _rpc(s, 'notifications/initialized', {}, notify: true);
    } catch (_) {}
  }

  /// 连接并拉工具列表（添加 / 刷新时调用）
  static Future<int> refresh(McpServer s) async {
    _sess.remove(s.id);
    await _init(s);
    final res = await _rpc(s, 'tools/list', {});
    final out = <AiTool>[];
    final ro = <String>[];
    for (final t in ((res is Map ? res['tools'] : null) as List?) ?? const []) {
      if (t is! Map) continue;
      if ((t['annotations'] as Map?)?['readOnlyHint'] == true)
        ro.add('${t['name']}');
      final sch = (t['inputSchema'] as Map?) ?? const {};
      var d = '${t['description'] ?? ''}'.trim();
      if (d.length > 300) d = '${d.substring(0, 300)}…'; // 省 token
      out.add(
        AiTool(
          '${t['name']}',
          d,
          ((sch['properties'] as Map?) ?? const {}).cast<String, dynamic>(),
          [for (final r in (sch['required'] as List?) ?? const []) '$r'],
        ),
      );
    }
    // DSH 的工具里按约定不接点赞 / 投币 / 评论 / @ / 私信类
    if (s.src == 'dsh' ||
        Dsh.looksDsh(_srvName[s.id] ?? '', out.map((t) => t.name))) {
      s.src = 'dsh';
      s.blocked = [
        for (final t in out)
          if (Dsh.blockedTool(t.name, t.desc)) t.name,
      ];
      out.removeWhere((t) => s.blocked.contains(t.name));
    } else {
      s.blocked = const [];
    }
    s.tools = out;
    s.ro = ro;
    // 工具列表变了：确认过的只保留还在且仍标只读的，新工具要重新确认
    s.ok = [
      for (final t in s.ok)
        if (ro.contains(t) && out.any((x) => x.name == t)) t,
    ];
    await save();
    return out.length;
  }

  /// 给模型的工具名：mcp_<服务id>_<工具名>（只能字母数字下划线，≤64）
  static String _expose(McpServer s, String n) {
    final x = 'mcp_${s.id}_${n.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}';
    return x.length > 64 ? x.substring(0, 64) : x;
  }

  /// 旧版存下来的 DSH 工具没过滤过，这里再拦一道
  static bool _ok(McpServer s, AiTool t) =>
      !((s.src == 'dsh' || t.name.startsWith('dsh_')) &&
          Dsh.blockedTool(t.name, t.desc));

  /// 权限：禁用的一个都不给；只读的只给标了只读的
  static bool allowed(McpServer s, String tool) => switch (s.perm) {
    'off' => false,
    'read' => trustedRead(s, tool),
    _ => true,
  };

  /// 只读模式下能免确认的：插件标了只读，并且用户亲手勾过
  static bool trustedRead(McpServer s, String tool) =>
      s.perm == 'read' && s.ro.contains(tool) && s.ok.contains(tool);

  /// 名字看着像会改东西的，给用户勾选时默认不勾
  static bool looksWrite(String name) => RegExp(
    r'(write|creat|updat|delet|remov|edit|post|send|reply|comment|like|coin|follow|upload|publish|set|add|pay|buy|move|rename)',
    caseSensitive: false,
  ).hasMatch(name);

  static List<AiTool> aiTools() => [
    for (final s in servers.where((e) => e.on))
      for (final t in s.tools.where((t) => _ok(s, t) && allowed(s, t.name)))
        AiTool(
          _expose(s, t.name),
          '[插件·${s.name}] ${t.desc}',
          t.props,
          t.required,
        ),
  ];

  static (McpServer, String)? find(String exposed) {
    for (final s in servers.where((e) => e.on)) {
      for (final t in s.tools.where((t) => _ok(s, t) && allowed(s, t.name))) {
        if (_expose(s, t.name) == exposed) return (s, t.name);
      }
    }
    return null;
  }

  static Future<String> call(
    McpServer s,
    String tool,
    Map<String, dynamic> args,
  ) async {
    Future<dynamic> go() async {
      await _init(s);
      return _rpc(s, 'tools/call', {'name': tool, 'arguments': args});
    }

    dynamic res;
    try {
      res = await go();
    } on ApiError catch (e) {
      if (e.code != 404) rethrow;
      res = await go(); // 会话过期重连一次
    }
    if (res is! Map) return '$res';
    final buf = StringBuffer();
    for (final c in (res['content'] as List?) ?? const []) {
      if (c is! Map) continue;
      buf.writeln(switch (c['type']) {
        'text' => '${c['text'] ?? ''}',
        'image' => '[图片]',
        'resource' => '${(c['resource'] as Map?)?['text'] ?? '[资源]'}',
        _ => '[${c['type']}]',
      });
    }
    if (buf.isEmpty && res['structuredContent'] != null)
      buf.write(jsonEncode(res['structuredContent']));
    final out = buf.toString().trim();
    return res['isError'] == true
        ? '插件报错：$out'
        : (out.isEmpty ? '（插件没返回内容）' : out);
  }
}
