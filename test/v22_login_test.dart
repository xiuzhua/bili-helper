// 登录：跳 B站 App、短信、密码、再核对手机、自动续期、过期提醒。
// 网是假的（fake_bili.dart），喵载这边走的都是真代码；没有连过真的 B站
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:bili_helper/accounts.dart';
import 'package:bili_helper/api.dart';
import 'package:bili_helper/dl_rules.dart';
import 'package:bili_helper/login_api.dart';
import 'package:bili_helper/login_renew.dart';
import 'package:bili_helper/login_wait.dart';
import 'package:bili_helper/login_watch.dart';
import 'package:bili_helper/logsafe.dart';
import 'package:bili_helper/native.dart';
import 'package:bili_helper/online.dart';
import 'package:bili_helper/pages/captcha_page.dart';
import 'package:bili_helper/pages/web_login_page.dart';
import 'package:bili_helper/rsa.dart';
import 'package:bili_helper/secret_box.dart';
import 'package:bili_helper/secure_cookie.dart';
import 'package:bili_helper/store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_bili.dart';

final _b = FakeBili();
late Directory _dir;

/// 假的系统密钥：真加了密（倒过来再异或），存到文件里的绝不是原文
var _writes = 0;
int? _dieAt; // 第几次加密起就写不进去了：模拟正写着被杀

Uint8List _mix(List<int> b) =>
    Uint8List.fromList([for (final x in b.reversed) x ^ 0x5a]);

Future<Object?> _native(MethodCall c) async {
  switch (c.method) {
    case 'secureOk':
      return true;
    case 'encrypt':
      if (_dieAt != null && _writes >= _dieAt!) {
        throw PlatformException(code: '被杀了');
      }
      _writes++;
      return base64Encode(_mix(base64Decode((c.arguments as Map)['data'])));
    case 'decrypt':
      return base64Encode(_mix(base64Decode((c.arguments as Map)['data'])));
  }
  return null;
}

Future<void> _open() async {
  await BiliApi.I.init();
  BiliApi.I.dio.httpClientAdapter = _b;
}

/// 关掉重开：内存里的全忘掉，只认存在文件里的
Future<void> _restart() async {
  _dieAt = null;
  _b.deadAt = null;
  SecretBox.reset();
  BiliApi.I.restart();
  await _open();
}

/// 按扫码登上：和真的一样走一遍 poll
Future<void> _scan([int mid = 10086]) async {
  _b
    ..user = mid
    ..qr = 0;
  expect(await BiliApi.I.qrPoll('k'), 0);
  _b.qr = 86101;
}

Future<String?> _sess() async => (await BiliApi.I.loginCookies())['SESSDATA'];

/// B站 认不认手里这份登录
Future<bool> _alive() async => _b.live.containsKey(await _sess());

