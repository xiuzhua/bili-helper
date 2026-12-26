// v1.8：AI 自己写的长记忆。像一个小本子：分几段、一句一条，能看、改、删、整篇改、退回以前的版本、一键关掉。
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../adapt.dart';
import '../ai.dart';
import '../ai_usage.dart';
import '../mem_doc.dart';
import '../memory.dart';
import '../ui.dart';
import '../widgets.dart';

(IconData, Hue) _look(BuildContext c, String sec) {
  final z = c.mz;
  return switch (sec) {
    MemDoc.base => (Icons.face_rounded, z.find),
    MemDoc.tone => (Icons.chat_bubble_rounded, z.ai),
    MemDoc.doing => (Icons.rocket_launch_rounded, z.data),
    MemDoc.study => (Icons.school_rounded, z.study),
    MemDoc.taste => (Icons.favorite_rounded, z.music),
    MemDoc.habit => (Icons.tune_rounded, z.down),
    MemDoc.recent => (Icons.history_rounded, z.ai),
    _ => (Icons.bookmark_rounded, z.find),
  };
}

String _two(int n) => '$n'.padLeft(2, '0');

String _day(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts), n = DateTime.now();
  return d.year == n.year
      ? '${d.month} 月 ${d.day} 日'
      : '${d.year} 年 ${d.month} 月 ${d.day} 日';
}

String _when(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts), n = DateTime.now();
  final t = '${_two(d.hour)}:${_two(d.minute)}';
  final days = DateTime(
    n.year,
    n.month,
    n.day,
  ).difference(DateTime(d.year, d.month, d.day)).inDays;
  return switch (days) {
    0 => '今天 $t',
    1 => '昨天 $t',
    _ => '${_day(ts)} $t',
  };
}

/// 1234 → 1234，12345 → 1.2 万
String _tok(int n) => n < 10000 ? '$n' : '${(n / 10000).toStringAsFixed(1)} 万';

