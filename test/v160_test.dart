// v1.6.0：设置拆成「设置中心」（搜索 + 7 个分类页）；版本号只写一处
import 'dart:io';

import 'package:bili_helper/batch.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/version.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(
  Widget child, {
  Brightness b = Brightness.light,
  AppStyle s = AppStyle.warm,
}) => MaterialApp(
  theme: appTheme(b, prefs: ThemePrefs(style: s)),
  home: child,
);

Future<void> _phone(WidgetTester t, {double w = 360, double h = 780}) async {
  t.view.physicalSize = Size(w * 3, h * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

/// 原来一长页里的每一项（v1.5.2），拆完以后都还要找得到
const _oldTitles = [
  '主题风格',
  'AI 模型',
  '主页用 AI 对话模式',
  'AI 插件（MCP）',
  '自动压缩上下文',
  '自动点赞',
  '自动投币',
  '每天最多自动投币',
  '每个视频投几个币',
  '保留硬币',
  '每位 UP 看最新几个',
  '每次最多处理几个',
  '打开 App 时自动巡检',
  '开着 App 时定时巡检',
  '自动做每日任务',
  '批量操作间隔',
  '评论 @ 间隔',
  '清晰度',
  '视频编码',
  '无损 / 杜比音轨',
  'MP3 码率',
  '多 P 视频全部下载',
  '字幕格式',
  '没有人工字幕时用 AI 字幕',
  '画质 / 格式怎么选？',
  '视频格式',
  '封面嵌进视频',
  '写入章节',
  '写 NFO（Jellyfin / Emby / Kodi）',
  '弹幕格式',
  '弹幕存到视频旁边',
  '显示区域',
  '不透明度',
  '滚动速度',
  '字号',
  '同时下载几个',
  '下载目录',
  '已存在就跳过',
  '文件命名',
  '按收藏夹 / 合集分文件夹',
  '合集按顺序编号',
  '识别剪贴板里的 B站 链接',
  '订阅 UP 主',
  '合并 B站 缓存',
  '每个文件几条连接',
  '失败自动重试',
  '先测速再选线路',
  '按手机能力自动换编码',
  '本机解码能力',
  '下载完发通知',
  '电池优化',
  '应用详情 / 启动管理',
  // 「本机信息」要等原生通道返回，测试里只显示「读取中…」，不在这里查
  '登录信息存储',
  '退出登录', // v1.4：拆成「退出登录」和「清空全部数据」
  '清空全部数据',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    Batch.I.jobs.clear();
  });

  test('版本号和 pubspec.yaml 一致', () {
    final m = RegExp(
      r'^version:\s*([\d.]+)\+',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync());
    expect(m?.group(1), appVersion);
  });

  group('搜索匹配', () {
    test('每个词都要有，不分大小写', () {
      expect(settingMatches('弹幕', '下载 弹幕 弹幕格式'), isTrue);
      expect(settingMatches('mkv 弹幕', 'MKV 里封弹幕'), isTrue);
      expect(settingMatches('mkv 字号', 'MKV 里封弹幕'), isFalse);
      expect(settingMatches('   ', '随便'), isFalse);
    });
  });

  testWidgets('设置首页：搜索框 + 7 个分类，底下有版本号', (t) async {
    await _phone(t, h: 1600);
    await t.pumpWidget(_app(const SettingsPage()));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('settingsSearch')), findsOneWidget);
    for (final c in SettingsCat.values) {
      expect(find.byKey(ValueKey('cat_${c.name}')), findsOneWidget);
    }
    expect(find.textContaining('v$appVersion'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('原来的每一项拆完都还在（各分类页加起来）', (t) async {
    await _phone(t, h: 6000);
    final seen = <String>{};
    for (final c in SettingsCat.values) {
      await t.pumpWidget(_app(SettingsCategoryPage(cat: c)));
      await t.pumpAndSettle();
      expect(find.text(c.label), findsOneWidget); // 标题栏
      for (final w in t.widgetList<Text>(find.byType(Text))) {
        if (w.data != null) seen.add(w.data!);
      }
      expect(t.takeException(), isNull, reason: c.label);
    }
    for (final s in _oldTitles) {
      expect(seen, contains(s));
    }
  });

  testWidgets('搜「弹幕」能直接改，搜不到有提示', (t) async {
    await _phone(t, h: 3000);
    await t.pumpWidget(_app(const SettingsPage()));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const ValueKey('settingsSearch')), '弹幕 旁边');
    await t.pumpAndSettle();
    expect(find.text('下载 · 弹幕'), findsOneWidget);
    expect(find.text('外观 · 主题'), findsNothing);
    final before = Store.I.dmBesideVideo;
    await t.tap(find.text('弹幕存到视频旁边'));
    await t.pumpAndSettle();
    expect(Store.I.dmBesideVideo, !before);

    await t.enterText(find.byKey(const ValueKey('settingsSearch')), '不存在的设置项');
    await t.pumpAndSettle();
    expect(find.textContaining('没找到'), findsOneWidget);
  });

  testWidgets('点分类进二级页，返回后还在首页', (t) async {
    await _phone(t);
    await t.pumpWidget(_app(const SettingsPage()));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('cat_download')));
    await t.pumpAndSettle();
    expect(find.byType(SettingsCategoryPage), findsOneWidget);
    expect(find.text('画质'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('settingsSearch')), findsOneWidget);
  });

  for (final s in AppStyle.values) {
    for (final b in Brightness.values) {
      testWidgets('每种风格都画得出来：${s.name} · ${b.name}', (t) async {
        await _phone(t, w: 320, h: 4000);
        await t.pumpWidget(_app(const SettingsPage(), b: b, s: s));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        for (final c in SettingsCat.values) {
          await t.pumpWidget(
            _app(
              SettingsCategoryPage(cat: c),
              b: b,
              s: s,
            ),
          );
          await t.pumpAndSettle();
          expect(t.takeException(), isNull, reason: c.label);
        }
      });
    }
  }
}