Future<CaptchaPass?> _pass(Captcha q) async {
  expect((q.gt, q.challenge), ('gt1', 'ch1'));
  return CaptchaPass.of(q.token, const {
    'geetest_challenge': 'ch1x',
    'geetest_validate': 'v1',
    'geetest_seccode': 'v1|jordan',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    _dir = Directory.systemTemp.createTempSync('login22');
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => _dir.path,
    );
    m.setMockMethodCallHandler(
      const MethodChannel('bili_helper/files'),
      _native,
    );
    SecureFileStorage.retryAfter = Duration.zero;
  });
  setUp(() async {
    for (final e in _dir.listSync()) {
      e.deleteSync(recursive: true);
    }
    SharedPreferences.setMockInitialValues({});
    await Store.I.init();
    _b.reset();
    _writes = 0;
    LoginRenew.grace = const Duration(days: 1); // 收尾由测试自己叫
    LoginWatch.I.reset();
    await _restart();
  });

  group('加密', () {
    test('读公钥、加密，用私钥解得开', () {
      final k = RsaPub.pem(TestKey.pem);
      expect(k.size, 128);
      for (final s in ['', 'a', '盐盐盐密码Pw!', 'x' * 117]) {
        final c = k.encryptV15(utf8.encode(s));
        expect(c, hasLength(128));
        expect(TestKey.open(c), s);
      }
      expect(() => k.encryptV15(utf8.encode('x' * 118)), throwsArgumentError);
      expect(
        k.encryptV15([1]),
        isNot(k.encryptV15([1])),
        reason: '每次都不一样，不然能看出密码没换',
      );
      expect(k.encryptOaep(utf8.encode('refresh_1684466082562')).length, 128);
    });
    test('不是公钥就报错，不会带着空密码发出去', () {
      for (final s in ['', '-----BEGIN PUBLIC KEY-----\nAAAA\n', 'MIGf']) {
        expect(() => RsaPub.pem(s), throwsFormatException, reason: s);
      }
    });
  });

  group('短信登录', () {
    test('人机验证 → 短信 → 登上，续期凭证也记下了', () async {
      final key = await LoginApi.smsSend('86', '13800138000', _pass);
      final s = await LoginApi.smsLogin('86', '13800138000', '123456', key);
      expect(s, isA<LoginDone>());
      expect((s as LoginDone).isNew, isFalse);
      expect(await BiliApi.I.localMid(), 10086);
      expect(await _alive(), isTrue);
      expect(await LoginRenew.I.ready(), isTrue);
      await _restart();
      expect(await _alive(), isTrue, reason: '重开还登着');
      expect(await LoginRenew.I.ready(), isTrue);
    });
    test('没注册过的号：要能告诉用户开了新号', () async {
      final key = await LoginApi.smsSend('86', '13900000000', _pass);
      final s = await LoginApi.smsLogin('86', '13900000000', '123456', key);
      expect((s as LoginDone).isNew, isTrue);
    });
    test('验证码不对：说人话，没登上', () async {
      final key = await LoginApi.smsSend('86', '13800138000', _pass);
      Object? e;
      try {
        await LoginApi.smsLogin('86', '13800138000', '000000', key);
      } catch (x) {
        e = x;
      }
      expect(loginSay(e!), '验证码不对');
      expect(await _sess(), isNull);
    });
    test('用户把人机验证关了：短信不发，B站 那边一条都没收到', () async {
      await expectLater(
        LoginApi.smsSend('86', '13800138000', (_) async => null),
        throwsA(isA<CaptchaClosed>()),
      );
      expect(_b.count('sms/send'), 0);
    });
    test('B站 嫌太频繁：停手，不自己重试', () async {
      _b.smsCode = -412;
      Object? e;
      try {
        await LoginApi.smsSend('86', '13800138000', _pass);
      } catch (x) {
        e = x;
      }
      expect(loginSay(e!), contains('太频繁'));
      expect(_b.count('sms/send'), 1);
    });
  });

  group('密码登录', () {
    test('登上；密码只以密文出现，而且只发给 passport.bilibili.com', () async {
      final s = await LoginApi.passwordLogin('a@b.com', _b.password, _pass);
      expect(s, isA<LoginDone>());
      expect(await _alive(), isTrue);
      for (final a in _b.asked) {
        expect(
          Uri.decodeFull('${a.uri} ${a.form} ${a.cookie}'),
          isNot(contains(_b.password)),
        );
        expect(a.uri.scheme, 'https');
      }
      final hosts = {
        for (final a in _b.asked)
          if (a.form.isNotEmpty) a.uri.host,
      };
      expect(hosts, {'passport.bilibili.com'});
    });
    test('密码错了：说清楚，没登上，原来的登录不动', () async {
      await _scan();
      final old = await _sess();
      Object? e;
      try {
        await LoginApi.passwordLogin('a@b.com', '错的', _pass);
      } catch (x) {
        e = x;
      }
      expect(loginSay(e!), '账号或密码不对');
      expect(await _sess(), old);
      expect(await _alive(), isTrue);
    });
    test('B站 要再核对手机：没核对完不算登上，核对完才登上', () async {
      _b.risky = true;
      final s = await LoginApi.passwordLogin('a@b.com', _b.password, _pass);
      expect(s, isA<LoginPhoneCheck>());
      expect(await _sess(), isNull);
      final c = s as LoginPhoneCheck;
      expect(await LoginApi.phoneOf(c), '138*****000');
      final key = await LoginApi.phoneSend(c, _pass);
      await expectLater(
        LoginApi.phoneVerify(c, '111111', key),
        throwsA(isA<ApiError>()),
      );
      expect(await _sess(), isNull);
      expect(await LoginApi.phoneVerify(c, '654321', key), isA<LoginDone>());
      expect(await _alive(), isTrue);
    });
    test('密码、验证码、续期凭证：日志、设置、备份、明文文件里都找不到', () async {
      await LoginApi.passwordLogin('13800138000', _b.password, _pass);
      _b.drop = {'web/login': Drop.after};
      for (final f in [
        () => LoginApi.passwordLogin('13800138000', _b.password, _pass),
        () => LoginApi.smsLogin('86', '13800138000', '987654', 'x'),
      ]) {
        try {
          await f();
        } catch (e) {
          expect('$e ${loginSay(e)}', isNot(contains(_b.password)));
          expect('$e ${loginSay(e)}', isNot(contains('987654')));
        }
      }
      _b.drop = {};
      await LoginWait.keep('qrkey-secret', DateTime.now());
      final p = await SharedPreferences.getInstance();
      final all = StringBuffer();
      for (final k in p.getKeys()) {
        all.write('$k=${p.get(k)}\n');
      }
      for (final f in _dir.listSync(recursive: true).whereType<File>()) {
        all.write('${f.path}\n${latin1.decode(f.readAsBytesSync())}\n');
      }
      final token = _b.tokens.keys.last, sess = (await _sess())!;
      for (final s in [_b.password, '987654', token, sess, 'qrkey-secret']) {
        for (final x in [s, base64Encode(utf8.encode(s))]) {
          expect('$all', isNot(contains(x)), reason: '$s 漏了');
        }
      }
    });
  });

  group('跳去 B站，回来前被关掉', () {
    test('三分钟内打开：接上，登好了', () async {
      await LoginWait.keep('k1', DateTime.now());
      await _restart();
      _b.qr = 0;
      expect(await LoginWait.claim(), isTrue);
      expect(await _alive(), isTrue);
      expect(await LoginWait.claim(), isFalse, reason: '只领一次');
    });
    test('没点确认、过期了、从没跳过：都当没这回事', () async {
      expect(await LoginWait.claim(), isFalse);
      expect(_b.asked, isEmpty, reason: '平时打开不多问一句');
      await LoginWait.keep('k1', DateTime.now());
      expect(await LoginWait.claim(), isFalse);
      await LoginWait.keep(
        'k1',
        DateTime.now().subtract(const Duration(minutes: 4)),
      );
      _b
        ..asked.clear()
        ..qr = 0;
      expect(await LoginWait.claim(), isFalse);
      expect(_b.asked, isEmpty, reason: '过期的码不拿去问');
      expect(await _sess(), isNull);
    });
  });

  group('自动续期', () {
    Future<void> month() async {
      await _scan();
      _b.refresh = true;
    }

    test('续上：换成新的，旧的到最后才作废，下次还能接着续', () async {
      await month();
      final old = (await _sess())!;
      expect(await LoginRenew.I.run(), Renew.done);
      final now = (await _sess())!;
      expect(now, isNot(old));
      expect(_b.live.keys, containsAll([old, now]), reason: '还没收尾，两份都能用');
      await LoginRenew.I.settle();
      expect(_b.live.keys, [now]);
      await _restart();
      expect(await _sess(), now);
      expect(await LoginRenew.I.run(), Renew.done);
      await LoginRenew.I.settle();
      expect(await _alive(), isTrue);
      expect(_b.live, hasLength(1));
      final n = _b.asked.length;
      await LoginRenew.I.settle();
      expect(_b.asked.length, n, reason: '收完尾就不再问了');
    });

    test('没到时候不换；旧版登的没有凭证，也不去碰', () async {
      await _scan();
      expect(await LoginRenew.I.run(), Renew.notYet);
      expect(_b.count('cookie/refresh'), 0);
      await SecretBox.drop('renew');
      _b.refresh = true;
      expect(await LoginRenew.I.run(), Renew.noToken);
      expect(_b.count('cookie/refresh'), 0);
      expect(await _alive(), isTrue);
    });

    for (final step in [
      'cookie/info',
      'correspond',
      'cookie/refresh',
      'interface/nav',
    ]) {
      for (final d in Drop.values) {
        test('断在 $step（${d.name}）：登录原样还在，网好了再续', () async {
          await month();
          final old = await _sess();
          _b.drop = {step: d};
          expect(await LoginRenew.I.run(), Renew.failed);
          expect(await _sess(), old);
          expect(await _alive(), isTrue);
          _b.drop = {};
          await _restart();
          expect(await LoginRenew.I.run(), Renew.done);
          await LoginRenew.I.settle();
          expect(await _alive(), isTrue);
        });
      }
    }

    test('收尾那句没送到：登录是新的，下次打开补上', () async {
      await month();
      _b.drop = {'confirm/refresh': Drop.before};
      expect(await LoginRenew.I.run(), Renew.done);
      await LoginRenew.I.settle();
      expect(_b.live, hasLength(2));
      _b.drop = {};
      await _restart();
      await LoginRenew.I.settle();
      expect(_b.live, hasLength(1));
      expect(await _alive(), isTrue);
    });

    // 两种被杀法都一处一处试过去：写第几个文件时、发第几个请求时
    test('在任何一步被杀掉，重开以后都还登着，也还能续', () async {
      var tried = 0;
      for (final byNet in [true, false]) {
        for (var k = 0; k < 40; k++) {
          for (final e in _dir.listSync()) {
            e.deleteSync(recursive: true);
          }
          SharedPreferences.setMockInitialValues({});
          await Store.I.init();
          _b.reset();
          await _restart();
          await _scan(2);
          await Accounts.saveCurrent();
          await month();
          await Accounts.saveCurrent();
          _writes = 0;
          byNet ? _b.deadAt = _b.asked.length + k : _dieAt = k;
          await LoginRenew.I.run();
          await LoginRenew.I.settle();
          final whole = byNet ? _b.asked.length <= _b.deadAt! : _writes < k;
          await _restart();
          final why = '${byNet ? '请求' : '写'} $k';
          expect(await _alive(), isTrue, reason: why);
          expect(await BiliApi.I.localMid(), 10086, reason: why);
          await LoginRenew.I.settle();
          expect(await _alive(), isTrue, reason: why);
          final kept = await Accounts.sessOf(10086);
          expect(_b.live.containsKey(kept), isTrue, reason: '$why 列表里那份');
          // 切走再切回来
          await Accounts.switchTo(Accounts.all.firstWhere((a) => a.mid == 2));
          expect(await _alive(), isTrue, reason: why);
          await Accounts.switchTo(
            Accounts.all.firstWhere((a) => a.mid == 10086),
          );
          expect(await _alive(), isTrue, reason: '$why 切回来');
          expect(await BiliApi.I.localMid(), 10086, reason: why);
          tried++;
          if (whole) break;
        }
      }
      expect(tried, greaterThan(12));
    });

    test('续到一半用户切去别的号：不动，旧的也不作废', () async {
      await _scan(2);
      await Accounts.saveCurrent();
      final two = Accounts.all.single;
      await month();
      final mine = (await _sess())!;
      _b.on = {
        'cookie/refresh': () async {
          _b.on = {};
          await Accounts.switchTo(two);
        },
      };
      expect(await LoginRenew.I.run(), Renew.failed);
      await LoginRenew.I.settle();
      expect(await BiliApi.I.localMid(), 2);
      expect(_b.live.containsKey(mine), isTrue);
      await Accounts.switchTo(Accounts.all.firstWhere((a) => a.mid == 10086));
      expect(await _alive(), isTrue);
      expect(await LoginRenew.I.run(), Renew.done, reason: '切回来还能续');
    });

    test('刚续上就切走：列表里的是新的，回来还登着', () async {
      await _scan(2);
      await Accounts.saveCurrent();
      final two = Accounts.all.single;
      await month();
      await Accounts.saveCurrent();
      expect(await LoginRenew.I.run(), Renew.done);
      final now = await _sess();
      await Accounts.switchTo(two);
      await LoginRenew.I.settle();
      expect(await Accounts.sessOf(10086), now);
      expect(_b.live, hasLength(2), reason: '两个账号各一份，旧的收走了');
      await Accounts.switchTo(Accounts.all.firstWhere((a) => a.mid == 10086));
      expect(await _alive(), isTrue);
    });

    test('续到一半又重新登了一次：以新登的为准', () async {
      await month();
      _b.on = {
        'cookie/refresh': () async {
          _b.on = {};
          await _scan();
        },
      };
      expect(await LoginRenew.I.run(), Renew.failed);
      expect(await _alive(), isTrue);
      expect(await LoginRenew.I.ready(), isTrue);
      expect(await LoginRenew.I.run(), Renew.done);
    });

    test('凭证对不上（换过密码之类）：扔掉凭证，登录不动，不再去问', () async {
      await month();
      _b.tokens.clear();
      expect(await LoginRenew.I.run(), Renew.failed);
      expect(await _alive(), isTrue);
      expect(await LoginRenew.I.ready(), isFalse);
      expect(await LoginRenew.I.run(), Renew.noToken);
    });

    test('退出登录、移除账号：凭证一起删', () async {
      await month();
      await BiliApi.I.logout();
      expect(await SecretBox.read('renew'), isNot(contains('refreshtoken')));
      await _scan(7);
      await Accounts.addAnother();
      expect(await SecretBox.read('renew'), contains('refreshtoken'));
      await Accounts.remove(7);
      expect(await SecretBox.read('renew'), isNot(contains('refreshtoken')));
    });
  });

  group('提醒重新登录', () {
    final now = DateTime(2026, 12, 25);

    test('才登一个月，B站 说该换 Cookie 了：不提醒', () {
      expect(
        loginWarning(
          LoginHealth(
            loggedIn: true,
            needRefresh: true,
            expires: now.add(const Duration(days: 149)),
          ),
          now,
        ),
        isNull,
      );
      expect(
        loginWarning(const LoginHealth(loggedIn: true, needRefresh: true), now),
        isNull,
        reason: '不知道哪天到期，也不拿这个吓人',
      );
    });

    test('整个走一遍：旧版登的（没有续期凭证），登了一个月', () async {
      final m = _b.mint(10086, days: 149);
      await BiliApi.I.restoreCookies(m.set);
      _b.refresh = true;
      await LoginWatch.I.check();
      expect(LoginWatch.I.health!.needRefresh, isTrue);
      expect(LoginWatch.I.warning, isNull);
      expect(await _alive(), isTrue);
    });

    test('有凭证的：悄悄续上，到期日往后挪了，也不提醒', () async {
      await _scan();
      _b.refresh = true;
      final old = await _sess();
      await LoginWatch.I.check();
      expect(await _sess(), isNot(old));
      expect(LoginWatch.I.warning, isNull);
      expect(Store.I.logs.join('\n'), contains('登录自动续上了'));
    });

    test('续不成：还是不吭声', () async {
      await _scan();
      _b
        ..refresh = true
        ..drop = {'cookie/refresh': Drop.before};
      await LoginWatch.I.check();
      expect(LoginWatch.I.warning, isNull);
      expect(await _alive(), isTrue);
    });

    test('真只剩三天：提醒；点了知道了，重开也安静一天，之后再说', () async {
      final m = _b.mint(10086, days: 3);
      await BiliApi.I.restoreCookies(m.set);
      await LoginWatch.I.check();
      expect(LoginWatch.I.warning, contains('天过期'));
      await LoginWatch.I.hide();
      expect(LoginWatch.I.warning, isNull);
      LoginWatch.I.reset(); // 重开
      await LoginWatch.I.check();
      expect(LoginWatch.I.warning, isNull);
      await Store.I.setInteger(
        'loginHideAt',
        DateTime.now()
            .subtract(const Duration(hours: 25))
            .millisecondsSinceEpoch,
      );
      expect(LoginWatch.I.warning, contains('天过期'));
    });

    test('真掉了：就算刚点过「知道了」也要说', () async {
      final m = _b.mint(10086, days: 3);
      await BiliApi.I.restoreCookies(m.set);
      await LoginWatch.I.check();
      await LoginWatch.I.hide();
      _b.live.clear();
      await LoginWatch.I.check(force: true);
      expect(LoginWatch.I.warning, contains('失效'));
    });

    test('下载只给 480P：先问 B站，登着就不怪登录，也不会每个视频都去问', () async {
      await _scan();
      await LoginWatch.I.lowQualitySeen();
      expect(LoginWatch.I.warning, isNull);
      final n = _b.asked.length;
      for (var i = 0; i < 20; i++) {
        await LoginWatch.I.lowQualitySeen();
      }
      expect(_b.asked.length, n);
      expect(
        qualityNote(
          want: 80,
          got: 32,
          accept: const [80, 64, 32],
          loggedIn: true,
        ),
        allOf(contains('登录还在'), isNot(contains('重新登录'))),
      );
      _b.live.clear();
      LoginWatch.I.reset();
      await LoginWatch.I.lowQualitySeen();
      expect(LoginWatch.I.warning, contains('失效'));
    });

    test('Cookie 没带日期：从登录信息里认出到期日', () {
      expect(
        sessExpiry('abc%2C1798163200%2Cdef*11'),
        DateTime.fromMillisecondsSinceEpoch(1798163200000),
      );
      expect(sessExpiry('abc,1798163200,def'), isNotNull);
      for (final s in ['', 'abc', 'a%2Cb%2Cc', 'a%2C12%2Cc']) {
        expect(sessExpiry(s), isNull, reason: s);
      }
    });
  });

  group('B站 自己的登录页', () {
    test('登上了才拿，缺一样都不算', () {
      expect(webCookies(''), isEmpty);
      expect(webCookies('buvid3=x; sid=1'), isEmpty);
      expect(webCookies('SESSDATA=a%2C1798163200%2Cb'), isEmpty);
      final c = webCookies(
        'buvid3=x; SESSDATA=a%2C1798163200%2Cb*11; bili_jct=j; DedeUserID=5; sid=s',
      );
      expect(c.map((e) => e.name), [
        'SESSDATA',
        'bili_jct',
        'DedeUserID',
        'sid',
      ]);
      expect(c.first.value, 'a%2C1798163200%2Cb*11');
      expect(c.first.expires, isNotNull);
      expect(c.every((e) => e.domain == '.bilibili.com'), isTrue);
    });
    test('只在 B站 的网页之间走', () {
      for (final u in [
        'https://passport.bilibili.com/h5-app/passport/login',
        'https://m.bilibili.com/',
        'about:blank',
      ]) {
        expect(webLoginMayGo(u), isTrue, reason: u);
      }
      for (final u in [
        'http://passport.bilibili.com/',
        'https://bilibili.com.evil.cn/',
        'https://evilbilibili.com/',
        'https://open.weixin.qq.com/',
        'bilibili://browser?url=x',
        'javascript:alert(1)',
      ]) {
        expect(webLoginMayGo(u), isFalse, reason: u);
      }
    });
  });

  group('人机验证页', () {
    const q = Captcha('tk', 'g</script><b>', "c'\"\\");
    test('题目当外来的东西：钻不出脚本', () {
      final h = captchaHtml(q, 'function(s){}');
      expect('</script>'.allMatches(h), hasLength(2));
      expect(h, contains(r'g\u003c/script>\u003cb>'));
    });
    test('回执缺一样都不算过', () {
      expect(readCaptcha(q, '{"ready":true}'), isNull);
      expect(readCaptcha(q, '乱七八糟'), isNull);
      expect(readCaptcha(q, '{"ok":{"geetest_validate":"v"}}'), isNull);
      expect(readCaptcha(q, '{"bad":"gt.js"}'), captchaDead);
      final p = readCaptcha(
        q,
        '{"ok":{"geetest_challenge":"c","geetest_validate":"v","geetest_seccode":"s"}}',
      );
      expect((p as CaptchaPass).token, 'tk');
    });
    test('电脑版的小页面：只认自己的网址，拿到回执就完事', () async {
      final old = HttpOverrides.current;
      HttpOverrides.global = null;
      final d = await CaptchaDesk.open(q);
      final c = HttpClient();
      Future<int> hit(
        String m,
        String url, {
        String? host,
        String? body,
      }) async {
        final r = await c.openUrl(m, Uri.parse(url));
        if (host != null) r.headers.set('host', host);
        if (body != null) r.write(body);
        final s = await r.close();
        await s.drain<void>();
        return s.statusCode;
      }

      final u = Uri.parse(d.url);
      expect(u.host, '127.0.0.1');
      expect(u.path.length, 33);
      expect(await hit('GET', d.url), 200);
      expect(await hit('GET', 'http://127.0.0.1:${u.port}/'), 404);
      expect(await hit('GET', d.url, host: 'evil.com:${u.port}'), 404);
      expect(await hit('POST', d.url, body: 'x' * 20000), 400);
      expect(
        await hit(
          'POST',
          d.url,
          body:
              '{"ok":{"geetest_challenge":"c","geetest_validate":"v","geetest_seccode":"s"}}',
        ),
        204,
      );
      expect(await d.result, isA<CaptchaPass>());
      await d.close();
      c.close(force: true);
      HttpOverrides.global = old;
    });
  });

  test('日志打码：新用到的几样也挡住', () {
    for (final s in [
      'bilibili://browser?url=https%3A%2F%2Faccount.bilibili.com%2F%3Fqrcode_key%3Dabcdef123%26from%3D',
      'tmp_token=abcdef123&x=1',
      'captcha_key=abcdef123',
      '"refresh_token":"abcdef123"',
      'TextEditingValue(text: ┤abcdef123├, selection: x)',
    ]) {
      expect(redact(s), isNot(contains('abcdef123')), reason: s);
    }
  });

  test('没网、断网都分得清（续期不会把断网当掉登录）', () async {
    await _scan();
    _b.deadAt = 0;
    await LoginWatch.I.check(force: true);
    expect(LoginWatch.I.health!.asked, isFalse);
    expect(LoginWatch.I.warning, isNull);
    expect(isOffline(const SocketException('x')), isTrue);
    expect(await Native.openBili('https://x'), isFalse);
  });
}
