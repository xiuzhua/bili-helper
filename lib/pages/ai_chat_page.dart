import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai.dart';
import '../mcp.dart';
import '../store.dart';
import '../ui.dart';
import 'dsh_page.dart';

/// AI 模式的主页：Claude 手机端那样的对话页（消息流 + 底部输入框）
class AiChatView extends StatefulWidget {
  final String uname;
  final VoidCallback onSettings;
  final VoidCallback onPlus;
  final VoidCallback onMode;
  const AiChatView({
    super.key,
    required this.uname,
    required this.onSettings,
    required this.onPlus,
    required this.onMode,
  });

  @override
  State<AiChatView> createState() => _AiChatViewState();
}

class _AiChatViewState extends State<AiChatView> {
  final _scroll = ScrollController();
  int _lastLen = -1;

  static const _ideas = [
    '把「某某UP」所有视频的字幕和封面下载下来，再帮我总结一下',
    '总结一下 BV1xx411c7mD 讲了什么',
    '下载「某某UP」最近动态里的原图',
    '看看谁回复了我，帮我友善地回一下',
    '给「某某UP」最新 3 个视频点赞',
  ];

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final ag = AiAgent.I;
    return ListenableBuilder(
      listenable: ag,
      builder: (context, _) {
        final c = ag.cur;
        final msgs = c?.msgs ?? const <AiMsg>[];
        final n = msgs.length + (ag.ask != null ? 1 : 0) + (ag.busy ? 1 : 0);
        if (n != _lastLen) {
          _lastLen = n;
          _toBottom();
        }
        return Column(
          children: [
            Expanded(
              child: msgs.isEmpty
                  ? _empty(context)
                  : ListView(
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      children: [
                        for (var i = 0; i < msgs.length; i++) ..._msg(context, msgs, i),
                        if (ag.ask != null) _askCard(context, ag.ask!),
                        if (ag.busy && ag.ask == null) _thinking(context, ag.status),
                      ],
                    ),
            ),
            Composer(
              lift: false,
              hint: '跟 AI 说你想做什么…',
              tag: AiConfig.current.label,
              onTag: widget.onMode,
              onPlus: widget.onPlus,
              busy: ag.busy,
              onStop: ag.stop,
              sendAction: TextInputAction.newline,
              onSubmit: ag.send,
            ),
          ],
        );
      },
    );
  }

  Widget _empty(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 16),
      children: [
        Icon(Icons.auto_awesome, color: cs.primary, size: 34),
        const SizedBox(height: 14),
        Text(
          '${greeting()}，${widget.uname}',
          textAlign: TextAlign.center,
          style: serifStyle(28, color: cs.onSurface),
        ),
        const SizedBox(height: 8),
        Text(
          '一句话交给我：找 UP、批量下载、读字幕总结、点赞投币、评论回复',
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
        ),
        const SizedBox(height: 26),
        for (final s in _ideas)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: ticketFill(context),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: glassEdge(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => Composer.fill.value = s,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Text(s, style: TextStyle(fontSize: 13.5, color: cs.onSurface)),
                ),
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _msg(BuildContext context, List<AiMsg> all, int i) {
    final cs = Theme.of(context).colorScheme;
    final m = all[i];
    switch (m.role) {
      case 'user':
        return [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.only(top: 14, bottom: 6, left: 48),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(18),
              ),
              child: SelectableText(m.text, style: const TextStyle(fontSize: 15, height: 1.45)),
            ),
          ),
        ];
      case 'assistant':
        return [
          if (m.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: GestureDetector(
                onLongPress: () {
                  Clipboard.setData(ClipboardData(text: m.text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('已复制'), duration: Duration(seconds: 1)),
                  );
                },
                child: _Md(m.text),
              ),
            ),
          for (final k in m.calls)
            _ToolRow(
              call: k,
              result: all
                  .skip(i + 1)
                  .firstWhere(
                    (e) => e.role == 'tool' && e.callId == k.id,
                    orElse: () => AiMsg('tool', ''),
                  )
                  .text,
            ),
        ];
      case 'note':
        return [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                const Expanded(child: Divider()),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '已自动压缩上下文',
                    style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                  ),
                ),
                const Expanded(child: Divider()),
              ],
            ),
          ),
        ];
      case 'error':
        return [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, size: 18, color: cs.error),
                const SizedBox(width: 8),
                Expanded(
                  child: SelectableText(m.text, style: TextStyle(color: cs.error, fontSize: 13)),
                ),
              ],
            ),
          ),
        ];
    }
    return const [];
  }

  Widget _thinking(BuildContext context, String s) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(s, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _askCard(BuildContext context, AiAsk a) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      decoration: BoxDecoration(
        color: ticketFill(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: cs.primary.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.task_alt_rounded, size: 20, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'AI 想要：${a.title}',
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: SingleChildScrollView(
              child: Text(
                a.detail,
                style: TextStyle(fontSize: 13, height: 1.5, color: cs.onSurfaceVariant),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: () => AiAgent.I.answer(false), child: const Text('不要')),
              const SizedBox(width: 6),
              FilledButton(onPressed: () => AiAgent.I.answer(true), child: const Text('确认执行')),
            ],
          ),
        ],
      ),
    );
  }
}

