// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../batch.dart';
import '../cache_merge.dart';
import '../plat.dart';
import '../store.dart';
import '../adapt.dart';
import '../ui.dart';

/// v1.4.0：把 B站 App 的缓存（自己选的文件夹 / 文件）合成 mp4
class CachePage extends StatefulWidget {
  const CachePage({super.key});
  @override
  State<CachePage> createState() => _CachePageState();
}

class _CachePageState extends State<CachePage> {
  final _merger = CacheMerger();
  final Map<String, CacheSrc> _basket = {}; // 选择器挑的文件，按文件名
  List<CachePlan> _plans = [];
  final Set<int> _picked = {};
  final Map<int, String> _msg = {};
  bool _busy = false;
  bool _dm = true;
  String _info = '';

  @override
  void dispose() {
    _merger.cancel();
    super.dispose();
  }

  void _toast(String s) {
    if (!mounted) return; // v1.5.1：选文件夹时退出了这页
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _use(List<CacheSrc> files, String from) async {
    final metas = await readMetas(files);
    final plans = planCache(files, metas);
    if (!mounted) return;
    setState(() {
      _plans = plans;
      _picked
        ..clear()
        ..addAll(List.generate(plans.length, (i) => i));
      _msg.clear();
      _info = plans.isEmpty
          ? '$from里没找到能合成的视频（要有 video.m4s + audio.m4s、.blv，或电脑版的 m4s）'
          : '$from里找到 ${plans.length} 个视频';
    });
  }

  /// 安卓 11 起，缓存这类文件要「所有文件访问」才读得到。先说清楚再跳设置页；返回 true = 刚给了权限
  Future<bool> _askAllFiles() async {
    if (Plat.desktop || Plat.ios || !mounted) return false;
    try {
      final st = await Permission.manageExternalStorage.status;
      // restricted：安卓 10 及以下没有这个权限
      if (st.isGranted || st.isRestricted || !mounted) return false;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          title: const Text('没读到文件'),
          content: const Text(
            '安卓 11 起，读缓存文件夹要打开「所有文件访问」。去设置里打开后回来，会自动再找一遍。\n'
            '不想给也行，改用「选文件」。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('不了'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('去打开'),
            ),
          ],
        ),
      );
      if (ok != true) return false;
      return (await Permission.manageExternalStorage.request()).isGranted;
    } catch (_) {
      return false;
    }
  }

  Future<void> _pickDir() async {
    if (!Plat.desktop && !Plat.ios) {
      try {
        if (!(await Permission.storage.isGranted))
          await Permission.storage.request();
      } catch (_) {}
    }
    // ignore: deprecated_member_use
    final raw = await FilePicker.getDirectoryPath(dialogTitle: '选 B站 缓存文件夹');
    if (raw == null || raw.isEmpty || !mounted) return;
    final dir = Plat.norm(raw); // v1.4：电脑上把手机缓存文件夹拷过来，直接选
    if (dir.startsWith('content://')) {
      _toast('这个位置拿不到真实路径，换成手机内部存储里的文件夹，或用「选文件」');
      return;
    }
    setState(() => _info = '正在找…');
    var files = await scanCacheDir(dir);
    if (files.isEmpty && await _askAllFiles()) files = await scanCacheDir(dir);
    if (files.isEmpty) {
      if (!mounted) return;
      setState(
        () => _info = '这个文件夹读不到文件。安卓 11 起系统不让直接读别的 App 拷出来的文件，可以改用「选文件」',
      );
      return;
    }
    _basket.clear();
    await _use(files, '文件夹');
  }

  Future<void> _pickFiles() async {
    final fs = await FilePicker.pickFiles(dialogTitle: '选缓存里的文件（可多选）');
    if (fs.isEmpty || !mounted) return;
    for (final f in fs) {
      final uri = f.uri;
      _basket[f.name] = CacheSrc(
        rel: f.name,
        size: f.lengthSync() ?? 0,
        path: f.path == null ? null : Plat.norm(f.path!),
        uri: uri.scheme == 'content' ? uri.toString() : null,
        open: f.readAsByteStream,
      );
    }
    await _use(_basket.values.toList(), '选的文件');
  }

  Future<void> _merge() async {
    if (_busy || _picked.isEmpty) return;
    setState(() => _busy = true);
    var ok = 0;
    for (final i in _picked.toList()..sort()) {
      if (!mounted) break;
      final p = _plans[i];
      setState(() => _msg[i] = '开始…');
      try {
        final path = await _merger.merge(
          p,
          danmaku: _dm,
          onMsg: (m) {
            if (mounted) setState(() => _msg[i] = m);
          },
        );
        ok++;
        final where = await Batch.prettyDir(path);
        final note = _merger.lastNote;
        if (mounted)
          setState(() => _msg[i] = '✓ $where${note.isEmpty ? '' : '\n$note'}');
      } on StateError catch (e) {
        if (mounted) setState(() => _msg[i] = '✗ ${e.message}');
        if (e.message == '已取消') break;
      } catch (e) {
        if (mounted) setState(() => _msg[i] = '✗ $e');
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    _toast('合成好 $ok 个');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: HueBar(
        (z) => z.down,
        title: const Text('合并 B站 缓存'),
        actions: [
          if (_busy)
            TextButton(onPressed: _merger.cancel, child: const Text('停止')),
        ],
      ),
      body: ListView(
        padding: padWide(context, const EdgeInsets.only(bottom: 24)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              Plat.ios
                  ? 'iPhone 上拿不到 B站 App 自己的缓存（系统不让 App 互相看文件）。\n'
                        '电脑客户端或安卓手机的缓存可以：先拷到「文件」App 里，再点「选文件」，'
                        '把同一个视频的 video.m4s、audio.m4s（和 entry.json）一起挑上，合成普通 mp4。'
                  : '在 B站 App 里缓存好的视频，可以在这里合成普通 mp4。\n'
                        '安卓 10 及以下：直接选「Android/data/tv.danmaku.bili/download」。\n'
                        '安卓 11 起系统不让 App 读那里，先用电脑或文件管理器把整个文件夹拷出来，再选拷出来的文件夹；读不到就用「选文件」，'
                        '把 video.m4s、audio.m4s（和 entry.json）一起挑上。电脑客户端的缓存也能合。',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                // iPhone 上选了文件夹也读不了里面的东西
                if (!Plat.ios)
                  FilledButton.icon(
                    onPressed: _busy ? null : _pickDir,
                    icon: const Icon(Icons.folder_open),
                    label: const Text('选文件夹'),
                  ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _pickFiles,
                  icon: const Icon(Icons.file_open_outlined),
                  label: Text(
                    _basket.isEmpty ? '选文件' : '再加文件（已有 ${_basket.length}）',
                  ),
                ),
                if (_basket.isNotEmpty && !_busy)
                  TextButton(
                    onPressed: () => setState(() {
                      _basket.clear();
                      _plans = [];
                      _picked.clear();
                      _info = '';
                    }),
                    child: const Text('清空'),
                  ),
              ],
            ),
          ),
          if (_info.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(_info),
            ),
          if (_plans.isNotEmpty) ...[
            SwitchListTile(
              title: const Text('有弹幕就一起转成字幕'),
              subtitle: const Text('同名 .ass 放在视频旁边'),
              value: _dm,
              onChanged: _busy ? null : (v) => setState(() => _dm = v),
            ),
            for (var i = 0; i < _plans.length; i++)
              CheckboxListTile(
                value: _picked.contains(i),
                onChanged: _busy
                    ? null
                    : (v) => setState(
                        () => v == true ? _picked.add(i) : _picked.remove(i),
                      ),
                title: Text(
                  _plans[i].fileName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  _msg[i] ??
                      [
                        if (_plans[i].group.isNotEmpty && Store.I.dlGroupDirs)
                          '放进「${_plans[i].group}」',
                        if (_plans[i].audio == null && _plans[i].blv.isEmpty)
                          '没找到音频，只合画面',
                        if (_plans[i].blv.isNotEmpty)
                          '老格式 ${_plans[i].blv.length} 段',
                      ].join(' · '),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                onPressed: _busy || _picked.isEmpty ? null : _merge,
                child: Text(_busy ? '合成中…' : '合成选中的 ${_picked.length} 个'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
