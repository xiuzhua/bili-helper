// AI 对话页的零件：把思考和工具调用连成一串步骤、等待时的小点、消息下面的复制按钮。
// 做法参考 Kelivo（github.com/Chevey339/kelivo）把思考和工具合成一张步骤卡的思路，代码是自己写的。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ai.dart';
import '../ui.dart';
import 'study_kit.dart';

/// 一步：想了什么，或者用了哪个工具
class ChatStep {
  final String id;

  /// 思考的文字；工具调用时为空
  final String think;
  final AiCall? call;
  final String result;
  final bool live;
  const ChatStep.think(this.id, this.think, {this.live = false})
    : call = null,
      result = '';
  ChatStep.call(AiCall c, this.result)
    : id = c.id,
      think = '',
      call = c,
      live = false;

  bool get pending => call != null && result.isEmpty;
  bool get bad =>
      result.startsWith('出错') ||
      result.startsWith('被 B站') ||
      result == '用户取消了' ||
      result == '用户中止了';
}

/// 连在一起的几步。步数多、都做完了就先收成一行，点开再看
class ChatSteps extends StatefulWidget {
  final List<ChatStep> steps;
  const ChatSteps(this.steps, {super.key});
  @override
  State<ChatSteps> createState() => _ChatStepsState();
}

class _ChatStepsState extends State<ChatSteps> {
  bool _all = false;
  final _open = <String>{};

  static const _fold = 4;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = widget.steps;
    final onlyThink = l.every((s) => s.call == null);
    final calls = l.where((s) => s.call != null).length;
    final busy = l.any((s) => s.pending || s.live);
    final bad = l.where((s) => s.bad).length;
    final fold = calls > _fold && !busy;
    final show = !fold || _all;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (fold)
          _head(
            context,
            icon: bad > 0
                ? Icons.do_not_disturb_on_outlined
                : Icons.done_all_rounded,
            color: bad > 0 ? badColor(context) : goodColor(context),
            text: '做了 $calls 步${bad > 0 ? '，$bad 步没成' : ''}',
            open: _all,
            onTap: () => setState(() => _all = !_all),
          ),
        if (show)
          for (final (i, s) in l.indexed)
            _step(context, s, first: i == 0 && !fold, last: i == l.length - 1),
      ],
    );
    if (onlyThink) return body;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Material(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: body,
        ),
      ),
    );
  }

  Widget _head(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String text,
    required bool open,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 9, 10, 9),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                text,
                style: TextStyle(fontSize: 13.5, color: cs.onSurface),
              ),
            ),
            _Caret(open),
          ],
        ),
      ),
    );
  }

  Widget _step(
    BuildContext context,
    ChatStep s, {
    required bool first,
    required bool last,
  }) {
    final cs = Theme.of(context).colorScheme;
    final think = s.call == null;
    final open = s.live || _open.contains(s.id);
    final can = !s.pending && !s.live;
    final color = s.bad
        ? badColor(context)
        : think || s.pending
        ? cs.onSurfaceVariant
        : goodColor(context);
    final detail = think ? s.think : s.result;
    final alone = first && last && think;
    return Stack(
      children: [
        // 把几步串起来的细线
        if (!alone)
          Positioned(
            left: 22.5,
            top: first ? 28 : 0,
            bottom: last && !open ? null : 0,
            height: last && !open ? 10 : null,
            child: Container(width: 1, color: cs.outlineVariant),
          ),
        InkWell(
          onTap: can
              ? () => setState(
                  () => _open.contains(s.id)
                      ? _open.remove(s.id)
                      : _open.add(s.id),
                )
              : null,
          child: Padding(
            padding: EdgeInsets.fromLTRB(alone ? 0 : 14, 8, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ColoredBox(
                      color: alone ? Colors.transparent : cs.surfaceContainer,
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: s.pending
                            ? Padding(
                                padding: const EdgeInsets.all(2),
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                  color: cs.primary,
                                ),
                              )
                            : Icon(
                                think
                                    ? Icons.psychology_outlined
                                    : s.bad
                                    ? Icons.do_not_disturb_on_outlined
                                    : Icons.check_circle_outline_rounded,
                                size: 18,
                                color: color,
                              ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        think
                            ? (s.live ? '正在思考…' : '思考过程')
                            : toolLabel(s.call!),
                        maxLines: open ? 3 : 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.35,
                          color: think ? cs.onSurfaceVariant : cs.onSurface,
                        ),
                      ),
                    ),
                    if (can) _Caret(open),
                  ],
                ),
                if (open && detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 6, 4, 2),
                    child: SelectableText(
                      detail.length > 3000
                          ? '${detail.substring(0, 3000)}…'
                          : detail,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.6,
                        color: cs.onSurfaceVariant,
                      ),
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

class _Caret extends StatelessWidget {
  final bool open;
  const _Caret(this.open);
  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: open ? 0.5 : 0,
    duration: calm(context, 160),
    child: Icon(
      Icons.expand_more_rounded,
      size: 18,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

/// 等回复：三个小点慢慢亮起来。只在忙的时候才在屏幕上，减弱动态效果时不动
class BreathDots extends StatefulWidget {
  const BreathDots({super.key});
  @override
  State<BreathDots> createState() => _BreathDotsState();
}

class _BreathDotsState extends State<BreathDots>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _c
        ..stop()
        ..value = 0.5;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      size: const Size(30, 10),
      painter: _DotsPainter(_c, Theme.of(context).colorScheme.primary),
    ),
  );
}

class _DotsPainter extends CustomPainter {
  final Animation<double> a;
  final Color c;
  _DotsPainter(this.a, this.c) : super(repaint: a);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint();
    for (var i = 0; i < 3; i++) {
      final x = (a.value - i * 0.16) % 1.0;
      final v = x < 0.5 ? x * 2 : 2 - x * 2; // 0 → 1 → 0
      final e = Curves.easeInOut.transform(v);
      canvas.drawCircle(
        Offset(4 + i * 11.0, size.height / 2),
        2.8 + 0.7 * e,
        p..color = c.withValues(alpha: 0.28 + 0.62 * e),
      );
    }
  }

  @override
  bool shouldRepaint(_DotsPainter o) => o.c != c;
}

/// 一段回答写完后，下面的小按钮：复制全文、选一部分
class AnswerActions extends StatelessWidget {
  final String text;
  final VoidCallback onMore;
  const AnswerActions({super.key, required this.text, required this.onMore});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.onSurfaceVariant;
    Widget b(IconData i, String tip, VoidCallback f) => IconButton(
      tooltip: tip,
      visualDensity: VisualDensity.compact,
      icon: Icon(i, size: 17, color: c),
      onPressed: f,
    );
    return Transform.translate(
      offset: const Offset(-8, 0),
      child: Row(
        children: [
          b(Icons.copy_rounded, '复制全文', () {
            Clipboard.setData(ClipboardData(text: text));
            ScaffoldMessenger.maybeOf(
              context,
            )?.showSnackBar(const SnackBar(content: Text('复制好了')));
          }),
          b(Icons.text_fields_rounded, '选一部分', onMore),
        ],
      ),
    );
  }
}

/// 卡片底色，给确认卡用（ListTile 要有 Material 才有水波纹）
Widget chatSheet(BuildContext context, {required Widget child, Color? line}) =>
    Material(
      color: ticketFill(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: line ?? glassEdge(context)),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
