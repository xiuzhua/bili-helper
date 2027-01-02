import 'dart:async';

import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ai.dart';
import 'ai_daily.dart';
import 'memory.dart';
import 'sched.dart';
import 'tray.dart';
import 'accounts.dart';
import 'pages/player_page.dart';
import 'api.dart';
import 'clip_peek.dart';
import 'app_font.dart';
import 'batch.dart';
import 'crash_watch.dart';
import 'dl_recover.dart';
import 'pages/assist_page.dart';
import 'local_songs.dart';
import 'media.dart';
import 'music.dart';
import 'notebook.dart';
import 'devtools.dart';
import 'mcp.dart';
import 'native.dart';
import 'net_guard.dart';
import 'oops.dart';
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
import 'pages/trouble_page.dart';
import 'pages/ups_tab.dart';
import 'pages/videos_page.dart';
import 'plat.dart';
import 'win.dart';
import 'runner.dart';
import 'login_wait.dart';
import 'login_watch.dart';
import 'safe_prefs.dart';
import 'store.dart';
import 'store_file.dart';
import 'study_plan.dart';
import 'study_focus.dart';
import 'bedtime.dart';
import 'catfood.dart';
import 'sleep_timer.dart';
import 'pages/bedtime_page.dart';
import 'pages/focus_page.dart';
import 'pages/gaokao_page.dart';
import 'pages/gesture_page.dart';
import 'pages/guide_page.dart';
import 'pages/lesson_page.dart';
import 'pages/notebook_page.dart';
import 'pages/words_page.dart';
import 'pages/update_page.dart';
import 'subs.dart';
import 'theme_ctl.dart';
import 'share_parse.dart';
import 'ui.dart';
import 'voice_cfg.dart';
import 'whats_new.dart';
import 'widgets.dart';
import 'adapt.dart';
import 'sys_bars.dart';
import 'desk_keys.dart';
import 'zh_text.dart';
import 'desk_shell.dart';
import 'pages/talk_page.dart';
import 'talk_cfg.dart';
import 'talk_host.dart';
// 悬浮窗那个引擎的入口在这里面：不引进来，编译时会被当成没用的删掉
// ignore: unused_import
import 'float_main.dart';
import 'online.dart';
import 'gesture/gesture_ctl.dart';
import 'gesture/gesture_veil.dart';
import 'ios_home.dart';
import 'zh_ios.dart';

Future<void> main([List<String> args = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  // iPhone 每次更新，App 的文件夹都会换地方：存着的旧路径先改对，别的才好读
  if (Plat.ios) await IosHome.fix();
  if (Plat.desktop) {
    DeskShell.init(appNav); // 提醒、拖文件、播放键
    DeskShell.onEnd = DeskTray.I.wrapUp; // 关机时先存好
    DeskShell.onQuit = DeskTray.I.quit;
    // v1.4：电脑版窗口标题、大小；开机自动启动的带 --tray，先不露面
    await Win.initWindow(hidden: args.contains('--tray'));
  }
  if (Plat.desktop) await DeskTray.I.init(); // v1.3：托盘图标，关窗口缩到托盘
  await SysBars.init(); // 各代安卓的状态栏、导航条
  CrashLog.install(); // v1.2.0：没接住的错误记下来（开发者选项里看）
  await StoreFile.before(); // v1.8：设置文件坏了先留原件、换上能用的
  try {
    await Store.I.init();
  } catch (e, s) {
    // 设置都读不出来，后面什么都做不了：给个说明，不要一直白屏
    await CrashLog.record('设置打不开：${Oops.text(e)}', s);
    runApp(BootFail(why: Oops.text(e), retry: main));
    return;
  }
  // v1.8：下面每一步单独兜着，一步出错就记下来接着走，不会卡在白屏
  const step = CrashWatch.step;
  await step('补回设置', StoreFile.after);
  await step('新手教程', WhatsNew.prepare); // v1.7.2：要在别的代码写 Store 之前看是不是刚装好
  await step('看上次闪退没', CrashWatch.collect);
  if (Plat.desktop) await DeskTray.I.init(); // v1.3：托盘图标，关窗口缩到托盘
  await step('主题', ThemeCtl.I.load);
  await step('字体', AppFont.load); // v1.2.0：自选字体
  await step('后台播放', AudioHub.initBackground); // v1.2.0：后台听音频
  await step('登录信息', BiliApi.I.init);
  await step('AI 设置', AiConfig.load);
  await step('语音朗读', VoiceSet.load);
  await step('AI 对话', AiAgent.I.load);
  await step('AI 记忆', AiMemory.I.load); // v1.3：全局记忆
  AiAgent.I.memoryPrompt = AiMemory.I.prompt;
  AiAgent.I.turnMemory = AiMemory.I.turn;
  AiAgent.I.onTurnDone = AiMemory.I.learn;
  AiDaily.taste =
      () => // 隔天推荐照着你的喜好挑
          AiMemory.I.items.isEmpty ? '' : AiMemory.I.prompt('喜欢看什么视频 在学什么');
  AiMore.openPage = openAiPage; // v1.6：AI 的 open_page
  AiAgent.I.onPlay = (v, start) => appNav.currentState?.push(
    MaterialPageRoute(builder: (_) => PlayerPage.online(v, start: start)),
  );
  await step('陪刷', () async {
    if (TalkCtl.can) TalkCtl.onTile = _tileTalk;
    await TalkCtl.init();
  });
  await step('AI 插件', () async {
    Mcp.load();
    await Mcp.loadSecrets();
  });
  await step('没下完的下载', Batch.I.restore); // 上次没下完的下载恢复成「已暂停」
  unawaited(LocalSongs.I.load()); // 上次扫到的本地歌，不等它
  SafePrefs.onSaveFail = _saveFailed;
  runApp(const BiliHelperApp());
  // v1.8：不忙了再抄一份好好的设置，一天一次
  unawaited(Future.delayed(const Duration(seconds: 25), StoreFile.snapshot));
  // v1.4-C1：重装后第一次打开，已下载是空的就从下载目录悄悄找回记录（只做一次，不弹权限）
  unawaited(DlRecover.autoOnce());
  // v1.4-C3：今天有该复习的视频就发一条通知
  unawaited(Future.delayed(const Duration(seconds: 8), Review.remindOnce));
  // v1.7：换了一周，学习计划按上周没看完的 + 本地网课自动排一份（不联网；点进计划页会再读收藏夹）
  unawaited(StudyPlan.rollOver());
  // v1.8：上次聊完还没来得及写进长记忆的，过一会儿补上（没有就什么都不做）
  unawaited(Future.delayed(const Duration(seconds: 20), AiMemory.I.flush));
  if (Plat.desktop) unawaited(DeskTray.I.refreshAutoStart());
  AudioHub.onPlayed = (e) => unawaited(Music.I.played(Music.idOf(e)));
  unawaited(StudyFocus.I.resume()); // v1.5：上次没结束的专注接着算
  GestureCtl.I.start(); // 隔空手势：没开就什么都不做
}

/// 从下拉通知栏的开关点进来：开好陪刷就退到后面，露出原来在看的东西。
/// 还差权限、差模型就停在开关页，让人看见差什么
Future<void> _tileTalk() async {
  final st = await TalkCtl.state();
  if (st.overlay && (AiConfig.current.ready || TalkCfg.live)) {
    if ((await TalkCtl.open()).isEmpty) {
      await TalkCtl.back();
      return;
    }
  }
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => appNav.currentState?.push(
      MaterialPageRoute(builder: (_) => const TalkPage()),
    ),
  );
}

