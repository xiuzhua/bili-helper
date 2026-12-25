// 从 main() 开始走完整个开机过程，网连得上但永远不回话：也要马上进得了主页。
// 单独放一个文件：真的 runApp 会动画面的时钟，和别的测试放一起会互相影响
import 'dart:async';
import 'dart:io';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/main.dart' as app;
import 'package:bili_helper/online.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 连得上但永远不回话的网
class _Hang extends HttpOverrides {
  final List<Uri> asked;
  _Hang(this.asked);
  @override
  HttpClient createHttpClient(SecurityContext? c) => _HangClient(asked);
}

class _HangClient implements HttpClient {
  final List<Uri> asked;
  _HangClient(this.asked);
  @override
  bool autoUncompress = false;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri u) {
    asked.add(u);
    return Completer<HttpClientRequest>().future;
  }

  @override
  Future<HttpClientRequest> getUrl(Uri u) => openUrl('GET', u);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Hung implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? _,
    Future<void>? cancel,
  ) => Completer<ResponseBody>().future;
  @override
  void close({bool force = false}) {}
}

void main() {
  testWidgets('整个开机过程没有一步在等网', (t) async {
    t.view.physicalSize = const Size(784, 1700);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final dir = Directory.systemTemp.createTempSync('boot').path;
    final m = t.binding.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir,
    );
    m.setMockMethodCallHandler(
      const MethodChannel('bili_helper/files'),
      (_) async => null,
    );
    SharedPreferences.setMockInitialValues({
      'newsSeen': '99.0.0',
      'lastRun': DateTime.now().millisecondsSinceEpoch,
      'navLast':
          '{"in":true,"mid":10086,"name":"秀猪","money":3,"face":"","lv":5,"exp":1,"next":2}',
    });
    final asked = <Uri>[];
    final http = HttpOverrides.current;
    HttpOverrides.global = _Hang(asked);
    final old = FlutterError.onError;
    await t.runAsync(() async {
      await BiliApi.I.init();
      BiliApi.I.dio.httpClientAdapter = _Hung();
      await BiliApi.I.restoreCookies([
        for (final s in ['SESSDATA=demo', 'bili_jct=demo', 'DedeUserID=10086'])
          '$s; Domain=.bilibili.com; Path=/',
      ]);
      await app.main().timeout(const Duration(seconds: 12));
    });
    FlutterError.onError = old;
    for (var i = 0; i < 6; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 12)),
      );
      await t.pump(const Duration(milliseconds: 120));
    }
    expect(find.byType(app.HomePage), findsOneWidget);
    expect(find.text('登录 B站'), findsNothing);
    expect(find.textContaining('秀猪'), findsWidgets);
    expect(asked, isEmpty, reason: '进主页之前不该联网');
    expect(t.takeException(), isNull);
    HttpOverrides.global = http;
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(minutes: 2));
    Online.I.reset();
  });
}
