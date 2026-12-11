import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'batch.dart';
import 'native.dart';
import 'store.dart';

const biliPink = Color(0xFFFB7299);

String httpsImg(String url, String size) {
  if (url.isEmpty) return '';
  final u = url.startsWith('//') ? 'https:$url' : url.replaceFirst('http:', 'https:');
  return '$u@$size.webp';
}

class Avatar extends StatelessWidget {
  final String face;
  final double r;
  const Avatar(this.face, {super.key, this.r = 20});
  @override
  Widget build(BuildContext context) {
    final url = httpsImg(face, '${(r * 4).round()}w_${(r * 4).round()}h');
    return CircleAvatar(
      radius: r,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
      backgroundImage: url.isEmpty ? null : NetworkImage(url),
      child: url.isEmpty ? Icon(Icons.person, size: r) : null,
    );
  }
}

class Cover extends StatelessWidget {
  final VideoItem v;
  final double w;
  const Cover(this.v, {super.key, this.w = 128});
  @override
  Widget build(BuildContext context) {
    final url = httpsImg(v.cover, '320w_200h_1c');
    final bg = Theme.of(context).colorScheme.surfaceContainerHighest;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: w,
        height: w * 10 / 16,
        child: Stack(fit: StackFit.expand, children: [
          url.isEmpty
              ? Container(color: bg, child: const Icon(Icons.movie_outlined))
              : Image.network(url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) =>
                      Container(color: bg, child: const Icon(Icons.broken_image_outlined))),
          if (v.duration.isNotEmpty)
            Positioned(
              right: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                decoration: BoxDecoration(
                    color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                child: Text(v.duration,
                    style: const TextStyle(color: Colors.white, fontSize: 10)),
              ),
            ),
        ]),
      ),
    );
  }
}

/// 视频列表里的一行：封面 + 标题 + UP/播放/时间 + 勾选框
class VideoTile extends StatelessWidget {
  final VideoItem v;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress; // 长按：打开选集（合集 / 分P）
  final bool showUp;
  final String? extra;
  const VideoTile(this.v,
      {super.key,
      required this.selected,
      required this.onTap,
      this.onLongPress,
      this.showUp = false,
      this.extra});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        color: selected ? cs.primaryContainer.withValues(alpha: 0.5) : null,
        padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
        child: Row(children: [
          Cover(v, w: 128),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(v.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, height: 1.3)),
              const SizedBox(height: 8),
              Text(
                [
                  if (showUp && v.upName.isNotEmpty) v.upName,
                  if (v.play.isNotEmpty) '${playText(v.play)} 播放',
                  agoText(v.pubTs),
                  ?extra,
                ].where((s) => s.isNotEmpty).join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ]),
          ),
          Checkbox(value: selected, onChanged: (_) => onTap()),
        ]),
      ),
    );
  }
}

/// 多选时底部的操作栏：点赞 / 投币 / @名单 / 下载（图标在上、字在下，按钮大一点不挤）
class SelectionBar extends StatelessWidget {
  final void Function(JobKind) onAct;
  final VoidCallback onDownload;
  final VoidCallback? onAt;
  final int count;
  const SelectionBar(
      {super.key, required this.onAct, required this.onDownload, this.onAt, this.count = 0});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget item(IconData i, String t, VoidCallback f, {bool main = false}) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: f,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: main ? cs.primary : cs.secondaryContainer,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(i, size: 22, color: main ? cs.onPrimary : cs.onSecondaryContainer),
                ),
                const SizedBox(height: 6),
                Text(t, maxLines: 1, style: const TextStyle(fontSize: 13)),
              ]),
            ),
          ),
        );
    return Material(
      color: cs.surfaceContainer,
      elevation: 6,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (count > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text('已选 $count 个视频', style: Theme.of(context).textTheme.labelMedium),
              ),
            Row(children: [
              item(Icons.thumb_up_alt_outlined, '点赞', () => onAct(JobKind.like)),
              item(Icons.monetization_on_outlined, '投币', () => onAct(JobKind.coin)),
              if (onAt != null) item(Icons.alternate_email, '@ 名单', onAt!),
              item(Icons.download, '下载', onDownload, main: true),
            ]),
          ]),
        ),
      ),
    );
  }
}

