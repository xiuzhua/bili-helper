// v1.4-C1：「从下载目录找回记录」的界面部分（已下载页、换下载目录后共用）
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../dl_recover.dart';
import '../oops.dart';
import '../plat.dart';
import '../widgets.dart';

/// 扫一遍下载目录补记录；手机上看不到以前那次安装存的文件时，问一句要不要给「所有文件访问」权限再找。
/// 返回找回了几条
Future<int> recoverDownloads(BuildContext context) async {
  final note = ValueNotifier('在扫下载目录…');
  var open = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      scrollable: true,
      content: Row(
        children: [
          const SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: ValueListenableBuilder<String>(
              valueListenable: note,
              builder: (_, s, _) => Text(s),
            ),
          ),
        ],
      ),
    ),
  ).whenComplete(() => open = false);
  void close() {
    if (open && context.mounted)
      Navigator.of(context, rootNavigator: true).pop();
  }

  var r = (added: 0, seen: 0, blind: false);
  try {
    r = await DlRecover.run(onStatus: (s) => note.value = s);
  } catch (e) {
    close();
    if (context.mounted) toast(context, '找回失败：$e');
    return 0;
  }
  close();
  if (!context.mounted) return r.added;
  var added = r.added;
  // 重装以后，安卓不让新装的 App 看以前那次存的文件，要「所有文件访问」才看得到
  if (!Plat.desktop && !Plat.ios && (r.blind || added == 0)) {
    var granted = true;
    try {
      granted = await Permission.manageExternalStorage.isGranted;
    } catch (_) {}
    if (!granted && context.mounted) {
      final ok =
          await showDialog<bool>(
            context: context,
            builder: (c) => AlertDialog(
              scrollable: true,
              title: const Text('要给「所有文件访问」权限吗？'),
              content: const Text(
                '卸载重装以后，安卓不让 App 看到以前那次存的文件，所以找不到。'
                '在接下来的系统页面里打开「所有文件访问」，回来就能找回记录。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('算了'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('去打开'),
                ),
              ],
            ),
          ) ??
          false;
      if (ok) {
        try {
          await Permission.manageExternalStorage.request();
        } catch (_) {}
        try {
          final r2 = await DlRecover.run();
          added += r2.added;
        } catch (e) {
          Oops.note('找回记录', '给了权限再找一遍，没成功', e);
        }
      }
    }
  }
  if (context.mounted) {
    toast(context, added > 0 ? '找回了 $added 条下载记录' : '下载目录里没有找到新的文件');
  }
  return added;
}
