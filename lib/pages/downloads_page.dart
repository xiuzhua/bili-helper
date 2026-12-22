import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../dl_tools.dart';
import '../store.dart';
import '../widgets.dart';
import 'assist_page.dart';
import 'recover_ui.dart';
import '../catfood.dart';
import '../adapt.dart';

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

  Future<void> _recover() async {
    final n = await recoverDownloads(context);
    if (n > 0 && mounted) {
      setState(() {});
      await _check();
    }
  }

  List<DlRecord> get _list =>
      Store.I.dlHistory.where((r) => _kind.isEmpty || r.kind == _kind).toList();

  List<String> _pathsOf(Iterable<DlRecord> rs) => [
    for (final r in rs) ...r.paths,
  ];

  List<DlRecord> get _picked =>
      _list.where((r) => _sel.contains(r.id)).toList();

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
    fileSheet(
      context,
      title: r.title,
      paths: r.paths,
      onDeleted: () => setState(() {}),
    );
  }

  /// v1.3：把下载记录导出成 CSV，用系统分享发出去 / 存起来
  Future<void> _exportCsv() async {
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/喵载下载记录.csv');
      await f.writeAsString(dlCsv(Store.I.dlHistory));
      if (mounted) await shareFiles(context, [f.path]);
    } catch (_) {}
  }

  Future<void> _shareSel() => shareFiles(context, _pathsOf(_picked));

  /// v1.3：批量重命名 / 转 MP3
  Future<void> _moreSel() async {
    final what = await showModalBottomSheet<String>(
      isScrollControlled: true,
      context: context,
      builder: (c) => SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.drive_file_rename_outline),
                title: const Text('批量重命名'),
                onTap: () => Navigator.pop(c, 'rename'),
              ),
              ListTile(
                leading: const Icon(Icons.audiotrack_outlined),
                title: const Text('转成 MP3（原文件保留）'),
                onTap: () => Navigator.pop(c, 'mp3'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || what == null) return;
    final rs = _picked;
    if (what == 'rename') {
      final ctl = TextEditingController(
        text: Store.I.str('renamePattern', '{up} - {title}'),
      );
      final go = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          title: Text('重命名 ${rs.length} 条'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: ctl, autofocus: true),
              const SizedBox(height: 8),
              const Text(
                '可用：{up} UP主 · {title} 标题 · {date} 日期 · {label} 清晰度 · {n} 序号。扩展名不变，重名会自动加 (2)。',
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
              child: const Text('改名'),
            ),
          ],
        ),
      );
      final pattern = ctl.text.trim();
      ctl.dispose();
      if (go != true || pattern.isEmpty) return;
      await Store.I.setStr('renamePattern', pattern);
      final (ok, bad) = await DlTools.rename(rs, pattern);
      if (!mounted) return;
      toast(
        context,
        bad == 0 ? '改好了 $ok 个文件' : '改好 $ok 个，$bad 个改不了（可能被占用或没有权限）',
      );
    } else {
      toast(context, '开始转 MP3，转完会出现在 MP3 里');
      final (ok, bad) = await DlTools.toMp3(rs);
      if (!mounted) return;
      toast(
        context,
        ok == 0 && bad == 0
            ? '选中的里面没有视频'
            : '转好 $ok 个${bad > 0 ? '，$bad 个失败' : ''}',
      );
    }
    if (mounted) setState(_sel.clear);
  }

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
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(_sel.clear),
              )
            : null,
        actions: [
          if (selecting)
            TextButton(
              onPressed: () =>
                  setState(() => _sel.addAll(list.map((r) => r.id))),
              child: const Text('全选'),
            )
          else if (_missing.isNotEmpty)
            TextButton(
              onPressed: _cleanMissing,
              child: Text('清理失效 ${_missing.length}'),
            ),
          if (!selecting && list.isNotEmpty)
            IconButton(
              tooltip: '按意思搜',
              icon: const Icon(Icons.search_rounded),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const LocalSearchPage()),
              ),
            ),
          if (!selecting)
            IconButton(
              tooltip: '从下载目录找回记录（重装后用）',
              icon: const Icon(Icons.manage_search),
              onPressed: _recover,
            ),
          if (!selecting && list.isNotEmpty)
            IconButton(
              tooltip: '导出成表格（CSV）',
              icon: const Icon(Icons.table_view_outlined),
              onPressed: _exportCsv,
            ),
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
                selecting ? '点一下勾选 / 取消' : '点一下打开 · 长按多选后一起分享、改名、转 MP3 或删除',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: list.isEmpty
                ? CenterScroll(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!CatFood.on) ...[
                          Icon(
                            Icons.folder_off_outlined,
                            size: 64,
                            color: cs.outline,
                          ),
                          const SizedBox(height: 12),
                        ],
                        const CatText(
                          '还没有下载记录\n重装过 App 的话，文件可能还在下载目录里',
                          textAlign: TextAlign.center,
                          style: TextStyle(height: 1.6),
                          sticker: 'download',
                        ),
                        const SizedBox(height: 12),
                        FilledButton.tonalIcon(
                          onPressed: _recover,
                          icon: const Icon(Icons.manage_search),
                          label: const Text('从下载目录找回记录'),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    // 勾选时下面有操作条，它自己会避开导航条
                    padding: selecting
                        ? const EdgeInsets.only(bottom: 16)
                        : padSafe(context, const EdgeInsets.only(bottom: 16)),
                    itemCount: list.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: cs.outlineVariant,
                    ),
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
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          icon: const Icon(Icons.share_outlined),
                          label: const Text('分享'),
                          onPressed: _shareSel,
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.outlined(
                        tooltip: '重命名 / 转 MP3',
                        icon: const Icon(Icons.more_horiz),
                        onPressed: _moreSel,
                      ),
                      const SizedBox(width: 8),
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
      onLongPress: () =>
          setState(() => on ? _sel.remove(r.id) : _sel.add(r.id)),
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
                    ? Container(
                        color: cs.surfaceContainerHighest,
                        child: const Icon(Icons.image),
                      )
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
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: gone ? cs.error : null,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
            if (_sel.isNotEmpty)
              Checkbox(
                value: on,
                onChanged: (_) =>
                    setState(() => on ? _sel.remove(r.id) : _sel.add(r.id)),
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