Future<bool> _sure(
  BuildContext context,
  String title,
  String body,
  String yes,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(body, style: const TextStyle(height: 1.6)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('算了'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key});
  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  final m = AiMemory.I;
  final _open = <String>{}; // 展开看全部的段
  (int, int)? _past; // 正在补以前的聊天：第几批 / 共几批
  (int, int, int) _pastSize = (0, 0, 0);

  @override
  void initState() {
    super.initState();
    _count();
  }

  void _count() => _pastSize = m.on ? m.pastSize() : (0, 0, 0);

  // ---------------- 改 ----------------

  Future<void> _edit({MemItem? it, String sec = MemDoc.base}) async {
    final r = await showDialog<(String, String)?>(
      context: context,
      builder: (_) => _LineDialog(it: it, sec: it?.sec ?? sec),
    );
    if (r == null) return;
    final (text, to) = r;
    if (text.isEmpty) {
      if (it != null) await _del(it);
      return;
    }
    if (it == null) {
      await m.add(text, to);
    } else {
      it.sec = to;
      await m.edit(it, text);
    }
  }

  Future<void> _del(MemItem it) async {
    final at = m.items.indexOf(it);
    if (at < 0) return;
    await m.remove(it);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('删掉了，旧版本里也没有了'),
          action: SnackBarAction(
            label: '放回去',
            onPressed: () => m.putBack(it, at),
          ),
        ),
      );
  }

  Future<void> _clear() async {
    if (!await _sure(
      context,
      '清空全部记忆？',
      '${m.length} 个字、所有旧版本都会删掉，找不回来。',
      '清空',
    )) {
      return;
    }
    await m.clear();
    if (mounted) setState(_count);
  }

  void _go(Widget page) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));

  // ---------------- 要花钱的 ----------------

  Future<void> _readPast() async {
    final (c, t, tok) = _pastSize;
    if (!AiConfig.current.ready) return toast(context, AiConfig.notReadyWhy);
    if (!await _sure(
      context,
      '把以前的聊天也写进来？',
      '会让 AI 从早到晚看一遍 $c 个对话、$t 轮聊天，把关于你的事写进小本本。\n\n'
          '大约用 ${_tok(tok)} token，按你自己的 Key 计费。中途能停，写好的都留着。',
      '开始',
    )) {
      return;
    }
    setState(() => _past = (0, 1));
    final s = await m.readPast((d, all) {
      if (mounted) setState(() => _past = (d, all));
    });
    if (!mounted) return;
    setState(() {
      _past = null;
      _count();
    });
    toast(context, s);
  }

  Future<void> _tidy() async {
    if (!AiConfig.current.ready) return toast(context, AiConfig.notReadyWhy);
    final tok = AiUsage.estimate(MemDoc.render(m.items)) * 2;
    if (!await _sure(
      context,
      '现在整理一遍？',
      '重复的合成一句，过时的删掉。你自己写的不会动，不满意能退回去。\n\n大约用 ${_tok(tok)} token。',
      '整理',
    )) {
      return;
    }
    final s = await m.tidyNow();
    if (mounted) toast(context, s);
  }

  // ---------------- 画 ----------------

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: m,
    builder: (context, _) {
      final z = context.mz;
      return Scaffold(
        appBar: HueBar(
          (z) => z.ai,
          title: const Text('AI 记忆'),
          actions: [
            if (m.items.isNotEmpty)
              IconButton(
                tooltip: '整篇改',
                icon: const Icon(Icons.edit_note_rounded),
                onPressed: () => _go(const MemoryEditPage()),
              ),
            IconButton(
              tooltip: '以前的版本',
              icon: const Icon(Icons.restore_rounded),
              onPressed: () => _go(const MemoryOldsPage()),
            ),
            if (m.items.isNotEmpty)
              PopupMenuButton<String>(
                tooltip: '更多',
                onSelected: (v) {
                  if (v == 'clear') _clear();
                  if (v == 'copy') {
                    Clipboard.setData(
                      ClipboardData(text: MemDoc.toText(m.items)),
                    );
                    toast(context, '整本复制好了');
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'copy', child: Text('复制整本')),
                  PopupMenuItem(value: 'clear', child: Text('全部清空')),
                ],
              ),
          ],
        ),
        body: WideSplit(
          leftFlex: 5,
          rightFlex: 3,
          padding: const EdgeInsets.fromLTRB(Sp.page, 4, Sp.page, 32),
          parts: [
            WidePart.right([_head(context), ..._todo(context)]),
            WidePart.left([
              if (m.items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Sp.xl),
                  child: MzEmpty(
                    title: m.on ? '小本本还是空的' : '记忆关着',
                    sub: m.on
                        ? '跟 AI 聊聊你自己：在学什么、喜欢听什么、想让它怎么说话。它会自己记下来'
                        : '打开以后，AI 会把关于你的事自己写下来',
                    icon: Icons.menu_book_rounded,
                    sticker: 'read',
                    hue: z.ai,
                    action: m.on ? '自己先写一句' : null,
                    actionIcon: Icons.edit_rounded,
                    onAction: _edit,
                  ),
                ),
              for (final s in MemDoc.sections(m.items)) _section(context, s),
              if (m.items.isNotEmpty)
                Center(
                  child: TextButton.icon(
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('自己加一句'),
                    onPressed: _edit,
                  ),
                ),
            ]),
            WidePart.right([_settings(context)]),
          ],
        ),
      );
    },
  );

  Widget _head(BuildContext context) {
    final z = context.mz, cs = Theme.of(context).colorScheme;
    final l = m.last;
    final got = [
      if (toIntOr(l['a']) > 0) '新记 ${l['a']} 句',
      if (toIntOr(l['c']) > 0) '改了 ${l['c']} 句',
      if (toIntOr(l['d']) > 0) '删了 ${l['d']} 句',
    ].join('，');
    final sub = Ty.sub(context);
    final busy = m.busy && _past == null;
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.m),
      child: HeadLap(
        (z) => z.ai,
        top: (on) => HeadStat(
          on: on,
          label: '小本本',
          sub: '最多写 ${m.limit} 字\n只存在这台设备上',
          num: '${m.length}',
          unit: '字',
          cat: (m.length / m.limit).clamp(0, 1).toDouble(),
          mood: busy ? CatMood.run : CatMood.rest,
        ),
        child: !busy && got.isEmpty
            ? null
            : MzCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (busy) ...[
                      const MzBar(null, height: 6),
                      const SizedBox(height: 6),
                      Text('AI 正在写…', style: sub),
                    ] else if (got.isNotEmpty) ...[
                      InkWell(
                        borderRadius: BorderRadius.circular(Rd.s),
                        onTap: () => _go(const MemoryOldsPage()),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Icon(
                                Icons.edit_rounded,
                                size: 15,
                                color: z.ai.base,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '${_when(toIntOr(l['ts']))} $got',
                                  style: sub.copyWith(color: cs.onSurface),
                                ),
                              ),
                              Text(
                                '看看',
                                style: sub.copyWith(color: cs.primary),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  /// 有事要用户点的时候才出现的卡
  List<Widget> _todo(BuildContext context) {
    final z = context.mz;
    Widget card(String t, String sub, Widget action, {Hue? hue, Widget? bar}) {
      final h = hue ?? z.data;
      return MzCard(
        hue: h,
        margin: const EdgeInsets.only(bottom: Sp.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t, style: Ty.section(context).copyWith(color: h.ink)),
            const SizedBox(height: 4),
            Text(
              sub,
              style: Ty.sub(context).copyWith(color: h.ink, height: 1.6),
            ),
            if (bar != null) ...[const SizedBox(height: 10), bar],
            const SizedBox(height: 10),
            action,
          ],
        ),
      );
    }

    final p = _past;
    final (c, t, tok) = _pastSize;
    return [
      if (m.on && p != null)
        card(
          '正在看以前的聊天',
          '第 ${(p.$1 + 1).clamp(1, p.$2)} 批，一共 ${p.$2} 批。离开这一页也会接着写',
          FilledButton.tonal(onPressed: m.stopPast, child: const Text('先停下')),
          hue: z.study,
          bar: MzBar(p.$2 == 0 ? null : p.$1 / p.$2, height: 8),
        )
      else if (m.on && t > 0)
        card(
          '以前的聊天还没写进来',
          '有 $c 个对话、$t 轮讲到过你自己。让 AI 看一遍，小本本一下就厚起来，大约 ${_tok(tok)} token',
          FilledButton.tonal(onPressed: _readPast, child: const Text('写进来')),
          hue: z.study,
        ),
      if (m.on && !m.busy && m.trouble.isNotEmpty)
        card(
          '有 ${m.queue.length} 轮聊天没写成',
          '${m.trouble}\n聊天都留着，没有丢',
          FilledButton.tonal(
            onPressed: () => m.flush(now: true),
            child: const Text('再试一次'),
          ),
        )
      else if (m.on && !m.busy && m.queue.isNotEmpty)
        card(
          '有 ${m.queue.length} 轮刚聊的还没写',
          '停下来一会儿就自己写，也可以现在写',
          FilledButton.tonal(
            onPressed: () => m.flush(now: true),
            child: const Text('现在写'),
          ),
          hue: z.ai,
        ),
    ];
  }

  static const _few = 8;

  Widget _section(BuildContext context, String sec) {
    final cs = Theme.of(context).colorScheme;
    final (icon, hue) = _look(context, sec);
    final day = sec == MemDoc.recent;
    var l = MemDoc.of(m.items, sec);
    if (day) l = l.reversed.toList(); // 最近的在上面
    final all = l.length;
    final cut = all > _few + 2 && !_open.contains(sec);
    if (cut) l = l.take(_few).toList();
    return MzCard(
      margin: const EdgeInsets.only(bottom: Sp.m),
      padding: const EdgeInsets.fromLTRB(6, 10, 6, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 2, 4),
            child: Row(
              children: [
                MzIcon(icon, hue: hue, size: 30),
                const SizedBox(width: 10),
                Expanded(child: Text(sec, style: Ty.section(context))),
                Text(
                  '${MemDoc.chars(MemDoc.of(m.items, sec))} 字',
                  style: Ty.sub(context),
                ),
                IconButton(
                  tooltip: '往「$sec」加一句',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.add_rounded, size: 20, color: cs.outline),
                  onPressed: () => _edit(sec: sec),
                ),
              ],
            ),
          ),
          for (final e in l)
            InkWell(
              borderRadius: BorderRadius.circular(Rd.s),
              onTap: () => _edit(it: e),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 9, right: 10),
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: hue.base,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (day)
                            Text(
                              _day(e.ts),
                              style: Ty.sub(context).copyWith(fontSize: 11.5),
                            ),
                          Text(
                            e.text,
                            style: TextStyle(
                              fontSize: 14.5,
                              height: 1.6,
                              color: cs.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (e.own)
                      Padding(
                        padding: const EdgeInsets.only(left: 6, top: 5),
                        child: Tooltip(
                          message: '你自己写的，AI 不会动',
                          child: Icon(
                            Icons.push_pin_rounded,
                            size: 14,
                            color: cs.outline,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          if (cut || _open.contains(sec))
            Center(
              child: TextButton(
                onPressed: () =>
                    setState(() => cut ? _open.add(sec) : _open.remove(sec)),
                child: Text(cut ? '展开全部 $all 句' : '收起来'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _settings(BuildContext context) {
    final z = context.mz;
    final (sys, more) = m.perTurn;
    final (n, i, o) = m.cost;
    final sub = Ty.sub(context);
    Widget pick(
      IconData icon,
      Hue hue,
      String t,
      String s,
      List<String> labels,
      int at,
      ValueChanged<int> on,
    ) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MzIcon(icon, hue: hue, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t, style: Ty.row(context)),
                    const SizedBox(height: 2),
                    Text(s, style: sub),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          MzSeg(labels: labels, index: at, onTap: on),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const MzSection('怎么记'),
        MzGroup(
          children: [
            MzRow(
              icon: Icons.auto_awesome_rounded,
              hue: z.ai,
              title: '自动写记忆',
              sub: m.on
                  ? '攒几轮、停下来一会儿或者你说「记住」时，AI 自己写。密码、号码、住址、身体和钱的事不记'
                  : '关着：不写新的，聊天时也不带。本子还在',
              trailing: Switch(
                value: m.on,
                onChanged: (v) async {
                  await m.setOn(v);
                  if (mounted) setState(_count);
                },
              ),
            ),
            pick(
              Icons.menu_book_rounded,
              z.find,
              '最多写多少字',
              '快写满时，AI 会把旧的几句合成一句',
              [for (final v in AiMemory.limits) '$v'],
              AiMemory.limits.indexOf(m.limit).clamp(0, 2),
              (k) => m.setLimit(AiMemory.limits[k]),
            ),
            pick(
              Icons.backpack_rounded,
              z.down,
              '每次聊天带多少',
              !m.on || m.items.isEmpty
                  ? '省着带：常用的一直带，别的聊到了才带'
                  : more == 0
                  ? '现在每次聊天多读约 $sys token'
                  : '现在每次聊天多读约 $sys token，聊到相关的再加最多 $more',
              const ['省着带', '整本带'],
              m.full ? 1 : 0,
              (k) => m.setFull(k == 1),
            ),
            MzRow(
              icon: Icons.cleaning_services_rounded,
              hue: z.data,
              title: '现在整理一遍',
              sub: '重复的合成一句，过时的删掉',
              onTap: m.busy || m.items.length < 2 ? null : _tidy,
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, Sp.m),
          child: Text(
            '${n == 0 ? '写记忆用的是你自己的 Key，这个月还没用过。' : '这个月写记忆 $n 次，读 ${_tok(i)}、写 ${_tok(o)} token，用的是你自己的 Key。'}'
            '${AiConfig.current.ready && AiConfig.current.fastModel.trim().isEmpty ? '想更省，在 AI 模型里给「小活」填一个便宜的模型。' : ''}',
            style: sub.copyWith(height: 1.6),
          ),
        ),
      ],
    );
  }
}

/// 加一句、改一句。返回 (文字, 放哪一段)；文字空 = 删掉
class _LineDialog extends StatefulWidget {
  final MemItem? it;
  final String sec;
  const _LineDialog({this.it, required this.sec});
  @override
  State<_LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<_LineDialog> {
  late final _t = TextEditingController(text: widget.it?.text ?? '');
  late String _sec = widget.sec;
  String _err = '';

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  void _ok() {
    final s = _t.text.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();
    if (memLooksSecret(s)) {
      setState(() => _err = '像是密钥、密码或号码，这类不记');
      return;
    }
    Navigator.pop(context, (s, _sec));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final it = widget.it;
    return AlertDialog(
      scrollable: true,
      title: Text(it == null ? '加一句' : '改这一句'),
      content: SizedBox(
        width: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _t,
              autofocus: true,
              maxLength: MemDoc.maxLine,
              minLines: 2,
              maxLines: 8,
              decoration: InputDecoration(
                hintText: '比如：叫我秀猪；下载默认 1080P 带字幕',
                errorText: _err.isEmpty ? null : _err,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in {
                  ...MemDoc.secs.keys,
                  ...MemDoc.sections(AiMemory.I.items),
                })
                  MzChip(
                    s,
                    on: s == _sec,
                    onTap: () => setState(() => _sec = s),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text('你写的、改过的，AI 不会动；想让它忘掉，直接跟它说也行。', style: Ty.sub(context)),
          ],
        ),
      ),
      actions: [
        if (it != null)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: cs.error),
            onPressed: () => Navigator.pop(context, ('', _sec)),
            child: const Text('删掉'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _ok, child: const Text('保存')),
      ],
    );
  }
}

/// 整篇当文章改
class MemoryEditPage extends StatefulWidget {
  const MemoryEditPage({super.key});
  @override
  State<MemoryEditPage> createState() => _MemoryEditPageState();
}

class _MemoryEditPageState extends State<MemoryEditPage> {
  late final _was = MemDoc.toText(AiMemory.I.items);
  late final _t = TextEditingController(text: _was);

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    for (final l in _t.text.split('\n')) {
      if (memLooksSecret(l) && !_was.contains(l.trim())) {
        final s = l.trim();
        return toast(
          context,
          '「${s.length > 12 ? '${s.substring(0, 12)}…' : s}」像是密钥、密码或号码，这类不记',
        );
      }
    }
    await AiMemory.I.rewrite(_t.text);
    if (!mounted) return;
    toast(context, '存好了，改之前的在「以前的版本」里');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _t,
    builder: (context, field) {
      final dirty = _t.text != _was;
      return PopScope(
        canPop: !dirty,
        onPopInvokedWithResult: (did, _) async {
          if (did) return;
          final nav = Navigator.of(context);
          if (await _sure(context, '不存就走？', '刚才改的会没了。', '不存了')) nav.pop();
        },
        child: Scaffold(
          appBar: HueBar(
            (z) => z.ai,
            title: const Text('整篇改'),
            actions: [
              TextButton(
                onPressed: dirty ? _save : null,
                child: const Text('保存'),
              ),
              const SizedBox(width: 6),
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: Padding(
                padding: padSafe(
                  context,
                  const EdgeInsets.fromLTRB(Sp.page, 4, Sp.page, Sp.m),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '「## 名字」开一段，下面一行一句。没动过的照旧，新写的算你自己写的。',
                      style: Ty.sub(context),
                    ),
                    const SizedBox(height: 10),
                    Expanded(child: field!),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
    child: TextField(
      controller: _t,
      expands: true,
      maxLines: null,
      textAlignVertical: TextAlignVertical.top,
      style: const TextStyle(fontSize: 14.5, height: 1.7),
      decoration: const InputDecoration(hintText: '## 基本情况\n- 叫我秀猪'),
    ),
  );
}

/// 以前的版本：每次改了什么，能退回去
class MemoryOldsPage extends StatefulWidget {
  const MemoryOldsPage({super.key});
  @override
  State<MemoryOldsPage> createState() => _MemoryOldsPageState();
}

class _MemoryOldsPageState extends State<MemoryOldsPage> {
  final m = AiMemory.I;
  late List<MemOld> _l = m.olds;

  /// 从 [a] 到 [b] 改了什么：(符号, 文字)
  static List<(String, String)> diff(List<MemItem> a, List<MemItem> b) {
    final was = {for (final e in a) e.id: e.text};
    final now = {for (final e in b) e.id: e.text};
    return [
      for (final e in b)
        if (!was.containsKey(e.id))
          ('+', e.text)
        else if (was[e.id] != e.text)
          ('~', e.text),
      for (final e in a)
        if (!now.containsKey(e.id)) ('-', e.text),
    ];
  }

  Future<void> _back(MemOld o) async {
    if (!await _sure(
      context,
      '退回这一版？',
      '本子会变回 ${_when(o.ts)} 那时的样子，${MemDoc.chars(o.items)} 字。现在这份也会留着，还能再换回来。',
      '退回去',
    )) {
      return;
    }
    await m.restore(o);
    if (!mounted) return;
    toast(context, '退回去了');
    Navigator.pop(context);
  }

  Future<void> _drop() async {
    if (!await _sure(context, '旧版本全删掉？', '现在这本不动，只是以后退不回去了。', '删掉')) return;
    await m.dropOlds();
    if (mounted) setState(() => _l = []);
  }

  @override
  Widget build(BuildContext context) {
    final z = context.mz, cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: HueBar(
        (z) => z.ai,
        title: const Text('以前的版本'),
        actions: [
          if (_l.isNotEmpty)
            IconButton(
              tooltip: '旧版本全删掉',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: _drop,
            ),
        ],
      ),
      body: _l.isEmpty
          ? const Center(
              child: SingleChildScrollView(
                child: MzEmpty(
                  title: '还没有旧版本',
                  sub: 'AI 每次动笔前都会留一份，最多留 ${AiMemory.keepOlds} 份',
                  icon: Icons.restore_rounded,
                ),
              ),
            )
          : ListView.builder(
              padding: padWide(
                context,
                const EdgeInsets.fromLTRB(Sp.page, 4, Sp.page, 32),
              ),
              itemCount: _l.length,
              itemBuilder: (context, i) {
                final o = _l[i];
                final d = diff(o.items, i == 0 ? m.items : _l[i - 1].items);
                return MzCard(
                  margin: const EdgeInsets.only(bottom: Sp.m),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_when(o.ts), style: Ty.section(context)),
                                const SizedBox(height: 2),
                                Text(
                                  '${o.why} · 改之前 ${MemDoc.chars(o.items)} 字',
                                  style: Ty.sub(context),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton(
                            onPressed: () => _back(o),
                            child: const Text('退回'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (d.isEmpty) Text('内容没变', style: Ty.sub(context)),
                      for (final (k, t) in d.take(6))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 10),
                                child: Text(
                                  k == '+'
                                      ? '新记'
                                      : k == '~'
                                      ? '改成'
                                      : '删掉',
                                  softWrap: false,
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.75,
                                    fontWeight: FontWeight.w700,
                                    color: k == '+'
                                        ? z.down.base
                                        : k == '~'
                                        ? z.study.base
                                        : cs.error,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  t,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.55,
                                    color: k == '-'
                                        ? cs.onSurfaceVariant
                                        : cs.onSurface,
                                    decoration: k == '-'
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (d.length > 6)
                        Text('还有 ${d.length - 6} 处', style: Ty.sub(context)),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
