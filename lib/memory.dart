// v1.3：AI 全局记忆（参考 ChatGPT / Claude 的记忆和开源 mem0 的做法）。
//  - 每轮对话结束后，让模型从这轮里挑出值得长期记住的事（喜好、常看的 UP、习惯…），
//    和已有记忆对比后给出 新增 / 修改 / 删除
//  - 每次对话前按这句话挑最相关的几条带进去，所有对话共用
//  - 只存在本机，不上传；设置里能看、改、删、一键关掉
import 'dart:convert';
import 'dart:math';

import 'ai.dart';
import 'store.dart';

class MemItem {
  final String id;
  String text;
  int ts; // 最后更新
  MemItem(this.id, this.text, [int? ts])
    : ts = ts ?? DateTime.now().millisecondsSinceEpoch;
  Map<String, dynamic> toJson() => {'id': id, 't': text, 'ts': ts};
  factory MemItem.fromJson(Map j) =>
      MemItem('${j['id']}', '${j['t'] ?? ''}', toIntOr(j['ts']));
}

int toIntOr(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;

/// 不该记的：Key、Token、密码、Cookie、手机号、身份证号之类
bool memLooksSecret(String t) {
  final s = t.toLowerCase();
  if (RegExp(
    r'(sk-|api[_ -]?key|token|password|密码|cookie|sessdata|bili_jct)',
  ).hasMatch(s)) {
    return true;
  }
  if (RegExp(r'[A-Za-z0-9_\-]{32,}').hasMatch(t)) return true; // 一长串像密钥的
  if (RegExp(r'(?<!\d)1[3-9]\d{9}(?!\d)').hasMatch(t)) return true; // 手机号
  if (RegExp(r'(?<!\d)\d{17}[\dXx](?!\d)').hasMatch(t)) return true; // 身份证号
  return false;
}

/// 字的二元组，算相似度用（中文不分词也能凑合）
Set<String> _grams(String t) {
  final s = t.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  if (s.length < 2) return {s};
  return {for (var i = 0; i < s.length - 1; i++) s.substring(i, i + 2)};
}

double memScore(String query, String text) {
  final a = _grams(query), b = _grams(text);
  if (a.isEmpty || b.isEmpty) return 0;
  final inter = a.intersection(b).length;
  return inter / sqrt(a.length * b.length);
}

/// 把模型给的 JSON 操作用到记忆上；返回改了几条
int applyMemOps(List<MemItem> items, String reply, {int max = 200}) {
  final m = RegExp(r'\[[\s\S]*\]').firstMatch(reply);
  if (m == null) return 0;
  Object? j;
  try {
    j = jsonDecode(m[0]!);
  } catch (_) {
    return 0;
  }
  if (j is! List) return 0;
  var n = 0;
  for (final op in j.whereType<Map>()) {
    final kind = '${op['op'] ?? op['event'] ?? ''}'.toLowerCase();
    final text = '${op['text'] ?? ''}'.trim();
    final id = '${op['id'] ?? ''}';
    final i = items.indexWhere((e) => e.id == id);
    switch (kind) {
      case 'add':
        if (text.isEmpty || text.length > 120 || memLooksSecret(text)) continue;
        if (items.any((e) => e.text == text)) continue;
        items.insert(
          0,
          MemItem('${DateTime.now().microsecondsSinceEpoch}_$n', text),
        );
        n++;
      case 'update':
        if (i < 0 || text.isEmpty || text.length > 120 || memLooksSecret(text))
          continue;
        items[i]
          ..text = text
          ..ts = DateTime.now().millisecondsSinceEpoch;
        n++;
      case 'delete':
        if (i < 0) continue;
        items.removeAt(i);
        n++;
    }
  }
  while (items.length > max) {
    items.removeLast();
  }
  return n;
}

class AiMemory {
  AiMemory._();
  static final I = AiMemory._();

  final List<MemItem> items = [];
  bool get on => Store.I.flag('aiMemOn', true);
  Future<void> setOn(bool v) => Store.I.setFlag('aiMemOn', v);

  void load() {
    items.clear();
    try {
      final l = jsonDecode(Store.I.str('aiMemory', '[]')) as List;
      items.addAll(l.whereType<Map>().map(MemItem.fromJson));
    } catch (_) {}
  }

  Future<void> save() => Store.I.setStr(
    'aiMemory',
    jsonEncode(items.map((e) => e.toJson()).toList()),
  );

  /// 带进系统提示的几条：少于 12 条就全带；多了按这句话的相关度挑 10 条（相关度一样时新的优先）
  List<MemItem> relevant(String query, {int k = 10}) {
    if (items.length <= 12) return [...items];
    final scored = [for (final m in items) (m, memScore(query, m.text))]
      ..sort((a, b) {
        final c = b.$2.compareTo(a.$2);
        return c != 0 ? c : b.$1.ts.compareTo(a.$1.ts);
      });
    return [for (final e in scored.take(k)) e.$1];
  }

  String prompt(String query) {
    if (!on || items.isEmpty) return '';
    final l = relevant(query);
    return '\n\n关于这位用户你记得（来自以前的对话，可能过时；用户说的为准，别生硬地提起）：\n'
        '${l.map((e) => '- ${e.text}').join('\n')}';
  }

  /// 一轮对话结束后整理记忆（后台跑，失败就算了）
  Future<void> learn(AiChat c) async {
    if (!on || !AiConfig.current.ready) return;
    // 只看最后一次用户提问开始的这一轮
    final start = c.msgs.lastIndexWhere(
      (m) => m.role == 'user' && m.name != 'frames',
    );
    if (start < 0) return;
    final buf = StringBuffer();
    for (final m in c.msgs.skip(start)) {
      if (m.role == 'user' && m.name != 'frames') buf.writeln('用户：${m.text}');
      if (m.role == 'assistant' && m.text.isNotEmpty) {
        final t = m.text.length > 800 ? '${m.text.substring(0, 800)}…' : m.text;
        buf.writeln('助手：$t');
      }
    }
    if (buf.isEmpty) return;
    final have = items
        .take(60)
        .map((e) => '{"id":"${e.id}","text":${jsonEncode(e.text)}}')
        .join('\n');
    final (reply, _) = await AiClient(AiConfig.current.light).chat(
      '你负责维护一位 B站 用户的长期记忆。根据最新一轮对话，决定要不要新增、修改或删除记忆。\n'
      '只记长期有用、关于这位用户本人的事：喜欢的内容类型、常看或关注的 UP 主（带 mid 更好）、下载习惯（清晰度、格式、要不要字幕）、'
      '称呼和说话偏好、正在做的长期事情。\n'
      '不要记：一次性的请求、视频内容本身、你自己的回答、密码 / Key / Token / Cookie / 手机号 / 地址等隐私、'
      '健康、财务、政治宗教这类敏感信息。\n'
      '和已有记忆重复就不加；新信息和旧的冲突就 update 旧的；用户说「忘掉 / 别记」就 delete。\n'
      '每条一句话、不超过 40 字、用第三人称「用户…」。\n'
      '只输出 JSON 数组，例如 [{"op":"add","text":"用户喜欢 1080P 带字幕下载"},{"op":"update","id":"…","text":"…"},{"op":"delete","id":"…"}]，'
      '没有要改的就输出 []。',
      [AiMsg('user', '已有记忆：\n${have.isEmpty ? '（无）' : have}\n\n最新一轮对话：\n$buf')],
      const [],
    );
    load(); // 期间可能在设置里改过，以最新的为准
    if (applyMemOps(items, reply) > 0) await save();
  }
}
