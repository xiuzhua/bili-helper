import 'package:flutter/material.dart';

import '../online.dart';
import 'net_err.dart';
import '../api.dart';
import '../store.dart';
import '../batch.dart';
import '../ui.dart' show afterRouteIn;
import '../adapt.dart';
import '../ui.dart';
import '../widgets.dart';
import 'at_page.dart';
import 'video_menu.dart';
import 'notebook_page.dart';
import '../plat.dart';

/// 某个 UP 的全部投稿：可多选，批量点赞 / 投币 / 下载（视频、MP3、封面）/ @
class VideosPage extends StatefulWidget {
  final UpInfo up;
  final int myMid;
  const VideosPage({super.key, required this.up, required this.myMid});
  @override
  State<VideosPage> createState() => _VideosPageState();
}

class _VideosPageState extends State<VideosPage> with BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _more();

  late final VideoPager _pager = VideoPager(widget.up.mid);
  final Set<int> _sel = {};

  /// v1.3：下过的视频标「已下过」，批量勾选时一眼能看出来
  final Set<String> _doneTitles = {for (final h in Store.I.dlHistory) h.title};
  final _scroll = ScrollController();
  bool _loading = false;
  bool _loadingAll = false;
  String _err = '';

  List<VideoItem> get _items => _pager.items;
  List<VideoItem> get _picked =>
      _items.where((v) => _sel.contains(v.aid)).toList();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400)
        _more();
    });
    // 等进场动画走完再发请求填列表，老机器转场不掉帧
    afterRouteIn(context, _more);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _more() async {
    if (_loading || !_pager.hasMore) return;
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      await _pager.next();
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再下拉试试' : '加载失败：$e';
    } catch (e) {
      _err = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  /// 翻到底，再全选
  Future<void> _selectAll() async {
    if (_pager.hasMore) {
      setState(() => _loadingAll = true);
      try {
        while (_pager.hasMore && mounted && _loadingAll) {
          await _more();
          if (_err.isNotEmpty) break;
          await Future.delayed(const Duration(milliseconds: 1200));
        }
      } finally {
        if (mounted) setState(() => _loadingAll = false);
      }
    }
    if (mounted) setState(() => _sel.addAll(_items.map((v) => v.aid)));
  }

  void _done(String s) {
    setState(_sel.clear);
    toast(context, s);
  }

  Future<void> _act(JobKind kind) async {
    final vs = _picked;
    if (vs.isEmpty) return;
    if (!await confirmBatch(context, vs.length, [kind])) return;
    final n = Batch.I.add(vs, kind);
    if (mounted) _done('已加入 $n 个任务，去「任务」页看进度');
  }

  Future<void> _download() async {
    final n = await downloadFlow(context, _picked);
    if (n == null || !mounted) return;
    _done('已加入 $n 个下载任务，去「任务」页看进度');
  }

  Future<void> _at() async {
    final vs = _picked;
    if (vs.isEmpty) return;
    final n = await atFlow(context, vs, widget.myMid);
    if (n == null || !mounted) return;
    _done('已排队 $n 条评论，会慢慢发，去「任务」页看进度');
  }

  void _face() {
    final n = Batch.I.addFaces([widget.up]);
    toast(context, n > 0 ? '头像已加入下载队列' : '头像已经在队列里了');
  }

  @override
  Widget build(BuildContext context) {
    final total = _pager.total;
    final selecting = _sel.isNotEmpty;
    return PickBack(
      picking: selecting,
      onClear: () => setState(_sel.clear),
      child: Scaffold(
        extendBody: true,
        appBar: HueBar(
          (z) => z.home,
          title: selecting
              ? Text('已选 ${_sel.length} 个')
              : Row(
                  children: [
                    Avatar(widget.up.face, r: 14),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        widget.up.name,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
          leading: selecting
              ? IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(_sel.clear),
                )
              : null,
          actions: [
            if (!selecting)
              IconButton(
                tooltip: '下载动态里的原图',
                icon: const Icon(Icons.photo_library_outlined),
                onPressed: () async {
                  final n = await dynImgFlow(context, widget.up);
                  if (n != null && context.mounted) _done('已加入 $n 条动态的原图下载');
                },
              ),
            if (!selecting)
              IconButton(
                tooltip: '下载 UP 头像',
                icon: const Icon(Icons.account_circle_outlined),
                onPressed: _face,
              ),
            if (_loadingAll)
              TextButton(
                onPressed: () => setState(() => _loadingAll = false),
                child: const Text('停止'),
              )
            else
              TextButton.icon(
                icon: const Icon(Icons.select_all),
                label: const Text('全选'),
                onPressed: _items.isEmpty ? null : _selectAll,
              ),
          ],
        ),
        body: Column(
          children: [
            HintBar(
              [
                total != null ? '共 $total 个投稿' : '已加载 ${_items.length} 个',
                if (total != null) '已加载 ${_items.length}',
                if (_pager.usingFallback) '（空间接口被拦，改用动态列表，可能缺少很老的视频）',
                if (_loadingAll) '· 正在加载全部…',
                if (!_loadingAll && _items.isNotEmpty)
                  selecting
                      ? '· 点卡片接着选，清空后点开就看'
                      : Plat.words('· 点开就看，勾小框选中，长按更多'),
              ].join('　'),
            ),
            if (_err.isNotEmpty && _items.isNotEmpty)
              NetErr(_err, slim: true, onAgain: _more),
            Expanded(
              child: _items.isEmpty && _loading
                  ? MzGridSkel(delegate: videoGridDelegate(context))
                  : _items.isEmpty && _err.isNotEmpty
                  ? CenterScroll(child: NetErr(_err, onAgain: _more))
                  : _items.isEmpty
                  ? const CenterScroll(
                      child: MzEmpty(
                        title: '这个 UP 还没有视频',
                        icon: Icons.video_library_outlined,
                      ),
                    )
                  : CustomScrollView(
                      controller: _scroll,
                      slivers: [
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                          sliver: SliverGrid.builder(
                            gridDelegate: videoGridDelegate(context),
                            itemCount: _items.length,
                            itemBuilder: (_, i) {
                              final v = _items[i];
                              final on = _sel.contains(v.aid);
                              return VideoCard(
                                v,
                                selected: on,
                                extra: _doneTitles.contains(v.title)
                                    ? '已下过'
                                    : null,
                                picking: selecting,
                                onTap: () => watchVideo(context, v),
                                onPick: () => setState(
                                  () =>
                                      on ? _sel.remove(v.aid) : _sel.add(v.aid),
                                ),
                                onLongPress: () =>
                                    videoMenu(context, v, widget.myMid),
                              );
                            },
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: listFooter(
                            context,
                            loading: _loading,
                            end: !_pager.hasMore,
                          ),
                        ),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: MediaQuery.paddingOf(context).bottom + 16,
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
        bottomNavigationBar: selecting
            ? SelectionBar(
                onAct: _act,
                onDownload: _download,
                onAt: _at,
                onStudy: () => studyPicked(context, _picked),
                count: _sel.length,
              )
            : null,
      ),
    );
  }
}