String agoText(int ts) {
  if (ts <= 0) return '';
  final s = DateTime.now().millisecondsSinceEpoch ~/ 1000 - ts;
  if (s < 3600) return '${(s ~/ 60).clamp(1, 59)} 分钟前';
  if (s < 86400) return '${s ~/ 3600} 小时前';
  if (s < 86400 * 30) return '${s ~/ 86400} 天前';
  final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

String playText(String p) {
  final n = int.tryParse(p);
  if (n == null) return p;
  if (n >= 10000) return '${(n / 10000).toStringAsFixed(1)}万';
  return '$n';
}

/// 下载内容的描述（设置里怎么配的）
String dlDesc(JobKind k) {
  final st = Store.I;
  final custom = st.dlDir.isNotEmpty;
  String where(String def) => custom ? '自定义目录' : def;
  return switch (k) {
    JobKind.video =>
      '${qnLabel(st.dlQn)} ${st.dlCodec.toUpperCase()} MP4，存到${where('Movies/${Batch.album}（相册能看到）')}',
    JobKind.mp3 =>
      '${st.mp3Kbps}kbps 44.1kHz 立体声，老 MP3 机也能放，存到${where('Music/${Batch.album}')}',
    JobKind.cover => '原图，存到${where('Pictures/${Batch.album}')}',
    JobKind.face => 'UP 头像原图，存到${where('Pictures/${Batch.album}')}',
    _ => '',
  };
}

/// 选要下载什么（可多选）。返回 null = 取消
Future<Set<JobKind>?> pickDlKinds(BuildContext context, {bool withFace = false}) {
  final kinds = [JobKind.video, JobKind.mp3, JobKind.cover, if (withFace) JobKind.face];
  final sel = <JobKind>{JobKind.video};
  return showModalBottomSheet<Set<JobKind>>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('下载哪些？（可多选）', style: Theme.of(ctx).textTheme.titleMedium),
          const SizedBox(height: 4),
          for (final k in kinds)
            CheckboxListTile(
              value: sel.contains(k),
              secondary: Icon(kindIcon(k)),
              title: Text(switch (k) {
                JobKind.video => '视频',
                JobKind.mp3 => 'MP3 音频',
                JobKind.cover => '视频封面',
                JobKind.face => 'UP 头像',
                _ => k.label,
              }),
              subtitle: Text(dlDesc(k), style: const TextStyle(fontSize: 12)),
              onChanged: (v) => set(() => v == true ? sel.add(k) : sel.remove(k)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: sel.isEmpty ? null : () => Navigator.pop(ctx, sel),
                child: Text('开始下载（${sel.length} 种）'),
              ),
            ),
          ),
        ]),
      ),
    ),
  );
}

IconData kindIcon(JobKind k) => switch (k) {
      JobKind.like => Icons.thumb_up_alt_outlined,
      JobKind.coin => Icons.monetization_on_outlined,
      JobKind.video => Icons.movie_outlined,
      JobKind.mp3 => Icons.music_note_outlined,
      JobKind.cover => Icons.image_outlined,
      JobKind.face => Icons.account_circle_outlined,
      JobKind.comment => Icons.alternate_email,
    };

/// 加入队列前确认一下；投币会先算清楚要花多少币
Future<bool> confirmBatch(BuildContext context, int count, Iterable<JobKind> kinds,
    {String extra = ''}) async {
  final st = Store.I;
  final ks = kinds.toList();
  final name = ks.map((k) => k.label).join(' + ');
  final lines = <String>[];
  final acts = ks.where((k) => !k.isDownload).toList();
  final dls = ks.where((k) => k.isDownload).toList();
  if (acts.isNotEmpty) {
    lines.add('共 $count 个视频，将逐个${acts.map((k) => k.label).join('、')}，每个间隔约 ${st.batchGapSec} 秒以上。');
  }
  if (ks.contains(JobKind.coin)) {
    final per = st.coinPerVideo >= 2 ? 2 : 1;
    lines.add('每个最多投 $per 个（转载自动降为 1），最多要花 ${count * per} 个硬币；'
        '硬币不够时剩下的会自动跳过。');
    if (st.coinReserve > 0) lines.add('会保留 ${st.coinReserve} 个硬币不动。');
    lines.add('手动批量投币不占「每天自动投币」的额度。');
  }
  if (dls.isNotEmpty) {
    lines.add('共 $count 个，同时下 ${st.dlConcurrency} 个：');
    for (final k in dls) {
      lines.add('· ${k.label}：${dlDesc(k)}');
    }
    if (dls.contains(JobKind.video) && st.dlQn > 80) {
      lines.add('（${qnLabel(st.dlQn)} 一般要大会员，不够格会自动降到能拿到的最高档）');
    }
    lines.add('切到后台 / 锁屏也会继续下（通知栏会挂一条进度）；中途被杀掉的话，下次打开在「任务」里点继续就能接着下。');
  }
  if (count > 50 && acts.isNotEmpty) {
    lines.add('\n数量比较多，B站 可能会风控；被拦时会自动暂停，过一阵再点继续就行。');
  }
  if (extra.isNotEmpty) lines.add(extra);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('批量$name'),
      content: SingleChildScrollView(child: Text(lines.join('\n'))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('开始')),
      ],
    ),
  );
  return ok == true;
}

