// 看视频的操作层：上下两条渐变压暗、大播放键、细进度条；
// 双击左右快退快进，横着划拖进度，按住两倍速。半屏和全屏用同一套
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../media.dart' show clock;
import '../plat.dart';
import '../player_keys.dart';
import '../ui.dart';
import 'now_widgets.dart' show SeekBar;

const videoSpeeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];

/// 倍速写短一点：1x、1.25x
String speedText(double s) =>
    '${s == s.roundToDouble() ? s.toStringAsFixed(0) : '$s'}x';

/// 画面 + 操作层
class VideoStage extends StatefulWidget {
  final VideoPlayerController c;
  final bool full;

  /// 半屏是「进全屏」，全屏是「退出」
  final VoidCallback onFull;

  /// 左上角（返回、标题）、右上角
  final Widget? leading;
  final List<Widget> actions;

  /// 快捷键提示：中间闪一下
  final String hint;

  /// 小窗里只留画面
  final bool bare;
  const VideoStage({
    super.key,
    required this.c,
    this.full = false,
    required this.onFull,
    this.leading,
    this.actions = const [],
    this.hint = '',
    this.bare = false,
  });
  @override
  State<VideoStage> createState() => _VideoStageState();
}

class _VideoStageState extends State<VideoStage> {
  bool _chrome = true, _locked = false;
  Timer? _hide, _flashT;
  Offset _at = Offset.zero;

  Duration? _scrub; // 横划到哪了
  double _scrub0 = 0;
  double? _wasSpeed; // 按住两倍速之前是几倍
  double? _vol;

  // 双击左右：累计跳了几秒，圆弧亮一下
  int _jump = 0;
  bool _jumpFwd = true;

  VideoPlayerController get c => widget.c;

  @override
  void initState() {
    super.initState();
    c.addListener(_tick);
    _arm();
  }

  @override
  void didUpdateWidget(VideoStage old) {
    super.didUpdateWidget(old);
    if (old.c != widget.c) {
      old.c.removeListener(_tick);
      c.addListener(_tick);
    }
  }

  @override
  void dispose() {
    _hide?.cancel();
    _flashT?.cancel();
    c.removeListener(_tick);
    super.dispose();
  }

  bool _wasPlaying = true;
  void _tick() {
    if (!mounted) return;
    final p = c.value.isPlaying;
    // 开始放了就过一会儿收起来；停了就一直留着
    if (p && !_wasPlaying) _arm();
    if (!p && _wasPlaying && !_locked) _chrome = true;
    _wasPlaying = p;
    setState(() {});
  }

