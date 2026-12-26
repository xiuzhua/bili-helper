// v1.8：闪退后问一句、出错记录、留着的原件。
// 发送走系统自带的分享，发给谁由用户自己选；不点发送，什么都不会传出去。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../adapt.dart';
import '../api.dart' show friendly;
import '../catfood.dart';
import '../crash_watch.dart';
import '../devtools.dart';
import '../keep.dart';
import '../native.dart';
import '../plat.dart';
import '../store_file.dart';
import '../ui.dart';
import '../widgets.dart';

/// 把记录交给系统分享（电脑上是在文件夹里选中）
Future<void> sendTrouble(BuildContext context) async {
  try {
    final f = await exportFile(forAuthor: true);
    final err = await Native.share([f.path]);
    if (err != null && context.mounted) toast(context, err);
  } catch (e) {
    if (context.mounted) toast(context, '没发成：${friendly(e)}');
  }
}

/// 全文看一遍，能复制
Future<void> showTrouble(BuildContext context, String title, String body) =>
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: SelectableText(
              body,
              style: const TextStyle(fontSize: 12, height: 1.5),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: body));
              Navigator.pop(ctx);
            },
            child: const Text('复制'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );

/// 上次闪退过：问一次要不要把记录发给作者
Future<void> askCrash(BuildContext context) async {
  var never = false;
  final send = await showDialog<bool>(
    context: context,
    barrierDismissible: false, // 别一不小心点到旁边就没了
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          scrollable: true,
          icon: CatFood.on
              ? const CatSticker('oops', size: 88)
              : const Icon(Icons.healing_rounded),
          title: const Text('上次喵载突然关掉了'),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('要把出错记录发给作者吗？作者看了才知道是哪里坏了。'),
              const SizedBox(height: Sp.m),
              Text(
                '里面有：版本、${Plat.desktop ? '系统' : '手机型号'}、出错的位置、最近的操作日志（会带上视频标题）。'
                '登录信息和 Key 都打过码。\n\n'
                '点「发送」以后，自己选发到哪里，比如用 QQ 发给作者。不点，什么都不会传出去。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.6,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: Sp.s),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.visibility_outlined, size: 18),
                  label: const Text('先看看会发什么'),
                  onPressed: () async {
                    final s = await exportText(forAuthor: true);
                    if (ctx.mounted) await showTrouble(ctx, '会发出去的内容', s);
                  },
                ),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('以后别再问'),
                value: never,
                onChanged: (v) => set(() => never = v == true),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('不用了'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('发送'),
            ),
          ],
        );
      },
    ),
  );
  await CrashWatch.asked();
  if (never) await CrashWatch.setAsk(false);
  if (send == true && context.mounted) await sendTrouble(context);
}

/// 设置 → 帮助 → 出错记录
class TroublePage extends StatefulWidget {
  const TroublePage({super.key});
  @override
  State<TroublePage> createState() => _TroublePageState();
}

