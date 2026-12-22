import 'dart:async';

import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ai.dart';
import 'memory.dart';
import 'sched.dart';
import 'tray.dart';
import 'accounts.dart';
import 'pages/player_page.dart';
import 'api.dart';
import 'app_font.dart';
import 'batch.dart';
import 'dl_recover.dart';
import 'pages/assist_page.dart';
import 'media.dart';
import 'music.dart';
import 'notebook.dart';
import 'devtools.dart';
import 'mcp.dart';
import 'native.dart';
import 'net_guard.dart';
import 'ai_more.dart';
import 'pages/ai_chat_page.dart';
import 'pages/ai_open.dart';
import 'pages/music_page.dart';
import 'pages/audio_page.dart';
import 'pages/discover_tab.dart';
import 'pages/downloads_page.dart';
import 'pages/home_tab.dart';
import 'pages/login_page.dart';
import 'pages/me_page.dart';
import 'pages/pgc_page.dart';
import 'pages/settings_page.dart';
import 'pages/share_page.dart';
import 'pages/tasks_tab.dart';
import 'pages/ups_tab.dart';
import 'pages/videos_page.dart';
import 'plat.dart';
import 'win.dart';
import 'runner.dart';
import 'login_watch.dart';
import 'store.dart';
import 'study_plan.dart';
import 'study_focus.dart';
import 'bedtime.dart';
import 'catfood.dart';
import 'sleep_timer.dart';
import 'pages/bedtime_page.dart';
import 'pages/focus_page.dart';
import 'pages/gaokao_page.dart';
import 'pages/guide_page.dart';
import 'pages/lesson_page.dart';
import 'pages/notebook_page.dart';
import 'pages/words_page.dart';
import 'pages/update_page.dart';
import 'subs.dart';
import 'theme_ctl.dart';
import 'share_parse.dart';
import 'ui.dart';
import 'whats_new.dart';
import 'widgets.dart';
import 'adapt.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Plat.desktop) await Win.initWindow(); // v1.4：电脑版窗口标题、大小
  if (Plat.desktop) await DeskTray.I.init(); // v1.3：托盘图标，关窗口缩到托盘
  CrashLog.install(); // v1.2.0：没接住的错误记下来（开发者选项里看）
  await Store.I.init();
  await WhatsNew.prepare(); // v1.7.2：要在别的代码写 Store 之前看是不是刚装好
  if (Plat.desktop) await DeskTray.I.init(); // v1.3：托盘图标，关窗口缩到托盘
  await ThemeCtl.I.load();
  await AppFont.load(); // v1.2.0：自选字体
  await AudioHub.initBackground(); // v1.2.0：后台听音频
  await BiliApi.I.init();
  await AiConfig.load();
  await AiAgent.I.load();
  AiMemory.I.load(); // v1.3：全局记忆
  AiAgent.I.memoryPrompt = AiMemory.I.prompt;
  AiAgent.I.onTurnDone = AiMemory.I.learn;
  AiMore.openPage = openAiPage; // v1.6：AI 的 open_page
  AiAgent.I.onPlay = (v, start) => appNav.currentState?.push(
    MaterialPageRoute(builder: (_) => PlayerPage.online(v, start: start)),
  );
  Mcp.load();
  await Mcp.loadSecrets();
  await Batch.I.restore(); // 上次没下完的下载恢复成「已暂停」
  runApp(const BiliHelperApp());
  // v1.4-C1：重装后第一次打开，已下载是空的就从下载目录悄悄找回记录（只做一次，不弹权限）
  unawaited(DlRecover.autoOnce());
  // v1.4-C3：今天有该复习的视频就发一条通知
  unawaited(Future.delayed(const Duration(seconds: 8), Review.remindOnce));
  // v1.7：换了一周，学习计划按上周没看完的 + 本地网课自动排一份（不联网；点进计划页会再读收藏夹）
  unawaited(StudyPlan.rollOver());
  AudioHub.onPlayed = (e) => unawaited(Music.I.played(Music.idOf(e)));
  unawaited(StudyFocus.I.resume()); // v1.5：上次没结束的专注接着算
}

/// v1.4.0：鼠标侧键「后退」= 返回上一页
final appNav = GlobalKey<NavigatorState>();

bool isBackButton(int buttons) => buttons & kBackMouseButton != 0;

class BiliHelperApp extends StatelessWidget {
  const BiliHelperApp({super.key});

