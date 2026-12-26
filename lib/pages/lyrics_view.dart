import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../lyrics.dart';
import '../media.dart';
import '../ui.dart';
import '../widgets.dart';

/// 一首歌的歌词和「现在唱到哪句」。换句时才通知，不跟着进度一直刷
class LyricsCtl extends ChangeNotifier {
  final AudioPlayer player;
  LyricsCtl(this.player) {
    _sub = player.positionStream.listen(_onPos);
  }
  late final StreamSubscription<Duration> _sub;
  AudioEntry? entry;
  List<LyricLine> lines = const [];
  String from = '';
  bool loading = true;
  int index = -1;
  int _seq = 0;
  bool _dead = false;

  bool get imported => entry != null && Lyrics.imported(entry!);

  void attach(AudioEntry? e) {
    if (e?.id == entry?.id) return;
    entry = e;
    unawaited(reload());
  }

  Future<void> reload() async {
    final my = ++_seq;
    final e = entry;
    lines = const [];
    from = '';
    index = -1;
    loading = e != null;
    // 可能正在 build 里（换歌时），下一拍再通知
    scheduleMicrotask(() {
      if (!_dead) notifyListeners();
    });
    if (e == null) return;
    final (l, f) = await Lyrics.load(e);
    if (_dead || my != _seq) return;
    lines = l;
    from = f;
    loading = false;
    index = lyricIndexAt(lines, player.position);
    notifyListeners();
  }

  void _onPos(Duration d) {
    if (lines.isEmpty) return;
    final i = lyricIndexAt(lines, d);
    if (i == index) return;
    index = i;
    notifyListeners();
  }

  /// 某个时间点唱的是哪句（拖进度条时给提示用）
  String at(Duration d) {
    final i = lyricIndexAt(lines, d);
    return i < 0 || i >= lines.length ? '' : lines[i].text;
  }

  @override
  void dispose() {
    _dead = true;
    _sub.cancel();
    super.dispose();
  }
}

/// 选一个 .lrc / .srt 给这首歌
Future<void> importLyrics(BuildContext context, LyricsCtl ctl) async {
  final e = ctl.entry;
  if (e == null) return;
  final fs = await FilePicker.pickFiles(dialogTitle: '选歌词文件（.lrc / .srt）');
  if (fs.isEmpty) return;
  try {
    final n = await Lyrics.import(
      e,
      await fs.first.readAsBytes(),
      fs.first.name,
    );
    if (context.mounted) toast(context, '导入了 $n 句');
    await ctl.reload();
  } on FormatException catch (e) {
    if (context.mounted) toast(context, e.message);
  } catch (e) {
    if (context.mounted) toast(context, '导入失败：$e');
  }
}

