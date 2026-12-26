// 「正在听」用的零件：进度条、播放键、跳动的小音柱、大封面、从迷你条长大的转场
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../catfood.dart';
import '../cover_tone.dart';
import '../media.dart';
import '../ui.dart';

/// 现在放的是哪首、在不在放。没在放东西时不会去建播放器
class NowBuilder extends StatefulWidget {
  final Widget Function(BuildContext context, AudioEntry? cur, bool playing)
  builder;
  const NowBuilder({super.key, required this.builder});
  @override
  State<NowBuilder> createState() => _NowBuilderState();
}

class _NowBuilderState extends State<NowBuilder> {
  final _subs = <StreamSubscription<Object?>>[];
  AudioEntry? _cur;
  bool _playing = false;

  @override
  void initState() {
    super.initState();
    AudioHub.I.changed.addListener(_sync);
    _hook();
    _read();
  }

  void _hook() {
    if (_subs.isNotEmpty || !AudioHub.I.active) return;
    final p = AudioHub.I.player;
    _subs.add(p.currentIndexStream.listen((_) => _sync()));
    _subs.add(p.playingStream.listen((_) => _sync()));
  }

  void _read() {
    final hub = AudioHub.I;
    _cur = hub.active ? hub.current : null;
    _playing = _cur != null && hub.player.playing;
  }

  void _sync() {
    if (!mounted) return;
    _hook();
    final a = _cur, b = _playing;
    _read();
    if (!identical(a, _cur) || b != _playing) setState(() {});
  }

  @override
  void dispose() {
    AudioHub.I.changed.removeListener(_sync);
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _cur, _playing);
}

/// 慢节拍：每秒十几下，给波浪、音柱这种小动画用。
/// 暂停、切到后台、页面被盖住、系统关了动画时都停
mixin SlowTick<T extends StatefulWidget> on State<T>, WidgetsBindingObserver {
  final beat = ValueNotifier<int>(0);
  Timer? _t;
  bool _front = true;

  /// 现在要不要动
  bool get wantTick;
  Duration get tickEvery;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    _front = s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
    syncTick();
  }

  void syncTick() {
    final on =
        mounted &&
        wantTick &&
        _front &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (on && _t == null) {
      _t = Timer.periodic(tickEvery, (_) => beat.value++);
    } else if (!on && _t != null) {
      _t!.cancel();
      _t = null;
    }
  }

  @override
  void dispose() {
    _t?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    beat.dispose();
    super.dispose();
  }
}

/// 三根跳动的小音柱：正在放的那首歌旁边
class EqBars extends StatefulWidget {
  final bool playing;
  final Color color;
  final double size;
  const EqBars({
    super.key,
    required this.playing,
    required this.color,
    this.size = 18,
  });
  @override
  State<EqBars> createState() => _EqBarsState();
}

class _EqBarsState extends State<EqBars> with WidgetsBindingObserver, SlowTick {
  @override
  bool get wantTick => widget.playing;
  @override
  Duration get tickEvery => const Duration(milliseconds: 90);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncTick();
  }

  @override
  void didUpdateWidget(EqBars old) {
    super.didUpdateWidget(old);
    syncTick();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: Size.square(widget.size),
      painter: _EqPainter(beat, widget.color, widget.playing),
    ),
  );
}

class _EqPainter extends CustomPainter {
  final ValueNotifier<int> beat;
  final Color color;
  final bool on;
  _EqPainter(this.beat, this.color, this.on) : super(repaint: beat);

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()..color = color;
    final w = s.width / 5;
    for (var i = 0; i < 3; i++) {
      final t = beat.value * 0.42 + i * 1.9;
      final v = on
          ? 0.42 + 0.29 * math.sin(t) + 0.24 * math.sin(t * 1.7 + i)
          : 0.24;
      final h = s.height * v.clamp(0.16, 0.95);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(i * w * 2, s.height - h, w, h),
          Radius.circular(w / 2),
        ),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_EqPainter o) => o.color != color || o.on != on;
}

// ---------------- 进度条 ----------------

