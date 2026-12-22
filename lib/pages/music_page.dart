// v1.4-D：听歌区界面。首页（AI 点歌、自动合集、我的歌单）、歌单页、加到歌单、这首歌的故事、迷你播放条。
import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../ai.dart';
import '../api.dart';
import '../md_view.dart';
import '../media.dart';
import '../music.dart';
import '../ui.dart';
import '../widgets.dart';
import 'assist_page.dart';
import 'audio_page.dart';
import 'bedtime_page.dart';
import 'study_page.dart' show errText, msgView;
import '../adapt.dart';

void openMusic(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => const MusicHomePage()),
);

/// 封面：网络图、本机图，都没有就放个音符
Widget songCover(String c, {double size = 48, double radius = 8}) {
  Widget fallback(BuildContext context) => Container(
    width: size,
    height: size,
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: Icon(Icons.music_note_rounded, size: size * 0.5),
  );
  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: Builder(
      builder: (context) {
        if (c.startsWith('http')) {
          return Image.network(
            httpsUrl(c),
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth: (size * 3).round(),
            errorBuilder: (_, _, _) => fallback(context),
          );
        }
        if (c.isNotEmpty && File(c).existsSync()) {
          return Image.file(
            File(c),
            width: size,
            height: size,
            fit: BoxFit.cover,
          );
        }
        return fallback(context);
      },
    ),
  );
}

String _firstCover(List<Song> l) => l
    .firstWhere((s) => s.cover.isNotEmpty, orElse: () => const Song(title: ''))
    .cover;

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

