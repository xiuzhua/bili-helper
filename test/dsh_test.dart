// Dsh 插件库：目录解析 / 搜索 / 不接的工具 / 连电脑 DSH（本机假 MCP 服务器，不联网）
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/dsh.dart';
import 'package:bili_helper/mcp.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _catalog = '''[
  {"s":"dsh-mcp-bridge","o":"liiiubai","n":"DSH MCP Bridge","vr":"v0.1.0","c":"tools",
   "t":["mcp","bridge"],"f":["MCP"],"d":"Expose DeepSeek Harness tools as a standard MCP server",
   "r":"liiiubai/dsh-mcp-bridge","sg":12,"fk":2},
  {"s":"dsh-bili-workbench","o":"userluckytian","n":"B站工作台","c":"ui",
   "d":"刷 B站 + 素材库 + AI 出片","r":{"repo":"Userluckytian/dsh-bili-workbench"},"sg":40,
   "ic":"dsh plugin --profile web add github:Userluckytian/dsh-bili-workbench"},
  {"s":"dsh-plugin","n":"Plugin Hub","d":"plugin marketplace",
   "r":{"repo":"dshplugin/dsh-plugin-hub","npmPackage":"dsh-plugin"},"sg":99},
  {"slug":"long-form","displayName":"Long","description":"完整字段形态",
   "source":{"repo":"a/b"},"stats":{"stargazers_count":5}},
  "垃圾", {"x":1}
]''';

void main() {
  test('目录：短 key 和完整字段都能解析，坏条目跳过', () {
    final ps = Dsh.parse(_catalog);
    expect(ps.length, 4);
    final hub = ps.firstWhere((p) => p.slug == 'dsh-plugin');
    expect(hub.npm, 'dsh-plugin');
    expect(hub.installCommand, 'dsh plugin --profile web add dsh-plugin');
    final wb = ps.firstWhere((p) => p.slug == 'dsh-bili-workbench');
    expect(
      wb.installCommand,
      contains('github:Userluckytian/dsh-bili-workbench'),
    );
    expect(wb.repoUrl, 'https://github.com/Userluckytian/dsh-bili-workbench');
    expect(ps.firstWhere((p) => p.slug == 'long-form').stars, 5);
    expect(
      ps.firstWhere((p) => p.slug == 'dsh-mcp-bridge').installCommand,
      'dsh plugin --profile web add github:liiiubai/dsh-mcp-bridge',
    );
  });

  test('搜索 / 筛选 / 排序', () {
    final ps = Dsh.parse(_catalog);
    expect(Dsh.search(ps, '').first.slug, 'dsh-plugin'); // Star 最多
    expect(Dsh.search(ps, '', DshFilter.bili).map((p) => p.slug), [
      'dsh-bili-workbench',
    ]);
    expect(Dsh.search(ps, '', DshFilter.bridge).map((p) => p.slug), [
      'dsh-mcp-bridge',
    ]);
    expect(Dsh.search(ps, 'MCP server').map((p) => p.slug), ['dsh-mcp-bridge']);
    expect(Dsh.describe(Dsh.search(ps, 'bili')), contains('电脑安装'));
    expect(Dsh.describe(const []), contains('没搜到'));
  });

  test('不接的工具：点赞 / 投币 / 评论 / @ / 私信', () {
    for (final n in [
      'like_video',
      'bili_coin',
      'sendComment',
      'reply',
      'at_users',
      'dm_send',
      'send_message',
      'mention',
      'triple',
    ]) {
      expect(Dsh.blockedTool(n, ''), isTrue, reason: n);
    }
    expect(Dsh.blockedTool('auto_task', '给视频点赞并投币'), isTrue);
    for (final n in [
      'dsh_read',
      'dsh_glob',
      'dsh_grep',
      'dsh_web_search',
      'chat',
      'format',
    ]) {
      expect(Dsh.blockedTool(n, ''), isFalse, reason: n);
    }
    expect(Dsh.blockedTool('summarize', '总结评论区的主要观点'), isFalse);
  });

  test('电脑地址补全', () {
    expect(Dsh.bridgeUrl('192.168.1.5'), 'http://192.168.1.5:3080/mcp');
    expect(
      Dsh.bridgeUrl('192.168.1.5:4000', path: 'x'),
      'http://192.168.1.5:4000/x',
    );
    expect(Dsh.bridgeUrl('https://pc.local/mcp'), 'https://pc.local:3080/mcp');
    expect(
      Dsh.bridgeUrl('http://10.0.0.2:3080/custom'),
      'http://10.0.0.2:3080/custom',
    );
    expect(Dsh.bridgeUrl('  '), '');
  });

  group('连电脑 DSH', () {
    late HttpServer srv;
    final calls = <String>[];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Store.I.init();
      calls.clear();
      srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((req) async {
        final m = jsonDecode(await utf8.decodeStream(req)) as Map;
        calls.add('${m['method']}');
        final id = m['id'];
        Object? result;
        switch (m['method']) {
          case 'initialize':
            result = {
              'protocolVersion': '2025-06-18',
              'capabilities': {'tools': {}},
              'serverInfo': {'name': 'dsh-mcp-bridge', 'version': '0.1.0'},
            };
          case 'tools/list':
            result = {
              'tools': [
                for (final n in [
                  'dsh_read',
                  'dsh_web_search',
                  'dsh_bili_like',
                  'dsh_send_dm',
                ])
                  {
                    'name': n,
                    'description': n,
                    'inputSchema': {'type': 'object', 'properties': {}},
                  },
              ],
            };
          case 'tools/call':
            result = {
              'content': [
                {'type': 'text', 'text': 'ok ${(m['params'] as Map)['name']}'},
              ],
            };
        }
        req.response.headers
          ..contentType = ContentType.json
          ..set('Mcp-Session-Id', 's1');
        req.response.statusCode = id == null ? 202 : 200;
        if (id != null)
          req.response.write(
            jsonEncode({'jsonrpc': '2.0', 'id': id, 'result': result}),
          );
        await req.response.close();
      });
    });

    tearDown(() async {
      Mcp.servers.clear();
      await srv.close(force: true);
    });

    test('拉工具时去掉点赞 / 私信类，AI 只看得到剩下的', () async {
      final s = McpServer(
        id: 'd1',
        name: 'DSH（电脑）',
        url: 'http://127.0.0.1:${srv.port}/mcp',
      );
      Mcp.servers.add(s);
      expect(await Mcp.refresh(s), 2);
      expect(s.src, 'dsh');
      expect(s.blocked, ['dsh_bili_like', 'dsh_send_dm']);
      final names = Mcp.aiTools().map((t) => t.name).toList();
      expect(names.length, 2);
      expect(names.any((n) => n.contains('like') || n.contains('dm')), isFalse);
      final hit = Mcp.find(names.first)!;
      expect(await Mcp.call(hit.$1, hit.$2, {}), 'ok dsh_read');
      expect(
        calls,
        containsAllInOrder(['initialize', 'tools/list', 'tools/call']),
      );
      // 存盘再读回来，标记还在
      Mcp.load();
      expect(Mcp.servers.single.src, 'dsh');
      expect(Mcp.servers.single.blocked.length, 2);
    });

    test('旧版存下来没过滤的 DSH 工具也不会给 AI', () {
      Mcp.servers.add(
        McpServer.fromJson({
          'id': 'old',
          'name': 'x',
          'url': 'http://127.0.0.1/mcp',
          't': [
            {'n': 'dsh_read', 'd': ''},
            {'n': 'dsh_like_video', 'd': ''},
          ],
        }),
      );
      expect(Mcp.aiTools().map((t) => t.name), ['mcp_old_dsh_read']);
      expect(Mcp.find('mcp_old_dsh_like_video'), isNull);
    });
  });
}
