// v1.4-D：听歌区界面。首页（AI 点歌、自动合集、我的歌单）、歌单页、加到歌单、这首歌的故事、迷你播放条。
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../plat.dart';
import '../ai.dart';
import '../ai_img.dart';
import '../api.dart';
import '../catfood.dart';
import '../cover_tone.dart';
import '../local_scan.dart' show missingFiles;
import '../md_view.dart';
import '../media.dart';
import '../music.dart';
import '../ui.dart';
import '../widgets.dart';
import 'assist_page.dart';
import 'audio_page.dart';
import 'bedtime_page.dart';
import 'local_music_page.dart';
import 'music_widgets.dart';
import 'now_widgets.dart';
import 'study_page.dart' show errText, msgView;
import '../adapt.dart';
import '../desk_keys.dart';

void openMusic(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => const MusicHomePage()),
);

/// 封面：网络图、本机图，都没有就放个音符。[height] 不写就是方的
Widget songCover(
  String c, {
  double size = 48,
  double? height,
  double radius = 8,
}) {
  final h = height ?? size;
  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: SizedBox(
      width: size,
      height: h,
      child: Builder(
        builder: (context) {
          final cs = Theme.of(context).colorScheme;
          final fallback = ColoredBox(
            color: cs.surfaceContainerHighest,
            child: Icon(
              Icons.music_note_rounded,
              size: (h < size ? h : size) * 0.46,
              color: cs.onSurfaceVariant,
            ),
          );
          final p = coverProvider(c);
          if (p == null) return fallback;
          final dpr = MediaQuery.devicePixelRatioOf(context);
          // 封面多半是 16:10 的，按高度算解码尺寸才不会糊
          final px = ((h * 1.6 > size ? h * 1.6 : size) * dpr).round();
          return Image(
            image: ResizeImage(p, width: px, policy: ResizeImagePolicy.fit),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fallback,
            frameBuilder: (_, child, frame, sync) => frame == null && !sync
                ? ColoredBox(color: cs.surfaceContainerHighest)
                : child,
          );
        },
      ),
    ),
  );
}

String _firstCover(List<Song> l) =>
    l.map(artOf).firstWhere((c) => c.isNotEmpty, orElse: () => '');

/// 放一串歌，出错就提示
Future<void> playSongs(
  BuildContext context,
  List<Song> songs, {
  int start = 0,
  PlayMode? mode,
}) async {
  if (songs.isEmpty) return;
  try {
    await Music.I.play(songs, start: start, mode: mode);
    final n = AudioHub.I.lastSkipped;
    if (n > 0 && context.mounted) toast(context, '有 $n 首放不了，先跳过了');
  } catch (e) {
    if (context.mounted) toast(context, '放不了：${errText(e)}');
  }
}

/// 把一个 B站 视频变成一首歌（多 P 的先拿 P1）
Future<Song?> songOfVideo(BuildContext context, VideoItem v) async {
  try {
    var cid = v.cids.isEmpty ? 0 : v.cids.first;
    if (cid == 0) {
      final pages = await BiliApi.I.videoPages(v.aid);
      if (pages.isEmpty) throw ApiError(-1, '没拿到分P信息');
      cid = pages.first.$1;
    }
    return Song.ofVideo(v, cid: cid);
  } catch (e) {
    if (context.mounted) toast(context, '加不了：${errText(e)}');
    return null;
  }
}

/// 加到歌单：选一个已有的，或者新建。返回加了没有（没选就关掉是 false）
Future<bool> addToPlaylistSheet(BuildContext context, List<Song> songs) async {
  if (songs.isEmpty) return false;
  final pls = Music.I.playlists;
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      Widget row(Widget lead, String t, String? sub, String v) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 3),
        leading: lead,
        title: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: sub == null
            ? null
            : Text(
                sub,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
              ),
        onTap: () => Navigator.pop(ctx, v),
      );
      return SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
                child: Text(
                  songs.length == 1
                      ? '把《${songs.first.title}》加到…'
                      : '把这 ${songs.length} 首加到…',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Ty.title(context, 21),
                ),
              ),
              row(
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: cs.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: SizedBox.square(
                    dimension: 48,
                    child: Icon(Icons.add_rounded, color: cs.primary),
                  ),
                ),
                '新建歌单',
                null,
                '',
              ),
              for (final p in pls)
                row(
                  MixCover(own: p.cover, songs: p.songs, size: 48, radius: 13),
                  p.name,
                  '${p.songs.length} 首',
                  p.id,
                ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      );
    },
  );
  if (pick == null || !context.mounted) return false;
  if (pick.isEmpty) {
    final name = await askText(context, '新歌单的名字', hint: '比如：写作业听的');
    if (name == null || name.trim().isEmpty) return false;
    await Music.I.createPlaylist(name.trim(), songs: songs);
    if (context.mounted)
      toast(context, '建好了「${name.trim()}」，放进去 ${songs.length} 首');
    return true;
  }
  final n = await Music.I.addTo(pick, songs);
  if (context.mounted) {
    toast(context, n == 0 ? '都已经在这个歌单里了' : '加进去 $n 首');
  }
  return true;
}

/// 简单的输入框
Future<String?> askText(
  BuildContext context,
  String title, {
  String init = '',
  String hint = '',
}) {
  final c = TextEditingController(text: init);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, c.text),
          child: const Text('好'),
        ),
      ],
    ),
  );
}

/// 这首歌的故事（AI 说的，可能不准）
Future<void> songAboutSheet(BuildContext context, Song s) =>
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
      showDragHandle: true,
      builder: (_) => FractionallySizedBox(heightFactor: 0.8, child: _About(s)),
    );

class _About extends StatefulWidget {
  final Song song;
  const _About(this.song);
  @override
  State<_About> createState() => _AboutState();
}

