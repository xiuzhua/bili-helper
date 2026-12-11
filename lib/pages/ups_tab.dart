import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../store.dart';
import '../widgets.dart';
import 'up_select_page.dart';
import 'videos_page.dart';

/// 「UP 主」页：关注的 UP 列表，点进去看全部视频；也能一键批量处理全部视频
class UpsTab extends StatefulWidget {
  final int myMid;
  final VoidCallback onGoTasks;
  const UpsTab({super.key, required this.myMid, required this.onGoTasks});
  @override
  State<UpsTab> createState() => _UpsTabState();
}

class _UpsTabState extends State<UpsTab> {
  Future<void> _pickUps() async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => UpSelectPage(myMid: widget.myMid)));
    if (mounted) setState(() {});
  }

  /// 收集这些 UP 的全部视频 → 确认 → 排队（头像不用收集，直接排）
  Future<void> _allOf(List<UpInfo> ups, Set<JobKind> kinds) async {
    final b = Batch.I;
    if (b.collecting.isNotEmpty) return;
    var faces = 0;
    if (kinds.remove(JobKind.face)) faces = b.addFaces(ups);
    if (kinds.isEmpty) {
      toast(context, '已加入 $faces 个头像下载', goTasks: widget.onGoTasks);
      return;
    }
    List<VideoItem> vs;
    try {
      vs = await b.collect(ups);
    } on ApiError catch (e) {
      if (mounted) {
        toast(context, e.isRiskControl ? '收集时被 B站风控了（${e.code}），过一阵再试' : '收集失败：$e');
      }
      return;
    } catch (e) {
      if (mounted) toast(context, '网络错误：$e');
      return;
    }
    if (!mounted) return;
    if (vs.isEmpty) {
      toast(context, '一个视频都没找到');
      return;
    }
    final who = ups.length == 1 ? '「${ups.first.name}」' : '${ups.length} 位 UP';
    if (!await confirmBatch(context, vs.length, kinds, extra: '范围：$who 的全部投稿。')) return;
    final n = b.addAll(vs, kinds) + faces;
    if (mounted) toast(context, '已加入 $n 个任务', goTasks: widget.onGoTasks);
  }

  Future<void> _askKind(List<UpInfo> ups, String title) async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
          ),
          ListTile(
            leading: const Icon(Icons.thumb_up_alt_outlined),
            title: const Text('全部点赞'),
            subtitle: const Text('已经赞过的会自动跳过'),
            onTap: () => Navigator.pop(ctx, 'like'),
          ),
          ListTile(
            leading: const Icon(Icons.monetization_on_outlined),
            title: const Text('全部投币'),
            subtitle: const Text('按设置里的「每个视频投几个」，硬币用完自动停'),
            onTap: () => Navigator.pop(ctx, 'coin'),
          ),
          ListTile(
            leading: const Icon(Icons.download),
            title: const Text('全部下载…'),
            subtitle: Text('视频（${qnLabel(Store.I.dlQn)}）/ MP3 / 封面 / UP 头像，可多选'),
            onTap: () => Navigator.pop(ctx, 'dl'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    final Set<JobKind>? kinds = switch (pick) {
      'like' => {JobKind.like},
      'coin' => {JobKind.coin},
      _ => await pickDlKinds(context, withFace: true),
    };
    if (kinds == null || kinds.isEmpty || !mounted) return;
    await _allOf(ups, {...kinds});
  }

  @override
  Widget build(BuildContext context) {
    final st = Store.I;
    final ups = st.selectedUps;
    final noCoin = st.noCoinMids;
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Batch.I,
      builder: (context, _) {
        final collecting = Batch.I.collecting;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('选择 UP'),
                  onPressed: _pickUps,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  icon: const Icon(Icons.bolt),
                  label: const Text('一键处理全部'),
                  onPressed: ups.isEmpty || collecting.isNotEmpty
                      ? null
                      : () => _askKind(ups, '${ups.length} 位 UP 的全部视频'),
                ),
              ),
            ]),
            if (collecting.isNotEmpty)
              Card(
                color: cs.secondaryContainer,
                margin: const EdgeInsets.only(top: 10),
                child: ListTile(
                  leading: const SizedBox(
                      width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
                  title: Text(collecting, style: const TextStyle(fontSize: 13)),
                  trailing: TextButton(onPressed: Batch.I.stopCollect, child: const Text('停止')),
                ),
              ),
            const SizedBox(height: 12),
            if (ups.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 80),
                child: Column(children: [
                  Icon(Icons.people_outline, size: 64, color: cs.outline),
                  const SizedBox(height: 12),
                  const Text('还没选 UP，点上面「选择 UP」从关注列表里挑'),
                ]),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text('共 ${ups.length} 位 · 点进去多选视频，右边「…」一键处理这位 UP',
                    style: Theme.of(context).textTheme.bodySmall),
              ),
            ...ups.map((u) => Card(
                  margin: const EdgeInsets.symmetric(vertical: 5),
                  child: ListTile(
                    contentPadding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                    leading: Avatar(u.face, r: 24),
                    title: Text(u.name),
                    subtitle: Text(noCoin.contains(u.mid) ? '只点赞，不自动投币' : '自动点赞 + 投币'),
                    trailing: IconButton(
                      tooltip: '一键处理',
                      icon: const Icon(Icons.more_horiz),
                      onPressed: collecting.isNotEmpty
                          ? null
                          : () => _askKind([u], '「${u.name}」的全部视频'),
                    ),
                    onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => VideosPage(up: u, myMid: widget.myMid))),
                  ),
                )),
          ],
        );
      },
    );
  }
}