/// 进度条。听歌时走过的那段是一只越拉越长的猫：尾巴在开头晃，脑袋就是把手，
/// 暂停了它就眯着眼趴着。看视频用直的，按住时把手长出一对猫耳朵。
/// 拖的时候只在本地动，松手才真的跳，不会一路乱跳
class SeekBar extends StatefulWidget {
  final Duration position, duration, buffered;
  final bool playing;

  /// 拉长的猫：听歌用。看视频用直的
  final bool wave;
  final Color active, track, thumb;
  final ValueChanged<Duration>? onSeek;

  /// 拖动时报一声（null = 松手了），外面可以显示时间、那一刻的歌词
  final ValueChanged<Duration?>? onDrag;
  const SeekBar({
    super.key,
    required this.position,
    required this.duration,
    this.buffered = Duration.zero,
    this.playing = false,
    this.wave = true,
    required this.active,
    required this.track,
    Color? thumb,
    this.onSeek,
    this.onDrag,
  }) : thumb = thumb ?? active;

  @override
  State<SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<SeekBar>
    with TickerProviderStateMixin, WidgetsBindingObserver, SlowTick {
  late final _amp = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
    value: widget.playing ? 1 : 0,
  );
  late final _hold = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  );
  double? _drag;

  @override
  bool get wantTick => widget.wave && widget.playing && _drag == null;
  @override
  Duration get tickEvery => const Duration(milliseconds: 80); // 只有尾巴在动

  int get _max => widget.duration.inMilliseconds;
  double get _v =>
      _drag ??
      (_max <= 0 ? 0 : (widget.position.inMilliseconds / _max).clamp(0.0, 1.0));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncTick();
  }

  @override
  void didUpdateWidget(SeekBar old) {
    super.didUpdateWidget(old);
    if (old.playing != widget.playing)
      _amp.animateTo(widget.playing ? 1 : 0, curve: Curves.easeOut);
    syncTick();
  }

  @override
  void dispose() {
    _amp.dispose();
    _hold.dispose();
    super.dispose();
  }

  void _to(double dx, double w) {
    if (_max <= 0 || widget.onSeek == null) return;
    setState(() => _drag = (dx / w).clamp(0.0, 1.0));
    widget.onDrag?.call(Duration(milliseconds: (_drag! * _max).round()));
    _hold.forward();
    _amp.animateTo(0);
    syncTick();
  }

  void _end({bool seek = true}) {
    final d = _drag;
    if (d == null) return;
    if (seek) widget.onSeek?.call(Duration(milliseconds: (d * _max).round()));
    widget.onDrag?.call(null);
    _hold.reverse();
    if (widget.playing) _amp.animateTo(1);
    setState(() => _drag = null);
    syncTick();
  }

  @override
  Widget build(BuildContext context) {
    void step(int s) => widget.onSeek?.call(
      Duration(
        milliseconds: (widget.position.inMilliseconds + s * 1000).clamp(
          0,
          math.max(0, _max),
        ),
      ),
    );
    return Semantics(
      slider: true,
      label: '播放进度',
      value:
          '${clock(Duration(milliseconds: (_v * _max).round()))} / ${clock(widget.duration)}',
      increasedValue: '快进 10 秒',
      decreasedValue: '后退 10 秒',
      onIncrease: _max <= 0 ? null : () => step(10),
      onDecrease: _max <= 0 ? null : () => step(-10),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (e) {
              _to(e.localPosition.dx, w);
              _end();
            },
            onHorizontalDragStart: (e) => _to(e.localPosition.dx, w),
            onHorizontalDragUpdate: (e) => _to(e.localPosition.dx, w),
            onHorizontalDragEnd: (_) => _end(),
            onHorizontalDragCancel: () => _end(seek: false),
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size(w, 44),
                painter: _BarPainter(
                  v: _v,
                  buf: _max <= 0
                      ? 0
                      : (widget.buffered.inMilliseconds / _max).clamp(0.0, 1.0),
                  wave: widget.wave && _max > 0,
                  beat: beat,
                  amp: _amp,
                  hold: _hold,
                  active: widget.active,
                  track: widget.track,
                  thumb: widget.thumb,
                  fur: context.mz.fur,
                  stripe: context.mz.stripe,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  final double v, buf;
  final bool wave;
  final ValueNotifier<int> beat;
  final Animation<double> amp, hold;
  final Color active, track, thumb, fur, stripe;
  _BarPainter({
    required this.v,
    required this.buf,
    required this.wave,
    required this.beat,
    required this.amp,
    required this.hold,
    required this.active,
    required this.track,
    required this.thumb,
    required this.fur,
    required this.stripe,
  }) : super(repaint: Listenable.merge([beat, amp, hold]));

  void _cat(Canvas canvas, Size s) {
    final h = hold.value;
    final y = s.height / 2 + 5, x0 = 17.0, end = s.width - 8;
    final x = x0 + 6 + (end - x0 - 14) * v;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 4;
    // 还没放到的那段，尽头有条鱼
    if (x + 40 < end) paintFish(canvas, Offset(end - 9, y - 1), 1.15, active);
    if (x + 44 < end) {
      final end = s.width - 30;
      canvas.drawLine(Offset(x + 18, y), Offset(end, y), line..color = track);
      final bx = x0 + (end - x0) * buf;
      if (bx > x + 18) {
        canvas.drawLine(
          Offset(x + 18, y),
          Offset(math.min(bx, end), y),
          line..color = track.withValues(alpha: (track.a * 1.6).clamp(0, 1)),
        );
      }
    }
    // 尾巴：放着的时候慢慢晃，停了就垂在后面
    final w = math.sin(beat.value * 0.24) * 4 * amp.value;
    final up = 7 + 12 * amp.value;
    line
      ..color = fur
      ..strokeWidth = 5.5;
    canvas.drawPath(
      Path()
        ..moveTo(x0 + 2, y - 2)
        ..cubicTo(x0 - 10, y - 1, x0 - 9, y - up * 0.7, x0 - 7 + w, y - up),
      line,
    );
    canvas.drawLine(
      Offset(x0 - 7.6 + w * 0.8, y - up * 0.86),
      Offset(x0 - 7 + w, y - up),
      line..color = stripe,
    );
    // 腿和身子
    final body = Rect.fromLTRB(x0 - 3, y - 7, math.max(x, x0 + 6), y + 5);
    final f = Paint()..color = fur;
    if (x - x0 > 20) {
      for (final dx in [x0 + 1, x0 + 8, x - 13, x - 6]) {
        canvas.drawRRect(
          RRect.fromLTRBR(dx, y + 2, dx + 4.4, y + 9, const Radius.circular(2)),
          f,
        );
      }
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(body, const Radius.circular(6)),
      f,
    );
    // 背上的花纹
    line
      ..color = stripe
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.butt;
    for (var i = x0 + 6; i < x - 13; i += 10) {
      canvas.drawLine(Offset(i + 1, y - 7), Offset(i - 0.6, y - 0.5), line);
    }
    paintCatHead(
      canvas,
      Offset(x, y - 5 - h * 2),
      10 + h * 3,
      fur: fur,
      stripe: stripe,
      squint: amp.value < 0.5 && h < 0.5,
    );
  }

  @override
  void paint(Canvas canvas, Size s) {
    if (wave) return _cat(canvas, s);
    final y = s.height / 2, x = 8 + (s.width - 16) * v, end = s.width - 8;
    final h = hold.value;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 4 + h;
    final gap = 11 + h * 5; // 把手两边留点空
    if (x + gap < end) {
      canvas.drawLine(Offset(x + gap, y), Offset(end, y), line..color = track);
      final bx = 8 + (s.width - 16) * buf;
      if (bx > x + gap) {
        canvas.drawLine(
          Offset(x + gap, y),
          Offset(math.min(bx, end), y),
          line..color = track.withValues(alpha: (track.a * 1.5).clamp(0, 1)),
        );
      }
    }
    if (x - gap > 8) {
      line.color = active;
      canvas.drawLine(Offset(8, y), Offset(x - gap, y), line);
    }
    // 把手：平时是个竖着的小药丸，按住变成有耳朵的猫脑袋
    final fill = Paint()..color = thumb;
    final r = 10.5 * h;
    if (h < 1) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(x, y),
            width: 5 + h * 12,
            height: 20 - h * 2,
          ),
          const Radius.circular(9),
        ),
        fill,
      );
    }
    if (h > 0.02) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: r * 2.2, height: r * 1.9),
        fill,
      );
      for (final d in const [-1.0, 1.0]) {
        canvas.drawPath(
          Path()
            ..moveTo(x + d * r * 1.02, y - r * 0.05)
            ..lineTo(x + d * r * 0.98, y - r * 1.55)
            ..lineTo(x + d * r * 0.12, y - r * 0.82)
            ..close(),
          fill,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BarPainter o) =>
      o.v != v ||
      o.buf != buf ||
      o.active != active ||
      o.track != track ||
      o.fur != fur ||
      o.wave != wave;
}

