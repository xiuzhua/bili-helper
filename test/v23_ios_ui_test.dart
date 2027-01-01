// iPhone 版的界面：左边缘划回去、刘海和底下横线、各种屏幕不溢出、
// 做不了的设置不出现、「iPhone 版的不同」写清楚。不联网。
// 安卓、电脑的样子由别的测试看着，这里只顺手确认没把它们带跑。
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:bili_helper/adapt.dart';
import 'package:bili_helper/ai_study.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/cast.dart';
import 'package:bili_helper/login_api.dart';
import 'package:bili_helper/login_watch.dart';
import 'package:bili_helper/main.dart' show HomePage;
import 'package:bili_helper/music.dart';
import 'package:bili_helper/net_guard.dart';
import 'package:bili_helper/notebook.dart';
import 'package:bili_helper/pages/accounts_page.dart';
import 'package:bili_helper/pages/ai_chat_page.dart';
import 'package:bili_helper/pages/ai_learn_pages.dart';
import 'package:bili_helper/pages/ai_summary_sheet.dart';
import 'package:bili_helper/pages/ai_usage_page.dart';
import 'package:bili_helper/pages/assist_page.dart';
import 'package:bili_helper/pages/audio_page.dart';
import 'package:bili_helper/pages/backup_page.dart';
import 'package:bili_helper/pages/bedtime_page.dart';
import 'package:bili_helper/pages/cache_page.dart';
import 'package:bili_helper/pages/captcha_page.dart';
import 'package:bili_helper/pages/cast_sheet.dart';
import 'package:bili_helper/pages/clip_page.dart';
import 'package:bili_helper/pages/cmt_scrape_page.dart';
import 'package:bili_helper/pages/comments_page.dart';
import 'package:bili_helper/pages/courses_page.dart';
import 'package:bili_helper/pages/daily_sheet.dart';
import 'package:bili_helper/pages/dev_page.dart';
import 'package:bili_helper/pages/dl_stats_page.dart';
import 'package:bili_helper/pages/downloads_page.dart';
import 'package:bili_helper/pages/dsh_page.dart';
import 'package:bili_helper/pages/edit_my_video_page.dart';
import 'package:bili_helper/pages/episodes_page.dart';
import 'package:bili_helper/pages/focus_page.dart';
import 'package:bili_helper/pages/gaokao_page.dart';
import 'package:bili_helper/pages/gesture_page.dart';
import 'package:bili_helper/pages/guide_page.dart';
import 'package:bili_helper/pages/home_tab.dart';
import 'package:bili_helper/pages/ios_notes_page.dart';
import 'package:bili_helper/pages/kw_subs_page.dart';
import 'package:bili_helper/pages/lan_page.dart';
import 'package:bili_helper/pages/learn_along_page.dart';
import 'package:bili_helper/pages/lesson_page.dart';
import 'package:bili_helper/pages/login_forms.dart';
import 'package:bili_helper/pages/login_page.dart';
import 'package:bili_helper/pages/me_page.dart';
import 'package:bili_helper/pages/memory_page.dart';
import 'package:bili_helper/pages/music_page.dart';
import 'package:bili_helper/pages/notebook_page.dart';
import 'package:bili_helper/pages/pgc_page.dart';
import 'package:bili_helper/pages/plan_page.dart';
import 'package:bili_helper/pages/player_page.dart';
import 'package:bili_helper/pages/queue_sheet.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/pages/share_card_page.dart';
import 'package:bili_helper/pages/share_page.dart';
import 'package:bili_helper/pages/sleep_sheet.dart';
import 'package:bili_helper/pages/stein_page.dart';
import 'package:bili_helper/pages/study_page.dart';
import 'package:bili_helper/pages/study_plan_page.dart';
import 'package:bili_helper/pages/subs_page.dart';
import 'package:bili_helper/pages/tasks_tab.dart';
import 'package:bili_helper/pages/theme_page.dart';
import 'package:bili_helper/pages/toy_page.dart';
import 'package:bili_helper/pages/toy_play_page.dart';
import 'package:bili_helper/pages/trouble_page.dart';
import 'package:bili_helper/pages/up_rules_page.dart';
import 'package:bili_helper/pages/up_select_page.dart';
import 'package:bili_helper/pages/update_page.dart';
import 'package:bili_helper/pages/ups_tab.dart';
import 'package:bili_helper/pages/video_menu.dart';
import 'package:bili_helper/pages/videos_page.dart';
import 'package:bili_helper/pages/web_login_page.dart';
import 'package:bili_helper/pages/words_page.dart';
import 'package:bili_helper/pages/wrong_review_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/theme_ctl.dart';
import 'package:bili_helper/toy.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/widgets.dart';
import 'package:bili_helper/words.dart';
import 'package:bili_helper/zh_ios.dart';
import 'package:bili_helper/zh_text.dart';
import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart' show CupertinoLocalizations;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

final _ios = TargetPlatformVariant.only(TargetPlatform.iOS);
final _nav = GlobalKey<NavigatorState>();

/// 名字、宽、高、四边让开多少（左上右下）
const _screens = <(String, double, double, EdgeInsets)>[
  ('SE 一代', 320, 568, EdgeInsets.only(top: 20)),
  ('SE', 375, 667, EdgeInsets.only(top: 20)),
  ('灵动岛', 393, 852, EdgeInsets.only(top: 59, bottom: 34)),
  ('灵动岛横屏', 852, 393, EdgeInsets.only(left: 59, right: 59, bottom: 21)),
  ('iPad', 820, 1180, EdgeInsets.only(top: 24, bottom: 20)),
  ('iPad 分屏', 320, 1180, EdgeInsets.only(top: 24, bottom: 20)),
];

