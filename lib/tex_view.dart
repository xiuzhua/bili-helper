// v1.7.3：把文字里的公式排出来（flutter_math_fork，Apache 2.0）。读不懂的公式原样显示文字。
import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import 'tex.dart';
import 'desk_keys.dart';

/// 排不出来返回 null。行内的字号倍数传 1：混在文字里的组件，外面会按系统字号一起放大
Widget? _math(String tex, TextStyle style, {bool block = false}) {
  final m = Math.tex(
    tex,
    mathStyle: block ? MathStyle.display : MathStyle.text,
    textStyle: style,
    textScaleFactor: block ? null : 1,
    settings: const TexParserSettings(strict: Strict.ignore),
    onErrorFallback: (_) => Text(tex, style: style),
  );
  return m.parseError == null ? m : null;
}

/// 一段带 $ 的公式 → 能放进一行字里的东西。[style] 要有字号和颜色
InlineSpan texSpan(String raw, TextStyle style) {
  final w = _math(texBody(raw), style);
  if (w == null) return TextSpan(text: raw);
  return WidgetSpan(
    // 和旁边的字站在同一条底线上，单个字母才不会飘起来
    alignment: PlaceholderAlignment.baseline,
    baseline: TextBaseline.alphabetic,
    // 比一行还宽就缩小，不超出屏幕
    child: FittedBox(fit: BoxFit.scaleDown, child: w),
  );
}

/// 普通文字和公式混排
List<InlineSpan> texSpans(String s, TextStyle style) {
  final out = <InlineSpan>[];
  var last = 0;
  for (final m in texRe.allMatches(s)) {
    if (m.start > last) out.add(TextSpan(text: s.substring(last, m.start)));
    out.add(texSpan(m[0]!, style));
    last = m.end;
  }
  if (last < s.length) out.add(TextSpan(text: s.substring(last)));
  return out;
}

/// 单独一行的公式，太长可以左右滑
class TexBlock extends StatelessWidget {
  final String tex;
  final TextStyle style;
  const TexBlock(this.tex, this.style, {super.key});

  @override
  Widget build(BuildContext context) {
    final w = _math(tex, style, block: true);
    if (w == null) return Text(tex, style: style);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: HDrag(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: w,
          ),
        ),
      ),
    );
  }
}

/// 可能带公式的一段文字（题目、选项、解析）；没有公式就是普通 Text
class TexText extends StatelessWidget {
  final String text;
  final TextStyle? style;
  const TexText(this.text, {super.key, this.style});

  @override
  Widget build(BuildContext context) {
    if (!hasTex(text)) return Text(text, style: style);
    final base = DefaultTextStyle.of(context).style.merge(style);
    final st = base.copyWith(
      fontSize: base.fontSize ?? 14,
      color: base.color ?? Theme.of(context).colorScheme.onSurface,
    );
    return Text.rich(TextSpan(style: st, children: texSpans(text, st)));
  }
}
