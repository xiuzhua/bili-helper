import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../api.dart' show friendly;
import '../dl_tools.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'assist_page.dart';
import 'recover_ui.dart';
import '../adapt.dart';
import '../desk_keys.dart';
import '../plat.dart';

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
    } catch (e) {
      if (mounted) toast(context, '分享没成功：${friendly(e)}');
    }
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
              if (_pathsOf(_picked).any(canSaveToPhotos))
                ListTile(
                  leading: const Icon(Icons.add_photo_alternate_outlined),
                  title: const Text('存到相册'),
                  onTap: () => Navigator.pop(c, 'photos'),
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
    if (what == 'photos') {
      await savePhotos(context, _pathsOf(rs));
    } else if (what == 'rename') {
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

  bool _has(String kind) => Store.I.dlHistory.any((r) => r.kind == kind);

  /// 每一类的图标和颜色
  static (IconData, Hue) _look(BuildContext c, String kind) => switch (kind) {
    'video' => (Icons.movie_rounded, c.mz.find),
    'mp3' => (Icons.music_note_rounded, c.mz.music),
    'subtitle' => (Icons.subtitles_rounded, c.mz.study),
    'danmaku' => (Icons.notes_rounded, c.mz.ai),
    'cover' || 'dynImg' => (Icons.image_rounded, c.mz.data),
    _ => (Icons.person_rounded, c.mz.down),
  };

  static String _day(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    final n = DateTime.now();
    final gap = DateTime(
      n.year,
      n.month,
      n.day,
    ).difference(DateTime(d.year, d.month, d.day)).inDays;
    if (gap <= 0) return '今天';
    if (gap == 1) return '昨天';
    if (gap < 7) return '这一周';
    return d.year == n.year ? '${d.month} 月' : '${d.year} 年 ${d.month} 月';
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
    // 电脑大窗口：排成两三列，两边留一点白
    final cols = wideCols(context, 560);
    // 一行一行切好：换了一天就另起一行，那行带上日期
    final rows = <(String, List<DlRecord>)>[];
    var last = '';
    for (final r in list) {
      final day = _day(r.ts);
      if (rows.isNotEmpty && day == last && rows.last.$2.length < cols) {
        rows.last.$2.add(r);
      } else {
        rows.add((day == last ? '' : day, [r]));
      }
      last = day;
    }
    final side = wideSide(context, cols > 1 ? 1720 : 1040);
    return Scaffold(
      appBar: HueBar(
        (z) => z.down,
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
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 筛选也压在标题栏那块颜色上
          Container(
            color: headTone(context, context.mz.down).bg,
            height: tallFor(context, 56),
            padding: const EdgeInsets.only(bottom: 6),
            child: HDrag(
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.fromLTRB(16 + side, 6, 8 + side, 6),
                children: [
                  for (final e in kinds.entries)
                    if (e.key.isEmpty || _kind == e.key || _has(e.key))
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Center(
                          child: MzChip(
                            e.key.isEmpty
                                ? '${e.value} ${Store.I.dlHistory.length}'
                                : e.value,
                            icon: e.key.isEmpty
                                ? null
                                : _look(context, e.key).$1,
                            hue: _look(context, e.key).$2,
                            on: _kind == e.key,
                            onTap: () => setState(() {
                              _kind = e.key;
                              _sel.clear();
                            }),
                          ),
                        ),
                      ),
                ],
              ),
            ),
          ),
          if (list.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(20 + side, 10, 20 + side, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  selecting
                      ? '点一下勾选 / 取消'
                      : Plat.words('点一下打开 · 长按多选后一起分享、改名、转 MP3 或删除'),
                  style: Ty.sub(context),
                ),
              ),
            ),
          Expanded(
            child: list.isEmpty
                ? CenterScroll(
                    child: MzEmpty(
                      icon: Icons.folder_off_outlined,
                      sticker: 'download',
                      hue: context.mz.down,
                      title: _kind.isEmpty ? '还没有下载记录' : '这一类还没有',
                      sub: Plat.ios
                          ? '下好的都在「文件」App 的喵载文件夹里。删掉喵载，它们也会一起没了'
                          : '重装过 App 的话，文件可能还在下载目录里',
                      action: '从下载目录找回记录',
                      actionIcon: Icons.manage_search_rounded,
                      onAction: _recover,
                    ),
                  )
                : ListView.builder(
                    // 勾选时下面有操作条，它自己会避开导航条
                    padding: selecting
                        ? EdgeInsets.fromLTRB(side, 0, side, 16)
                        : padWide(
                            context,
                            const EdgeInsets.only(bottom: 16),
                            max: cols > 1 ? 1720 : 1040,
                          ),
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final (day, items) = rows[i];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (day.isNotEmpty)
                            Padding(
                              padding: EdgeInsets.fromLTRB(
                                20,
                                i == 0 ? 8 : 18,
                                20,
                                6,
                              ),
                              child: Text(day, style: Ty.section(context)),
                            ),
                          if (cols == 1)
                            _tile(items.first, cs)
                          else
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (var k = 0; k < cols; k++)
                                  Expanded(
                                    child: k < items.length
                                        ? _tile(items[k], cs)
                                        : const SizedBox.shrink(),
                                  ),
                              ],
                            ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
      bottomNavigationBar: selecting
          ? Material(
              color: context.mz.card,
              shape: Border(top: BorderSide(color: context.mz.edge)),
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
                        tooltip: Plat.ios ? '存到相册 / 重命名 / 转 MP3' : '重命名 / 转 MP3',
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
    final (icon, hue) = _look(context, r.kind);
    final blank = ColoredBox(
      color: hue.soft,
      child: Icon(icon, size: 26, color: hue.base),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Material(
        color: on ? context.mz.find.soft : Colors.transparent,
        borderRadius: BorderRadius.circular(Rd.l),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _tap(r),
          onSecondaryTap: () =>
              setState(() => on ? _sel.remove(r.id) : _sel.add(r.id)),
          onLongPress: () =>
              setState(() => on ? _sel.remove(r.id) : _sel.add(r.id)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 2, 8),
            child: Row(
              children: [
                SizedBox(
                  width: 104,
                  height: 66,
                  child: Center(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(isFace ? 33 : 14),
                          child: SizedBox(
                            width: isFace ? 66 : 104,
                            height: 66,
                            child: Opacity(
                              opacity: gone ? 0.4 : 1,
                              child: thumb.isEmpty
                                  ? blank
                                  : Image.network(
                                      thumb,
                                      fit: BoxFit.cover,
                                      cacheWidth: 320,
                                      errorBuilder: (_, _, _) => blank,
                                    ),
                            ),
                          ),
                        ),
                        // 类型角标
                        Positioned(
                          right: -3,
                          bottom: -3,
                          child: Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: hue.base,
                              border: Border.all(
                                color: Theme.of(
                                  context,
                                ).scaffoldBackgroundColor,
                                width: 2,
                              ),
                            ),
                            child: Icon(icon, size: 12, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Ty.row(context).copyWith(
                          decoration: gone ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      const SizedBox(height: 4),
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
                        style: Ty.sub(context, color: gone ? cs.error : null),
                      ),
                    ],
                  ),
                ),
                if (_sel.isNotEmpty)
                  Checkbox(
                    value: on,
                    shape: const CircleBorder(),
                    onChanged: (_) =>
                        setState(() => on ? _sel.remove(r.id) : _sel.add(r.id)),
                  )
                else
                  IconButton(
                    tooltip: '更多',
                    icon: const Icon(Icons.more_vert_rounded),
                    onPressed: () => _menu(r),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
