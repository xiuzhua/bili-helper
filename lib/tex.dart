// v1.7.3：认出文字里的 LaTeX 公式（$...$、$$...$$、\(...\)、\[...\]），显示在 tex_view.dart。
// 这里只处理文字，不依赖界面，方便测试。

/// 写进提示词：让 AI 怎么写公式
const texRule =
    r'公式用 LaTeX 写，行内的用 $...$ 包起来，单独一行的用 $$...$$，中文不要写进公式里';

/// 要 AI 回 JSON 时用这条
const texRuleJson = '$texRule；JSON 里的反斜杠要写两个（如 \\\\frac）';

/// 一段公式（没有捕获组，能拼进别的正则）。
/// 单个 $ 容易和价钱混：里面不能有中文（\text{} 里的除外）、两头不能是空格、后面不能紧跟字母数字
const texPattern =
    r'(?<!\\)\$\$[^$`]+?\$\$'
    r'|\\\[(?!\d{1,2}:\d{2})[^`\n]+?\\\]'
    r'|\\\([^`\n]+?\\\)'
    r'|(?<!\\)\$(?=\S)(?:\\(?:text|mathrm|mbox)\{[^{}$\n]*\}|[^$\n`\u3000-\u303f\u4e00-\u9fff\uff00-\uffef])+?(?<=\S)\$(?![A-Za-z0-9])';

final texRe = RegExp(texPattern);

bool hasTex(String s) => texRe.hasMatch(s);

/// 去掉两头的 $ 或 \( \)
String texBody(String raw) {
  final n = raw.startsWith(r'$') && !raw.startsWith(r'$$') ? 1 : 2;
  return raw.length < n * 2 ? raw : raw.substring(n, raw.length - n).trim();
}

final _blockRe = RegExp(
  r'\s*(?:\$\$([^$`]+?)\$\$|\\\[(?!\d{1,2}:\d{2})([^`]+?)\\\])[ \t]*\n?',
);

/// 单独成行的公式常常写成好几行：并成一行，前后断开
String joinTexBlocks(String s) {
  if (!s.contains(r'$$') && !s.contains(r'\[')) return s;
  return s.replaceAllMapped(_blockRe, (m) {
    final body = (m[1] ?? m[2])!.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();
    return body.isEmpty ? m[0]! : '\n\$\$$body\$\$\n';
  });
}

/// 整行就是一个 $$公式$$ 时返回里面的内容
String? texBlockOf(String line) =>
    RegExp(r'^\$\$([^$]+)\$\$$').firstMatch(line.trim())?.group(1)?.trim();

/// 和 JSON 转义撞上的 LaTeX 命令（\frac 的 \f、\times 的 \t……）
final _clash = RegExp(
  r'^(?:frac|forall|flat|beta|bar|begin|bigcap|bigcup|big|bot|boldsymbol|binom|because|'
  r'theta|times|tan|text|textbf|tfrac|tau|to|top|triangle|tilde|therefore|'
  r'rho|right|rightarrow|rangle|rm|nu|neq|ne|neg|nabla|notin|not|'
  r'underline|underbrace|uparrow|upsilon|cup)(?![A-Za-z])',
);

/// AI 在 JSON 里写公式时常忘了把反斜杠写两个，补上，不然整段读不出来或者变成乱码
String fixTexJson(String s) {
  if (!s.contains(r'\')) return s;
  final b = StringBuffer();
  // 在不在公式里：外面的 \n \t 是真的换行，不能动
  var math = false;
  for (var i = 0; i < s.length; i++) {
    if (s[i] != r'\' || i + 1 >= s.length) {
      if (s[i] == '"') math = false;
      if (s[i] == r'$' && !(i > 0 && s[i - 1] == r'$')) math = !math;
      b.write(s[i]);
      continue;
    }
    final c = s[i + 1];
    final rest = s.substring(i + 1, (i + 20).clamp(0, s.length));
    final keep = switch (c) {
      '"' || r'\' || '/' => true,
      'u' => RegExp(r'^u[0-9a-fA-F]{4}').hasMatch(rest),
      'b' || 'f' => !_clash.hasMatch(rest),
      'n' || 'r' || 't' => !(math && _clash.hasMatch(rest)),
      _ => false,
    };
    if (c == '(' || c == '[') math = true;
    if (c == ')' || c == ']') math = false;
    if (keep) {
      b.write(s[i]);
      b.write(c);
      i++;
    } else {
      b.write(r'\\');
    }
  }
  return b.toString();
}
