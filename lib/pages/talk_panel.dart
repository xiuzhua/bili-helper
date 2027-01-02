// 陪刷看得见的部分：小球、旁边冒出来的一小条、整块面板。
//
// 安卓上它画在悬浮窗里（另开的一个引擎，什么插件都没有），所以这里只认 [TalkFeed]，
// 不碰存储、不碰网络；点了什么都交给 [onAct]。电脑上同一块面板直接放在置顶小窗里。
//
// 样子参考：RikkaHub 的「点一下说、再点一下停」，xiaozhi-android-client 的语音球；都没有抄代码。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../catfood.dart';
import '../md_view.dart';
import '../talk.dart';
import '../ui.dart';

/// 面板要显示的东西，外面推过来
class TalkFeed extends ChangeNotifier {
  TalkVm vm = const TalkVm();

  /// 刚截过屏：面板边上亮一圈
  int flash = 0;

  void set(TalkVm v) {
    vm = v;
    notifyListeners();
  }

  void tail(int id, String text) {
    for (final l in vm.lines.reversed) {
      if (l.id != id) continue;
      l.text = text;
      notifyListeners();
      return;
    }
  }

  void lite(double level, String draft) {
    vm = vm.lite(level, draft);
    notifyListeners();
  }

  void blink() {
    flash++;
    notifyListeners();
  }
}

/// 现在的颜色：开着麦克风是红的，在看屏幕是绿的（自动看着就一直绿），其余跟主题
Color? talkAlarm(BuildContext c, TalkVm v) => v.phase == TalkPhase.looking
    ? c.mz.down.base
    : v.mic
    ? c.mz.music.base
    : v.auto
    ? c.mz.down.base
    : null;

String talkState(TalkVm v) => v.phase == TalkPhase.idle
    ? v.mic
          ? '麦克风开着'
          : v.linked
          ? '语音接通着'
          : v.auto
          ? '自动看着屏幕'
          : v.shot
          ? '还记着刚才那一眼'
          : '点眼睛我才看屏幕'
    : v.phase.label;

// =====================================================================
// 小球
// =====================================================================

class TalkBall extends StatelessWidget {
  final TalkFeed feed;
  final double size;
  const TalkBall({super.key, required this.feed, this.size = 56});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: feed,
    builder: (context, _) {
      final v = feed.vm, z = context.mz;
      final alarm = talkAlarm(context, v);
      return Semantics(
        button: true,
        label: '喵载陪刷，点一下打开。${talkState(v)}',
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            foregroundPainter: _HaloPainter(
              color: alarm ?? z.fur,
              // 自动看：平时一圈绿，真把图发出去的那一会儿变粗
              level: v.mic
                  ? v.level
                  : v.auto && v.autoBusy
                  ? 1
                  : 0,
              on: alarm != null || v.busy,
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: z.card,
                  border: Border.all(color: z.edge),
                ),
                child: ClipOval(child: _Face(size: size - 8)),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// 谁在当值就是谁的脸
class _Face extends StatelessWidget {
  final double size;
  const _Face({required this.size});
  @override
  Widget build(BuildContext context) => CatFood.on
      ? CatSticker('hi', size: size)
      : Padding(
          padding: EdgeInsets.only(top: size * 0.22),
          child: OverflowBox(
            maxWidth: size * 1.18,
            alignment: Alignment.topCenter,
            child: Image.asset(
              CatFood.peek,
              width: size * 1.18,
              cacheWidth: 200,
              filterQuality: FilterQuality.medium,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) =>
                  Icon(Icons.pets_rounded, size: size * 0.5),
            ),
          ),
        );
}

class _HaloPainter extends CustomPainter {
  final Color color;
  final double level;
  final bool on;
  const _HaloPainter({
    required this.color,
    required this.level,
    required this.on,
  });

  @override
  void paint(Canvas canvas, Size s) {
    if (!on) return;
    final w = 2.5 + level * 1.5;
    canvas.drawCircle(
      s.center(Offset.zero),
      s.width / 2 - w / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..color = color.withValues(alpha: 0.55 + 0.45 * level),
    );
    // 右上角一个实心点：麦克风开着 / 在看，一眼就看得见
    canvas.drawCircle(
      Offset(s.width * 0.85, s.height * 0.15),
      s.width * 0.09,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_HaloPainter o) =>
      o.color != color || o.level != level || o.on != on;
}

// =====================================================================
// 收成小球时，它说的话在旁边冒一小条
// =====================================================================

/// 小条里写什么；空串 = 不冒
String talkPeek(TalkVm v) {
  if (v.phase == TalkPhase.hearing || v.phase == TalkPhase.asr) {
    return v.draft.isEmpty ? '${v.phase.label}…' : v.draft;
  }
  if (v.lines.isEmpty) return '';
  final l = v.lines.last;
  if (l.who == 'me') return v.busy ? '${v.phase.label}…' : '';
  return plainMath(
    l.text,
  ).replaceAll(CatFood.tagRe, '').replaceAll(RegExp(r'[*`#>]+'), '').trim();
}

class TalkStrip extends StatelessWidget {
  final TalkFeed feed;

  /// 小球贴在左边（小条在右）还是右边
  final bool left;
  final VoidCallback? onTap;
  const TalkStrip({
    super.key,
    required this.feed,
    this.left = true,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: feed,
    builder: (context, _) {
      final z = context.mz;
      final text = talkPeek(feed.vm);
      return Align(
        alignment: left ? Alignment.centerLeft : Alignment.centerRight,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: z.card,
              borderRadius: BorderRadius.circular(Rd.m),
              border: Border.all(color: z.edge),
            ),
            child: Text(
              // 字是一点点来的：让人看见最后那几句
              text.length > 72 ? '…${text.substring(text.length - 72)}' : text,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: Ty.row(context).copyWith(fontSize: 13.5, height: 1.45),
            ),
          ),
        ),
      );
    },
  );
}

// =====================================================================
// 面板
// =====================================================================

class TalkPanel extends StatefulWidget {
  final TalkFeed feed;
  final void Function(String a, [Object? arg]) onAct;

