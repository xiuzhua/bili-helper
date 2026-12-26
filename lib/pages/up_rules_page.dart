// v1.3：按 UP 主单独设规则（只管下载：下视频还是 MP3、放哪个文件夹、要不要弹新视频通知）
import 'package:flutter/material.dart';

import '../subs.dart';
import '../up_rules.dart';
import '../ui.dart';
import '../adapt.dart';

class UpRulesPage extends StatefulWidget {
  const UpRulesPage({super.key});

  @override
  State<UpRulesPage> createState() => _UpRulesPageState();
}

class _UpRulesPageState extends State<UpRulesPage> {
  Future<void> _edit(UpRule r) async {
    final folder = TextEditingController(text: r.folder);
    var kind = r.kind;
    var notify = r.notify;
    final save = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          scrollable: true,
          title: Text('「${r.name}」的规则'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('订阅自动下载时'),
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: '', label: Text('跟全局')),
                  ButtonSegment(value: 'video', label: Text('视频')),
                  ButtonSegment(value: 'mp3', label: Text('只要MP3')),
                ],
                selected: {kind},
                onSelectionChanged: (v) => set(() => kind = v.first),
              ),
              TextField(
                controller: folder,
                decoration: const InputDecoration(
                  labelText: '单独放进这个文件夹（空 = 不单独放）',
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('有新视频时弹通知'),
                value: notify,
                onChanged: (v) => set(() => notify = v),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (save == true) {
      await UpRules.put(
        r.copyWith(kind: kind, folder: folder.text.trim(), notify: notify),
      );
      setState(() {});
    }
    folder.dispose();
  }

  String _desc(UpRule r) => [
    switch (r.kind) {
      'mp3' => '只要 MP3',
      'video' => '下视频',
      _ => '跟全局',
    },
    if (r.folder.isNotEmpty) '放进「${r.folder}」',
    if (!r.notify) '不弹通知',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final rules = UpRules.all;
    final subs = SubWatch.I.subs
        .where((s) => UpRules.of(s.mid, s.name, rules) == null)
        .toList();
    return Scaffold(
      appBar: HueBar((z) => z.data, title: const Text('按 UP 主设规则')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.only(bottom: 24)),
        children: [
          for (final r in rules)
            ListTile(
              title: Text(r.name),
              subtitle: Text(_desc(r)),
              onTap: () => _edit(r),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  await UpRules.remove(r);
                  setState(() {});
                },
              ),
            ),
          if (subs.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('从订阅的 UP 里加：'),
            ),
            for (final s in subs)
              ListTile(
                leading: const Icon(Icons.add),
                title: Text(s.name),
                onTap: () => _edit(UpRule(mid: s.mid, name: s.name)),
              ),
          ],
          if (rules.isEmpty && subs.isEmpty)
            const MzEmpty(
              title: '还没有能设规则的 UP',
              sub: '先在「订阅 UP」里订几个 UP，再来给他们设规则',
              icon: Icons.rule_rounded,
            ),
        ],
      ),
    );
  }
}