/// 封面下面那几句：现在这句大，下一句小。点了看全部
class LyricsPeek extends StatelessWidget {
  final LyricsCtl ctl;
  final VoidCallback onOpen;
  final double size;
  final TextAlign align;
  const LyricsPeek({
    super.key,
    required this.ctl,
    required this.onOpen,
    this.size = 20,
    this.align = TextAlign.start,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final still = MediaQuery.disableAnimationsOf(context);
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final l = ctl.lines;
        if (l.isEmpty) {
          return Align(
            alignment: align == TextAlign.start
                ? Alignment.centerLeft
                : Alignment.center,
            heightFactor: 1,
            child: ctl.loading
                ? Text(
                    '找歌词…',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  )
                : Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '没有歌词',
                        style: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => importLyrics(context, ctl),
                        child: const Text('导入歌词'),
                      ),
                    ],
                  ),
          );
        }
        final i = ctl.index;
        String line(int k) => k < 0 || k >= l.length
            ? ''
            : (l[k].text.isEmpty ? '· · ·' : l[k].text);
        return Semantics(
          button: true,
          label: '看全部歌词',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onOpen,
            child: AnimatedSwitcher(
              duration: Duration(milliseconds: still ? 0 : 360),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              layoutBuilder: (cur, prev) => Stack(
                alignment: Alignment.topLeft,
                children: [...prev, ?cur],
              ),
              transitionBuilder: (c, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                    begin: Offset(
                      0,
                      a.status == AnimationStatus.reverse ? -0.22 : 0.22,
                    ),
                    end: Offset.zero,
                  ).animate(a),
                  child: c,
                ),
              ),
              child: SizedBox(
                key: ValueKey(i),
                width: double.infinity,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      i < 0 ? '♪' : line(i),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: align,
                      style: Ty.title(
                        context,
                        size,
                        color: cs.primary,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      line(i + 1),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: align,
                      style: TextStyle(
                        fontSize: size * 0.66,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 整屏歌词：当前句放大，跟着唱慢慢往上走，离得越远越淡。
/// 手一拨就停下，中间出一条线：这句是几分几秒，点播放从这句开始；三秒不动又跟上
class LyricsView extends StatefulWidget {
  final LyricsCtl ctl;

  /// 上下留白、左右边距
  final EdgeInsets padding;
  final double size;
  const LyricsView({
    super.key,
    required this.ctl,
    this.padding = const EdgeInsets.symmetric(horizontal: 24),
    this.size = 20,
  });
  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  static const _grow = 1.2; // 当前句放大多少
  static const _eye = 0.38; // 当前句停在从上往下多少的地方
  final _sc = ScrollController();
  List<double> _h = const [], _top = const [];
  String _measured = '';
  double _view = 0;
  bool _hand = false; // 手在拨
  int _aim = 0;
  Timer? _back;
  int _shown = -2;

  LyricsCtl get ctl => widget.ctl;

  @override
  void initState() {
    super.initState();
    ctl.addListener(_changed);
  }

  @override
  void didUpdateWidget(LyricsView old) {
    super.didUpdateWidget(old);
    if (old.ctl != widget.ctl) {
      old.ctl.removeListener(_changed);
      ctl.addListener(_changed);
    }
  }

  @override
  void dispose() {
    _back?.cancel();
    ctl.removeListener(_changed);
    _sc.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
  }

  double _target(int i) {
    if (i < 0 || i >= _h.length) return 0;
    return (_top[i] + _h[i] / 2).clamp(0.0, _sc.position.maxScrollExtent);
  }

  void _follow({bool jump = false}) {
    if (!mounted || !_sc.hasClients || _hand || _h.isEmpty) return;
    final i = ctl.index;
    if (i == _shown && !jump) return;
    final far = _shown < 0 || (i - _shown).abs() > 12;
    _shown = i;
    final to = _target(i);
    if (jump || far || MediaQuery.disableAnimationsOf(context)) {
      _sc.jumpTo(to);
    } else {
      _sc.animateTo(
        to,
        duration: const Duration(milliseconds: 520),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  /// 算每句占多高（长句会折行），这样不用把几百句都画出来也能对准
  void _measure(double w, TextScaler ts, TextStyle st) {
    final key =
        '${identityHashCode(ctl.lines)}|${w.round()}|${ts.scale(100)}|${st.fontFamily}|${widget.size}';
    if (key == _measured) return;
    _measured = key;
    final room = w / _grow, em = ts.scale(widget.size);
    final h = <double>[], top = <double>[];
    var y = 0.0;
    double? one;
    double lay(String t) {
      final p = TextPainter(
        text: TextSpan(text: t, style: st),
        textDirection: TextDirection.ltr,
        textScaler: ts,
      )..layout(maxWidth: room);
      final r = p.height;
      p.dispose();
      return r;
    }

    for (final l in ctl.lines) {
      var guess = 0.0;
      for (final c in l.text.runes) {
        guess += c > 0x2E80 ? em : em * 0.62;
      }
      final t = guess < room * 0.94 ? (one ??= lay('喵')) : lay(l.text);
      final row = t * (1 + (_grow - 1) * 0.6) + 20;
      h.add(row);
      top.add(y);
      y += row;
    }
    _h = h;
    _top = top;
    _shown = -2;
    WidgetsBinding.instance.addPostFrameCallback((_) => _follow(jump: true));
  }

  void _touched() {
    _back?.cancel();
    if (!_hand) setState(() => _hand = true);
  }

  void _release() {
    _back?.cancel();
    _back = Timer(const Duration(seconds: 3), _resume);
  }

  void _resume() {
    if (!mounted) return;
    _back?.cancel();
    setState(() => _hand = false);
    _shown = ctl.index - 1; // 滑回去，不是跳回去
    _follow();
  }

  void _aimAt() {
    if (!_sc.hasClients || _h.isEmpty) return;
    final y = _sc.offset;
    var lo = 0, hi = _top.length - 1;
    while (lo < hi) {
      final m = (lo + hi + 1) >> 1;
      _top[m] <= y ? lo = m : hi = m - 1;
    }
    if (lo != _aim) setState(() => _aim = lo);
  }

  void _jump(int k) {
    ctl.player.seek(ctl.lines[k].at);
    _back?.cancel();
    if (_hand) setState(() => _hand = false);
    _shown = -1;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lines = ctl.lines;
    if (lines.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (ctl.loading)
                Text('找歌词…', style: TextStyle(color: cs.onSurfaceVariant))
              else ...[
                Icon(
                  Icons.lyrics_outlined,
                  size: 40,
                  color: cs.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text('没有歌词', style: Ty.title(context, 20)),
                const SizedBox(height: 4),
                Text(
                  '有 .lrc 或 .srt 文件的话，可以自己放进来',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                ),
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.file_open_outlined, size: 18),
                  label: const Text('导入歌词'),
                  onPressed: () => importLyrics(context, ctl),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final st = Ty.title(context, widget.size, height: 1.4);
    final cur = ctl.index;
    final still = MediaQuery.disableAnimationsOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        _view = box.maxHeight;
        final w = math.max(40.0, box.maxWidth - widget.padding.horizontal);
        _measure(w, MediaQuery.textScalerOf(context), st);
        return Stack(
          children: [
            NotificationListener<ScrollNotification>(
              onNotification: (n) {
                if (n is ScrollStartNotification && n.dragDetails != null)
                  _touched();
                if (n is ScrollUpdateNotification && _hand) _aimAt();
                if (n is ScrollEndNotification && _hand) _release();
                return false;
              },
              child: ListView.builder(
                controller: _sc,
                padding: EdgeInsets.fromLTRB(
                  widget.padding.left,
                  _view * _eye,
                  widget.padding.right,
                  _view * (1 - _eye),
                ),
                itemCount: lines.length,
                itemExtentBuilder: (i, _) => i < _h.length ? _h[i] : null,
                itemBuilder: (_, k) {
                  final far = (k - cur).abs();
                  final on = k == cur;
                  // 越远越淡；唱过的淡得更快，到顶上正好化没，不会被齐齐切掉
                  final n = _hand ? (k - _aim).abs() : far;
                  final a = _hand
                      ? (n == 0
                            ? 1.0
                            : (k < _aim
                                  ? math.max(0.08, 0.84 - n * 0.19)
                                  : math.max(0.30, 0.78 - n * 0.09)))
                      : on
                      ? 1.0
                      : k < cur
                      ? const [1.0, 0.42, 0.26, 0.12, 0.0][math.min(far, 4)]
                      : math.max(0.16, 0.64 - far * 0.08);
                  final t = lines[k].text;
                  return Semantics(
                    button: true,
                    selected: on,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _jump(k),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: AnimatedScale(
                          scale: on ? _grow : 1,
                          alignment: Alignment.centerLeft,
                          duration: Duration(milliseconds: still ? 0 : 420),
                          curve: Curves.easeOutCubic,
                          child: SizedBox(
                            width: w / _grow,
                            child: AnimatedDefaultTextStyle(
                              duration: Duration(milliseconds: still ? 0 : 420),
                              style: st.copyWith(
                                color: cs.onSurface.withValues(alpha: a),
                              ),
                              child: Text(t.isEmpty ? '· · ·' : t),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_hand && _aim < lines.length)
              Positioned(
                left: widget.padding.left,
                right: math.max(4, widget.padding.right - 14),
                top: _view * _eye - 22,
                height: 44,
                child: Row(
                  children: [
                    Expanded(
                      child: IgnorePointer(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            height: 1,
                            color: cs.onSurface.withValues(alpha: 0.18),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Material(
                      color: cs.primary,
                      shape: const StadiumBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _jump(_aim),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(8, 7, 12, 7),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                                color: cs.onPrimary,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                clock(lines[_aim].at),
                                style: TextStyle(
                                  color: cs.onPrimary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 歌词下面那行：从哪来的、导入、删掉导入的
class LyricsTools extends StatelessWidget {
  final LyricsCtl ctl;
  const LyricsTools(this.ctl, {super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) => ctl.lines.isEmpty
          ? const SizedBox.shrink()
          : Row(
              children: [
                Expanded(
                  child: Text(
                    '歌词 · ${ctl.from}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                  ),
                ),
                if (ctl.imported)
                  TextButton(
                    onPressed: () async {
                      await Lyrics.forget(ctl.entry!);
                      await ctl.reload();
                    },
                    child: const Text('删掉导入的'),
                  ),
                TextButton(
                  onPressed: () => importLyrics(context, ctl),
                  child: Text(ctl.imported ? '换一份' : '导入歌词'),
                ),
              ],
            ),
    );
  }
}
