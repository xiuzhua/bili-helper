// 登录页：点了会怎样、回来会怎样、小屏大字放不放得下
import 'package:bili_helper/api.dart';
import 'package:bili_helper/login_api.dart';
import 'package:bili_helper/main.dart' as app;
import 'package:bili_helper/pages/accounts_page.dart';
import 'package:bili_helper/pages/login_forms.dart';
import 'package:bili_helper/pages/login_page.dart';
import 'package:bili_helper/plat.dart';
import 'package:bili_helper/secret_screen.dart';
import 'package:bili_helper/store.dart';
import 'package:bili_helper/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';

import 'fake_bili.dart';

final _b = FakeBili();
final _calls = <MethodCall>[];
bool _hasApp = true;

Future<Object?> _native(MethodCall c) async {
  _calls.add(c);
  return switch (c.method) {
    'secureOk' => true,
    'encrypt' || 'decrypt' => (c.arguments as Map)['data'],
    'biliConfirm' => _hasApp,
    _ => null,
  };
}

List<Object?> _secure() => [
  for (final c in _calls)
    if (c.method == 'secureScreen') (c.arguments as Map)['on'],
];

Future<void> _settle(WidgetTester t, [int n = 5]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await t.pump(const Duration(milliseconds: 150));
  }
}

/// 存登录要写好几次文件，一次文件读写要真等一下：等到 [f] 成了为止
Future<void> _until(WidgetTester t, bool Function() f) async {
  for (var i = 0; i < 80 && !f(); i++) {
    await _settle(t, 1);
  }
}

bool? _popped;

Future<void> _show(WidgetTester t, {double text = 1, Widget? page}) async {
  _popped = null;
  await t.pumpWidget(
    MaterialApp(
      navigatorKey: app.appNav,
      theme: appTheme(Brightness.light),
      builder: (c, w) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)),
        child: w!,
      ),
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async => _popped = await Navigator.push<bool>(
            c,
            MaterialPageRoute(builder: (_) => page ?? const LoginPage()),
          ),
          child: const Text('开'),
        ),
      ),
    ),
  );
  await t.tap(find.text('开'));
  await _settle(t);
}

Future<void> _bye(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await _settle(t, 2);
  await t.pump(const Duration(minutes: 2));
}

void _life(WidgetTester t, List<AppLifecycleState> l) {
  for (final s in l) {
    t.binding.handleAppLifecycleStateChanged(s);
  }
}