void _screen(WidgetTester t, double w, double h, EdgeInsets p) {
  final pad = FakeViewPadding(
    left: p.left,
    top: p.top,
    right: p.right,
    bottom: p.bottom,
  );
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  t.view.padding = pad;
  t.view.viewPadding = pad;
  addTearDown(t.view.reset);
}

/// 和 main.dart 里 iPhone 版的配法一样
Widget _app(Widget home, {double scale = 1, bool still = false}) => MaterialApp(
  navigatorKey: _nav,
  locale: zhLocale,
  supportedLocales: const [zhLocale],
  localizationsDelegates: Plat.ios ? zhIosDelegates : zhDelegates,
  scrollBehavior: Plat.ios ? const IosScroll() : null,
  theme: appTheme(Brightness.light),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(
      c,
    ).copyWith(textScaler: TextScaler.linear(scale), reduceMotion: still),
    child: SideInset(child: child!),
  ),
  home: home,
);

Future<void> _some(WidgetTester t, [int n = 4]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> _close(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 2));
}

/// 眼前所有的字
Iterable<String> _texts(WidgetTester t) => t
    .widgetList<Text>(find.byType(Text, skipOffstage: false))
    .map((w) => w.data ?? w.textSpan?.toPlainText() ?? '');

Widget _home({String status = ''}) => Scaffold(
  body: HomeDashboard(
    nav: NavInfo(
      true,
      123456789,
      '一头名字有点长的小猪',
      12.5,
      level: 5,
      curExp: 15000,
      nextExp: 28800,
    ),
    reward: DailyReward(true, false, true, 20),
    status: status,
    onRefresh: () async {},
    onRun: () {},
    onSettings: () {},
    onTab: (_) {},
  ),
);

const _me = {
  'isLogin': true,
  'mid': 10086,
  'uname': '一头名字有点长的小猪',
  'money': 326.5,
  'face': '',
  'level_info': {'current_level': 5, 'current_exp': 18200, 'next_exp': 28800},
  // 推荐接口要签名，给两把假钥匙
  'wbi_img': {
    'img_url': 'https://x/0123456789abcdef0123456789abcdef.png',
    'sub_url': 'https://x/fedcba9876543210fedcba9876543210.png',
  },
};

Map<String, dynamic> _arc(int i) => {
  'id': i,
  'goto': 'av',
  'bvid': 'BV1test$i',
  'title': '第 $i 个视频',
  'pic': '',
  'duration': 100 + i,
  'pubdate': 1766000000,
  'owner': {'mid': 9, 'name': '某个 UP'},
  'stat': {'view': 1000 * i},
};

bool _ready = false;

/// 接口全给假的
Future<void> _net(WidgetTester t) async {
  if (!_ready) {
    _ready = true;
    await t.runAsync(() => BiliApi.I.init());
    BiliApi.I.dio.interceptors.insert(
      0,
      InterceptorsWrapper(
        onRequest: (o, h) => h.resolve(
          Response(
            requestOptions: o,
            statusCode: 200,
            data: o.responseType == ResponseType.plain
                ? ''
                : <String, dynamic>{
                    'code': 0,
                    'data': <String, dynamic>{
                      if (o.uri.path.endsWith('interface/nav')) ..._me,
                      if (o.uri.path.endsWith('feed/rcmd'))
                        'item': [for (var i = 1; i < 9; i++) _arc(i)],
                    },
                  },
          ),
        ),
      ),
    );
  }
}

/// 整个主页
Future<void> _shell(WidgetTester t, {double scale = 1}) async {
  await _net(t);
  await t.pumpWidget(_app(const HomePage(), scale: scale));
  await _some(t, 8);
}

class _Web extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams p,
  ) => _WebCtl();
  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams p,
  ) => _WebNav();
  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams p,
  ) => _WebBox();
}

/// 网页控件收到过的话，最近的在后
final _webCalls = <String>[];

class _WebCtl
    with MockPlatformInterfaceMixin
    implements PlatformWebViewController {
  @override
  Future<bool> canGoBack() async => false;
  @override
  dynamic noSuchMethod(Invocation i) {
    _webCalls.add('${i.memberName}'.split('"')[1]);
    return Future<void>.value();
  }
}

class _WebNav
    with MockPlatformInterfaceMixin
    implements PlatformNavigationDelegate {
  static WebResourceErrorCallback? onErr;
  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback c) async =>
      onErr = c;
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