/// 加到歌单：选一个已有的，或者新建
Future<void> addToPlaylistSheet(BuildContext context, List<Song> songs) async {
  if (songs.isEmpty) return;
  final pls = Music.I.playlists;
  final pick = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            title: Text(
              songs.length == 1
                  ? '把《${songs.first.title}》加到…'
                  : '把这 ${songs.length} 首加到…',
            ),
          ),
          ListTile(
            leading: const Icon(Icons.add_rounded),
            title: const Text('新建歌单'),
            onTap: () => Navigator.pop(ctx, ''),
          ),
          for (final p in pls)
            ListTile(
              leading: songCover(
                p.cover.isNotEmpty ? p.cover : _firstCover(p.songs),
                size: 40,
              ),
              title: Text(p.name),
              subtitle: Text('${p.songs.length} 首'),
              onTap: () => Navigator.pop(ctx, p.id),
            ),
        ],
      ),
    ),
  );
  if (pick == null || !context.mounted) return;
  if (pick.isEmpty) {
    final name = await askText(context, '新歌单的名字', hint: '比如：写作业听的');
    if (name == null || name.trim().isEmpty) return;
    await Music.I.createPlaylist(name.trim(), songs: songs);
    if (context.mounted)
      toast(context, '建好了「${name.trim()}」，放进去 ${songs.length} 首');
    return;
  }
  final n = await Music.I.addTo(pick, songs);
  if (context.mounted) {
    toast(context, n == 0 ? '都已经在这个歌单里了' : '加进去 $n 首');
  }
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
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      children: [
        Text('这首歌的故事', style: serifStyle(19, color: cs.onSurface)),
        Text(widget.song.title, style: TextStyle(color: cs.onSurfaceVariant)),
        const SizedBox(height: 12),
        if (_err.isNotEmpty) msgView(_err, retry: _run),
        if (_text.isEmpty && _busy && _err.isEmpty)
          const LinearProgressIndicator(),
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

/// 底部的迷你播放条：在放东西时才出现，点一下打开「正在听」
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    // v1.4-D：一开始放歌就出现（以前要等页面别的地方刷新才出来）
    valueListenable: AudioHub.I.changed,
    builder: (context, _, _) => _bar(context),
  );

  Widget _bar(BuildContext context) {
    final hub = AudioHub.I;
    // 没在放：高度也要占住导航条那一截。有底栏的页面，列表自己不会再避让
    const idle = SafeArea(top: false, child: SizedBox.shrink());
    if (!hub.active) return idle;
    final p = hub.player;
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: StreamBuilder<int?>(
        stream: p.currentIndexStream,
        builder: (context, _) {
          final cur = hub.current;
          if (cur == null) return const SizedBox.shrink();
          return Material(
            color: cs.surfaceContainerHigh,
            child: InkWell(
              onTap: () => openAudioPage(context),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                child: Row(
                  children: [
                    songCover(cur.cover, size: 40),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        // 底栏给的高度上限是整页，不写 min 会把播放条撑满全屏
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            cur.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (cur.artist.isNotEmpty)
                            Text(
                              cur.artist,
                              maxLines: 1,
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                        ],
                      ),
                    ),
                    StreamBuilder<bool>(
                      stream: p.playingStream,
                      builder: (context, snap) {
                        final on = snap.data ?? false;
                        return IconButton(
                          tooltip: on ? '暂停' : '播放',
                          icon: Icon(
                            on ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          ),
                          onPressed: on ? p.pause : p.play,
                        );
                      },
                    ),
                    IconButton(
                      tooltip: '下一首',
                      icon: const Icon(Icons.skip_next_rounded),
                      onPressed: p.hasNext ? p.seekToNext : null,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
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

/// 喜欢按钮
class LikeButton extends StatefulWidget {
  final Song song;
  const LikeButton(this.song, {super.key});
  @override
  State<LikeButton> createState() => _LikeButtonState();
}

class _LikeButtonState extends State<LikeButton> {
  @override
  Widget build(BuildContext context) {
    final on = Music.I.isLiked(widget.song.id);
    return IconButton(
      tooltip: on ? '取消喜欢' : '喜欢',
      icon: Icon(
        on ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        color: on ? Colors.pinkAccent : null,
      ),
      onPressed: () async {
        await Music.I.toggleLike(widget.song);
        if (mounted) setState(() {});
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
  final _want = TextEditingController();
  bool _ai = false;
  CancelToken? _cancel;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    if (!mounted) return; // 页面已经关了（保存、对话框回来时）
    final lib = Music.I.library();
    setState(() {
      _lib = lib;
      _mixes = Music.I.autoMixes(lib);
      _pls = Music.I.playlists;
    });
  }

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('听歌区'),
        actions: [
          IconButton(
            tooltip: '按意思搜下过的',
            icon: const Icon(Icons.search_rounded),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LocalSearchPage()),
            ),
          ),
          IconButton(
            tooltip: '刷新曲库',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _load,
          ),
        ],
      ),
      bottomNavigationBar: const MiniPlayer(),
      body: RefreshIndicator(
        onRefresh: () async => _load(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            // AI 点歌
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.auto_awesome_rounded, color: cs.primary),
                        const SizedBox(width: 8),
                        Text(
                          '想听什么，跟喵说',
                          style: serifStyle(17, color: cs.onSurface),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _want,
                      enabled: !_ai,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _aiPick,
                      decoration: InputDecoration(
                        hintText: '比如：下雨天写数学作业、跑步、睡前',
                        isDense: true,
                        border: const OutlineInputBorder(),
                        suffixIcon: _ai
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : IconButton(
                                icon: const Icon(Icons.send_rounded),
                                onPressed: () => _aiPick(_want.text),
                              ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final t in const [
                          '专注学习',
                          '放松一下',
                          '运动燃起来',
                          '睡前安静',
                          '心情不好',
                          '开心',
                        ])
                          ActionChip(
                            label: Text(t),
                            onPressed: _ai ? null : () => _aiPick(t),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    icon: const Icon(Icons.shuffle_rounded),
                    label: const Text('随机放全部'),
                    onPressed: _lib.isEmpty
                        ? null
                        : () =>
                              playSongs(context, _lib, mode: PlayMode.shuffle),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    icon: const Icon(Icons.menu_book_rounded),
                    label: const Text('学习时听'),
                    onPressed: _ai ? null : _study,
                  ),
                ),
              ],
            ),
            // v1.5：睡前模式
            const SizedBox(height: 8),
            FilledButton.tonalIcon(
              icon: const Icon(Icons.bedtime_rounded),
              label: const Text('睡前模式：安静的歌 + 定时慢慢停'),
              onPressed: () async {
                await showBedtimeSheet(context, _lib);
                _load();
              },
            ),
            if (_lib.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  '曲库还是空的。下载几首 MP3 就会自动出现在这里；在线的歌可以在视频菜单里点「加到歌单」。\n'
                  '重装过 App 的话，先到已下载里「从下载目录找回记录」。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
            if (_mixes.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('自动合集', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              SizedBox(
                height: 120 + tallFor(context, 58), // 封面 120，下面是字
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _mixes.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, i) {
                    final m = _mixes[i];
                    return SizedBox(
                      width: 120,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => SongListPage(
                                title: m.name,
                                songs: m.songs,
                                note: m.sub,
                              ),
                            ),
                          );
                          _load();
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Stack(
                              children: [
                                songCover(
                                  _firstCover(m.songs),
                                  size: 120,
                                  radius: 12,
                                ),
                                Positioned(
                                  right: 4,
                                  bottom: 4,
                                  child: IconButton.filledTonal(
                                    tooltip: '播放',
                                    iconSize: 20,
                                    icon: const Icon(Icons.play_arrow_rounded),
                                    onPressed: () =>
                                        playSongs(context, m.songs),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              m.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              m.sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: cs.onSurfaceVariant,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '我的歌单',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.add_rounded),
                  label: const Text('新建'),
                  onPressed: () async {
                    final n = await askText(context, '新歌单的名字', hint: '比如：通勤路上');
                    if (n == null || n.trim().isEmpty) return;
                    await Music.I.createPlaylist(n.trim());
                    _load();
                  },
                ),
              ],
            ),
            if (_pls.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '还没有歌单。点「新建」，或者在任意一首歌的菜单里「加到歌单」。',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ),
            for (final p in _pls)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: songCover(
                  p.cover.isNotEmpty ? p.cover : _firstCover(p.songs),
                  size: 52,
                ),
                title: Text(p.name),
                subtitle: Text(
                  p.desc.isEmpty
                      ? '${p.songs.length} 首'
                      : '${p.songs.length} 首 · ${p.desc}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: '播放',
                  icon: const Icon(Icons.play_circle_outline_rounded),
                  onPressed: p.songs.isEmpty
                      ? null
                      : () => playSongs(context, p.sorted(Music.I.plays)),
                ),
                onLongPress: () => _playlistMenu(p),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => PlaylistPage(id: p.id)),
                  );
                  _load();
                },
              ),
          ],
        ),
      ),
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
                  if (prev != p.cover &&
                      prev != c &&
                      prev.contains('playlist_covers')) {
                    try {
                      await File(prev).delete();
                    } catch (_) {}
                  }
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
  Future<void> drop(String path) async {
    if (path.isEmpty || path == p.cover || !path.contains('playlist_covers')) {
      return;
    }
    try {
      await File(path).delete();
    } catch (_) {}
  }

  if (ok != true) {
    await drop(cover);
    return;
  }
  final old = p.cover;
  if (name.text.trim().isNotEmpty) p.name = name.text.trim();
  p.desc = desc.text.trim();
  p.cover = cover;
  await Music.I.savePlaylist(p);
  if (old != cover && old.contains('playlist_covers')) {
    try {
      await File(old).delete();
    } catch (_) {}
  }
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
                title: const Text('从手机里挑一张图'),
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
    );
    if (files.isEmpty) return null;
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/playlist_covers',
    );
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

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    if (!mounted) return;
    final l = Music.I.playlists.where((x) => x.id == widget.id);
    setState(() => _p = l.isEmpty ? null : l.first);
  }

  Future<void> _save() async {
    await Music.I.savePlaylist(_p!);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    if (p == null) {
      return Scaffold(appBar: AppBar(), body: msgView('这个歌单不在了'));
    }
    final cs = Theme.of(context).colorScheme;
    final plays = Music.I.plays;
    final songs = p.sorted(plays);
    final head = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          songCover(
            p.cover.isNotEmpty ? p.cover : _firstCover(p.songs),
            size: 96,
            radius: 12,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(p.name, style: serifStyle(20, color: cs.onSurface)),
                if (p.desc.isNotEmpty)
                  Text(p.desc, style: TextStyle(color: cs.onSurfaceVariant)),
                Text(
                  '${p.songs.length} 首 · ${p.sort.label}',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('播放'),
                      onPressed: songs.isEmpty
                          ? null
                          : () => playSongs(context, songs),
                    ),
                    const SizedBox(width: 4),
                    const PlayModeButton(),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(_edit ? '拖动调整顺序' : '歌单'),
        actions: [
          if (_edit)
            TextButton(
              onPressed: () => setState(() => _edit = false),
              child: const Text('好了'),
            )
          else ...[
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
        ],
      ),
      bottomNavigationBar: const MiniPlayer(),
      body: _edit
          ? ReorderableListView.builder(
              header: head,
              itemCount: p.songs.length,
              onReorder: (a, b) async {
                if (b > a) b--;
                final s = p.songs.removeAt(a);
                p.songs.insert(b, s);
                await _save();
              },
              itemBuilder: (context, i) => ListTile(
                key: ValueKey(p.songs[i].id),
                leading: songCover(p.songs[i].cover, size: 40),
                title: Text(
                  p.songs[i].title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.drag_handle_rounded),
              ),
            )
          : ListView(
              children: [
                head,
                if (songs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '还是空的。在听歌区的合集里，或者任意视频的菜单里点「加到歌单」。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant),
                    ),
                  ),
                for (var i = 0; i < songs.length; i++)
                  SongTile(
                    song: songs[i],
                    plays: plays[songs[i].id] ?? 0,
                    onTap: () => playSongs(context, songs, start: i),
                    onRemove: () async {
                      p.songs.removeWhere((x) => x.id == songs[i].id);
                      await _save();
                    },
                  ),
              ],
            ),
    );
  }
}

