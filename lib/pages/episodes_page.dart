import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../dl_rules.dart';
import '../widgets.dart';
import '../ui.dart';
import 'at_page.dart';
import 'notebook_page.dart';
import 'video_menu.dart';
import '../desk_keys.dart';

/// 长按视频 / 分享页点「选集」：先拿详情，有分P或合集就打开选集页，没有就提示一句
Future<void> openEpisodes(BuildContext context, VideoItem v, int myMid) async {
  final nav = Navigator.of(context);
  final root = Navigator.of(context, rootNavigator: true); // 转圈弹窗挂在根导航上
  final messenger = ScaffoldMessenger.of(context);
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(child: MzLoading()),
  );
  VideoDetail? d;
  String err = '';
  try {
    d = await BiliApi.I.videoDetail(
      bvid: v.bvid,
      aid: v.bvid.isEmpty ? v.aid : 0,
    );
  } on ApiError catch (e) {
    err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再试' : '读取失败：${e.message}';
  } catch (e) {
    err = friendly(e);
  }
  root.pop(); // 关掉转圈
  final got = d;
  if (got == null) {
    messenger.showSnackBar(SnackBar(content: Text(err)));
    return;
  }
  if (!got.inSeason && !got.multiPart) {
    messenger.showSnackBar(
      const SnackBar(content: Text('这个视频只有 1 P，也不在合集里，直接勾选就行')),
    );
    return;
  }
  nav.push(
    MaterialPageRoute(
      builder: (_) => EpisodesPage(detail: got, myMid: myMid),
    ),
  );
}

/// 选集：点一下就看；勾上几个视频 / 几个分P，再点赞、投币、@、下载
class EpisodesPage extends StatefulWidget {
  final VideoDetail detail;
  final int myMid;
  const EpisodesPage({super.key, required this.detail, required this.myMid});
  @override
  State<EpisodesPage> createState() => _EpisodesPageState();
}

enum _Tab { season, parts }

class _EpisodesPageState extends State<EpisodesPage> {
  late _Tab _tab = widget.detail.inSeason ? _Tab.season : _Tab.parts;
  final Set<int> _selEp = {}; // 合集：选中的 aid
  final Set<int> _selPart = {}; // 分P：选中的 cid
  final _kw = TextEditingController();
  String _filter = '';

  VideoDetail get d => widget.detail;
  int get _curIdx => d.episodes.indexWhere((e) => e.aid == d.video.aid);

  @override
  void dispose() {
    _kw.dispose();
    super.dispose();
  }

  int get _count => _tab == _Tab.season ? _selEp.length : _selPart.length;

  /// 当前标签页的「选中的视频」：合集 = 每集一个；分P = 同一个视频带上挑中的 cid
  List<VideoItem> get _picked {
    if (_tab == _Tab.season) {
      // v1.4.0：放进合集名的子文件夹，按合集顺序编号
      return tagGroup(
        d.episodes.where((e) => _selEp.contains(e.aid)).toList(),
        d.seasonTitle,
        order: d.episodes,
      );
    }
    if (_selPart.isEmpty) return const [];
    final cids = [
      for (final p in d.pages)
        if (_selPart.contains(p.cid)) p.cid,
    ];
    return [d.video.withCids(cids)];
  }

  bool _match(String title) =>
      _filter.isEmpty || title.toLowerCase().contains(_filter.toLowerCase());

  // ---------------- 批量勾选 ----------------
  void _selectVisible(bool on) {
    setState(() {
      if (_tab == _Tab.season) {
        for (final e in d.episodes) {
          if (_match(e.title)) on ? _selEp.add(e.aid) : _selEp.remove(e.aid);
        }
      } else {
        for (final p in d.pages) {
          if (_match(p.title))
            on ? _selPart.add(p.cid) : _selPart.remove(p.cid);
        }
      }
    });
  }

  void _invert() {
    setState(() {
      if (_tab == _Tab.season) {
        for (final e in d.episodes) {
          if (!_match(e.title)) continue;
          _selEp.contains(e.aid) ? _selEp.remove(e.aid) : _selEp.add(e.aid);
        }
      } else {
        for (final p in d.pages) {
          if (!_match(p.title)) continue;
          _selPart.contains(p.cid)
              ? _selPart.remove(p.cid)
              : _selPart.add(p.cid);
        }
      }
    });
  }

  /// 合集：当前这集之后的全部（追更用）
  void _afterCurrent() {
    final i = _curIdx;
    if (i < 0) return;
    setState(() => _selEp.addAll(d.episodes.skip(i + 1).map((e) => e.aid)));
  }

  // ---------------- 操作 ----------------
  void _clearSel() => setState(() {
    if (_tab == _Tab.season) {
      _selEp.clear();
    } else {
      _selPart.clear();
    }
  });

  void _done(String s) {
    _clearSel();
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
    final vs = _picked;
    final extra = _tab == _Tab.parts
        ? '\n只下挑中的 ${_selPart.length} 个分P（共 ${d.pages.length} P），MP4 / MP3 每个分P一个文件。'
        : '';
    final n = await downloadFlow(context, vs, extra: extra);
    if (n == null || !mounted) return;
    _done('已加入 $n 个下载任务，去「任务」页看进度');
  }

  Future<void> _at() async {
    final vs = _picked;
    if (vs.isEmpty) return;
    final n = await atFlow(
      context,
      vs.map((v) => v.withCids(const [])).toList(),
      widget.myMid,
    );
    if (n == null || !mounted) return;
    _done('已排队 $n 条评论，会慢慢发，去「任务」页看进度');
  }

