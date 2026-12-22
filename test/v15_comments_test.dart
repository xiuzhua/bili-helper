// v1.5：抓取评论的导出（网页 / Excel / CSV）和设置页。不联网。
import 'dart:convert';
import 'dart:io';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/cmt_export.dart';
import 'package:bili_helper/comments.dart';
import 'package:bili_helper/pages/cmt_scrape_page.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, Object> raw(
  int rpid,
  String text, {
  int parent = 0,
  int root = 0,
  List<Map<String, Object>> subs = const [],
  List<Map<String, Object>> pics = const [],
}) => {
  'rpid': rpid,
  'root': root,
  'parent': parent,
  'mid': rpid * 10,
  'like': rpid,
  'rcount': subs.length,
  'ctime': 1766000000,
  'member': {'uname': '用户$rpid', 'avatar': 'http://i0.hdslb.com/face/$rpid.jpg'},
  'content': {'message': text, 'pictures': pics},
  'replies': subs,
};

List<Cmt> sample() => [
  Cmt.parse(
    raw(
      1,
      '第一条，"带引号",和逗号',
      pics: [
        {'img_src': 'http://i0.hdslb.com/bfs/a.png', 'img_width': 3000, 'img_height': 2000},
        {'img_src': 'https://i0.hdslb.com/bfs/b.gif', 'img_width': 100, 'img_height': 100},
      ],
      subs: [
        raw(11, '回复楼主', parent: 1, root: 1),
        raw(12, '回复 @用户11 :同意', parent: 11, root: 1),
      ],
    ),
    top: true,
  ),
  Cmt.parse(raw(2, '=SUM(A1) </script><script>alert(1)</script>')),
];

