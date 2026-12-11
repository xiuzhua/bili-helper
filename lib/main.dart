import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'batch.dart';
import 'native.dart';
import 'pages/discover_tab.dart';
import 'pages/home_tab.dart';
import 'pages/login_page.dart';
import 'pages/settings_page.dart';
import 'pages/share_page.dart';
import 'pages/tasks_tab.dart';
import 'pages/ups_tab.dart';
import 'runner.dart';
import 'store.dart';
import 'ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Store.I.init();
  await BiliApi.I.init();
  await Batch.I.restore(); // 上次没下完的下载恢复成「已暂停」
  runApp(const BiliHelperApp());
}

class BiliHelperApp extends StatelessWidget {
  const BiliHelperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'B站小助手',
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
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
  NavStat? _stat;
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
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SharePage(text: text, myMid: _nav!.mid),
      ),
    );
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
        try {
          _stat = await BiliApi.I.navStat();
        } catch (_) {
          // 拿不到粉丝 / 关注数不影响别的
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
    final r = await Runner.runOnce(
      onProgress: (s) {
        if (mounted) setState(() => _status = s);
      },
    );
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

  // ======================= 界面 =======================

  @override
  Widget build(BuildContext context) {
    final logged = _nav?.isLogin == true;
    if (_loading && _nav == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!logged) {
      return Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
          child: _notLogged(context),
        ),
      );
    }

    void goTasks() => setState(() => _tab = _tasksTab);
    return Scaffold(
      extendBody: true, // 让内容从磨砂底栏后面透出来
      // 四个页面顶上都是深色渐变，状态栏用白字
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
        child: IndexedStack(
          index: _tab,
          children: [
            TabReveal(
              active: _tab == 0,
              child: HomeDashboard(
                nav: _nav!,
                stat: _stat,
                reward: _reward,
                status: _status,
                onRefresh: _refreshNav,
                onRun: _run,
                onSettings: _openSettings,
                onTab: (i) => setState(() => _tab = i),
                onLogs: () => setState(() {}),
              ),
            ),
            TabReveal(
              active: _tab == 1,
              child: UpsTab(myMid: _nav!.mid, onGoTasks: goTasks, onSettings: _openSettings),
            ),
            TabReveal(
              active: _tab == 2,
              child: DiscoverTab(myMid: _nav!.mid, onGoTasks: goTasks),
            ),
            TabReveal(active: _tab == 3, child: const TasksTab()),
          ],
        ),
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: Batch.I,
        builder: (context, _) => FloatingNav(
          index: _tab,
          onTap: (i) => setState(() => _tab = i),
          items: [
            const NavItem(Icons.space_dashboard_outlined, Icons.space_dashboard, '概览'),
            const NavItem(Icons.people_outline, Icons.people, 'UP 主'),
            const NavItem(Icons.explore_outlined, Icons.explore, '发现'),
            NavItem(Icons.receipt_long_outlined, Icons.receipt_long, '任务', badge: Batch.I.pending),
          ],
          actionIcon: Icons.search_rounded,
          actionTip: '搜视频',
          onAction: () {
            DiscoverTab.wantSearch.value++;
            setState(() => _tab = 2);
          },
        ),
      ),
    );
  }

  Widget _notLogged(BuildContext context) {
    return Backdrop(
      color: Pal.terracotta,
      height: 520,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FanStack(
                  width: 190,
                  height: 210,
                  front: Ticket(
                    axis: Axis.horizontal,
                    cut: 132,
                    radius: 24,
                    child: Column(
                      children: [
                        const SizedBox(height: 22),
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: Pal.terracotta,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: const Icon(
                            Icons.smart_display_rounded,
                            size: 38,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'B站小助手',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 26),
                        Text(
                          '点赞 · 投币 · 下载',
                          style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  '自动点赞投币 · 批量处理 · 视频下载\n建议用小号扫码登录',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    height: 1.6,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(230, 52),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('扫码登录', style: TextStyle(fontSize: 16)),
                  onPressed: () async {
                    final ok = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(builder: (_) => const LoginPage()),
                    );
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}
