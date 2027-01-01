// 后备：直接打开 B站 自己的登录页（系统网页控件，用控件自己的身份，不冒充 B站 App）。
// B站 哪天改了接口，喵载自己画的短信、密码登录不灵了，这里照样能登。
// 密码、验证码是打在 B站 的网页里的，喵载看不到；登上以后只把登录信息拿过来，再把网页里那份擦掉。
// 做法和 link-downloader（GPL-3.0）的 B站 登录页一样。
import 'dart:async';
import 'dart:io' show Cookie;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../adapt.dart';
import '../api.dart';
import '../login_renew.dart';
import '../native.dart';
import '../plat.dart';
import '../secret_screen.dart';
import '../ui.dart';

/// 网页控件给的「名字=值; 名字=值」→ 登录 Cookie。缺了要紧的就是还没登上，返回空
List<Cookie> webCookies(String raw) {
  final m = <String, String>{};
  for (final p in raw.split(';')) {
    final i = p.indexOf('=');
    if (i <= 0) continue;
    final k = p.substring(0, i).trim(), v = p.substring(i + 1).trim();
    if (BiliApi.loginCookieNames.contains(k) && v.isNotEmpty) m[k] = v;
  }
  if (!m.containsKey('SESSDATA') || !m.containsKey('bili_jct')) return const [];
  final till = sessExpiry(m['SESSDATA']!);
  return [
    for (final e in m.entries)
      Cookie(e.key, e.value)
        ..domain = '.bilibili.com'
        ..path = '/'
        ..secure = true
        ..httpOnly = e.key == 'SESSDATA'
        ..expires = till,
  ];
}

/// 登录页里只许在 B站 自己的网页之间走
bool webLoginMayGo(String url) {
  final u = Uri.tryParse(url);
  if (u == null) return false;
  if (u.scheme == 'about') return true;
  return u.scheme == 'https' &&
      (u.host == 'bilibili.com' || u.host.endsWith('.bilibili.com'));
}

/// iPhone 的网页控件把「这次跳转被取消了」也当出错报上来：-999 是换了别的页，
/// 102 是喵载自己不让它跳（比如网页想自己打开 B站 App）。页面还好好的，不算打不开
bool webLoginNoise(int code) => code == -999 || code == 102;

class WebLoginPage extends StatefulWidget {
  const WebLoginPage({super.key});
  @override
  State<WebLoginPage> createState() => _WebLoginPageState();
}

class _WebLoginPageState extends State<WebLoginPage> {
  static final _home = Uri.parse(
    'https://passport.bilibili.com/h5-app/passport/login?gourl=https%3A%2F%2Fm.bilibili.com%2F',
  );

  late final WebViewController _c;
  Timer? _timer;
  int _progress = 0;
  String _err = '';
  bool _busy = false, _over = false;

  @override
  void initState() {
    super.initState();
    SecretScreen.hold();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageStarted: (_) {
            if (mounted && _err.isNotEmpty) setState(() => _err = '');
          },
          onPageFinished: (_) => _look(),
          onWebResourceError: (e) {
            if (e.isForMainFrame != true || !mounted) return;
            if (Plat.ios && webLoginNoise(e.errorCode)) return;
            setState(() => _err = '打不开（${e.errorCode}）：${e.description}');
          },
          onNavigationRequest: (r) {
            if (!r.isMainFrame || webLoginMayGo(r.url)) {
              return NavigationDecision.navigate;
            }
            // iPhone 上网页一打开就想跳 B站 App，不是人点的，拦下就好，不用提醒
            if (Plat.ios && !r.url.startsWith('http')) {
              return NavigationDecision.prevent;
            }
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('这里只能用手机号或密码登，微信、QQ 登录走不通')),
              );
            }
            return NavigationDecision.prevent;
          },
        ),
      );
    _start();
  }

  Future<void> _start() async {
    // 先擦掉上次留下的，不然会把旧的当成刚登上的
    await Native.webLogout();
    if (!mounted) return;
    await _c.loadRequest(_home);
    // 登上以后网页不一定会跳走，隔一会儿看一眼
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _look());
  }

  /// iPhone 上头一次就没打开的页面，「重新加载」是没反应的（它还没有网址可以重来），要从头开
  void _again() {
    if (!Plat.ios) {
      _c.reload();
      return;
    }
    setState(() => _err = '');
    unawaited(_c.loadRequest(_home));
  }

  Future<void> _look() async {
    if (_busy || _over || !mounted) return;
    _busy = true;
    try {
      final cs = webCookies(await Native.webLogin());
      if (cs.isEmpty || !mounted) return;
      _over = true;
      _timer?.cancel();
      await BiliApi.I.putLoginCookies(cs);
      await LoginRenew.I.remember(''); // 这条路拿不到续期凭证，旧的不能留着
      await Native.webLogout();
      if (mounted) Navigator.pop(context, true);
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    SecretScreen.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('B站 的登录页')),
      body: SafeArea(
        top: false,
        child: Stack(
          children: [
            WebViewWidget(controller: _c),
            if (_progress < 100)
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: MzBar(_progress / 100, height: 3),
              ),
            if (_err.isNotEmpty)
              Positioned.fill(
                child: ColoredBox(
                  color: cs.surface,
                  child: CenterScroll(
                    child: MzEmpty(
                      title: '登录页没打开',
                      sub: _err,
                      icon: Icons.wifi_off_rounded,
                      action: '再试一次',
                      onAction: _again,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