void main() {
  test('Cmt 读出头像和图片，http 换成 https，认出动图', () {
    final c = sample().first;
    expect(c.face, 'http://i0.hdslb.com/face/1.jpg');
    expect(c.pics.length, 2);
    expect(c.pics.first.url, startsWith('https://'));
    expect(c.pics.first.isGif, isFalse);
    expect(c.pics.last.isGif, isTrue);
    expect(c.subs.length, 2);
  });

  test('压缩图：长边最多 1600，小图和原图不动', () {
    const wide = CmtPic('https://x/a.jpg', 3000, 2000);
    const tall = CmtPic('https://x/b.jpg', 1000, 3000);
    const small = CmtPic('https://x/c.jpg', 800, 600);
    expect(picUrl(wide, original: false), 'https://x/a.jpg@1600w.jpg');
    expect(picUrl(tall, original: false), 'https://x/b.jpg@533w.jpg');
    expect(picUrl(small, original: false), 'https://x/c.jpg');
    expect(picUrl(wide, original: true), 'https://x/a.jpg');
  });

  test('设置能存能读，一种格式都没勾时默认网页', () {
    const o = ScrapeOpt(maxTop: 0, subs: 5, pics: false, csv: true, html: false, ai: true);
    final back = ScrapeOpt.fromJson(o.toJson());
    expect((back.maxTop, back.subs, back.pics, back.csv, back.html, back.ai), (0, 5, false, true, false, true));
    final none = ScrapeOpt.fromJson({'html': false, 'xlsx': false, 'csv': false});
    expect(none.html, isTrue);
  });

  test('一行一条：楼层、回复给谁', () {
    final rows = cmtRows(sample());
    expect(rows.length, 4);
    expect(rows[0].floor, 1);
    expect(rows[1].isReply, isTrue);
    expect(rows[1].to, ''); // 直接回主楼
    expect(rows[2].to, '用户11');
    expect(rows[3].floor, 2);
  });

  test('CSV：带 BOM，引号逗号转义，公式开头的加 \'', () {
    final s = cmtCsv(sample());
    expect(s.startsWith('\uFEFF楼层,类型,用户'), isTrue);
    expect(s, contains('"第一条，""带引号"",和逗号"'));
    expect(s, contains("'=SUM(A1)"));
    expect(s.split('\r\n').where((l) => l.isNotEmpty).length, 5);
    expect(s, contains('置顶'));
  });

  test('crc32 对得上', () {
    expect(crc32(utf8.encode('123456789')), 0xCBF43926);
  });

  final hasPy = () {
    try {
      return Process.runSync('python3', ['--version']).exitCode == 0;
    } catch (_) {
      return false;
    }
  }();

  test('Excel：是正常的 xlsx，楼中楼能折叠', () async {
    final dir = await Directory.systemTemp.createTemp('xlsx');
    try {
      final f = File('${dir.path}/c.xlsx');
      await f.writeAsBytes(cmtXlsx(sample()));
      final r = await Process.run('python3', [
        '-I',
        '-c',
        '''
import sys, zipfile, xml.etree.ElementTree as ET
z = zipfile.ZipFile(sys.argv[1])
assert z.testzip() is None
names = set(z.namelist())
for n in ['[Content_Types].xml','_rels/.rels','xl/workbook.xml','xl/_rels/workbook.xml.rels','xl/styles.xml','xl/worksheets/sheet1.xml']:
    assert n in names, n
    ET.fromstring(z.read(n))
ns = {'m':'http://schemas.openxmlformats.org/spreadsheetml/2006/main'}
sh = ET.fromstring(z.read('xl/worksheets/sheet1.xml'))
rows = sh.findall('.//m:row', ns)
print(len(rows), sum(1 for r in rows if r.get('outlineLevel') == '1'))
texts = [t.text for t in sh.iter('{%s}t' % ns['m'])]
print('第一条，"带引号",和逗号' in texts, any(t and t.startswith("=SUM") for t in texts))
''',
        f.path,
      ]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      expect('${r.stdout}'.trim().split('\n'), ['5 2', 'True True']);
    } finally {
      await dir.delete(recursive: true);
    }
  }, skip: hasPy ? false : '没装 python3');

  test('网页：数据在页面里，评论里的 </script> 关不掉标签，图片按映射来', () {
    final l = sample();
    final html = cmtHtml(
      l,
      title: '标题 <b>',
      url: 'https://www.bilibili.com/video/BV1',
      total: 99,
      summary: '## 一句话\n大家都说好',
      img: {l.first.pics.first.url: 'data:image/png;base64,AAAA'},
      faces: {l.first.face: 'data:image/jpeg;base64,BBBB'},
    );
    expect(html, contains('<title>标题 &lt;b&gt; · 评论</title>'));
    expect(html.contains('<script>alert(1)'), isFalse);
    expect('<script'.allMatches(html).length, 2); // 只有页面自己的两个
    final m = RegExp(r'<script id="data" type="application/json">(.*?)</script>', dotAll: true).firstMatch(html)!;
    final d = jsonDecode(m[1]!) as Map;
    final list = d['list'] as List;
    expect(list.length, 2);
    expect(list.first['pic'], ['data:image/png;base64,AAAA']); // 动图没存就不放
    expect(list.first['f'], 'data:image/jpeg;base64,BBBB');
    expect((list.first['subs'] as List).length, 2);
    expect(d['summary'], contains('大家都说好'));
    expect(d['total'], 99);
  });

  final hasNode = () {
    try {
      return Process.runSync('node', ['--version']).exitCode == 0;
    } catch (_) {
      return false;
    }
  }();

  test('网页里的脚本没有语法错误', () async {
    final html = cmtHtml(sample(), title: 't');
    final js = RegExp(r'<script>\n(.*?)</script>', dotAll: true).firstMatch(html)![1]!;
    final dir = await Directory.systemTemp.createTemp('js');
    try {
      final f = File('${dir.path}/a.js');
      await f.writeAsString(js);
      final r = await Process.run('node', ['--check', f.path]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    } finally {
      await dir.delete(recursive: true);
    }
  }, skip: hasNode ? false : '没装 node');

  group('设置页', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Store.I.init();
    });
    for (final b in Brightness.values) {
      testWidgets('小屏不溢出（${b.name}）', (t) async {
        t.view.physicalSize = const Size(360 * 3, 780 * 3);
        t.view.devicePixelRatio = 3;
        addTearDown(t.view.reset);
        final v = VideoItem(aid: 1, bvid: 'BV1', title: '一个很长很长很长很长很长很长很长很长很长的标题', upMid: 0, upName: '', pubTs: 0);
        await t.pumpWidget(MaterialApp(theme: appTheme(b), home: CmtScrapePage(video: v)));
        await t.pumpAndSettle();
        await t.tap(find.text('自定义'));
        await t.pumpAndSettle();
        expect(find.text('抓多少条主评论'), findsOneWidget);
        await t.tap(find.text('每层最多'));
        await t.pumpAndSettle();
        expect(find.text('每层最多几条回复'), findsOneWidget);
        await t.drag(find.byType(ListView), const Offset(0, -1500));
        await t.pumpAndSettle();
        expect(find.text('开始抓取'), findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  });
}
