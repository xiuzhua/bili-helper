import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../store.dart';
import '../widgets.dart';

/// 发法的文字说明
String atGroupLabel(int group, int people) {
  if (group <= 0 || group >= people) return '合并成一条，@ 全部 $people 人';
  if (group == 1) return '每人单独一条（$people 条）';
  return '每 $group 人一条（${(people + group - 1) ~/ group} 条）';
}

/// 关注列表缓存：一次会话里只拉一次
class FollowCache {
  static List<UpInfo>? _list;
  static Future<List<UpInfo>> get(int myMid, {bool force = false}) async {
    final l = _list;
    if (l != null && !force) return l;
    return _list = await BiliApi.I.followings(myMid);
  }
}

/// 管理 @ 名单：新建 / 编辑 / 删除
class AtListsPage extends StatefulWidget {
  final int myMid;
  const AtListsPage({super.key, required this.myMid});
  @override
  State<AtListsPage> createState() => _AtListsPageState();
}

class _AtListsPageState extends State<AtListsPage> {
  List<AtList> _lists = Store.I.atLists;

  Future<void> _edit([int? index]) async {
    final r = await Navigator.push<AtList>(
      context,
      MaterialPageRoute(
        builder: (_) => AtListEditPage(
          myMid: widget.myMid,
          initial: index == null ? null : _lists[index],
        ),
      ),
    );
    if (r == null) return;
    final l = List.of(_lists);
    index == null ? l.add(r) : l[index] = r;
    await Store.I.setAtLists(l);
    if (mounted) setState(() => _lists = l);
  }

  Future<void> _delete(int i) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除名单？'),
        content: Text('「${_lists[i].name}」会被删掉（不影响关注）。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('算了'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final l = List.of(_lists)..removeAt(i);
    await Store.I.setAtLists(l);
    if (mounted) setState(() => _lists = l);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final st = Store.I;
    return Scaffold(
      appBar: AppBar(title: const Text('@ 名单')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          Text(
            '把常 @ 的人存成名单。以后在视频列表里多选视频 → 点「@ 名单」→ 点名单，就发出去了。',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(height: 1.5),
          ),
          const SizedBox(height: 8),
          Card(
            margin: EdgeInsets.zero,
            child: SwitchListTile(
              title: const Text('点名单直接发，不再确认'),
              subtitle: const Text('一次 20 条以内才免确认，再多还是会问一下'),
              value: st.atSkipConfirm,
              onChanged: (v) => setState(() => st.atSkipConfirm = v),
            ),
          ),
          const SizedBox(height: 16),
          if (_lists.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 40),
              child: Column(
                children: [
                  Icon(Icons.group_add_outlined, size: 64, color: cs.outline),
                  const SizedBox(height: 12),
                  const Text('还没有名单，点右下角新建'),
                ],
              ),
            ),
          for (var i = 0; i < _lists.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AtListCard(
                list: _lists[i],
                onTap: () => _edit(i),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) => v == 'edit' ? _edit(i) : _delete(i),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('编辑')),
                    PopupMenuItem(value: 'del', child: Text('删除')),
                  ],
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('新建名单'),
        onPressed: () => _edit(),
      ),
    );
  }
}

