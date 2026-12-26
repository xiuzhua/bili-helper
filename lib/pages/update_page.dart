// v1.5：检查更新的界面。设置首页的「检查更新」、打开 App 时一天一次的自动检查都走这里。
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../md_view.dart';
import '../native.dart';
import '../plat.dart';
import '../updater.dart';
import '../version.dart';
import '../widgets.dart';
import 'study_page.dart' show errText;
import '../adapt.dart';
import '../ui.dart';

/// 打开 App 时调：今天还没看过就悄悄看一眼，有新版才弹
Future<void> autoCheckUpdate(BuildContext context) async {
  if (!Updater.I.dueToday()) return;
  final (info, _) = await Updater.I.check();
  if (info == null || !context.mounted) return;
  await showUpdateDialog(context, info);
}

/// 有新版：看更新说明，下载并安装 / 以后再说 / 跳过这个版本
Future<void> showUpdateDialog(BuildContext context, UpdateInfo info) async {
  final a = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('喵载有新版 ${info.version}'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '现在是 $appVersion。下载走镜像，装之前会核对文件校验值；最后那下「安装」要你自己点。',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              if (info.notes.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                MdView(info.notes, fontSize: 13.5),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, 'skip'),
          child: const Text('跳过这个版本'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('以后再说'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, 'go'),
          child: Text(Plat.desktop ? '去下载' : '下载并安装'),
        ),
      ],
    ),
  );
  if (a == 'skip') {
    await Updater.skip(info.version);
    return;
  }
  if (a != 'go' || !context.mounted) return;
  if (Plat.desktop) {
    final u = Updater.I.winUrl(info);
    if (u == null) {
      toast(context, '这个版本没有电脑版');
      return;
    }
    final e = await Native.openLink(u);
    if (e != null && context.mounted) toast(context, '打不开浏览器：$e');
    return;
  }
  await _downloadAndInstall(context, info);
}

Future<void> _downloadAndInstall(BuildContext context, UpdateInfo info) async {
  final p = ValueNotifier<double>(0);
  final cancel = CancelToken();
  var open = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('在下载新版'),
      content: ValueListenableBuilder<double>(
        valueListenable: p,
        builder: (c, v, _) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(value: v <= 0 ? null : v),
            const SizedBox(height: 8),
            Text(v <= 0 ? '连接镜像…' : '${(v * 100).round()}%'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            cancel.cancel();
            open = false;
            Navigator.pop(ctx);
          },
          child: const Text('取消'),
        ),
      ],
    ),
  ).then((_) => open = false);
  try {
    final path = await Updater.I.downloadApk(
      info,
      cancel: cancel,
      onProgress: (v) => p.value = v,
    );
    if (open && context.mounted)
      Navigator.of(context, rootNavigator: true).pop();
    final e = await Native.open(path);
    if (e != null && context.mounted) {
      toast(context, '打不开安装界面：$e（可能要在系统设置里允许喵载「安装未知应用」）');
    }
  } catch (e) {
    if (cancel.isCancelled) return;
    if (open && context.mounted)
      Navigator.of(context, rootNavigator: true).pop();
    if (context.mounted) toast(context, errText(e));
  } finally {
    p.dispose();
  }
}

/// 设置首页里的一行
class UpdateTile extends StatelessWidget {
  const UpdateTile({super.key});
  @override
  Widget build(BuildContext context) => ListTile(
    leading: MzIcon(
      Icons.system_update_rounded,
      hue: context.mz.down,
      size: 38,
    ),
    title: const Text('检查更新'),
    subtitle: Text('现在是 $appVersion · 走 GitHub 镜像'),
    trailing: Icon(
      Icons.chevron_right_rounded,
      size: 20,
      color: Theme.of(context).colorScheme.outline,
    ),
    onTap: () => Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const UpdatePage()),
    ),
  );
}

class UpdatePage extends StatefulWidget {
  const UpdatePage({super.key});
  @override
  State<UpdatePage> createState() => _UpdatePageState();
}

class _UpdatePageState extends State<UpdatePage> {
  bool _busy = false;
  String _msg = '';

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _msg = '';
    });
    final (info, err) = await Updater.I.check(force: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = info != null
          ? '有新版 ${info.version}'
          : err.isEmpty
          ? '已经是最新版了 ✓'
          : '查不到：$err。可能镜像都不通，过一会儿再试，或者换个镜像';
    });
    if (info != null) await showUpdateDialog(context, info);
  }

  Future<void> _editMirrors() async {
    final c = TextEditingController(text: Updater.mirrors.join('\n'));
    final t = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('镜像地址'),
        content: TextField(
          controller: c,
          maxLines: 6,
          decoration: const InputDecoration(
            helperText: '一行一个，从上往下试。格式像 https://ghfast.top/\n清空就恢复默认',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    c.dispose();
    if (t == null) return;
    await Updater.setMirrors(t.split('\n'));
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: HueBar((z) => z.data, title: const Text('检查更新')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.fromLTRB(12, 8, 12, 32)),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '现在是 v$appVersion',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    icon: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                    label: const Text('现在检查'),
                    onPressed: _busy ? null : _check,
                  ),
                  if (_msg.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(_msg),
                  ],
                ],
              ),
            ),
          ),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('打开 App 时自动检查'),
                  subtitle: const Text('一天最多看一次，有新版才提示'),
                  value: Updater.auto,
                  onChanged: (v) async {
                    await Updater.setAuto(v);
                    setState(() {});
                  },
                ),
                ListTile(
                  title: const Text('镜像'),
                  subtitle: Text(Updater.mirrors.join('\n')),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: _editMirrors,
                ),
                if (Updater.skipped.isNotEmpty)
                  ListTile(
                    title: Text('跳过了 ${Updater.skipped}'),
                    trailing: TextButton(
                      onPressed: () async {
                        await Updater.skip('');
                        setState(() {});
                      },
                      child: const Text('不跳过了'),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '检查和下载都走第三方的 GitHub 镜像，不直连 GitHub。请求里不带账号、Cookie 和设备信息；'
              'GitHub 只会给安装包记一个下载次数。下好的安装包会先核对 Release 里写的 SHA-256，'
              '对不上就删掉；签名不是同一个的安装包，安卓本来也装不上。',
              style: TextStyle(
                color: cs.onSurfaceVariant,
                fontSize: 12.5,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