/// 大播放键：放着就往前斜着跑，停了就站直
class PlayOrb extends StatelessWidget {
  final bool playing, busy;
  final VoidCallback? onTap;
  final Color? color, onColor;
  final double size;
  const PlayOrb({
    super.key,
    required this.playing,
    this.busy = false,
    required this.onTap,
    this.color,
    this.onColor,
    this.size = 76,
  });

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final color = this.color ?? context.mz.fur;
    final onColor = this.onColor ?? context.mz.onFur;
    return Tooltip(
      message: playing ? '暂停' : '播放',
      child: Jelly(
        child: SizedBox(
          width: size * 1.22,
          height: size,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: playing ? 0.24 : 0),
            duration: Duration(milliseconds: still ? 0 : 320),
            curve: Curves.easeOutCubic,
            builder: (context, k, child) => Material(
              color: color,
              shape: SlantBorder(radius: size * 0.3, k: k),
              clipBehavior: Clip.antiAlias,
              child: child,
            ),
            child: InkWell(
              onTap: onTap,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (busy)
                    SizedBox.square(
                      dimension: size * 0.62,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: onColor.withValues(alpha: 0.7),
                      ),
                    ),
                  AnimatedSwitcher(
                    duration: Duration(milliseconds: still ? 0 : 180),
                    transitionBuilder: (c, a) => ScaleTransition(
                      scale: a,
                      child: FadeTransition(opacity: a, child: c),
                    ),
                    child: Icon(
                      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      key: ValueKey(playing),
                      size: size * (busy ? 0.34 : 0.52),
                      color: onColor,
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

// ---------------- 封面 ----------------

/// 正在放的那张封面，从迷你条飞到大页面
const nowCoverTag = 'miaozai-now-cover';

/// 封面填满给的大小。没有封面：猫粮模式放听歌的猫，平时画一张唱片
class NowCover extends StatelessWidget {
  final String cover;
  final Tone tone;
  final double radius;

  /// 斜多少：放着的时候整张封面跟着往前斜
  final double slant;

  /// 解码多宽（逻辑像素），免得把几兆的原图全读进显存
  final double decode;

  /// 迷你条、小封面统一用这个解码宽度，大封面拿它垫底
  static const thumb = 72.0;
  const NowCover({
    super.key,
    required this.cover,
    required this.tone,
    this.radius = 24,
    this.slant = 0,
    this.decode = 420,
  });

  @override
  Widget build(BuildContext context) {
    final p = coverProvider(cover);
    final empty = CatFood.on
        ? ColoredBox(
            color: CatFood.paper,
            child: Image.asset(CatFood.asset('audio'), fit: BoxFit.contain),
          )
        : CustomPaint(
            painter: DiscPainter(tone),
            child: const SizedBox.expand(),
          );
    final px = (decode * MediaQuery.devicePixelRatioOf(context)).round();
    Widget pic(ImageProvider p, Widget bad, {int? w}) => Image(
      image: ResizeImage(p, width: w ?? px, policy: ResizeImagePolicy.fit),
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => bad,
      frameBuilder: (_, child, frame, sync) =>
          frame == null && !sync ? const SizedBox.expand() : child,
    );
    // 大封面分三层：迷你条已经读好的小图先垫上（转场时不会空白），再是本机那张，
    // 最后是网上更清楚的；没网就停在前两层
    final big = decode >= 300 ? coverBig(cover) : null;
    Widget clip(Widget c) => slant < 0.004
        ? ClipRRect(borderRadius: BorderRadius.circular(radius), child: c)
        : ClipPath(
            clipper: ShapeBorderClipper(
              shape: SlantBorder(radius: radius, k: slant),
            ),
            child: c,
          );
    return clip(
      p == null
          ? empty
          : ColoredBox(
              color: tone.top,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (decode > thumb)
                    pic(
                      p,
                      const SizedBox.shrink(),
                      w: (thumb * MediaQuery.devicePixelRatioOf(context))
                          .round(),
                    ),
                  pic(p, empty),
                  if (big != null) pic(big, const SizedBox.shrink()),
                ],
              ),
            ),
    );
  }
}

/// 封面左右划换歌：旁边露出上一首、下一首的封面，松手滑过去。
/// 点「下一个」、自动放下一首时，也是从旁边滑进来
class CoverSwipe extends StatefulWidget {
  final Widget child;

  /// 现在是第几首（按播放顺序），换歌靠它认方向
  final int at;
  final String id;
  final Widget? prev, next;
  final VoidCallback onPrev, onNext;
  const CoverSwipe({
    super.key,
    required this.child,
    required this.at,
    required this.id,
    this.prev,
    this.next,
    required this.onPrev,
    required this.onNext,
  });
  @override
  State<CoverSwipe> createState() => _CoverSwipeState();
}

class _CoverSwipeState extends State<CoverSwipe>
    with SingleTickerProviderStateMixin {
  static const _gap = 26.0;
  late final _c = AnimationController.unbounded(vsync: this);
  double _w = 1;
  bool _mine = false; // 这次换歌是手划出来的，已经滑到位了
  Timer? _giveUp;

  @override
  void didUpdateWidget(CoverSwipe old) {
    super.didUpdateWidget(old);
    if (old.id == widget.id) return;
    _giveUp?.cancel();
    if (_mine || calm(context)) {
      _mine = false;
      _c.value = 0;
      return;
    }
    final step = widget.at - old.at;
    if (step.abs() == 1) {
      _c.value = step * (_w + _gap);
      _back();
    } else {
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _giveUp?.cancel();
    _c.dispose();
    super.dispose();
  }

  void _back() => _c.animateTo(
    0,
    duration: const Duration(milliseconds: 380),
    curve: Curves.easeOutCubic,
  );

  Future<void> _end(double v) async {
    final x = _c.value;
    final next = x < 0;
    final can = next ? widget.next != null : widget.prev != null;
    if (!can || (x.abs() < _w * 0.26 && v.abs() < 480) || v * x < -200)
      return _back();
    await _c.animateTo(
      (next ? -1 : 1) * (_w + _gap),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
    if (!mounted) return;
    _mine = true;
    next ? widget.onNext() : widget.onPrev();
    // 在线的歌可能要等一下；真没换成就滑回来
    _giveUp = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted || !_mine) return;
      _mine = false;
      _back();
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      _w = box.maxWidth;
      return GestureDetector(
        onHorizontalDragUpdate: (d) {
          if (_mine) return;
          final dx = d.primaryDelta ?? 0;
          final to = _c.value + dx;
          // 那边没有歌了：拉不太动
          final stuck =
              (to < 0 && widget.next == null) ||
              (to > 0 && widget.prev == null);
          _c.value += stuck ? dx * 0.24 : dx;
        },
        onHorizontalDragEnd: (d) => _mine ? null : _end(d.primaryVelocity ?? 0),
        onHorizontalDragCancel: () => _mine ? null : _back(),
        child: AnimatedBuilder(
          animation: _c,
          child: widget.child,
          builder: (context, child) {
            final x = _c.value;
            return ClipRect(
              clipper: const _Roomy(),
              child: Stack(
                clipBehavior: Clip.none,
                fit: StackFit.expand,
                children: [
                  Transform.translate(offset: Offset(x, 0), child: child),
                  // 平时藏着，图先读好，一划就有
                  if (widget.next != null)
                    Offstage(
                      key: const ValueKey('next'),
                      offstage: x >= 0,
                      child: Transform.translate(
                        offset: Offset(x + _w + _gap, 0),
                        child: widget.next,
                      ),
                    ),
                  if (widget.prev != null)
                    Offstage(
                      key: const ValueKey('prev'),
                      offstage: x <= 0,
                      child: Transform.translate(
                        offset: Offset(x - _w - _gap, 0),
                        child: widget.prev,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      );
    },
  );
}

/// 左右、上下多留一点，影子不会被切掉，又不会滑到隔壁那栏去
class _Roomy extends CustomClipper<Rect> {
  const _Roomy();
  @override
  Rect getClip(Size s) => Rect.fromLTRB(-26, -40, s.width + 26, s.height + 60);
  @override
  bool shouldReclip(_Roomy o) => false;
}

/// 没封面时画的唱片
class DiscPainter extends CustomPainter {
  final Tone t;
  const DiscPainter(this.t);
  @override
  void paint(Canvas canvas, Size s) {
    canvas.drawRect(
      Offset.zero & s,
      Paint()..color = Color.lerp(t.top, t.accent, t.dark ? 0.16 : 0.22)!,
    );
    final c = s.center(Offset.zero), r = s.shortestSide * 0.38;
    final ink = t.dark ? const Color(0xFF111111) : t.on;
    canvas.drawCircle(c, r, Paint()..color = ink);
    final g = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.6, r / 90)
      ..color = Colors.white.withValues(alpha: 0.13);
    for (var k = 0.52; k < 0.97; k += 0.075) {
      canvas.drawCircle(c, r * k, g);
    }
    // 两道反光
    final sh = Paint()..color = Colors.white.withValues(alpha: 0.07);
    for (final a in const [-0.9, 2.24]) {
      canvas.drawArc(Rect.fromCircle(center: c, radius: r), a, 0.5, true, sh);
    }
    canvas.drawCircle(c, r * 0.36, Paint()..color = t.accent);
    canvas.drawCircle(c, r * 0.05, Paint()..color = ink);
  }

  @override
  bool shouldRepaint(DiscPainter o) => o.t != t;
}

// ---------------- 转场 ----------------

/// 打开「正在听」：从底部那条迷你播放条长大；往下拖能收回去
class NowRoute<T> extends PageRoute<T> {
  final WidgetBuilder builder;
  NowRoute({required this.builder});

  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => const Duration(milliseconds: 420);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);

  bool _dragging = false;

  void dragBy(double f) {
    _dragging = true;
    final c = controller;
    if (c != null) c.value = (c.value - f).clamp(0.05, 1.0);
  }

  /// 松手：甩得快或拖过三成就关，不然弹回去。返回要不要关
  bool dragEnd(double velocity) {
    _dragging = false;
    final c = controller;
    if (c == null) return false;
    if (velocity > 620 || (c.value < 0.72 && velocity > -200)) return true;
    c.animateTo(
      1,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    return false;
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> a,
    Animation<double> b,
  ) => builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> a,
    Animation<double> b,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context))
      return FadeTransition(opacity: a, child: child);
    return AnimatedBuilder(
      animation: a,
      child: child,
      builder: (context, child) {
        final t = _dragging ? a.value : Curves.easeOutCubic.transform(a.value);
        if (t >= 1) return child!;
        final s = MediaQuery.sizeOf(context);
        final bar = 74 + MediaQuery.paddingOf(context).bottom;
        final m = 10 * (1 - t);
        return Transform.translate(
          offset: Offset(0, (1 - t) * math.max(0, s.height - bar)),
          child: ClipRRect(
            clipper: _GrowClip(m, 22 * (1 - t) + 6 * math.min(1, (1 - t) * 8)),
            child: child,
          ),
        );
      },
    );
  }
}

class _GrowClip extends CustomClipper<RRect> {
  final double inset, radius;
  const _GrowClip(this.inset, this.radius);
  @override
  RRect getClip(Size s) => RRect.fromRectAndRadius(
    Rect.fromLTRB(inset, 0, s.width - inset, s.height),
    Radius.circular(radius),
  );
  @override
  bool shouldReclip(_GrowClip o) => o.inset != inset || o.radius != radius;
}

/// 队列里真正的播放顺序：随机时按洗好的来
List<int> playOrder(AudioPlayer p, int n) {
  if (p.shuffleModeEnabled) {
    final s = p.shuffleIndices;
    if (s.length == n && s.every((i) => i >= 0 && i < n)) return [...s];
  }
  return [for (var i = 0; i < n; i++) i];
}