class _WebBox with MockPlatformInterfaceMixin implements PlatformWebViewWidget {
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

final _video = VideoItem(
  aid: 1000,
  bvid: 'BV1GJ411x7h7',
  title: '一个标题有点长的视频，看看两行会不会挤出去呢呢呢呢呢呢呢呢呢呢呢呢呢',
  upMid: 42,
  upName: '一个名字很长很长的UP主',
  pubTs: 1700000000,
  duration: '12:34',
  play: '1234567',
);
final _navInfo = NavInfo(
  true,
  123456789,
  '一头名字有点长的小猪',
  12.5,
  level: 5,
  curExp: 15000,
  nextExp: 28800,
);
const _q = QuizQ('1 + 1 等于几？题目也可以很长很长很长很长很长', ['一', '二', '三', '四'], 1, '因为', 3);

/// 一页一页推进来看的。iPhone 没有返回键，每一页都要自己有出路
final _pages = <String, Widget Function()>{
  '登录': () => const LoginPage(),
  '网页登录': () => const WebLoginPage(),
  '核对手机': () => const PhoneCheckPage(LoginPhoneCheck('a', 'b', 'risk', 'x')),
  '人机验证': () => const CaptchaPage(Captcha('a', 'b', 'c')),
  'AI 设置': () => const AiSettingsPage(),
  '插件': () => const McpPage(),
  '插件库': () => const DshHubPage(),
  '记忆': () => const MemoryPage(),
  '整篇改': () => const MemoryEditPage(),
  '以前的记忆': () => const MemoryOldsPage(),
  'Toy': () => const ToyHubPage(),
  '玩 Toy': () => const ToyPlayPage(
    work: ToyWork(
      id: 1,
      title: '一个名字很长很长很长很长的作品',
      category: 'game',
      plays: 3,
      url: 'https://www.bilibili.com/toy/abc/',
      slug: 'abc',
    ),
  ),
  '分享页': () => const SharePage(
    text: 'https://www.bilibili.com/video/BV1GJ411x7h7',
    myMid: 1,
  ),
  '订阅': () => const SubsPage(),
  '关键词订阅': () => const KwSubsPage(),
  'UP 规则': () => const UpRulesPage(),
  '更新': () => const UpdatePage(),
  '出错记录': () => const TroublePage(),
  '教程': () => const GuidePage(),
  '说明': () => const ManualPage(),
  '更新内容': () => const WhatsNewPage(),
  '互传': () => const LanPage(),
  '评论': () => CommentsPage(video: _video),
  '抓评论': () => CmtScrapePage(video: _video),
  '笔记本': () => NotebookPage(
    Notebook('1', '一个名字很长很长很长很长很长的笔记本', [const NbSrc('BV1', '课一')]),
  ),
  '笔记本们': () => const NotebooksPage(),
  '网课': () => LessonPage(_video, cid: 1),
  '网课们': () => const LessonsPage(),
  '课程': () => const CoursePage(seasonId: 1, title: '一门名字很长很长很长很长很长的课'),
  '错题重做': () => WrongReviewPage(items: [WrongQ('BV1', 1, '课', _q, 1)]),
  '错题本': () => const WrongBookPage(),
  '统计': () => const DlStatsPage(),
  '账号': () => const AccountsPage(),
  '手势': () => const GesturePage(),
  '开发者': () => const DevPage(),
  '诊断': () => const DiagnosisPage(),
  '视频搜索': () => const VideoSearchPage(keyword: '导数'),
  '讲题': () => const TutorPage(seed: '怎么做'),
  '拍题': () => const SnapPage(),
  '复习音频': () => const ReviewAudioPage(),
  '收藏整理': () => const FavSortPage(myMid: 1),
  '网课视频': () => const CourseVidsPage(),
  'AI 花费': () => const AiUsagePage(),
  '工具箱': () => const AssistHubPage(),
  '调研': () => const ResearchPage(topic: '导数'),
  '本地找': () => const LocalSearchPage(),
  '摘要': () => const DigestPage(),
  '片段': () => ClipPage(video: _video),
  '改稿件': () => EditMyVideoPage(video: _video),
  '选集': () => EpisodesPage(
    detail: VideoDetail(
      video: _video,
      pages: [
        for (var i = 1; i < 30; i++)
          VideoPart(cid: i, page: i, title: '第 $i 个分 P 的名字很长很长很长很长'),
      ],
    ),
    myMid: 1,
  ),
  '选收藏夹': () => const PickCourseFoldersPage(myMid: 1),
  '我的主页': () => MePage(nav: _navInfo, stat: const NavStat(12, 123456, 7)),
  '收藏夹': () => const FolderPage(
    folder: FavFolder(id: 1, title: '名字很长很长很长很长很长很长的收藏夹', count: 3),
    myMid: 1,
  ),
  '歌单': () => const PlaylistPage(id: 'x'),
  '歌': () => const SongListPage(
    title: '我喜欢',
    songs: [Song(title: '一首名字很长很长很长很长很长的歌', bvid: 'BV1')],
  ),
  '番剧': () => const PgcPage(seasonId: 1, title: '番'),
  '互动视频': () => SteinPage(video: _video),
  '学习这个': () => StudyPage(_video, cid: 1),
  '选 UP': () => const UpSelectPage(myMid: 1),
  'UP 投稿': () => VideosPage(
    up: UpInfo(mid: 1, name: '一个名字特别特别特别长的 UP 主', face: ''),
    myMid: 1,
  ),
  '背单词': () => const WordSessionPage(
    cards: [WordCard('abandon', '放弃', ex: 'He abandoned it.')],
    quiz: false,
    title: '今天的词',
  ),
  '考单词': () => const WordSessionPage(
    cards: [WordCard('abandon', '放弃')],
    quiz: true,
    title: '小测',
  ),
  '错词': () => const WrongWordsPage(),
  '正在听': () => const AudioPage(),
  '播放': () => PlayerPage.online(_video),
  '放本地': () => const PlayerPage.file('/no/such.mp4'),
  '分享卡片': () => ShareCardPage(video: _video),
  '备份': () => const BackupPage(),
  '合并缓存': () => const CachePage(),
  '已下载': () => const DownloadsPage(),
  '设置': () => const SettingsPage(),
  '外观': () => const ThemePage(),
  '不同': () => const IosNotesPage(),
  '明天': () => const PlanPage(),
  '高考': () => const GaokaoPage(),
  '计划': () => const StudyPlanPage(),
  '单词': () => const WordsPage(),
  '听歌区': () => const MusicHomePage(),
};

/// 从底下弹出来的、中间弹出来的
final _sheets = <String, Future<void> Function(BuildContext)>{
  '视频菜单': (c) => videoMenu(c, _video, 1),
  '投屏': (c) => showCastSheet(c, '一个很长很长的标题' * 4, const CastSource.file('/x')),
  '定时': (c) => showSleepSheet(c),
  '睡前': (c) => showBedtimeSheet(c, const []),
  '睡前设置': (c) => showBedtimeSettings(c),
  '睡前弹窗': (c) => showBedtimeDialog(c),
  '专注': (c) => showFocusStart(c),
  '队列': (c) => showQueueSheet(c),
  '每日': (c) => showDaily(c),
  '总结': (c) => showAiSummary(c, _video),
  '查词': (c) => showWordSheet(c, 'abandon', 'He abandoned it.'),
  '边看边测': (c) => showLiveQuizSettings(c),
  '小测': (c) => showStopQuiz(
    c,
    qs: Future.value(const [_q, _q]),
    bvid: 'BV1',
    cid: 1,
    title: '课',
    range: '0:00 - 5:00',
  ),
  '新内容': (c) => showWhatsNew(c),
  '下载': (c) => downloadFlow(c, [_video]),
  '文件': (c) =>
      fileSheet(c, title: '一个名字很长很长', paths: ['/a/一个名字很长很长很长很长很长的视频.mp4']),
  '文件们': (c) => fileSheet(c, title: '两个', paths: ['/a/b.mp3', '/a/c.mp3']),
  '全选中': (c) => confirmBatch(c, 3, [JobKind.video]),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    WebViewPlatform.instance = _Web();
    NetGuard.I.start();
    final dir = Directory.systemTemp.createTempSync('ios_ui').path;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir,
    );
    m.setMockMethodCallHandler(
      const MethodChannel('bili_helper/files'),
      (_) async => null,
    );
  });

  setUp(() async {
    Plat.ios = true;
    SharedPreferences.setMockInitialValues({
      'guestOk': true,
      'newsSeen': '99.0.0',
      'totalLikes': 123456,
      'totalCoins': 789,
      'totalDownloads': 4321,
      'ups': [
        '{"mid":1,"name":"短名","face":""}',
        '{"mid":2,"name":"一个名字特别特别特别长的 UP 主看看会不会溢出","face":""}',
      ],
    });
    await Store.I.init();
    Batch.I.jobs.clear();
    LoginWatch.I.hide();
  });
  tearDown(() => Plat.ios = false);

  group('左边缘往右划 = 返回', () {
    const page = ValueKey('second');

    Future<void> open(WidgetTester t, {bool still = false, Widget? w}) async {
      _screen(t, 393, 852, const EdgeInsets.only(top: 59, bottom: 34));
      await t.pumpWidget(_app(const Scaffold(body: Text('第一页')), still: still));
      _nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              w ??
              const Scaffold(
                key: page,
                body: Center(child: Text('第二页')),
              ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
    }

    Future<TestGesture> drag(WidgetTester t, double dx, {double x = 6}) async {
      final g = await t.startGesture(Offset(x, 420));
      await g.moveBy(const Offset(30, 0)); // 先过了「这是在划」的门槛
      await t.pump();
      await g.moveBy(Offset(dx, 0));
      await t.pump();
      return g;
    }

    testWidgets('页面跟着手指走，划过一半松手就回去', (t) async {
      await open(t);
      final g = await drag(t, 260);
      // 头一下的 30 算不算在内看手势什么时候认出来
      expect(t.getTopLeft(find.byKey(page)).dx, inInclusiveRange(258, 292));
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsNothing);
      expect(find.text('第一页'), findsOneWidget);
      expect(t.takeException(), isNull);
    }, variant: _ios);

    testWidgets('只划了一点点：弹回原处', (t) async {
      await open(t);
      final g = await drag(t, 90);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
      expect(t.getTopLeft(find.byKey(page)).dx, 0);
    }, variant: _ios);

    testWidgets('从屏幕中间开始划不算返回', (t) async {
      await open(t);
      final g = await drag(t, 180, x: 150);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
    }, variant: _ios);

    testWidgets('系统开了「减弱动态效果」也能划', (t) async {
      await open(t, still: true);
      final g = await drag(t, 260);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsNothing);
    }, variant: _ios);

    testWidgets('要先问一句的页面划不掉，左上角的返回照样有', (t) async {
      await open(
        t,
        w: PopScope(
          canPop: false,
          child: Scaffold(
            appBar: HueBar((z) => z.ai, title: const Text('第二页')),
          ),
        ),
      );
      final g = await drag(t, 260);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
      expect(find.byTooltip('返回'), findsOneWidget);
    }, variant: _ios);

    testWidgets('安卓版不变：划不动', (t) async {
      Plat.ios = false;
      await open(t);
      final g = await drag(t, 260);
      expect(t.getTopLeft(find.byKey(page)).dx, 0);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
    });
  });

  for (final (name, w, h, pad) in _screens) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('$name（字号 ×$scale）：主要页面都不溢出', (t) async {
        _screen(t, w, h, pad);
        for (final p in <Widget>[
          _home(status: '没问到登录状态：这一行也可能很长很长很长很长很长'),
          const Scaffold(body: TasksTab()),
          Scaffold(body: UpsTab(myMid: 1, onGoTasks: () {})),
          const MusicHomePage(),
          const NotebooksPage(),
          const WordsPage(),
          const GaokaoPage(),
          const StudyPlanPage(),
          const LessonsPage(),
          const ThemePage(),
          const PlanPage(),
          const IosNotesPage(),
          const SettingsPage(),
          for (final c in catsHere(SettingsCat.values))
            SettingsCategoryPage(cat: c),
        ]) {
          await t.pumpWidget(_app(p, scale: scale));
          await _some(t);
          expect(t.takeException(), isNull, reason: '${p.runtimeType}');
          await _close(t);
          expect(t.takeException(), isNull, reason: '${p.runtimeType} 关掉时');
        }
      }, variant: _ios);
    }

    testWidgets('$name：整个主页，五个标签都点得到', (t) async {
      _screen(t, w, h, pad);
      await _shell(t);
      final dock = find.byType(MzDock);
      expect(dock, findsOneWidget);
      for (var i = 1; i < 5; i++) {
        t.widget<MzDock>(dock).onTap(i);
        await _some(t);
        expect(t.takeException(), isNull, reason: '第 $i 个标签');
      }
      // 底下那条横线的地方不放字
      final label = find.descendant(of: dock, matching: find.text('任务'));
      if (label.evaluate().isNotEmpty) {
        expect(t.getRect(label).bottom, lessThanOrEqualTo(h - pad.bottom));
      }
      await _close(t);
    }, variant: _ios);

    testWidgets('$name：搜索框弹出键盘，不挤爆，输入的地方露在键盘上面', (t) async {
      _screen(t, w, h, pad);
      await _shell(t);
      t.widget<MzDock>(find.byType(MzDock)).onAction();
      await _some(t);
      final box = find.descendant(
        of: find.byType(Composer),
        matching: find.byType(EditableText),
      );
      final kb = w > h ? 209.0 : math.min(h * 0.5, 335.0);
      // 键盘高度在动画里会冲过头，有一瞬间比屏幕还高，或者是负的
      for (final k in [0.0, kb / 2, 5e40, kb, -5e40, 0.0, kb]) {
        t.view.viewInsets = FakeViewPadding(bottom: k);
        await t.pump();
        expect(t.takeException(), isNull, reason: '键盘高 $k');
      }
      await _some(t);
      expect(box, findsOneWidget);
      expect(t.getRect(box).bottom, lessThanOrEqualTo(h - kb));
      expect(t.getRect(box).top, greaterThanOrEqualTo(pad.top));
      expect(t.takeException(), isNull);
      await _close(t);
    }, variant: _ios);
  }

  testWidgets('主页开着时横过来再竖回去：换控制器不报错', (t) async {
    _screen(t, 375, 667, const EdgeInsets.only(top: 20));
    await _shell(t);
    for (final (w, h) in [(667.0, 375.0), (375.0, 667.0), (320.0, 568.0)]) {
      t.view.physicalSize = Size(w, h) * t.view.devicePixelRatio;
      await _some(t);
      expect(t.takeException(), isNull, reason: '$w × $h');
    }
    await _close(t);
  }, variant: _ios);

  testWidgets('收键盘的动画冲过头、键盘高度是负数：输入条照样画得出来', (t) async {
    _screen(t, 393, 852, const EdgeInsets.only(top: 59, bottom: 34));
    await t.pumpWidget(
      _app(
        Scaffold(
          body: const SizedBox.expand(),
          bottomNavigationBar: Composer(onSubmit: (_) {}),
        ),
      ),
    );
    for (final h in [336.0, 12.0, -3.5, 5e40, 0.0]) {
      t.view.viewInsets = FakeViewPadding(bottom: h);
      await t.pump();
      expect(t.takeException(), isNull, reason: '键盘高 $h');
    }
  }, variant: _ios);

  testWidgets('往上滚以后，状态栏那条有底色；滚回去就收起来；安卓没有', (t) async {
    final top = find.byType(TopStrip);
    double seen() => t
        .widget<AnimatedOpacity>(
          find.descendant(of: top, matching: find.byType(AnimatedOpacity)).last,
        )
        .opacity;
    _screen(t, 320, 568, const EdgeInsets.only(top: 20));
    await t.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (c) => TopStrip(
              hue: c.mz.home,
              child: ListView(
                children: [for (var i = 0; i < 40; i++) Text('第 $i 行')],
              ),
            ),
          ),
        ),
      ),
    );
    expect(seen(), 0);
    await t.drag(find.byType(ListView), const Offset(0, -200));
    await _some(t);
    expect(seen(), 1);
    await t.drag(find.byType(ListView), const Offset(0, 400));
    await _some(t);
    expect(seen(), 0);
    Plat.ios = false;
    await t.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (c) => TopStrip(hue: c.mz.home, child: const Text('安卓')),
          ),
        ),
      ),
    );
    expect(
      find.descendant(of: top, matching: find.byType(Stack)),
      findsNothing,
    );
  }, variant: _ios);

  group('设置', () {
    testWidgets('没有「自动化」那一类，有「iPhone 版的不同」，点得开', (t) async {
      _screen(t, 393, 1900, const EdgeInsets.only(top: 59, bottom: 34));
      await t.pumpWidget(_app(const SettingsPage()));
      await _some(t);
      expect(find.byKey(const ValueKey('cat_auto')), findsNothing);
      for (final c in SettingsCat.values) {
        if (c == SettingsCat.auto) continue;
        expect(find.byKey(ValueKey('cat_${c.name}')), findsOneWidget);
      }
      await t.tap(find.byKey(const ValueKey('iosNotes')));
      await t.pumpAndSettle();
      expect(find.byType(IosNotesPage), findsOneWidget);
      await _close(t);
    }, variant: _ios);

    testWidgets('只有安卓、电脑才有的项和说法一个都不出现', (t) async {
      _screen(t, 393, 7000, const EdgeInsets.only(top: 59, bottom: 34));
      const no = [
        '电池优化',
        '自启动',
        '悬浮窗',
        '通知栏',
        '画中画',
        '所有文件访问',
        'Keystore',
        'Movies/',
        'APK',
        '小米',
        '华为',
        '托盘',
        '巡检',
        '自动点赞',
        '自动投币',
      ];
      final all = <String>[];
      for (final c in catsHere(SettingsCat.values)) {
        await t.pumpWidget(_app(SettingsCategoryPage(cat: c)));
        await _some(t);
        all.addAll(_texts(t));
        await _close(t);
      }
      for (final w in no) {
        expect(all.where((s) => s.contains(w)), isEmpty, reason: w);
      }
      expect(all, contains('只读模式'), reason: '从「自动化」挪过来的，不能丢');
      expect(all, contains('下载存在哪'));
      expect(all, isNot(contains('下载目录')));
    }, variant: _ios);

    testWidgets('搜「悬浮窗」会带到说明那一条，搜「投币」搜不出开关', (t) async {
      _screen(t, 393, 1900, const EdgeInsets.only(top: 59, bottom: 34));
      await t.pumpWidget(_app(const SettingsPage()));
      await _some(t);
      final box = find.byKey(const ValueKey('settingsSearch'));
      await t.enterText(box, '悬浮窗');
      await _some(t);
      expect(find.byKey(const ValueKey('iosNotes')), findsOneWidget);
      expect(find.byKey(const ValueKey('talkEntry')), findsNothing);
      await t.enterText(box, '投币');
      await _some(t);
      expect(find.text('自动投币'), findsNothing);
      await _close(t);
    }, variant: _ios);

    testWidgets('安卓版照旧：七类都在，没有 iPhone 那一条', (t) async {
      Plat.ios = false;
      _screen(t, 393, 1900, const EdgeInsets.only(top: 28, bottom: 16));
      await t.pumpWidget(_app(const SettingsPage()));
      await _some(t);
      for (final c in SettingsCat.values) {
        expect(find.byKey(ValueKey('cat_${c.name}')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('iosNotes')), findsNothing);
      await _close(t);
    });
  });

  testWidgets('「iPhone 版的不同」：每一条都写在页面上', (t) async {
    _screen(t, 393, 2400, const EdgeInsets.only(top: 59, bottom: 34));
    await t.pumpWidget(_app(const IosNotesPage()));
    await _some(t);
    for (final n in iosNotes) {
      expect(find.text(n.title), findsOneWidget);
      expect(find.text(n.text), findsOneWidget);
    }
    expect(iosNotes.map((n) => n.title).toSet().length, iosNotes.length);
    expect(iosNotes.any((n) => n.cant), isTrue);
    expect(iosNotes.any((n) => !n.cant), isTrue);
    await _close(t);
  }, variant: _ios);

  testWidgets('主页：没有巡检、@、点赞投币的数，状态照样看得到', (t) async {
    _screen(t, 393, 2600, const EdgeInsets.only(top: 59, bottom: 34));
    await t.pumpWidget(_app(_home(status: '登录过期了，重新扫一次码就好')));
    await _some(t);
    for (final s in ['自动巡检', '巡检计划', '累计战绩', '@ 名单', '累计点赞', '累计投币']) {
      expect(find.text(s), findsNothing, reason: s);
    }
    expect(find.text('累计下载'), findsOneWidget);
    expect(find.text('喜欢的歌'), findsOneWidget);
    expect(find.byKey(const ValueKey('homeStatus')), findsOneWidget);
    await _close(t);
  }, variant: _ios);

  testWidgets('UP 页：只能一起下载，没有全部点赞 / 投币', (t) async {
    _screen(t, 393, 852, const EdgeInsets.only(top: 59, bottom: 34));
    await t.pumpWidget(
      _app(Scaffold(body: UpsTab(myMid: 1, onGoTasks: () {}))),
    );
    await _some(t);
    expect(_texts(t).where((s) => s.contains('投币')), isEmpty);
    await t.tap(find.text('一键处理全部'));
    await t.pumpAndSettle();
    expect(find.text('全部下载…'), findsOneWidget);
    expect(find.text('全部点赞'), findsNothing);
    expect(find.text('全部投币'), findsNothing);
    await _close(t);
  }, variant: _ios);

  test('明天预告：不提巡检，说清楚切走就不跑', () {
    final l = planLines(now: DateTime(2027, 1, 1, 9));
    expect(l.where((s) => s.contains('巡检')), isEmpty);
    expect(l.last, contains('iPhone'));
    Plat.ios = false;
    final a = planLines(now: DateTime(2027, 1, 1, 9));
    expect(a.first, '定时巡检：没开');
    expect(a.last, contains('手机上要 App 开着'));
  });

  testWidgets('外观：不给选「壁纸取色」', (t) async {
    _screen(t, 393, 1600, const EdgeInsets.only(top: 59, bottom: 34));
    await t.pumpWidget(_app(const ThemePage()));
    await _some(t);
    expect(find.byKey(const ValueKey('style-miao')), findsOneWidget);
    expect(find.byKey(const ValueKey('style-wallpaper')), findsNothing);
    expect(find.byKey(const ValueKey('style-catppuccin')), findsOneWidget);
    await _close(t);
  }, variant: _ios);

  test('从安卓备份里带来的「壁纸取色」换成自选色，颜色留着', () async {
    SharedPreferences.setMockInitialValues({
      'miaoSkin': true,
      'themeStyle': 'wallpaper',
      'themeSeed': 'ff2bb673',
    });
    await Store.I.init();
    await ThemeCtl.I.load();
    expect(ThemeCtl.I.prefs.style, AppStyle.custom);
    expect(ThemeCtl.I.prefs.seed, const Color(0xFF2BB673));
    await ThemeCtl.I.update(
      ThemeCtl.I.prefs.copyWith(style: AppStyle.wallpaper),
    );
    expect(ThemeCtl.I.prefs.style, AppStyle.custom);
    await ThemeCtl.I.update(const ThemePrefs());
  });

  test('缺的字用苹方简体补，安卓不受影响', () {
    final t = appTheme(Brightness.light);
    expect(t.textTheme.bodyMedium!.fontFamilyFallback, contains('PingFang SC'));
    expect(titleFallback, contains('PingFang SC'));
    Plat.ios = false;
    final a = appTheme(Brightness.light);
    expect(a.textTheme.bodyMedium!.fontFamilyFallback ?? const [], isEmpty);
    expect(titleFallback, serifFallback);
  });

  testWidgets('长按菜单是中文的', (t) async {
    late BuildContext c;
    await t.pumpWidget(
      _app(
        Builder(
          builder: (context) {
            c = context;
            return const SizedBox();
          },
        ),
      ),
    );
    expect(CupertinoLocalizations.of(c).pasteButtonLabel, '粘贴');
    expect(CupertinoLocalizations.of(c).selectAllButtonLabel, '全选');
    expect(WidgetsLocalizations.of(c).lookUpButtonLabel, '查询');
    expect(MaterialLocalizations.of(c).backButtonTooltip, '返回');
  }, variant: _ios);

  testWidgets('数字键盘没有回车：拖一下列表就收起来', (t) async {
    _screen(t, 393, 852, const EdgeInsets.only(top: 59, bottom: 34));
    final f = FocusNode();
    addTearDown(f.dispose);
    await t.pumpWidget(
      _app(
        Scaffold(
          body: ListView(
            children: [
              TextField(focusNode: f, keyboardType: TextInputType.number),
              for (var i = 0; i < 40; i++) ListTile(title: Text('第 $i 行')),
            ],
          ),
        ),
      ),
    );
    await t.tap(find.byType(TextField));
    await t.pump();
    expect(f.hasFocus, isTrue);
    await t.drag(find.text('第 5 行'), const Offset(0, -120));
    await t.pumpAndSettle();
    expect(f.hasFocus, isFalse);
  }, variant: _ios);

  // ---------------- 每一页、每个弹窗都有出路 ----------------
  for (final (name, w, h, pad, scale) in const [
    ('SE 一代大字', 320.0, 568.0, EdgeInsets.only(top: 20), 1.3),
    ('灵动岛', 393.0, 852.0, EdgeInsets.only(top: 59, bottom: 34), 1.0),
    (
      '灵动岛横屏',
      852.0,
      393.0,
      EdgeInsets.only(left: 59, right: 59, bottom: 21),
      1.0,
    ),
  ]) {
    for (final e in _pages.entries) {
      testWidgets('$name：${e.key}，看得见返回，划得回去', (t) async {
        _screen(t, w, h, pad);
        await _net(t);
        await t.pumpWidget(
          _app(const Scaffold(body: Text('第一页')), scale: scale),
        );
        final page = e.value();
        unawaited(
          _nav.currentState!.push(
            MaterialPageRoute<void>(builder: (_) => page),
          ),
        );
        await _some(t);
        expect(t.takeException(), isNull, reason: '打开时');
        expect(find.byWidget(page), findsOneWidget, reason: '自己关掉了');
        final back = [
          for (final f in [
            find.byType(BackButton),
            find.byType(CloseButton),
            find.byTooltip('返回'),
            find.byTooltip('收起'),
            find.text('跳过'),
          ])
            ...f.hitTestable().evaluate(),
        ];
        expect(back, isNotEmpty, reason: '没有看得见、按得到的返回');
        final r = t.getRect(find.byWidget(back.first.widget).first);
        expect(r.top, greaterThanOrEqualTo(pad.top), reason: '返回在刘海底下');
        final g = await t.startGesture(Offset(pad.left + 5, h * 0.6));
        await g.moveBy(const Offset(30, 0));
        await t.pump();
        await g.moveBy(Offset(w * 0.7, 0));
        await t.pump();
        await g.up();
        await _some(t);
        expect(t.takeException(), isNull, reason: '划的时候');
        if (find.byWidget(page).evaluate().isNotEmpty) {
          // 要先退里面的网页、正在听自己用左右划：划不掉可以，按钮得管用
          expect(['玩 Toy', '正在听'], contains(e.key), reason: '划不回去');
          await t.tapAt(r.center);
          await _some(t);
          expect(find.byWidget(page), findsNothing, reason: '点了返回没反应');
        }
        await _close(t);
        expect(t.takeException(), isNull, reason: '关掉时');
      }, variant: _ios);
    }

    for (final e in _sheets.entries) {
      testWidgets('$name：弹出「${e.key}」，不伸到刘海底下，关得掉', (t) async {
        _screen(t, w, h, pad);
        await _net(t);
        await t.pumpWidget(
          _app(const Scaffold(body: Text('第一页')), scale: scale),
        );
        unawaited(e.value(t.element(find.text('第一页'))));
        await _some(t);
        expect(t.takeException(), isNull);
        expect(_nav.currentState!.canPop(), isTrue, reason: '没弹出来');
        final sheet = find.byType(BottomSheet);
        if (sheet.evaluate().isNotEmpty) {
          final r = t.getRect(sheet.first);
          expect(r.top, greaterThanOrEqualTo(pad.top), reason: '$r');
          // 抓着上面那道横条往下拖
          await t.dragFrom(Offset(r.center.dx, r.top + 22), Offset(0, h * 0.8));
        } else {
          // 中间弹出来的：总有个按钮
          final b = find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byWidgetPredicate((x) => x is ButtonStyleButton),
          );
          await t.tap(b.hitTestable().last);
        }
        await _some(t);
        expect(_nav.currentState!.canPop(), isFalse, reason: '关不掉');
        expect(t.takeException(), isNull);
        await _close(t);
      }, variant: _ios);
    }
  }

  group('划着返回，碰上别的事', () {
    Future<Widget> open(WidgetTester t) async {
      _screen(t, 393, 852, const EdgeInsets.only(top: 59, bottom: 34));
      await t.pumpWidget(_app(const Scaffold(body: Text('第一页'))));
      const page = Scaffold(body: Center(child: Text('第二页')));
      unawaited(
        _nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => page)),
      );
      return page;
    }

    Future<TestGesture> drag(WidgetTester t, double dx) async {
      final g = await t.startGesture(const Offset(6, 420));
      await g.moveBy(const Offset(30, 0));
      await t.pump();
      await g.moveBy(Offset(dx, 0));
      await t.pump();
      return g;
    }

    testWidgets('页面还没推完就划：不理，也不出错', (t) async {
      await open(t);
      await t.pump();
      await t.pump(const Duration(milliseconds: 120));
      final g = await drag(t, 250);
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsOneWidget);
      expect(_nav.currentState!.userGestureInProgress, isFalse);
      expect(t.takeException(), isNull);
    }, variant: _ios);

    testWidgets('划到一半页面自己关了（登录成功那种）：照样回到第一页', (t) async {
      await open(t);
      await t.pumpAndSettle();
      final g = await drag(t, 60);
      _nav.currentState!.pop();
      await t.pump(const Duration(milliseconds: 50));
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('第二页'), findsNothing);
      expect(find.text('第一页'), findsOneWidget);
      expect(_nav.currentState!.userGestureInProgress, isFalse);
      expect(t.takeException(), isNull);
    }, variant: _ios);

    testWidgets('划到一半弹了个框：框还在，页面也没卡在半路', (t) async {
      await open(t);
      await t.pumpAndSettle();
      final g = await drag(t, 60);
      unawaited(
        showDialog<void>(
          context: t.element(find.text('第二页')),
          builder: (_) => const AlertDialog(title: Text('问一句')),
        ),
      );
      await t.pump(const Duration(milliseconds: 50));
      await g.up();
      await t.pumpAndSettle();
      expect(find.text('问一句'), findsOneWidget);
      _nav.currentState!.pop();
      await t.pumpAndSettle();
      expect(t.getTopLeft(find.byType(Scaffold).last).dx, 0);
      expect(_nav.currentState!.userGestureInProgress, isFalse);
      expect(t.takeException(), isNull);
    }, variant: _ios);
  });

  group('网页控件', () {
    Future<void> open(WidgetTester t, Widget w) async {
      _screen(t, 393, 852, const EdgeInsets.only(top: 59, bottom: 34));
      await _net(t);
      await t.pumpWidget(_app(const Scaffold(body: Text('第一页'))));
      _webCalls.clear();
      unawaited(
        _nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => w)),
      );
      await _some(t);
    }

    WebResourceError oops(int code) => WebResourceError(
      errorCode: code,
      description: '坏了',
      isForMainFrame: true,
    );

    for (final (name, page, again) in [
      ('网页登录', _pages['网页登录']!, '再试一次'),
      ('玩 Toy', _pages['玩 Toy']!, '重试'),
    ]) {
      testWidgets('$name：跳转取消不算打不开；头一次没打开，再试是从头开', (t) async {
        await open(t, page());
        _WebNav.onErr!(oops(-999));
        _WebNav.onErr!(oops(102));
        await _some(t);
        expect(find.text(again), findsNothing);
        _WebNav.onErr!(oops(-1009));
        await _some(t);
        _webCalls.clear();
        await t.tap(find.text(again));
        await _some(t);
        // 一次都没打开过的页面，reload 在 iPhone 上没反应
        expect(_webCalls, contains('loadRequest'));
        expect(_webCalls, isNot(contains('reload')));
        expect(find.text(again), findsNothing);
        await _close(t);
      }, variant: _ios);
    }

    testWidgets('玩 Toy：另有一个直接关掉的', (t) async {
      await open(t, _pages['玩 Toy']!());
      await t.tap(find.byTooltip('不玩了'));
      await _some(t);
      expect(find.text('第一页'), findsOneWidget);
      expect(_nav.currentState!.canPop(), isFalse);
      await _close(t);
    }, variant: _ios);

    testWidgets('人机验证：信箱装好了才放网页', (t) async {
      await open(t, _pages['人机验证']!());
      expect(
        _webCalls.indexOf('loadHtmlString'),
        greaterThan(_webCalls.indexOf('addJavaScriptChannel')),
      );
      await _close(t);
    }, variant: _ios);
  });
}