class _TroublePageState extends State<TroublePage> {
  List<String> _crashes = const [];
  List<File> _files = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await CrashLog.entries();
    final f = await StoreFile.files();
    if (mounted) {
      setState(() {
        _crashes = c;
        _files = f;
      });
    }
  }

  static String _time(DateTime t) {
    String two(int x) => '$x'.padLeft(2, '0');
    return '${t.month}月${t.day}日 ${two(t.hour)}:${two(t.minute)}';
  }

  /// 「[2026-12-24T08:00:00] v1.7.2 ×3」→「12月24日 08:00 · v1.7.2 ×3」
  static String _head(String s) {
    final m = RegExp(r'^\[([^\]]+)\]\s*(.*)$').firstMatch(s);
    final t = DateTime.tryParse(m?[1] ?? '');
    return t == null ? s : '${_time(t)} · ${m![2]}';
  }

  Future<void> _export(KeptItem k) async {
    try {
      final d = await getTemporaryDirectory();
      final f = File(
        '${d.path}/喵载原件_${k.label.replaceAll(RegExp(r'[^\w\u4e00-\u9fff]'), '')}_${k.at.millisecondsSinceEpoch}.json',
      );
      await f.writeAsString(k.raw);
      if (mounted) await shareFiles(context, [f.path]);
    } catch (e) {
      if (mounted) toast(context, '导出没成功：${friendly(e)}');
    }
  }

  Future<void> _kept(KeptItem k) async {
    final a = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('「${k.label}」的原件'),
        content: Text(
          '${_time(k.at)} 发现有内容读不出来，当时的原件一个字没动，留在这里（${bytesText(k.raw.length)}）。'
          '能读的部分喵载已经接着在用。\n\n'
          '${k.secret ? '里面有登录信息或 Key，不能导出。' : '想找回剩下的，可以导出来发给作者看。里面是你自己的记录，没有打码。'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'del'),
            child: const Text('删掉'),
          ),
          if (!k.secret)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'out'),
              child: const Text('导出'),
            ),
        ],
      ),
    );
    if (a == 'out') await _export(k);
    if (a == 'del' && await _sure('删掉这份原件？', '删了就找不回来了。')) {
      await Keep.remove(k.id);
      await _load();
    }
  }

  Future<bool> _sure(String title, String body) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('算了'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('删掉'),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final kept = Keep.all;
    return Scaffold(
      appBar: HueBar((z) => z.data, title: const Text('出错记录')),
      body: ListView(
        padding: padWide(
          context,
          const EdgeInsets.fromLTRB(Sp.page, Sp.s, Sp.page, Sp.xxl),
        ),
        children: [
          Text(
            Plat.words('喵载出错时会在这台手机里记一笔，不会自己传出去。登录信息和 Key 都打过码。'),
            style: Ty.sub(context),
          ),
          const SizedBox(height: Sp.m),
          MzGroup(
            children: [
              MzRow(
                icon: Icons.ios_share_rounded,
                hue: z.study,
                title: '发给作者',
                sub: '自己选发给谁。别贴到公开的地方',
                onTap: () => sendTrouble(context),
              ),
              MzRow(
                icon: Icons.visibility_outlined,
                hue: z.find,
                title: '看看会发什么',
                sub: '版本、机型、出错的位置、最近的操作日志',
                onTap: () async {
                  final s = await exportText(forAuthor: true);
                  if (context.mounted) await showTrouble(context, '会发出去的内容', s);
                },
              ),
              MzRow(
                icon: Icons.help_outline_rounded,
                hue: z.ai,
                title: '闪退后问我要不要发',
                sub: '下次打开时问一次',
                trailing: Switch(
                  value: CrashWatch.ask,
                  onChanged: (v) async {
                    await CrashWatch.setAsk(v);
                    if (mounted) setState(() {});
                  },
                ),
              ),
            ],
          ),
          if (kept.isNotEmpty || _files.isNotEmpty) ...[
            const MzSection('留着的原件', sub: '有内容读不出来的存档，没被盖掉'),
            MzGroup(
              children: [
                for (final k in kept)
                  MzRow(
                    icon: Icons.inventory_2_outlined,
                    hue: z.data,
                    title: k.label,
                    sub: '${_time(k.at)} · ${bytesText(k.raw.length)}',
                    onTap: () => _kept(k),
                  ),
                for (final f in _files)
                  MzRow(
                    icon: Icons.folder_zip_outlined,
                    hue: z.data,
                    title: '整个设置文件',
                    sub: '${_time(f.lastModifiedSync())} · 里面有登录信息，不能导出',
                    onTap: () async {
                      if (await _sure('删掉这份坏掉的设置文件？', '删了就找不回来了。')) {
                        await f.delete();
                        await _load();
                      }
                    },
                  ),
              ],
            ),
          ],
          MzSection(
            '最近出过的错',
            action: _crashes.isEmpty ? null : '清空',
            onAction: () async {
              await CrashLog.clear();
              await _load();
            },
          ),
          if (_crashes.isEmpty)
            MzCard(child: Text('还没有记到错误', style: Ty.sub(context)))
          else
            MzGroup(
              children: [
                for (final c in _crashes.take(10))
                  MzRow(
                    icon: Icons.bug_report_outlined,
                    hue: z.music,
                    title: c.split('\n').skip(1).firstOrNull ?? '出错了',
                    sub: _head(c.split('\n').first),
                    onTap: () => showTrouble(context, '出错记录', c),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