DateTime? _failAt;

/// v1.8：存不进去（多半是存储满了）时说一声，十分钟最多一次
void _saveFailed() {
  final now = DateTime.now();
  final t = _failAt;
  if (t != null && now.difference(t).inMinutes < 10) return;
  final c = appNav.currentContext;
  if (c == null || !c.mounted) return;
  _failAt = now;
  toast(c, Plat.words('刚才的改动没存上，看看手机里的存储空间是不是满了'));
}

/// v1.8：设置都打不开时的页面。不用主题、不读设置，什么都坏了它也要能出来
class BootFail extends StatelessWidget {
  const BootFail({super.key, required this.why, required this.retry});
  final String why;
  final Future<void> Function() retry;

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('喵载打不开存着的设置', style: TextStyle(fontSize: 20)),
                const SizedBox(height: 12),
                const Text(
                  '东西都还在，没有动过。先试试重新打开；还是不行就重启一下设备，或者把下面这段截图发给作者。',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                SelectableText(why, style: const TextStyle(fontSize: 12)),
                const SizedBox(height: 20),
                FilledButton(onPressed: retry, child: const Text('再试一次')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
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
          child: DeskKeys(
            nav: appNav,
            // 没自己写系统栏颜色的页面，统一用这一份
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlayOf(context),
              child: DropVeil(
                child: GestureVeil(
                  onTap: () => GesturePage.show(appNav.currentState),
                  child: SideInset(child: child ?? const SizedBox.shrink()),
                ),
              ),
            ),
          ),
        ),
        debugShowCheckedModeBanner: false,
        locale: zhLocale,
        supportedLocales: const [zhLocale],
        // iPhone 上长按出来的「粘贴」「全选」、拖一下收键盘，要另外配
        localizationsDelegates: Plat.ios ? zhIosDelegates : zhDelegates,
        scrollBehavior: Plat.ios ? const IosScroll() : null,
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

  /// v1.8：听歌、学习直接做成标签页；第一次点到才建，省内存
  static const _musicTab = 4, _studyTab = 5;
  final _seen = <int>{0, 1, 2, 3};
  final _scaffold = GlobalKey<ScaffoldState>();

  void _setTab(int i) => setState(() {
    _tab = i;
    _seen.add(i);
  });

  final _tabKeys = [for (var i = 0; i < 6; i++) GlobalKey()];

  /// 底栏：点别的标签就过去；已经在这页了，再点一下回到最上面
  void _dockTap(int i) {
    if (i != _tab) return _setTab(i);
    ScrollableState? sc;
    void walk(Element e) {
      if (sc != null) return;
      if (e is StatefulElement && e.state is ScrollableState) {
        final s = e.state as ScrollableState;
        if (axisDirectionToAxis(s.axisDirection) == Axis.vertical &&
            s.position.hasPixels &&
            s.position.pixels > 0) {
          sc = s;
          return;
        }
      }
      e.visitChildren(walk);
    }

    _tabKeys[i].currentContext?.visitChildElements(walk);
    final p = sc?.position;
    if (p == null) return;
    if (calm(context)) {
      p.jumpTo(0);
    } else {
      p.animateTo(0, duration: Mo.slow, curve: Mo.out);
    }
  }