/// 名单卡片：名字 + 头像串 + 发法
class AtListCard extends StatelessWidget {
  final AtList list;
  final VoidCallback onTap;
  final Widget? trailing;
  final String? extra;
  const AtListCard({
    super.key,
    required this.list,
    required this.onTap,
    this.trailing,
    this.extra,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ups = list.ups;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      list.name.isEmpty ? '未命名名单' : list.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 32,
                      child: Stack(
                        children: [
                          for (var i = 0; i < ups.length && i < 8; i++)
                            Positioned(
                              left: i * 22.0,
                              child: Container(
                                padding: const EdgeInsets.all(1.5),
                                decoration: BoxDecoration(
                                  color: cs.surface,
                                  shape: BoxShape.circle,
                                ),
                                child: Avatar(ups[i].face, r: 14.5),
                              ),
                            ),
                          if (ups.length > 8)
                            Positioned(
                              left: 8 * 22.0 + 6,
                              top: 7,
                              child: Text(
                                '+${ups.length - 8}',
                                style: TextStyle(
                                  color: cs.outline,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      [
                        '${ups.length} 人',
                        atGroupLabel(list.group, ups.length),
                        ?extra,
                      ].join(' · '),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (list.text.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '「${list.text.trim().split('\n').first}」'
                        '${list.text.trim().split('\n').length > 1 ? ' 等 ${list.text.trim().split('\n').length} 句随机' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: cs.outline),
                      ),
                    ],
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// 新建 / 编辑名单。[forSend] = 从视频页进来临时选人：底部按钮变成「发送」，可勾选顺便保存
class AtListEditPage extends StatefulWidget {
  final int myMid;
  final AtList? initial;
  final bool forSend;
  final int videoCount;
  const AtListEditPage({
    super.key,
    required this.myMid,
    this.initial,
    this.forSend = false,
    this.videoCount = 0,
  });
  @override
  State<AtListEditPage> createState() => _AtListEditPageState();
}

class _AtListEditPageState extends State<AtListEditPage> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _text = TextEditingController(
    text: widget.initial?.text ?? (widget.forSend ? Store.I.atTemplate : ''),
  );
  // 选中的人按选的顺序排（决定分组）
  late final Map<int, UpInfo> _picked = {
    for (final u in widget.initial?.ups ?? <UpInfo>[]) u.mid: u,
  };
  late int _mode = switch (widget.initial?.group ?? 0) {
    <= 0 => 0,
    1 => 1,
    _ => 2,
  };
  late int _n = (widget.initial?.group ?? 0) >= 2 ? widget.initial!.group : 3;
  bool _save = false;
  List<UpInfo> _all = [];
  bool _loading = true;
  String _err = '';
  String _filter = '';

  int get _group => switch (_mode) {
    0 => 0,
    1 => 1,
    _ => _n,
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      _all = await FollowCache.get(widget.myMid, force: force);
      // 名单里的人如果改了名 / 换了头像，用最新的（@ 要用现在的名字才认）
      final fresh = {for (final u in _all) u.mid: u};
      for (final mid in _picked.keys.toList()) {
        final f = fresh[mid];
        if (f != null) _picked[mid] = f;
      }
    } catch (e) {
      _err = '拉关注列表失败：$e';
      _all = Store.I.selectedUps;
    }
    if (mounted) setState(() => _loading = false);
  }

  AtList _result() => AtList(
    name: _name.text.trim().isEmpty
        ? '名单 ${_picked.length} 人'
        : _name.text.trim(),
    ups: _picked.values.toList(),
    group: _group,
    text: _text.text.trim(),
  );

  Future<void> _done() async {
    if (_picked.isEmpty) return;
    final r = _result();
    if (widget.forSend && _save) {
      await Store.I.setAtLists([...Store.I.atLists, r]);
    }
    if (mounted) Navigator.pop(context, r);
  }

  Future<void> _pickFromList() async {
    final lists = Store.I.atLists;
    if (lists.isEmpty) {
      toast(context, '还没有保存的名单');
      return;
    }
    final l = await showModalBottomSheet<AtList>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final l in lists)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 4,
                ),
                title: Text(l.name),
                subtitle: Text('${l.ups.length} 人'),
                onTap: () => Navigator.pop(ctx, l),
              ),
          ],
        ),
      ),
    );
    if (l == null) return;
    setState(() {
      for (final u in l.ups) {
        _picked[u.mid] = u;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final shown = _filter.isEmpty
        ? _all
        : _all
              .where(
                (u) => u.name.toLowerCase().contains(_filter.toLowerCase()),
              )
              .toList();
    final people = _picked.length;
    final total = widget.forSend
        ? Batch.atCount(widget.videoCount, people, _group)
        : 0;
    final title = widget.forSend
        ? '选要 @ 的人（${widget.videoCount} 个视频）'
        : (widget.initial == null ? '新建名单' : '编辑名单');
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (!_loading)
            IconButton(
              tooltip: '重新拉关注列表',
              icon: const Icon(Icons.refresh),
              onPressed: () => _load(force: true),
            ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            sliver: SliverList.list(
              children: [
                if (!widget.forSend) ...[
                  TextField(
                    controller: _name,
                    decoration: const InputDecoration(
                      labelText: '名单名字（比如：抽象群友）',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: _text,
                  maxLines: 5,
                  minLines: 2,
                  decoration: const InputDecoration(
                    labelText: '评论内容（可留空，只发 @）',
                    helperText: '写好几行的话，每条评论随机挑一行，不容易被判刷屏',
                    helperMaxLines: 2,
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 16),
                Text('怎么发', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('合并一条')),
                    ButtonSegment(value: 1, label: Text('每人一条')),
                    ButtonSegment(value: 2, label: Text('每 N 人')),
                  ],
                  selected: {_mode},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _mode = s.first),
                ),
                if (_mode == 2)
                  Row(
                    children: [
                      const Text('每条 @'),
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline),
                        onPressed: _n > 2 ? () => setState(() => _n--) : null,
                      ),
                      Text(
                        '$_n',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      IconButton(
                        icon: const Icon(Icons.add_circle_outline),
                        onPressed: _n < 20 ? () => setState(() => _n++) : null,
                      ),
                      const Text('人'),
                    ],
                  ),
                const SizedBox(height: 8),
                Text(
                  people == 0
                      ? '先在下面勾选要 @ 的人（不限人数）'
                      : [
                          atGroupLabel(_group, people),
                          if (widget.forSend) '一共 $total 条评论',
                        ].join('，'),
                  style: TextStyle(color: cs.primary),
                ),
                if (_group == 0 && people > 10)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '一条评论 @ 太多人，B站 可能只认前几个或者直接吞评，建议选「每 N 人」',
                      style: TextStyle(color: cs.error, fontSize: 12),
                    ),
                  ),
                if (widget.forSend)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _save,
                    onChanged: (v) => setState(() => _save = v == true),
                    title: const Text('顺便存成名单，下次直接点'),
                  ),
                const SizedBox(height: 8),
                if (people > 0) ...[
                  Row(
                    children: [
                      Text(
                        '已选 $people 人',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => setState(_picked.clear),
                        child: const Text('清空'),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final u in _picked.values)
                        InputChip(
                          avatar: Avatar(u.face, r: 11),
                          label: Text(u.name),
                          onDeleted: () =>
                              setState(() => _picked.remove(u.mid)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          hintText: '搜索关注的人',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (v) => setState(() => _filter = v.trim()),
                      ),
                    ),
                    if (widget.forSend) ...[
                      const SizedBox(width: 8),
                      TextButton.icon(
                        icon: const Icon(Icons.playlist_add),
                        label: const Text('从名单加'),
                        onPressed: _pickFromList,
                      ),
                    ],
                  ],
                ),
                if (_err.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      _err,
                      style: TextStyle(color: cs.error, fontSize: 12),
                    ),
                  ),
                const SizedBox(height: 4),
              ],
            ),
          ),
          if (_loading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else
            SliverList.builder(
              itemCount: shown.length,
              itemBuilder: (_, i) {
                final u = shown[i];
                final on = _picked.containsKey(u.mid);
                return CheckboxListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 2,
                  ),
                  value: on,
                  onChanged: (_) => setState(
                    () => on ? _picked.remove(u.mid) : _picked[u.mid] = u,
                  ),
                  secondary: Avatar(u.face, r: 22),
                  title: Text(u.name),
                  subtitle: Text('UID ${u.mid}'),
                );
              },
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            icon: Icon(widget.forSend ? Icons.send : Icons.save_outlined),
            label: Text(
              people == 0
                  ? '先选要 @ 的人'
                  : widget.forSend
                  ? '下一步：发 $total 条评论'
                  : '保存名单（$people 人）',
            ),
            onPressed: people == 0 ? null : _done,
          ),
        ),
      ),
    );
  }
}