/// 工具调用那一行：图标 + 做了什么，点开看结果
class _ToolRow extends StatefulWidget {
  final AiCall call;
  final String result;
  const _ToolRow({required this.call, required this.result});
  @override
  State<_ToolRow> createState() => _ToolRowState();
}

class _ToolRowState extends State<_ToolRow> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = widget.result;
    final pending = r.isEmpty;
    final bad = r.startsWith('出错') || r.startsWith('被 B站') || r == '用户取消了' || r == '用户中止了';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Material(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: pending ? null : () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      pending
                          ? Icons.more_horiz
                          : bad
                          ? Icons.do_not_disturb_on_outlined
                          : Icons.check_circle_outline,
                      size: 17,
                      color: bad ? cs.error : cs.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        toolLabel(widget.call),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: cs.onSurface),
                      ),
                    ),
                    if (!pending)
                      AnimatedRotation(
                        turns: _open ? 0.5 : 0,
                        duration: const Duration(milliseconds: 160),
                        child: Icon(Icons.expand_more, size: 18, color: cs.onSurfaceVariant),
                      ),
                  ],
                ),
                if (_open)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: SelectableText(
                      r.length > 3000 ? '${r.substring(0, 3000)}…' : r,
                      style: TextStyle(fontSize: 12, height: 1.45, color: cs.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 极简 Markdown：标题 / 列表 / **粗体** / `代码`，够看就行（不引第三方包）
class _Md extends StatelessWidget {
  final String text;
  const _Md(this.text);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = TextStyle(fontSize: 15, height: 1.6, color: cs.onSurface);
    final out = <Widget>[];
    for (final raw in text.split('\n')) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        out.add(const SizedBox(height: 6));
        continue;
      }
      final h = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(line);
      if (h != null) {
        out.add(
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 2),
            child: Text.rich(
              _inline(h.group(2)!, base),
              style: serifStyle(h.group(1)!.length <= 2 ? 20 : 17, color: cs.onSurface),
            ),
          ),
        );
        continue;
      }
      final li = RegExp(r'^(\s*)([-*•]|\d+[.、)])\s+(.*)$').firstMatch(line);
      if (li != null) {
        final bullet = RegExp(r'\d').hasMatch(li.group(2)!) ? li.group(2)! : '•';
        out.add(
          Padding(
            padding: EdgeInsets.only(left: 4.0 + li.group(1)!.length * 6, top: 1, bottom: 1),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 22, child: Text(bullet, style: base)),
                Expanded(child: Text.rich(_inline(li.group(3)!, base))),
              ],
            ),
          ),
        );
        continue;
      }
      out.add(Text.rich(_inline(line, base)));
    }
    return SelectionArea(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: out),
    );
  }

  TextSpan _inline(String s, TextStyle base) {
    final spans = <TextSpan>[];
    final re = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`');
    var last = 0;
    for (final m in re.allMatches(s)) {
      if (m.start > last) spans.add(TextSpan(text: s.substring(last, m.start)));
      spans.add(
        m.group(1) != null
            ? TextSpan(
                text: m.group(1),
                style: const TextStyle(fontWeight: FontWeight.w700),
              )
            : TextSpan(
                text: m.group(2),
                style: TextStyle(fontFamily: 'monospace', fontSize: 13.5, color: base.color),
              ),
      );
      last = m.end;
    }
    if (last < s.length) spans.add(TextSpan(text: s.substring(last)));
    return TextSpan(style: base, children: spans);
  }
}

// =====================================================================
// AI 设置：接口格式 + 地址 + Key + 模型
// =====================================================================

class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});
  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  late final AiConfig _c = AiConfig(
    provider: AiConfig.current.provider,
    base: AiConfig.current.base,
    key: AiConfig.current.key,
    model: AiConfig.current.model,
    deployment: AiConfig.current.deployment,
    apiVersion: AiConfig.current.apiVersion,
  );
  late final _base = TextEditingController(text: _c.base);
  late final _key = TextEditingController(text: _c.key);
  late final _model = TextEditingController(text: _c.model);
  late final _dep = TextEditingController(text: _c.deployment);
  late final _ver = TextEditingController(text: _c.apiVersion);
  bool _show = false;
  bool _testing = false;
  String _msg = '';

  // 常见的 OpenAI 兼容服务（地址 + 默认模型），点一下填进去
  static const _presets = <(String, AiProvider, String, String)>[
    ('OpenAI', AiProvider.openai, 'https://api.openai.com/v1', 'gpt-4o-mini'),
    ('DeepSeek', AiProvider.openai, 'https://api.deepseek.com/v1', 'deepseek-chat'),
    ('硅基流动', AiProvider.openai, 'https://api.siliconflow.cn/v1', 'Qwen/Qwen2.5-72B-Instruct'),
    ('通义千问', AiProvider.openai, 'https://dashscope.aliyuncs.com/compatible-mode/v1', 'qwen-plus'),
    ('Kimi', AiProvider.openai, 'https://api.moonshot.cn/v1', 'moonshot-v1-32k'),
    ('智谱', AiProvider.openai, 'https://open.bigmodel.cn/api/paas/v4', 'glm-4-flash'),
    ('Anthropic', AiProvider.anthropic, 'https://api.anthropic.com', 'claude-sonnet-4-5'),
  ];

  @override
  void dispose() {
    for (final c in [_base, _key, _model, _dep, _ver]) {
      c.dispose();
    }
    super.dispose();
  }

  void _pull() {
    _c
      ..base = _base.text.trim()
      ..key = _key.text.trim()
      ..model = _model.text.trim()
      ..deployment = _dep.text.trim()
      ..apiVersion = _ver.text.trim();
  }

  Future<void> _save() async {
    _pull();
    await _c.save();
    if (!mounted) return;
    Navigator.pop(context, true);
  }

  Future<void> _test() async {
    _pull();
    if (!_c.ready) {
      setState(() => _msg = '先把地址、Key、模型填完整');
      return;
    }
    setState(() {
      _testing = true;
      _msg = '';
    });
    try {
      final (t, _) = await AiClient(
        _c,
      ).chat('你是测试助手，只回复「连接成功」四个字。', [AiMsg('user', '测试')], const []);
      _msg = '✓ 通了：${t.isEmpty ? '（模型返回空）' : t}';
    } catch (e) {
      _msg = '✗ $e';
    }
    if (mounted) setState(() => _testing = false);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final azure = _c.provider == AiProvider.azure;
    InputDecoration dec(String label, {String? hint, String? helper}) =>
        InputDecoration(labelText: label, hintText: hint, helperText: helper, helperMaxLines: 3);
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 模型'),
        actions: [
          TextButton(onPressed: _save, child: const Text('保存')),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
        children: [
          Text(
            'App 直接从手机请求你填的接口，不经过任何中转服务器。Key 用手机 Keystore 加密保存。',
            style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant, height: 1.5),
          ),
          const SizedBox(height: 14),
          // 接口格式（窄屏也不挤：用一排可换行的小标签）
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final p in AiProvider.values)
                ChoiceChip(
                  label: Text(p.label),
                  selected: _c.provider == p,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _c.provider = p),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (!azure)
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in _presets)
                  ActionChip(
                    label: Text(p.$1),
                    onPressed: () => setState(() {
                      _c.provider = p.$2;
                      _base.text = p.$3;
                      _model.text = p.$4;
                    }),
                  ),
              ],
            ),
          const SizedBox(height: 14),
          TextField(
            controller: _base,
            keyboardType: TextInputType.url,
            decoration: azure
                ? dec('Endpoint', hint: 'https://xxx.openai.azure.com')
                : dec(
                    'Base URL',
                    hint: 'https://api.openai.com/v1',
                    helper: _c.provider == AiProvider.anthropic
                        ? '会请求 {Base}/v1/messages'
                        : '会请求 {Base}/chat/completions；中转站一般填到 /v1',
                  ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            obscureText: !_show,
            decoration: dec('API Key').copyWith(
              suffixIcon: IconButton(
                icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                onPressed: () => setState(() => _show = !_show),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (azure) ...[
            TextField(
              controller: _dep,
              decoration: dec('部署名（deployment）', hint: 'gpt-4o'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _ver,
              decoration: dec('api-version', hint: '2024-10-21'),
            ),
          ] else
            TextField(
              controller: _model,
              decoration: dec('模型', hint: 'gpt-4o-mini', helper: '要选支持工具调用（function calling）的模型'),
            ),
          const SizedBox(height: 18),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _testing ? null : _test,
                icon: _testing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi_tethering),
                label: const Text('测试连接'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(onPressed: _save, child: const Text('保存')),
              ),
            ],
          ),
          if (_msg.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SelectableText(
                _msg,
                style: TextStyle(color: _msg.startsWith('✓') ? cs.primary : cs.error),
              ),
            ),
          const SizedBox(height: 22),
          Text(
            '安全说明：下载 / 点赞 / 投币 / 评论 / @ / 私信 / 改设置都会先弹确认卡片；投币单次最多 10 个视频，评论最多 20 条、私信最多 10 条，按间隔慢慢发。'
            '自动评论有被 B站 判定刷屏的风险，建议用小号、少量使用。',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.6),
          ),
        ],
      ),
    );
  }
}

// ----------------------------- 插件（MCP） -----------------------------

class McpPage extends StatefulWidget {
  const McpPage({super.key});
  @override
  State<McpPage> createState() => _McpPageState();
}

class _McpPageState extends State<McpPage> {
  final Set<String> _busy = {};
  final Map<String, String> _err = {};

  Future<void> _refresh(McpServer s) async {
    setState(() {
      _busy.add(s.id);
      _err.remove(s.id);
    });
    try {
      await Mcp.refresh(s);
    } catch (e) {
      _err[s.id] = '$e';
    }
    if (mounted) setState(() => _busy.remove(s.id));
  }

  Future<void> _edit({McpServer? s, McpPreset? p}) async {
    final name = TextEditingController(text: s?.name ?? p?.name ?? '');
    final url = TextEditingController(text: s?.url ?? (p != null && p.url != '{key}' ? p.url : ''));
    final key = TextEditingController();
    final head = TextEditingController(
      text: s?.headers.entries.map((e) => '${e.key}: ${e.value}').join('\n') ?? '',
    );
    final needKey = s == null && p != null && p.keyHint.isNotEmpty;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s == null ? '添加插件' : '编辑插件'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (p != null && p.help.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(p.help, style: const TextStyle(fontSize: 12.5)),
                ),
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: '名字'),
              ),
              if (needKey)
                TextField(
                  controller: key,
                  decoration: InputDecoration(labelText: p.keyHint),
                )
              else ...[
                TextField(
                  controller: url,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(labelText: 'MCP 地址（Streamable HTTP）'),
                ),
                TextField(
                  controller: head,
                  maxLines: 3,
                  minLines: 1,
                  decoration: const InputDecoration(
                    labelText: '请求头（可选，一行一个）',
                    hintText: 'Authorization: Bearer xxx',
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('连接')),
        ],
      ),
    );
    if (ok != true) return;
    var u = url.text.trim();
    var h = Mcp.parseHeaders(head.text);
    if (needKey) {
      final k = key.text.trim();
      if (k.isEmpty) return;
      u = p.url.replaceAll('{key}', Uri.encodeComponent(k));
      if (p.url == '{key}') u = k;
      if (p.header.isNotEmpty) h = Mcp.parseHeaders(p.header.replaceAll('{key}', k));
    }
    if (!u.startsWith('http')) return;
    final srv = s ?? McpServer(id: Mcp.newId(), name: '', url: '');
    srv
      ..name = name.text.trim().isEmpty ? Uri.parse(u).host : name.text.trim()
      ..url = u
      ..headers = h;
    if (s == null) Mcp.servers.add(srv);
    await Mcp.save();
    if (!mounted) return;
    setState(() {});
    await _refresh(srv);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sub = TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant, height: 1.5);
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 插件'),
        actions: [
          IconButton(tooltip: '手动添加', icon: const Icon(Icons.add), onPressed: () => _edit()),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          Text(
            '插件用的是 MCP 协议（Claude / Cursor / Dify 都在用的那套）。手机上只能接「远程 MCP」（填网址就能连的），'
            '需要电脑跑 npx / uvx 的本地插件用不了。连上后 AI 对话里会自动多出插件的工具。',
            style: sub,
          ),
          const SizedBox(height: 14),
          if (Mcp.servers.isNotEmpty) ...[
            Text('已添加', style: serifStyle(17, color: cs.onSurface)),
            const SizedBox(height: 6),
            for (final s in Mcp.servers)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              s.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15.5),
                            ),
                          ),
                          if (_busy.contains(s.id))
                            const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              ),
                            )
                          else
                            IconButton(
                              tooltip: '重新连接',
                              icon: const Icon(Icons.refresh_rounded),
                              onPressed: () => _refresh(s),
                            ),
                          PopupMenuButton<String>(
                            onSelected: (v) async {
                              if (v == 'edit') {
                                await _edit(s: s);
                              } else {
                                Mcp.servers.remove(s);
                                await Mcp.save();
                                if (mounted) setState(() {});
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'edit', child: Text('编辑')),
                              PopupMenuItem(value: 'del', child: Text('删除')),
                            ],
                          ),
                          Switch(
                            value: s.on,
                            onChanged: (v) async {
                              setState(() => s.on = v);
                              await Mcp.save();
                            },
                          ),
                        ],
                      ),
                      Text(
                        _err[s.id] != null
                            ? '连接失败：${_err[s.id]}'
                            : s.tools.isEmpty
                            ? '还没拿到工具，点刷新重连'
                            : '${s.tools.length} 个工具：${s.tools.map((t) => t.name).join('、')}'
                                  '${s.blocked.isEmpty ? '' : '\n按约定没接 ${s.blocked.length} 个（点赞 / 投币 / 评论 / @ / 私信类）'}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: _err[s.id] != null ? sub.copyWith(color: cs.error) : sub,
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Text('权限', style: sub),
                          const SizedBox(width: 10),
                          Expanded(
                            child: SegmentedButton<String>(
                              key: ValueKey('perm_${s.id}'),
                              showSelectedIcon: false,
                              style: const ButtonStyle(visualDensity: VisualDensity.compact),
                              segments: [
                                for (final e in McpPerm.labels.entries)
                                  ButtonSegment(value: e.key, label: Text(e.value)),
                              ],
                              selected: {s.perm},
                              onSelectionChanged: (v) async {
                                setState(() => s.perm = v.first);
                                await Mcp.save();
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${McpPerm.help[s.perm]}'
                        '${s.perm == 'read' ? '（这个插件标了只读的有 ${s.ro.length} 个）' : ''}',
                        style: sub,
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 10),
          ],
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            child: ListTile(
              leading: const Icon(Icons.hub_outlined),
              title: const Text('Dsh 插件库'),
              subtitle: Text('DeepSeek Harness 社区插件：搜插件、连电脑上的 DSH', style: sub),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const DshHubPage()),
                );
                if (mounted) setState(() {});
              },
            ),
          ),
          Text('插件市场 · 国内直连', style: serifStyle(17, color: cs.onSurface)),
          const SizedBox(height: 6),
          for (final p in mcpMarket)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              title: Text(p.name),
              subtitle: Text(p.desc, style: sub),
              trailing: FilledButton.tonal(
                onPressed: () => _edit(p: p),
                child: const Text('添加'),
              ),
            ),
          const SizedBox(height: 10),
          Text('插件会拿到你发给它的参数；Key 只存在本机。插件工具不弹确认卡，别接来路不明的插件。', style: sub),
        ],
      ),
    );
  }
}

/// 设置页里「AI 助手」那一组多出来的两行：插件 + 自动压缩
class AiExtraTiles extends StatefulWidget {
  const AiExtraTiles({super.key});
  @override
  State<AiExtraTiles> createState() => _AiExtraTilesState();
}

class _AiExtraTilesState extends State<AiExtraTiles> {
  @override
  Widget build(BuildContext context) {
    final n = Mcp.servers.where((s) => s.on).length;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.extension_outlined),
          title: const Text('AI 插件（MCP）'),
          subtitle: Text(n == 0 ? '接地图、联网搜索等远程插件；内置国内插件市场' : '已启用 $n 个'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => const McpPage()));
            if (mounted) setState(() {});
          },
        ),
        SwitchListTile(
          secondary: const Icon(Icons.compress_rounded),
          title: const Text('自动压缩上下文'),
          subtitle: const Text('对话太长时让 AI 把前面的内容总结成摘要，省 token、不会忘事'),
          value: Store.I.flag('aiCompress', true),
          onChanged: (v) async {
            await Store.I.setFlag('aiCompress', v);
            if (mounted) setState(() {});
          },
        ),
      ],
    );
  }
}
