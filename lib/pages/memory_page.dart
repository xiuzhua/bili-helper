// v1.3：AI 记忆管理页。看、改、删、手动加、全部清空、一键关掉。
import 'package:flutter/material.dart';

import '../memory.dart';
import '../adapt.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key});
  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  final m = AiMemory.I;

  Future<String?> _edit(String title, [String init = '']) {
    final ctl = TextEditingController(text: init);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          maxLength: 120,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(hintText: '比如：喜欢猫娘题材；下载默认 1080P'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  Future<void> _add() async {
    final t = await _edit('加一条记忆');
    if (t == null || t.isEmpty) return;
    if (memLooksSecret(t)) return _toast('像是密钥 / 密码 / 号码，这类不记');
    setState(
      () => m.items.insert(
        0,
        MemItem('u${DateTime.now().millisecondsSinceEpoch}', t),
      ),
    );
    await m.save();
  }

  Future<void> _change(MemItem it) async {
    final t = await _edit('改一下', it.text);
    if (t == null) return;
    if (t.isEmpty) return _del(it);
    if (memLooksSecret(t)) return _toast('像是密钥 / 密码 / 号码，这类不记');
    setState(() {
      it.text = t;
      it.ts = DateTime.now().millisecondsSinceEpoch;
    });
    await m.save();
  }

  Future<void> _del(MemItem it) async {
    setState(() => m.items.remove(it));
    await m.save();
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('清空全部记忆？'),
        content: Text('${m.items.length} 条都会删掉，删了找不回来。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(m.items.clear);
    await m.save();
  }

  void _toast(String s) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 记忆'),
        actions: [
          if (m.items.isNotEmpty)
            IconButton(
              tooltip: '全部清空',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: _clear,
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '加一条',
        onPressed: _add,
        child: const Icon(Icons.add),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: padSafe(context, const EdgeInsets.only(bottom: 88)),
            children: [
              SwitchListTile(
                title: const Text('自动记住我'),
                subtitle: const Text(
                  '聊完一轮后，AI 会挑出值得记的喜好和习惯；新对话时带上相关的几条。只存在这台设备上',
                ),
                value: m.on,
                onChanged: (v) async {
                  await m.setOn(v);
                  setState(() {});
                },
              ),
              const Divider(height: 1),
              if (m.items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    '还没记住什么。多聊几句，或者点右下角自己加一条。',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
              for (final it in m.items)
                ListTile(
                  leading: const Icon(Icons.bookmark_border),
                  title: Text(it.text),
                  subtitle: Text(
                    _when(it.ts),
                    style: const TextStyle(fontSize: 12),
                  ),
                  onTap: () => _change(it),
                  trailing: IconButton(
                    tooltip: '删掉',
                    icon: const Icon(Icons.close),
                    onPressed: () => _del(it),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  static String _when(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
}
