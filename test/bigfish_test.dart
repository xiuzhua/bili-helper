import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bili_helper/bigfish.dart';
import 'package:bili_helper/catfood.dart';
import 'package:bili_helper/pages/settings_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(Widget w) =>
    MaterialApp(theme: appTheme(Brightness.light), home: Scaffold(body: w));

String _img(WidgetTester t, [Finder? at]) {
  final i = t.widget<Image>(
    at == null
        ? find.byType(Image)
        : find.descendant(of: at, matching: find.byType(Image)),
  );
  var p = i.image;
  if (p is ResizeImage) p = p.imageProvider;
  return (p as AssetImage).assetName;
}

void main() {
  void off() {
    CatFood.mode.value = false;
    BigFish.mode.value = false;
  }

  setUp(off);
  tearDown(off);

  test('两个都关：图、文字、招呼都是原来的', () {
    expect(CatFood.on, false);
    expect(CatFood.say('已复制'), '已复制');
    expect(CatFood.say('还没有评论'), '还没有评论');
    expect(CatFood.peek, 'assets/miao/peek.webp');
    expect(CatFood.pokes, isNull);
    expect(CatFood.hello, isNull);
  });

  test('猫娘和大肥鱼只能开一个，记住的也是', () async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    CatFood.cat = true;
    expect(Store.I.flag('catFood'), true);
    BigFish.on = true;
    expect((CatFood.cat, BigFish.on, CatFood.on), (false, true, true));
    expect(Store.I.flag('catFood'), false);
    expect(Store.I.flag('bigFish'), true);
    CatFood.cat = true;
    expect((CatFood.cat, BigFish.on, CatFood.on), (true, false, true));
    expect(Store.I.flag('bigFish'), false);
    CatFood.cat = false;
    expect(CatFood.on, false);
    BigFish.on = true;
    CatFood.on = false; // 谁在都请走
    expect((CatFood.on, BigFish.on), (false, false));
    CatFood.on = true; // 只说「开」就是猫娘
    expect((CatFood.cat, BigFish.on), (true, false));
  });

  test('大肥鱼口吻：短句加尾巴，长句和报错原因不动', () {
    BigFish.mode.value = true;
    expect(CatFood.say(''), '');
    expect(CatFood.say('到底啦'), '到底啦，再往下就是海沟了');
    expect(CatFood.say('已复制'), '已复制，咕噜');
    expect(CatFood.say('下载完成。'), '下载完成，咕噜。');
    expect(CatFood.say('下载失败'), '下载失败了，咕…');
    expect(CatFood.say('还没有评论'), '这片海还空着，还没有评论');
    expect(CatFood.say('加好了喵～'), '加好了咕噜～');
    expect(CatFood.say('交给本喵'), '交给本喵，咕噜');
    const why = '下载失败：这个视频要大会员才能看高清，换成 720P 再试';
    expect(CatFood.say(why), why);
    for (final s in BigFish.pokes) {
      expect(CatFood.say(s), s, reason: '戳一下的话不该再加尾巴');
    }
  });

  test('人设：不冒充官方、该提醒照样提醒，标记都有图', () {
    BigFish.mode.value = true;
    final p = CatFood.aiPersona;
    expect(p, contains('【大肥鱼模式】'));
    expect(p, contains('不是 DeepSeek 官方'));
    expect(p, contains('该提醒的风险照样提醒'));
    expect(p, contains('拿不准就直说'));
    for (final k in BigFish.aiTags.keys) {
      expect(p, contains('[鱼:$k]'));
      expect(CatFood.split('[鱼:$k]').single.sticker, BigFish.aiTags[k]);
      expect(File(CatFood.asset(BigFish.aiTags[k]!)).existsSync(), true);
    }
    BigFish.mode.value = false;
    CatFood.mode.value = true;
    expect(CatFood.aiPersona, contains('【猫粮模式】'));
  });

  test('换了模式，旧对话里的标记也认得、也去得掉', () {
    for (final s in ['好[喵:庆祝]的', '好[鱼:哼]的', '好[鱼：开心]的']) {
      expect(CatFood.tagRe.hasMatch(s), true);
      expect(CatFood.strip(s), '好的');
      expect(CatFood.split(s).length, 3);
    }
    expect(CatFood.strip('[鱼:乱写]'), '[鱼:乱写]');
    // 猫娘没有的两张退回打招呼那张，不会空一块
    CatFood.mode.value = true;
    expect(CatFood.asset('pout'), 'assets/catfood/hi.webp');
  });

  test('图片一张不多一张不少，授权说明跟着走', () {
    final files = Directory('assets/bigfish')
        .listSync()
        .map((e) => e.uri.pathSegments.last)
        .toSet();
    expect(files, {
      for (final k in BigFish.stickers) '$k.webp',
      'peek.webp',
      'LICENSE.txt',
    });
    for (final who in ['上善无形', 'ZipZipPipe', 'CatVinci Studio', 'CC BY-NC-SA 4.0']) {
      expect(BigFish.credits, contains(who));
      expect(File('assets/bigfish/LICENSE.txt').readAsStringSync(), contains(who));
    }
    final size = Directory('assets/bigfish')
        .listSync()
        .whereType<File>()
        .fold<int>(0, (a, f) => a + f.lengthSync());
    expect(size, lessThan(900 * 1024));
  });

  testWidgets('猫娘直接换大肥鱼，const 的贴纸和空页面也跟着换', (t) async {
    CatFood.mode.value = true;
    await t.pumpWidget(
      _app(const SingleChildScrollView(child: CatLoading())),
    );
    expect(_img(t), 'assets/catfood/work.webp');
    CatFood.mode.value = false;
    BigFish.mode.value = true;
    await t.pump();
    expect(_img(t), 'assets/bigfish/work.webp');
  });

  testWidgets('空页面：关 → 开 → 关', (t) async {
    await t.pumpWidget(
      _app(const SingleChildScrollView(child: MzEmpty(title: '还没有下载'))),
    );
    await t.pumpAndSettle();
    expect(find.text('还没有下载'), findsOneWidget);
    expect(find.byType(CatSticker), findsNothing);
    BigFish.mode.value = true;
    await t.pumpAndSettle();
    expect(find.text('这片海还空着，还没有下载'), findsOneWidget);
    expect(_img(t), 'assets/bigfish/box.webp');
    BigFish.mode.value = false;
    await t.pumpAndSettle();
    expect(find.text('还没有下载'), findsOneWidget);
    expect(find.byType(CatSticker), findsNothing);
  });

  testWidgets('主页探头：开着时是鲸鱼娘，关掉变回橘猫', (t) async {
    await t.pumpWidget(_app(const Center(child: MzPeek())));
    await t.pumpAndSettle();
    expect(_img(t), 'assets/miao/peek.webp');
    BigFish.mode.value = true;
    await t.pump();
    expect(_img(t), 'assets/bigfish/peek.webp');
  });

  testWidgets('设置里：开一个自动关另一个，开着能看到作者', (t) async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(420, 1400);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: appTheme(Brightness.light),
        home: const SettingsPage(),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(
      find.byKey(const ValueKey('settingsSearch')),
      '看板娘',
    );
    await t.pumpAndSettle();
    bool val(String s) =>
        t.widget<SwitchListTile>(find.widgetWithText(SwitchListTile, s)).value;
    expect((val('猫粮模式'), val('大肥鱼模式')), (false, false));
    expect(find.byKey(const ValueKey('fishCredits')), findsNothing);
    await t.tap(find.widgetWithText(SwitchListTile, '猫粮模式'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(SwitchListTile, '大肥鱼模式'));
    await t.pumpAndSettle();
    expect((val('猫粮模式'), val('大肥鱼模式')), (false, true));
    await t.tap(find.byKey(const ValueKey('fishCredits')));
    await t.pumpAndSettle();
    expect(find.textContaining('上善无形'), findsOneWidget);
    expect(find.textContaining('CC BY-NC-SA'), findsOneWidget);
  });
}
