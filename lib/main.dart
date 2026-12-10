import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'pages/login_page.dart';
import 'pages/up_select_page.dart';
import 'runner.dart';
import 'store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.I.init();
  await BiliApi.I.init();
  runApp(const BiliHelperApp());
}

class BiliHelperApp extends StatelessWidget {
  const BiliHelperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'B站小助手',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFFFB7299), useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: const Color(0xFFFB7299),
          brightness: Brightness.dark,
          useMaterial3: true),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  NavInfo? _nav;
  DailyReward? _reward;
  bool _loading = true;
  String _status = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _autoRunIfDue();
  }

  Future<void> _boot() async {
    await BiliApi.I.warmUp();
    await _refreshNav();
    await _autoRunIfDue();
  }

  Future<void> _refreshNav() async {
    setState(() => _loading = true);
    try {
      _nav = await BiliApi.I.nav();
      if (_nav!.isLogin) {
        try {
          _reward = await BiliApi.I.dailyReward();
        } catch (_) {
          _reward = null;
        }
      }
    } catch (e) {
      _status = '网络错误：$e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _autoRunIfDue() async {
    if (_nav?.isLogin != true || Store.I.selectedUps.isEmpty) return;
    final gapMin = Store.I.autoGapMin;
    if (gapMin <= 0) return; // 0 = 关闭自动巡检
    final gap = DateTime.now().millisecondsSinceEpoch - Store.I.lastRunMs;
    if (gap < gapMin * 60000) return;
    await _run();
  }

  Future<void> _run() async {
    if (Runner.running) return;
    setState(() => _status = '巡检中…');
    final r = await Runner.runOnce(onProgress: (s) {
      if (mounted) setState(() => _status = s);
    });
    await _refreshNav();
    if (mounted) setState(() => _status = r);
  }

  @override
  Widget build(BuildContext context) {
    final logged = _nav?.isLogin == true;
    return Scaffold(
      appBar: AppBar(
        title: const Text('B站小助手'),
        actions: [
          if (logged)
            IconButton(
              tooltip: '设置',
              icon: const Icon(Icons.tune),
              onPressed: () => _openSettings(context),
            ),
        ],
      ),
      body: _loading && _nav == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refreshNav,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: logged ? _loggedIn(context) : _notLogged(context),
              ),
            ),
    );
  }

  List<Widget> _notLogged(BuildContext context) => [
        const SizedBox(height: 60),
        const Icon(Icons.qr_code_2, size: 96),
        const SizedBox(height: 16),
        const Text('还没登录，建议用小号扫码', textAlign: TextAlign.center),
        const SizedBox(height: 24),
        FilledButton.icon(
          icon: const Icon(Icons.login),
          label: const Text('扫码登录'),
          onPressed: () async {
            final ok = await Navigator.push<bool>(
                context, MaterialPageRoute(builder: (_) => const LoginPage()));
            if (ok == true) await _boot();
          },
        ),
        if (_status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(_status, textAlign: TextAlign.center),
          ),
      ];

  Widget _chip(String label, bool ok) => Chip(
        visualDensity: VisualDensity.compact,
        avatar: Icon(ok ? Icons.check_circle : Icons.radio_button_unchecked,
            size: 16, color: ok ? Colors.green : Colors.grey),
        label: Text(label, style: const TextStyle(fontSize: 12)),
      );

  Widget _accountCard(BuildContext context) {
    final nav = _nav!;
    final st = Store.I;
    final face = nav.face.replaceFirst('http:', 'https:');
    final full = nav.level >= 6;
    final progress = full || nav.nextExp <= 0 ? 1.0 : (nav.curExp / nav.nextExp).clamp(0.0, 1.0);
    final r = _reward;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(
              radius: 22,
              backgroundImage: face.isEmpty ? null : NetworkImage('$face@96w_96h.webp'),
              child: face.isEmpty ? const Icon(Icons.person) : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(
                      child: Text(nav.uname,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium)),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                        color: const Color(0xFFFB7299), borderRadius: BorderRadius.circular(4)),
                    child: Text('LV${nav.level}',
                        style: const TextStyle(color: Colors.white, fontSize: 11)),
                  ),
                ]),
                const SizedBox(height: 2),
                Text('硬币 ${nav.money}　今日已自动投 ${st.coinsUsedToday}/${st.coinPerDay}',
                    style: Theme.of(context).textTheme.bodySmall),
              ]),
            ),
          ]),
          const SizedBox(height: 10),
          LinearProgressIndicator(value: progress),
          const SizedBox(height: 4),
          Text(full ? '经验 ${nav.curExp}（已满级）' : '经验 ${nav.curExp} / ${nav.nextExp}',
              style: Theme.of(context).textTheme.bodySmall),
          if (r != null) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 4, children: [
              _chip('登录', r.login),
              _chip('观看', r.watch),
              _chip('分享', r.share),
              _chip('投币经验 ${r.coinsExp}/50', r.coinsExp >= 50),
            ]),
          ],
        ]),
      ),
    );
  }

  Widget _statsCard(BuildContext context) {
    final st = Store.I;
    Widget cell(String n, String label) => Expanded(
          child: Column(children: [
            Text(n, style: Theme.of(context).textTheme.titleLarge),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          cell('${st.totalLikes}', '累计点赞'),
          cell('${st.totalCoins}', '累计投币'),
          cell('${st.totalRuns}', '巡检次数'),
        ]),
      ),
    );
  }

  List<Widget> _loggedIn(BuildContext context) {
    final st = Store.I;
    final ups = st.selectedUps;
    final noCoin = st.noCoinMids;
    final last = st.lastRunMs == 0
        ? '还没巡检过'
        : DateTime.fromMillisecondsSinceEpoch(st.lastRunMs).toString().substring(5, 16);
    final noCoinCount = ups.where((u) => noCoin.contains(u.mid)).length;
    return [
      _accountCard(context),
      _statsCard(context),
      Card(
        child: ListTile(
          leading: const Icon(Icons.people),
          title: Text('关照的 UP：${ups.length} 位'
              '${noCoinCount > 0 ? '（$noCoinCount 位只点赞）' : ''}'),
          subtitle: Text(ups.isEmpty ? '点这里去选' : ups.map((u) => u.name).take(6).join('、')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            await Navigator.push(context,
                MaterialPageRoute(builder: (_) => UpSelectPage(myMid: _nav!.mid)));
            setState(() {});
          },
        ),
      ),
      const SizedBox(height: 8),
      FilledButton.icon(
        icon: Runner.running
            ? const SizedBox(
                width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.play_arrow),
        label: const Text('立即巡检'),
        onPressed: Runner.running ? null : _run,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text('上次巡检：$last　${_status.isEmpty ? '' : '\n$_status'}',
            style: Theme.of(context).textTheme.bodySmall),
      ),
      const Divider(),
      Row(children: [
        Text('日志', style: Theme.of(context).textTheme.titleSmall),
        const Spacer(),
        if (st.logs.isNotEmpty)
          TextButton.icon(
            icon: const Icon(Icons.delete_sweep, size: 18),
            label: const Text('清空'),
            onPressed: () async {
              await st.clearLogs();
              setState(() {});
            },
          ),
      ]),
      ...st.logs.take(80).map((l) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(l, style: const TextStyle(fontSize: 12)),
          )),
    ];
  }

  Future<void> _openSettings(BuildContext context) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => const _SettingsSheet(),
    );
    setState(() {});
    // 设置里可能点了退出登录
    await _refreshNav();
  }
}

