import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../adapt.dart';
import '../catfood.dart';
import '../cover_tone.dart';
import '../media.dart';
import '../music.dart';
import '../plat.dart';
import '../ui.dart';
import 'lyrics_view.dart';
import 'music_page.dart';
import 'now_widgets.dart';
import 'queue_sheet.dart';
import 'sleep_sheet.dart';
import '../sys_bars.dart';

/// 打开「正在听」页：从底下的迷你播放条长大
void openAudioPage(BuildContext context) =>
    Navigator.push(context, NowRoute<void>(builder: (_) => const AudioPage()));

/// App 内听音频（只听不看）。切到后台 / 锁屏继续放，通知栏可以暂停、切歌。
/// 整页颜色从封面来；点封面看歌词；往下一拖收回去
class AudioPage extends StatefulWidget {
  const AudioPage({super.key});
  @override
  State<AudioPage> createState() => _AudioPageState();
}

class _AudioPageState extends State<AudioPage> {
  final _hub = AudioHub.I;
  late final AudioPlayer p = _hub.player;
  late final _lyr = LyricsCtl(p);
  bool _words = false; // 正在看歌词
  bool _side = false; // 宽屏右边：假 = 歌词，真 = 播放列表
  Duration? _drag;

  // 整页铺满，刘海两边也是封面的颜色；按钮自己用 SafeArea 避开
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => SideInset.hold());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.addPostFrameCallback((_) => SideInset.release());
    _lyr.dispose();
    super.dispose();
  }

  void _dragUpdate(DragUpdateDetails d) {
    final r = ModalRoute.of(context);
    if (r is NowRoute)
      r.dragBy((d.primaryDelta ?? 0) / MediaQuery.sizeOf(context).height);
  }

  void _dragEnd(DragEndDetails d) {
    final r = ModalRoute.of(context), v = d.primaryVelocity ?? 0;
    if (r is NowRoute ? r.dragEnd(v) : v > 900) Navigator.maybePop(context);
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    return NowBuilder(
      builder: (context, cur, playing) {
        _lyr.attach(cur);
        return ToneBuilder(
          cover: cur?.cover ?? '',
          builder: (context, tone, image, aspect) =>
              AnnotatedRegion<SystemUiOverlayStyle>(
                value: SysBars.style(
                  darkTop: tone.dark,
                  darkBottom: tone.dark,
                  nav: tone.dark ? Colors.black : Colors.white,
                ),
                child: Theme(
                  data: tone.theme(base),
                  child: PopScope(
                    canPop: !_words,
                    onPopInvokedWithResult: (did, _) {
                      if (!did && _words) setState(() => _words = false);
                    },
                    child: Scaffold(
                      backgroundColor: tone.bottom,
                      body: GestureDetector(
                        onVerticalDragUpdate: _dragUpdate,
                        onVerticalDragEnd: _dragEnd,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ToneBackdrop(image: image, color: tone.bottom),
                            SafeArea(
                              child: LayoutBuilder(
                                builder: (context, box) {
                                  final wide =
                                      box.maxWidth >= 640 &&
                                      box.maxWidth > box.maxHeight * 1.05;
                                  return wide
                                      ? _wide(
                                          context,
                                          box.biggest,
                                          tone,
                                          cur,
                                          playing,
                                          aspect,
                                        )
                                      : _tall(
                                          context,
                                          box.biggest,
                                          tone,
                                          cur,
                                          playing,
                                          aspect,
                                        );
                                },
                              ),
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

  // ---------------- 竖屏 ----------------

  Widget _tall(
    BuildContext context,
    Size box,
    Tone tone,
    AudioEntry? cur,
    bool playing,
    double aspect,
  ) {
    final ts = MediaQuery.textScalerOf(context).scale(10) / 10;
    final pad = box.width < 350 ? 18.0 : 26.0;
    final w = math.min(box.width, 560.0);
    final roomy = box.height >= 640;
    // 控制区大概多高，剩下的给封面和歌词
    final below = (roomy ? 318.0 : 250.0) + (ts - 1).clamp(0.0, 2.0) * 148;
    final free = math.max(150.0, box.height - 52 - below);
    final peek = free > 270;
    // 横的封面在高屏上裁掉一点两边，画面更撑得住
    final a = aspect.clamp(1.0, 1.78);
    final room = free - (peek ? 104 : 14), cw = w - (roomy ? 36 : pad * 2);
    final crop = a > 1.4
        ? math.max(1.4, cw / math.max(1, room)).clamp(1.4, a)
        : a;
    final coverH = math.max(120.0, math.min(cw / crop, room));
    final body = Column(
      children: [
        _bar(context, tone, cur),
        Expanded(
          child: AnimatedSwitcher(
            duration: Duration(
              milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 300,
            ),
            child: _words
                ? Column(
                    key: const ValueKey('words'),
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(pad, 4, pad - 10, 4),
                        child: _head(context, tone, cur),
                      ),
                      Expanded(
                        child: LyricsView(
                          ctl: _lyr,
                          padding: EdgeInsets.symmetric(horizontal: pad),
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.only(left: pad, right: pad - 10),
                        child: LyricsTools(_lyr),
                      ),
                    ],
                  )
                : Padding(
                    key: const ValueKey('cover'),
                    padding: EdgeInsets.symmetric(horizontal: roomy ? 18 : pad),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _cover(
                          context,
                          tone,
                          cur,
                          playing,
                          Size(coverH * crop, coverH),
                        ),
                        if (peek && cur != null) ...[
                          const SizedBox(height: 24),
                          Flexible(
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: pad - 18,
                              ),
                              child: LyricsPeek(
                                ctl: _lyr,
                                onOpen: () => setState(() => _words = true),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: pad),
          child: Column(
            children: [
              if (!_words) _title(context, tone, cur, big: roomy),
              SizedBox(height: roomy ? 6 : 0),
              _progress(context, tone, playing),
              SizedBox(height: roomy ? 6 : 0),
              _controls(context, tone, roomy ? 78 : 64),
              SizedBox(height: roomy ? 14 : 4),
              _tools(context, tone, cur),
              SizedBox(height: roomy ? 12 : 4),
            ],
          ),
        ),
      ],
    );
    // 屏幕太矮、字又放很大：给够高度，让它能滚
    final need = 52 + below + 150;
    final fixed = SizedBox(
      width: w,
      height: math.max(box.height, need),
      child: body,
    );
    return Center(
      child: box.height >= need ? fixed : SingleChildScrollView(child: fixed),
    );
  }

  // ---------------- 横屏、平板、电脑 ----------------

  Widget _wide(
    BuildContext context,
    Size box,
    Tone tone,
    AudioEntry? cur,
    bool playing,
    double aspect,
  ) {
    final ts = MediaQuery.textScalerOf(context).scale(10) / 10;
    final short = box.height < 480;
    final left = math.min(box.width * (short ? 0.52 : 0.48), 560.0);
    final a = aspect.clamp(1.0, 1.78);
    final pad = short ? 20.0 : 40.0;
    final below = (short ? 190.0 : 300.0) + (ts - 1).clamp(0.0, 2.0) * 110;
    final room = box.height - below - (short ? 8 : 60);
    final coverH = math.min((left - pad * 2) / a, room);
    final col = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // 手机横过来很矮：小封面放歌名左边
        if (short) ...[
          Row(
            children: [
              SizedBox(
                width: 108,
                height: 68,
                child: _cover(context, tone, cur, playing, const Size(108, 68)),
              ),
              const SizedBox(width: 14),
              Expanded(child: _names(tone, cur, 19)),
              if (cur != null)
                LikeButton(Music.songOf(cur), key: ValueKey(cur.id)),
            ],
          ),
          const SizedBox(height: 8),
        ] else if (coverH > 70) ...[
          _cover(context, tone, cur, playing, Size(coverH * a, coverH)),
          const SizedBox(height: 26),
        ],
        if (!short) _title(context, tone, cur, big: true),
        _progress(context, tone, playing),
        _controls(context, tone, short ? 56 : 78),
        SizedBox(height: short ? 0 : 14),
        _tools(context, tone, cur, words: false, dense: short),
      ],
    );
    return Column(
      children: [
        _bar(context, tone, cur, dense: short),
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: left,
                child: Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.symmetric(horizontal: pad),
                    child: col,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: _side
                          ? QueueList(
                              padding: EdgeInsets.fromLTRB(
                                8,
                                4,
                                short ? 12 : 32,
                                24,
                              ),
                            )
                          : LyricsView(
                              ctl: _lyr,
                              size: short ? 17 : 23,
                              padding: EdgeInsets.fromLTRB(
                                16,
                                0,
                                short ? 16 : 48,
                                0,
                              ),
                            ),
                    ),
                    if (!_side && !short)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 36, 10),
                        child: LyricsTools(_lyr),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------- 各个零件 ----------------

  Widget _bar(
    BuildContext context,
    Tone tone,
    AudioEntry? cur, {
    bool dense = false,
  }) {
    final n = _hub.queue.length;
    return SizedBox(
      height: dense ? 44 : 52,
      child: Row(
        children: [
          const SizedBox(width: 6),
          IconButton(
            tooltip: '收起',
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
            onPressed: () => _words
                ? setState(() => _words = false)
                : Navigator.maybePop(context),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '正在听',
                    style: Ty.title(context, 17, color: tone.on),
                  ),
                ),
                if (n > 1 && cur != null)
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '第 ${playOrder(p, n).indexOf(p.currentIndex ?? 0) + 1} 首，共 $n 首',
                        style: TextStyle(fontSize: 11, color: tone.sub),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SleepButton(),
          const SizedBox(width: 6),
        ],
      ),
    );
  }

  Widget _cover(
    BuildContext context,
    Tone tone,
    AudioEntry? cur,
    bool playing,
    Size s,
  ) {
    final still = MediaQuery.disableAnimationsOf(context);
    final r = math.min(26.0, s.height * 0.2);
    final badge =
        CatFood.on && cur != null && cur.cover.isNotEmpty && s.height > 150;
    return SizedBox.fromSize(
      size: s,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: AnimatedScale(
              // 放着时撑满，停了往后退一点
              scale: playing || still ? 1 : 0.94,
              duration: Duration(milliseconds: still ? 0 : 420),
              curve: Curves.easeOutCubic,
              child: Semantics(
                button: true,
                label: '封面，点一下看歌词',
                child: GestureDetector(
                  onTap: cur == null
                      ? null
                      : () => setState(() => _words = true),
                  // 放着就往前斜，停了站直
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: playing ? kSlant : 0),
                    duration: Duration(milliseconds: still ? 0 : 420),
                    curve: Curves.easeOutCubic,
                    builder: (context, k, _) => _swipe(
                      cur,
                      tone,
                      s,
                      r,
                      k,
                      Hero(
                        tag: nowCoverTag,
                        // 飞的时候圆角跟着变，影子一起走
                        flightShuttleBuilder: (_, a, _, _, _) =>
                            AnimatedBuilder(
                              animation: a,
                              builder: (_, _) => _art(
                                cur,
                                tone,
                                s,
                                13 + (r - 13) * a.value,
                                a.value,
                                k,
                              ),
                            ),
                        child: _art(cur, tone, s, r, 1, k),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (badge)
            Positioned(
              right: -8,
              bottom: -14,
              child: IgnorePointer(
                child: Container(
                  width: 68,
                  height: 68,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tone.dark ? tone.on : Colors.white,
                  ),
                  child: ClipOval(
                    child: AnimatedSwitcher(
                      duration: Duration(milliseconds: still ? 0 : 260),
                      child: Image.asset(
                        CatFood.asset(playing ? 'sing' : 'sleep'),
                        key: ValueKey(playing),
                        cacheWidth: 200,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 封面，和它底下错开一点的那块颜色（像套色没对齐；不用模糊的影子，老手机也不卡）
  Widget _art(
    AudioEntry? cur,
    Tone tone,
    Size s,
    double r,
    double glow,
    double k,
  ) => CustomPaint(
    painter: _OffsetPlate(
      Color.lerp(tone.bottom, tone.accent, tone.dark ? 0.5 : 0.42)!,
      Offset(9, 11) * glow,
      r,
      k,
    ),
    child: NowCover(
      cover: cur?.cover ?? '',
      tone: tone,
      radius: r,
      slant: k,
      decode: s.width,
    ),
  );

  /// 左右划换歌。旁边那两张按真正的播放顺序拿（随机时就是洗好的顺序）
  Widget _swipe(
    AudioEntry? cur,
    Tone tone,
    Size s,
    double r,
    double k,
    Widget child,
  ) {
    final q = _hub.queue;
    if (cur == null || q.length < 2) return child;
    final order = playOrder(p, q.length);
    final at = order.indexOf(p.currentIndex ?? 0);
    Widget? side(int step) {
      if (!(step > 0 ? p.hasNext : p.hasPrevious)) return null;
      final i = step > 0 ? p.nextIndex : p.previousIndex;
      if (i == null || i < 0 || i >= q.length || i == p.currentIndex)
        return null;
      return NowCover(
        cover: q[i].cover,
        tone: tone,
        radius: r,
        slant: k,
        decode: s.width,
      );
    }

    return CoverSwipe(
      at: at,
      id: cur.id,
      prev: side(-1),
      next: side(1),
      onPrev: p.seekToPrevious,
      onNext: p.seekToNext,
      child: child,
    );
  }

  /// 看歌词时顶上那条：小封面、歌名、喜欢
  Widget _head(BuildContext context, Tone tone, AudioEntry? cur) => Row(
    children: [
      GestureDetector(
        onTap: () => setState(() => _words = false),
        child: SizedBox.square(
          dimension: 48,
          child: NowCover(
            cover: cur?.cover ?? '',
            tone: tone,
            radius: 12,
            decode: 72,
          ),
        ),
      ),
      const SizedBox(width: 12),
      Expanded(child: _names(tone, cur, 17)),
      if (cur != null)
        LikeButton(Music.songOf(cur), key: ValueKey('h${cur.id}')),
    ],
  );

  Widget _names(Tone tone, AudioEntry? cur, double size) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        cur?.title ?? '没有在放',
        maxLines: size > 20 ? 2 : 1,
        overflow: TextOverflow.ellipsis,
        style: Ty.title(context, size, color: tone.on),
      ),
      if ((cur?.artist ?? '').isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            cur!.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: tone.sub, fontSize: size > 20 ? 14 : 12.5),
          ),
        ),
    ],
  );

  Widget _title(
    BuildContext context,
    Tone tone,
    AudioEntry? cur, {
    required bool big,
  }) => Row(
    children: [
      Expanded(child: _names(tone, cur, big ? 30 : 21)),
      const SizedBox(width: 6),
      if (cur != null)
        LikeButton(
          Music.songOf(cur),
          key: ValueKey(cur.id),
          size: big ? 28 : 24,
        ),
    ],
  );

  Widget _progress(BuildContext context, Tone tone, bool playing) =>
      StreamBuilder<Duration>(
        stream: p.positionStream,
        builder: (context, snap) {
          final pos = snap.data ?? p.position,
              dur = p.duration ?? Duration.zero;
          final small = Ty.clock(15, color: tone.sub);
          final d = _drag;
          final line = d == null ? '' : _lyr.at(d);
          return Column(
            children: [
              SeekBar(
                position: pos,
                duration: dur,
                buffered: p.bufferedPosition,
                playing: playing,
                active: tone.accent,
                track: tone.track,
                onSeek: p.seek,
                onDrag: (v) => setState(() => _drag = v),
              ),
              Transform.translate(
                offset: const Offset(0, -6),
                child: capText(
                  max: 1.5,
                  Row(
                    children: [
                      Text(
                        clock(d ?? pos),
                        style: d == null
                            ? small
                            : small.copyWith(
                                color: tone.on,
                                fontWeight: FontWeight.w700,
                              ),
                      ),
                      Expanded(
                        // 拖的时候，中间告诉你那一刻唱到哪句
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: small.copyWith(color: tone.on),
                          ),
                        ),
                      ),
                      Text(clock(dur), style: small),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      );

  Widget _controls(BuildContext context, Tone tone, double orb) =>
      StreamBuilder<PlayerState>(
        stream: p.playerStateStream,
        builder: (context, snap) {
          final st = snap.data ?? p.playerState;
          final busy =
              st.processingState == ProcessingState.loading ||
              st.processingState == ProcessingState.buffering;
          final skip = orb * 0.5;
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const PlayModeButton(),
              IconButton(
                tooltip: '上一个',
                iconSize: skip,
                icon: const Icon(Icons.skip_previous_rounded),
                onPressed: p.hasPrevious ? p.seekToPrevious : null,
              ),
              PlayOrb(
                playing: st.playing,
                busy: busy,
                size: orb,
                onTap: _hub.active ? (st.playing ? p.pause : p.play) : null,
              ),
              IconButton(
                tooltip: '下一个',
                iconSize: skip,
                icon: const Icon(Icons.skip_next_rounded),
                onPressed: p.hasNext ? p.seekToNext : null,
              ),
              IconButton(
                tooltip: '播放列表',
                icon: const Icon(Icons.queue_music_rounded),
                onPressed: () =>
                    MediaQuery.sizeOf(context).width >= 640 &&
                        MediaQuery.sizeOf(context).width >
                            MediaQuery.sizeOf(context).height
                    ? setState(() => _side = !_side)
                    : showQueueSheet(context),
              ),
            ],
          );
        },
      );

  /// 最下面一排小的：退 15 秒、进 30 秒、倍速、歌词、更多
  Widget _tools(
    BuildContext context,
    Tone tone,
    AudioEntry? cur, {
    bool words = true,
    bool dense = false,
  }) {
    Widget cell(Widget c) => Expanded(child: Center(child: c));
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      decoration: ShapeDecoration(
        color: dense ? Colors.transparent : tone.chip,
        shape: const SlantBorder(radius: 16),
      ),
      child: Row(
        children: [
          cell(
            IconButton(
              tooltip: '后退 15 秒',
              iconSize: 22,
              icon: const _Skip(15, back: true),
              onPressed: () {
                final t = p.position - const Duration(seconds: 15);
                p.seek(t.isNegative ? Duration.zero : t);
              },
            ),
          ),
          cell(
            IconButton(
              tooltip: '快进 30 秒',
              iconSize: 22,
              icon: const _Skip(30),
              onPressed: () => p.seek(p.position + const Duration(seconds: 30)),
            ),
          ),
          cell(
            StreamBuilder<double>(
              stream: p.speedStream,
              builder: (context, snap) {
                final sp = snap.data ?? p.speed;
                return PopupMenuButton<double>(
                  tooltip: '倍速',
                  initialValue: sp,
                  onSelected: p.setSpeed,
                  itemBuilder: (_) => [
                    for (final x in const [0.75, 1.0, 1.25, 1.5, 2.0])
                      PopupMenuItem(value: x, child: Text('${x}x')),
                  ],
                  child: SizedBox(
                    height: 48,
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        '${sp}x',
                        maxLines: 1,
                        textScaler: MediaQuery.textScalerOf(
                          context,
                        ).clamp(maxScaleFactor: 1.3),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: sp == 1 ? tone.on : tone.accent,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (words)
            cell(
              IconButton(
                tooltip: _words ? '看封面' : '看歌词',
                isSelected: _words,
                iconSize: 22,
                color: _words ? tone.accent : null,
                icon: const Icon(Icons.lyrics_outlined),
                selectedIcon: const Icon(Icons.lyrics_rounded),
                onPressed: () => setState(() => _words = !_words),
              ),
            ),
          cell(
            IconButton(
              tooltip: '更多',
              iconSize: 24,
              icon: const Icon(Icons.more_horiz_rounded),
              onPressed: cur == null ? null : () => _more(context, tone, cur),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _more(BuildContext context, Tone tone, AudioEntry cur) async {
    final s = Music.songOf(cur);
    final a = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (ctx) {
        Widget item(String k, IconData i, String t, [String? sub]) => ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 26),
          leading: Icon(i),
          title: Text(t),
          subtitle: sub == null
              ? null
              : Text(sub, style: TextStyle(color: tone.sub, fontSize: 12.5)),
          onTap: () => Navigator.pop(ctx, k),
        );
        return SafeArea(
          child: SheetScroll(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(26, 0, 26, 12),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 52,
                        child: NowCover(
                          cover: cur.cover,
                          tone: tone,
                          radius: 14,
                          decode: 80,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(child: _names(tone, cur, 18)),
                    ],
                  ),
                ),
                item('add', Icons.playlist_add_rounded, '加到歌单'),
                item('about', Icons.auto_stories_outlined, '这首歌的故事'),
                item('lrc', Icons.file_open_outlined, '导入歌词', '.lrc 或 .srt 文件'),
                item('music', Icons.library_music_outlined, '去听歌区'),
                item(
                  'stop',
                  Icons.stop_circle_outlined,
                  Plat.ios ? '停止播放' : '停止并关掉通知',
                  AudioHub.backgroundReady
                      ? '不停的话，切到后台或锁屏会接着放'
                      : '这台手机没开成后台播放，切走后可能会停',
                ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        );
      },
    );
    if (a == null || !context.mounted) return;
    switch (a) {
      case 'add':
        await addToPlaylistSheet(context, [s]);
      case 'about':
        await songAboutSheet(context, s);
      case 'lrc':
        await importLyrics(context, _lyr);
      case 'music':
        openMusic(this.context);
      case 'stop':
        await _hub.stop();
        _hub.changed.value++; // 让各页底下的迷你条也收起来
        if (mounted) Navigator.of(this.context).pop();
    }
  }
}

/// 封面后面错开的那块颜色
class _OffsetPlate extends CustomPainter {
  final Color color;
  final Offset d;
  final double r, k;
  const _OffsetPlate(this.color, this.d, this.r, this.k);
  @override
  void paint(Canvas canvas, Size s) =>
      canvas.drawPath(slantPath(d & s, r, k: k), Paint()..color = color);

  @override
  bool shouldRepaint(_OffsetPlate o) =>
      o.color != color || o.d != d || o.r != r || o.k != k;
}

/// 转圈箭头中间写秒数
class _Skip extends StatelessWidget {
  final int sec;
  final bool back;
  const _Skip(this.sec, {this.back = false});
  @override
  Widget build(BuildContext context) {
    final t = IconTheme.of(context);
    final s = (t.size ?? 24) * 1.18;
    return SizedBox.square(
      dimension: s,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Transform.flip(
            flipX: !back,
            child: Icon(Icons.replay_rounded, size: s),
          ),
          Padding(
            padding: EdgeInsets.only(top: s * 0.13),
            child: Text(
              '$sec',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontSize: s * 0.30,
                height: 1,
                fontWeight: FontWeight.w800,
                color: t.color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
