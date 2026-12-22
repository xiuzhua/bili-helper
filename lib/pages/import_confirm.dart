// v1.4：导入备份 / 局域网同步前的确认框。
// 先列出会变的设置；敏感的（AI 地址、插件、自动点赞投币、下载目录、只读模式）标红，
// 默认不导入，要用户自己勾。换了 AI 地址会清掉本机的 AI Key。
import 'package:flutter/material.dart';

import '../backup.dart';
import '../store.dart';

/// 给用户看改动并导入。返回导入了几项；用户取消返回 null
Future<int?> confirmAndImport(BuildContext context, String text) async {
  final List<BackupChange> diff;
  try {
    diff = backupDiff(parseBackup(text), Store.I.rawAll());
  } on FormatException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(e.message)));
    }
    return null;
  }
  if (diff.isEmpty) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('对方的设置和这台一样，不用导入')));
    }
    return null;
  }
  final risky = diff.where((d) => d.sensitive).toList();
  final normal = diff.length - risky.length;
  var withRisky = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('导入这些设置？'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('会改 $normal 项普通设置（外观、下载、弹幕等）。登录信息不会动。'),
              if (risky.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text(
                  '下面这些是敏感设置，默认不导入：',
                  style: TextStyle(
                    color: Colors.red,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                for (final d in risky)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '· ${backupLabel(d.key)}：${_show(d.from)} → ${_show(d.to)}',
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                CheckboxListTile(
                  key: const ValueKey('importRisky'),
                  contentPadding: EdgeInsets.zero,
                  value: withRisky,
                  onChanged: (v) => set(() => withRisky = v ?? false),
                  title: const Text('我认识这份备份的来源，也导入敏感设置'),
                  subtitle: const Text('换了 AI 地址的话，这台的 AI Key 会被清掉，要重新填'),
                ),
              ],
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
            child: const Text('导入'),
          ),
        ],
      ),
    ),
  );
  if (ok != true) return null;
  return Backup.importText(text, sensitive: withRisky);
}

String _show(Object? v) {
  if (v == null) return '（没设）';
  final s = '$v';
  if (s.isEmpty) return '（空）';
  if (s.startsWith('[') && s.length > 40) return '（${s.length} 字的列表）';
  return s.length > 40 ? '${s.substring(0, 40)}…' : s;
}
