import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../store.dart';
import 'at_lists_page.dart';

/// 多选视频后点「@ 名单」：弹出保存的名单，点一个就发（「点两下」）。
/// 也可以临时选人，或者去管理名单。返回排队的评论条数，null = 取消
Future<int?> atFlow(
  BuildContext context,
  List<VideoItem> videos,
  int myMid,
) async {
  if (videos.isEmpty) return null;
  while (true) {
    if (!context.mounted) return null;
    final pick = await showModalBottomSheet<Object>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => _ListSheet(videoCount: videos.length),
    );
    if (pick == null || !context.mounted) return null;
    AtList? list;
    if (pick == 'temp') {
      list = await Navigator.push<AtList>(
        context,
        MaterialPageRoute(
          builder: (_) => AtListEditPage(
            myMid: myMid,
            forSend: true,
            videoCount: videos.length,
          ),
        ),
      );
      if (list == null) continue; // 返回上一步
    } else if (pick == 'manage') {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => AtListsPage(myMid: myMid)),
      );
      continue;
    } else if (pick is AtList) {
      list = pick;
    }
    if (list == null || !context.mounted) return null;
    final ok = await _confirm(context, videos.length, list);
    if (!ok) continue;
    final texts = list.text
        .split('\n')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (texts.isNotEmpty) Store.I.atTemplate = list.text;
    return Batch.I.addAt(videos, list.ups, list.group, texts);
  }
}

Future<bool> _confirm(BuildContext context, int videoCount, AtList l) async {
  final st = Store.I;
  final total = Batch.atCount(videoCount, l.ups.length, l.group);
  if (st.atSkipConfirm && total <= 20) return true;
  final texts = l.text.split('\n').where((s) => s.trim().isNotEmpty).toList();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('发 $total 条评论？'),
      content: SingleChildScrollView(
        child: Text(
          [
            '名单「${l.name}」${l.ups.length} 人 · $videoCount 个视频',
            '发法：${atGroupLabel(l.group, l.ups.length)}',
            '内容：${texts.isEmpty
                ? '只发 @'
                : texts.length == 1
                ? texts.first
                : '${texts.length} 句随机'}',
            '',
            '每条至少隔 ${st.atGapSec} 秒，大约要 ${(total * st.atGapSec / 60).ceil()} 分钟，期间别把 App 划掉。',
            '',
            '【风险】短时间大量 @ 同一批人，B站 容易判成刷屏 / 骚扰：轻则评论被吞（只有自己看得到），'
                '重则禁言甚至封号。建议用小号，一次别发太多。被 @ 的人会收到通知，请确认对方乐意。',
            if (total <= 20) '\n（在「@ 名单」管理页可以打开免确认）',
          ].join('\n'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('返回'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('发送'),
        ),
      ],
    ),
  );
  return ok == true;
}

class _ListSheet extends StatelessWidget {
  final int videoCount;
  const _ListSheet({required this.videoCount});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lists = Store.I.atLists;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          children: [
            Text(
              '@ 谁？（$videoCount 个视频）',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              lists.isEmpty
                  ? '还没有名单。先「临时选人」，勾上「顺便存成名单」，下次就能一点即发'
                  : Store.I.atSkipConfirm
                  ? '点名单直接发（已开免确认）'
                  : '点一个名单就发',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            for (final l in lists)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AtListCard(
                  list: l,
                  extra:
                      '共 ${Batch.atCount(videoCount, l.ups.length, l.group)} 条',
                  onTap: () => Navigator.pop(context, l),
                  trailing: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: CircleAvatar(
                      backgroundColor: cs.primary,
                      child: Icon(Icons.send, color: cs.onPrimary, size: 20),
                    ),
                  ),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    icon: const Icon(Icons.person_add_alt),
                    label: const Text('临时选人'),
                    onPressed: () => Navigator.pop(context, 'temp'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                    icon: const Icon(Icons.edit_note),
                    label: const Text('管理名单'),
                    onPressed: () => Navigator.pop(context, 'manage'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
