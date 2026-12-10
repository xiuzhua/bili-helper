import 'package:flutter/material.dart';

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
  bool _loading = true;
  String _status = '';

  /// 距上次巡检超过这么久，打开 / 切回 App 时自动再巡检一次
  static const _autoGap = Duration(minutes: 20);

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
    } catch (e) {
      _status = '网络错误：$e';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _autoRunIfDue() async {
    if (_nav?.isLogin != true || Store.I.selectedUps.isEmpty) return;
    final gap = DateTime.now().millisecondsSinceEpoch - Store.I.lastRunMs;
    if (gap < _autoGap.inMilliseconds) return;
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

  List<Widget> _loggedIn(BuildContext context) {
    final st = Store.I;
    final ups = st.selectedUps;
    final last = st.lastRunMs == 0
        ? '还没巡检过'
        : DateTime.fromMillisecondsSinceEpoch(st.lastRunMs).toString().substring(5, 16);
    return [
      Card(
        child: ListTile(
          leading: const Icon(Icons.account_circle, size: 40),
          title: Text(_nav!.uname),
          subtitle: Text('硬币 ${_nav!.money}　今日已自动投 ${st.coinsUsedToday}/${st.coinPerDay}'),
        ),
      ),
      Card(
        child: ListTile(
          leading: const Icon(Icons.people),
          title: Text('关照的 UP：${ups.length} 位'),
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
      Text('日志', style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 4),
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
    if (Store.I.selectedUps.isEmpty && _nav?.isLogin != true) return;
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

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          SwitchListTile(
            title: const Text('自动点赞'),
            value: st.autoLike,
            onChanged: (v) => setState(() => st.autoLike = v),
          ),
          SwitchListTile(
            title: const Text('自动投币'),
            subtitle: const Text('每个视频最多投 1 个，硬币不够就跳过'),
            value: st.autoCoin,
            onChanged: (v) => setState(() => st.autoCoin = v),
          ),
          _stepper('每天最多投币', '小号每天登录只送 1 个币', st.coinPerDay, 0, 5,
              (v) => st.coinPerDay = v),
          _stepper('只看多少小时内的新视频', '单位：小时', st.withinHours, 6, 168,
              (v) => st.withinHours = v),
          _stepper('每次最多处理几个视频', '越少越不容易被风控', st.maxPerRun, 1, 20,
              (v) => st.maxPerRun = v),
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
