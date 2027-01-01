// v1.4.0：下载相关的小规则，全是纯函数（有离线测试）。
// - 封面按文件头判断格式（不信网址后缀）
// - 画质被降时说清楚为什么（登录过期 / 要大会员 / B站 没给）
// - 登录快过期的提醒文字
// - 按收藏夹 / 合集分文件夹、合集按顺序编号

import 'dart:convert';

import 'api.dart';

/// 看文件开头几个字节认图片格式：jpg / png / webp / gif；认不出返回 null
String? imageKind(List<int> h) {
  bool at(int i, List<int> sig) {
    if (h.length < i + sig.length) return false;
    for (var k = 0; k < sig.length; k++) {
      if (h[i + k] != sig[k]) return false;
    }
    return true;
  }

  if (at(0, const [0xFF, 0xD8, 0xFF])) return 'jpg';
  if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
    return 'png';
  if (at(0, const [0x52, 0x49, 0x46, 0x46]) &&
      at(8, const [0x57, 0x45, 0x42, 0x50])) {
    return 'webp';
  }
  if (at(0, const [0x47, 0x49, 0x46, 0x38])) return 'gif';
  return null;
}

/// 这个视频在不超过 [want] 的前提下最高有哪档（[accept] 为空 = 不知道，按 want 算）
int bestUnder(int want, List<int> accept) {
  final under = accept.where((x) => x <= want).toList()..sort();
  return under.isEmpty ? want : under.last;
}

/// 「只拿到低画质、而且多半是登录掉了」：视频有 720P 以上，B站 却只给了 480P 及以下
bool looksLoggedOut({
  required int want,
  required int got,
  required List<int> accept,
}) {
  if (accept.isEmpty || got >= want) return false;
  return got <= 32 && bestUnder(want, accept) >= 64;
}

/// 画质比想要的低时，给任务卡片上的一句说明；没被降返回 null。
/// [loggedIn]：false 确认没登录，true 刚问过 B站 说登着，null 不知道
String? qualityNote({
  required int want,
  required int got,
  required List<int> accept,
  bool? loggedIn,
  bool vip = false,
}) {
  if (got <= 0 || got >= want || accept.isEmpty) return null;
  final best = bestUnder(want, accept);
  if (got >= best) return null; // 视频本身就没有更高的档
  if (looksLoggedOut(want: want, got: got, accept: accept)) {
    return switch (loggedIn) {
      false =>
        '⚠ 只拿到 ${qnLabel(got)}：没登录，登录后点「重试」能下 ${qnLabel(best > 80 ? 80 : best)}',
      true => '⚠ 只拿到 ${qnLabel(got)}：登录还在，是 B站 这次没给更高的，过会儿点「重试」',
      null => '⚠ 只拿到 ${qnLabel(got)}：登录可能过期了，重新登录后点「重试」',
    };
  }
  if (best > 80 && got >= 64 && !vip)
    return '只拿到 ${qnLabel(got)}（${qnLabel(best)} 要大会员）';
  return '只拿到 ${qnLabel(got)}（B站 没给更高的）';
}

/// 登录体检结果 → 提醒文字；没事返回 null。
/// 只看两件事：B站 还认不认、真正的到期日还有几天。[LoginHealth.needRefresh] 不算，
/// 那是「该换新的了」，登一个月就会来，旧的还能用好几个月
String? loginWarning(LoginHealth h, DateTime now) {
  if (!h.loggedIn) return '登录已失效：下载会掉到 480P，点「重新登录」再登一次';
  final e = h.expires;
  if (e != null) {
    final left = e.difference(now);
    if (left.isNegative) return '登录已过期：点「重新登录」再登一次';
    if (left.inDays < 7) {
      final d = left.inDays;
      return '登录${d <= 0 ? '今天' : '还有 $d 天'}过期：提前重新登录一次，免得下载掉到 480P';
    }
  }
  return null;
}

/// 文件 / 文件夹名里不能有的字符换成下划线，太长截断
String cleanName(String s, {int maxLen = 80}) {
  final t = s
      .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]'), '_')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  var out = t.length > maxLen ? t.substring(0, maxLen).trim() : t;
  // 文件夹名不能以点结尾 / 只有点
  out = out.replaceAll(RegExp(r'\.+$'), '');
  return out.isEmpty ? 'untitled' : out;
}

/// 标题 + 尾巴（清晰度、第几 P）拼成文件名，一共不超过 [maxBytes] 个字节。
/// 太长先截标题，尾巴留着，不然几个分 P 会变成同一个名字
String fitStem(String base, String suffix, {int maxBytes = 220}) {
  final tail = cutBytes(suffix, maxBytes ~/ 2);
  final room = maxBytes - utf8.encode(tail).length;
  final head = cutBytes(base, room).trimRight();
  return '$head$tail';
}

/// 截到 [max] 个字节以内，不会把一个字截成半个
String cutBytes(String s, int max) {
  final b = StringBuffer();
  var n = 0;
  for (final r in s.runes) {
    if (r >= 0xD800 && r <= 0xDFFF) continue; // 之前截剩的半个表情
    final c = String.fromCharCode(r);
    n += utf8.encode(c).length;
    if (n > max) break;
    b.write(c);
  }
  return '$b';
}

/// 合集编号：99 个以内补成两位（01），100 个起补成三位（001），文件管理器里按名字排就是合集顺序
String numberPrefix(int no, int of) {
  if (no <= 0) return '';
  final w = of >= 1000 ? 4 : (of >= 100 || no >= 100 ? 3 : 2);
  return '${'$no'.padLeft(w, '0')} - ';
}

/// 成品放在下载目录下的哪个子文件夹（相对路径，'' = 直接放下载目录）。
/// [group]：收藏夹 / 合集 / 订阅 UP 名；[multiPartTitle]：多 P 视频一起下时，用视频标题再分一层
/// [byUp]（v1.3）：再按 UP 主分一层
String groupSubdir({
  required String group,
  String multiPartTitle = '',
  bool on = true,
  String byUp = '',
}) {
  final parts = <String>[
    if (on && group.trim().isNotEmpty) cleanName(group, maxLen: 60),
    if (byUp.trim().isNotEmpty && byUp.trim() != group.trim())
      cleanName(byUp, maxLen: 60),
    if (on && multiPartTitle.trim().isNotEmpty)
      cleanName(multiPartTitle, maxLen: 60),
  ];
  return parts.join('/');
}

/// 给挑中的视频记上来源和编号。[order]：整个合集按顺序的列表（给了才编号）
List<VideoItem> tagGroup(
  List<VideoItem> picked,
  String group, {
  List<VideoItem>? order,
}) {
  if (group.trim().isEmpty) return picked;
  final idx = <int, int>{};
  if (order != null) {
    for (var i = 0; i < order.length; i++) {
      idx.putIfAbsent(order[i].aid, () => i + 1);
    }
  }
  final of = order?.length ?? 0;
  return [
    for (final v in picked) v.withGroup(group, no: idx[v.aid] ?? 0, of: of),
  ];
}
