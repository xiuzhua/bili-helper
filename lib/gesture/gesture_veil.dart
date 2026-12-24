// 摄像头开着的时候，屏幕右边露一个小标签：一眼就知道摄像头在用。
// 看到手势时伸出来，圈转满就去做；做完说一声做了什么。点它进试手势的页面，能关
import 'package:flutter/material.dart';

import '../kit.dart';
import '../ui.dart';
import 'gesture_ctl.dart';
import 'gesture_judge.dart';
import 'hand_glyph.dart';
import 'hand_net.dart' show Sign;

class GestureVeil extends StatelessWidget {
  final Widget child;
  final GestureCtl? ctl;
  final VoidCallback? onTap;
  const GestureVeil({super.key, required this.child, this.ctl, this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = ctl ?? GestureCtl.I;
    return Stack(
      children: [
        Positioned.fill(child: child),
        ListenableBuilder(
          listenable: Listenable.merge([c, c.said]),
          builder: (context, _) {
            // 试手势那页自己就看得到画面，不用再挂一个
            if (c.testing || c.state != CamState.on) {
              return const SizedBox.shrink();
            }
            return Positioned(
              right: 0,
              top: MediaQuery.sizeOf(context).height * .2,
              child: _Tab(
                sign: c.judge.sign,
                progress: c.judge.progress,
                said: c.said.value,
                onTap: onTap,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _Tab extends StatelessWidget {
  final Sign sign;
  final double progress;
  final String said;
  final VoidCallback? onTap;
  const _Tab({
    required this.sign,
    required this.progress,
    required this.said,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    final act = GestureAct.of(sign);
    final text = said.isNotEmpty ? said : act?.label ?? '';
    return Semantics(
      container: true,
      button: true,
      onTap: onTap,
      label: '摄像头开着，在认手势${text.isEmpty ? '' : '，$text'}',
      excludeSemantics: true,
      child: Material(
        color: z.card,
        elevation: 3,
        shadowColor: Colors.black38,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: z.edge),
          borderRadius: const BorderRadius.horizontal(
            left: Radius.circular(20),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: AnimatedSize(
            duration: calm(context) ? Duration.zero : Mo.fast,
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (act == null)
                    // 没在比手势：小小一颗，绿点表示摄像头开着
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: Stack(
                        children: [
                          Center(
                            child: Icon(
                              Icons.videocam_rounded,
                              size: 18,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          Align(
                            alignment: Alignment.topRight,
                            child: Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: const Color(0xFF2FB457),
                                shape: BoxShape.circle,
                                border: Border.all(color: z.card),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    SizedBox(
                      width: 34,
                      height: 34,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox.expand(
                            child: CircularProgressIndicator(
                              value: progress,
                              strokeWidth: 3,
                              color: z.find.base,
                              backgroundColor: cs.onSurface.withValues(
                                alpha: .1,
                              ),
                            ),
                          ),
                          HandGlyph(sign, color: cs.onSurface, size: 20),
                        ],
                      ),
                    ),
                  if (text.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(
                      text,
                      style: Theme.of(
                        context,
                      ).textTheme.labelLarge?.copyWith(color: cs.onSurface),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