  @override
  Widget build(BuildContext context) {
    final t = ThemeCtl.I;
    return ListenableBuilder(
      listenable: t,
      builder: (context, home) => MaterialApp(
        title: '喵载',
        navigatorKey: appNav,
        builder: (context, child) => Listener(
          onPointerDown: (e) {
            if (isBackButton(e.buttons)) appNav.currentState?.maybePop();
          },
          child: SideInset(child: child ?? const SizedBox.shrink()),
        ),
        debugShowCheckedModeBanner: false,
        theme: t.theme(Brightness.light),
        darkTheme: t.theme(Brightness.dark),
        themeMode: t.prefs.mode,
        home: home,
      ),
      child: const HomePage(),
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
  Timer? _subsTimer; // v1.4.0：App 开着时每半小时看看订阅到点没
  int _pollMin = 0;
  bool _foreground = true;

  static const _tasksTab = 3;

  /// v1.4：没登录也能进（游客模式）。登录才能用的功能会自己提示要登录
  bool get _inside => _nav?.isLogin == true || Store.I.flag('guestOk');
  bool get _guest => _nav?.isLogin != true;

  /// v1.4 电脑版：窗口够宽时侧栏常驻（像 Claude 电脑端），可以收起
  bool _wide = false;
  bool _sideOpen = true;

  void _closeDrawer() {
    if (!_wide) Navigator.pop(context);
  }

  Future<void> _login() async {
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
  }

  /// 主页是不是 AI 对话模式（没配好模型就当普通模式）
  bool get _ai => Store.I.aiMode && AiConfig.current.ready;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    StudyFocus.I.addListener(_onFocus); // v1.5：专注模式开关时主页换样子
    StudyFocus.I.onTimeUp = () {
      final c = appNav.currentContext;
      if (_foreground && c != null && c.mounted) {
        toast(c, '专注时间到啦，休息一下吧 (ﾉ>ω<)ﾉ');
      } else {
        Native.notifyResult('专注时间到啦', '休息一下，喝口水、看看远处');
      }
    };
    // v1.5：用流量时「先问我」
    NetGuard.I.onAsk = _askCellular;
    NetGuard.I.start();
    _boot();
  }

  Future<bool> _askCellular() async {
    final c = appNav.currentContext;
    if (!_foreground || c == null || !c.mounted) {
      await Native.notifyResult('下载先停了', '换到手机流量了，打开喵载选要不要继续用流量下');
      // 回到前台再问
      while (!_foreground) {
        await Future.delayed(const Duration(seconds: 2));
        if (!mounted) return false;
      }
    }
    final c2 = appNav.currentContext;
    if (c2 == null || !c2.mounted) return false;
    final ok = await showDialog<bool>(
      context: c2,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        icon: const Icon(Icons.signal_cellular_alt_rounded),
        title: const Text('现在用的是手机流量'),
        content: const Text('下载先停下了，半成品都留着。要继续用流量下，还是等连上 Wi-Fi 自动接着下？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('等 Wi-Fi'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('用流量下'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  bool _focusWas = StudyFocus.I.on;
  void _onFocus() {
    if (!mounted) return;
    final on = StudyFocus.I.on;
    if (on != _focusWas) {
      _focusWas = on;
      if (on && _tab == 1 && StudyFocus.I.upsHidden) _tab = 0;
      setState(() {});
    }
  }

  /// v1.5：每分钟看一眼该不该提醒睡觉
  Future<void> _bedCheck() async {
    final a = await Bedtime.check(DateTime.now(), foreground: _foreground);
    if (a == BedAction.none) return;
    // 在听歌、又没开定时：顺手开一个，慢慢停掉
    final m = Bedtime.autoSleepMin;
    if (m > 0 &&
        AudioHub.I.active &&
        AudioHub.I.player.playing &&
        !SleepTimer.I.active) {
      SleepTimer.I.startTimer(
        Duration(minutes: m),
        fade: Duration(seconds: Bedtime.fadeSec),
      );
    }
    final tail = m > 0 && SleepTimer.I.active
        ? '（歌会在 ${SleepTimer.I.label.replaceAll(' 后停', '')} 后慢慢停掉）'
        : '';
    if (a == BedAction.dialog) {
      final c = appNav.currentContext;
      if (c != null && c.mounted) await showBedtimeDialog(c);
    } else {
      await Native.notifyResult(Bedtime.title, Bedtime.body(Bedtime.at) + tail);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _schedTimer?.cancel();
    _subsTimer?.cancel();
    StudyFocus.I.removeListener(_onFocus);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && !_introHold) {
      _autoRunIfDue();
      _checkClipboard();
      if (_nav?.isLogin == true) {
        LoginWatch.I.check(); // v1.4.0：隔 6 小时以上才真查
        SubWatch.I.checkIfDue();
      }
    }
  }

  // ---------------- 剪贴板识别（v1.2.0） ----------------
  bool _clipBusy = false;

  /// 打开 / 切回 App 时看一眼剪贴板：有没问过的 B站 链接就问要不要解析
  Future<void> _checkClipboard() async {
    if (!Store.I.clipDetect || _clipBusy || !mounted || !_inside) return;
    _clipBusy = true;
    try {
      // 安卓 10+ 要等窗口拿到焦点才读得到剪贴板
      await Future.delayed(const Duration(milliseconds: 500));
      if (!mounted || !_foreground) return;
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      final key = clipKey(text);
      if (key.isEmpty || key == Store.I.clipSeen) return;
      Store.I.clipSeen = key;
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: const Text('剪贴板里有 B站 链接'),
          content: Text('「${clipPreview(text)}」\n\n要打开看看、下载吗？'),
          actions: [
            TextButton(
              onPressed: () {
                Store.I.clipDetect = false;
                Navigator.pop(ctx, false);
              },
              child: const Text('别再问'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('不用'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('解析'),
            ),
          ],
        ),
      );
      if (ok == true && mounted) _openShare(text);
    } catch (_) {
      // 读不到剪贴板就算了
    } finally {
      _clipBusy = false;
    }
  }

  // ---------------- 新手教程 / 更新公告（v1.7.2） ----------------
  /// 教程或公告还没看完：剪贴板、巡检这些弹窗先等着
  bool _introHold = WhatsNew.pending != Intro.none;
  bool _introOpen = false;
  bool _introCut = false; // 看到一半被分享进来的链接关掉了，下次再给看

  Future<void> _intro() async {
    final what = WhatsNew.pending;
    if (what == Intro.none || _introOpen || _pendingShare != null) return;
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    _introOpen = true;
    _introCut = false;
    var guide = what == Intro.guide;
    if (!guide) guide = await showWhatsNew(context);
    if (guide && mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const GuidePage()),
      );
    }
    _introOpen = false;
    if (!_introCut) await WhatsNew.done(what);
  }

  Future<void> _boot() async {
    appReboot = () {
      _boot();
      if (mounted) setState(() {});
    };
    await BiliApi.I.warmUp();
    await _refreshNav();
    _setupPoll();
    AiAgent.I.onSettingsChanged = () {
      _setupPoll();
      if (mounted) setState(() {});
    };
    // 分享进来的链接：冷启动时取一次；App 开着时原生会直接推过来
    Native.listenShared(_openShare);
    final s = await Native.sharedText();
    if (s != null) {
      _openShare(s); // 先办正事，教程 / 公告留到下次打开
      _introHold = false;
    } else {
      await _intro(); // 看完再问剪贴板、巡检、检查更新，不叠着弹
      _introHold = false;
      if (!mounted) return;
      _checkClipboard();
    }
    await _autoRunIfDue();
    if (_nav?.isLogin == true) {
      LoginWatch.I.check();
      SubWatch.I.checkIfDue();
    }
    // v1.5：一天一次悄悄看有没有新版（走镜像），有才弹
    unawaited(
      Future.delayed(const Duration(seconds: 6), () {
        final c = appNav.currentContext;
        if (c != null && c.mounted && _foreground) return autoCheckUpdate(c);
      }),
    );
    _subsTimer ??= Timer.periodic(const Duration(minutes: 30), (_) {
      if (_foreground && _nav?.isLogin == true) SubWatch.I.checkIfDue();
    });
  }

  String? _pendingShare;

  void _openShare(String text) {
    if (!mounted) return;
    final key = clipKey(text);
    if (key.isNotEmpty) Store.I.clipSeen = key; // 已经打开过了，剪贴板里同样的链接就不再问

    if (!_inside) {
      _pendingShare = text; // 先登录，登录完再打开
      setState(() => _status = '先扫码登录（或点「先不登录」），之后会自动打开分享的链接');
      return;
    }
    if (_introOpen) _introCut = true;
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
    // v1.3：按时刻定时（每分钟看一眼到点没）
    _schedTimer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      _schedIfDue();
      // v1.5：专注时不推关注摘要
      if (_foreground && _nav?.isLogin == true && !StudyFocus.I.on) {
        digestIfDue();
      }
      _bedCheck();
    });
    final m = Store.I.pollMin;
    if (m == _pollMin && (_poll != null || m <= 0)) return;
    _poll?.cancel();
    _poll = null;
    _pollMin = m;
    if (m <= 0) return;
    _poll = Timer.periodic(Duration(minutes: m), (_) {
      if (_introHold) return;
      if (!_foreground || _nav?.isLogin != true || Store.I.selectedUps.isEmpty)
        return;
      _run();
    });
  }

