import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tex.dart';
import 'tex_view.dart';
import 'ui.dart';
import 'desk_keys.dart';

/// 小号 Markdown：标题、列表、**粗体**、`代码`、LaTeX 公式（v1.7.3）、代码块、表格、引用。
/// v1.4-C2：[mm:ss] 时间点可以点（给了 [onTime] 时）。
/// 排好的结果会留着，文字没变就不重新排：AI 一边写一边刷新时，上面的老消息不跟着重算
class MdView extends StatefulWidget {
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
    this.fontSize = 15.5,
  });

  @override
  State<MdView> createState() => _MdViewState();
}

class _MdViewState extends State<MdView> {
  Widget? _built;
  (String, double, bool, bool)? _was;
  ColorScheme? _cs;
  String? _font;

  static final _h = RegExp(r'^\s{0,3}(#{1,6})\s+(.*)$');
  static final _li = RegExp(r'^(\s*)([-*•+]|\d+[.、)])\s+(.*)$');
  static final _hr = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');
  static final _row = RegExp(r'^\s*\|.*\|\s*$');
  static final _sep = RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');
  static final _quote = RegExp(r'^\s*>\s?(.*)$');
  // 公式那段没有捕获组，后面的组号不变
  static final _inlineRe = RegExp(
    '$texPattern|'
    r'\*\*(.+?)\*\*|`([^`]+)`|\[(\d{1,2}:\d{2}(?::\d{2})?)\]|\[V(\d{1,2})\s+(\d{1,2}:\d{2}(?::\d{2})?)\]',
  );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final now = (
      widget.text,
      widget.fontSize,
      widget.onTime == null,
      widget.onCite == null,
    );
    if (_built == null || _was != now || _cs != cs || _font != titleFont) {
      _was = now;
      _cs = cs;
      _font = titleFont;
      _built = _render(context, cs);
    }
    return _built!;
  }

  Widget _render(BuildContext context, ColorScheme cs) {
    final base = TextStyle(
      fontSize: widget.fontSize,
      height: 1.7,
      color: cs.onSurface,
    );
    final out = <Widget>[];
    // 先把 ``` 代码块切出来，里面的 $ 和 # 都原样留着
    final text = <String>[];
    void flush() {
      if (text.isEmpty) return;
      _blocks(joinTexBlocks(text.join('\n')).split('\n'), base, cs, out);
      text.clear();
    }

    List<String>? code;
    var lang = '';
    for (final l in widget.text.split('\n')) {
      final t = l.trimLeft();
      if (t.startsWith('```')) {
        if (code == null) {
          flush();
          code = [];
          lang = t.substring(3).trim();
        } else {
          out.add(CodeBlock(code.join('\n'), lang));
          code = null;
        }
        continue;
      }
      code == null ? text.add(l) : code.add(l);
    }
    // 还没写完的代码块（AI 正在写）也先按代码显示
    if (code != null) out.add(CodeBlock(code.join('\n'), lang));
    flush();
    while (out.isNotEmpty && out.last is SizedBox) {
      out.removeLast();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: out,
    );
  }

  void _blocks(
    List<String> lines,
    TextStyle base,
    ColorScheme cs,
    List<Widget> out,
  ) {
    void gap(double h) {
      if (out.isNotEmpty && out.last is! SizedBox) out.add(SizedBox(height: h));
    }

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trimRight();
      if (line.trim().isEmpty) {
        gap(9);
        continue;
      }
      final block = texBlockOf(line);
      if (block != null) {
        // 单独一行的公式放大一点，手机上看得清上下标
        out.add(
          TexBlock(block, base.copyWith(fontSize: widget.fontSize * 1.15)),
        );
        continue;
      }
      final h = _h.firstMatch(line);
      if (h != null) {
        final n = h.group(1)!.length;
        gap(4);
        out.add(
          Padding(
            padding: EdgeInsets.only(top: n <= 2 ? 10 : 7, bottom: 3),
            child: Text.rich(
              _inline(
                h.group(2)!,
                serifStyle(
                  n <= 2 ? 20 : 17.5,
                  height: 1.4,
                  color: cs.onSurface,
                ),
              ),
            ),
          ),
        );
        continue;
      }
      if (_hr.hasMatch(line)) {
        out.add(Divider(height: 25, color: cs.outlineVariant));
        continue;
      }
      if (_row.hasMatch(line) &&
          i + 1 < lines.length &&
          _sep.hasMatch(lines[i + 1])) {
        final rows = [_cells(line)];
        i += 2;
        while (i < lines.length && _row.hasMatch(lines[i])) {
          rows.add(_cells(lines[i++]));
        }
        i--;
        out.add(_table(rows, base, cs));
        continue;
      }
      if (_quote.hasMatch(line)) {
        final q = <String>[];
        while (i < lines.length && _quote.hasMatch(lines[i])) {
          q.add(_quote.firstMatch(lines[i++])!.group(1)!);
        }
        i--;
        final inner = <Widget>[];
        _blocks(q, base.copyWith(color: cs.onSurfaceVariant), cs, inner);
        out.add(
          Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.fromLTRB(14, 2, 0, 2),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: cs.primary.withValues(alpha: 0.45),
                  width: 3,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: inner,
            ),
          ),
        );
        continue;
      }
      final li = _li.firstMatch(line);
      if (li != null) {
        final num = RegExp(r'\d').hasMatch(li.group(2)!);
        out.add(
          Padding(
            padding: EdgeInsets.only(
              left: 2.0 + math.min(li.group(1)!.length, 8) * 7,
              top: 2,
              bottom: 2,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 22),
                  child: Text(
                    num ? '${li.group(2)!} ' : '•',
                    style: base.copyWith(
                      color: num ? cs.primary : cs.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(child: Text.rich(_inline(li.group(3)!, base))),
              ],
            ),
          ),
        );
        continue;
      }
      out.add(Text.rich(_inline(line, base)));
    }
  }

  static List<String> _cells(String l) {
    var t = l.trim();
    if (t.startsWith('|')) t = t.substring(1);
    if (t.endsWith('|')) t = t.substring(0, t.length - 1);
    return [for (final c in t.split('|')) c.trim()];
  }

  Widget _table(List<List<String>> rows, TextStyle base, ColorScheme cs) {
    final n = rows.fold(0, (a, r) => math.max(a, r.length));
    final st = base.copyWith(fontSize: widget.fontSize - 1.5, height: 1.5);
    // 汉字算一格、字母算半格，估一下每列要多宽
    double em(String s) =>
        s.runes.fold(0.0, (a, c) => a + (c > 0x2E80 ? 1 : 0.58));
    final w = [
      for (var c = 0; c < n; c++)
        rows
            .fold(3.0, (a, r) => c < r.length ? math.max(a, em(r[c])) : a)
            .clamp(3.0, 16.0),
    ];
    final wide = n > 4 || w.fold(0.0, (a, b) => a + b) > 38;
    final t = Table(
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: {
        for (var c = 0; c < n; c++)
          c: wide
              ? FixedColumnWidth(w[c] * st.fontSize! + 26)
              : FlexColumnWidth(w[c] + 2),
      },
      border: TableBorder(
        horizontalInside: BorderSide(color: cs.outlineVariant),
      ),
      children: [
        for (final (i, r) in rows.indexed)
          TableRow(
            decoration: i == 0
                ? BoxDecoration(color: cs.onSurface.withValues(alpha: 0.045))
                : null,
            children: [
              for (var c = 0; c < n; c++)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Text.rich(
                    _inline(
                      c < r.length ? r[c] : '',
                      i == 0 ? st.copyWith(fontWeight: FontWeight.w600) : st,
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: wide
            ? HDrag(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: t,
                ),
              )
            : t,
      ),
    );
  }

  TextSpan _inline(String s, TextStyle base) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _inlineRe.allMatches(s)) {
      if (m.start > last) spans.add(TextSpan(text: s.substring(last, m.start)));
      if (m.group(4) != null) {
        final v = int.parse(m.group(4)!);
        final sec = _sec(m.group(5)!);
        spans.add(
          widget.onCite == null || sec == null
              ? TextSpan(text: '[V$v ${m.group(5)}]')
              : WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: _TimeChip(
                    'V$v ${m.group(5)}',
                    () => widget.onCite?.call(v, sec),
                  ),
                ),
        );
        last = m.end;
        continue;
      }
      if (m.group(3) != null) {
        final sec = _sec(m.group(3)!);
        spans.add(
          widget.onTime == null || sec == null
              ? TextSpan(text: '[${m.group(3)}]')
              : WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: _TimeChip(m.group(3)!, () => widget.onTime?.call(sec)),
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
                  fontSize: (base.fontSize ?? 15) - 1.5,
                  color: base.color,
                  backgroundColor: base.color?.withValues(alpha: 0.07),
                ),
              ),
      );
      last = m.end;
    }
    if (last < s.length) spans.add(TextSpan(text: s.substring(last)));
    return TextSpan(style: base, children: spans);
  }
}

/// 代码块：上面写语言、右边一键复制，长行左右滑
class CodeBlock extends StatelessWidget {
  final String code;
  final String lang;
  const CodeBlock(this.code, this.lang, {super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    lang.isEmpty ? '代码' : lang,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ),
                IconButton(
                  tooltip: '复制代码',
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    ScaffoldMessenger.maybeOf(
                      context,
                    )?.showSnackBar(const SnackBar(content: Text('代码复制好了')));
                  },
                ),
              ],
            ),
          ),
          HDrag(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Text(
                code,
                softWrap: false,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  height: 1.6,
                  color: cs.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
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
      borderRadius: BorderRadius.circular(8),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          '▶ $label',
          style: TextStyle(
            fontSize: 12.5,
            color: cs.onPrimaryContainer,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
