// v1.3.0：用你自己配置的 AI 做两件小事：
//  - 视频没有 B站 官方总结时，读字幕写总结
//  - 下载字幕时翻译成另一种语言，做双语字幕
import 'ai.dart';
import 'api.dart';

String _mmss(double s) {
  final t = s.round();
  return '${(t ~/ 60).toString().padLeft(2, '0')}:${(t % 60).toString().padLeft(2, '0')}';
}

/// 「[03:21] 讲了什么」→ 秒数
int? _secOf(String mmss) {
  final p = mmss.split(':').map(int.tryParse).toList();
  if (p.any((x) => x == null)) return null;
  return switch (p.length) {
    2 => p[0]! * 60 + p[1]!,
    3 => p[0]! * 3600 + p[1]! * 60 + p[2]!,
    _ => null,
  };
}

/// 把 AI 回的文字拆成：第一段是总结，后面带时间的行是要点
AiSummary parseMySummary(String text) {
  final summary = <String>[];
  final points = <({int at, String text})>[];
  final re = RegExp(r'^\s*[-*•]?\s*\[?(\d{1,2}:\d{2}(?::\d{2})?)\]?\s*[：:\-–]?\s*(.+)$');
  for (final raw in text.split('\n')) {
    final l = raw.trim();
    if (l.isEmpty) continue;
    final m = re.firstMatch(l);
    final at = m == null ? null : _secOf(m[1]!);
    if (m != null && at != null) {
      points.add((at: at, text: m[2]!.trim()));
    } else if (points.isEmpty) {
      summary.add(l.replaceFirst(RegExp(r'^(总结|摘要)[：:]\s*'), ''));
    }
  }
  return AiSummary(
    ok: summary.isNotEmpty || points.isNotEmpty,
    summary: summary.join('\n'),
    outline: points.isEmpty ? const [] : [AiOutline(title: '要点', points: points)],
    mine: true,
    why: '你的 AI 没给出内容',
  );
}

/// 字幕压成「[mm:ss] 文字」，太长就均匀抽样，省 token
String subsForPrompt(List<SubLine> lines, {int maxChars = 12000}) {
  final all = [for (final l in lines) '[${_mmss(l.from)}] ${l.text.replaceAll('\n', ' ')}'];
  var total = all.fold<int>(0, (a, b) => a + b.length + 1);
  if (total <= maxChars) return all.join('\n');
  final keep = (all.length * maxChars / total).floor().clamp(1, all.length);
  final step = all.length / keep;
  return [for (var i = 0; i < keep; i++) all[(i * step).floor()]].join('\n');
}

/// 用自己的 AI 读字幕写总结
Future<AiSummary> summarizeWithMyAi(String title, List<SubLine> lines) async {
  final c = AiConfig.current;
  if (!c.ready) return const AiSummary(ok: false, why: '还没配置 AI 模型');
  if (lines.isEmpty) return const AiSummary(ok: false, why: '这个视频没有字幕，没法读');
  final (text, _) = await AiClient(c).chat(
    '你是视频内容总结助手。根据字幕用简体中文总结视频。'
    '先写 2～4 句总结；然后换行列 4～8 个要点，每行格式「[mm:ss] 要点」，时间取自字幕。不要别的内容。',
    [AiMsg('user', '视频标题：$title\n\n字幕：\n${subsForPrompt(lines)}')],
    const [],
  );
  return parseMySummary(text);
}

/// 字幕一次翻多少句
const translateBatch = 60;

/// 「1|句子」一行一句 → 按编号放回；缺的用空串
List<String> parseNumbered(String text, int n) {
  final out = List<String>.filled(n, '');
  for (final raw in text.split('\n')) {
    final m = RegExp(r'^\s*(\d+)\s*[|｜.、:：]\s*(.*)$').firstMatch(raw);
    if (m == null) continue;
    final i = int.parse(m[1]!) - 1;
    if (i >= 0 && i < n) out[i] = m[2]!.trim();
  }
  return out;
}

/// 用自己的 AI 把字幕翻成 [target]（「中文」「英文」…），返回和原来一一对应的句子
Future<List<String>> translateWithMyAi(
  List<SubLine> lines,
  String target, {
  void Function(double)? onProgress,
}) async {
  final c = AiConfig.current;
  if (!c.ready) throw StateError('还没配置 AI 模型');
  final out = <String>[];
  for (var i = 0; i < lines.length; i += translateBatch) {
    final part = lines.skip(i).take(translateBatch).toList();
    final body = [
      for (var k = 0; k < part.length; k++) '${k + 1}|${part[k].text.replaceAll('\n', ' ')}',
    ].join('\n');
    final (text, _) = await AiClient(
      c,
    ).chat('你是字幕翻译。把每一行翻译成$target，保持编号，输出格式「编号|译文」，一行一句，不要解释。', [AiMsg('user', body)], const []);
    out.addAll(parseNumbered(text, part.length));
    onProgress?.call(out.length / lines.length);
  }
  return out;
}