  /// 收成小球；电脑上没有小球，传 null 就不显示
  final VoidCallback? onMini;

  /// 悬浮窗平时不抢键盘：要打字时先跟系统把窗口改成能输入的，好了再亮光标
  final Future<void> Function(bool on)? onFocus;

  /// 电脑上拖标题栏挪窗口
  final VoidCallback? onDrag;
  final double radius;
  const TalkPanel({
    super.key,
    required this.feed,
    required this.onAct,
    this.onMini,
    this.onFocus,
    this.onDrag,
    this.radius = Rd.l,
  });

  @override
  State<TalkPanel> createState() => _TalkPanelState();
}

class _TalkPanelState extends State<TalkPanel>
    with SingleTickerProviderStateMixin {
  final _text = TextEditingController();
  final _node = FocusNode();
  final _scroll = ScrollController();
  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  int _flash = 0, _lastId = 0;
  bool _more = false;

  @override
  void initState() {
    super.initState();
    widget.feed.addListener(_onFeed);
    _text.addListener(_redraw);
    _node.addListener(_onNode);
    _flash = widget.feed.flash;
    // 收成小球时答完的那句，点开面板再去要
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _askNext(widget.feed.vm);
    });
  }

  @override
  void didUpdateWidget(TalkPanel o) {
    super.didUpdateWidget(o);
    if (o.feed != widget.feed) {
      o.feed.removeListener(_onFeed);
      widget.feed.addListener(_onFeed);
    }
  }

  @override
  void dispose() {
    widget.feed.removeListener(_onFeed);
    _text.dispose();
    _node.dispose();
    _scroll.dispose();
    _blink.dispose();
    super.dispose();
  }

  bool _had = false;
  void _redraw() {
    // 只有「空着 ↔ 有字」要换按钮
    final has = _text.text.trim().isNotEmpty;
    if (has != _had) setState(() => _had = has);
  }

  void _onNode() {
    if (!_node.hasFocus) unawaited(widget.onFocus?.call(false));
    setState(() {});
  }

  void _onFeed() {
    if (!mounted) return;
    if (widget.feed.flash != _flash) {
      _flash = widget.feed.flash;
      if (!calm(context)) _blink.forward(from: 0);
    }
    final l = widget.feed.vm.lines;
    final id = l.isEmpty ? 0 : l.last.id;
    // 自己又说了一句：不管翻到哪儿，都回到最下面
    if (id != _lastId && l.isNotEmpty && l.last.who == 'me') {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    _lastId = id;
    _askNext(widget.feed.vm);
    setState(() {});
  }

  void _send() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    HapticFeedback.selectionClick();
    _text.clear();
    widget.onAct('send', t);
  }

  void _look() {
    HapticFeedback.lightImpact();
    final t = _text.text.trim();
    _text.clear();
    _node.unfocus();
    widget.onAct('look', t);
  }

  Future<void> _wantType() async {
    await widget.onFocus?.call(true);
    if (mounted) _node.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final z = context.mz, cs = Theme.of(context).colorScheme;
    final v = widget.feed.vm;
    final alarm = talkAlarm(context, v);
    final r = BorderRadius.circular(widget.radius);
    // 窗口就这么大：系统字调得再大，这里最多放到 1.3 倍，不然一屏只剩两行
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: _frame(context, v, r, alarm, cs, z),
    );
  }

  Widget _frame(
    BuildContext context,
    TalkVm v,
    BorderRadius r,
    Color? alarm,
    ColorScheme cs,
    MzColors z,
  ) {
    return AnimatedBuilder(
      animation: _blink,
      builder: (context, child) {
        // 看完一眼，边上亮一圈再淡掉
        final t = _blink.isAnimating ? 1 - _blink.value : 0.0;
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(color: cs.surface, borderRadius: r),
          foregroundDecoration: BoxDecoration(
            borderRadius: r,
            border: Border.all(
              color: t > 0
                  ? Color.lerp(alarm ?? z.edge, z.down.base, t)!
                  : alarm ?? z.edge,
              width: 1 + (alarm != null ? 1 : 0) + 2 * t,
            ),
          ),
          child: child,
        );
      },
      child: Material(
        type: MaterialType.transparency,
        child: LayoutBuilder(
          builder: (context, box) => Column(
            children: [
              _head(context, v),
              if (v.auto) _autoBar(context, v),
              if (_more)
                // 窗口拖得很小时，几排开关不能把聊天挤没了
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: box.maxHeight * 0.34),
                  child: SingleChildScrollView(child: _switches(context, v)),
                ),
              Expanded(child: _body(context, v)),
              if (v.shot && !v.auto) _shotBar(context),
              _foot(context, v),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------- 上面 ----------------

  Widget _head(BuildContext context, TalkVm v) {
    final z = context.mz;
    final hot = talkAlarm(context, v);
    final t = headTone(context, z.ai);
    // 夜色底上，警告色要提亮才看得清
    final alarm = hot == null ? null : Color.lerp(hot, Colors.white, 0.5);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: widget.onDrag == null ? null : (_) => widget.onDrag!(),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        color: t.bg,
        child: CustomPaint(
          painter: TabbyPainter(t.stripe, reach: 0.42, count: 3, width: 14),
          child: Row(
            children: [
              const SizedBox(width: 10),
              ClipOval(
                child: ColoredBox(
                  color: z.card,
                  child: const SizedBox(
                    width: 30,
                    height: 30,
                    child: _Face(size: 30),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '陪你刷',
                      maxLines: 1,
                      style: Ty.title(
                        context,
                        17,
                        color: t.on,
                      ).copyWith(height: 1.15),
                    ),
                    Text(
                      talkState(v),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          Ty.sub(
                            context,
                            color: alarm ?? t.on.withValues(alpha: 0.78),
                          ).copyWith(
                            fontSize: 11,
                            height: 1.3,
                            fontWeight: alarm != null ? FontWeight.w700 : null,
                          ),
                    ),
                  ],
                ),
              ),
              _icon(
                _more ? Icons.expand_less_rounded : Icons.tune_rounded,
                '说话方式',
                () => setState(() => _more = !_more),
              ),
              if (widget.onMini != null)
                _icon(Icons.remove_rounded, '收成小球', () {
                  _node.unfocus();
                  widget.onMini!();
                }),
              _icon(Icons.close_rounded, '关掉陪刷', () => widget.onAct('close')),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }

  Widget _icon(IconData i, String tip, VoidCallback onTap) => Semantics(
    button: true,
    label: tip,
    child: InkResponse(
      onTap: onTap,
      radius: 22,
      child: SizedBox(
        width: 40,
        height: 44,
        child: Icon(i, size: 20, color: headTone(context, context.mz.ai).on),
      ),
    ),
  );

  Widget _switches(BuildContext context, TalkVm v) => Container(
    alignment: Alignment.centerLeft,
    padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        MzChip(
          '先变成字',
          icon: Icons.subtitles_rounded,
          on: !v.live,
          onTap: () => widget.onAct('live', false),
        ),
        MzChip(
          '实时通话',
          icon: Icons.graphic_eq_rounded,
          on: v.live,
          onTap: () => widget.onAct('live', true),
        ),
        if (v.live && v.canFree)
          MzChip(
            '免提',
            icon: Icons.hearing_rounded,
            on: v.hands,
            onTap: () => widget.onAct('hands', !v.hands),
          )
        // 还没有能念的也摆着：点了会说去哪儿填
        else if (!v.live) ...[
          MzChip(
            '念出来',
            icon: Icons.volume_up_rounded,
            on: v.say && v.canSay,
            onTap: () => widget.onAct('say', !(v.say && v.canSay)),
          ),
          if (v.canSay)
            MzChip(
              '接着听',
              icon: Icons.hearing_rounded,
              on: v.loop,
              onTap: () => widget.onAct('loop', !v.loop),
            ),
        ],
        if (v.autoOk && !v.auto)
          MzChip(
            '自动看',
            icon: Icons.remove_red_eye_rounded,
            hue: context.mz.down,
            onTap: () {
              setState(() => _more = false);
              widget.onAct('auto');
            },
          ),
        MzChip(
          '重新聊',
          icon: Icons.cleaning_services_rounded,
          onTap: () => widget.onAct('clear'),
        ),
      ],
    ),
  );

  /// 自动看着的时候一直在最上面：看了多少、花了多少，点「停」马上停
  Widget _autoBar(BuildContext context, TalkVm v) {
    final z = context.mz;
    return Container(
      color: z.down.soft,
      padding: const EdgeInsets.fromLTRB(12, 0, 6, 0),
      child: Row(
        children: [
          Icon(Icons.remove_red_eye_rounded, size: 15, color: z.down.ink),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              v.autoTxt,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Ty.sub(
                context,
                color: z.down.ink,
              ).copyWith(fontSize: 11.5),
            ),
          ),
          InkWell(
            key: const ValueKey('autoStop'),
            borderRadius: BorderRadius.circular(Rd.s),
            onTap: () {
              HapticFeedback.lightImpact();
              widget.onAct('auto');
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(
                '停',
                style: Ty.sub(
                  context,
                  color: z.down.ink,
                ).copyWith(fontSize: 13, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------- 中间 ----------------

  /// 答完以后那三句：打开着面板、看见答完了，才去要
  int _wanted = 0;
  void _askNext(TalkVm v) {
    if (!v.nextOn || v.phase != TalkPhase.idle || v.lines.isEmpty) return;
    final l = v.lines.last;
    if (l.who != 'ai' || l.auto || l.voice || l.id == _wanted) return;
    _wanted = l.id;
    if (v.nextId != l.id) widget.onAct('next', l.id);
  }

  Widget _nexts(BuildContext context, TalkVm v) => Padding(
    key: ValueKey('next-${v.nextId}'),
    padding: const EdgeInsets.fromLTRB(2, 2, 0, 6),
    child: Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final s in v.next)
          MzChip(
            s,
            hue: context.mz.ai,
            onTap: () {
              HapticFeedback.selectionClick();
              widget.onAct('send', s);
            },
          ),
      ],
    ),
  );

  static const starts = [
    ('看一眼，聊两句', Icons.visibility_rounded, ''),
    ('这讲的是什么', Icons.help_outline_rounded, '这个画面在讲什么？'),
    ('这题怎么做', Icons.edit_note_rounded, '画面里这道题怎么做？一步一步讲'),
    ('这弹幕啥梗', Icons.forum_rounded, '弹幕里这个梗是什么意思？'),
  ];

  Widget _body(BuildContext context, TalkVm v) {
    if (v.lines.isEmpty) return _empty(context, v);
    final last = v.lines.last;
    final waiting = v.busy && last.who != 'ai';
    // 倒着放：最底下就是 0，新字吐出来自然跟着
    return ListView(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      physics: const ClampingScrollPhysics(),
      children: [
        if (waiting) const _Dots(key: ValueKey('dots')),
        if (v.next.isNotEmpty && v.nextId == last.id) _nexts(context, v),
        for (final l in v.lines.reversed) _line(context, l),
      ],
    );
  }

  Widget _empty(BuildContext context, TalkVm v) => LayoutBuilder(
    builder: (context, c) => SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: math.max(0, c.maxHeight - 12)),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              v.cant.isEmpty ? CatFood.say('刷到什么了？') : '还差一步',
              style: Ty.card(context),
            ),
            const SizedBox(height: 4),
            Text(
              v.cant.isNotEmpty
                  ? v.cant
                  : v.auto
                  ? '我自己看着呢，画面变了就跟你聊两句。你也可以打字、说话。'
                  : '打字、说话都行。你点了眼睛，我才看一眼屏幕，看完不留图。',
              style: Ty.sub(context),
            ),
            if (v.cant.isEmpty) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (t, i, q) in starts)
                    MzChip(
                      t,
                      icon: i,
                      hue: context.mz.ai,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        widget.onAct('look', q);
                      },
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _line(BuildContext context, TalkLine l) {
    final cs = Theme.of(context).colorScheme, z = context.mz;
    switch (l.who) {
      case 'me':
        return Align(
          key: ValueKey(l.id),
          alignment: Alignment.centerRight,
          child: Container(
            margin: const EdgeInsets.fromLTRB(36, 8, 0, 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: z.ai.vivid,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(14),
                topRight: Radius.circular(14),
                bottomLeft: Radius.circular(14),
                bottomRight: Radius.circular(3),
              ),
            ),
            child: Text.rich(
              TextSpan(
                children: [
                  if (l.look || l.voice)
                    WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Icon(
                          l.look ? Icons.visibility_rounded : Icons.mic_rounded,
                          size: 14,
                          color: z.ai.on,
                          semanticLabel: l.look ? '带着一眼屏幕' : '说的',
                        ),
                      ),
                    ),
                  TextSpan(text: l.text),
                ],
              ),
              style: Ty.row(context, color: z.ai.on).copyWith(height: 1.45),
            ),
          ),
        );
      case 'ai':
        return Padding(
          key: ValueKey(l.id),
          padding: const EdgeInsets.fromLTRB(2, 4, 16, 6),
          child: !l.auto
              ? _aiText(l.text)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 4, right: 6),
                      child: Icon(
                        Icons.remove_red_eye_rounded,
                        size: 14,
                        color: z.down.base,
                        semanticLabel: '它自己看着说的',
                      ),
                    ),
                    Expanded(child: _aiText(l.text)),
                  ],
                ),
        );
      default:
        final err = l.who == 'err';
        return Container(
          key: ValueKey(l.id),
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: err ? cs.errorContainer : z.sunk,
            borderRadius: BorderRadius.circular(Rd.s),
          ),
          child: Text(
            l.text,
            style: Ty.sub(
              context,
              color: err ? cs.onErrorContainer : null,
            ).copyWith(height: 1.45),
          ),
        );
    }
  }

  Widget _aiText(String s) {
    if (!CatFood.tagRe.hasMatch(s)) return MdView(s, fontSize: 14.5);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final p in CatFood.split(s))
          if (p.sticker != null && CatFood.on)
            CatSticker(p.sticker!, size: 72)
          else if ((p.text ?? '').trim().isNotEmpty)
            // 模型偶尔会自己编一个没有的表情，别把方括号露出来
            MdView(
              p.text!.replaceAll(CatFood.tagRe, '').trim(),
              fontSize: 14.5,
            ),
      ],
    );
  }

  Widget _shotBar(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 2, 6, 2),
    child: Row(
      children: [
        Icon(Icons.visibility_rounded, size: 14, color: context.mz.down.base),
        const SizedBox(width: 5),
        Expanded(
          child: Text(
            '接着问还是看刚才那张',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Ty.sub(context).copyWith(fontSize: 11.5),
          ),
        ),
        InkWell(
          borderRadius: BorderRadius.circular(Rd.s),
          onTap: () => widget.onAct('forget'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Text(
              '忘掉',
              style: Ty.sub(
                context,
                color: context.mz.down.ink,
              ).copyWith(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    ),
  );

  // ---------------- 下面 ----------------

  Widget _foot(BuildContext context, TalkVm v) {
    final z = context.mz;
    if (v.mic || v.phase == TalkPhase.hearing) return _hearing(context, v);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _round(
            Icons.visibility_rounded,
            '看一眼屏幕',
            v.phase == TalkPhase.looking ? null : _look,
            hue: z.down,
          ),
          const SizedBox(width: 6),
          Expanded(child: _field(context)),
          const SizedBox(width: 6),
          if (v.busy)
            _round(
              Icons.stop_rounded,
              '停下',
              () => widget.onAct('halt'),
              solid: true,
            )
          else if (_had)
            _round(Icons.arrow_upward_rounded, '发出去', _send, solid: true)
          else
            _round(
              v.live ? Icons.graphic_eq_rounded : Icons.mic_rounded,
              v.live ? '跟实时语音模型说话' : '说话',
              () {
                HapticFeedback.lightImpact();
                widget.onAct('mic');
              },
              solid: true,
            ),
        ],
      ),
    );
  }

  Widget _field(BuildContext context) {
    final z = context.mz, cs = Theme.of(context).colorScheme;
    final f = TextField(
      controller: _text,
      focusNode: _node,
      minLines: 1,
      maxLines: 4,
      textInputAction: TextInputAction.send,
      onSubmitted: (_) => _send(),
      style: Ty.row(context).copyWith(fontWeight: FontWeight.w400),
      decoration: InputDecoration(
        isDense: true,
        hintText: '说点什么',
        filled: true,
        fillColor: z.sunk,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 11,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Rd.l),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Rd.l),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Rd.l),
          borderSide: BorderSide(color: cs.primary),
        ),
      ),
    );
    if (widget.onFocus == null || _node.hasFocus) return f;
    // 先让系统把窗口改成能打字的，再把光标给它
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => unawaited(_wantType()),
      child: AbsorbPointer(child: f),
    );
  }

  Widget _hearing(BuildContext context, TalkVm v) {
    final z = context.mz;
    final free = v.live && v.hands;
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        color: z.music.soft,
        borderRadius: BorderRadius.circular(Rd.l),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            height: 24,
            child: CustomPaint(
              painter: _WavePainter(z.music.base, v.level, v.draft.length),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              v.draft.isNotEmpty
                  ? v.draft
                  : free
                  ? '麦克风一直开着，直接说就行'
                  : v.loop && !v.live
                  ? '接着说，我听着。不聊了点叉'
                  : '在听你说，说完点一下',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Ty.sub(
                context,
                color: z.music.ink,
              ).copyWith(fontSize: 13, height: 1.4),
            ),
          ),
          if (!free)
            _icon(Icons.close_rounded, '不说了', () => widget.onAct('halt')),
          _round(
            free ? Icons.mic_off_rounded : Icons.check_rounded,
            free ? '关掉麦克风' : '说完了',
            () => widget.onAct('mic'),
            solid: true,
            hue: z.music,
          ),
        ],
      ),
    );
  }

  Widget _round(
    IconData i,
    String tip,
    VoidCallback? onTap, {
    bool solid = false,
    Hue? hue,
  }) {
    final z = context.mz;
    return Semantics(
      button: true,
      label: tip,
      child: MzPress(
        scale: 0.9,
        child: Material(
          color: solid ? Colors.transparent : (hue ?? z.ai).soft,
          shape: const SlantBorder(radius: 13),
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: solid
                ? BoxDecoration(color: hue?.vivid ?? z.fur)
                : null,
            child: InkWell(
              onTap: onTap,
              child: SizedBox(
                width: 42,
                height: 42,
                child: Icon(
                  i,
                  size: 21,
                  color: solid ? hue?.on ?? z.onFur : (hue ?? z.ai).base,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 在想的三个点
class _Dots extends StatefulWidget {
  const _Dots({super.key});
  @override
  State<_Dots> createState() => _DotsState();
}

class _DotsState extends State<_Dots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    calm(context) ? _c.stop() : _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 0, 10),
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Row(
          children: [
            for (var i = 0; i < 3; i++)
              Container(
                width: 7,
                height: 7,
                margin: const EdgeInsets.only(right: 5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.withValues(
                    alpha:
                        0.35 +
                        0.5 *
                            math
                                .max(
                                  0,
                                  math.sin((_c.value * 2 - i * 0.3) * math.pi),
                                )
                                .toDouble(),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 声音有多大就有多高的几根小柱子
class _WavePainter extends CustomPainter {
  final Color color;
  final double level;
  final int seed;
  const _WavePainter(this.color, this.level, this.seed);

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..color = color
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    const shape = [0.45, 0.8, 1.0, 0.7, 0.5];
    final gap = s.width / shape.length;
    for (final (i, k) in shape.indexed) {
      final h = math.max(3.0, s.height * k * (0.15 + 0.85 * level));
      final x = gap * (i + 0.5);
      canvas.drawLine(
        Offset(x, (s.height - h) / 2),
        Offset(x, (s.height + h) / 2),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) =>
      o.level != level || o.color != color || o.seed != seed;
}
