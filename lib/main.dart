import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'batch.dart';
import 'logsafe.dart';
import 'native.dart';
import 'pages/at_lists_page.dart';
import 'pages/discover_tab.dart';
import 'pages/downloads_page.dart';
import 'pages/login_page.dart';
import 'pages/settings_page.dart';
import 'pages/share_page.dart';
import 'pages/tasks_tab.dart';
import 'pages/ups_tab.dart';
import 'runner.dart';
import 'store.dart';
import 'widgets.dart';

extension _OrElse on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.I.init();
  await BiliApi.I.init();
  await Batch.I.restore(); // 上次没下完的下载恢复成「已暂停」
  runApp(const BiliHelperApp());
}

class BiliHelperApp extends StatelessWidget {
  const BiliHelperApp({super.key});

  ThemeData _theme(Brightness b) {
    final base = ThemeData(colorSchemeSeed: biliPink, brightness: b, useMaterial3: true);
    return base.copyWith(
      cardTheme: base.cardTheme.copyWith(
        elevation: 0,
        color: base.colorScheme.surfaceContainerLow,
        margin: const EdgeInsets.only(bottom: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      appBarTheme: base.appBarTheme.copyWith(centerTitle: false, scrolledUnderElevation: 1),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'B站小助手',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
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
  int _tab = 0;
  Timer? _poll;
  int _pollMin = 0;
  bool _foreground = true;

  static const _tasksTab = 3;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _autoRunIfDue();
  }

  Future<void> _boot() async {
    await BiliApi.I.warmUp();
    await _refreshNav();
    _setupPoll();
    // 分享进来的链接：冷启动时取一次；App 开着时原生会直接推过来
    Native.listenShared(_openShare);
    final s = await Native.sharedText();
    if (s != null) _openShare(s);
    await _autoRunIfDue();
  }

  String? _pendingShare;

  void _openShare(String text) {
    if (!mounted) return;
    if (_nav?.isLogin != true) {
      _pendingShare = text; // 先登录，登录完再打开
      setState(() => _status = '先扫码登录，登录后会自动打开分享的链接');
      return;
    }
    Navigator.of(context).popUntil((r) => r.isFirst);
    Navigator.push(context,
        MaterialPageRoute(builder: (_) => SharePage(text: text, myMid: _nav!.mid)));
  }

  /// App 开着时按「定时巡检」间隔自动跑（安卓不允许普通 App 后台常驻，所以只在前台有效）
  void _setupPoll() {
    final m = Store.I.pollMin;
    if (m == _pollMin && (_poll != null || m <= 0)) return;
    _poll?.cancel();
    _poll = null;
    _pollMin = m;
    if (m <= 0) return;
    _poll = Timer.periodic(Duration(minutes: m), (_) {
      if (!_foreground || _nav?.isLogin != true || Store.I.selectedUps.isEmpty) return;
      _run();
    });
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

  Future<void> _openSettings() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsPage()));
    if (!mounted) return;
    setState(() {});
    _setupPoll();
    await _refreshNav(); // 设置里可能退出了登录
    if (_nav?.isLogin != true && mounted) setState(() => _tab = 0);
  }

  @override
  Widget build(BuildContext context) {
    final logged = _nav?.isLogin == true;
    if (_loading && _nav == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!logged) return Scaffold(body: SafeArea(child: _notLogged(context)));

    const titles = ['B站小助手', '关注的 UP', '发现', '任务'];
    void goTasks() => setState(() => _tab = _tasksTab);
    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_tab]),
        actions: [
          IconButton(
              tooltip: '设置', icon: const Icon(Icons.settings_outlined), onPressed: _openSettings),
        ],
      ),
      body: IndexedStack(index: _tab, children: [
        RefreshIndicator(
          onRefresh: _refreshNav,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: _home(context),
          ),
        ),
        UpsTab(myMid: _nav!.mid, onGoTasks: goTasks),
        DiscoverTab(myMid: _nav!.mid, onGoTasks: goTasks),
        const TasksTab(),
      ]),
      bottomNavigationBar: ListenableBuilder(
        listenable: Batch.I,
        builder: (context, _) {
          final pending = Batch.I.pending;
          Widget taskIcon(IconData i) => Badge(
                isLabelVisible: pending > 0,
                label: Text('$pending'),
                child: Icon(i),
              );
          return NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              const NavigationDestination(
                  icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: '首页'),
              const NavigationDestination(
                  icon: Icon(Icons.people_outline),
                  selectedIcon: Icon(Icons.people),
                  label: 'UP 主'),
              const NavigationDestination(
                  icon: Icon(Icons.explore_outlined),
                  selectedIcon: Icon(Icons.explore),
                  label: '发现'),
              NavigationDestination(
                icon: taskIcon(Icons.task_alt_outlined),
                selectedIcon: taskIcon(Icons.task_alt),
                label: '任务',
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _notLogged(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 112,
            height: 112,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: [biliPink, cs.tertiary]),
            ),
            child: const Icon(Icons.smart_display_rounded, size: 60, color: Colors.white),
          ),
          const SizedBox(height: 20),
          Text('B站小助手', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text('自动点赞投币 · 批量处理 · 视频下载\n建议用小号扫码登录',
              textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(height: 28),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(220, 48)),
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('扫码登录'),
            onPressed: () async {
              final ok = await Navigator.push<bool>(
                  context, MaterialPageRoute(builder: (_) => const LoginPage()));
              if (ok == true) {
                await _boot();
                final s = _pendingShare;
                _pendingShare = null;
                if (s != null) _openShare(s);
              }
            },
          ),
          if (_status.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(_status, textAlign: TextAlign.center),
            ),
        ]),
      ),
    );
  }

  Widget _chip(String label, bool ok) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: ok ? 0.30 : 0.14),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(ok ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 13, color: Colors.white),
          const SizedBox(width: 3),
          Text(label, style: const TextStyle(fontSize: 11, color: Colors.white)),
        ]),
      );

  Widget _accountCard(BuildContext context) {
    final nav = _nav!;
    final st = Store.I;
    final full = nav.level >= 6;
    final progress =
        full || nav.nextExp <= 0 ? 1.0 : (nav.curExp / nav.nextExp).clamp(0.0, 1.0);
    final r = _reward;
    const white = TextStyle(color: Colors.white);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          colors: [Color(0xFFFB7299), Color(0xFFFF9DB5)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.all(2),
            decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            child: Avatar(nav.face, r: 26),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(nav.uname,
                      overflow: TextOverflow.ellipsis,
                      style: white.copyWith(fontSize: 18, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration:
                      BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
                  child: Text('LV${nav.level}',
                      style: const TextStyle(
                          color: biliPink, fontSize: 11, fontWeight: FontWeight.bold)),
                ),
                if (nav.isVip) ...[
                  const SizedBox(width: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                        color: const Color(0xFFFFE08A), borderRadius: BorderRadius.circular(4)),
                    child: Text(nav.vipLabel.isEmpty ? '大会员' : nav.vipLabel,
                        style: const TextStyle(
                            color: Color(0xFF8A5A00), fontSize: 11, fontWeight: FontWeight.bold)),
                  ),
                ],
              ]),
              const SizedBox(height: 2),
              Text(
                  'UID ${nav.mid} · 最高可下 ${nav.isVip ? '4K / 杜比' : '1080P'}',
                  style: white.copyWith(fontSize: 12)),
            ]),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${nav.money}',
                style: white.copyWith(fontSize: 22, fontWeight: FontWeight.bold)),
            Text('硬币', style: white.copyWith(fontSize: 11)),
          ]),
        ]),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            color: Colors.white,
            backgroundColor: Colors.white.withValues(alpha: 0.3),
          ),
        ),
        const SizedBox(height: 4),
        Row(children: [
          Text(full ? '经验 ${nav.curExp}（满级）' : '经验 ${nav.curExp} / ${nav.nextExp}',
              style: white.copyWith(fontSize: 11)),
          const Spacer(),
          Text('今日自动投 ${st.coinsUsedToday}/${st.coinPerDay}',
              style: white.copyWith(fontSize: 11)),
        ]),
        if (r != null) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            _chip('登录', r.login),
            _chip('观看', r.watch),
            _chip('分享', r.share),
            _chip('投币 ${r.coinsExp}/50', r.coinsExp >= 50),
          ]),
        ],
      ]),
    );
  }

  Widget _statsCard(BuildContext context) {
    final st = Store.I;
    Widget cell(IconData icon, String n, String label) => Expanded(
          child: Column(children: [
            Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 4),
            Text(n, style: Theme.of(context).textTheme.titleMedium),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ]),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(children: [
          cell(Icons.thumb_up_alt_outlined, '${st.totalLikes}', '累计点赞'),
          cell(Icons.monetization_on_outlined, '${st.totalCoins}', '累计投币'),
          cell(Icons.download_outlined, '${st.totalDownloads}', '累计下载'),
          cell(Icons.radar, '${st.totalRuns}', '巡检次数'),
        ]),
      ),
    );
  }

  List<Widget> _home(BuildContext context) {
    final st = Store.I;
    final ups = st.selectedUps;
    final last = st.lastRunMs == 0
        ? '还没巡检过'
        : DateTime.fromMillisecondsSinceEpoch(st.lastRunMs).toString().substring(5, 16);
    final cs = Theme.of(context).colorScheme;
    final modes = [
      if (st.autoLike) '点赞',
      if (st.autoCoin) '投币 ×${st.coinPerVideo >= 2 ? 2 : 1}',
      if (st.dailyTask) '每日任务',
    ];
    Widget quick(IconData i, String t, VoidCallback f) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: f,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: cs.primaryContainer,
                  child: Icon(i, color: cs.onPrimaryContainer, size: 24),
                ),
                const SizedBox(height: 8),
                Text(t, style: const TextStyle(fontSize: 13)),
              ]),
            ),
          ),
        );
    return [
      _accountCard(context),
      _statsCard(context),
      Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Column(children: [
            Row(children: [
              quick(Icons.people_alt_outlined, 'UP 视频', () => setState(() => _tab = 1)),
              quick(Icons.auto_awesome, '推荐 / 搜索', () => setState(() => _tab = 2)),
              quick(Icons.alternate_email, '@ 名单', () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => AtListsPage(myMid: _nav!.mid)))),
            ]),
            Row(children: [
              quick(Icons.folder_special_outlined, '已下载', () => Navigator.push(
                  context, MaterialPageRoute(builder: (_) => const DownloadsPage()))),
              quick(Icons.task_alt, '任务进度', () => setState(() => _tab = _tasksTab)),
              quick(Icons.tune, '设置', _openSettings),
            ]),
          ]),
        ),
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.radar, color: cs.primary),
              const SizedBox(width: 8),
              Text('自动巡检', style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              Text(
                  [
                    if (st.autoGapMin > 0) '打开时 ${st.autoGapMin} 分钟',
                    if (st.pollMin > 0) '定时 ${st.pollMin} 分钟',
                  ].join(' · ').ifEmpty('自动已关'),
                  style: Theme.of(context).textTheme.bodySmall),
            ]),
            const SizedBox(height: 6),
            Text(
              ups.isEmpty
                  ? '还没选 UP，去「UP 主」页挑几个'
                  : '${ups.length} 位 UP · 每位最新 ${st.perUp} 个 · '
                      '${modes.isEmpty ? '什么都没开' : modes.join(' / ')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: Runner.running
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.play_arrow),
                label: Text(Runner.running ? '巡检中…' : '立即巡检'),
                onPressed: Runner.running || ups.isEmpty ? null : _run,
              ),
            ),
            const SizedBox(height: 6),
            Text('上次：$last${_status.isEmpty ? '' : '\n$_status'}',
                style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 8, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('日志', style: Theme.of(context).textTheme.titleSmall),
              const Spacer(),
              if (st.logs.isNotEmpty)
                TextButton.icon(
                  icon: const Icon(Icons.copy_all_outlined, size: 18),
                  label: const Text('复制'),
                  onPressed: () async {
                    // 写入时已打码；这里再过一遍，老版本留下的日志也安全
                    await Clipboard.setData(
                        ClipboardData(text: st.logs.map(redact).join('\n')));
                    if (context.mounted) toast(context, '已复制（Cookie / 令牌已打码，可以放心发给别人）');
                  },
                ),
              if (st.logs.isNotEmpty)
                TextButton.icon(
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: const Text('清空'),
                  onPressed: () async {
                    await st.clearLogs();
                    setState(() {});
                  },
                ),
            ]),
            if (st.logs.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text('暂无日志', style: Theme.of(context).textTheme.bodySmall),
              ),
            ...st.logs.take(80).map((l) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(l, style: const TextStyle(fontSize: 12, height: 1.35)),
                )),
          ]),
        ),
      ),
    ];
  }
}