  Future<void> _refreshNav() async {
    setState(() => _loading = true);
    try {
      _nav = await BiliApi.I.nav();
      AiAgent.I
        ..userName = _nav!.uname
        ..userMid = _nav!.mid;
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

  Timer? _schedTimer;

  /// v1.3：到了设定的时刻就巡检一次（当天只跑一次；错过了就等下次打开 App 补上）
  Future<void> _schedIfDue() async {
    if (_introHold) return;
    if (!_foreground || _nav?.isLogin != true || Store.I.selectedUps.isEmpty)
      return;
    final now = DateTime.now();
    if (!PatrolSchedule.load().due(now, Store.I.str('pollAtLast', ''))) return;
    await Store.I.setStr('pollAtLast', PatrolSchedule.dayKey(now));
    await _run();
  }

  Future<void> _autoRunIfDue() async {
    await _schedIfDue();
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
      confirm: _confirmPatrol,
    );
    await _refreshNav();
    if (mounted) setState(() => _status = r);
  }

  /// v1.4：巡检先列清单，你点「同意」才点赞 / 投币
  Future<bool> _confirmPatrol(List<String> plan) async {
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('巡检找到 ${plan.length} 个视频要处理'),
        content: SizedBox(
          width: 460,
          child: ListView(
            shrinkWrap: true,
            children: [
              for (final l in plan)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Text(l),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('这次不要'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('同意'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _openSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SettingsPage()),
    );
    if (!mounted) return;
    setState(() {});
    _setupPoll();
    await _refreshNav(); // 设置里可能退出了登录
    if (_nav?.isLogin != true && mounted) setState(() => _tab = 0);
  }

  /// 不登录先进去看看；以后打开也直接进
  Future<void> _enterGuest() async {
    await Store.I.setFlag('guestOk', true);
    if (_nav == null) await _refreshNav(); // 刚才没连上网就再试一次
    if (!mounted) return;
    setState(() {});
    final s = _pendingShare;
    _pendingShare = null;
    if (s != null) _openShare(s);
  }

  // ======================= 界面 =======================

  @override
  Widget build(BuildContext context) {
    final logged = _nav?.isLogin == true;
    if (_loading && _nav == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_nav == null || (!logged && !_inside)) {
      return Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayOf(context),
          child: _notLogged(context),
        ),
      );
    }

    void goTasks() => setState(() => _tab = _tasksTab);
    // v1.4 电脑版：窗口宽于 900 时按 Claude 电脑端排：左边常驻侧栏（对话 + 功能），右边内容
    // v1.3：按宽度排版，平板 / 折叠屏横着也用左边常驻导航
    _wide = wideLayout(
      MediaQuery.sizeOf(context),
      desktop: Plat.desktop,
    );
    final page = _mainScaffold(context, goTasks);
    if (!_wide) return page;
    return Scaffold(
      body: Row(
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            child: SizedBox(
              width: _sideOpen ? 288 : 0,
              child: _sideOpen
                  ? ListenableBuilder(
                      listenable: AiAgent.I,
                      builder: (c, _) => _drawer(c),
                    )
                  : null,
            ),
          ),
          if (_sideOpen) VerticalDivider(width: 1, color: glassEdge(context)),
          Expanded(child: page),
        ],
      ),
    );
  }

