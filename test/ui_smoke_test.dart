// 界面冒烟测试：不联网，用假数据把新皮肤的各个页面在小屏手机尺寸上画一遍，
// 有布局溢出（黄黑条）或异常就直接失败。
import 'package:bili_helper/ai.dart';
import 'package:bili_helper/dsh.dart';
import 'package:bili_helper/mcp.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/pages/ai_chat_page.dart';
import 'package:bili_helper/pages/dsh_page.dart';
import 'package:bili_helper/pages/home_tab.dart';
import 'package:bili_helper/pages/me_page.dart';
import 'package:bili_helper/pages/tasks_tab.dart';
import 'package:bili_helper/pages/ups_tab.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VideoItem _v(int i, {String title = '一个标题有点长的视频，看看两行会不会挤出去呢呢呢呢呢呢呢'}) =>
    VideoItem(
      aid: 1000 + i,
      bvid: 'BV1xx$i',
      title: title,
      upMid: 42,
      upName: '一个名字很长很长的UP主',
      pubTs: 1700000000,
      duration: '12:34',
      play: '1234567',
    );

Widget _app(Widget child, {Brightness b = Brightness.light}) =>
    MaterialApp(theme: appTheme(b), home: child);

Future<void> _phone(WidgetTester t, {double w = 360, double h = 780}) async {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'ups': [
        '{"mid":1,"name":"短名","face":""}',
        '{"mid":2,"name":"一个名字特别特别特别长的 UP 主看看会不会溢出","face":""}',
      ],
      'totalLikes': 123456,
      'totalCoins': 789,
      'totalDownloads': 4321,
      'totalRuns': 56,
      'logs': ['12-11 10:00 巡检完成：点赞 3，投币 1', '12-11 09:00 开始巡检'],
    });
    await Store.I.init();
    Batch.I.jobs.clear();
  });

  for (final b in Brightness.values) {
    testWidgets('概览页（${b.name}）', (t) async {
      await _phone(t);
      final nav = NavInfo(
        true,
        123456789,
        '一头秀猪的小号名字有点长',
        1234.5,
        level: 5,
        curExp: 15000,
        nextExp: 28800,
        vipStatus: 1,
        vipLabel: '年度大会员',
      );
      await t.pumpWidget(
        _app(
          Scaffold(
            body: HomeDashboard(
              nav: nav,
              reward: DailyReward(true, false, true, 20),
              status: '巡检中… 第 3 / 12 个视频，这一行状态文字也可能很长很长很长',
              onRefresh: () async {},
              onRun: () {},
              onSettings: () {},
              onTab: (_) {},
            ),
          ),
          b: b,
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('累计投币'), findsOneWidget);
      expect(find.text('自动巡检'), findsOneWidget);
      expect(find.text('我的主页'), findsOneWidget);
      // 扇形票卡左右拖：每一张都要画得下
      for (var i = 0; i < 4; i++) {
        await t.drag(find.byType(PageView).first, const Offset(-260, 0));
        await t.pump(const Duration(milliseconds: 700));
      }
      await t.pump(const Duration(seconds: 2));
      // 滚到底，下面的卡片也要画出来
      await t.drag(find.byType(Scrollable).first, const Offset(0, -2000));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('日志'), findsOneWidget);
    });
  }

  testWidgets('我的主页（不联网，各栏应显示错误 / 空状态而不是崩）', (t) async {
    await _phone(t);
    final nav = NavInfo(true, 123456789, '一头秀猪的小号名字有点长', 1234.5, level: 5);
    await t.pumpWidget(
      _app(MePage(nav: nav, stat: const NavStat(12, 123456, 7))),
    );
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('历史'), findsOneWidget);
    expect(find.text('12.3万'), findsOneWidget);
    for (final tab in ['稍后再看', '投币', '点赞', '收藏夹', '订阅合集', '我的投稿', '已购课程']) {
      // 底部操作栏里也有「点赞」「投币」，只点顶上 TabBar 里的
      await t.tap(
        find.descendant(of: find.byType(TabBar), matching: find.text(tab)),
      );
      await t.pump(const Duration(milliseconds: 600));
      await t.pump(const Duration(milliseconds: 600));
    }
  });

  testWidgets('我的主页 · 视频列表多选', (t) async {
    await _phone(t);
    final feed = PageFeed(
      (pn) async => ([for (var i = 0; i < 6; i++) _v(pn * 10 + i)], false, 6),
    );
    await t.pumpWidget(
      _app(Scaffold(body: FeedView(feed: feed, myMid: 1, showUp: true))),
    );
    await t.pump(const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 600)); // 卡片弹完才进读屏
    expect(find.byType(VideoCard), findsWidgets);
    await t.tap(find.bySemanticsLabel(RegExp('^选中：')).first);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(SelectionBar), findsOneWidget);
    expect(find.textContaining('已选 1'), findsOneWidget);
  });

  testWidgets('UP 页', (t) async {
    await _phone(t);
    await t.pumpWidget(
      _app(Scaffold(body: UpsTab(myMid: 1, onGoTasks: () {}))),
    );
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('一键处理全部'), findsOneWidget);
    expect(find.text('短名'), findsOneWidget);
  });

  testWidgets('任务页：各种状态', (t) async {
    await _phone(t);
    final states = JobState.values;
    final kinds = [
      JobKind.video,
      JobKind.mp3,
      JobKind.like,
      JobKind.coin,
      JobKind.cover,
      JobKind.face,
      JobKind.subtitle,
    ];
    for (var i = 0; i < states.length; i++) {
      final j = Job(_v(i), kinds[i % kinds.length]);
      j.state = states[i];
      j.msg = i.isEven ? '这是一条很长的状态说明，看看会不会把存根挤歪掉' : '';
      if (j.state == JobState.running) j.progress = 0.42;
      if (j.state == JobState.done)
        j.files.add('/storage/emulated/0/Movies/a.mp4');
      Batch.I.jobs.add(j);
    }
    await t.pumpWidget(_app(const Scaffold(body: TasksTab())));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('任务'), findsOneWidget);
    await t.drag(find.byType(Scrollable).last, const Offset(0, -1500));
    await t.pump(const Duration(milliseconds: 300));
    Batch.I.jobs.clear();
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('双列视频卡（字号 ×$scale）', (t) async {
      await _phone(t);
      final items = [
        for (var i = 0; i < 8; i++) _v(i, title: i.isEven ? '短标题' : '长' * 60),
      ];
      await t.pumpWidget(
        MaterialApp(
          theme: appTheme(Brightness.light),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 780),
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: Builder(
              builder: (context) => Scaffold(
                body: GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate: videoGridDelegate(context),
                  itemCount: items.length,
                  itemBuilder: (_, i) => VideoCard(
                    items[i],
                    showUp: true,
                    selected: i == 1,
                    onTap: () {},
                  ),
                ),
                bottomNavigationBar: SelectionBar(
                  onAct: (_) {},
                  onDownload: () {},
                  onAt: () {},
                  count: 3,
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byType(VideoCard), findsWidgets);
    });
  }

  testWidgets('列表行 + 底栏', (t) async {
    await _phone(t);
    await t.pumpWidget(
      _app(
        Scaffold(
          body: ListView(
            children: [
              VideoTile(
                _v(1),
                selected: false,
                onTap: () {},
                showUp: true,
                extra: '第 1 个 · 当前',
              ),
              VideoTile(_v(2), selected: true, onTap: () {}),
            ],
          ),
          bottomNavigationBar: FloatingNav(
            index: 3,
            onTap: (_) {},
            items: const [
              NavItem(
                Icons.space_dashboard_outlined,
                Icons.space_dashboard,
                '概览',
              ),
              NavItem(Icons.people_outline, Icons.people, 'UP 主'),
              NavItem(Icons.explore_outlined, Icons.explore, '发现'),
              NavItem(
                Icons.receipt_long_outlined,
                Icons.receipt_long,
                '任务',
                badge: 12,
              ),
            ],
            actionIcon: Icons.search_rounded,
            actionTip: '搜视频',
            onAction: () {},
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('概览'), findsOneWidget);
  });

  for (final b in Brightness.values) {
    testWidgets('AI 对话页（${b.name}）', (t) async {
      await _phone(t);
      AiConfig.current = AiConfig(
        base: 'https://x',
        key: 'k',
        model: 'a-very-long-model-name-to-test-ellipsis-v1',
      );
      final ag = AiAgent.I;
      ag.cur = null;
      Widget page() => _app(
        Scaffold(
          body: AiChatView(
            uname: '一个名字很长很长的用户',
            onSettings: () {},
            onPlus: () {},
            onMode: () {},
          ),
        ),
        b: b,
      );
      await t.pumpWidget(page());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('一句话交给我'), findsOneWidget);

      ag.cur = AiChat('1', title: '测试')
        ..msgs.addAll([
          AiMsg('user', '把某某UP所有视频的字幕和封面下载下来，然后总结一下'),
          AiMsg(
            'assistant',
            '好的，我先找一下这个 UP。',
            calls: [
              const AiCall('c1', 'find_up', {'name': '某某UP'}),
            ],
          ),
          AiMsg('tool', 'mid=1 名字=某某UP', callId: 'c1', name: 'find_up'),
          AiMsg(
            'assistant',
            '## 总结\n- **第一点**：很长很长很长很长很长很长很长很长很长很长的一段\n1. `BV1xx` 第二点',
          ),
          AiMsg('note', ''),
          AiMsg('error', '模型接口出错（401）：invalid key'),
        ]);
      ag.ask = AiAsk('下载 字幕 + 封面', '「某某UP」的 120 个视频：\n·一个标题有点长的视频\n…');
      ag.notifyListeners();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('确认执行'), findsOneWidget);
      await t.tap(find.text('找 UP：某某UP'));
      await t.pump(const Duration(milliseconds: 300));
      ag.ask = null;
      ag.cur = null;
    });
  }

  testWidgets('AI 模型设置页', (t) async {
    await _phone(t);
    await t.pumpWidget(_app(const AiSettingsPage()));
    await t.pump(const Duration(milliseconds: 300));
    // v1.4-C1：多了「小活用的模型」一栏；新界面分了三组，它在第三组，滚过去看
    await t.scrollUntilVisible(
      find.text('小活用的模型（可空）'),
      120,
      scrollable: _vScroll(),
    );
    expect(find.text('小活用的模型（可空）'), findsOneWidget);
    await t.scrollUntilVisible(find.text('测试连接'), 200, scrollable: _vScroll());
    expect(find.text('测试连接'), findsOneWidget);
    await t.drag(find.byType(ListView).first, const Offset(0, 3000));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Azure OpenAI'));
    await t.pump(const Duration(milliseconds: 300));
    await t.scrollUntilVisible(
      find.text('api-version'),
      200,
      scrollable: _vScroll(),
    );
    expect(find.text('api-version'), findsOneWidget);
    expect(find.text('小活用的部署名（可空）'), findsOneWidget);
  });

  testWidgets('AI 插件页 + 市场', (t) async {
    await _phone(t);
    Mcp.servers
      ..clear()
      ..add(
        McpServer(
          id: 'a',
          name: '一个名字特别特别特别长的插件服务器名字',
          url: 'https://x',
          tools: [
            for (var i = 0; i < 9; i++)
              AiTool('tool_with_long_name_$i', '', const {}),
          ],
        ),
      );
    await t.pumpWidget(_app(const McpPage()));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('百度地图'), findsOneWidget);
    expect(find.text('Dsh 插件库'), findsOneWidget);
    Mcp.servers.clear();
  });

  testWidgets('Dsh 插件库页（用假目录，不联网）', (t) async {
    await _phone(t);
    Dsh.items = [
      for (var i = 0; i < 30; i++)
        DshPlugin(
          slug: 'dsh-plugin-with-a-very-long-slug-name-$i',
          name: i == 0 ? 'DSH MCP Bridge 一个名字特别特别长的桥接插件' : '',
          desc: i == 0
              ? 'Expose DeepSeek Harness tools as a standard MCP server，很长很长的简介看看会不会溢出'
              : 'B站 相关插件 $i',
          topics: i == 0 ? const ['mcp', 'bridge'] : const [],
          repo: 'someone/repo$i',
          stars: 100000 - i,
        ),
    ];
    Dsh.fetchedAt = DateTime.now();
    await t.pumpWidget(_app(const DshHubPage()));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('30 个插件'), findsOneWidget);
    await t.tap(find.text('MCP 桥接'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('1 个插件'), findsOneWidget);
    await t.tap(find.textContaining('一个名字特别特别长'));
    await t.pumpAndSettle();
    expect(find.text('装好后连接'), findsOneWidget);
    Dsh.items = [];
    Dsh.fetchedAt = null;
  });

  test('AI 设置项：范围校验', () {
    final s = aiSettings.firstWhere((e) => e.key == 'dlQn');
    expect(s.apply(999), isNotNull);
    expect(aiSettings.map((e) => e.key).toSet().length, aiSettings.length);
  });
}

/// 页面主体那个竖着滚的列表（不是横着的标签条）
Finder _vScroll() => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .first;
