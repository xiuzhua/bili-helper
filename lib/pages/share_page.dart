import 'package:flutter/material.dart';

import '../online.dart';
import 'net_err.dart';
import '../api.dart';
import '../batch.dart';
import '../share_parse.dart';
import '../widgets.dart';
import '../ui.dart';
import 'at_page.dart';
import 'episodes_page.dart';
import 'pgc_page.dart';
import 'video_menu.dart';
import 'videos_page.dart';
import 'notebook_page.dart';
import '../plat.dart';

/// 从 B站 App / 浏览器「分享 → 喵载」进来：认出里面的视频 / UP 主，直接下载、点赞、投币、@。
/// 分享入口的做法参考 link-downloader（GPL-3.0）的 ACTION_SEND 处理。
class SharePage extends StatefulWidget {
  final String text;
  final int myMid;
  const SharePage({super.key, required this.text, required this.myMid});
  @override
  State<SharePage> createState() => _SharePageState();
}

class _SharePageState extends State<SharePage> with BackOnline {
  @override
  bool get stuck => _off;
  @override
  void again() => _reload();

  final List<VideoItem> _videos = [];
  final List<UpInfo> _ups = [];
  final Set<int> _sel = {};
  final List<String> _errs = [];
  bool _loading = true;

  List<VideoItem> get _picked =>
      _videos.where((v) => _sel.contains(v.aid)).toList();

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 有链接是因为没网才没打开的：别说成「认不出」，网通了自己再来
  bool _off = false;

  Future<void> _reload() async {
    if (_loading) return;
    setState(() {
      _off = false;
      _loading = true;
      _errs.clear();
    });
    await _load();
  }

  void _oops(String what, Object e) {
    if (isOffline(e)) _off = true;
    _errs.add('$what：${friendly(e)}');
  }

  Future<void> _load() async {
    final api = BiliApi.I;
    var targets = parseShare(widget.text);
    var pgc = pgcIdsOf(widget.text); // v1.3.0：番剧链接（ep / ss）
    // 短链先跳转一下，拿到真正的地址再认一遍
    final expanded = <ShareTarget>[];
    for (final t in targets) {
      if (t.kind != ShareKind.short) {
        expanded.add(t);
        continue;
      }
      try {
        final real = await api.resolveShort(t.value);
        final again = parseShare(real).where((x) => x.kind != ShareKind.short);
        pgc ??= pgcIdsOf(real);
        if (again.isEmpty && pgcIdsOf(real) == null) _errs.add('短链没认出来：$real');
        expanded.addAll(again);
      } catch (e) {
        _oops('短链打不开 ${t.value}', e);
      }
    }
    targets = expanded.toSet().toList();
    for (final t in targets.take(30)) {
      try {
        switch (t.kind) {
          case ShareKind.bv:
            _add(await api.videoDetail(bvid: t.value));
          case ShareKind.av:
            _add(await api.videoDetail(aid: int.parse(t.value)));
          case ShareKind.space:
            final mid = int.parse(t.value);
            if (!_ups.any((u) => u.mid == mid)) _ups.add(await api.upCard(mid));
          case ShareKind.short:
            break;
        }
      } on ApiError catch (e) {
        _errs.add('${t.value}：${e.message}');
      } catch (e) {
        _oops(t.value, e);
      }
      if (mounted) setState(() {});
    }
    if (mounted) setState(() => _loading = false);
    if (pgc != null && _videos.isEmpty && _ups.isEmpty && mounted) {
      final ids = pgc;
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => PgcPage(seasonId: ids.ss, epId: ids.ep),
        ),
      );
    }
  }

  void _add(VideoDetail d) {
    final v = d.video;
    if (_videos.any((x) => x.aid == v.aid)) return;
    _videos.add(v);
    _details[v.aid] = d;
    _sel.add(v.aid); // 分享进来的默认都选上
  }

  final Map<int, VideoDetail> _details = {};

  void _openEp(VideoDetail d) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => EpisodesPage(detail: d, myMid: widget.myMid),
    ),
  );

  void _pick(VideoItem v) => setState(
    () => _sel.contains(v.aid) ? _sel.remove(v.aid) : _sel.add(v.aid),
  );

  /// 视频下面那条「在合集里 / 有好几 P → 选集」
  Widget _epBar(VideoDetail d) {
    final cs = Theme.of(context).colorScheme;
    final t = [
      if (d.inSeason)
        '合集「${d.seasonTitle.isEmpty ? '未命名' : d.seasonTitle}」共 ${d.episodes.length} 个',
      if (d.multiPart) '本视频共 ${d.pages.length} P',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _openEp(d),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              children: [
                Icon(Icons.playlist_add_check, color: cs.onSecondaryContainer),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '$t\n点这里挑其中几个下载',
                    style: TextStyle(
                      color: cs.onSecondaryContainer,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
                Icon(Icons.chevron_right, color: cs.onSecondaryContainer),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _done(String s) {
    toast(context, s);
    Navigator.pop(context);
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
    _done('已排队 $n 条评论，会慢慢发');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final empty = !_loading && _videos.isEmpty && _ups.isEmpty;
    return Scaffold(
      appBar: HueBar((z) => z.home, title: const Text('分享进来的链接')),
      body: ListView(
        children: [
          HintBar(widget.text.trim()),
          if (_loading) const MzListSkel(count: 2, thumb: 72),
          if (_off && !_loading)
            NetErr('有链接因为没网没打开', slim: !empty, onAgain: _reload)
          else if (empty)
            const Padding(
              padding: EdgeInsets.only(top: 48),
              child: MzEmpty(
                icon: Icons.link_off_rounded,
                sticker: 'door',
                title: '没找到能打开的链接',
                sub: '支持 b23.tv 短链、BV 号、av 号、\nspace.bilibili.com 空间链接',
              ),
            ),
          for (final u in _ups)
            ListTile(
              leading: Avatar(u.face, r: 20),
              title: Text(u.name),
              subtitle: Text('UP 主 · UID ${u.mid} · 点一下看全部投稿'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.pushReplacement(
                context,
                MaterialPageRoute(
                  builder: (_) => VideosPage(up: u, myMid: widget.myMid),
                ),
              ),
            ),
          // 进来就全勾着，不是自己一个个挑的：点卡片一直是看，要不要只看小框
          if (_videos.isNotEmpty)
            HintBar(Plat.words('点开就看 · 小框勾着的才下载 · 长按更多')),
          for (final v in _videos) ...[
            if (_videos.length == 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
                child: VideoHero(
                  v,
                  selected: _sel.contains(v.aid),
                  onTap: () => watchVideo(context, v),
                  onPick: () => _pick(v),
                  onLongPress: () => videoMenu(context, v, widget.myMid),
                ),
              )
            else
              VideoTile(
                v,
                showUp: true,
                selected: _sel.contains(v.aid),
                onTap: () => watchVideo(context, v),
                onPick: () => _pick(v),
                onLongPress: () => videoMenu(context, v, widget.myMid),
              ),
            if (_details[v.aid] case final d? when d.inSeason || d.multiPart)
              _epBar(d),
          ],
          for (final e in _off && empty ? const <String>[] : _errs)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: Text(e, style: TextStyle(color: cs.error, fontSize: 12)),
            ),
        ],
      ),
      bottomNavigationBar: _sel.isEmpty
          ? null
          : SelectionBar(
              onAct: _act,
              onDownload: _download,
              onAt: _at,
              onStudy: () => studyPicked(context, _picked),
              count: _sel.length,
            ),
    );
  }
}