  Widget _mainScaffold(BuildContext context, VoidCallback goTasks) {
    // Claude 手机端排布：顶栏（汉堡菜单 + 居中衬线标题）+ 左侧抽屉 + 底部圆角输入框
    return Scaffold(
      extendBody: true,
      drawer: _wide
          ? null
          : ListenableBuilder(
              listenable: AiAgent.I,
              builder: (c, _) => _drawer(c),
            ),
      appBar: AppBar(
        systemOverlayStyle: overlayOf(context),
        automaticallyImplyLeading: false,
        leading: _wide
            ? IconButton(
                tooltip: _sideOpen ? '收起侧栏' : '展开侧栏',
                icon: const Icon(Icons.view_sidebar_outlined),
                onPressed: () => setState(() => _sideOpen = !_sideOpen),
              )
            : Builder(
                builder: (c) => IconButton(
                  tooltip: '菜单',
                  icon: const Icon(Icons.menu_rounded),
                  onPressed: () => Scaffold.of(c).openDrawer(),
                ),
              ),
        // 主页标题点一下切换 普通 / AI 模式（其它页自己有大标题）
        title: _tab == 0 ? _modeTitle(context) : null,
        actions: [
          if (_guest)
            TextButton.icon(
              onPressed: _login,
              icon: const Icon(Icons.qr_code_scanner, size: 18),
              label: const Text('登录'),
            ),
          if (_tab == 0 && _ai)
            IconButton(
              tooltip: '新对话',
              icon: const Icon(Icons.edit_square),
              onPressed: AiAgent.I.newChat,
            ),
          ListenableBuilder(
            listenable: Batch.I,
            builder: (context, _) => IconButton(
              tooltip: '任务',
              onPressed: goTasks,
              icon: Badge(
                isLabelVisible: Batch.I.pending > 0,
                label: Text('${Batch.I.pending}'),
                child: const Icon(Icons.receipt_long_outlined),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: [
          TabReveal(
            active: _tab == 0,
            child: _ai
                ? AiChatView(
                    uname: _nav!.uname,
                    onSettings: _openAiSettings,
                    onPlus: () => _plusMenu(context),
                    onMode: () => _pickMode(context),
                  )
                : StudyFocus.I.on
                ? FocusHome(
                    myMid: _nav!.mid,
                    onSearch: () {
                      setState(() => _tab = 2);
                      DiscoverTab.wantSearch.value++;
                    },
                  )
                : HomeDashboard(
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
            child: StudyFocus.I.upsHidden
                ? _focusHidden(context, 'UP 主和动态')
                : UpsTab(
                    myMid: _nav!.mid,
                    onGoTasks: goTasks,
                    onSettings: _openSettings,
                  ),
          ),
          TabReveal(
            active: _tab == 2,
            child: DiscoverTab(myMid: _nav!.mid, onGoTasks: goTasks),
          ),
          TabReveal(active: _tab == 3, child: const TasksTab()),
        ],
      ),
      // 输入框只在概览页出现（Claude 首页那样）；别的页有自己的底部操作栏
      // AI 模式的输入框在对话页里面
      bottomNavigationBar: _tab == 0 && !_ai
          ? Composer(
              onSubmit: _composerSubmit,
              onPlus: () => _plusMenu(context),
              tag: '普通模式',
              onTag: () => _pickMode(context),
            )
          : null,
    );
  }

  /// v1.5：专注模式藏起来的页面
  Widget _focusHidden(BuildContext context, String what) {
    final cs = Theme.of(context).colorScheme;
    return SafeArea(
      child: CenterScroll(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (CatFood.on)
                const CatSticker('read', size: 96)
              else
                Icon(
                  Icons.center_focus_strong_rounded,
                  size: 48,
                  color: cs.primary,
                ),
              const SizedBox(height: 12),
              Text(
                '专注中，$what先藏起来了',
                style: serifStyle(18, color: cs.onSurface),
              ),
              const SizedBox(height: 6),
              Text('学完再来看喵～', style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: () => setState(() => _tab = 0),
                child: const Text('回到学习页'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// v1.5：开始 / 结束专注
  Future<void> _toggleFocus() async {
    if (StudyFocus.I.on) {
      await stopFocus(context);
      return;
    }
    if (await showFocusStart(context) && mounted) {
      setState(() {
        Store.I.aiMode = false; // 主页换成学习页
        _tab = 0;
      });
    }
  }

  /// 输入框发送：认出 B站 链接 / BV 号就打开分享页，否则当关键词去「发现」搜
  void _composerSubmit(String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    if (parseShare(t).isNotEmpty || pgcIdsOf(t) != null) {
      _openShare(t);
      return;
    }
    setState(() => _tab = 2);
    DiscoverTab.searchText.value = '';
    DiscoverTab.searchText.value = t;
  }

  Widget _modeTitle(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _pickMode(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: ListenableBuilder(
          listenable: AiAgent.I,
          builder: (context, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  _ai ? (AiAgent.I.cur?.title ?? 'AI 助手') : '喵载',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(
                Icons.expand_more_rounded,
                size: 20,
                color: cs.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openAiSettings() async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const AiSettingsPage()),
    );
    if (ok == true && AiConfig.current.ready) Store.I.aiMode = true;
    if (mounted) setState(() {});
  }

  /// 切换主页模式：普通（原来的概览）/ AI 对话
  Future<void> _pickMode(BuildContext context) async {
    final cs = Theme.of(context).colorScheme;
    final ready = AiConfig.current.ready;
    Widget opt(IconData i, String t, String sub, bool on, VoidCallback tap) =>
        ListTile(
          leading: Icon(i, color: on ? cs.primary : null),
          title: Text(t),
          subtitle: Text(sub),
          trailing: on ? Icon(Icons.check_rounded, color: cs.primary) : null,
          onTap: tap,
        );
    await showModalBottomSheet<void>(
      isScrollControlled: true,
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('主页模式', style: serifStyle(20, color: cs.onSurface)),
              const SizedBox(height: 6),
              opt(
                Icons.space_dashboard_outlined,
                '普通模式',
                '概览 + 搜索框，和以前一样',
                !_ai,
                () {
                  Navigator.pop(ctx);
                  setState(() => Store.I.aiMode = false);
                },
              ),
              opt(
                Icons.auto_awesome_outlined,
                'AI 模式',
                ready ? '对话操控：${AiConfig.current.label}' : '还没配置模型，点这里去填 API',
                _ai,
                () {
                  Navigator.pop(ctx);
                  if (!ready) {
                    _openAiSettings();
                  } else {
                    setState(() => Store.I.aiMode = true);
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.tune_rounded),
                title: const Text('AI 模型设置'),
                subtitle: const Text(
                  'OpenAI 兼容 / Azure OpenAI / Anthropic，自定义地址和 Key',
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _openAiSettings();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  /// 输入框左边的「+」
  Future<void> _plusMenu(BuildContext context) async {
    final pick = await showModalBottomSheet<String>(
      isScrollControlled: true,
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_ai)
                ListTile(
                  leading: const Icon(Icons.edit_square),
                  title: const Text('新对话'),
                  onTap: () => Navigator.pop(ctx, 'new'),
                ),
              ListTile(
                leading: const Icon(Icons.search_rounded),
                title: const Text('搜视频'),
                onTap: () => Navigator.pop(ctx, 'search'),
              ),
              ListTile(
                leading: const Icon(Icons.people_outline),
                title: const Text('UP 主（批量处理 / 动态原图）'),
                onTap: () => Navigator.pop(ctx, 'ups'),
              ),
              ListTile(
                leading: const Icon(Icons.folder_special_outlined),
                title: const Text('已下载'),
                onTap: () => Navigator.pop(ctx, 'dl'),
              ),
              ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: const Text('AI 工具箱（调研、搜下过的、关注摘要）'),
                onTap: () => Navigator.pop(ctx, 'assist'),
              ),
              ListTile(
                leading: const Icon(Icons.center_focus_strong_rounded),
                title: Text(StudyFocus.I.on ? '结束专注' : '开始专注（只留网课）'),
                onTap: () => Navigator.pop(ctx, 'focus'),
              ),
              ListTile(
                leading: const Icon(Icons.swap_horiz_rounded),
                title: Text(_ai ? '切回普通模式' : '切到 AI 模式'),
                onTap: () => Navigator.pop(ctx, 'mode'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'new':
        AiAgent.I.newChat();
      case 'search':
        setState(() => _tab = 2);
        DiscoverTab.wantSearch.value++;
      case 'ups':
        setState(() => _tab = 1);
      case 'assist':
        openAssist(context);
      case 'focus':
        await _toggleFocus();
      case 'dl':
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const DownloadsPage()),
        );
      case 'mode':
        if (_ai) {
          setState(() => Store.I.aiMode = false);
        } else if (AiConfig.current.ready) {
          setState(() => Store.I.aiMode = true);
        } else {
          _openAiSettings();
        }
    }
  }

  Future<void> _delChat(AiChat c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('删除这个对话？'),
        content: Text(c.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await AiAgent.I.remove(c);
      if (mounted) setState(() {});
    }
  }

  /// AI 模式下主页被对话占了：概览单独开一页（数据和普通模式同一份）
  Widget _overviewPage() => Scaffold(
    appBar: AppBar(title: const Text('概览')),
    body: StatefulBuilder(
      builder: (context, set) => HomeDashboard(
        nav: _nav!,
        stat: _stat,
        reward: _reward,
        status: _status,
        onRefresh: () async {
          await _refreshNav();
          set(() {});
        },
        onRun: _run,
        onSettings: _openSettings,
        onTab: (i) {
          Navigator.pop(context);
          setState(() => _tab = i);
        },
        onLogs: () => set(() {}),
      ),
    ),
  );

  void _go(int tab) {
    _closeDrawer(); // 先收起抽屉
    setState(() => _tab = tab);
  }

  void _push(Widget page) {
    _closeDrawer();
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  Widget _drawer(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final nav = _nav!;
    final ups = Store.I.selectedUps;
    Widget item(
      IconData icon,
      String label,
      VoidCallback onTap, {
      bool on = false,
      int badge = 0,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        child: Material(
          color: on ? cs.secondaryContainer : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 21,
                    color: on ? cs.onSurface : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, color: cs.onSurface),
                    ),
                  ),
                  if (badge > 0) Badge(label: Text('$badge')),
                ],
              ),
            ),
          ),
        ),
      );
    }

    // 可折叠的分组标题（小三角），折叠状态记在本地
    Widget group(String key, String t, {Widget? trailing}) {
      final open = !Store.I.flag('fold_$key');
      return InkWell(
        onTap: () => setState(() => Store.I.setFlag('fold_$key', open)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 16, 6),
          child: Row(
            children: [
              AnimatedRotation(
                turns: open ? 0.25 : 0,
                duration: const Duration(milliseconds: 160),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 16,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  t,
                  style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      );
    }

    bool opened(String key) => !Store.I.flag('fold_$key');
    final ai = AiConfig.current.ready;
    final chats = AiAgent.I.chats;

    final body = SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 14),
            child: Text('喵载', style: serifStyle(24, color: cs.onSurface)),
          ),
          // 「新对话」那颗按钮：AI 模式开新对话，普通模式去搜视频
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: Icon(Icons.add_circle_outline_rounded, color: cs.primary),
              label: Text(_ai ? '新对话' : '搜视频'),
              onPressed: () {
                if (_ai) {
                  AiAgent.I.newChat();
                  _go(0);
                } else {
                  _go(2);
                  DiscoverTab.wantSearch.value++;
                }
              },
            ),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                // ---- AI 对话（像 Claude 左边那串对话） ----
                group(
                  'chats',
                  ai ? '对话' : 'AI 对话（未配置）',
                  trailing: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      _closeDrawer();
                      _openAiSettings();
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        Icons.tune_rounded,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                if (opened('chats')) ...[
                  if (!ai)
                    item(Icons.auto_awesome_outlined, '接入 AI 模型…', () {
                      _closeDrawer();
                      _openAiSettings();
                    }),
                  if (ai && chats.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(44, 4, 24, 4),
                      child: Text(
                        '还没有对话',
                        style: TextStyle(
                          fontSize: 13,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (ai)
                    for (final c in chats.take(30))
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 1,
                        ),
                        child: Material(
                          color: _ai && _tab == 0 && AiAgent.I.cur == c
                              ? cs.secondaryContainer
                              : Colors.transparent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () {
                              Store.I.aiMode = true;
                              AiAgent.I.open(c);
                              _go(0);
                            },
                            onLongPress: () => _delChat(c),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                36,
                                10,
                                14,
                                10,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      c.title.isEmpty ? '新对话' : c.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: cs.onSurface,
                                      ),
                                    ),
                                  ),
                                  // v1.3：后台还在想的对话
                                  if (AiAgent.I.running(c))
                                    const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.6,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                ],
                // ---- 原来的功能 ----
                group('tools', '功能'),
                if (opened('tools')) ...[
                  if (_ai)
                    item(
                      Icons.auto_awesome_outlined,
                      'AI 助手',
                      () => _go(0),
                      on: _tab == 0,
                    ),
                  item(
                    Icons.space_dashboard_outlined,
                    '概览',
                    _ai ? () => _push(_overviewPage()) : () => _go(0),
                    on: !_ai && _tab == 0,
                  ),
                  if (!StudyFocus.I.upsHidden)
                    item(
                      Icons.people_outline,
                      'UP 主',
                      () => _go(1),
                      on: _tab == 1,
                    ),
                  item(
                    Icons.explore_outlined,
                    '发现',
                    () => _go(2),
                    on: _tab == 2,
                  ),
                  item(
                    Icons.receipt_long_outlined,
                    '任务',
                    () => _go(3),
                    on: _tab == 3,
                    badge: Batch.I.pending,
                  ),
                  item(
                    Icons.person_outline_rounded,
                    '我的主页',
                    () => _push(MePage(nav: nav, stat: _stat)),
                  ),
                  item(
                    Icons.folder_special_outlined,
                    '已下载',
                    () => _push(const DownloadsPage()),
                  ),
                ],
                // ---- v1.7.1：听歌（歌单放到侧栏，不用先进听歌区） ----
                group(
                  'music',
                  '听歌',
                  trailing: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () async {
                      final n = await askText(context, '新建歌单', hint: '歌单名字');
                      if (n == null || n.trim().isEmpty) return;
                      final p = await Music.I.createPlaylist(n.trim());
                      if (mounted) _push(PlaylistPage(id: p.id));
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        Icons.add_rounded,
                        size: 18,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                if (opened('music')) ...[
                  item(
                    Icons.library_music_outlined,
                    '听歌区',
                    () => _push(const MusicHomePage()),
                  ),
                  if (AudioHub.I.active)
                    item(
                      Icons.graphic_eq_rounded,
                      '正在听',
                      () => _push(const AudioPage()),
                    ),
                  if (Music.I.liked.isNotEmpty)
                    item(
                      Icons.favorite_border_rounded,
                      '我喜欢',
                      () => _push(
                        SongListPage(title: '我喜欢', songs: Music.I.liked),
                      ),
                    ),
                  for (final p in Music.I.playlists.take(30))
                    item(
                      Icons.queue_music_rounded,
                      p.name,
                      () => _push(PlaylistPage(id: p.id)),
                    ),
                ],
                // ---- v1.5：学习 ----
                group('study', '学习'),
                if (opened('study')) ...[
                  item(
                    Icons.center_focus_strong_rounded,
                    StudyFocus.I.on ? '结束专注' : '专注模式',
                    () {
                      _closeDrawer();
                      _toggleFocus();
                    },
                    on: StudyFocus.I.on,
                  ),
                  item(
                    Icons.event_available_rounded,
                    '高考打卡',
                    () => _push(const GaokaoPage()),
                  ),
                  item(
                    Icons.style_rounded,
                    '每日单词卡',
                    () => _push(const WordsPage()),
                  ),
                  item(
                    Icons.task_alt_rounded,
                    '网课笔记',
                    () => _push(const LessonsPage()),
                  ),
                  item(
                    Icons.school_outlined,
                    '学习笔记本',
                    () => _push(const NotebooksPage()),
                  ),
                ],
                if (ups.isNotEmpty && !StudyFocus.I.upsHidden)
                  group('ups', '关注的 UP'),
                if (opened('ups') && !StudyFocus.I.upsHidden)
                  for (final u in ups)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _push(VideosPage(up: u, myMid: nav.mid)),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Avatar(u.face, r: 12),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  u.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: cs.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
              ],
            ),
          ),
          Divider(height: 1, color: glassEdge(context)),
          // 底部账号行（Claude 抽屉最下面那条）
          InkWell(
            onTap: _guest
                ? () {
                    _closeDrawer();
                    _login();
                  }
                : () => _push(MePage(nav: nav, stat: _stat)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
              child: Row(
                children: [
                  Avatar(nav.face, r: 17),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _guest ? '未登录' : nav.uname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: cs.onSurface),
                        ),
                        Text(
                          _guest ? '点这里扫码登录' : 'LV${nav.level}',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '设置',
                    icon: const Icon(Icons.settings_outlined),
                    onPressed: () {
                      _closeDrawer();
                      _openSettings();
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    // 电脑版常驻侧栏：不要抽屉的阴影和圆角，用浅一档的底色和内容分开
    return _wide
        ? Material(color: cs.surfaceContainerLow, child: body)
        : Drawer(child: body);
  }

  Widget _notLogged(BuildContext context) {
    return Backdrop(
      color: context.tint.terracotta,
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
                            color: context.tint.terracotta,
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
                          '喵载',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 26),
                        Text(
                          Plat.desktop ? '搜索 · 下载 · 播放' : '点赞 · 投币 · 下载',
                          style: TextStyle(
                            fontSize: 13,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 28),
                Text(
                  Plat.desktop
                      ? '视频下载 · 搜索 · AI 助手\n不登录也能先逛逛，登录用手机 B站 扫码'
                      : '自动点赞投币 · 批量处理 · 视频下载\n建议用小号扫码登录',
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
                  onPressed: _login,
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _enterGuest,
                  child: const Text('先不登录，随便看看'),
                ),
                TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const GuidePage()),
                  ),
                  child: const Text('新手教程'),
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
