// v1.4：对话截图点开全屏看
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/pages/image_viewer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('点开能看、左右滑换页、点一下关掉', (t) async {
    final d = Directory.systemTemp.createTempSync('mz_img');
    // 1x1 透明 PNG
    final png = Uint8List.fromList([
      137,
      80,
      78,
      71,
      13,
      10,
      26,
      10,
      0,
      0,
      0,
      13,
      73,
      72,
      68,
      82,
      0,
      0,
      0,
      1,
      0,
      0,
      0,
      1,
      8,
      6,
      0,
      0,
      0,
      31,
      21,
      196,
      137,
      0,
      0,
      0,
      13,
      73,
      68,
      65,
      84,
      120,
      156,
      99,
      0,
      1,
      0,
      0,
      5,
      0,
      1,
      13,
      10,
      45,
      180,
      0,
      0,
      0,
      0,
      73,
      69,
      78,
      68,
      174,
      66,
      96,
      130,
    ]);
    final a = File('${d.path}/a.png')..writeAsBytesSync(png);
    final b = File('${d.path}/b.png')..writeAsBytesSync(png);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => openImages(c, [a.path, b.path], 0),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('imgSave')), findsOneWidget);
    await t.fling(find.byType(PageView), const Offset(-400, 0), 1000);
    await t.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await t.tapAt(const Offset(200, 400));
    await t.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.text('open'), findsOneWidget);
    d.deleteSync(recursive: true);
  });
}