  void _arm() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && c.value.isPlaying && _scrub == null)
        setState(() => _chrome = false);
    });
  }

  void _show() {
    if (!_chrome) setState(() => _chrome = true);
    _arm();
  }

  void _toggle() {
    c.value.isPlaying ? c.pause() : c.play();
    _show();
  }

  void _skip(int s) {
    final v = c.value, t = v.position + Duration(seconds: s);
    c.seekTo(
      t.isNegative
          ? Duration.zero
          : (v.duration > Duration.zero && t > v.duration ? v.duration : t),
    );
    _flashT?.cancel();
    setState(() {
      final fwd = s > 0;
      _jump = _jump != 0 && _jumpFwd == fwd ? _jump + s.abs() : s.abs();
      _jumpFwd = fwd;
    });
    _flashT = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _jump = 0);
    });
  }

  void _doubleTap(double w) {
    if (_locked) return;
    if (_at.dx < w * 0.32) return _skip(-10);
    if (_at.dx > w * 0.68) return _skip(10);
    _toggle();
  }

  void _scrubTo(double dx, double w) {
    final v = c.value;
    if (v.duration <= Duration.zero) return;
    // 划一整屏 = 90 秒；短视频按总长来
    final span = math.min(90.0, v.duration.inMilliseconds / 1000 * 0.9);
    _scrub0 += dx / w * span;
    final t = v.position + Duration(milliseconds: (_scrub0 * 1000).round());
    setState(
      () => _scrub = t.isNegative
          ? Duration.zero
          : (t > v.duration ? v.duration : t),
    );
  }

  void _press(bool down) {
    if (down) {
      if (_wasSpeed != null || !c.value.isPlaying) return;
      _wasSpeed = c.value.playbackSpeed;
      c.setPlaybackSpeed(math.max(2, _wasSpeed!));
    } else {
      final s = _wasSpeed;
      if (s == null) return;
      _wasSpeed = null;
      c.setPlaybackSpeed(s);
    }
    setState(() {});
  }

  void _volume(double dy, double h) {
    final v = ((_vol ?? c.value.volume) - dy / h * 1.4).clamp(0.0, 1.0);
    _vol = v;
    c.setVolume(v);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final v = c.value;
    final pic = Center(
      child: AspectRatio(
        aspectRatio: v.aspectRatio > 0 ? v.aspectRatio : 16 / 9,
        child: VideoPlayer(c),
      ),
    );
    if (widget.bare) return pic;
    final still = calm(context);
    final on = _chrome && !_locked;
    final now = _scrub;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        return MouseRegion(
          onHover: Plat.desktop ? (_) => _show() : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (_chrome) {
                setState(() => _chrome = false);
              } else {
                _show();
              }
            },
            onDoubleTapDown: (d) => _at = d.localPosition,
            onDoubleTap: () => _doubleTap(w),
            onLongPressStart: _locked ? null : (_) => _press(true),
            onLongPressEnd: (_) => _press(false),
            onLongPressCancel: () => _press(false),
            onHorizontalDragStart: _locked ? null : (_) => _scrub0 = 0,
            onHorizontalDragUpdate: _locked
                ? null
                : (d) => _scrubTo(d.delta.dx, w),
            onHorizontalDragEnd: _locked
                ? null
                : (_) {
                    final t = _scrub;
                    if (t != null) c.seekTo(t);
                    setState(() => _scrub = null);
                    _show();
                  },
            onHorizontalDragCancel: () =>
                _scrub == null ? null : setState(() => _scrub = null),
            // 全屏时右半边上下划调音量（系统自带的音量不动，只调这个视频的）
            onVerticalDragStart: widget.full && !_locked
                ? (d) => _vol = d.localPosition.dx > w / 2 ? v.volume : null
                : null,
            onVerticalDragUpdate: widget.full && !_locked
                ? (d) => _vol == null ? null : _volume(d.delta.dy, h)
                : null,
            onVerticalDragEnd: widget.full && !_locked
                ? (_) => setState(() => _vol = null)
                : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                pic,
                if (_jump != 0) _ripple(w, h),
                IgnorePointer(
                  ignoring: !on,
                  child: AnimatedOpacity(
                    opacity: on ? 1 : 0,
                    duration: Duration(milliseconds: still ? 0 : 200),
                    child: _overlay(context, v, h),
                  ),
                ),
                if (v.isBuffering && !on)
                  const Center(
                    child: SizedBox.square(
                      dimension: 34,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: Colors.white,
                      ),
                    ),
                  ),
                // 收起操作层时底下留一根细线，知道看到哪了
                if (!on && !widget.full && v.duration > Duration.zero)
                  Align(
                    alignment: Alignment.bottomLeft,
                    child: FractionallySizedBox(
                      widthFactor:
                          (v.position.inMilliseconds /
                                  v.duration.inMilliseconds)
                              .clamp(0.0, 1.0),
                      child: Container(height: 2.5, color: _hot(context)),
                    ),
                  ),
                if (widget.full && !Plat.desktop && (_chrome || !_locked && on))
                  _lock(context),
                if (now != null)
                  _Badge(
                    '${clock(now)} / ${clock(v.duration)}',
                    sub:
                        '${now >= v.position ? '往后' : '往前'} ${(now - v.position).inSeconds.abs()} 秒，松手跳过去',
                  )
                else if (_wasSpeed != null)
                  _Badge(
                    '${speedText(v.playbackSpeed)} 快放中',
                    icon: Icons.fast_forward_rounded,
                    top: true,
                  )
                else if (_vol != null)
                  _Badge(
                    '音量 ${(_vol! * 100).round()}%',
                    icon: _vol == 0
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                  )
                else
                  _Badge(widget.hint),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 黑底上的强调色：主题色太暗就提亮
  Color _hot(BuildContext context) {
    var x = Theme.of(context).colorScheme.primary;
    for (var i = 0; i < 8 && x.computeLuminance() < 0.28; i++) {
      x = Color.lerp(x, Colors.white, 0.12)!;
    }
    return x;
  }

  Widget _ripple(double w, double h) => IgnorePointer(
    child: Align(
      alignment: _jumpFwd ? Alignment.centerRight : Alignment.centerLeft,
      child: ClipPath(
        clipper: _Side(_jumpFwd),
        child: Container(
          width: w * 0.36,
          color: Colors.white.withValues(alpha: 0.16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                _jumpFwd
                    ? Icons.fast_forward_rounded
                    : Icons.fast_rewind_rounded,
                color: Colors.white,
                size: 30,
              ),
              const SizedBox(height: 4),
              Text(
                '$_jump 秒',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _lock(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(left: 14),
        child: IconButton(
          tooltip: _locked ? '解锁' : '锁住，免得误碰',
          style: IconButton.styleFrom(
            backgroundColor: Colors.black45,
            foregroundColor: Colors.white,
            minimumSize: const Size(48, 48),
          ),
          icon: Icon(
            _locked ? Icons.lock_rounded : Icons.lock_open_rounded,
            size: 21,
          ),
          onPressed: () {
            setState(() => _locked = !_locked);
            _show();
          },
        ),
      ),
    ),
  );

  Widget _overlay(BuildContext context, VideoPlayerValue v, double h) {
    final safe = widget.full ? MediaQuery.paddingOf(context) : EdgeInsets.zero;
    final hot = _hot(context);
    final big = h > 260;
    final speed = v.playbackSpeed;
    Widget round(IconData i, String tip, VoidCallback f, double s) =>
        IconButton(
          tooltip: tip,
          style: IconButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: Colors.black26,
            fixedSize: Size.square(s),
            padding: EdgeInsets.zero,
          ),
          icon: Icon(i, size: s * 0.54),
          onPressed: f,
        );
    return Stack(
      fit: StackFit.expand,
      children: [
        // 只压上下两条，中间画面不蒙灰
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0, 0.30, 0.56, 1],
              colors: [
                Color(0x8A000000),
                Color(0x08000000),
                Color(0x08000000),
                Color(0xC0000000),
              ],
            ),
          ),
        ),
        Positioned(
          left: 4 + safe.left,
          right: 4 + safe.right,
          top: 2 + safe.top,
          child: IconTheme.merge(
            data: const IconThemeData(color: Colors.white),
            child: Row(
              children: [
                Expanded(child: widget.leading ?? const SizedBox.shrink()),
                ...widget.actions,
              ],
            ),
          ),
        ),
        if (_scrub == null)
          Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (big) ...[
                  round(Icons.replay_10_rounded, '后退 10 秒', () {
                    _skip(-10);
                    _arm();
                  }, 46),
                  const SizedBox(width: 30),
                ],
                Tooltip(
                  message: v.isPlaying ? '暂停' : '播放',
                  child: MzPress(
                    scale: 0.9,
                    child: Material(
                      color: Colors.white,
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _toggle,
                        child: SizedBox.square(
                          dimension: big ? 68 : 56,
                          child: v.isBuffering && v.isPlaying
                              ? const Padding(
                                  padding: EdgeInsets.all(18),
                                  child: CircularProgressIndicator(
                                    strokeWidth: 3,
                                    color: Colors.black87,
                                  ),
                                )
                              : Icon(
                                  v.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: big ? 40 : 34,
                                  color: Colors.black87,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (big) ...[
                  const SizedBox(width: 30),
                  round(Icons.forward_10_rounded, '快进 10 秒', () {
                    _skip(10);
                    _arm();
                  }, 46),
                ],
              ],
            ),
          ),
        Positioned(
          left: 12 + safe.left,
          right: 2 + safe.right,
          bottom: safe.bottom,
          child: Row(
            children: [
              Text(
                clock(_scrub ?? v.position),
                textScaler: MediaQuery.textScalerOf(
                  context,
                ).clamp(maxScaleFactor: 1.4),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: SeekBar(
                  position: _scrub ?? v.position,
                  duration: v.duration,
                  buffered: v.buffered.isEmpty
                      ? Duration.zero
                      : v.buffered.last.end,
                  wave: false,
                  active: hot,
                  thumb: Colors.white,
                  track: Colors.white.withValues(alpha: 0.32),
                  onSeek: (t) {
                    c.seekTo(t);
                    _arm();
                  },
                  onDrag: (_) => _arm(),
                ),
              ),
              const SizedBox(width: 4),
              Text(
                clock(v.duration),
                textScaler: MediaQuery.textScalerOf(
                  context,
                ).clamp(maxScaleFactor: 1.4),
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (widget.full)
                PopupMenuButton<double>(
                  tooltip: '倍速',
                  initialValue: speed,
                  onSelected: (s) {
                    c.setPlaybackSpeed(s);
                    _arm();
                  },
                  itemBuilder: (_) => [
                    for (final s in videoSpeeds.reversed)
                      PopupMenuItem(
                        value: s,
                        height: 40,
                        child: Text(speedText(s)),
                      ),
                  ],
                  child: SizedBox(
                    width: 52,
                    height: 48,
                    child: Center(
                      child: Text(
                        speed == 1 ? '倍速' : speedText(speed),
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          color: speed == 1 ? Colors.white : hot,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              IconButton(
                color: Colors.white,
                tooltip: widget.full ? '退出全屏（Esc）' : '全屏',
                icon: Icon(
                  widget.full
                      ? Icons.fullscreen_exit_rounded
                      : Icons.fullscreen_rounded,
                  size: 27,
                ),
                onPressed: widget.onFull,
              ),
            ],
          ),
        ),
        if (widget.full && Plat.desktop)
          Positioned(
            left: 0,
            right: 0,
            bottom: 56,
            child: IgnorePointer(
              child: Text(
                PlayerKeys.help,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ),
          ),
      ],
    );
  }
}

/// 双击快进时那块半月形
class _Side extends CustomClipper<Path> {
  final bool right;
  const _Side(this.right);
  @override
  Path getClip(Size s) {
    final p = Path();
    if (right) {
      p
        ..moveTo(s.width, 0)
        ..lineTo(s.width * 0.30, 0)
        ..quadraticBezierTo(
          -s.width * 0.12,
          s.height / 2,
          s.width * 0.30,
          s.height,
        )
        ..lineTo(s.width, s.height);
    } else {
      p
        ..lineTo(s.width * 0.70, 0)
        ..quadraticBezierTo(
          s.width * 1.12,
          s.height / 2,
          s.width * 0.70,
          s.height,
        )
        ..lineTo(0, s.height);
    }
    return p..close();
  }

  @override
  bool shouldReclip(_Side o) => o.right != right;
}

/// 画面中间（或偏上）闪一下的提示
class _Badge extends StatelessWidget {
  final String text;
  final String sub;
  final IconData? icon;
  final bool top;
  const _Badge(this.text, {this.sub = '', this.icon, this.top = false});

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedOpacity(
      opacity: text.isEmpty ? 0 : 1,
      duration: const Duration(milliseconds: 160),
      child: Align(
        alignment: top ? const Alignment(0, -0.72) : const Alignment(0, -0.42),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xCC000000),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Icon(icon, size: 18, color: Colors.white),
                      const SizedBox(width: 7),
                    ],
                    Text(
                      text,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                if (sub.isNotEmpty)
                  Text(
                    sub,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11.5,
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

/// 视频下面那排带字的小按钮
class VideoTool extends StatelessWidget {
  final IconData icon;
  final String label, tooltip;
  final bool on;
  final VoidCallback? onTap;
  const VideoTool({
    super.key,
    required this.icon,
    required this.label,
    String? tooltip,
    this.on = false,
    this.onTap,
  }) : tooltip = tooltip ?? label;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(Rd.m),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 64),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: on ? cs.primary.withValues(alpha: 0.14) : z.card,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: on ? cs.primary : z.edge),
                  ),
                  child: Icon(
                    icon,
                    size: 22,
                    color: on ? cs.primary : cs.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    color: on ? cs.primary : cs.onSurfaceVariant,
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