class _AboutState extends State<_About> {
  final _cancel = CancelToken();
  String _text = '', _err = '';
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _err = '';
    });
    try {
      final t = await Music.I.aiAbout(
        widget.song,
        cancel: _cancel,
        onText: (x) {
          if (mounted) setState(() => _text = x);
        },
      );
      if (mounted) setState(() => _text = t);
    } catch (e) {
      if (mounted && !_cancel.isCancelled) setState(() => _err = errText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: padHome(context, const EdgeInsets.fromLTRB(24, 0, 24, 24)),
      children: [
        Row(
          children: [
            songCover(widget.song.cover, size: 84, height: 56, radius: 14),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('这首歌的故事', style: Ty.title(context, 21)),
                  const SizedBox(height: 2),
                  Text(
                    widget.song.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        if (_err.isNotEmpty) msgView(_err, retry: _run),
        if (_text.isEmpty && _busy && _err.isEmpty)
          const MzShimmer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MzSkel(height: 14),
                SizedBox(height: 12),
                MzSkel(height: 14),
                SizedBox(height: 12),
                MzSkel(height: 14, width: 200),
              ],
            ),
          ),
        if (_text.isNotEmpty) MdView(_text),
        const SizedBox(height: 12),
        Text(
          'AI 凭自己知道的说，可能不准。',
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
      ],
    );
  }
}

// =========================== 迷你播放条 ===========================

/// 底部的迷你播放条：在放东西时才出现。底色跟着封面走，下沿那条细线是进度；
/// 点一下长成「正在听」，左右一划换歌
class MiniPlayer extends StatelessWidget {
  /// 同一个页面里只能有一条带 [hero]（封面飞到大页面）的，多出来的那条要关掉
  final bool hero;
  const MiniPlayer({super.key, this.hero = true});

  @override
  Widget build(BuildContext context) => NowBuilder(
    builder: (context, cur, playing) => cur == null
        // 没在放：高度也要占住导航条那一截。有底栏的页面，列表自己不会再避让
        ? const SafeArea(top: false, child: SizedBox.shrink())
        : SafeArea(top: false, child: _MiniBar(cur, playing, hero)),
  );
}

class _MiniBar extends StatelessWidget {
  final AudioEntry cur;
  final bool playing, hero;
  const _MiniBar(this.cur, this.playing, this.hero);

