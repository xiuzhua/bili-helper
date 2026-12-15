import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../backup.dart';
import '../plat.dart';
import '../widgets.dart';
import 'lan_page.dart';

/// v1.3.0：设置备份与恢复（文件 / WebDAV）
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final _url = TextEditingController(text: Backup.davUrl);
  final _user = TextEditingController(text: Backup.davUser);
  final _pass = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String> Function() job) async {
    setState(() => _busy = true);
    try {
      final m = await job();
      if (mounted && m.isNotEmpty) toast(context, m);
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, '没成功：$e');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<bool> _confirmRestore() async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('用备份覆盖现在的设置？'),
          content: const Text('备份里有的设置会替换现在的；登录、AI Key 不受影响。恢复后重开一次 App 全部生效。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('恢复'),
            ),
          ],
        ),
      ) ??
      false;

  Future<String> _toFile() async {
    final uri = await FilePicker.saveFile(
      dialogTitle: '把设置备份存到哪',
      fileName: Backup.fileName,
      bytes: Backup.exportBytes(),
      mimeType: 'application/json',
    );
    if (uri == null) return '';
    // v1.4 电脑版：有的版本只给路径不写文件，没写就自己写
    if (Plat.desktop) {
      final f = File(uri.scheme == 'file' ? uri.toFilePath() : uri.toString());
      if (!await f.exists() || await f.length() == 0)
        await f.writeAsBytes(Backup.exportBytes());
    }
    return '已导出';
  }

  Future<String> _fromFile() async {
    final fs = await FilePicker.pickFiles(dialogTitle: '选设置备份（.json）');
    if (fs.isEmpty || !await _confirmRestore()) return '';
    final n = await Backup.importText(
      utf8.decode(await fs.first.readAsBytes()),
    );
    return '恢复了 $n 项设置，重开 App 全部生效';
  }

  Future<void> _saveDav() => Backup.saveDav(_url.text, _user.text, _pass.text);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('备份与恢复')),
      body: AbsorbPointer(
        absorbing: _busy,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (_busy) const LinearProgressIndicator(),
            Text(
              '备份的是设置：画质、目录、主题、屏蔽词、订阅的 UP、AI 模型地址这些。\n'
              '不会备份登录信息、AI 的 Key、WebDAV 密码、插件的请求头、日志和下载记录。',
              style: TextStyle(color: cs.onSurfaceVariant, height: 1.5),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.upload_file_outlined),
                    title: const Text('导出到文件'),
                    subtitle: const Text('存一个 .json，换手机后导回去'),
                    onTap: () => _run(_toFile),
                  ),
                  ListTile(
                    leading: const Icon(Icons.restore_page_outlined),
                    title: const Text('从文件恢复'),
                    onTap: () => _run(_fromFile),
                  ),
                  ListTile(
                    leading: const Icon(Icons.wifi_tethering),
                    title: const Text('局域网同步 / 接着看'),
                    subtitle: const Text('手机和电脑在同一个 Wi-Fi 下互传设置，接着看对方在看的视频'),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const LanPage()),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'WebDAV（可选，比如坚果云、Nextcloud）',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _url,
              decoration: const InputDecoration(
                labelText: '地址（文件夹）',
                hintText: 'https://dav.jianguoyun.com/dav/bili',
              ),
            ),
            TextField(
              controller: _user,
              decoration: const InputDecoration(labelText: '账号'),
            ),
            TextField(
              controller: _pass,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: '密码 / 应用密码',
                helperText: '留空 = 用上次存的；密码加密存在本机，不进备份',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.cloud_upload_outlined),
                    label: const Text('上传备份'),
                    onPressed: () => _run(() async {
                      await _saveDav();
                      await Backup.davUpload();
                      return '已上传到 WebDAV';
                    }),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: const Text('从 WebDAV 恢复'),
                    onPressed: () => _run(() async {
                      await _saveDav();
                      if (!await _confirmRestore()) return '';
                      final n = await Backup.davRestore();
                      return '恢复了 $n 项设置，重开 App 全部生效';
                    }),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