class _SettingsSheet extends StatefulWidget {
  const _SettingsSheet();
  @override
  State<_SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<_SettingsSheet> {
  final st = Store.I;

  Widget _stepper(String title, String sub, int value, int min, int max, void Function(int) set) {
    return ListTile(
      title: Text(title),
      subtitle: Text(sub),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(
            icon: const Icon(Icons.remove),
            onPressed: value > min ? () => setState(() => set(value - 1)) : null),
        Text('$value'),
        IconButton(
            icon: const Icon(Icons.add),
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
        const Icon(Icons.edit, size: 18),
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
              Navigator.pop(ctx, n == null ? null : n.clamp(0, max));
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  Widget _header(String s) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(s,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _header('点赞 / 投币'),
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
          _numberTile('每天最多投币', '点一下随便填；硬币不够会自动停', st.coinPerDay, '个', 9999,
              (v) => st.coinPerDay = v),
          _stepper('每个视频投几个币', 'B站规定：原创最多 2，转载只能 1（自动降）', st.coinPerVideo, 1, 2,
              (v) => st.coinPerVideo = v),
          _numberTile('保留硬币', '账户至少留这么多个不投', st.coinReserve, '个', 9999,
              (v) => st.coinReserve = v),
          _header('巡检范围'),
          _stepper('每位 UP 看最新几个视频', '1 = 只关照最新那一个', st.perUp, 1, 10,
              (v) => st.perUp = v),
          _stepper('每次最多处理几个视频', '越少越不容易被风控', st.maxPerRun, 1, 50,
              (v) => st.maxPerRun = v),
          _numberTile('自动巡检间隔', '打开 / 切回 App 时距上次超过这么久就自动跑；0 = 关闭',
              st.autoGapMin, '分钟', 1440, (v) => st.autoGapMin = v),
          _header('每日经验'),
          SwitchListTile(
            title: const Text('自动做每日任务'),
            subtitle: const Text('巡检时顺手完成「观看」「分享」，各 +5 经验'),
            value: st.dailyTask,
            onChanged: (v) => setState(() => st.dailyTask = v),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.logout, color: Colors.red),
            title: const Text('退出登录并清空数据'),
            onTap: () async {
              await BiliApi.I.logout();
              await st.clearAll();
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ]),
      ),
    );
  }
}
