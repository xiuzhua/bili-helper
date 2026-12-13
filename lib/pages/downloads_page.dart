import 'dart:io';

import 'package:flutter/material.dart';

import '../store.dart';
import '../widgets.dart';

/// 「已下载」：所有下好的视频 / MP3 / 封面 / 头像。
/// 点一下打开；长按进入多选，可以一起分享 / 删除
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});
  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  String _kind = ''; // '' = 全部
  final Set<String> _sel = {};
  Set<String> _missing = {}; // 文件已经不在的记录

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final miss = <String>{};
    for (final r in Store.I.dlHistory) {
      var any = false;
      for (final p in r.paths) {
        if (await File(p).exists()) {
          any = true;
          break;
        }
      }
      if (!any) miss.add(r.id);
    }
    if (mounted) setState(() => _missing = miss);
  }

  List<DlRecord> get _list =>
      Store.I.dlHistory.where((r) => _kind.isEmpty || r.kind == _kind).toList();

  List<String> _pathsOf(Iterable<DlRecord> rs) => [for (final r in rs) ...r.paths];

  List<DlRecord> get _picked => _list.where((r) => _sel.contains(r.id)).toList();

  void _tap(DlRecord r) {
    if (_sel.isNotEmpty) {
      setState(() => _sel.contains(r.id) ? _sel.remove(r.id) : _sel.add(r.id));
      return;
    }
    if (r.paths.length == 1) {
      openFile(context, r.paths.first);
    } else {
      _menu(r);
    }
  }

  void _menu(DlRecord r) {
    fileSheet(context, title: r.title, paths: r.paths, onDeleted: () => setState(() {}));
  }

  Future<void> _shareSel() => shareFiles(context, _pathsOf(_picked));

  Future<void> _deleteSel() async {
    final rs = _picked;
    if (await deleteFiles(context, _pathsOf(rs))) {
      await Store.I.removeDlRecords(rs.map((r) => r.id).toSet());
      if (mounted) setState(_sel.clear);
    }
  }

  Future<void> _cleanMissing() async {
    await Store.I.removeDlRecords(_missing);
    if (!mounted) return;
    toast(context, '已清掉 ${_missing.length} 条找不到文件的记录');
    setState(() => _missing = {});
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final list = _list;
    final selecting = _sel.isNotEmpty;
    const kinds = {
      '': '全部',
      'video': '视频',
      'mp3': 'MP3',
      'subtitle': '字幕',
      'danmaku': '弹幕',
      'cover': '封面',
      'face': '头像',
      'dynImg': '动态图',
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(selecting ? '已选 ${_sel.length} 个' : '已下载'),
        leading: selecting
            ? IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_sel.clear))
            : null,
        actions: [
          if (selecting)
            TextButton(
              onPressed: () => setState(() => _sel.addAll(list.map((r) => r.id))),
              child: const Text('全选'),
            )
          else if (_missing.isNotEmpty)
            TextButton(onPressed: _cleanMissing, child: Text('清理失效 ${_missing.length}')),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              children: [
                for (final e in kinds.entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(e.value),
                      selected: _kind == e.key,
                      onSelected: (_) => setState(() {
                        _kind = e.key;
                        _sel.clear();
                      }),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                selecting ? '点一下勾选 / 取消' : '点一下打开 · 长按多选后一起分享或删除',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.folder_off_outlined, size: 64, color: cs.outline),
                        const SizedBox(height: 12),
                        const Text(
                          '还没有下载记录\n（v0.4.0 之前下的文件不在这里，去相册 / 文件管理找）',
                          textAlign: TextAlign.center,
                          style: TextStyle(height: 1.6),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: list.length,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, indent: 16, endIndent: 16, color: cs.outlineVariant),
                    itemBuilder: (_, i) => _tile(list[i], cs),
                  ),
          ),
        ],
      ),
      bottomNavigationBar: selecting
          ? Material(
              color: cs.surfaceContainer,
              elevation: 6,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                          icon: const Icon(Icons.share_outlined),
                          label: const Text('分享'),
                          onPressed: _shareSel,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            foregroundColor: cs.error,
                          ),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('删除'),
                          onPressed: _deleteSel,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          : null,
    );
  }

  Widget _tile(DlRecord r, ColorScheme cs) {
    final on = _sel.contains(r.id);
    final gone = _missing.contains(r.id);
    final d = DateTime.fromMillisecondsSinceEpoch(r.ts);
    String two(int x) => x.toString().padLeft(2, '0');
    final when = '${d.month}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
    final isFace = r.kind == 'face';
    final thumb = httpsImg(r.cover, isFace ? '160w_160h' : '320w_200h_1c');
    return InkWell(
      onTap: () => _tap(r),
      onLongPress: () => setState(() => on ? _sel.remove(r.id) : _sel.add(r.id)),
      child: Container(
        color: on ? cs.primaryContainer.withValues(alpha: 0.5) : null,
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(isFace ? 30 : 8),
              child: SizedBox(
                width: isFace ? 60 : 96,
                height: 60,
                child: thumb.isEmpty
                    ? Container(color: cs.surfaceContainerHighest, child: const Icon(Icons.image))
                    : Image.network(
                        thumb,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(
                          color: cs.surfaceContainerHighest,
                          child: const Icon(Icons.broken_image_outlined),
                        ),
                      ),
              ),
            ),
            if (isFace) const SizedBox(width: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.3,
                      decoration: gone ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    [
                      r.kindLabel,
                      if (r.label.isNotEmpty) r.label,
                      if (r.paths.length > 1) '${r.paths.length} 个文件',
                      when,
                      if (gone) '文件已不在',
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: gone ? cs.error : null, height: 1.4),
                  ),
                ],
              ),
            ),
            if (_sel.isNotEmpty)
              Checkbox(
                value: on,
                onChanged: (_) => setState(() => on ? _sel.remove(r.id) : _sel.add(r.id)),
              )
            else
              IconButton(
                tooltip: '更多',
                icon: const Icon(Icons.more_vert),
                onPressed: () => _menu(r),
              ),
          ],
        ),
      ),
    );
  }
}
