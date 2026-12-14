import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

// =====================================================================
// Dsh 插件库：DeepSeek Harness（DSH）的社区插件目录（dsh-plugin.org）。
// DSH 插件是电脑上 Node.js 跑的 npm 包，手机装不了；App 能做的是：
//  1. 浏览 / 搜索目录，复制电脑上的安装命令；
//  2. 电脑上的 DSH 装了 MCP 桥（如 dsh-mcp-bridge）后，按 MCP 插件连过去，
//     AI 助手就能用电脑 DSH 暴露出来的工具。
// 目录数据格式见 dsh-plugin-hub 的 normalize.ts（短 key：s/o/n/vr/c/t/f/d/r/v/u/a/sg/fk/wi/mi/ic/igc）。
// =====================================================================

class DshPlugin {
  final String slug;
  final String owner;
  final String name;
  final String version;
  final String category;
  final List<String> topics;
  final List<String> features;
  final String desc;
  final String repo; // owner/repo
  final String npm;
  final String cmd; // 目录下发的安装命令（优先用）
  final String ghCmd;
  final String compat;
  final String updated;
  final int stars;
  final int forks;
  const DshPlugin({
    required this.slug,
    this.owner = '',
    this.name = '',
    this.version = '',
    this.category = '',
    this.topics = const [],
    this.features = const [],
    this.desc = '',
    this.repo = '',
    this.npm = '',
    this.cmd = '',
    this.ghCmd = '',
    this.compat = '',
    this.updated = '',
    this.stars = 0,
    this.forks = 0,
  });

  static String _s(Object? v) => v is String ? v : '';
  static int _i(Object? v) => v is num ? v.toInt() : 0;
  static List<String> _l(Object? v) =>
      v is List ? [for (final e in v) '$e'] : const [];

  /// 兼容在线 API 的短 key 和完整字段两种形态；认不出来返回 null
  static DshPlugin? fromJson(Object? raw) {
    if (raw is! Map) return null;
    if (raw['s'] is String) {
      final r = raw['r'];
      return DshPlugin(
        slug: raw['s'] as String,
        owner: _s(raw['o']),
        name: _s(raw['n']),
        version: _s(raw['vr']),
        category: _s(raw['c']),
        topics: _l(raw['t']),
        features: _l(raw['f']),
        desc: _s(raw['d']),
        repo: r is String ? r : (r is Map ? _s(r['repo']) : ''),
        npm: r is Map ? _s(r['npmPackage']) : '',
        cmd: _s(raw['ic']),
        ghCmd: _s(raw['igc']),
        compat: _s(raw['v']),
        updated: _s(raw['u']),
        stars: _i(raw['sg']),
        forks: _i(raw['fk']),
      );
    }
    if (raw['slug'] is String) {
      final src = raw['source'];
      final ins = raw['install'];
      final st = raw['stats'];
      final dt = raw['dates'];
      final cp = raw['compatibility'];
      return DshPlugin(
        slug: raw['slug'] as String,
        owner: _s(raw['ownerSlug']),
        name: _s(raw['displayName']),
        version: _s(raw['version']),
        category: _s(raw['category']),
        topics: _l(raw['topics']),
        features: _l(raw['features']),
        desc: _s(raw['description']),
        repo: src is Map ? _s(src['repo']) : '',
        npm: src is Map ? _s(src['npmPackage']) : '',
        cmd: ins is Map ? _s(ins['command']) : '',
        ghCmd: ins is Map ? _s(ins['githubCommand']) : '',
        compat: cp is Map ? _s(cp['status']) : '',
        updated: dt is Map ? _s(dt['repoUpdatedAt']) : '',
        stars: st is Map ? _i(st['stargazers_count']) : 0,
        forks: st is Map ? _i(st['forks_count']) : 0,
      );
    }
    return null;
  }

  String get title => name.isNotEmpty ? name : slug;

  /// 电脑上执行的安装命令：目录给的优先，其次 npm 包，再次 GitHub
  String get installCommand {
    if (cmd.isNotEmpty) return cmd;
    if (npm.isNotEmpty) return 'dsh plugin --profile web add $npm';
    if (ghCmd.isNotEmpty) return ghCmd;
    if (repo.isNotEmpty) return 'dsh plugin --profile web add github:$repo';
    return '';
  }

  String get repoUrl => repo.isEmpty ? '' : 'https://github.com/$repo';

  String get _hay => [
    slug,
    name,
    desc,
    category,
    ...topics,
    ...features,
  ].join(' ').toLowerCase();

  bool get isBili => RegExp(r'bili|b站|哔哩').hasMatch(_hay);

  /// 能把电脑 DSH 的工具暴露成 MCP 服务的插件（手机可以连）；按名字 / 描述猜的
  bool get isMcpBridge {
    final h = _hay;
    if (!h.contains('mcp')) return false;
    return RegExp(
      r'bridge|expose|桥|暴露|as (a |an )?(standard )?mcp server',
    ).hasMatch(h);
  }

  bool matches(String q) {
    final s = q.trim().toLowerCase();
    if (s.isEmpty) return true;
    final h = _hay;
    return s.split(RegExp(r'\s+')).every(h.contains);
  }
}

enum DshFilter { all, bili, bridge }

class Dsh {
  Dsh._();

  static List<DshPlugin> items = [];
  static DateTime? fetchedAt;
  static const ttl = Duration(hours: 1);

  /// 推荐的 MCP 桥：把 DSH 工具暴露成 Streamable HTTP MCP（默认 /mcp，只开只读工具）
  static const bridgeCmd =
      'dsh plugin --profile web add github:liiiubai/dsh-mcp-bridge';
  static const defaultPort = 3080;

