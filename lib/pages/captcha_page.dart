// B站 的人机验证（极验）。题目原样摆出来，用户自己点；喵载只把题目和回执搬来搬去。
//  - 手机：放在 App 里的网页控件里
//  - 电脑：没有网页控件，在 127.0.0.1 上开一个只活几分钟的小页面，用默认浏览器打开
// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../login_api.dart';
import '../native.dart';
import '../plat.dart';

/// 摆出验证，等用户点完。关掉了返回 null；加载不出来抛 [LoginOdd]
Future<CaptchaPass?> askCaptcha(BuildContext context, Captcha q) async {
  final r = Plat.desktop
      ? await showDialog<Object>(
          context: context,
          barrierDismissible: false,
          builder: (_) => CaptchaDeskDialog(q),
        )
      : await Navigator.push<Object>(
          context,
          MaterialPageRoute(builder: (_) => CaptchaPage(q)),
        );
  if (r is String) throw LoginOdd(r);
  return r as CaptchaPass?;
}

const captchaDead = '人机验证没加载出来。看看网，再点一次';

/// 放验证的那一页。[send] 是一句 JS 函数，把结果（JSON 文字）交回喵载。
/// 用的是极验公开文档里的标准接法（gt.js + initGeetest）
String captchaHtml(Captcha q, String send) {
  // 题目是 B站 给的，照样当外面来的东西：转成 JSON 再放进脚本，尖括号也转掉
  String js(String s) => jsonEncode(s).replaceAll('<', r'\u003c');
  return '''
<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>B站 人机验证</title>
<style>
:root{color-scheme:light dark}
body{margin:0;min-height:100vh;display:flex;flex-direction:column;align-items:center;justify-content:center;
gap:16px;font:16px/1.6 system-ui,sans-serif;background:#fbf6ee;color:#3b2f27;text-align:center;padding:24px;box-sizing:border-box}
button{font:inherit;font-weight:700;border:0;border-radius:99px;padding:12px 28px;background:#d9653b;color:#fff}
button[hidden]{display:none}
@media(prefers-color-scheme:dark){body{background:#1d1916;color:#efe4d8}}
</style></head><body>
<div id="t">正在向 B站 要验证题…</div><button id="b" hidden>开始验证</button>
<script src="https://static.geetest.com/static/tools/gt.js"></script>
<script>
(function(){
var send=$send,t=document.getElementById('t'),b=document.getElementById('b'),over=false;
function bad(w){if(over)return;over=true;b.hidden=true;t.textContent='验证加载不出来';send(JSON.stringify({bad:String(w||'')}));}
if(typeof initGeetest!=='function'){bad('gt.js');return;}
initGeetest({gt:${js(q.gt)},challenge:${js(q.challenge)},offline:false,new_captcha:true,product:'bind',lang:'zh-cn',https:true},function(c){
c.onReady(function(){t.textContent='点一下，证明你不是机器人';b.hidden=false;b.onclick=function(){c.verify();};send('{"ready":true}');c.verify();});
c.onSuccess(function(){var r=c.getValidate();if(over||!r)return;over=true;b.hidden=true;t.textContent='验证好了，回喵载吧';send(JSON.stringify({ok:r}));});
c.onError(function(e){bad(e&&(e.error_code||e.msg));});
c.onClose(function(){if(!over)t.textContent='还没验证完，点下面接着来';});
});
})();
</script></body></html>''';
}

/// 网页交回来的一条消息：null = 还没完；[CaptchaPass] = 过了；文字 = 加载不出来
Object? readCaptcha(Captcha q, String msg) {
  try {
    final j = jsonDecode(msg);
    if (j is! Map) return null;
    if (j['ok'] is Map) return CaptchaPass.of(q.token, j['ok'] as Map);
    if (j.containsKey('bad')) return captchaDead;
  } on FormatException {
    // 不是我们那一页发的，不理
  }
  return null;
}

/// 多久还没出题就算加载不出来
const _patience = Duration(seconds: 25);

class CaptchaPage extends StatefulWidget {
  final Captcha q;
  const CaptchaPage(this.q, {super.key});
  @override
  State<CaptchaPage> createState() => _CaptchaPageState();
}

