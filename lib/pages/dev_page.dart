import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../batch.dart';
import '../devtools.dart';
import '../gesture/gesture_ctl.dart';
import '../logsafe.dart';
import '../native.dart';
import '../plat.dart';
import '../store.dart';
import '../talk.dart';
import '../talk_cfg.dart';
import '../talk_host.dart';
import '../widgets.dart';
import '../adapt.dart';
import '../ui.dart';
import 'gesture_page.dart';
import 'watch_page.dart';

/// v1.2.0：开发者选项（设置 → 本机与账号 → 版本号点 7 次打开）
/// 只放排查问题用的东西：日志、崩溃记录、缓存。不能改接口地址之类会出事的东西。
class DevPage extends StatefulWidget {
  const DevPage({super.key});
  @override
  State<DevPage> createState() => _DevPageState();
}

class _DevPageState extends State<DevPage> {
  List<String> _crashes = const [];
  (int, int)? _size;
  bool _busy = false;

  bool get _dlActive =>
      Batch.I.jobs.any((j) => j.kind.isDownload && !j.finished);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await CrashLog.entries();
    final s = await CacheInfo.sizes();
    if (mounted) {
      setState(() {
        _crashes = c;
        _size = s;
      });
    }
  }

  Future<void> _share() async {
    final f = await exportFile();
    final err = await Native.share([f.path]);
    if (err != null && mounted) toast(context, err);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: await exportText()));
    if (mounted) toast(context, '已复制（登录信息已打码）');
  }

  Future<void> _clearCache() async {
    setState(() => _busy = true);
    final n = await CacheInfo.clear(keepParts: _dlActive);
    await _load();
    if (!mounted) return;
    setState(() => _busy = false);
    toast(context, '清掉了 ${bytesText(n)}${_dlActive ? '（有下载没完成，半成品留着）' : ''}');
  }

  void _show(String title, String body) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: SelectableText(
            body,
            style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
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
  }

  Widget _sec(String title, List<Widget> children) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                title,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
              ),
            ),
          Card(
            margin: EdgeInsets.zero,
            elevation: 0,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: cs.outlineVariant),
            ),
            child: Column(children: children),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final logs = Store.I.logs;
    final s = _size;
    final sub = Theme.of(context).textTheme.bodySmall;
    return Scaffold(
      appBar: HueBar((z) => z.data, title: const Text('开发者选项')),
      body: ListView(
        padding: padWide(context, const EdgeInsets.only(bottom: 24)),
        children: [
          const ListTile(
            dense: true,
            title: Text('排查问题用。导出 / 复制的内容会把 Cookie、签名、令牌这类登录信息换成 ***。'),
          ),
          _sec('试验中的功能', [
            ListTile(
              leading: const Icon(Icons.waving_hand_outlined),
              title: const Text('隔空手势'),
              subtitle: Text(
                GestureCtl.I.enabled
                    ? '开着：放歌、放视频时认手势'
                    : Plat.ios
                    ? '关着。对着摄像头比手势，暂停、切歌、调音量。还没在 iPhone 上试过'
                    : '关着。对着摄像头比手势，暂停、切歌、调音量',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute<void>(builder: (_) => const GesturePage()),
                );
                if (mounted) setState(() {});
              },
            ),
            if (TalkCtl.can)
              ListTile(
                key: const ValueKey('watchEntry'),
                leading: const Icon(Icons.remove_red_eye_outlined),
                title: const Text('自动看屏陪聊'),
                subtitle: Text(
                  TalkCfg.auto
                      ? '打开了：悬浮窗里点「自动看」就开始'
                      : '关着。每秒看一眼屏幕，画面变了 AI 自己接一句',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute<void>(builder: (_) => const WatchPage()),
                  );
                  if (mounted) setState(() {});
                },
              ),
          ]),
          _sec('日志', [
            ListTile(
              leading: const Icon(Icons.article_outlined),
              title: const Text('看日志'),
              subtitle: Text('最近 ${logs.length} 条操作日志'),
              onTap: () => _show('操作日志', logs.map(redact).join('\n')),
            ),
            ListTile(
              leading: const Icon(Icons.ios_share_rounded),
              title: const Text('导出日志文件'),
              subtitle: const Text('日志 + 崩溃记录，发给自己或者反馈问题时用'),
              onTap: _share,
            ),
            ListTile(
              leading: const Icon(Icons.copy_rounded),
              title: const Text('复制全部日志'),
              onTap: _copy,
            ),
          ]),
          _sec('崩溃记录', [
            if (_crashes.isEmpty)
              ListTile(
                leading: const Icon(Icons.check_circle_outline),
                title: const Text('没有崩溃记录'),
                subtitle: Text('App 出错没接住时会记在这里', style: sub),
              )
            else ...[
              for (final c in _crashes.take(10))
                ListTile(
                  leading: const Icon(Icons.bug_report_outlined),
                  title: Text(c.split('\n').first),
                  subtitle: Text(
                    c.split('\n').skip(1).take(2).join(' '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _show('崩溃记录', c),
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: Text('清空崩溃记录（${_crashes.length} 条）'),
                onTap: () async {
                  await CrashLog.clear();
                  await _load();
                },
              ),
            ],
          ]),
          _sec('缓存', [
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('清理缓存'),
              subtitle: Text(
                s == null
                    ? '计算中…'
                    : '临时文件 ${bytesText(s.$1)} · 没下完的半成品 ${bytesText(s.$2)}'
                          '${_dlActive ? '\n有下载没完成，半成品会留着' : ''}',
              ),
              trailing: _busy
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: _busy ? null : _clearCache,
            ),
          ]),
          _sec('', [
            ListTile(
              leading: const Icon(Icons.visibility_off_outlined),
              title: const Text('关闭开发者选项'),
              subtitle: const Text('想再打开：版本号再点 7 次'),
              onTap: () {
                // 开关跟着藏起来了，摄像头也要跟着停
                unawaited(GestureCtl.I.turn(false));
                unawaited(Talk.I.watch.stop('开发者选项关了，自动看也停了'));
                Store.I.devMode = false;
                if (Talk.I.on) Talk.I.refresh();
                Navigator.pop(context);
              },
            ),
          ]),
        ],
      ),
    );
  }
}
