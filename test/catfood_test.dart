import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bili_helper/catfood.dart';

void main() {
  tearDown(() => CatFood.mode.value = false);

  test('关着时文字不变', () {
    CatFood.mode.value = false;
    expect(CatFood.say('下载失败'), '下载失败');
    expect(CatFood.say('到底啦'), '到底啦');
  });

  test('打开后换成猫娘口吻', () {
    CatFood.mode.value = true;
    expect(CatFood.say('到底啦'), '到底啦，没有更多了喵');
    expect(CatFood.say('已复制'), '已复制喵');
    expect(CatFood.say('下载完成。'), '下载完成喵。');
    expect(CatFood.say('还没有评论'), '这里空空的，还没有评论喵');
    expect(CatFood.pickFor('放不了：(0) Source error'), 'oops');
    expect(CatFood.pickFor('已加入下载'), 'download');
    expect(CatFood.pickFor('保存好了'), 'party');
  });

  test('AI 表情标记', () {
    final p = CatFood.split('好的[喵:开心]做完啦[喵:乱写]');
    expect(p.length, 3);
    expect(p[1].sticker, 'hi');
    expect(p[2].text, '做完啦[喵:乱写]');
    expect(CatFood.strip('好[喵:庆祝]的'), '好的');
    expect(CatFood.aiPersona, contains('[喵:困了]'));
    expect(CatFood.split('[喵:比心]').single.sticker, 'heart');
    expect(CatFood.split('[喵:委屈]').single.sticker, 'oops');
  });

  test('贴纸目录里只有在用的新图，没有旧图残留', () {
    final files = Directory('assets/catfood')
        .listSync()
        .map((e) => e.uri.pathSegments.last)
        .toSet();
    expect(files, {for (final k in CatFood.stickers) '$k.webp'});
  });

  test('每个贴纸文件都在', () {
    for (final k in {...CatFood.stickers, ...CatFood.aiTags.values}) {
      expect(File(CatFood.asset(k)).existsSync(), true, reason: k);
      expect(CatFood.asset(k), 'assets/catfood/$k.webp');
    }
  });

  testWidgets('CatText 关着就是普通文字', (t) async {
    await t.pumpWidget(const MaterialApp(home: CatText('还没有评论')));
    expect(find.text('还没有评论'), findsOneWidget);
    expect(find.byType(Image), findsNothing);
    CatFood.mode.value = true;
    await t.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(t.widget<CatSticker>(find.byType(CatSticker)).name, 'box');
    expect(find.text('这里空空的，还没有评论喵'), findsOneWidget);
  });
}