class _CaptchaPageState extends State<CaptchaPage> {
  late final WebViewController _c;
  Timer? _wait;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    _wait = Timer(_patience, () => _done(captchaDead));
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(
        NavigationDelegate(
          // 这一页只放验证，不让它把整页带去别的地方
          onNavigationRequest: (r) =>
              !r.isMainFrame ||
                  r.url.startsWith('about:') ||
                  r.url.startsWith('data:')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
        ),
      );
    final box = _c.addJavaScriptChannel(
      'Miao',
      onMessageReceived: (m) {
        if (m.message.contains('"ready"')) _wait?.cancel();
        _done(readCaptcha(widget.q, m.message));
      },
    );
    // iPhone 上信箱要过一会儿才装好，网页先开了就找不到它，验证结果交不回来
    if (Plat.ios) {
      unawaited(
        box.then((_) {
          if (mounted) _load();
        }, onError: (Object _) => _done(captchaDead)),
      );
    } else {
      _load();
    }
  }

  void _load() => _c.loadHtmlString(
    captchaHtml(widget.q, 'function(s){Miao.postMessage(s)}'),
  );

  void _done(Object? r) {
    if (r == null || _over || !mounted) return;
    _over = true;
    Navigator.pop(context, r);
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('B站 的人机验证')),
    body: SafeArea(top: false, child: WebViewWidget(controller: _c)),
  );
}

/// 电脑版：把验证页放在本机的一个小服务上，只有这台电脑打得开，
/// 网址里带一串随机字，别的网页猜不到；拿到结果或者关掉弹窗就收摊
class CaptchaDesk {
  final Captcha q;
  final HttpServer _s;
  final String _path;
  final _got = Completer<Object?>();

  CaptchaDesk._(this.q, this._s, this._path);

  static Future<CaptchaDesk> open(Captcha q) async {
    final r = Random.secure();
    final path = [
      for (var i = 0; i < 16; i++)
        r.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    final d = CaptchaDesk._(
      q,
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      '/$path',
    );
    d._s.listen(d._serve, onError: (Object _) {});
    return d;
  }

  String get url => 'http://127.0.0.1:${_s.port}$_path';

  /// 验证的结果；关掉了是 null
  Future<Object?> get result => _got.future;

  Future<void> _serve(HttpRequest r) async {
    final w = r.response;
    try {
      // 只认自己的网址；域名指到本机来的（DNS 重绑定）也不认
      if (r.uri.path != _path ||
          r.headers.value('host') != '127.0.0.1:${_s.port}') {
        w.statusCode = HttpStatus.notFound;
      } else if (r.method == 'POST') {
        final b = BytesBuilder(copy: false);
        await for (final c in r) {
          b.add(c);
          if (b.length > 16384) throw const FormatException('太长');
        }
        final v = readCaptcha(q, utf8.decode(b.takeBytes()));
        if (v != null && !_got.isCompleted) _got.complete(v);
        w.statusCode = HttpStatus.noContent;
      } else {
        w.headers
          ..contentType = ContentType.html
          ..set('cache-control', 'no-store')
          ..set('referrer-policy', 'no-referrer');
        w.write(
          captchaHtml(
            q,
            "function(s){fetch(location.pathname,{method:'POST',body:s})}",
          ),
        );
      }
    } catch (_) {
      w.statusCode = HttpStatus.badRequest;
    }
    await w.close();
  }

  Future<void> close() async {
    if (!_got.isCompleted) _got.complete(null);
    // 让「好了」那句先送到浏览器
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _s.close(force: true);
  }
}

class CaptchaDeskDialog extends StatefulWidget {
  final Captcha q;
  const CaptchaDeskDialog(this.q, {super.key});
  @override
  State<CaptchaDeskDialog> createState() => _CaptchaDeskDialogState();
}

class _CaptchaDeskDialogState extends State<CaptchaDeskDialog> {
  CaptchaDesk? _d;
  String _say = '正在打开浏览器…';

  @override
  void initState() {
    super.initState();
    _go();
  }

  Future<void> _go() async {
    try {
      final d = await CaptchaDesk.open(widget.q);
      if (!mounted) return unawaited(d.close());
      _d = d;
      unawaited(
        d.result.then((v) {
          if (v != null && mounted) Navigator.pop(context, v);
        }),
      );
      await _open();
    } catch (e) {
      if (mounted) Navigator.pop(context, '这台电脑开不了验证页，用手机 B站 扫码登吧');
    }
  }

  Future<void> _open() async {
    final err = await Native.openLink(_d!.url);
    if (!mounted) return;
    setState(
      () => _say = err == null
          ? '浏览器里弹出来的那一页，点完验证，这边会自己接着登'
          : '浏览器没打开，把这个网址贴进去：\n${_d!.url}',
    );
  }

  @override
  void dispose() {
    unawaited(_d?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('B站 的人机验证'),
    content: SelectableText(_say),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('算了'),
      ),
      FilledButton(
        onPressed: _d == null ? null : _open,
        child: const Text('再开一次'),
      ),
    ],
  );
}