/// 选视频 → 选下载内容 → 确认 → 入队。返回入队数，null = 取消
Future<int?> downloadFlow(BuildContext context, List<VideoItem> vs, {String extra = ''}) async {
  if (vs.isEmpty) return null;
  final kinds = await pickDlKinds(context);
  if (kinds == null || kinds.isEmpty || !context.mounted) return null;
  if (!await confirmBatch(context, vs.length, kinds, extra: extra)) return null;
  return Batch.I.addAll(vs, kinds);
}

void toast(BuildContext context, String s, {VoidCallback? goTasks}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(s),
    duration: const Duration(seconds: 2),
    action: goTasks == null ? null : SnackBarAction(label: '看进度', onPressed: goTasks),
  ));
}

// ---------------- 下载好的文件：打开 / 分享 / 删除 ----------------

String fileName(String path) => path.split('/').last;

String prettyPath(String path) => path.replaceFirst('/storage/emulated/0', '手机存储');

Future<void> openFile(BuildContext context, String path) async {
  final err = await Native.open(path);
  if (err != null && context.mounted) toast(context, err);
}

Future<void> shareFiles(BuildContext context, List<String> paths) async {
  if (paths.isEmpty) return;
  final err = await Native.share(paths);
  if (err != null && context.mounted) toast(context, err);
}

/// 确认后删除文件，返回是否删了
Future<bool> deleteFiles(BuildContext context, List<String> paths) async {
  if (paths.isEmpty) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('删除文件？'),
      content: Text(paths.length == 1
          ? '「${fileName(paths.first)}」会从手机里删掉，不能恢复。'
          : '这 ${paths.length} 个文件会从手机里删掉，不能恢复。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  if (ok != true) return false;
  final n = await Native.delete(paths);
  if (n > 0) await Store.I.removeDlByPaths(paths);
  if (context.mounted) {
    toast(context, n == paths.length ? '已删除' : '删掉 $n 个，${paths.length - n} 个删不掉（可能需要「所有文件访问」权限）');
  }
  return n > 0;
}

/// 长按 / 点「更多」弹出的文件菜单
Future<void> fileSheet(BuildContext context,
    {required String title, required List<String> paths, VoidCallback? onDeleted}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: ListView(shrinkWrap: true, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.titleMedium),
            ),
            if (paths.length == 1)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: const Icon(Icons.open_in_new),
                title: const Text('打开'),
                subtitle: const Text('用手机里的播放器 / 相册 / 音乐打开'),
                onTap: () {
                  Navigator.pop(ctx);
                  openFile(context, paths.first);
                },
              )
            else
              for (final p in paths)
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  leading: const Icon(Icons.play_circle_outline),
                  title: Text('打开 ${fileName(p)}', maxLines: 2, overflow: TextOverflow.ellipsis),
                  onTap: () {
                    Navigator.pop(ctx);
                    openFile(context, p);
                  },
                ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.share_outlined),
              title: Text(paths.length > 1 ? '分享全部 ${paths.length} 个文件' : '分享'),
              subtitle: const Text('发给微信 / QQ 好友、蓝牙、存到网盘等'),
              onTap: () {
                Navigator.pop(ctx);
                shareFiles(context, paths);
              },
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.copy_outlined),
              title: const Text('复制文件位置'),
              subtitle: Text(prettyPath(paths.first), maxLines: 2, overflow: TextOverflow.ellipsis),
              onTap: () {
                Navigator.pop(ctx);
                Clipboard.setData(ClipboardData(text: paths.join('\n')));
                toast(context, '已复制，可以在「文件管理」里按这个位置找');
              },
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: Icon(Icons.delete_outline, color: cs.error),
              title: Text('删除文件', style: TextStyle(color: cs.error)),
              onTap: () async {
                Navigator.pop(ctx);
                if (await deleteFiles(context, paths)) onDeleted?.call();
              },
            ),
            const SizedBox(height: 8),
          ]),
        ),
      );
    },
  );
}
