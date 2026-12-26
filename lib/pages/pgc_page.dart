// v1.3.0：番剧 / 影视下载。只列你账号能看的集，免费集谁都能下，会员集要你自己是大会员。
// 付费、DRM、地区限制、试看片段一律不下，列表里标出原因。
import 'package:flutter/material.dart';

import '../online.dart';
import 'net_err.dart';
import '../api.dart';
import '../batch.dart';
import '../login_watch.dart';
import '../pgc.dart';
import '../transcode.dart';
import '../widgets.dart';
import '../catfood.dart';
import '../adapt.dart';
import '../ui.dart';

/// 「我的」页里的「追番」栏：追番 / 追剧切换
class PgcFollowTab extends StatefulWidget {
  final int mid;
  const PgcFollowTab({super.key, required this.mid});
  @override
  State<PgcFollowTab> createState() => _PgcFollowTabState();
}

class _PgcFollowTabState extends State<PgcFollowTab>
    with AutomaticKeepAliveClientMixin, BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _more();

  int _type = 1; // 1 追番 2 追剧
  final List<PgcSeason> _list = [];
  int _pn = 0;
  bool _end = false;
  bool _loading = false;
  String _err = '';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more({bool reset = false}) async {
    if (reset) {
      _list.clear();
      _pn = 0;
      _end = false;
    }
    if (_loading || _end) return;
    if (widget.mid <= 0) {
      setState(() => _err = '登录以后这里会列出你追的番');
      return;
    }
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      final (got, total) = await BiliApi.I.pgcFollow(
        widget.mid,
        _type,
        _pn + 1,
      );
      _pn++;
      final seen = _list.map((c) => c.seasonId).toSet();
      _list.addAll(got.where((c) => seen.add(c.seasonId)));
      if (got.isEmpty || _list.length >= total) _end = true;
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再试' : '拿不到追番列表：$e';
    } catch (e) {
      _err = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final head = Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Row(
        children: [
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 1, label: Text('追番')),
              ButtonSegment(value: 2, label: Text('追剧')),
            ],
            selected: {_type},
            onSelectionChanged: (s) {
              setState(() => _type = s.first);
              _more(reset: true);
            },
          ),
          const Spacer(),
          IconButton(
            tooltip: '粘贴番剧链接',
            icon: const Icon(Icons.link_rounded),
            onPressed: () => openPgcByLink(context),
          ),
        ],
      ),
    );
    if (_list.isEmpty) {
      return Column(
        children: [
          head,
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: _loading
                    ? const CatLoading()
                    : _err.isNotEmpty && widget.mid > 0
                    ? SingleChildScrollView(child: NetErr(_err, onAgain: _more))
                    : CatText(
                        sticker: 'box',
                        _err.isNotEmpty
                            ? _err
                            : '还没有追${_type == 1 ? '番' : '剧'}\n也可以点右上角，粘贴番剧页的链接（ep / ss 开头的）',
                        textAlign: TextAlign.center,
                      ),
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        head,
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => _more(reset: true),
            child: ListView.builder(
              padding: padWide(
                context,
                const EdgeInsets.fromLTRB(12, 0, 12, 24),
              ),
              itemCount: _list.length + 1,
              itemBuilder: (_, i) {
                if (i == _list.length) {
                  if (!_end && !_loading) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => _more(),
                    );
                  }
                  return listFooter(context, loading: _loading, end: _end);
                }
                final s = _list[i];
                return Card(
                  child: ListTile(
                    leading: _thumb(s.cover),
                    title: Text(
                      s.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        if (s.typeName.isNotEmpty) s.typeName,
                        if (s.newest.isNotEmpty) s.newest,
                        if (s.progress.isNotEmpty) s.progress,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            PgcPage(seasonId: s.seasonId, title: s.title),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// 从文字里认番剧链接：ep123 / ss456 / md 不支持（那是介绍页）
({int ep, int ss})? pgcIdsOf(String text) {
  final ep = RegExp(r'(?:^|[^a-zA-Z])ep(\d{1,10})').firstMatch(text);
  if (ep != null) return (ep: int.parse(ep[1]!), ss: 0);
  final ss = RegExp(r'(?:^|[^a-zA-Z])ss(\d{1,10})').firstMatch(text);
  if (ss != null) return (ep: 0, ss: int.parse(ss[1]!));
  return null;
}

/// 让用户粘贴番剧链接，然后打开那部番
Future<void> openPgcByLink(BuildContext context) async {
  final c = TextEditingController();
  final text = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: const Text('番剧链接'),
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: '比如 bilibili.com/bangumi/play/ep12345',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, c.text),
          child: const Text('打开'),
        ),
      ],
    ),
  );
  c.dispose();
  if (text == null || !context.mounted) return;
  var t = text;
  if (!pgcIdsOfAny(t)) {
    // b23.tv 短链先跳一下
    final m = RegExp(
      r'https?://(b23\.tv|bili2233\.cn)/[A-Za-z0-9]+',
    ).firstMatch(t);
    if (m != null) {
      try {
        t = await BiliApi.I.resolveShort(m[0]!);
      } catch (_) {}
    }
  }
  final ids = pgcIdsOf(t);
  if (!context.mounted) return;
  if (ids == null) {
    toast(context, '没认出番剧链接（要 ep 或 ss 开头的那种）');
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => PgcPage(seasonId: ids.ss, epId: ids.ep),
    ),
  );
}

