import 'package:flutter/material.dart';

import 'api.dart';
import 'batch.dart';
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

/// 加入队列前确认一下；投币会先算清楚要花多少币
Future<bool> confirmBatch(BuildContext context, int count, JobKind kind,
    {String extra = ''}) async {
  final st = Store.I;
  final lines = <String>['共 $count 个视频，将逐个${kind.label}，每个间隔约 ${st.batchGapSec} 秒以上。'];
  if (kind == JobKind.coin) {
    final per = st.coinPerVideo >= 2 ? 2 : 1;
    lines.add('每个最多投 $per 个（转载自动降为 1），最多要花 ${count * per} 个硬币；'
        '硬币不够时剩下的会自动跳过。');
    if (st.coinReserve > 0) lines.add('会保留 ${st.coinReserve} 个硬币不动。');
    lines.add('手动批量投币不占「每天自动投币」的额度。');
  }
  if (kind == JobKind.download) {
    lines.add('清晰度：${Batch.qnLabel(st.dlQn)}（B站 不给这么高时自动降），存到相册「B站小助手」。'
        '下载期间请别把 App 划掉。');
  }
  if (count > 50 && kind != JobKind.download) {
    lines.add('\n数量比较多，B站 可能会风控；被拦时会自动暂停，过一阵再点继续就行。');
  }
  if (extra.isNotEmpty) lines.add(extra);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('批量${kind.label}'),
      content: Text(lines.join('\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('算了')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('开始')),
      ],
    ),
  );
  return ok == true;
}
