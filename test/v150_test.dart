// v1.5.0：B站 Toy。不联网，接口返回用的是照 toy-maker 快照字段写的假数据。
import 'package:bili_helper/pages/toy_page.dart';
import 'package:bili_helper/toy.dart';
import 'package:bili_helper/ui.dart';
import 'package:bili_helper/widgets.dart';
// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _item(
  String slug, {
  String? url,
  String title = '大狗大狗叫叫叫',
  String cat = 'GAME',
  int plays = 9129000,
}) => {
  'id': 39106482538496,
  'title': title,
  'category': cat,
  'play_count': plays,
  'url': url ?? 'https://www.bilibili.com/toy/$slug/index.html',
  'user_info': {'name': '马克杯MarkCup'},
  'dyn_id': '1254143782054526979',
  'poster_url': '//i0.hdslb.com/bfs/static/toy/app/$slug/poster_1.jpg',
  'version': 11,
  'ctime': 1759276800,
  'mtime': 1761091200,
};

void main() {
  group('Toy 作品地址', () {
    test('只认 bilibili.com/toy/<slug>/', () {
      expect(
        toyPageUri(
          'https://www.bilibili.com/toy/Dagou-Tap/index.html',
        )?.toString(),
        'https://www.bilibili.com/toy/Dagou-Tap/index.html',
      );
      expect(
        toyPageUri('//www.bilibili.com/toy/hsrex/')?.host,
        'www.bilibili.com',
      );
      expect(
        toyPageUri('http://bilibili.com/toy/a_b.c/index.html')?.toString(),
        'https://www.bilibili.com/toy/a_b.c/index.html',
      );
      expect(
        toyPageUri('https://www.bilibili.com/toy/x/index.html#y')?.hasFragment,
        isFalse,
      );
    });
    test('别的网站、别的路径、平台页、怪 slug 都不要', () {
      for (final s in [
        '',
        'javascript:alert(1)',
        'https://evil.com/toy/x/index.html',
        'https://www.bilibili.com.evil.com/toy/x/',
        'https://www.bilibili.com:8443/toy/x/',
        'https://www.bilibili.com/video/BV1xx/',
        'https://www.bilibili.com/toy/',
        'https://www.bilibili.com/toy/publish/sdk',
        'https://www.bilibili.com/toy/intro',
        'https://www.bilibili.com/toy/%2e%2e/x',
        'file:///sdcard/a.html',
      ]) {
        expect(toyPageUri(s), isNull, reason: s);
      }
    });
  });

  group('接口数据', () {
    test('一条作品', () {
      final w = ToyWork.fromJson(_item('Dagou-Tap'))!;
      expect(w.slug, 'Dagou-Tap');
      expect(w.title, '大狗大狗叫叫叫');
      expect(w.categoryName, '游戏');
      expect(w.author, '马克杯MarkCup');
      expect(w.poster, startsWith('https://i0.hdslb.com/'));
      expect(w.dynamicUrl, 'https://www.bilibili.com/opus/1254143782054526979');
      expect(w.versions, 11);
    });
    test('缺字段不崩；地址不对的整条丢掉', () {
      final w = ToyWork.fromJson({
        'url': 'https://www.bilibili.com/toy/x/index.html',
      })!;
      expect(w.title, '');
      expect(w.author, '');
      expect(w.poster, '');
      expect(w.dynamicUrl, '');
      expect(w.categoryName, '其他');
      expect(
        ToyWork.fromJson(_item('x', url: 'https://example.com/x')),
        isNull,
      );
      expect(
        ToyWork.fromJson({
          ..._item('x'),
          'dyn_id': '1/../2',
          'poster_url': 'javascript:x',
        })!.dynamicUrl,
        '',
      );
    });
    test('本周必玩（items + 期数）', () {
      final l = ToyList.parse({
        'edition_no': 9,
        'published_at': 1761436800,
        'items': [
          _item('a'),
          _item('b'),
          _item('a'),
          _item('x', url: 'https://evil.com/'),
        ],
      }, listKey: 'items');
      expect(l.items.map((w) => w.slug), ['a', 'b']); // 去重、丢掉外站
      expect(l.label, '第 9 期');
      expect(l.total, -1);
    });
    test('分类 / 搜索（list + total）', () {
      final l = ToyList.parse({
        'total': 321,
        'list': [_item('a')],
      });
      expect(l.items.length, 1);
      expect(l.total, 321);
      expect(
        ToyList.parse({'show_date': '2026-12-12', 'list': null}).label,
        '2026-12-12',
      );
      expect(ToyList.parse(const {}).items, isEmpty);
    });
    test('游玩次数', () {
      expect(toyPlays(999), '999');
      expect(toyPlays(12345), '1.2万');
      expect(toyPlays(912900000), '9.1亿');
    });
  });

  group('WebView 里的跳转', () {
    test('Toy 页、沙箱、登录留在里面', () {
      expect(
        toyNavFor('https://www.bilibili.com/toy/b/index.html'),
        ToyNav.allow,
      );
      expect(
        toyNavFor('https://www.bilibilitoy.com/toy/b/index.html'),
        ToyNav.allow,
      );
      expect(toyNavFor('https://passport.bilibili.com/login'), ToyNav.allow);
      expect(toyNavFor('about:blank'), ToyNav.allow);
    });
    test('B站 别的页面交给 B站 App（先问）', () {
      expect(
        toyNavFor('https://www.bilibili.com/video/BV1xx411c7mD'),
        ToyNav.external,
      );
      expect(toyNavFor('https://space.bilibili.com/2'), ToyNav.external);
      expect(toyNavFor('https://m.bilibili.com/opus/1'), ToyNav.external);
      expect(toyNavFor('https://b23.tv/abc'), ToyNav.external);
      expect(toyNavFor('bilibili://video/170001'), ToyNav.external);
    });
    test('外站、奇怪协议拦下', () {
      expect(toyNavFor('https://evil.com/'), ToyNav.block);
      expect(toyNavFor('https://bilibili.com.evil.com/'), ToyNav.block);
      expect(toyNavFor('intent://x#Intent;end'), ToyNav.block);
      expect(toyNavFor('weixin://dl/business'), ToyNav.block);
      expect(toyNavFor('file:///sdcard/x'), ToyNav.block);
      expect(toyNavFor('::'), ToyNav.block);
    });
  });

  group('界面', () {
    Future<void> phone(WidgetTester t) async {
      t.view.physicalSize = const Size(360 * 3, 780 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
    }

    for (final scale in [1.0, 1.3]) {
      for (final b in Brightness.values) {
        testWidgets('Toy 卡片网格（${b.name}，字号 ×$scale）', (t) async {
          await phone(t);
          final items = [
            for (var i = 0; i < 6; i++)
              ToyWork.fromJson(
                _item('s$i', title: i.isEven ? '短' : '长' * 60, plays: i * 33333)
                  ..remove('poster_url')
                  ..['user_info'] = {'name': '名字' * (i + 1) * 5},
              )!,
          ];
          await t.pumpWidget(
            MaterialApp(
              theme: appTheme(b),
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
                      itemBuilder: (_, i) => ToyCard(items[i], onTap: () {}),
                    ),
                  ),
                ),
              ),
            ),
          );
          await t.pump(const Duration(milliseconds: 300));
          expect(find.byType(ToyCard), findsWidgets);
        });
      }
    }

    testWidgets('Toy 广场页：不联网也能打开、切分类不崩', (t) async {
      await phone(t);
      await t.pumpWidget(
        MaterialApp(
          theme: appTheme(Brightness.light),
          home: const ToyHubPage(),
        ),
      );
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('B站 Toy 小游戏'), findsOneWidget);
      expect(find.text('本周必玩'), findsOneWidget);
      await t.tap(find.text('游戏'));
      await t.pump(const Duration(milliseconds: 500));
      expect(t.takeException(), isNull);
    });
  });
}