/// 一首歌的一行：点了从这首开始放，右边是菜单
class SongTile extends StatelessWidget {
  final Song song;
  final int plays;
  final VoidCallback onTap;
  final VoidCallback? onRemove;
  const SongTile({
    super.key,
    required this.song,
    required this.onTap,
    this.plays = 0,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final sub = [
      if (song.artist.isNotEmpty) song.artist,
      if (!song.local) '在线',
      if (plays > 0) '听过 $plays 次',
    ].join(' · ');
    return ListTile(
      leading: songCover(song.cover, size: 44),
      title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: sub.isEmpty
          ? null
          : Text(
              sub,
              maxLines: 1,
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
      onTap: onTap,
      trailing: PopupMenuButton<String>(
        onSelected: (a) async {
          switch (a) {
            case 'add':
              await addToPlaylistSheet(context, [song]);
            case 'like':
              final on = await Music.I.toggleLike(song);
              if (context.mounted) toast(context, on ? '加到「我喜欢」' : '从「我喜欢」拿掉了');
            case 'about':
              await songAboutSheet(context, song);
            case 'remove':
              onRemove?.call();
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'add', child: Text('加到歌单')),
          PopupMenuItem(
            value: 'like',
            child: Text(Music.I.isLiked(song.id) ? '取消喜欢' : '喜欢'),
          ),
          const PopupMenuItem(value: 'about', child: Text('这首歌的故事（AI）')),
          if (onRemove != null)
            const PopupMenuItem(value: 'remove', child: Text('从这个歌单移除')),
        ],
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
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: '全部加到歌单',
            icon: const Icon(Icons.playlist_add_rounded),
            onPressed: shown.isEmpty
                ? null
                : () => addToPlaylistSheet(context, shown),
          ),
        ],
      ),
      bottomNavigationBar: const MiniPlayer(),
      body: ListView(
        children: [
          if (widget.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Text(
                widget.note,
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Row(
              children: [
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('播放'),
                  onPressed: shown.isEmpty
                      ? null
                      : () => playSongs(context, shown),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.shuffle_rounded),
                  label: const Text('随机'),
                  onPressed: shown.isEmpty
                      ? null
                      : () => playSongs(context, shown, mode: PlayMode.shuffle),
                ),
                if (widget.canSave) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.save_alt_rounded),
                    label: const Text('存成歌单'),
                    onPressed: () async {
                      await Music.I.createPlaylist(
                        widget.title,
                        songs: widget.songs,
                        desc: widget.note,
                      );
                      if (context.mounted)
                        toast(context, '存好了「${widget.title}」');
                    },
                  ),
                ],
              ],
            ),
          ),
          if (widget.songs.length > 12)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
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
          for (var i = 0; i < shown.length; i++)
            SongTile(
              song: shown[i],
              plays: plays[shown[i].id] ?? 0,
              onTap: () => playSongs(context, shown, start: i),
            ),
        ],
      ),
    );
  }
}

/// 「正在听」页上的一排：播放方式、喜欢、加到歌单、这首歌的故事
class NowPlayingActions extends StatelessWidget {
  final AudioEntry entry;
  const NowPlayingActions(this.entry, {super.key});

  @override
  Widget build(BuildContext context) {
    final s = Music.songOf(entry);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        const PlayModeButton(),
        LikeButton(s, key: ValueKey(s.id)),
        IconButton(
          tooltip: '加到歌单',
          icon: const Icon(Icons.playlist_add_rounded),
          onPressed: () => addToPlaylistSheet(context, [s]),
        ),
        IconButton(
          tooltip: '这首歌的故事',
          icon: const Icon(Icons.auto_stories_outlined),
          onPressed: () => songAboutSheet(context, s),
        ),
        IconButton(
          tooltip: '听歌区',
          icon: const Icon(Icons.library_music_outlined),
          onPressed: () => openMusic(context),
        ),
      ],
    );
  }
}
