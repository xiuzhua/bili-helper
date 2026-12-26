// v1.2.0：「我的课程」。只列出自己用这个账号买过的 B站 课堂课程，下载自己能看的课时。
// 没买的、要会员的一律不碰。
import 'package:flutter/material.dart';

import '../online.dart';
import 'net_err.dart';
import '../api.dart';
import '../batch.dart';
import '../transcode.dart';
import '../widgets.dart';
import '../catfood.dart';
import '../adapt.dart';
import '../ui.dart';

/// 「我的」页里的「已购课程」栏
class CoursesTab extends StatefulWidget {
  const CoursesTab({super.key});
  @override
  State<CoursesTab> createState() => _CoursesTabState();
}

class _CoursesTabState extends State<CoursesTab>
    with AutomaticKeepAliveClientMixin, BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _more();

  final List<Course> _list = [];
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
    setState(() {
      _loading = true;
      _err = '';
    });
    try {
      final got = await BiliApi.I.paidCourses(_pn + 1);
      _pn++;
      final seen = _list.map((c) => c.seasonId).toSet();
      _list.addAll(got.where((c) => seen.add(c.seasonId)));
      if (got.length < 20) _end = true;
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再试' : '拿不到课程：$e';
    } catch (e) {
      _err = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_list.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _loading
              ? const CatLoading()
              : _err.isNotEmpty
              ? SingleChildScrollView(child: NetErr(_err, onAgain: _more))
              : CatText(
                  sticker: 'box',
                  '还没有买过课程\n（这里只显示你这个账号买过的 B站 课堂课程）',
                  textAlign: TextAlign.center,
                ),
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _more(reset: true),
      child: ListView.builder(
        padding: padWide(context, const EdgeInsets.fromLTRB(12, 4, 12, 24)),
        itemCount: _list.length + 1,
        itemBuilder: (_, i) {
          if (i == _list.length) {
            if (!_end && !_loading)
              WidgetsBinding.instance.addPostFrameCallback((_) => _more());
            return listFooter(context, loading: _loading, end: _end);
          }
          final c = _list[i];
          return Card(
            child: ListTile(
              leading: _thumb(c.cover),
              title: Text(
                c.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                [
                  if (c.total > 0) '共 ${c.total} 节',
                  if (c.subtitle.isNotEmpty) c.subtitle,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      CoursePage(seasonId: c.seasonId, title: c.title),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

Widget _thumb(String url) {
  final u = httpsImg(url, '160w_100h_1c');
  return ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: SizedBox(
      width: 72,
      height: 45,
      child: u.isEmpty
          ? const ColoredBox(
              color: Colors.black12,
              child: Icon(Icons.school_outlined),
            )
          : Image.network(
              u,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const Icon(Icons.school_outlined),
            ),
    ),
  );
}

/// 一门课的课时列表：勾选后下载视频或只要音频
class CoursePage extends StatefulWidget {
  final int seasonId;
  final String title;
  const CoursePage({super.key, required this.seasonId, required this.title});
  @override
  State<CoursePage> createState() => _CoursePageState();
}

class _CoursePageState extends State<CoursePage> with BackOnline {
  @override
  bool get stuck => _err.isNotEmpty;
  @override
  void again() => _load();

  Course? _c;
  List<CourseEp> _eps = [];
  final Set<int> _sel = {};
  String _err = '';
  bool _loading = true;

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
      final (c, eps) = await BiliApi.I.courseEps(widget.seasonId);
      _c = c;
      _eps = eps;
    } on ApiError catch (e) {
      _err = e.isRiskControl ? '被 B站风控了（${e.code}），过一会儿再试' : '打不开这门课：$e';
    } catch (e) {
      _err = friendly(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  List<CourseEp> get _ok => _eps.where((e) => e.playable).toList();

  Future<void> _download() async {
    final c = _c;
    if (c == null || _sel.isEmpty) return;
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
        if (_sel.contains(e.epId)) VideoItem.courseOf(c, e),
    ];
    final n = Batch.I.add(vs, kind);
    if (!mounted) return;
    toast(context, n > 0 ? '已加入 $n 个任务，按课程名分文件夹存' : '这些课时已经在任务里了');
    setState(_sel.clear);
  }

  @override
  Widget build(BuildContext context) {
    final ok = _ok;
    final all = ok.isNotEmpty && _sel.length == ok.length;
    return Scaffold(
      appBar: HueBar(
        (z) => z.study,
        title: Text(
          _c?.title ?? widget.title,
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
              itemCount: _eps.length,
              itemBuilder: (_, i) {
                final e = _eps[i];
                final on = _sel.contains(e.epId);
                return CheckboxListTile(
                  value: on,
                  onChanged: e.playable
                      ? (_) => setState(
                          () => on ? _sel.remove(e.epId) : _sel.add(e.epId),
                        )
                      : null,
                  title: Text(
                    '${e.index > 0 ? e.index : i + 1}. ${e.title}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    e.playable
                        ? (e.durSec > 0 ? humanDur(e.durSec.toDouble()) : '')
                        : '这一节你的账号看不了，不能下载',
                  ),
                );
              },
            ),
      floatingActionButton: _sel.isEmpty
          ? null
          : FloatingActionButton.extended(
              onPressed: _download,
              icon: const Icon(Icons.download),
              label: Text('下载 ${_sel.length} 节'),
            ),
    );
  }
}