bool pgcIdsOfAny(String t) => pgcIdsOf(t) != null;

Widget _thumb(String url) {
  final u = httpsImg(url, '120w_160h_1c');
  return ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: SizedBox(
      width: 45,
      height: 60,
      child: u.isEmpty
          ? const ColoredBox(
              color: Colors.black12,
              child: Icon(Icons.live_tv_outlined),
            )
          : Image.network(
              u,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const Icon(Icons.live_tv_outlined),
            ),
    ),
  );
}

/// 一部番的集数列表：勾选后下载视频或只要音频
class PgcPage extends StatefulWidget {
  final int seasonId;
  final int epId;
  final String title;
  const PgcPage({super.key, this.seasonId = 0, this.epId = 0, this.title = ''});
  @override
  State<PgcPage> createState() => _PgcPageState();
}

class _PgcPageState extends State<PgcPage> with BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _load();

  PgcSeason? _s;
  List<PgcEp> _eps = [];
  final Set<int> _sel = {};
  String _err = '';
  bool _loading = true;

  bool get _vip => LoginWatch.I.health?.vip ?? false;
  bool get _loggedIn => LoginWatch.I.health?.loggedIn ?? true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      final (s, eps) = await BiliApi.I.pgcSeason(
        seasonId: widget.seasonId,
        epId: widget.epId,
      );
      _s = s;
      _eps = eps;
      if (widget.epId > 0 &&
          _why(eps.where((e) => e.epId == widget.epId).firstOrNull) == null) {
        _sel.add(widget.epId);
      }
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再试' : '打不开这部番：$e';
    } catch (e) {
      _err = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  String? _why(PgcEp? e) =>
      e == null ? '' : pgcBlockReason(e, vip: _vip, loggedIn: _loggedIn);

  List<PgcEp> get _ok => _eps.where((e) => _why(e) == null).toList();

  Future<void> _download() async {
    final s = _s;
    if (s == null || _sel.isEmpty) return;
    final kind = await showModalBottomSheet<JobKind>(
      isScrollControlled: true,
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.movie_outlined),
                title: const Text('下载视频'),
                onTap: () => Navigator.pop(ctx, JobKind.video),
              ),
              ListTile(
                leading: const Icon(Icons.music_note_outlined),
                title: const Text('只要音频'),
                onTap: () => Navigator.pop(ctx, JobKind.mp3),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (kind == null || !mounted) return;
    final vs = [
      for (final e in _eps)
        if (_sel.contains(e.epId)) VideoItem.pgcOf(s, e),
    ];
    final n = Batch.I.add(vs, kind);
    if (!mounted) return;
    toast(context, n > 0 ? '已加入 $n 个任务，按番名分文件夹存' : '这些集已经在任务里了');
    setState(_sel.clear);
  }

  @override
  Widget build(BuildContext context) {
    final ok = _ok;
    final all = ok.isNotEmpty && _sel.length == ok.length;
    final cs = Theme.of(context).colorScheme;
    final blocked = _eps.length - ok.length;
    return Scaffold(
      appBar: HueBar(
        (z) => z.home,
        title: Text(
          _s?.title ?? (widget.title.isEmpty ? '番剧' : widget.title),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (ok.isNotEmpty)
            TextButton(
              onPressed: () => setState(
                () => all ? _sel.clear() : _sel.addAll(ok.map((e) => e.epId)),
              ),
              child: Text(all ? '全不选' : '全选'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: MzLoading())
          : _err.isNotEmpty
          ? CenterScroll(child: NetErr(_err, onAgain: _load))
          : ListView.builder(
              padding: padWide(context, const EdgeInsets.only(bottom: 96)),
              itemCount: _eps.length + 1,
              itemBuilder: (_, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Text(
                      '只能下你这个账号本来就能看的集：免费集都能下，会员集要你登录的是大会员。'
                      '要单独付费、有版权加密（DRM）、地区限制的集不下载。'
                      '${blocked > 0 ? '\n这部有 $blocked 集现在下不了，已经灰掉。' : ''}',
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 12.5,
                        height: 1.5,
                      ),
                    ),
                  );
                }
                final e = _eps[i - 1];
                final why = _why(e);
                final on = _sel.contains(e.epId);
                return CheckboxListTile(
                  value: on,
                  onChanged: why == null
                      ? (_) => setState(
                          () => on ? _sel.remove(e.epId) : _sel.add(e.epId),
                        )
                      : null,
                  title: Text(
                    [
                      if (e.section.isNotEmpty) '【${e.section}】',
                      e.display,
                    ].join(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    why ??
                        [
                          if (e.badge.isNotEmpty) e.badge,
                          if (e.durSec > 0) humanDur(e.durSec.toDouble()),
                        ].join(' · '),
                    style: why == null ? null : TextStyle(color: cs.error),
                  ),
                );
              },
            ),
      floatingActionButton: _sel.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _download,
              icon: const Icon(Icons.download),
              label: Text('下载 ${_sel.length} 集'),
            ),
    );
  }
}
