import 'package:flutter/material.dart';

import 'tex.dart';
import 'tex_view.dart';
import 'ui.dart';

/// 小号 Markdown：标题、列表、**粗体**、`代码`、LaTeX 公式（v1.7.3）。v1.4-C2：[mm:ss] 时间点可以点（给了 [onTime] 时）
class MdView extends StatelessWidget {
  final String text;
  final void Function(int sec)? onTime;

  /// v1.4-C3：笔记本里的「[V2 03:21]」出处，v 从 1 开始
  final void Function(int v, int sec)? onCite;
  final double fontSize;
  const MdView(
    this.text, {
    super.key,
    this.onTime,
    this.onCite,
    this.fontSize = 15,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final base = TextStyle(
      fontSize: fontSize,
      height: 1.6,
      color: cs.onSurface,
    );
    final out = <Widget>[];
    for (final raw in joinTexBlocks(text).split('\n')) {
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        out.add(const SizedBox(height: 6));
        continue;
      }
      final block = texBlockOf(line);
      if (block != null) {
        out.add(TexBlock(block, base));
        continue;
      }
      final h = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(line);
      if (h != null) {
        out.add(
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 2),
            child: Text.rich(
              _inline(h.group(2)!, base),
              style: serifStyle(
                h.group(1)!.length <= 2 ? 20 : 17,
                color: cs.onSurface,
              ),
            ),
          ),
        );
        continue;
      }
      final li = RegExp(r'^(\s*)([-*•]|\d+[.、)])\s+(.*)$').firstMatch(line);
      if (li != null) {
        final bullet = RegExp(r'\d').hasMatch(li.group(2)!)
            ? li.group(2)!
            : '•';
        out.add(
          Padding(
            padding: EdgeInsets.only(
              left: 4.0 + li.group(1)!.length * 6,
              top: 1,
              bottom: 1,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 22, child: Text(bullet, style: base)),
                Expanded(child: Text.rich(_inline(li.group(3)!, base))),
              ],
            ),
          ),
        );
        continue;
      }
      out.add(Text.rich(_inline(line, base)));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: out,
    );
  }

  TextSpan _inline(String s, TextStyle base) {
    final spans = <InlineSpan>[];
    // 公式那段没有捕获组，后面的组号不变
    final re = RegExp(
      '$texPattern|'
      r'\*\*(.+?)\*\*|`([^`]+)`|\[(\d{1,2}:\d{2}(?::\d{2})?)\]|\[V(\d{1,2})\s+(\d{1,2}:\d{2}(?::\d{2})?)\]',
    );
    var last = 0;
    for (final m in re.allMatches(s)) {
      if (m.start > last) spans.add(TextSpan(text: s.substring(last, m.start)));
      if (m.group(4) != null) {
        final v = int.parse(m.group(4)!);
        final sec = _sec(m.group(5)!);
        spans.add(
          onCite == null || sec == null
              ? TextSpan(text: '[V$v ${m.group(5)}]')
              : WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: _TimeChip('V$v ${m.group(5)}', () => onCite!(v, sec)),
                ),
        );
        last = m.end;
        continue;
      }
      if (m.group(3) != null) {
        final sec = _sec(m.group(3)!);
        spans.add(
          onTime == null || sec == null
              ? TextSpan(text: '[${m.group(3)}]')
              : WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: _TimeChip(m.group(3)!, () => onTime!(sec)),
                ),
        );
        last = m.end;
        continue;
      }
      if (m.group(1) == null && m.group(2) == null) {
        spans.add(texSpan(m[0]!, base));
        last = m.end;
        continue;
      }
      const bold = TextStyle(fontWeight: FontWeight.w700);
      spans.add(
        m.group(1) != null
            ? TextSpan(
                style: bold,
                children: texSpans(m.group(1)!, base.merge(bold)),
              )
            : TextSpan(
                text: m.group(2),
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13.5,
                  color: base.color,
                ),
              ),
      );
      last = m.end;
    }
    if (last < s.length) spans.add(TextSpan(text: s.substring(last)));
    return TextSpan(style: base, children: spans);
  }
}

int? _sec(String s) {
  final p = s.split(':').map(int.tryParse).toList();
  if (p.any((x) => x == null)) return null;
  return p.length == 2 ? p[0]! * 60 + p[1]! : p[0]! * 3600 + p[1]! * 60 + p[2]!;
}

class _TimeChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _TimeChip(this.label, this.onTap);
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          '▶ $label',
          style: TextStyle(fontSize: 12.5, color: cs.onPrimaryContainer),
        ),
      ),
    );
  }
}
