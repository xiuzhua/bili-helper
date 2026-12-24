// v1.3：评论区页。一页页往下翻（滑到底自动加载），楼中楼点开再翻。
// 回复：点某条评论的「回复」，自己写好、按「发送」才发出去；一次一条。
import 'package:flutter/material.dart';

import '../api.dart';
import '../store.dart';
import '../comments.dart';
import '../catfood.dart';
import '../ui.dart';
import 'cmt_scrape_page.dart';

class CommentsPage extends StatefulWidget {
  const CommentsPage({super.key, required this.video});
  final VideoItem video;
  @override
  State<CommentsPage> createState() => _CommentsPageState();
}

class _CommentsPageState extends State<CommentsPage> {
  final _list = <Cmt>[];
  final _sc = ScrollController();
  var _offset = '';
  var _end = false, _loading = false, _hot = true;
  var _total = 0;
  String _err = '';
  final _open = <int>{}; // 展开了楼中楼的
  final _subLoading = <int>{};

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      if (_sc.position.pixels > _sc.position.maxScrollExtent - 600) _more();
    });
    _more();
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  Future<void> _reload(bool hot) async {
    setState(() {
      _hot = hot;
      _list.clear();
      _offset = '';
      _end = false;
      _err = '';
      _open.clear();
    });
    await _more();
  }

  Future<void> _more() async {
    if (_loading || _end) return;
    setState(() => _loading = true);
    try {
      final d = await BiliApi.I.replyMainRaw(
        widget.video.aid,
        _offset,
        mode: _hot ? 3 : 2,
      );
      final (l, next, end, all) = parseCmtPage(d);
      if (!mounted) return;
      setState(() {
        if (all > 0) _total = all;
        for (final c in l) {
          if (!_list.any((o) => o.rpid == c.rpid)) _list.add(c);
        }
        _end = end || l.isEmpty || next == _offset;
        _offset = next;
      });
    } catch (e) {
      if (mounted) setState(() => _err = '没读到评论：${friendly(e)}');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _subs(Cmt c) async {
    if (_open.contains(c.rpid)) return setState(() => _open.remove(c.rpid));
    setState(() {
      _open.add(c.rpid);
      _subLoading.add(c.rpid);
    });
    try {
      final got = <Cmt>[];
      for (var pn = 1; pn <= 5; pn++) {
        final d = await BiliApi.I.replySubRaw(widget.video.aid, c.rpid, pn);
        final l = [
          for (final e in (d['replies'] as List?) ?? const [])
            if (e is Map) Cmt.parse(e),
        ];
        got.addAll(l);
        if (l.length < 20) break;
        await Future.delayed(const Duration(milliseconds: 500));
      }
      if (got.isNotEmpty) {
        c.subs
          ..clear()
          ..addAll(got);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('回复没加载出来：${friendly(e)}')));
      }
    }
    if (mounted) setState(() => _subLoading.remove(c.rpid));
  }

  Future<void> _reply(Cmt c) async {
    // v1.3：草稿。没发出去的字会留着，下次点回复还在
    final dk = 'cmtDraft_${c.rpid}';
    final ctl = TextEditingController(text: Store.I.str(dk));
    ctl.addListener(() => Store.I.setStr(dk, ctl.text));
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('回复 ${c.uname}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              c.text,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: ctl,
              autofocus: true,
              minLines: 1,
              maxLines: 5,
              maxLength: 1000,
              decoration: const InputDecoration(
                hintText: '写点什么…',
                helperText: '草稿会自动留着；按发送才会发出去',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
            child: const Text('发送'),
          ),
        ],
      ),
    );
    if (text == null || text.isEmpty || !mounted) return;
    final msg = ScaffoldMessenger.of(context);
    try {
      await BiliApi.I.replyTo(
        1,
        widget.video.aid,
        c.root == 0 ? c.rpid : c.root,
        c.rpid,
        text,
      );
      Store.I.setStr(dk, '');
      msg.showSnackBar(const SnackBar(content: Text('回复好了')));
    } catch (e) {
      msg.showSnackBar(SnackBar(content: Text('没发出去：${friendly(e)}')));
    }
  }

  Widget _item(Cmt c, {bool sub = false}) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    // 接口没给头像，用名字第一个字顶上，颜色按名字固定
    final hues = [z.find, z.music, z.study, z.down, z.ai];
    final h = hues[c.uname.hashCode.abs() % hues.length];
    final quiet = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      foregroundColor: cs.onSurfaceVariant,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(sub ? 62 : 16, sub ? 6 : 12, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: sub ? 13 : 18,
            backgroundColor: h.soft,
            child: Text(
              c.uname.isEmpty ? '?' : c.uname.characters.first,
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: sub ? 12 : 15,
                fontWeight: FontWeight.w700,
                color: h.base,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (c.top)
                      Container(
                        margin: const EdgeInsets.only(right: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: z.find.soft,
                          borderRadius: BorderRadius.circular(Rd.s),
                        ),
                        child: Text(
                          '置顶',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: z.find.base,
                          ),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        c.uname,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Ty.sub(
                          context,
                        ).copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Icon(
                      Icons.thumb_up_alt_outlined,
                      size: 14,
                      color: cs.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text('${c.like}', style: Ty.sub(context)),
                  ],
                ),
                const SizedBox(height: 4),
                SelectableText(
                  c.text,
                  style: const TextStyle(fontSize: 15, height: 1.5),
                ),
                // 按钮自己有留白，往左收一点才和正文对齐
                Transform.translate(
                  offset: const Offset(-10, 0),
                  child: Wrap(
                    children: [
                      TextButton.icon(
                        style: quiet,
                        onPressed: () => _reply(c),
                        icon: const Icon(Icons.reply_rounded, size: 16),
                        label: const Text('回复'),
                      ),
                      if (!sub && c.rcount > 0)
                        TextButton(
                          style: quiet.copyWith(
                            foregroundColor: WidgetStatePropertyAll(cs.primary),
                          ),
                          onPressed: () => _subs(c),
                          child: Text(
                            _open.contains(c.rpid) ? '收起' : '${c.rcount} 条回复',
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (final c in _list) {
      rows.add(_item(c));
      if (_open.contains(c.rpid)) {
        if (_subLoading.contains(c.rpid)) {
          rows.add(
            const Padding(
              padding: EdgeInsets.all(8),
              child: Center(child: MzLoading()),
            ),
          );
        } else {
          for (final s in c.subs) {
            rows.add(_item(s, sub: true));
          }
        }
      }
      rows.add(const Divider(height: 1, indent: 62));
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(_total > 0 ? '评论区 · $_total' : '评论区'),
        actions: [
          // v1.5：整个评论区导出成网页 / Excel / CSV
          IconButton(
            tooltip: '抓取评论',
            icon: const Icon(Icons.save_alt_rounded),
            onPressed: () => openCmtScrape(context, widget.video),
          ),
          PopupMenuButton<bool>(
            tooltip: '排序',
            icon: const Icon(Icons.sort_rounded),
            initialValue: _hot,
            onSelected: _reload,
            itemBuilder: (_) => const [
              PopupMenuItem(value: true, child: Text('按热度')),
              PopupMenuItem(value: false, child: Text('按时间')),
            ],
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: RefreshIndicator(
            onRefresh: () => _reload(_hot),
            child: ListView(
              controller: _sc,
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    widget.video.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                ...rows,
                if (_err.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Text(_err, textAlign: TextAlign.center),
                        TextButton(onPressed: _more, child: const Text('再试一次')),
                      ],
                    ),
                  )
                else if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: MzLoading()),
                  )
                else if (_end)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Center(
                      child: _list.isEmpty
                          ? const CatText('还没有评论')
                          : Text(CatFood.say('到底啦')),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
