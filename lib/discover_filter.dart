// v1.2.0：「发现」页筛选。只在手机上过滤已经加载出来的视频，不额外请求 B站。
import 'api.dart';
import 'transcode.dart';

class DiscoverFilter {
  /// 时长档位：0 不限，1 5 分钟内，2 5–20 分钟，3 20–60 分钟，4 1 小时以上
  final int dur;

  /// 播放量至少多少（0 = 不限）
  final int minPlay;

  /// 屏蔽词：标题或 UP 主名字里含有就不显示（空格 / 逗号分开）
  final String block;

  /// 搜索排序：'' 综合，click 最多播放，pubdate 最新发布，dm 最多弹幕，stow 最多收藏
  final String order;

  /// v1.3：发布时间在最近几天内（0 = 不限；不知道发布时间的不筛掉）
  final int days;

  const DiscoverFilter({
    this.dur = 0,
    this.minPlay = 0,
    this.block = '',
    this.order = '',
    this.days = 0,
  });

  static const dayLabels = {
    0: '不限',
    1: '一天内',
    7: '一周内',
    30: '一个月内',
    365: '一年内',
  };

  static const durLabels = ['不限', '5 分钟内', '5–20 分钟', '20–60 分钟', '1 小时以上'];
  static const playLabels = {
    0: '不限',
    10000: '1 万+',
    100000: '10 万+',
    1000000: '100 万+',
  };
  static const orderLabels = {
    '': '综合',
    'click': '最多播放',
    'pubdate': '最新发布',
    'dm': '最多弹幕',
    'stow': '最多收藏',
  };

  bool get isOn => dur != 0 || minPlay != 0 || days != 0 || words.isNotEmpty;

  List<String> get words => block
      .split(RegExp(r'[\s,，、;；]+'))
      .map((w) => w.trim().toLowerCase())
      .where((w) => w.isNotEmpty)
      .toList();

  static bool durOk(int sec, int dur) {
    if (dur == 0) return true;
    if (sec <= 0) return false; // 不知道时长的，开了时长筛选就不显示
    return switch (dur) {
      1 => sec < 300,
      2 => sec >= 300 && sec < 1200,
      3 => sec >= 1200 && sec < 3600,
      _ => sec >= 3600,
    };
  }

  /// "12.3万" → 123000，"1.2亿" → 120000000，"5678" → 5678；看不懂 → -1
  static int parsePlay(String s) {
    final t = s.replaceAll(',', '').trim();
    final m = RegExp(r'^(\d+(?:\.\d+)?)\s*(万|亿)?').firstMatch(t);
    if (m == null) return -1;
    final n = double.parse(m.group(1)!);
    final k = switch (m.group(2)) {
      '万' => 1e4,
      '亿' => 1e8,
      _ => 1.0,
    };
    return (n * k).round();
  }

  bool keep(VideoItem v, [DateTime? now]) {
    if (!durOk(durSec(v.duration), dur)) return false;
    if (days > 0 && v.pubTs > 0) {
      final age =
          (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000 - v.pubTs;
      if (age > days * 86400) return false;
    }
    if (minPlay > 0) {
      final p = parsePlay(v.play);
      if (p >= 0 && p < minPlay) return false;
    }
    final ws = words;
    if (ws.isNotEmpty) {
      final hay = '${v.title} ${v.upName}'.toLowerCase();
      if (ws.any(hay.contains)) return false;
    }
    return true;
  }

  List<VideoItem> apply(List<VideoItem> list) =>
      isOn ? list.where(keep).toList() : list;
}
