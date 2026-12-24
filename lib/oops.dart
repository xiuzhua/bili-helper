// v1.8：要紧的地方出错时留一行日志，别再悄悄吞掉。
// 只用在「用户会丢东西」或者「会让人误会」的地方；删临时文件失败这类不影响人的不用记。
// 日志只在本机，写进去之前 Store.addLog 会打码；这里再保证两件事：
//  - 解析失败的报错（FormatException）会把原文带出来，原文可能是聊天记录、登录信息，一律去掉
//  - 同一句话十分钟内只记一次，免得把 300 行日志冲掉
class Oops {
  Oops._();

  /// Store.init 里接到 Store.addLog；测试里可以换成收集器
  static void Function(String line)? sink;

  static final Map<String, DateTime> _last = {};
  static DateTime Function() clock = DateTime.now;

  /// [tag] 哪一块（存档、登录、AI…），[where] 出了什么事
  static void note(String tag, String where, [Object? e]) {
    final line = e == null ? '[$tag] $where' : '[$tag] $where：${text(e)}';
    final now = clock();
    final t = _last[line];
    if (t != null && now.difference(t).inMinutes.abs() < 10) return;
    if (_last.length > 200) _last.clear();
    _last[line] = now;
    try {
      sink?.call(line);
    } catch (_) {
      // 连日志都写不进去就没办法了
    }
  }

  /// 换了一份存储（清空数据、测试）时从头算
  static void reset() => _last.clear();

  /// 错误说明，最多 200 字、不带原文
  static String text(Object e) {
    final String s;
    if (e is FormatException) {
      final at = e.offset;
      s = '格式不对，${e.message}${at == null ? '' : '（第 $at 个字符）'}';
    } else {
      s = '$e'.replaceAll(RegExp(r'\s*\n\s*'), ' ');
    }
    return s.length > 200 ? '${s.substring(0, 200)}…' : s;
  }
}
