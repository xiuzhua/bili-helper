import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../plat.dart';
import '../dsh.dart';
import '../mcp.dart';
import '../ui.dart';
import '../adapt.dart';

/// Dsh 插件库：浏览 DeepSeek Harness 社区插件 + 连电脑上的 DSH（经 MCP 桥）
class DshHubPage extends StatefulWidget {
  const DshHubPage({super.key});
  @override
  State<DshHubPage> createState() => _DshHubPageState();
}

class _DshHubPageState extends State<DshHubPage> {
  final _q = TextEditingController();
  DshFilter _f = DshFilter.all;
  List<DshPlugin> _all = Dsh.items;
  bool _loading = false;
  String _err = '';
  String _connMsg = '';
  bool _connecting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      _all = await Dsh.catalog(refresh: refresh);
    } catch (e) {
      _err = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  void _copy(String text, String what) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已复制$what')));
  }

  Future<void> _connect({DshPlugin? via}) async {
    final host = TextEditingController();
    final port = TextEditingController(text: '${Dsh.defaultPort}');
    final path = TextEditingController(text: '/mcp');
    final head = TextEditingController();
    final cmd = via?.installCommand.isNotEmpty == true
        ? via!.installCommand
        : Dsh.bridgeCmd;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('连接电脑上的 DSH'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '1. 电脑上给 DSH 装一个 MCP 桥接插件（下面的命令，装完重启 dsh）\n'
                '2. 让 dsh web 能被局域网访问（只在自家可信 Wi-Fi 这么做）\n'
                '3. 手机连同一个 Wi-Fi，填电脑的局域网 IP',
                style: TextStyle(fontSize: 12.5, height: 1.5),
              ),
              const SizedBox(height: 6),
              InkWell(
                onTap: () => _copy(cmd, '安装命令'),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '$cmd\n（点一下复制）',
                    style: const TextStyle(
                      fontSize: 12,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ),
              TextField(
                controller: host,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: '电脑 IP 或完整地址',
                  hintText: '192.168.1.5',
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: port,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '端口'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: path,
                      decoration: const InputDecoration(labelText: '路径'),
                    ),
                  ),
                ],
              ),
              TextField(
                controller: head,
                maxLines: 2,
                minLines: 1,
                decoration: const InputDecoration(
                  labelText: '请求头（可选，一行一个）',
                  hintText: 'Authorization: Bearer xxx',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('连接'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final u = Dsh.bridgeUrl(
      host.text,
      port: int.tryParse(port.text.trim()) ?? Dsh.defaultPort,
      path: path.text,
    );
    if (u.isEmpty) return;
    final srv = McpServer(
      id: Mcp.newId(),
      name: 'DSH（电脑）',
      url: u,
      headers: Mcp.parseHeaders(head.text),
      src: 'dsh',
    );
    Mcp.servers.add(srv);
    await Mcp.save();
    setState(() {
      _connecting = true;
      _connMsg = '正在连 $u …';
    });
    try {
      final n = await Mcp.refresh(srv);
      _connMsg =
          '已连上，AI 能用 $n 个工具'
          '${srv.blocked.isEmpty ? '' : '；按约定没接 ${srv.blocked.length} 个（点赞 / 投币 / 评论 / @ / 私信类）'}';
    } catch (e) {
      _connMsg = '连接失败：$e\n插件已加到列表里，改好地址后在「AI 插件」页点刷新重连。';
    }
    if (mounted) setState(() => _connecting = false);
  }

  void _detail(DshPlugin p) {
    final cs = Theme.of(context).colorScheme;
    final sub = TextStyle(
      fontSize: 12.5,
      color: cs.onSurfaceVariant,
      height: 1.5,
    );
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(p.title, style: Ty.title(context, 19)),
              const SizedBox(height: 4),
              Text(
                [
                  '★ ${p.stars}',
                  if (p.version.isNotEmpty) p.version,
                  if (p.category.isNotEmpty) p.category,
                  if (p.compat.isNotEmpty) '兼容：${p.compat}',
                ].join(' · '),
                style: sub,
              ),
              const SizedBox(height: 10),
              SelectableText(
                p.desc.isEmpty ? '（没有简介）' : p.desc,
                style: const TextStyle(height: 1.5),
              ),
              if (p.features.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final f in p.features.take(12))
                      Chip(
                        label: Text(f),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              Text('DSH 插件跑在电脑的 DeepSeek Harness 里，手机装不了。在电脑上执行：', style: sub),
              const SizedBox(height: 4),
              if (p.installCommand.isNotEmpty)
                SelectableText(
                  p.installCommand,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontFamily: 'monospace',
                  ),
                ),
              if (p.repoUrl.isNotEmpty) ...[
                const SizedBox(height: 8),
                SelectableText(p.repoUrl, style: sub),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (p.installCommand.isNotEmpty)
                    FilledButton.tonal(
                      onPressed: () => _copy(p.installCommand, '安装命令'),
                      child: const Text('复制安装命令'),
                    ),
                  if (p.repoUrl.isNotEmpty)
                    OutlinedButton(
                      onPressed: () => _copy(p.repoUrl, '仓库地址'),
                      child: const Text('复制仓库地址'),
                    ),
                  if (p.isMcpBridge)
                    FilledButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _connect(via: p);
                      },
                      child: const Text('装好后连接'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sub = TextStyle(
      fontSize: 12.5,
      color: cs.onSurfaceVariant,
      height: 1.5,
    );
    final shown = Dsh.search(_all, _q.text, _f);
    final head = <Widget>[
      Text(
        'DeepSeek Harness（DSH）的社区插件目录，数据来自 dsh-plugin.org。DSH 插件是电脑上跑的 Node 插件，手机装不了；'
        '电脑上的 DSH 装了 MCP 桥接插件后，可以在这里连过去，AI 助手就能用电脑 DSH 的工具。',
        style: sub,
      ),
      const SizedBox(height: 10),
      Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('连接电脑上的 DSH', style: Ty.title(context, 16)),
              const SizedBox(height: 4),
              Text(
                '经 MCP 桥接插件（默认只开只读工具）。点赞 / 投币 / 评论 / @ / 私信类工具不会交给 AI。',
                style: sub,
              ),
              if (_connMsg.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  _connMsg,
                  style: _connMsg.startsWith('连接失败')
                      ? sub.copyWith(color: cs.error)
                      : sub,
                ),
              ],
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: _connecting
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : FilledButton.tonal(
                        onPressed: () => _connect(),
                        child: const Text('连接'),
                      ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _q,
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          hintText: '搜插件（名字、简介、标签）',
          prefixIcon: Icon(Icons.search_rounded),
          isDense: true,
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          for (final (f, l) in const [
            (DshFilter.all, '全部'),
            (DshFilter.bili, 'B站 相关'),
            (DshFilter.bridge, 'MCP 桥接'),
          ])
            ChoiceChip(
              label: Text(l),
              selected: _f == f,
              onSelected: (_) => setState(() => _f = f),
            ),
        ],
      ),
      const SizedBox(height: 6),
      if (_loading && _all.isEmpty)
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: MzLoading()),
        )
      else if (_err.isNotEmpty && _all.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(
            '目录拉取失败：$_err\n点右上角刷新再试',
            style: sub.copyWith(color: cs.error),
          ),
        )
      else
        Text('${shown.length} 个插件，按 Star 排序', style: sub),
    ];
    return Scaffold(
      appBar: HueBar(
        (z) => z.ai,
        title: const Text('Dsh 插件库'),
        actions: [
          IconButton(
            tooltip: '刷新目录',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : () => _load(refresh: true),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView.builder(
        padding: padWide(context, const EdgeInsets.fromLTRB(16, 4, 16, 32)),
        itemCount: head.length + shown.length,
        itemBuilder: (_, i) {
          if (i < head.length) return head[i];
          final p = shown[i - head.length];
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            onTap: () => _detail(p),
            title: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${p.isMcpBridge ? '[MCP 桥接] ' : ''}${p.desc}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: sub,
            ),
            trailing: Text('★ ${p.stars}', style: sub),
          );
        },
      ),
    );
  }
}