  @override
  Widget build(BuildContext context) {
    final p = AudioHub.I.player;
    return ToneBuilder(
      cover: cur.cover,
      builder: (context, tone, _, _) {
        final z = context.mz;
        // 一块夜色的斜板，带一点封面的颜色
        final slab = Color.lerp(kNight, tone.accent, z.dark ? 0.26 : 0.14)!;
        const on = Colors.white;
        return Center(
          // 底栏给的高度上限是整页，不写 heightFactor 会把播放条撑满全屏
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
              child: Material(
                color: slab,
                shape: const SlantBorder(radius: 16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => openAudioPage(context),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque, // 字和字之间的空也能划
                    onHorizontalDragEnd: (d) {
                      final v = d.primaryVelocity ?? 0;
                      if (v < -240 && p.hasNext) p.seekToNext();
                      if (v > 240 && p.hasPrevious) p.seekToPrevious();
                    },
                    child: Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(13, 7, 8, 9),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 60,
                                height: 42,
                                child: HeroMode(
                                  enabled: hero,
                                  child: Hero(
                                    tag: nowCoverTag,
                                    child: NowCover(
                                      cover: cur.cover,
                                      tone: tone,
                                      radius: 11,
                                      slant: kSlant,
                                      decode: 72,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      cur.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: on,
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        height: 1.25,
                                      ),
                                    ),
                                    if (cur.artist.isNotEmpty)
                                      Text(
                                        cur.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: on.withValues(alpha: 0.72),
                                          fontSize: 12,
                                          height: 1.3,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              PlayOrb(
                                playing: playing,
                                size: 38,
                                onTap: playing ? p.pause : p.play,
                              ),
                              IconButton(
                                tooltip: '下一首',
                                color: on,
                                disabledColor: on.withValues(alpha: 0.3),
                                icon: const Icon(Icons.skip_next_rounded),
                                onPressed: p.hasNext ? p.seekToNext : null,
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 3,
                          child: IgnorePointer(child: _MiniLine()),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 进度细线。走满一个像素才重画一次
class _MiniLine extends StatelessWidget {
  const _MiniLine();

  @override
  Widget build(BuildContext context) {
    final p = AudioHub.I.player;
    return RepaintBoundary(
      child: StreamBuilder<int>(
        stream: p.positionStream.map((d) {
          final t = p.duration?.inMilliseconds ?? 0;
          return t <= 0 ? 0 : (d.inMilliseconds * 400 ~/ t).clamp(0, 400);
        }).distinct(),
        builder: (context, s) => ColoredBox(
          color: const Color(0x33FFFFFF),
          child: FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: (s.data ?? 0) / 400,
            child: ColoredBox(color: context.mz.fur),
          ),
        ),
      ),
    );
  }
}

/// 播放方式按钮：点一下换下一种
class PlayModeButton extends StatefulWidget {
  const PlayModeButton({super.key});
  @override
  State<PlayModeButton> createState() => _PlayModeButtonState();
}

class _PlayModeButtonState extends State<PlayModeButton> {
  @override
  Widget build(BuildContext context) {
    final m = Music.I.mode;
    return IconButton(
      tooltip: m.label,
      icon: Icon(switch (m) {
        PlayMode.order => Icons.trending_flat_rounded,
        PlayMode.loopAll => Icons.repeat_rounded,
        PlayMode.loopOne => Icons.repeat_one_rounded,
        PlayMode.shuffle => Icons.shuffle_rounded,
      }),
      onPressed: () async {
        final n = m.next;
        await Music.I.applyMode(n);
        if (!context.mounted) return;
        setState(() {});
        toast(context, n.label);
      },
    );
  }
}

/// 喜欢按钮：点上去心会弹一下
class LikeButton extends StatefulWidget {
  final Song song;
  final double size;
  const LikeButton(this.song, {super.key, this.size = 24});
  @override
  State<LikeButton> createState() => _LikeButtonState();
}

class _LikeButtonState extends State<LikeButton>
    with SingleTickerProviderStateMixin {
  late final _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: 1,
  );

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = Music.I.isLiked(widget.song.id);
    return IconButton(
      tooltip: on ? '取消喜欢' : '喜欢',
      iconSize: widget.size,
      icon: ScaleTransition(
        scale: TweenSequence([
          TweenSequenceItem(
            tween: Tween(
              begin: 1.0,
              end: 1.32,
            ).chain(CurveTween(curve: Curves.easeOut)),
            weight: 35,
          ),
          TweenSequenceItem(
            tween: Tween(
              begin: 1.32,
              end: 1.0,
            ).chain(CurveTween(curve: Curves.elasticOut)),
            weight: 65,
          ),
        ]).animate(_pop),
        child: Icon(
          on ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          color: on ? const Color(0xFFEB5B86) : null,
        ),
      ),
      onPressed: () async {
        final now = await Music.I.toggleLike(widget.song);
        if (!mounted) return;
        setState(() {});
        if (now && !calm(this.context))
          _pop.forward(from: 0);
      },
    );
  }
}

// =========================== 首页 ===========================

class MusicHomePage extends StatefulWidget {
  const MusicHomePage({super.key});
  @override
  State<MusicHomePage> createState() => _MusicHomePageState();
}

class _MusicHomePageState extends State<MusicHomePage> {
  List<Song> _lib = const [];
  List<AutoMix> _mixes = const [];
  List<Playlist> _pls = const [];
  List<Song> _liked = const [], _recent = const [];
  int _heard = 0;
  (int, int) _local = (0, 0); // 扫到的本地歌几首、在几个文件夹里
  final _want = TextEditingController();
  bool _ai = false;
  CancelToken? _cancel;
  final _src = LocalTools.I.src;

  @override
  void initState() {
    super.initState();
    _src.addListener(_load); // 开 App 时存档读得慢、扫描在后面跑完：歌到了就刷新
    _load();
  }

  void _load() {
    if (!mounted) return; // 页面已经关了（保存、对话框回来时）
    final lib = Music.I.library();
    setState(() {
      _lib = lib;
      _mixes = Music.I.autoMixes(lib);
      _pls = Music.I.playlists;
      _liked = Music.I.liked;
      _recent = _lately();
      _heard = Music.I.plays.values.fold(0, (a, b) => a + b);
      _local = localCount();
    });
  }

  /// 最近听过的，新的在前。曲库、我喜欢、歌单里的都算
  List<Song> _lately() {
    final last = Music.I.lastPlayed;
    if (last.isEmpty) return const [];
    final pool = <String, Song>{};
    for (final s in [..._lib, ..._liked, for (final p in _pls) ...p.songs]) {
      if (last.containsKey(s.id)) pool.putIfAbsent(s.id, () => s);
    }
    return (pool.values.toList()
          ..sort((a, b) => last[b.id]!.compareTo(last[a.id]!)))
        .take(20)
        .toList();
  }

  Future<void> _open(Widget page) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
    _load();
  }

  @override
  void dispose() {
    _src.removeListener(_load);
    _cancel?.cancel();
    _want.dispose();
    super.dispose();
  }

  Future<void> _aiPick(String want) async {
    want = want.trim();
    if (want.isEmpty || _ai) return;
    if (!AiConfig.current.ready) {
      toast(context, AiConfig.notReadyWhy);
      return;
    }
    // 曲库 + 我喜欢 + 歌单里的在线歌都可以挑
    final pool = <String, Song>{for (final s in _lib) s.id: s};
    for (final s in Music.I.liked) {
      pool.putIfAbsent(s.id, () => s);
    }
    for (final p in _pls) {
      for (final s in p.songs) {
        pool.putIfAbsent(s.id, () => s);
      }
    }
    setState(() => _ai = true);
    _cancel = CancelToken();
    try {
      final (name, songs, why) = await Music.I.aiPick(
        pool.values.toList(),
        want,
        cancel: _cancel,
      );
      if (!mounted) return;
      setState(() => _ai = false);
      await _showPick(name, songs, why);
    } catch (e) {
      if (mounted && !(_cancel?.isCancelled ?? false))
        toast(context, errText(e));
    }
    if (mounted) setState(() => _ai = false);
  }

  Future<void> _showPick(String name, List<Song> songs, String why) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            SongListPage(title: name, songs: songs, note: why, canSave: true),
      ),
    );
    _load();
  }

  Future<void> _study() async {
    final calm = _lib.where(Music.isCalm).toList();
    if (calm.length >= 5) {
      await playSongs(context, calm, mode: PlayMode.shuffle);
      if (mounted) toast(context, '放学习时听的 ${calm.length} 首，随机播放');
      return;
    }
    if (AiConfig.current.ready && _lib.isNotEmpty) {
      await _aiPick('写作业、背书时听的：纯音乐、轻音乐、钢琴、lofi，没有人声或人声很轻，不吵');
      return;
    }
    if (calm.isNotEmpty) {
      await playSongs(context, calm, mode: PlayMode.shuffle);
    } else if (mounted) {
      toast(context, '曲库里没认出纯音乐，下几首或者设好 AI 让它帮你挑');
    }
  }

  Future<void> _playlistMenu(Playlist p) async {
    final i = _pls.indexWhere((x) => x.id == p.id);
    final a = await showModalBottomSheet<String>(
      isScrollControlled: true,
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('改名字和说明'),
                onTap: () => Navigator.pop(ctx, 'edit'),
              ),
              if (i > 0)
                ListTile(
                  leading: const Icon(Icons.arrow_upward_rounded),
                  title: const Text('往上移'),
                  onTap: () => Navigator.pop(ctx, 'up'),
                ),
              if (i < _pls.length - 1)
                ListTile(
                  leading: const Icon(Icons.arrow_downward_rounded),
                  title: const Text('往下移'),
                  onTap: () => Navigator.pop(ctx, 'down'),
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('删掉这个歌单'),
                subtitle: const Text('只删歌单，下载的文件不动'),
                onTap: () => Navigator.pop(ctx, 'del'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || a == null) return;
    switch (a) {
      case 'edit':
        await editPlaylist(context, p);
      case 'up':
        await Music.I.movePlaylist(i, i - 1);
      case 'down':
        await Music.I.movePlaylist(i, i + 1);
      case 'del':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: Text('删掉「${p.name}」？'),
            content: const Text('歌单里的歌和下载的文件都还在，只是这个歌单没了。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('不删'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('删掉'),
              ),
            ],
          ),
        );
        if (ok == true) await Music.I.deletePlaylist(p.id);
    }
    _load();
  }

  Future<void> _newList() async {
    final how = await newPlaylistSheet(context);
    if (how == null || !mounted) return;
    switch (how) {
      case NewList.empty:
        final n = await askText(context, '新歌单的名字', hint: '比如：通勤路上');
        if (n == null || n.trim().isEmpty) return;
        await Music.I.createPlaylist(n.trim());
      case NewList.local:
        final id = await openLocalMusic(context, pick: true);
        // 建好了就直接进去看看
        if (id != null && mounted) await _open(PlaylistPage(id: id));
      case NewList.file:
        await importListFile(context);
    }
    _load();
  }

  Future<void> _openLocal() async {
    await openLocalMusic(context);
    _load();
  }

  Future<void> _bedtime() async {
    await showBedtimeSheet(context, _lib);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      bottomNavigationBar: const MiniPlayer(),
      body: NowBuilder(
        builder: (context, cur, playing) {
          final first = cur != null
              ? Music.songOf(cur)
              : (_recent.isNotEmpty
                    ? _recent.first
                    : (_lib.isEmpty ? null : _lib.first));
          return RefreshIndicator(
            edgeOffset: MediaQuery.paddingOf(context).top + kToolbarHeight,
            onRefresh: () async => _load(),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              child: LayoutBuilder(
                // 整页一层：滚动时只挪位置，不用一帧帧重画
                builder: (context, box) => RepaintBoundary(
                  child: _content(
                    context,
                    box.maxWidth,
                    first,
                    cur != null,
                    playing,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _content(
    BuildContext context,
    double full,
    Song? first,
    bool now,
    bool playing,
  ) {
    final cs = Theme.of(context).colorScheme;
    // 大窗口：内容最宽 1080，页头的颜色照样铺满
    final w = full > 1080 ? 1080.0 : full;
    final edge = (full - w) / 2;
    final pad = (w < 350 ? 14.0 : 18.0) + edge;
    final side = EdgeInsets.symmetric(horizontal: pad);
    final hue = context.mz.music;
    final on = headTone(context, hue).on;
    final empty =
        _lib.isEmpty && _liked.isEmpty && _pls.every((p) => p.songs.isEmpty);
    final hero = first == null
        ? null
        : ContinueCard(
            song: first,
            now: now,
            playing: playing,
            label: now
                ? '正在听'
                : _recent.isNotEmpty
                ? '上次听到'
                : _src.info(first.path)?.own == false
                ? '本地歌'
                : '最新下载',
            onOpen: () {
              if (now) {
                openAudioPage(context);
              } else {
                _resume(first).then((_) {
                  if (context.mounted && AudioHub.I.active)
                    openAudioPage(context);
                });
              }
            },
            onPlay: () => now
                ? (playing
                      ? AudioHub.I.player.pause()
                      : AudioHub.I.player.play())
                : _resume(first),
          );
    final quick = _quick(context);
    final tops = [
      GlassButton(
        icon: Icons.search_rounded,
        tooltip: '按意思搜下过的',
        fg: on,
        onTap: () => _open(const LocalSearchPage()),
      ),
      GlassButton(
        icon: Icons.refresh_rounded,
        tooltip: '刷新曲库',
        fg: on,
        onTap: _load,
      ),
    ];
    final wide = w >= 760;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MzHead(
          hue: hue,
          bite: 104,
          reach: wide ? 0.3 : 0.5,
          over: hero == null
              ? null
              : Padding(
                  padding: side,
                  // 宽屏：大卡在左，快捷和点歌在右
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 5, child: hero),
                            const SizedBox(width: 18),
                            Expanded(
                              flex: 6,
                              child: Column(
                                children: [
                                  quick,
                                  const SizedBox(height: 16),
                                  _ask(context, 0),
                                ],
                              ),
                            ),
                          ],
                        )
                      : hero,
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (MzShell.of(context) != null)
                MzTopBar(fg: on, actions: tops)
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 2, 12, 0),
                  child: Row(
                    children: [
                      if (Navigator.canPop(context)) BackButton(color: on),
                      const Spacer(),
                      for (final a in tops)
                        Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: a,
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(pad + 4, 8, pad + 2, 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '听歌区',
                              style: Ty.hero(context, color: on),
                            ),
                          ),
                          if (!empty)
                            Text(
                              _heard > 0 ? '一共听过 $_heard 次' : '想听哪首点哪首',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: on.withValues(alpha: 0.82),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (!empty)
                      capText(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                RollingNum(
                                  _lib.length,
                                  size: full < 340 ? 46 : 58,
                                  color: on,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  '首',
                                  style: Ty.title(context, 19, color: on),
                                ),
                              ],
                            ),
                            Text(
                              Plat.words('在手机里'),
                              style: TextStyle(
                                fontSize: 13.5,
                                color: on.withValues(alpha: 0.82),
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
        ),
        const SizedBox(height: 14),
        if (empty) ...[
          Padding(
            padding: side,
            child: MzEmpty(
              icon: Icons.library_music_outlined,
              sticker: 'audio',
              hue: context.mz.music,
              title: '曲库还是空的',
              sub:
                  '下载几首 MP3 就会自动出现在这里；在线的歌可以在视频菜单里点「加到歌单」。\n重装过 App 的话，先到已下载里「从下载目录找回记录」。',
            ),
          ),
          Padding(
            padding: side,
            child: LocalEntry(count: _local, onTap: _openLocal),
          ),
        ],
        if (!(wide && hero != null)) ...[
          if (!empty) Padding(padding: side, child: quick),
          const SizedBox(height: 18),
          _ask(context, pad),
        ],
        if (!empty)
          Padding(
            padding: side + const EdgeInsets.only(top: 14),
            child: LocalEntry(count: _local, onTap: _openLocal),
          ),
        if (_recent.length > 1) ...[
          MzSection('最近听过', padding: EdgeInsets.fromLTRB(pad, 24, pad, 12)),
          SizedBox(
            height: RecentCard.h + 8 + tallFor(context, 44),
            child: HDrag(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: side,
                itemCount: _recent.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (context, i) => RecentCard(
                  song: _recent[i],
                  onTap: () => playSongs(
                    context,
                    _recent,
                    start: i,
                  ).then((_) => _load()),
                  onMenu: () =>
                      songMenu(context, _recent[i]).then((_) => _load()),
                ),
              ),
            ),
          ),
        ],
        MzSection(
          '我的歌单',
          padding: EdgeInsets.fromLTRB(pad, 20, pad - 8, 6),
          trailing: TextButton.icon(
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('新建'),
            onPressed: _newList,
          ),
        ),
        if (_liked.isNotEmpty)
          Padding(
            padding: side + const EdgeInsets.only(bottom: 16),
            child: LikedCard(
              songs: _liked,
              onTap: () => _open(SongListPage(title: '我喜欢', songs: _liked)),
              onPlay: () => playSongs(context, _liked),
            ),
          ),
        if (_pls.isEmpty)
          Padding(
            padding: side + const EdgeInsets.only(bottom: 8),
            child: Text(
              '还没有歌单。点「新建」，可以从本地歌里挑，也能导入歌单文件；或者在任意一首歌的菜单里「加到歌单」。',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          )
        else
          Padding(padding: side, child: _grid(context, full - pad * 2)),
        if (_mixes.any((m) => m.key != 'liked')) ...[
          MzSection('自动合集', padding: EdgeInsets.fromLTRB(pad, 24, pad, 12)),
          SizedBox(
            height: 136 + 8 + tallFor(context, 44),
            child: Builder(
              builder: (context) {
                final l = [
                  for (final m in _mixes)
                    if (m.key != 'liked') m,
                ];
                return HDrag(
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: side,
                    itemCount: l.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, i) => ShelfCard(
                      title: l[i].name,
                      sub: l[i].sub,
                      width: 136,
                      cover: (s) =>
                          MixCover(songs: l[i].songs, size: s, skip: i),
                      onPlay: l[i].songs.isEmpty
                          ? null
                          : () => playSongs(context, l[i].songs),
                      onTap: () => _open(
                        SongListPage(
                          title: l[i].name,
                          songs: l[i].songs,
                          note: l[i].sub,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 28),
      ],
    );
  }

  /// 从上次那首接着放，后面跟着最近听过的
  Future<void> _resume(Song s) async {
    final l = _recent.isNotEmpty ? _recent : _lib;
    final i = l.indexWhere((x) => x.id == s.id);
    await playSongs(context, i < 0 ? [s] : l, start: i < 0 ? 0 : i);
    _load();
  }

  Widget _grid(BuildContext context, double w) {
    const gap = 16.0;
    final n = (w / 178).floor().clamp(2, 6);
    final cell = (w - gap * (n - 1)) / n;
    return Wrap(
      spacing: gap,
      runSpacing: 18,
      children: [
        for (final p in _pls)
          ShelfCard(
            title: p.name,
            sub: p.desc.isEmpty
                ? '${p.songs.length} 首'
                : '${p.songs.length} 首 · ${p.desc}',
            width: cell - 0.01,
            cover: (s) =>
                MixCover(own: p.cover, songs: p.songs, size: s, radius: 20),
            onPlay: p.songs.isEmpty
                ? null
                : () => playSongs(context, p.sorted(Music.I.plays)),
            onMenu: () => _playlistMenu(p),
            onTap: () => _open(PlaylistPage(id: p.id)),
          ),
      ],
    );
  }

  Widget _quick(BuildContext context) {
    final z = context.mz;
    final tiles = [
      QuickTile(
        icon: Icons.shuffle_rounded,
        title: '随机放全部',
        sub: '${_lib.length} 首随便来',
        hue: z.find,
        onTap: _lib.isEmpty
            ? null
            : () => playSongs(context, _lib, mode: PlayMode.shuffle),
      ),
      QuickTile(
        icon: Icons.menu_book_rounded,
        title: '学习时听',
        sub: '纯音乐，不吵',
        hue: z.study,
        onTap: _ai ? null : _study,
      ),
      QuickTile(
        icon: Icons.bedtime_rounded,
        title: '睡前模式',
        sub: '定时慢慢停',
        hue: z.ai,
        onTap: _bedtime,
      ),
    ];
    // 字放很大时三格挤不下，改成竖着排
    if (MediaQuery.textScalerOf(context).scale(10) > 13.5) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, x) in tiles.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: x,
            ),
        ],
      );
    }
    return Row(
      children: [
        for (final (i, x) in tiles.indexed) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(child: x),
        ],
      ],
    );
  }

  /// 跟喵说想听什么
  Widget _ask(BuildContext context, double pad) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: pad),
          child: TextField(
            controller: _want,
            enabled: !_ai,
            textInputAction: TextInputAction.send,
            onSubmitted: _aiPick,
            decoration: InputDecoration(
              hintText: tightText(context) ? '想听什么' : '想听什么，跟喵说',
              filled: true,
              fillColor: context.mz.card,
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: context.mz.edge),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: context.mz.edge),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: cs.primary, width: 1.5),
              ),
              prefixIcon: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: CatFood.on
                    ? Padding(
                        padding: const EdgeInsets.all(5),
                        child: ClipOval(
                          child: Image.asset(
                            CatFood.asset('sing'),
                            width: 36,
                            height: 36,
                            cacheWidth: 120,
                          ),
                        ),
                      )
                    : Icon(
                        Icons.auto_awesome_rounded,
                        size: 20,
                        color: cs.primary,
                      ),
              ),
              suffixIcon: _ai
                  ? const Padding(
                      padding: EdgeInsets.all(14),
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: IconButton(
                        tooltip: '让 AI 挑歌',
                        icon: Icon(
                          Icons.arrow_upward_rounded,
                          color: cs.primary,
                        ),
                        onPressed: () => _aiPick(_want.text),
                      ),
                    ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: tallFor(context, 42),
          child: HDrag(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: pad),
              children: [
                for (final t in const [
                  '专注学习',
                  '放松一下',
                  '运动燃起来',
                  '睡前安静',
                  '下雨天',
                  '心情不好',
                  '开心',
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Center(
                      child: MzChip(t, onTap: _ai ? null : () => _aiPick(t)),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 改歌单名字、说明、封面
Future<void> editPlaylist(BuildContext context, Playlist p) async {
  final name = TextEditingController(text: p.name);
  final desc = TextEditingController(text: p.desc);
  var cover = p.cover;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('编辑歌单'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  final c = await _pickCover(ctx, p);
                  if (c == null) return;
                  // 这次对话框里先挑过一张又换了，前一张没用了
                  final prev = cover;
                  set(() => cover = c);
                  if (prev != p.cover && prev != c) await _dropCover(prev);
                },
                child: Column(
                  children: [
                    songCover(
                      cover.isNotEmpty ? cover : _firstCover(p.songs),
                      size: 110,
                      radius: 12,
                    ),
                    const SizedBox(height: 4),
                    const Text('点一下换封面', style: TextStyle(fontSize: 12)),
                  ],
                ),
              ),
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: '名字'),
              ),
              TextField(
                controller: desc,
                maxLines: 2,
                decoration: const InputDecoration(labelText: '说明（可以不写）'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );
  // v1.4-D：自己挑的封面图，按了保存才删旧的；取消就把刚挑的删掉
  if (ok != true) {
    if (cover != p.cover) await _dropCover(cover);
    return;
  }
  final old = p.cover;
  if (name.text.trim().isNotEmpty) p.name = name.text.trim();
  p.desc = desc.text.trim();
  p.cover = cover;
  await Music.I.savePlaylist(p);
  if (old != cover) await _dropCover(old);
}

Future<Directory> _coverDir() async => Directory(
  '${(await getApplicationSupportDirectory()).path}/playlist_covers',
);

/// 删掉从相册挑来、现在没用了的封面。只删喵载自己拷的那份，封面也可能是用户歌旁边的图
Future<void> _dropCover(String path) async {
  try {
    final dir = (await _coverDir()).path;
    if (path.startsWith('$dir/')) await File(path).delete();
  } catch (_) {}
}

/// 选封面：用歌单里某首的封面，或者从相册挑一张；返回空串 = 用第一首的
Future<String?> _pickCover(BuildContext context, Playlist p) async {
  final covers = <String>{
    for (final s in p.songs)
      if (s.cover.isNotEmpty) s.cover,
  }.take(12).toList();
  final a = await showModalBottomSheet<String>(
    isScrollControlled: true,
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.photo_outlined),
                title: Text(Plat.words('从手机里挑一张图')),
                onTap: () => Navigator.pop(ctx, '@pick'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.restart_alt_rounded),
                title: const Text('用第一首歌的封面'),
                onTap: () => Navigator.pop(ctx, ''),
              ),
              if (covers.isNotEmpty) ...[
                const Text('或者用歌单里某首的封面'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in covers)
                      InkWell(
                        onTap: () => Navigator.pop(ctx, c),
                        child: songCover(c, size: 64),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
  if (a != '@pick') return a;
  try {
    final files = await FilePicker.pickFiles(
      type: FileType.image,
      dialogTitle: '选歌单封面',
      darwinOptions: jpegOnIos,
    );
    if (files.isEmpty) return null;
    final dir = await _coverDir();
    await dir.create(recursive: true);
    final f = File(
      '${dir.path}/${p.id}_${DateTime.now().millisecondsSinceEpoch}.img',
    );
    await f.writeAsBytes(await files.first.xFile.readAsBytes());
    return f.path;
  } catch (e) {
    if (context.mounted) toast(context, '没选成：${errText(e)}');
    return null;
  }
}

// =========================== 歌单 / 合集页 ===========================

/// 歌单页：按设置排序、拖动调整顺序、移除、改信息
class PlaylistPage extends StatefulWidget {
  final String id;
  const PlaylistPage({super.key, required this.id});
  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage> {
  Playlist? _p;
  bool _edit = false;

  /// 找不到文件的歌：挪走了、删了、U 盘拔了
  Set<String> _gone = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    if (!mounted) return;
    final l = Music.I.playlists.where((x) => x.id == widget.id);
    setState(() => _p = l.isEmpty ? null : l.first);
    unawaited(_check());
  }

  Future<void> _check() async {
    final paths = [
      for (final s in _p?.songs ?? const <Song>[])
        if (s.local) s.path,
    ];
    if (paths.isEmpty) return;
    final gone = await compute(missingFiles, paths);
    if (mounted && !setEquals(gone, _gone)) setState(() => _gone = gone);
  }

  Future<void> _save() async {
    await Music.I.savePlaylist(_p!);
    _load();
  }

  Future<void> _add() async {
    await openLocalMusic(context, into: _p);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    if (p == null) {
      return Scaffold(appBar: HueBar((z) => z.music), body: msgView('这个歌单不在了'));
    }
    final cs = Theme.of(context).colorScheme;
    final plays = Music.I.plays;
    final songs = p.sorted(plays);
    if (_edit) {
      return Scaffold(
        appBar: HueBar(
          (z) => z.music,
          title: const Text('拖动调整顺序'),
          actions: [
            TextButton(
              onPressed: () => setState(() => _edit = false),
              child: const Text('好了'),
            ),
          ],
        ),
        bottomNavigationBar: const MiniPlayer(),
        body: ReorderableListView.builder(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          itemCount: p.songs.length,
          onReorder: (a, b) async {
            if (b > a) b--;
            final s = p.songs.removeAt(a);
            p.songs.insert(b, s);
            await _save();
          },
          itemBuilder: (context, i) => ListTile(
            key: ValueKey(p.songs[i].id),
            leading: SongArt(
              p.songs[i],
              width: 64,
              height: 44,
              radius: 11,
            ),
            title: Text(
              p.songs[i].title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.drag_handle_rounded),
          ),
        ),
      );
    }
    final tone = p.cover.isNotEmpty ? p.cover : _firstCover(p.songs);
    return SongsScaffold(
      title: p.name,
      actions: [
        PopupMenuButton<SongSort>(
          tooltip: '排序',
          icon: const Icon(Icons.sort_rounded),
          initialValue: p.sort,
          onSelected: (s) async {
            p.sort = s;
            await _save();
          },
          itemBuilder: (_) => [
            for (final s in SongSort.values)
              PopupMenuItem(value: s, child: Text(s.label)),
          ],
        ),
        PopupMenuButton<String>(
          onSelected: (a) async {
            if (a == 'edit') {
              await editPlaylist(context, p);
              _load();
            } else if (a == 'order') {
              if (p.sort != SongSort.custom) {
                p.songs
                  ..clear()
                  ..addAll(songs);
                p.sort = SongSort.custom;
                await _save();
              }
              setState(() => _edit = true);
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'edit', child: Text('改名字、说明、封面')),
            PopupMenuItem(value: 'order', child: Text('手动调整顺序')),
          ],
        ),
      ],
      header: ListHeader(
        title: p.name,
        note: p.desc,
        meta: [
          '${p.songs.length} 首',
          if (_gone.isNotEmpty)
            '${p.songs.where((s) => _gone.contains(s.path)).length} 首找不到文件',
          p.sort.label,
        ].join(' · '),
        toneCover: tone,
        cover: (s) =>
            MixCover(own: p.cover, songs: p.songs, size: s, radius: 22),
        actions: [
          MzButton(
            '播放',
            icon: Icons.play_arrow_rounded,
            onTap: songs.isEmpty ? null : () => playSongs(context, songs),
          ),
          FilledButton.tonalIcon(
            style: _soft(cs),
            icon: const Icon(Icons.shuffle_rounded, size: 20),
            label: const Text('随机'),
            onPressed: songs.isEmpty
                ? null
                : () => playSongs(context, songs, mode: PlayMode.shuffle),
          ),
          const PlayModeButton(),
        ],
      ),
      extra: _AddRow(onTap: _add),
      empty: MzEmpty(
        icon: Icons.queue_music_rounded,
        hue: context.mz.music,
        title: '还是空的',
        sub: '点上面的「加歌」挑几首；也可以在任意视频的菜单里点「加到歌单」。',
      ),
      songs: songs,
      plays: plays,
      gone: _gone,
      onRemove: (s) async {
        p.songs.removeWhere((x) => x.id == s.id);
        await _save();
      },
    );
  }
}

/// 歌单最上面的「加歌」：和下面的歌排成一样的一行
class _AddRow extends StatelessWidget {
  final VoidCallback onTap;
  const _AddRow({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) => Padding(
        padding: EdgeInsets.symmetric(horizontal: 8 + wideInset(box.maxWidth)),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12).copyWith(top: 8, bottom: 8),
              child: Row(
                children: [
                  Container(
                    width: 72,
                    height: 48,
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.add_rounded, color: cs.primary),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '加歌',
                          style: TextStyle(fontSize: 15.5, color: cs.onSurface),
                        ),
                        Text('从本地歌、下载过的歌里挑', style: Ty.sub(context)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 次要按钮：淡底深字，不跟「播放」抢
ButtonStyle _soft(ColorScheme cs) => FilledButton.styleFrom(
  backgroundColor: cs.onSurface.withValues(alpha: 0.09),
  foregroundColor: cs.onSurface,
);

/// 歌单页、合集页的架子：页头跟着滚走，滚过去后顶上才出名字
class SongsScaffold extends StatefulWidget {
  final String title;
  final List<Widget> actions;
  final Widget header;
  final Widget? extra; // 页头下面，比如搜索框
  final Widget empty;
  final List<Song> songs;
  final Map<String, int> plays;

  /// 找不到文件的位置
  final Set<String> gone;
  final ValueChanged<Song>? onRemove;
  const SongsScaffold({
    super.key,
    required this.title,
    required this.actions,
    required this.header,
    this.extra,
    required this.empty,
    required this.songs,
    required this.plays,
    this.gone = const {},
    this.onRemove,
  });
  @override
  State<SongsScaffold> createState() => _SongsScaffoldState();
}

class _SongsScaffoldState extends State<SongsScaffold> {
  final _sc = ScrollController();
  bool _past = false;

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      final v = _sc.offset > 140;
      if (v != _past) setState(() => _past = v);
    });
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = headTone(context, context.mz.music);
    return Scaffold(
      extendBodyBehindAppBar: true,
      // 滚过页头才出现底色和名字
      appBar: AppBar(
        backgroundColor: _past ? tone.bg : tone.bg.withValues(alpha: 0),
        foregroundColor: tone.on,
        titleTextStyle: Ty.title(context, 23, color: tone.on),
        systemOverlayStyle: headBars(context, tone.on),
        title: _past ? Text(widget.title) : null,
        actions: widget.actions,
      ),
      bottomNavigationBar: const MiniPlayer(),
      body: LayoutBuilder(
        builder: (context, box) => NowTiles(
          builder: (context, now, playing) => CustomScrollView(
            controller: _sc,
            slivers: [
              SliverToBoxAdapter(child: widget.header),
              if (widget.extra != null) SliverToBoxAdapter(child: widget.extra),
              if (widget.songs.isEmpty)
                SliverToBoxAdapter(child: widget.empty)
              else
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    8 + wideInset(box.maxWidth),
                    0,
                    8 + wideInset(box.maxWidth),
                    20,
                  ),
                  sliver: SliverList.builder(
                    itemCount: widget.songs.length,
                    itemBuilder: (context, i) {
                      final s = widget.songs[i];
                      return SongTile(
                        song: s,
                        plays: widget.plays[s.id] ?? 0,
                        now: s.id == now,
                        playing: playing,
                        note: widget.gone.contains(s.path) ? '找不到文件' : '',
                        onTap: () => playSongs(context, widget.songs, start: i),
                        onRemove: widget.onRemove == null
                            ? null
                            : () => widget.onRemove!(s),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 长按一首歌出来的菜单
Future<void> songMenu(BuildContext context, Song song) async {
  final a = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    builder: (ctx) => SafeArea(
      child: SheetScroll(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: SongArt(song, width: 64, height: 44, radius: 11),
              title: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: song.artist.isEmpty ? null : Text(song.artist),
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add_rounded),
              title: const Text('加到歌单'),
              onTap: () => Navigator.pop(ctx, 'add'),
            ),
            ListTile(
              leading: Icon(
                Music.I.isLiked(song.id)
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
              ),
              title: Text(Music.I.isLiked(song.id) ? '取消喜欢' : '喜欢'),
              onTap: () => Navigator.pop(ctx, 'like'),
            ),
            ListTile(
              leading: const Icon(Icons.auto_stories_outlined),
              title: const Text('这首歌的故事（AI）'),
              onTap: () => Navigator.pop(ctx, 'about'),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    ),
  );
  if (a != null && context.mounted) await _songAct(context, song, a);
}

Future<void> _songAct(BuildContext context, Song song, String a) async {
  switch (a) {
    case 'add':
      await addToPlaylistSheet(context, [song]);
    case 'like':
      final on = await Music.I.toggleLike(song);
      if (context.mounted) toast(context, on ? '加到「我喜欢」' : '从「我喜欢」拿掉了');
    case 'about':
      await songAboutSheet(context, song);
  }
}

/// 一首歌的一行：点了从这首开始放，右边是菜单。正在放的那首换颜色、封面上跳小音柱
class SongTile extends StatelessWidget {
  final Song song;
  final int plays;
  final bool now, playing;
  final VoidCallback onTap;
  final VoidCallback? onRemove, onLongPress;

  /// 多选时：勾没勾上（右边的菜单换成勾）。null = 没在多选
  final bool? picked;

  /// 歌手后面多写一句，比如「已经在歌单里」
  final String note;
  const SongTile({
    super.key,
    required this.song,
    required this.onTap,
    this.plays = 0,
    this.now = false,
    this.playing = false,
    this.onRemove,
    this.onLongPress,
    this.picked,
    this.note = '',
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sub = [
      if (song.artist.isNotEmpty) song.artist,
      if (!song.local) '在线',
      if (plays > 0) '听过 $plays 次',
      if (note.isNotEmpty) note,
    ].join(' · ');
    return Material(
      color: now ? cs.primary.withValues(alpha: 0.10) : Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 0, 8),
          child: Row(
            children: [
              SizedBox(
                width: 72,
                height: 48,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    SongArt(song, width: 72, height: 48, radius: 12),
                    if (now)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Center(
                          child: EqBars(playing: playing, color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        color: now ? cs.primary : cs.onSurface,
                        fontWeight: now ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    if (sub.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (picked != null)
                PickMark(picked!)
              else
                PopupMenuButton<String>(
                  iconColor: cs.onSurfaceVariant,
                  onSelected: (a) => a == 'remove'
                      ? onRemove?.call()
                      : _songAct(context, song, a),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'add', child: Text('加到歌单')),
                    PopupMenuItem(
                      value: 'like',
                      child: Text(Music.I.isLiked(song.id) ? '取消喜欢' : '喜欢'),
                    ),
                    const PopupMenuItem(
                      value: 'about',
                      child: Text('这首歌的故事（AI）'),
                    ),
                    if (onRemove != null)
                      const PopupMenuItem(
                        value: 'remove',
                        child: Text('从这个歌单移除'),
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一串歌（自动合集 / AI 挑的）：能搜、能播、能整串存成歌单
class SongListPage extends StatefulWidget {
  final String title;
  final List<Song> songs;
  final String note;

  /// AI 挑的：显示「存成歌单」
  final bool canSave;
  const SongListPage({
    super.key,
    required this.title,
    required this.songs,
    this.note = '',
    this.canSave = false,
  });
  @override
  State<SongListPage> createState() => _SongListPageState();
}

class _SongListPageState extends State<SongListPage> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final plays = Music.I.plays;
    final q = _q.toLowerCase();
    final shown = q.isEmpty
        ? widget.songs
        : widget.songs
              .where((s) => '${s.title} ${s.artist}'.toLowerCase().contains(q))
              .toList();
    return SongsScaffold(
      title: widget.title,
      actions: [
        IconButton(
          tooltip: '全部加到歌单',
          icon: const Icon(Icons.playlist_add_rounded),
          onPressed: shown.isEmpty
              ? null
              : () => addToPlaylistSheet(context, shown),
        ),
      ],
      header: ListHeader(
        title: widget.title,
        note: widget.note == '${widget.songs.length} 首' ? '' : widget.note,
        meta: '${widget.songs.length} 首',
        toneCover: _firstCover(widget.songs),
        cover: (s) => MixCover(songs: widget.songs, size: s, radius: 22),
        actions: [
          MzButton(
            '播放',
            icon: Icons.play_arrow_rounded,
            onTap: shown.isEmpty ? null : () => playSongs(context, shown),
          ),
          FilledButton.tonalIcon(
            style: _soft(cs),
            icon: const Icon(Icons.shuffle_rounded, size: 20),
            label: const Text('随机'),
            onPressed: shown.isEmpty
                ? null
                : () => playSongs(context, shown, mode: PlayMode.shuffle),
          ),
          if (widget.canSave)
            FilledButton.tonalIcon(
              style: _soft(cs),
              icon: const Icon(Icons.save_alt_rounded, size: 20),
              label: const Text('存成歌单'),
              onPressed: () async {
                await Music.I.createPlaylist(
                  widget.title,
                  songs: widget.songs,
                  desc: widget.note,
                );
                if (context.mounted) toast(context, '存好了「${widget.title}」');
              },
            ),
        ],
      ),
      extra: widget.songs.length <= 12
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: '搜歌名或 UP',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                onChanged: (v) => setState(() => _q = v.trim()),
              ),
            ),
      empty: MzEmpty(
        sticker: 'search',
        icon: Icons.search_off_rounded,
        hue: context.mz.music,
        title: q.isEmpty ? '这里还没有歌' : '没搜到「$_q」',
        sub: q.isEmpty ? '下载几首，或者在歌的菜单里点「喜欢」，就会出现在这里。' : '换个词试试，歌名和 UP 都能搜。',
      ),
      songs: shown,
      plays: plays,
    );
  }
}