  // ---------------- 界面 ----------------
  @override
  Widget build(BuildContext context) {
    final both = d.inSeason && d.multiPart;
    final total = _tab == _Tab.season ? d.episodes.length : d.pages.length;
    return PickBack(
      picking: _count > 0,
      onClear: _clearSel,
      child: Scaffold(
        appBar: HueBar(
          (z) => z.home,
          title: Text(_count > 0 ? '已选 $_count 个' : '选集'),
          leading: _count > 0
              ? IconButton(icon: const Icon(Icons.close), onPressed: _clearSel)
              : null,
        ),
        body: Column(
          children: [
            HintBar(
              [
                _count > 0 ? '点一行接着选，清空后点开就看' : '点开就看，勾小框选中',
                _tab == _Tab.season
                    ? '合集「${d.seasonTitle.isEmpty ? '未命名' : d.seasonTitle}」共 $total 个视频'
                    : '「${d.video.title}」共 $total P',
              ].join(' · '),
            ),
            if (both)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: SegmentedButton<_Tab>(
                  segments: [
                    ButtonSegment(
                      value: _Tab.season,
                      icon: const Icon(Icons.video_library_outlined),
                      label: Text('合集 ${d.episodes.length}'),
                    ),
                    ButtonSegment(
                      value: _Tab.parts,
                      icon: const Icon(Icons.view_list_outlined),
                      label: Text('本视频分P ${d.pages.length}'),
                    ),
                  ],
                  selected: {_tab},
                  showSelectedIcon: false,
                  onSelectionChanged: (s) => setState(() => _tab = s.first),
                ),
              ),
            if (total > 12)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: TextField(
                  controller: _kw,
                  decoration: InputDecoration(
                    hintText: '按标题筛选，比如：第3集 / 下',
                    isDense: true,
                    prefixIcon: const Icon(Icons.filter_list),
                    suffixIcon: _filter.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.clear),
                            onPressed: () => setState(() {
                              _kw.clear();
                              _filter = '';
                            }),
                          ),
                  ),
                  onChanged: (s) => setState(() => _filter = s.trim()),
                ),
              ),
            HDrag(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Row(
                  children: [
                    _chip(
                      _filter.isEmpty ? '全选' : '全选筛出的',
                      () => _selectVisible(true),
                    ),
                    _chip('全不选', () => _selectVisible(false)),
                    _chip('反选', _invert),
                    if (_tab == _Tab.season &&
                        _curIdx >= 0 &&
                        _curIdx < d.episodes.length - 1)
                      _chip('这集之后的', _afterCurrent),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(child: _tab == _Tab.season ? _seasonList() : _partList()),
          ],
        ),
        bottomNavigationBar: _count > 0
            ? SelectionBar(
                onAct: _act,
                onDownload: _download,
                onAt: _at,
                onStudy: () => studyPicked(context, _picked),
                count: _tab == _Tab.season ? _count : 1,
              )
            : null,
      ),
    );
  }

  Widget _chip(String t, VoidCallback f) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: ActionChip(label: Text(t), onPressed: f),
  );

  Widget _seasonList() {
    final items = [
      for (var i = 0; i < d.episodes.length; i++)
        if (_match(d.episodes[i].title)) i,
    ];
    if (items.isEmpty)
      return const Center(
        child: MzEmpty(title: '没有匹配的视频', icon: Icons.search_off_rounded),
      );
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (_, k) {
        final i = items[k];
        final e = d.episodes[i];
        final sec = i < d.episodeSections.length ? d.episodeSections[i] : '';
        final prevSec = k > 0 && items[k - 1] < d.episodeSections.length
            ? d.episodeSections[items[k - 1]]
            : null;
        final on = _selEp.contains(e.aid);
        final tile = VideoTile(
          e,
          selected: on,
          extra: ['第 ${i + 1} 个', if (e.aid == d.video.aid) '当前'].join(' · '),
          picking: _selEp.isNotEmpty,
          onTap: () => watchVideo(context, e),
          onPick: () =>
              setState(() => on ? _selEp.remove(e.aid) : _selEp.add(e.aid)),
          onLongPress: () => videoMenu(context, e, widget.myMid),
        );
        // 合集分了小节（「正片」「番外」之类）就加个小标题
        final multiSec = d.episodeSections.toSet().length > 1;
        if (!multiSec || sec == prevSec || sec.isEmpty) return tile;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Text(sec, style: Theme.of(context).textTheme.titleSmall),
            ),
            tile,
          ],
        );
      },
    );
  }

  Widget _partList() {
    final cs = Theme.of(context).colorScheme;
    final items = [
      for (final p in d.pages)
        if (_match(p.title)) p,
    ];
    if (items.isEmpty)
      return const Center(
        child: MzEmpty(title: '没有匹配的分P', icon: Icons.search_off_rounded),
      );
    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (_, k) {
        final p = items[k];
        final on = _selPart.contains(p.cid);
        return PickRow(
          selected: on,
          picking: _selPart.isNotEmpty,
          lead: CircleAvatar(
            radius: 18,
            backgroundColor: cs.secondaryContainer,
            child: Text(
              'P${p.page}',
              style: TextStyle(fontSize: 12, color: cs.onSecondaryContainer),
            ),
          ),
          title: p.title.isEmpty ? 'P${p.page}' : p.title,
          sub: p.duration,
          onTap: () => watchVideo(context, d.video, cid: p.cid),
          onPick: () =>
              setState(() => on ? _selPart.remove(p.cid) : _selPart.add(p.cid)),
        );
      },
    );
  }
}