  /// v1.4：没登录也能进（游客模式）。登录才能用的功能会自己提示要登录
  bool get _inside => _nav?.isLogin == true || Store.I.flag('guestOk');
  bool get _guest => _nav?.isLogin != true;

  /// 登着，而且眼下连得上 B站。自动跑的事（巡检、查订阅）都要这样才做：
  /// 没网时登录是照上次的样子显示的，跑了也是白跑一趟
  bool get _live => _nav?.isLogin == true && _asked && Online.I.ok.value;
  bool _asked = false; // 这次打开以后问到过 B站 没有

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
    // 电脑快捷键
    DeskKeys.onTab = (i) => _inside ? _dockTap(_dock[i]) : null;
    DeskKeys.onSearch = () => _inside ? _openSearch() : null;
    DeskKeys.onSettings = _openSettings;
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
    Online.I.start(_refreshNav, awake: () => _foreground);
    Online.I.back.addListener(_onBack);
    _boot();
  }

  /// 网又通了：不用重开，把该联网做的补上
  Future<void> _onBack() async {
    Batch.I.netBack();
    await _refreshNav(); // 正在问的话就等那一次，不多问
    if (mounted && !_introHold) await _online();
  }

  /// 要连得上 B站 才做的事
  Future<void> _online() async {
    if (!_live) return;
    await _autoRunIfDue();
    LoginWatch.I.check();
    SubWatch.I.checkIfDue();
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
    Online.I.back.removeListener(_onBack);
    Online.I.stop();
    _again?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final was = _foreground;
    _foreground = state == AppLifecycleState.resumed;
    CrashWatch.mark(_foreground); // v1.8：下次打开时看是不是正用着就没了
    // v1.8：切到后台以后计时器不一定走得完，攒着的聊天现在就写进长记忆
    // iPhone 上切走几秒就被系统停住，问到一半会断、白花一次钱：留着，回来再写
    if (state == AppLifecycleState.paused && !Plat.ios) {
      unawaited(AiMemory.I.flush());
    }
    // 一离开就记，不等 paused：只拉一下控制中心、弹个权限框不会走到 paused，
    // 回来时却照样会看剪贴板，在喵载里自己复制的链接就会被问一遍
    if (Plat.ios && was && !_foreground) unawaited(ClipPeek.mark());
    if (_foreground && !_introHold) {
      _checkClipboard();
      Online.I.poke(); // 刚才断着的话马上试一次，通了走 _onBack
      _asked ? _online() : _askAgain(); // v1.4.0：体检隔 6 小时以上才真查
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
      if (Plat.ios) return await _askClip();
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

  /// iPhone：先问一句，点了才去读（一读，系统就会弹「允许粘贴」）
  Future<void> _askClip() async {
    if (ModalRoute.of(context)?.isCurrent == false) return; // 在别的页，回主页再问
    if (!await ClipPeek.worth() || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('刚才复制的像是个链接'),
        content: const Text('要看看是不是 B站 的吗？\n\n点「看看」以后，系统会问能不能粘贴，点「允许粘贴」就行。'),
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
            child: const Text('看看'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final text =
        (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    if (!mounted) return;
    if (clipKey(text).isNotEmpty || pgcIdsOf(text) != null) {
      return _openShare(text);
    }
    toast(context, text.isEmpty ? '没读到，可能是刚才没允许粘贴' : '这个不是 B站 的链接');
  }

  // ---------------- 新手教程 / 更新公告（v1.7.2） ----------------
  /// 教程或公告还没看完：剪贴板、巡检这些弹窗先等着
  bool _introHold = WhatsNew.pending != Intro.none || CrashWatch.shouldAsk;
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
    // 先照本机存的样子进去，单词、下载好的东西马上能用；联网的事在后面慢慢来。
    // 以前要等 B站 回话才进得去：没网停在登录页，网慢要干等半分钟
    // 上次跳去 B站 点确认、回来前喵载被系统关掉了的，把登录领回来（平时这里不联网）
    if (await LoginWait.claim()) {
      await Store.I.addLog('接上了刚才在 B站 点的确认，登录好了');
    }
    await _localNav();
    if (!mounted) return;
    final net = _connect();
    _setupPoll();
    AiAgent.I.onSettingsChanged = () {
      _setupPoll();
      if (mounted) setState(() {});
    };
    // 分享进来的链接：冷启动时取一次；App 开着时原生会直接推过来
    Native.listenShared(_openShare);
    DeskShell.onText = _openShare; // 电脑版：拖进窗口的链接
    final s = await Native.sharedText();
    if (s != null) {
      _openShare(s); // 先办正事，教程 / 公告留到下次打开
      _introHold = false;
    } else {
      await _intro(); // 看完再问剪贴板、巡检、检查更新，不叠着弹
      // v1.8：上次闪退过，问一次要不要把记录发给作者
      if (mounted && CrashWatch.shouldAsk) await askCrash(context);
      _introHold = false;
      if (!mounted) return;
      _checkClipboard();
    }
    await net;
    if (!mounted) return;
    await _online();
    // v1.5：一天一次悄悄看有没有新版（走镜像），有才弹
    unawaited(
      Future.delayed(const Duration(seconds: 6), () {
        final c = appNav.currentContext;
        if (c != null && c.mounted && _foreground) return autoCheckUpdate(c);
      }),
    );
    _subsTimer ??= Timer.periodic(const Duration(minutes: 30), (_) {
      if (_foreground && _live) SubWatch.I.checkIfDue();
    });
  }

  String? _pendingShare;

  void _openShare(String text) {
    if (!mounted) return;
    final key = clipKey(text);
    if (key.isNotEmpty) Store.I.clipSeen = key; // 已经打开过了，剪贴板里同样的链接就不再问

    final nav = _nav;
    if (!_inside || nav == null) {
      _pendingShare = text; // 先登录，登录完再打开。没连上网时也先记着
      setState(() => _status = '先登录（或点「先不登录」），之后会自动打开分享的链接');
      return;
    }
    if (_introOpen) _introCut = true;
    Navigator.of(context).popUntil((r) => r.isFirst);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SharePage(text: text, myMid: nav.mid),
      ),
    );
  }

  /// App 开着时按「定时巡检」间隔自动跑（安卓不允许普通 App 后台常驻，所以只在前台有效）
  void _setupPoll() {
    // v1.3：按时刻定时（每分钟看一眼到点没）
    _schedTimer ??= Timer.periodic(const Duration(minutes: 1), (_) {
      _schedIfDue();
      // v1.5：专注时不推关注摘要
      if (_foreground && _live && !StudyFocus.I.on) {
        digestIfDue();
      }
      _bedCheck();
    });
    final m = Plat.ios ? 0 : Store.I.pollMin; // iPhone 版不带巡检
    if (m == _pollMin && (_poll != null || m <= 0)) return;
    _poll?.cancel();
    _poll = null;
    _pollMin = m;
    if (m <= 0) return;
    _poll = Timer.periodic(Duration(minutes: m), (_) {
      if (_introHold) return;
      if (!_foreground || !_live || Store.I.selectedUps.isEmpty) return;
      _run();
    });
  }

  /// 不联网，看本机存着谁的登录，照上次的样子先进去
  Future<void> _localNav() async {
    final my = ++_navSeq;
    var mid = 0;
    try {
      mid = await BiliApi.I.savedLogin();
    } catch (e) {
      Oops.note('登录', '本机存的登录信息读不出来，先当没登录', e);
    }
    if (!mounted || my != _navSeq) return;
    final j = LastLogin.read();
    final last = j == null ? null : NavInfo.fromJson(j);
    final NavInfo now;
    if (mid == 0) {
      now = NavInfo.guest;
      // 上次还登着，这次登录信息自己到期了
      if (last != null && last.isLogin) _status = _expired;
    } else if (last != null && last.mid == mid) {
      now = last;
      if (!last.isLogin) _status = _expired;
    } else {
      // 刚升级上来，或者刚切了账号：还没存过样子，名字先从账号列表里找
      final a = Accounts.all.where((a) => a.mid == mid).firstOrNull;
      now = NavInfo(
        true,
        mid > 0 ? mid : 0,
        a?.name ?? (mid > 0 ? 'UID $mid' : 'B站 用户'),
        0,
        face: a?.face ?? '',
      );
    }
    _asked = false;
    if (now.mid != _nav?.mid || !now.isLogin) {
      _stat = null;
      _reward = null;
    }
    _setNav(now);
    if (mounted) setState(() => _loading = false);
  }

  static const _unsure = '没问到登录状态';
  static const _expired = '登录过期了，重新扫一次码就好，东西都还在';

  void _setNav(NavInfo n) {
    _nav = n;
    AiAgent.I
      ..userName = n.uname
      ..userMid = n.mid;
  }

  /// 刚打开：先拿 B站 的基础 Cookie，再问登录
  Future<void> _connect() async {
    await BiliApi.I.warmUp();
    if (mounted) await _refreshNav();
  }

  int _navSeq = 0; // 问到一半切了账号、退出了登录，旧的回话就不要了
  Future<void>? _refreshing;

  Future<void> _refreshNav() => _refreshing ??= () async {
    try {
      while (mounted && !await _askNav()) {} // false = 中途换了人，重新问
    } finally {
      _refreshing = null;
    }
  }();

  Future<bool> _askNav() async {
    // 先看本机：登录信息已经删了（刚退出），没网也要马上显示成没登录
    try {
      final mid = await BiliApi.I.savedLogin();
      if (!mounted) return true;
      final now = _nav;
      if (now == null ||
          now.isLogin != (mid != 0) ||
          (mid > 0 && now.mid > 0 && now.mid != mid)) {
        await _localNav();
      }
    } catch (_) {} // 读不出来 _localNav 那边已经记过了
    if (!mounted) return true;
    final my = _navSeq;
    setState(() => _loading = true);
    try {
      final n = await BiliApi.I.nav();
      final mid = await BiliApi.I.savedLogin();
      if (!mounted) return true;
      if (my != _navSeq) return false;
      _asked = true;
      _fails = 0;
      _again?.cancel();
      _setNav(n);
      if (_status == _expired || _status.startsWith(_unsure)) _status = '';
      if (n.isLogin) {
        await LastLogin.write(n.toJson());
        DailyReward? r;
        NavStat? s = _stat;
        try {
          r = await BiliApi.I.dailyReward();
        } catch (_) {}
        try {
          s = await BiliApi.I.navStat();
        } catch (_) {
          // 拿不到粉丝 / 关注数不影响别的
        }
        if (!mounted) return true;
        if (my != _navSeq) return false;
        _reward = r;
        _stat = s;
      } else {
        _stat = null;
        _reward = null;
        if (mid != 0) {
          // 本机还存着登录，B站 说不认了：这才是真过期。记下来，下次没网时别又当成登着
          _status = _expired;
          final old = NavInfo(false, mid > 0 ? mid : 0, '', 0);
          await LastLogin.write(old.toJson());
          unawaited(LoginWatch.I.check(force: true));
        }
      }
    } catch (e) {
      if (!mounted) return true;
      if (my != _navSeq) return false;
      // 没问到不等于登录过期：该是谁还是谁。
      // 没网的话 Online 会接着试；B站 自己出故障、嫌太频繁的，过一会儿再问
      if (!isOffline(e)) {
        _status = '$_unsure：${friendly(e)}';
        if (!_asked) _askLater(e is ApiError && e.isRiskControl);
      }
    }
    if (mounted) setState(() => _loading = false);
    return true;
  }

  Timer? _again;
  int _fails = 0;

  void _askLater(bool risk) {
    _again?.cancel();
    final s = risk ? 600 : (30 << _fails.clamp(0, 4)); // 半分钟到八分钟
    _fails++;
    _again = Timer(Duration(seconds: s), () {
      if (_foreground) _askAgain(); // 在后台就等切回来那次
    });
  }

  Future<void> _askAgain() async {
    await _refreshNav();
    if (_asked && mounted && !_introHold) await _online();
  }

  Timer? _schedTimer;

  /// v1.3：到了设定的时刻就巡检一次（当天只跑一次；错过了就等下次打开 App 补上）
  Future<void> _schedIfDue() async {
    if (_introHold || Plat.ios) return;
    if (!_foreground || !_live || Store.I.selectedUps.isEmpty) return;
    final now = DateTime.now();
    if (!PatrolSchedule.load().due(now, Store.I.str('pollAtLast', ''))) return;
    await Store.I.setStr('pollAtLast', PatrolSchedule.dayKey(now));
    await _run();
  }

  Future<void> _autoRunIfDue() async {
    if (Plat.ios) return;
    await _schedIfDue();
    if (!_live || Store.I.selectedUps.isEmpty) return;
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
    if (_nav == null) await _localNav();
    unawaited(_refreshNav()); // 刚才没连上网就再试一次，不等它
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
      return const Scaffold(
        body: Stack(
          children: [
            MzAura(height: 420),
            Center(child: MzShimmer(child: MzPeek(width: 160))),
          ],
        ),
      );
    }
    if (_nav == null || (!logged && !_inside)) {
      return Scaffold(
        body: AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayOf(context),
          child: _notLogged(context),
        ),
      );
    }

    void goTasks() => _setTab(_tasksTab);
    // v1.4 电脑版：窗口宽于 900 时按 Claude 电脑端排：左边常驻侧栏（对话 + 功能），右边内容
    // v1.3：按宽度排版，平板 / 折叠屏横着也用左边常驻导航
    _wide = wideLayout(MediaQuery.sizeOf(context), desktop: Plat.desktop);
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
          // 右边每一页按自己真正的宽度排，不算侧栏
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                final m = MediaQuery.of(context);
                return MediaQuery(
                  data: m.copyWith(size: Size(box.maxWidth, m.size.height)),
                  child: page,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// 底栏上的顺序 → 标签页编号
  static const _dock = [0, 2, _musicTab, _studyTab, _tasksTab];

  Widget _mainScaffold(BuildContext context, VoidCallback goTasks) {
    final chat = _tab == 0 && _ai; // AI 对话占着主页：用它自己的顶栏和输入框
    Widget tab(int i, Widget Function() page) => HeroMode(
      enabled: _tab == i,
      child: TickerMode(
        enabled: _tab == i,
        child: TabReveal(
          active: _tab == i,
          child: KeyedSubtree(
            key: _tabKeys[i],
            child: _seen.contains(i) ? page() : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (did, _) {
        if (did) return;
        // 别的标签页按返回：先收侧栏，再回主页，最后才退出
        final sc = _scaffold.currentState;
        if (sc != null && sc.isDrawerOpen) {
          sc.closeDrawer();
        } else {
          _setTab(0);
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayOf(context),
        child: Scaffold(
          key: _scaffold,
          extendBody: true,
          drawer: _wide
              ? null
              : ListenableBuilder(
                  listenable: AiAgent.I,
                  builder: (c, _) => _drawer(c),
                ),
          appBar: !chat
              ? null
              : AppBar(
                  systemOverlayStyle: overlayOf(context),
                  automaticallyImplyLeading: false,
                  leading: IconButton(
                    tooltip: _wide ? (_sideOpen ? '收起侧栏' : '展开侧栏') : '菜单',
                    icon: Icon(
                      _wide ? Icons.view_sidebar_outlined : Icons.menu_rounded,
                    ),
                    onPressed: _openMenu,
                  ),
                  title: _modeTitle(context),
                  actions: [
                    if (_guest) _loginButton(context),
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
          body: MzShell(
            openMenu: _openMenu,
            child: IndexedStack(
              index: _tab,
              children: [
                tab(
                  0,
                  () => _ai
                      ? AiChatView(
                          uname: _nav!.uname,
                          onSettings: _openAiSettings,
                          onPlus: () => _plusMenu(context),
                          onMode: () => _pickMode(context),
                        )
                      : StudyFocus.I.on
                      ? Column(
                          children: [
                            // 专注主页自己没有顶栏，菜单键和模式切换由外壳补上
                            SafeArea(
                              bottom: false,
                              child: MzTopBar(middle: _modeTitle(context)),
                            ),
                            Expanded(
                              child: MediaQuery.removePadding(
                                context: context,
                                removeTop: true,
                                child: FocusHome(
                                  myMid: _nav!.mid,
                                  onSearch: () {
                                    _setTab(2);
                                    DiscoverTab.wantSearch.value++;
                                  },
                                ),
                              ),
                            ),
                          ],
                        )
                      : TopStrip(
                          hue: context.mz.home,
                          child: HomeDashboard(
                            nav: _nav!,
                            stat: _stat,
                            reward: _reward,
                            status: _status,
                            onRefresh: _refreshNav,
                            onRun: _run,
                            onSettings: _openSettings,
                            onTab: _setTab,
                            onLogs: () => setState(() {}),
                            onSearch: _openSearch,
                            onPaste: _pasteOpen,
                            middle: _modeTitle(context, head: true),
                            extra: [
                              if (_guest) _loginButton(context, head: true),
                            ],
                          ),
                        ),
                ),
                tab(
                  1,
                  () => StudyFocus.I.upsHidden
                      ? _focusHidden(context, 'UP 主和动态')
                      : TopStrip(
                          hue: context.mz.home,
                          child: UpsTab(
                            myMid: _nav!.mid,
                            onGoTasks: goTasks,
                            onSettings: _openSettings,
                          ),
                        ),
                ),
                tab(2, () => DiscoverTab(myMid: _nav!.mid, onGoTasks: goTasks)),
                tab(
                  3,
                  () => TopStrip(hue: context.mz.down, child: const TasksTab()),
                ),
                tab(
                  _musicTab,
                  () => TopStrip(
                    hue: context.mz.music,
                    child: const MusicHomePage(),
                  ),
                ),
                tab(
                  _studyTab,
                  () => TopStrip(
                    hue: context.mz.study,
                    child: const NotebooksPage(),
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: chat ? null : _dockBar(context),
        ),
      ),
    );
  }

  /// 右上角的「登录」。[head]：压在主页那块毛色页头上，颜色跟页头的字走，
  /// 不能用主题的强调色（橘字压在橘底上看不见）
  Widget _loginButton(BuildContext context, {bool head = false}) => capText(
    TextButton.icon(
      onPressed: _login,
      style: head
          ? TextButton.styleFrom(
              foregroundColor: headTone(context, context.mz.home).on,
            )
          : null,
      // 小屏又开大字时只留字，不然会把左边的「喵载」挤没
      icon: tightText(context)
          ? null
          : const Icon(Icons.qr_code_scanner, size: 18),
      label: const Text('登录'),
    ),
  );

  void _openMenu() {
    if (_wide) {
      setState(() => _sideOpen = !_sideOpen);
    } else {
      _scaffold.currentState?.openDrawer();
    }
  }

  /// 底部：正在放歌时先是迷你播放条，下面是悬浮底栏。
  /// 键盘弹起、多选操作栏出来、宽屏侧栏开着时底栏让位
  Widget _dockBar(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: MzShell.hideDock,
    builder: (context, hide, _) {
      final kb = MediaQuery.viewInsetsOf(context).bottom > 0;
      if (hide > 0 || kb) return const SizedBox.shrink();
      final side = _wide && _sideOpen;
      final bg = Theme.of(context).scaffoldBackgroundColor;
      final bar = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 听歌页自己有一条
          if (_tab != _musicTab)
            side
                ? const MiniPlayer(hero: false)
                : MediaQuery.removePadding(
                    context: context,
                    removeBottom: true,
                    child: const MiniPlayer(hero: false),
                  ),
          if (!side)
            ListenableBuilder(
              listenable: Batch.I,
              builder: (context, _) => MzDock(
                index: _dock.indexOf(_tab),
                onTap: (i) => _dockTap(_dock[i]),
                actionIcon: Icons.search_rounded,
                actionTip: '搜视频 / 粘贴链接',
                onAction: _openSearch,
                items: [
                  const NavItem(Icons.home_outlined, Icons.home_rounded, '主页'),
                  const NavItem(
                    Icons.explore_outlined,
                    Icons.explore_rounded,
                    '发现',
                  ),
                  const NavItem(
                    Icons.headphones_outlined,
                    Icons.headphones_rounded,
                    '听歌',
                  ),
                  const NavItem(
                    Icons.school_outlined,
                    Icons.school_rounded,
                    '学习',
                  ),
                  NavItem(
                    Icons.receipt_long_outlined,
                    Icons.receipt_long_rounded,
                    '任务',
                    badge: Batch.I.pending,
                  ),
                ],
              ),
            ),
        ],
      );
      // 底下垫一层渐隐，内容滑到底栏后面时不抢眼
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [bg.withValues(alpha: 0), bg.withValues(alpha: 0.94)],
            stops: const [0, 0.85],
          ),
        ),
        child: bar,
      );
    },
  );

  /// 搜索条 / 底栏圆钮：弹出原来主页底下那个输入框（链接直接打开，别的当关键词搜）
  Future<void> _openSearch() async {
    final text = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
      showDragHandle: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      builder: (ctx) {
        void to(String s) => Navigator.pop(ctx, s);
        // 手机横过来时键盘上面剩不了多高，放不下就能滚，不挤爆
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Text('想找什么？', style: Ty.card(ctx)),
                ),
                HDrag(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(16, 2, 8, 6),
                    child: Row(
                      children: [
                        for (final (k, i, t, h) in [
                          (
                            '\u0000ups',
                            Icons.people_alt_rounded,
                            'UP 主',
                            ctx.mz.music,
                          ),
                          (
                            '\u0000dl',
                            Icons.folder_special_rounded,
                            '已下载',
                            ctx.mz.down,
                          ),
                          (
                            '\u0000assist',
                            Icons.auto_awesome_rounded,
                            'AI 工具箱',
                            ctx.mz.ai,
                          ),
                          (
                            '\u0000focus',
                            Icons.center_focus_strong_rounded,
                            '专注',
                            ctx.mz.study,
                          ),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: MzChip(
                              t,
                              icon: i,
                              hue: h,
                              onTap: () => to(k),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Composer(
                  autofocus: true,
                  lift: false,
                  onSubmit: to,
                  onPlus: () => to('\u0000plus'),
                  tag: '普通模式',
                  onTag: () => to('\u0000mode'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || text == null) return;
    switch (text) {
      case '\u0000ups':
        _setTab(1);
      case '\u0000dl':
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const DownloadsPage()),
        );
      case '\u0000assist':
        openAssist(context);
      case '\u0000focus':
        await _toggleFocus();
      case '\u0000plus':
        await _plusMenu(context);
      case '\u0000mode':
        await _pickMode(context);
      default:
        _composerSubmit(text);
    }
  }

  /// 搜索条右边的粘贴：剪贴板里有字就直接打开 / 搜，空的就把输入框弹出来
  Future<void> _pasteOpen() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text?.trim() ?? '';
    if (!mounted) return;
    if (t.isEmpty) {
      toast(context, Plat.ios ? '没读到东西：剪贴板是空的，或者刚才没允许粘贴' : '剪贴板是空的，先去复制一个链接');
      return;
    }
    final link = parseShare(t).isNotEmpty || pgcIdsOf(t) != null;
    if (link || t.length <= 40) {
      _composerSubmit(t);
    } else {
      await _openSearch();
    }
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
              Text('专注中，$what先藏起来了', style: Ty.title(context, 18)),
              const SizedBox(height: 6),
              Text('学完再来看喵～', style: TextStyle(color: cs.onSurfaceVariant)),
              const SizedBox(height: 16),
              FilledButton.tonal(
                onPressed: () => _setTab(0),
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

  Widget _modeTitle(BuildContext context, {bool head = false}) {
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
                color: head
                    ? headTone(context, context.mz.home).on
                    : cs.onSurfaceVariant,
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
              Text('主页模式', style: Ty.title(context, 20)),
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
          _setTab(i);
        },
        onLogs: () => set(() {}),
      ),
    ),
  );

  void _go(int tab) {
    _closeDrawer(); // 先收起抽屉
    _setTab(tab);
  }

  void _push(Widget page) {
    _closeDrawer();
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  Widget _drawer(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    final nav = _nav!;
    final ups = Store.I.selectedUps;
    Widget item(
      IconData icon,
      String label,
      VoidCallback onTap, {
      bool on = false,
      int badge = 0,
      Hue? hue,
    }) {
      final h = hue ?? z.find;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 1),
        child: Material(
          color: on ? h.soft : Colors.transparent,
          borderRadius: BorderRadius.circular(Rd.m),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 21,
                    color: on ? h.base : cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        color: on ? h.ink : cs.onSurface,
                        fontWeight: on ? FontWeight.w700 : FontWeight.w400,
                      ),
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
          padding: const EdgeInsets.fromLTRB(22, 16, 18, 6),
          child: Row(
            children: [
              AnimatedRotation(
                turns: open ? 0.25 : 0,
                duration: Mo.fast,
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: cs.outline,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(child: Text(t, style: Ty.eyebrow(context))),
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
          // 账号卡：戴猫耳的头像 + 等级进度，点进「我的主页」
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
            child: _accountCard(context, nav),
          ),
          // 「新对话」那颗按钮：AI 模式开新对话，普通模式去搜视频
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: MzPress(
              onTap: () {
                if (_ai) {
                  AiAgent.I.newChat();
                  _go(0);
                } else {
                  _go(2);
                  DiscoverTab.wantSearch.value++;
                }
              },
              child: Container(
                constraints: const BoxConstraints(minHeight: 46),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: z.card,
                  borderRadius: BorderRadius.circular(Rd.pill),
                  border: Border.all(color: z.edge),
                ),
                child: Row(
                  children: [
                    Icon(
                      _ai ? Icons.edit_square : Icons.search_rounded,
                      size: 20,
                      color: cs.primary,
                    ),
                    const SizedBox(width: 10),
                    Text(_ai ? '新对话' : '搜视频', style: Ty.row(context)),
                  ],
                ),
              ),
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
                            onSecondaryTap: () => _delChat(c),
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
                    () => _go(_musicTab),
                    on: _tab == _musicTab,
                    hue: z.music,
                  ),
                  if (AudioHub.I.active)
                    item(Icons.graphic_eq_rounded, '正在听', () {
                      _closeDrawer();
                      openAudioPage(context);
                    }),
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
                    hue: z.study,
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
                    () => _go(_studyTab),
                    on: _tab == _studyTab,
                    hue: z.study,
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
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(Rd.m),
                    onTap: () {
                      _closeDrawer();
                      _openSettings();
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Icon(
                            Icons.settings_outlined,
                            size: 21,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 14),
                          Text('设置', style: Ty.row(context)),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: isDark(context) ? '换成亮色' : '换成暗色',
                  icon: Icon(
                    isDark(context)
                        ? Icons.light_mode_outlined
                        : Icons.dark_mode_outlined,
                    size: 21,
                  ),
                  onPressed: () => ThemeCtl.I.update(
                    ThemeCtl.I.prefs.copyWith(
                      mode: isDark(context) ? ThemeMode.light : ThemeMode.dark,
                    ),
                  ),
                ),
              ],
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

  /// 侧栏最上面的账号卡
  Widget _accountCard(BuildContext context, NavInfo nav) {
    final full = nav.level >= 6;
    final h = context.mz.find;
    return MzBlock(
      hue: h,
      count: 5,
      radius: 22,
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
      onTap: _guest
          ? () {
              _closeDrawer();
              _login();
            }
          : () => _push(MePage(nav: nav, stat: _stat)),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 50,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                shape: const EarsBorder(radius: 17, ear: 8),
                color: h.on,
              ),
              child: Padding(
                padding: const EdgeInsets.all(2.5),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(15),
                  child: squareFace(context, nav.face),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _guest ? '未登录' : nav.uname,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Ty.title(context, 20, color: h.on),
                ),
                const SizedBox(height: 3),
                Text(
                  _guest
                      ? '点这里登录'
                      : full
                      ? 'LV6 · 已满级'
                      : 'LV${nav.level} · 还差 ${nav.nextExp - nav.curExp} 经验升级',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: h.on.withValues(alpha: 0.82),
                  ),
                ),
                if (!_guest) ...[
                  const SizedBox(height: 8),
                  MzBar(
                    full || nav.nextExp <= 0 ? 1 : nav.curExp / nav.nextExp,
                    height: 5,
                    track: h.on.withValues(alpha: 0.18),
                    color: h.on,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _notLogged(BuildContext context) {
    return Stack(
      children: [
        const MzAura(height: 620),
        SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 猫从票后面探头
                  capText(
                    SizedBox(
                      width: 300,
                      child: Stack(
                        alignment: Alignment.topCenter,
                        children: [
                          const MzPeek(width: 216),
                          Padding(
                            padding: const EdgeInsets.only(top: 118),
                            child: FanStack(
                              width: 232,
                              height: 184,
                              front: Ticket(
                                axis: Axis.horizontal,
                                cut: 112,
                                radius: 26,
                                color: context.mz.find.vivid,
                                stripe: context.mz.find.stripe,
                                stubColor: context.mz.card,
                                child: Column(
                                  children: [
                                    SizedBox(
                                      height: 112,
                                      child: Center(
                                        child: Text(
                                          '喵载',
                                          style: Ty.title(
                                            context,
                                            50,
                                            color: context.mz.find.on,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Center(
                                        child: Text(
                                          Plat.desktop
                                              ? '搜索 · 下载 · 播放'
                                              : '听歌 · 学习 · 下载',
                                          style: Ty.sub(context),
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
                  ),
                  const SizedBox(height: 28),
                  Text(
                    Plat.noBulk
                        ? '视频下载 · 搜索 · AI 助手\n不登录也能先逛逛'
                        : '自动点赞投币 · 批量处理 · 视频下载\n建议用小号登录',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      height: 1.6,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 22),
                  MzButton(
                    '登录 B站',
                    icon: Icons.login_rounded,
                    height: 54,
                    onTap: _login,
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
                  ValueListenableBuilder<bool>(
                    valueListenable: Online.I.ok,
                    builder: (context, ok, _) {
                      final s = [
                        if (_status.isNotEmpty) _status,
                        if (!ok) '没连上网，现在登不了。点「先不登录」一样能进去，单词、打卡、下载好的都在',
                      ].join('\n');
                      if (s.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text(s, textAlign: TextAlign.center),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
