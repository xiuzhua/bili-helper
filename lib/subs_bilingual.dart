// v1.3.0：双语字幕。下载字幕时把两种语言合到一句里（上中下英这样），
// B站 有第二种语言的字幕就直接用；没有又开了「用 AI 翻译」，就让你自己配置的 AI 翻一遍。
// 思路参考 PiliPlus 的双语字幕需求讨论（PiliPlus#2390），代码是自己写的。
import 'api.dart';

/// zh-CN / ai-zh / zh-Hans → zh；en-US / ai-en → en
String langKey(String lan) {
  var l = lan.toLowerCase().replaceFirst('ai-', '');
  final i = l.indexOf(RegExp('[-_]'));
  if (i > 0) l = l.substring(0, i);
  return l;
}

const langNames = {'zh': '中文', 'en': '英文', 'ja': '日文', 'ko': '韩文'};

String langName(String key) => langNames[key] ?? key;

/// 第二种语言：设置里选了就用它；「自动」= 主字幕是中文就配英文，否则配中文
String secondLangFor(String primaryLan, String setting) {
  if (setting != 'auto' && setting.isNotEmpty) return setting;
  return langKey(primaryLan) == 'zh' ? 'en' : 'zh';
}

/// 在已有的字幕轨里找第二种语言（人工的优先），没有返回 null
SubtitleTrack? findSecond(
  List<SubtitleTrack> tracks,
  SubtitleTrack primary,
  String want,
) {
  final c =
      tracks
          .where((t) => t.url != primary.url && langKey(t.lan) == want)
          .toList()
        ..sort((a, b) => (a.ai ? 1 : 0).compareTo(b.ai ? 1 : 0));
  return c.isEmpty ? null : c.first;
}

/// 按时间把第二种语言配到每一句后面（取重叠最多的那句；两句都对不上就只留原文）
List<SubLine> mergeBilingual(List<SubLine> a, List<SubLine> b) {
  var j = 0;
  return [
    for (final l in a)
      () {
        while (j < b.length && b[j].to <= l.from) {
          j++;
        }
        var best = -1;
        var bestOv = 0.0;
        for (var k = j; k < b.length && b[k].from < l.to; k++) {
          final ov =
              (l.to < b[k].to ? l.to : b[k].to) -
              (l.from > b[k].from ? l.from : b[k].from);
          if (ov > bestOv) {
            bestOv = ov;
            best = k;
          }
        }
        final add = best < 0 ? '' : b[best].text.trim();
        return (
          from: l.from,
          to: l.to,
          text: add.isEmpty ? l.text : '${l.text}\n$add',
        );
      }(),
  ];
}

/// 机翻的句子一一对上（空的不加）
List<SubLine> mergeTranslated(List<SubLine> a, List<String> tr) => [
  for (var i = 0; i < a.length; i++)
    (
      from: a[i].from,
      to: a[i].to,
      text: i < tr.length && tr[i].isNotEmpty
          ? '${a[i].text}\n${tr[i]}'
          : a[i].text,
    ),
];
