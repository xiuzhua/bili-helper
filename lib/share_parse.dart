// 从别的 App 分享过来的文字里找 B站 视频 / UP 主。
// B站 App 分享出来一般是「【标题】 https://b23.tv/xxxx」，网页版是 bilibili.com/video/BV…，也可能直接是 av 号。

enum ShareKind { bv, av, short, space }

class ShareTarget {
  final ShareKind kind;
  final String value; // BV 号 / av 数字 / 短链完整地址 / UP 的 mid
  const ShareTarget(this.kind, this.value);

  @override
  bool operator ==(Object other) =>
      other is ShareTarget && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);

  @override
  String toString() => '${kind.name}:$value';
}

// BV 号：BV1 + 9 位 base58（不含 0 O I l）
final _bv = RegExp(r'BV1[1-9A-HJ-NP-Za-km-z]{9}');
final _av = RegExp(
  r'(?<![A-Za-z0-9])av(\d{1,12})(?![0-9])',
  caseSensitive: false,
);
final _short = RegExp(
  r'(?:https?://)?(?:b23\.tv|bili2233\.cn|bili22\.cn|bili23\.cn|bili33\.cn)/[A-Za-z0-9]+',
  caseSensitive: false,
);
final _space = RegExp(
  r'(?:space\.bilibili\.com/|m\.bilibili\.com/space/)(\d+)',
);

/// 短链的域名
bool isShortHost(String url) {
  final h =
      Uri.tryParse(
        url.startsWith('http') ? url : 'https://$url',
      )?.host.toLowerCase() ??
      '';
  return const {
    'b23.tv',
    'bili2233.cn',
    'bili22.cn',
    'bili23.cn',
    'bili33.cn',
  }.contains(h);
}

/// 按出现顺序列出文字里的所有目标（去重）
List<ShareTarget> parseShare(String text) {
  final hits = <(int, ShareTarget)>[];
  for (final m in _short.allMatches(text)) {
    final url = m[0]!;
    // b23.tv/BV1xxx 这种短链本身就带 BV 号，下面的 BV 规则会认出来，不用再跳转
    if (_bv.hasMatch(url)) continue;
    hits.add((
      m.start,
      ShareTarget(
        ShareKind.short,
        url.startsWith('http') ? url : 'https://$url',
      ),
    ));
  }
  for (final m in _bv.allMatches(text)) {
    hits.add((m.start, ShareTarget(ShareKind.bv, m[0]!)));
  }
  for (final m in _av.allMatches(text)) {
    final n = int.tryParse(m[1]!) ?? 0;
    if (n > 0) hits.add((m.start, ShareTarget(ShareKind.av, '$n')));
  }
  for (final m in _space.allMatches(text)) {
    hits.add((m.start, ShareTarget(ShareKind.space, m[1]!)));
  }
  hits.sort((a, b) => a.$1.compareTo(b.$1));
  final seen = <ShareTarget>{};
  return [
    for (final h in hits)
      if (seen.add(h.$2)) h.$2,
  ];
}

/// 剪贴板识别用：把文字里认出来的链接变成一个短 key（同样的链接只问一次）；认不出返回空
String clipKey(String text) {
  final t = text.trim();
  if (t.isEmpty || t.length > 5000) return '';
  final hits = parseShare(t);
  if (hits.isEmpty) return '';
  return hits.take(5).map((h) => h.toString()).join('|');
}

/// 给弹窗看的预览：一行，太长截断
String clipPreview(String text, {int max = 60}) {
  final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  return t.length > max ? '${t.substring(0, max)}…' : t;
}
