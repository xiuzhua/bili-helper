// 登录页。四条路：
//  1. 跳到 B站 App 点一下确认（手机上放最上面，同一台手机就能登）
//  2. 短信验证码  3. 密码  4. 扫码（另一台手机，或者电脑版）
// 都走不通时，下面还有 B站 自己的登录页。
// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../adapt.dart';
import '../api.dart';
import '../login_api.dart';
import '../login_wait.dart';
import '../native.dart';
import '../online.dart';
import '../plat.dart';
import '../secret_screen.dart';
import '../ui.dart';
import '../widgets.dart' show toast;
import 'captcha_page.dart';
import 'login_forms.dart';
import 'web_login_page.dart';

enum _Way { sms, pwd, qr }

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage>
    with BackOnline, WidgetsBindingObserver {
  @override
  bool get stuck => _url == null;
  @override
  void again() => _newQr();

  static const _ways = {
    _Way.sms: ('验证码', Icons.sms_outlined),
    _Way.pwd: ('密码', Icons.lock_outline_rounded),
    _Way.qr: ('扫码', Icons.qr_code_rounded),
  };

  /// 电脑上扫码最顺手，放第一个
  final _order = Plat.desktop
      ? const [_Way.qr, _Way.sms, _Way.pwd]
      : const [_Way.sms, _Way.pwd, _Way.qr];
  late _Way _way = _order.first;

  String? _url;
  String _key = '';
  DateTime _born = DateTime(0);
  String _tip = '';
  Timer? _timer;
  bool _polling = false;

  /// 跳去 B站 了，等他点确认
  bool _away = false;
  bool _jumping = false, _over = false;
  bool _held = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _guard();
    _newQr();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    if (_held) SecretScreen.release();
    unawaited(LoginWait.drop());
    super.dispose();
  }

  /// 从 B站 回来了：不等下一轮，马上问
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed && _away) _poll(back: true);
  }

  /// 有密码、验证码的两页不让截屏；二维码那页要能截（截图给 B站 识别）
  void _guard() {
    final want = _way != _Way.qr;
    if (want == _held) return;
    _held = want;
    want ? SecretScreen.hold() : SecretScreen.release();
  }

  void _pick(_Way w) {
    setState(() => _way = w);
    _guard();
    if (w == _Way.qr && _stale) _newQr();
  }

  // ---------------- 二维码 / 跳转 ----------------

  /// 剩不到一分钟就换新的，免得跳过去刚好过期
  bool get _stale =>
      _url == null ||
      DateTime.now().difference(_born) >
          LoginWait.life - const Duration(seconds: 60);

  Future<void>? _getting;

  /// 正在要的话就等那一张：一张码配一个钟，要两张会留下一个没人管的钟
  Future<void> _newQr() =>
      _getting ??= _fetchQr().whenComplete(() => _getting = null);

  Future<void> _fetchQr() async {
    _timer?.cancel();
    _away = false;
    setState(() {
      _url = null;
      _tip = '';
    });
    try {
      final (url, key) = await BiliApi.I.qrGenerate();
      if (!mounted) return;
      setState(() {
        _url = url;
        _key = key;
        _born = DateTime.now();
      });
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _tip = isOffline(e)
            ? '没连上网，还登不了。连上会自己再来'
            : 'B站 没给登录码：${friendly(e)}',
      );
    }
  }

  Future<void> _jump() async {
    if (_jumping) return;
    setState(() => _jumping = true);
    try {
      if (_stale) await _newQr();
      final url = _url;
      if (url == null || !mounted) return;
      // 先存好再走：喵载在后台可能被系统关掉
      await LoginWait.keep(_key, _born);
      if (await Native.openBili(url)) {
        _away = true;
        _say('在 B站 点「确认登录」，再回到喵载');
      } else {
        await LoginWait.drop();
        _say('没找到 B站 App，或者系统没让跳。用下面的验证码、密码也能登');
      }
    } finally {
      if (mounted) setState(() => _jumping = false);
    }
  }

  void _say(String s) {
    if (mounted && s != _tip) setState(() => _tip = s);
  }

  Future<void> _poll({bool back = false}) async {
    // 没在扫码、也没跳出去，就不去烦 B站
    if (_polling || _over || (_way != _Way.qr && !_away)) return;
    _polling = true;
    try {
      switch (await BiliApi.I.qrPoll(_key)) {
        case 0:
          await _finish();
        case 86090:
          _say(_away ? 'B站 已经打开了，还差点一下「确认登录」' : '已扫码，请在手机上点确认');
        case 86038:
          _timer?.cancel();
          if (_away) {
            await _newQr();
            _say('刚才那张码过期了，再点一次就好');
          } else {
            _say('二维码过期了，点下面刷新');
          }
        default:
          if (back) _say('还没确认呢。再跳一次，或者用下面的办法登');
      }
    } catch (e) {
      _say(isOffline(e) ? '网断了一下，连上接着等你' : '没问到登录结果：${friendly(e)}');
    } finally {
      _polling = false;
    }
  }

  // ---------------- 登上以后 ----------------

  Future<void> _land(LoginStep s) async {
    if (s is LoginPhoneCheck) {
      final ok = await Navigator.push<LoginStep>(
        context,
        MaterialPageRoute(builder: (_) => PhoneCheckPage(s)),
      );
      if (ok is LoginDone && mounted) await _finish();
    } else if (s is LoginDone) {
      await _finish(isNew: s.isNew);
    }
  }

  Future<void> _finish({bool isNew = false}) async {
    if (_over) return;
    var ok = true;
    try {
      ok = (await BiliApi.I.nav()).isLogin;
    } catch (_) {
      // 登录信息已经到手了，只是这会儿没问到：先进去，主页会接着问
      if (!(await BiliApi.I.loginCookies()).containsKey('SESSDATA')) rethrow;
    }
    if (!mounted || _over) return;
    if (!ok) {
      _timer?.cancel();
      _away = false;
      return _say('B站 说登上了，但没生效，再试一次');
    }
    _over = true;
    _timer?.cancel();
    if (isNew) toast(context, '这个手机号没注册过，B站 给你开了个新号');
    Navigator.pop(context, true);
  }

  Future<void> _web() async {
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const WebLoginPage()),
    );
    if (ok != true || !mounted) return;
    try {
      await _finish();
    } catch (e) {
      _say('登上了，但没连上 B站：${friendly(e)}');
    }
  }

  // ---------------- 样子 ----------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: HueBar((z) => z.home, title: const Text('登录 B站')),
      body: ListView(
        padding: padWide(
          context,
          EdgeInsets.fromLTRB(
            Sp.page,
            Plat.desktop ? Sp.l : 0,
            Sp.page,
            Sp.xxl,
          ),
          max: 460,
        ),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        children: [
          if (!Plat.desktop) ...[
            HeadLap((z) => z.home, bite: 76, child: _jumpCard()),
            const SizedBox(height: 18),
          ],
          MzSeg(
            labels: [for (final w in _order) _ways[w]!.$1],
            icons: [for (final w in _order) _ways[w]!.$2],
            index: _order.indexOf(_way),
            onTap: (i) => _pick(_order[i]),
          ),
          const SizedBox(height: Sp.l),
          MzCard(
            // 三页都留着：切来切去，填了一半的手机号还在
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Offstage(
                  offstage: _way != _Way.sms,
                  child: SmsForm(onStep: _land, captcha: _captcha),
                ),
                Offstage(
                  offstage: _way != _Way.pwd,
                  child: PasswordForm(onStep: _land, captcha: _captcha),
                ),
                if (_way == _Way.qr) _qr(),
              ],
            ),
          ),
          const SizedBox(height: Sp.m),
          if (_way != _Way.qr) const LoginRules(),
          if (!Plat.desktop)
            TextButton(onPressed: _web, child: const Text('登不上？打开 B站 自己的登录页')),
          Text('建议用小号', textAlign: TextAlign.center, style: Ty.sub(context)),
        ],
      ),
    );
  }

  Future<CaptchaPass?> _captcha(Captcha q) => askCaptcha(context, q);

  Widget _jumpCard() => MzCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('手机里有 B站？点一下就登', style: Ty.card(context)),
        const SizedBox(height: Sp.xs),
        Text('跳过去点「确认登录」，回来就好了，不用输东西', style: Ty.sub(context)),
        const SizedBox(height: Sp.m),
        MzButton(
          _away ? '再跳一次' : '去 B站 App 确认',
          icon: Icons.open_in_new_rounded,
          wide: true,
          onTap: _jumping ? null : _jump,
        ),
        if (_tip.isNotEmpty && _way != _Way.qr)
          Padding(
            padding: const EdgeInsets.only(top: Sp.m),
            child: Text(_tip, textAlign: TextAlign.center),
          ),
      ],
    ),
  );

  Widget _qr() => Column(
    children: [
      if (_url != null)
        // 二维码也戴上猫耳；四周留白不能少，不然扫不出来
        Container(
          margin: const EdgeInsets.only(top: 22),
          decoration: ShapeDecoration(
            shape: const EarsBorder(radius: 30, ear: 22),
            color: Colors.white,
            shadows: context.mz.floating,
          ),
          padding: const EdgeInsets.all(18),
          child: QrImageView(
            data: _url!,
            // 分屏、小屏放不下就缩一点，别把码切掉
            size: (MediaQuery.sizeOf(context).width - 120).clamp(140.0, 220.0),
          ),
        )
      else
        const SizedBox(height: 256, child: Center(child: MzLoading())),
      const SizedBox(height: Sp.l),
      Text(
        _tip.isNotEmpty
            ? _tip
            : _url == null
            ? '正在获取二维码…'
            : '用 B站 App 扫这张码',
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: Sp.s),
      Text(
        Plat.desktop ? '打开手机 B站，用里面的扫一扫' : '只有一台手机：截图，在 B站 App 的扫一扫里选相册识别',
        textAlign: TextAlign.center,
        style: Ty.sub(context),
      ),
      const SizedBox(height: Sp.m),
      OutlinedButton.icon(
        icon: const Icon(Icons.refresh),
        label: const Text('刷新二维码'),
        onPressed: _newQr,
      ),
    ],
  );
}
