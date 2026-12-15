// v1.3：局域网同步 / 接着看（手机和电脑之间），不经过任何服务器。
import 'package:flutter/material.dart';

import '../api.dart';
import '../backup.dart';
import '../lan_sync.dart';
import 'player_page.dart';

class LanPage extends StatefulWidget {
  const LanPage({super.key});

  @override
  State<LanPage> createState() => _LanPageState();
}

class _LanPageState extends State<LanPage> {
  final _tx = LanSender();
  List<String> _ips = const [];
  String _event = '';
  final _addr = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  LanPayload? _got;
  String _err = '';

  @override
  void initState() {
    super.initState();
    _tx.onEvent = (m) {
      if (mounted) setState(() => _event = m);
    };
  }

  @override
  void dispose() {
    _tx.stop();
    _addr.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    try {
      await _tx.start();
      _ips = await LanSender.localIps();
      _event = '';
    } catch (e) {
      _event = '开不了：$e';
    }
    if (mounted) setState(() {});
  }

  Future<void> _fetch() async {
    setState(() {
      _busy = true;
      _err = '';
      _got = null;
    });
    try {
      _got = await lanFetch(_addr.text, _code.text);
    } catch (e) {
      _err = e is FormatException ? e.message : '连不上：请确认两台在同一个 Wi-Fi，对方页面开着';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _applySettings() async {
    final g = _got;
    if (g == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('用对方的设置覆盖这台？'),
        content: const Text('和「从备份恢复」一样，会覆盖这台的设置；登录信息不会动。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('覆盖'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final n = await Backup.importText(g.backup);
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('恢复了 $n 项设置，重开 App 后全部生效')));
    }
  }

  void _continueWatch() {
    final h = _got?.handoff;
    if (h == null) return;
    final v = VideoItem(
      aid: (h['aid'] as num?)?.toInt() ?? 0,
      bvid: '${h['bvid'] ?? ''}',
      title: '${h['title'] ?? ''}',
      upMid: 0,
      upName: '${h['upName'] ?? ''}',
      pubTs: 0,
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerPage.online(
          v,
          cid: (h['cid'] as num?)?.toInt() ?? 0,
          start: (h['sec'] as num?)?.toInt() ?? 0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final h = _got?.handoff;
    return Scaffold(
      appBar: AppBar(title: const Text('局域网同步')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '两台设备连同一个 Wi-Fi。一台点「发送」，另一台输入它显示的地址和配对码。不经过任何服务器。',
            style: TextStyle(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          Text('发送（这台给别的设备）', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          if (!_tx.running)
            FilledButton.icon(
              onPressed: _send,
              icon: const Icon(Icons.wifi_tethering),
              label: const Text('开始发送'),
            )
          else ...[
            for (final ip in _ips)
              SelectableText(
                '地址：$ip:${_tx.port}',
                style: const TextStyle(fontSize: 18),
              ),
            if (_ips.isEmpty) const Text('没找到局域网地址，确认连着 Wi-Fi'),
            SelectableText(
              '配对码：${_tx.code}',
              style: const TextStyle(fontSize: 22, letterSpacing: 4),
            ),
            Text(
              '页面开着才能连，10 分钟后自动停',
              style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
            ),
            if (_event.isNotEmpty) Text(_event),
            TextButton(
              onPressed: () async {
                await _tx.stop();
                setState(() {});
              },
              child: const Text('停止'),
            ),
          ],
          const Divider(height: 32),
          Text('接收（从别的设备拿）', style: Theme.of(context).textTheme.titleSmall),
          TextField(
            controller: _addr,
            decoration: const InputDecoration(
              labelText: '对方地址，如 192.168.1.5:38917',
            ),
          ),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: const InputDecoration(labelText: '配对码'),
          ),
          FilledButton(
            onPressed: _busy ? null : _fetch,
            child: Text(_busy ? '连接中…' : '连接'),
          ),
          if (_err.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(_err)),
          if (_got != null) ...[
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.settings_backup_restore),
              title: const Text('用对方的设置'),
              subtitle: const Text('覆盖这台的设置，登录信息不动'),
              onTap: _applySettings,
            ),
            ListTile(
              leading: const Icon(Icons.play_circle_outline),
              title: Text(h == null ? '对方最近没在 App 里看视频' : '接着看：${h['title']}'),
              subtitle: h == null
                  ? null
                  : Text('从 ${(h['sec'] as num?)?.toInt() ?? 0} 秒开始'),
              enabled: h != null,
              onTap: _continueWatch,
            ),
          ],
        ],
      ),
    );
  }
}