  static String catalogUrl(String lang) =>
      'https://api.dsh-plugin.org/plugins.${lang == 'en' ? 'en' : 'zh'}.json';

  static final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 60),
      responseType: ResponseType.plain,
    ),
  );

  static List<DshPlugin> parse(String body) {
    final j = jsonDecode(body);
    final list = j is List
        ? j
        : (j is Map ? (j['plugins'] ?? j['items']) : null);
    if (list is! List) throw const FormatException('目录格式看不懂');
    return [for (final e in list) ?DshPlugin.fromJson(e)];
  }

  static Future<File?> _cacheFile() async {
    try {
      return File(
        '${(await getApplicationSupportDirectory()).path}/dsh_catalog.json',
      );
    } catch (_) {
      return null; // 测试环境没有 path_provider
    }
  }

  /// 拉目录：1 小时内用内存里的；网络失败时退回上次存的文件（可能旧，但好过空白）
  static Future<List<DshPlugin>> catalog({bool refresh = false}) async {
    final t = fetchedAt;
    if (!refresh &&
        items.isNotEmpty &&
        t != null &&
        DateTime.now().difference(t) < ttl) {
      return items;
    }
    final f = await _cacheFile();
    try {
      final r = await _dio.get<String>(catalogUrl('zh'));
      final body = r.data ?? '';
      final out = await compute(parse, body);
      items = out;
      fetchedAt = DateTime.now();
      try {
        await f?.writeAsString(body);
      } catch (_) {}
      return out;
    } catch (e) {
      if (items.isNotEmpty) return items;
      if (f != null && await f.exists()) {
        items = await compute(parse, await f.readAsString());
        return items;
      }
      rethrow;
    }
  }

  /// 搜索 + 筛选，按 Star 数排序
  static List<DshPlugin> search(
    List<DshPlugin> all,
    String q, [
    DshFilter f = DshFilter.all,
  ]) {
    final out = [
      for (final p in all)
        if (p.matches(q) &&
            switch (f) {
              DshFilter.all => true,
              DshFilter.bili => p.isBili,
              DshFilter.bridge => p.isMcpBridge,
            })
          p,
    ];
    out.sort((a, b) => b.stars.compareTo(a.stars));
    return out;
  }

  /// 「192.168.1.5」「192.168.1.5:3080」「http://…/mcp」都认，补全成完整 MCP 地址
  static String bridgeUrl(
    String host, {
    int port = defaultPort,
    String path = '/mcp',
  }) {
    var h = host.trim();
    if (h.isEmpty) return '';
    if (!h.startsWith('http://') && !h.startsWith('https://')) h = 'http://$h';
    final u = Uri.tryParse(h);
    if (u == null || u.host.isEmpty) return '';
    final p = path.trim().isEmpty
        ? '/mcp'
        : (path.startsWith('/') ? path.trim() : '/${path.trim()}');
    return u
        .replace(
          port: u.hasPort ? u.port : port,
          path: u.path.isEmpty || u.path == '/' ? p : u.path,
        )
        .toString();
  }

  // ----------------- 不接的工具 -----------------
  // 和用户约定：不做自动点赞、投币、批量 @、替人发私信 / 评论。
  // DSH 那边的插件（例如 B站 工作台）可能带这类工具，连过来时直接不给 AI。

  static const _badWords = {
    'like',
    'likes',
    'thumb',
    'thumbsup',
    'coin',
    'coins',
    'triple',
    'sanlian', //
    'comment', 'comments', 'reply', 'replies', 'mention', 'mentions', 'at',
    'dm',
    'dms',
    'whisper',
    'message',
    'messages',
    'msg',
    'pm',
    'danmaku',
    'danmu',
  };
  static final _badDesc = RegExp(
    r'点赞|投币|三连|私信|发评论|发送评论|回复评论|自动评论|自动回复|发弹幕|@\s*(好友|别人|用户|多人)',
  );

  static bool blockedTool(String name, String desc) {
    final words = name
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]}_${m[2]}')
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'));
    if (words.any(_badWords.contains)) return true;
    return _badDesc.hasMatch(desc) || _badDesc.hasMatch(name);
  }

  /// 看起来是 DSH 的 MCP 服务（桥接插件的服务名 / 工具名带 dsh）
  static bool looksDsh(String serverName, Iterable<String> toolNames) =>
      serverName.toLowerCase().contains('dsh') ||
      toolNames.any((n) => n.startsWith('dsh_'));

  /// AI 工具 dsh_plugins 的返回文本
  static String describe(List<DshPlugin> ps, {int max = 10}) {
    if (ps.isEmpty) return 'Dsh 插件库里没搜到';
    final b = StringBuffer(
      '共 ${ps.length} 个，按 Star 排前 ${ps.length < max ? ps.length : max} 个：\n',
    );
    for (final p in ps.take(max)) {
      var d = p.desc.replaceAll('\n', ' ');
      if (d.length > 120) d = '${d.substring(0, 120)}…';
      b.writeln(
        '- ${p.title}（★${p.stars}${p.isMcpBridge ? '，MCP 桥接，手机可连' : ''}）$d'
        '${p.repo.isEmpty ? '' : ' | 仓库 ${p.repoUrl}'}'
        '${p.installCommand.isEmpty ? '' : ' | 电脑安装：${p.installCommand}'}',
      );
    }
    b.write(
      '（DSH 插件跑在电脑的 DeepSeek Harness 里，手机装不了；电脑装好 MCP 桥后可在「AI 插件 → Dsh 插件库」里连电脑。）',
    );
    return b.toString();
  }
}
