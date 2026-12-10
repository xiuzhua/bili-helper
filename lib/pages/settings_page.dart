import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api.dart';
import '../batch.dart';
import '../store.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final st = Store.I;

  Widget _stepper(String title, String sub, int value, int min, int max, void Function(int) set) {
    return ListTile(
      title: Text(title),
      subtitle: Text(sub),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            icon: const Icon(Icons.remove_circle_outline),
            onPressed: value > min ? () => setState(() => set(value - 1)) : null),
        SizedBox(
            width: 24,
            child: Text('$value',
                textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium)),
        IconButton(
            icon: const Icon(Icons.add_circle_outline),
            onPressed: value < max ? () => setState(() => set(value + 1)) : null),
      ]),
    );
  }

  /// 点一下弹出输入框，数字随便填
  Widget _numberTile(String title, String sub, int value, String unit, int max,
      void Function(int) set) {
    return ListTile(
      title: Text(title),
      subtitle: Text(sub),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('$value $unit', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(width: 4),
        const Icon(Icons.edit_outlined, size: 18),
      ]),
      onTap: () async {
        final v = await _askNumber(title, value, max);
        if (v != null) setState(() => set(v));
      },
    );
  }

  Future<int?> _askNumber(String title, int current, int max) {
    final ctl = TextEditingController(text: '$current');
    return showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(helperText: '0 ～ $max'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(ctl.text.trim());
              Navigator.pop(ctx, n?.clamp(0, max).toInt());
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Widget _section(String title, List<Widget> children) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: Text(title,
                style: TextStyle(
                    color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
          ),
          Card(margin: EdgeInsets.zero, child: Column(children: children)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    const qns = [80, 64, 32, 16];
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        _section('自动点赞 / 投币', [
          SwitchListTile(
            title: const Text('自动点赞'),
            value: st.autoLike,
            onChanged: (v) => setState(() => st.autoLike = v),
          ),
          SwitchListTile(
            title: const Text('自动投币'),
            subtitle: const Text('单个 UP 可在「选择 UP」里设为只点赞'),
            value: st.autoCoin,
            onChanged: (v) => setState(() => st.autoCoin = v),
          ),
          _numberTile('每天最多自动投币', '点一下随便填；硬币不够会自动停', st.coinPerDay, '个', 9999,
              (v) => st.coinPerDay = v),
          _stepper('每个视频投几个币', '原创最多 2，转载只能 1（自动降）', st.coinPerVideo, 1, 2,
              (v) => st.coinPerVideo = v),
          _numberTile('保留硬币', '账户至少留这么多个不投（批量投币也遵守）', st.coinReserve, '个', 9999,
              (v) => st.coinReserve = v),
        ]),
        _section('巡检', [
          _stepper('每位 UP 看最新几个', '1 = 只关照最新那一个', st.perUp, 1, 10, (v) => st.perUp = v),
          _stepper('每次最多处理几个', '越少越不容易被风控', st.maxPerRun, 1, 50,
              (v) => st.maxPerRun = v),
          _numberTile('自动巡检间隔', '打开 / 切回 App 时距上次超过这么久就自动跑；0 = 关',
              st.autoGapMin, '分钟', 1440, (v) => st.autoGapMin = v),
          SwitchListTile(
            title: const Text('自动做每日任务'),
            subtitle: const Text('巡检时顺手完成「观看」「分享」，各 +5 经验'),
            value: st.dailyTask,
            onChanged: (v) => setState(() => st.dailyTask = v),
          ),
        ]),
        _section('批量操作 / 下载', [
          _numberTile('批量操作间隔', '每个视频之间至少等几秒，太快容易被风控（建议 ≥3）', st.batchGapSec, '秒',
              120, (v) => st.batchGapSec = v),
          ListTile(
            title: const Text('下载清晰度'),
            subtitle: const Text('B站 不给这么高时自动降；1080P 需要登录'),
            trailing: DropdownButton<int>(
              value: qns.contains(st.dlQn) ? st.dlQn : 80,
              underline: const SizedBox(),
              items: [
                for (final q in qns) DropdownMenuItem(value: q, child: Text(Batch.qnLabel(q))),
              ],
              onChanged: (v) => setState(() => st.dlQn = v ?? 80),
            ),
          ),
        ]),
        _section('账号', [
          ListTile(
            leading: const Icon(Icons.logout, color: Colors.red),
            title: const Text('退出登录并清空数据', style: TextStyle(color: Colors.red)),
            onTap: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('确定退出？'),
                  content: const Text('会清掉登录状态、选好的 UP 和日志，累计统计保留。'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
                    FilledButton(
                        onPressed: () => Navigator.pop(ctx, true), child: const Text('退出')),
                  ],
                ),
              );
              if (ok != true) return;
              Batch.I.cancelAll();
              await BiliApi.I.logout();
              await st.clearAll();
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ]),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text('自用小工具 · 仅调用 B站 网页接口',
              textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
        ),
      ]),
    );
  }
}