const _out = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];
const _back = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    final dir = Directory.systemTemp.createTempSync('loginui').path;
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir,
    );
    m.setMockMethodCallHandler(
      const MethodChannel('bili_helper/files'),
      _native,
    );
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    await BiliApi.I.init();
    BiliApi.I.dio.httpClientAdapter = _b;
    await BiliApi.I.restoreCookies(const []);
    _b.reset();
    _hasApp = true;
    _calls.clear();
  });

  final jump = find.text('去 B站 App 确认');

  group('跳去 B站 App', () {
    testWidgets('点一下跳过去，点了确认回来，马上就登好了', (t) async {
      await _show(t);
      await t.tap(jump);
      await _until(t, () => _calls.any((c) => c.method == 'biliConfirm'));
      await _settle(t, 2);
      final url =
          (_calls.singleWhere((c) => c.method == 'biliConfirm').arguments
              as Map)['url'];
      expect(
        url,
        startsWith('https://account.bilibili.com/h5/account-h5/auth/scan-web?'),
      );
      expect(find.textContaining('点「确认登录」，再回到喵载'), findsOneWidget);
      _life(t, _out);
      _b.qr = 0;
      final n = _b.count('qrcode/poll');
      _life(t, _back);
      await _settle(t, 1);
      expect(_b.count('qrcode/poll'), n + 1, reason: '回来就问，不等下一轮');
      await _until(t, () => _popped != null);
      expect(_popped, isTrue);
      expect(await t.runAsync(BiliApi.I.localMid), 10086);
      await _bye(t);
    });

    testWidgets('页面刚打开就点：只要一张码，关掉页面后不再去问', (t) async {
      await _show(t);
      await _bye(t);
      _b.asked.clear();
      _calls.clear();
      _popped = null;
      await t.pumpWidget(const MaterialApp(home: LoginPage()));
      await t.pump();
      await t.tap(jump); // 码还没拿到
      await _until(t, () => _calls.any((c) => c.method == 'biliConfirm'));
      expect(_b.count('qrcode/generate'), 1);
      await _bye(t);
      _b.asked.clear();
      await t.pump(const Duration(seconds: 10));
      await _settle(t, 1);
      expect(_b.asked, isEmpty);
    });

    testWidgets('没点确认就回来：说清楚，还能再跳', (t) async {
      await _show(t);
      await t.tap(jump);
      await _until(t, () => _calls.any((c) => c.method == 'biliConfirm'));
      await _settle(t, 2);
      _life(t, [..._out, ..._back]);
      await _settle(t);
      expect(find.textContaining('还没确认呢'), findsOneWidget);
      _b.qr = 86090;
      await t.pump(const Duration(seconds: 2));
      await _settle(t);
      expect(find.textContaining('还差点一下'), findsOneWidget);
      _calls.clear();
      await t.tap(find.text('再跳一次'));
      await _until(t, () => _calls.any((c) => c.method == 'biliConfirm'));
      expect(_calls.where((c) => c.method == 'biliConfirm'), hasLength(1));
      await _bye(t);
    });

    testWidgets('码过期了：换一张新的，叫他再点一次', (t) async {
      await _show(t);
      await t.tap(jump);
      await _until(t, () => _calls.any((c) => c.method == 'biliConfirm'));
      await _settle(t, 2);
      _b.qr = 86038;
      _life(t, [..._out, ..._back]);
      await _settle(t);
      expect(find.textContaining('过期了，再点一次'), findsOneWidget);
      expect(_b.count('qrcode/generate'), 2);
      expect(jump, findsOneWidget);
      await _bye(t);
    });

    testWidgets('没装 B站：不骗人，指给他别的办法', (t) async {
      _hasApp = false;
      await _show(t);
      await t.tap(jump);
      await _until(t, () => _calls.any((c) => c.method == 'biliConfirm'));
      await _settle(t, 2);
      expect(find.textContaining('没找到 B站 App'), findsOneWidget);
      expect(find.text('发验证码'), findsOneWidget);
      await _bye(t);
    });

    testWidgets('没跳、也没在扫码那页：不去问 B站', (t) async {
      await _show(t);
      await t.pump(const Duration(seconds: 10));
      await _settle(t);
      expect(_b.count('qrcode/poll'), 0);
      await _bye(t);
    });
  });

  testWidgets('扫码还在；二维码那页能截图，有密码、验证码的两页不能', (t) async {
    await _show(t);
    expect(SecretScreen.on.value, isTrue);
    await t.tap(find.text('扫码'));
    await _settle(t);
    expect(SecretScreen.on.value, isFalse);
    expect(find.text('刷新二维码'), findsOneWidget);
    _b.qr = 0;
    await t.pump(const Duration(seconds: 2));
    await _until(t, () => _popped != null);
    expect(_popped, isTrue);
    await _bye(t);
    expect(_secure(), [true, false]);
    _calls.clear();
    await _show(t);
    await t.tap(find.text('密码'));
    await _settle(t);
    await _bye(t);
    expect(_secure(), [true, false], reason: '关掉页面要放开');
    expect(SecretScreen.on.value, isFalse);
  });

  Future<CaptchaPass?> pass(Captcha q) async =>
      const CaptchaPass('tk1', 'ch1x', 'v1', 'v1|jordan');

  testWidgets('短信：号码不对不发；发了开始倒数；填上就登', (t) async {
    LoginStep? got;
    await _show(
      t,
      page: Scaffold(
        body: SmsForm(onStep: (s) async => got = s, captcha: pass),
      ),
    );
    await t.enterText(find.byType(TextField).first, '12345');
    await t.tap(find.text('发验证码'));
    await _settle(t);
    expect(find.text('手机号没填对'), findsOneWidget);
    expect(_b.asked, isEmpty);
    await t.tap(find.text('登录'));
    await _settle(t);
    expect(find.text('先点「发验证码」'), findsOneWidget);
    await t.enterText(find.byType(TextField).first, '13800138000');
    await t.tap(find.text('发验证码'));
    await _settle(t);
    expect(find.textContaining('秒后再发'), findsOneWidget);
    expect(_b.last('sms/send').form['cid'], '86');
    await t.enterText(find.byType(TextField).last, '123456');
    await t.tap(find.text('登录'));
    await _until(t, () => got != null);
    await _settle(t, 1);
    expect(got, isA<LoginDone>());
    await _bye(t);
  });

  testWidgets('密码：默认藏着；错了留在这页；登上后框里清空', (t) async {
    LoginStep? got;
    await _show(
      t,
      page: Scaffold(
        body: PasswordForm(onStep: (s) async => got = s, captcha: pass),
      ),
    );
    TextField pwd() => t.widget<TextField>(find.byType(TextField).last);
    expect(pwd().obscureText, isTrue);
    expect(pwd().enableIMEPersonalizedLearning, isFalse);
    await t.enterText(find.byType(TextField).first, 'a@b.com');
    await t.enterText(find.byType(TextField).last, 'nope');
    await t.tap(find.text('登录'));
    await _settle(t);
    expect(find.text('账号或密码不对'), findsOneWidget);
    expect(got, isNull);
    await t.enterText(find.byType(TextField).last, _b.password);
    await t.tap(find.text('登录'));
    await _until(t, () => got != null);
    await _settle(t, 1);
    expect(got, isA<LoginDone>());
    expect(pwd().controller!.text, isEmpty);
    await _bye(t);
  });

  testWidgets('再核对手机那页：看得到打星的号码', (t) async {
    await _show(
      t,
      page: const PhoneCheckPage(
        LoginPhoneCheck(
          'tmp1',
          'rid1',
          'risk',
          'https://passport.bilibili.com',
        ),
      ),
    );
    expect(find.text('发短信到 138*****000'), findsOneWidget);
    await t.tap(find.text('确认'));
    await _settle(t);
    expect(find.text('先点「发验证码」'), findsOneWidget);
    await _bye(t);
  });

  testWidgets('切换账号页：说得出能用到哪天、会不会自己续', (t) async {
    await t.runAsync(() async {
      _b.qr = 0;
      await BiliApi.I.qrPoll('k');
    });
    await _show(t, page: const AccountsPage());
    expect(find.textContaining('现在的登录能用到'), findsOneWidget);
    expect(find.textContaining('自己续，不用重新登录'), findsOneWidget);
    await _bye(t);
  });

  for (final (name, size, text) in const [
    ('小屏大字', Size(320, 520), 2.0),
    ('横屏', Size(780, 340), 1.3),
    ('分屏窄条', Size(280, 700), 1.0),
  ]) {
    testWidgets('$name：三页都放得下，不冒黄条', (t) async {
      t.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await _show(t, text: text);
      for (final w in ['密码', '扫码', '验证码']) {
        await t.ensureVisible(find.text(w).first);
        await t.tap(find.text(w).first);
        await _settle(t);
        expect(t.takeException(), isNull, reason: '$name $w');
      }
      await _bye(t);
    });
  }

  testWidgets('电脑版：扫码放第一个，没有「去 B站 App」', (t) async {
    Plat.desktop = true;
    addTearDown(() => Plat.desktop = false);
    await _show(t);
    expect(jump, findsNothing);
    expect(find.text('刷新二维码'), findsOneWidget);
    await t.tap(find.text('密码'));
    await _settle(t);
    expect(find.text('手机号或邮箱'), findsOneWidget);
    expect(find.textContaining('自己的登录页'), findsNothing);
    await _bye(t);
  });
}
