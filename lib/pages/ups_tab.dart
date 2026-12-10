import 'package:flutter/material.dart';

import '../api.dart';
import '../batch.dart';
import '../store.dart';
import '../widgets.dart';
import 'up_select_page.dart';
import 'videos_page.dart';

/// 「UP 主」页：关照的 UP 列表，点进去看全部视频；也能一键批量处理全部视频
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

  /// 收集这些 UP 的全部视频 → 确认 → 排队
  Future<void> _allOf(List<UpInfo> ups, JobKind kind) async {
    final b = Batch.I;
    if (b.collecting.isNotEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    List<VideoItem> vs;
    try {
      vs = await b.collect(ups);
    } on ApiError catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(e.isRiskControl ? '收集时被 B站风控了（${e.code}），过一阵再试' : '收集失败：$e')));
      return;
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('网络错误：$e')));
      return;
    }
    if (!mounted || vs.isEmpty) {
      if (vs.isEmpty) messenger.showSnackBar(const SnackBar(content: Text('一个视频都没找到')));
      return;
    }
    final who = ups.length == 1 ? '「${ups.first.name}」' : '${ups.length} 位 UP';
    if (!await confirmBatch(context, vs.length, kind, extra: '范围：$who 的全部投稿。')) return;
    final n = b.add(vs, kind);
    messenger.showSnackBar(SnackBar(
      content: Text('已加入 $n 个任务'),
      action: SnackBarAction(label: '看进度', onPressed: widget.onGoTasks),
    ));
  }

  Future<void> _askKind(List<UpInfo> ups, String title) async {
    final kind = await showModalBottomSheet<JobKind>(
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
            onTap: () => Navigator.pop(ctx, JobKind.like),
          ),
          ListTile(
            leading: const Icon(Icons.monetization_on_outlined),
            title: const Text('全部投币'),
            subtitle: const Text('按设置里的「每个视频投几个」，硬币用完自动停'),
            onTap: () => Navigator.pop(ctx, JobKind.coin),
          ),
          ListTile(
            leading: const Icon(Icons.download),
            title: const Text('全部下载'),
            subtitle: Text('${Batch.qnLabel(Store.I.dlQn)} MP4，存到相册'),
            onTap: () => Navigator.pop(ctx, JobKind.download),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (kind != null) await _allOf(ups, kind);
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
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: [
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('选择 UP'),
                  onPressed: _pickUps,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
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
            const SizedBox(height: 8),
            if (ups.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 80),
                child: Column(children: [
                  Icon(Icons.people_outline, size: 64, color: cs.outline),
                  const SizedBox(height: 12),
                  const Text('还没选 UP，点上面「选择 UP」从关注列表里挑'),
                ]),
              ),
            ...ups.map((u) => Card(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    leading: Avatar(u.face),
                    title: Text(u.name),
                    subtitle: Text(noCoin.contains(u.mid) ? '只点赞，不自动投币' : '点进去看全部视频、多选下载'),
                    trailing: IconButton(
                      tooltip: '一键处理',
                      icon: const Icon(Icons.more_horiz),
                      onPressed: collecting.isNotEmpty
                          ? null
                          : () => _askKind([u], '「${u.name}」的全部视频'),
                    ),
                    onTap: () => Navigator.push(
                        context, MaterialPageRoute(builder: (_) => VideosPage(up: u))),
                  ),
                )),
          ],
        );
      },
    );
  }
}
