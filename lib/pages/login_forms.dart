// 登录页里要打字的几块：短信、密码、再核对一下手机。
// 输入框里的东西只在内存里，登上、关掉就清；不让输入法学、不叫系统的密码本存。
import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../adapt.dart';
import '../login_api.dart';
import '../native.dart';
import '../plat.dart';
import '../ui.dart';
import '../widgets.dart' show toast;
import 'captcha_page.dart';

typedef OnStep = Future<void> Function(LoginStep s);

/// 出错时的一句红字
class _Oops extends StatelessWidget {
  final String s;
  const _Oops(this.s);
  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: calm(context) ? Duration.zero : Mo.fast,
    alignment: Alignment.topCenter,
    child: s.isEmpty
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.only(top: Sp.m),
            child: Text(
              s,
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
  );
}

/// 忙的时候按不动、出错留一句话：三块都一样
mixin _Busy<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String err = '';

  /// 做成了返回 true
  Future<bool> run(Future<void> Function() f) async {
    if (busy) return false;
    setState(() {
      busy = true;
      err = '';
    });
    try {
      await f();
      return true;
    } on CaptchaClosed {
      return false; // 他自己关掉的，不用说什么
    } catch (e) {
      if (mounted) setState(() => err = loginSay(e));
      return false;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

/// 主按钮。登录页上糖果渐变只给「去 B站 App」，这里用普通的
class _Go extends StatelessWidget {
  final String label;
  final bool busy;
  final VoidCallback? onTap;
  const _Go(this.label, {required this.busy, this.onTap});
  @override
  Widget build(BuildContext context) => FilledButton(
    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
    onPressed: busy ? null : onTap,
    child: Text(busy ? '等一下…' : label),
  );
}

/// 验证码输入框 + 发送按钮（发过要等一分钟才能再发）
class SmsCodeRow extends StatefulWidget {
  final TextEditingController code;
  final Future<bool> Function() send;
  final VoidCallback onSubmit;
  final bool busy;
  const SmsCodeRow({
    super.key,
    required this.code,
    required this.send,
    required this.onSubmit,
    required this.busy,
  });
  @override
  State<SmsCodeRow> createState() => _SmsCodeRowState();
}

class _SmsCodeRowState extends State<SmsCodeRow> {
  Timer? _t;
  int _left = 0;
  final _focus = FocusNode();

  Future<void> _send() async {
    if (!await widget.send() || !mounted) return;
    _focus.requestFocus();
    final end = DateTime.now().add(const Duration(seconds: 60));
    setState(() => _left = 60);
    // 按钟算，切到后台再回来不会慢
    _t = Timer.periodic(const Duration(seconds: 1), (t) {
      final n = end.difference(DateTime.now()).inSeconds;
      if (n <= 0) t.cancel();
      setState(() => _left = n < 0 ? 0 : n);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.code,
    focusNode: _focus,
    keyboardType: TextInputType.number,
    textInputAction: TextInputAction.done,
    autofillHints: const [AutofillHints.oneTimeCode],
    enableIMEPersonalizedLearning: false,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(8),
    ],
    onSubmitted: (_) => widget.onSubmit(),
    decoration: InputDecoration(
      labelText: '短信验证码',
      suffixIcon: Padding(
        padding: const EdgeInsets.only(right: 4),
        child: TextButton(
          onPressed: widget.busy || _left > 0 ? null : _send,
          child: Text(_left > 0 ? '$_left 秒后再发' : '发验证码'),
        ),
      ),
    ),
  );
}

/// 常用的几个区号；别的地方的号用 B站 自己的登录页
const dialCodes = [
  ('86', '中国大陆'),
  ('852', '中国香港'),
  ('853', '中国澳门'),
  ('886', '中国台湾'),
  ('65', '新加坡'),
  ('60', '马来西亚'),
  ('81', '日本'),
  ('82', '韩国'),
  ('66', '泰国'),
  ('1', '美国、加拿大'),
  ('44', '英国'),
  ('61', '澳大利亚'),
];

bool telOk(String cid, String tel) => cid == '86'
    ? RegExp(r'^1\d{10}$').hasMatch(tel)
    : RegExp(r'^\d{5,14}$').hasMatch(tel);

class SmsForm extends StatefulWidget {
  final OnStep onStep;
  final ShowCaptcha captcha;
  const SmsForm({super.key, required this.onStep, required this.captcha});
  @override
  State<SmsForm> createState() => _SmsFormState();
}

class _SmsFormState extends State<SmsForm> with _Busy {
  final _tel = TextEditingController(), _code = TextEditingController();
  String _cid = '86';

  /// 发短信时 B站 给的钥匙，和它配的是哪个号
  (String, String, String)? _sent;

  @override
  void dispose() {
    _tel.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<bool> _send() => run(() async {
    final tel = _tel.text;
    if (!telOk(_cid, tel)) throw const LoginOdd('手机号没填对');
    final cid = _cid;
    _sent = (cid, tel, await LoginApi.smsSend(cid, tel, widget.captcha));
    if (mounted) toast(context, '短信发出去了');
  });

  Future<void> _login() => run(() async {
    final s = _sent;
    if (s == null || s.$1 != _cid || s.$2 != _tel.text) {
      throw const LoginOdd('先点「发验证码」');
    }
    if (_code.text.length < 4) throw const LoginOdd('验证码没填全');
    final step = await LoginApi.smsLogin(s.$1, s.$2, _code.text, s.$3);
    _code.clear();
    await widget.onStep(step);
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _tel,
        keyboardType: TextInputType.phone,
        textInputAction: TextInputAction.next,
        autofillHints: const [AutofillHints.telephoneNumberNational],
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(14),
        ],
        decoration: InputDecoration(
          labelText: '手机号',
          prefixIcon: PopupMenuButton<String>(
            tooltip: '换区号',
            initialValue: _cid,
            onSelected: (v) => setState(() => _cid = v),
            itemBuilder: (_) => [
              for (final (c, n) in dialCodes)
                PopupMenuItem(value: c, child: Text('+$c  $n')),
            ],
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('+$_cid', style: Ty.row(context)),
                  const Icon(Icons.arrow_drop_down_rounded, size: 20),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: Sp.m),
      SmsCodeRow(code: _code, send: _send, onSubmit: _login, busy: busy),
      _Oops(err),
      const SizedBox(height: Sp.l),
      _Go('登录', busy: busy, onTap: _login),
    ],
  );
}

class PasswordForm extends StatefulWidget {
  final OnStep onStep;
  final ShowCaptcha captcha;
  const PasswordForm({super.key, required this.onStep, required this.captcha});
  @override
  State<PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends State<PasswordForm> with _Busy {
  final _user = TextEditingController(), _pwd = TextEditingController();
  bool _see = false;

  @override
  void dispose() {
    _user.dispose();
    _pwd.dispose();
    super.dispose();
  }

  Future<void> _login() => run(() async {
    final u = _user.text.trim();
    if (u.isEmpty || _pwd.text.isEmpty) throw const LoginOdd('账号和密码都要填');
    FocusScope.of(context).unfocus();
    final step = await LoginApi.passwordLogin(u, _pwd.text, widget.captcha);
    _pwd.clear();
    await widget.onStep(step);
  });

  @override
  Widget build(BuildContext context) => AutofillGroup(
    onDisposeAction: AutofillContextAction.cancel, // 关掉时别问「要不要保存密码」
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _user,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.username],
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(labelText: '手机号或邮箱'),
        ),
        const SizedBox(height: Sp.m),
        TextField(
          controller: _pwd,
          obscureText: !_see,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.password],
          autocorrect: false,
          enableSuggestions: false,
          enableIMEPersonalizedLearning: false,
          onSubmitted: (_) => _login(),
          decoration: InputDecoration(
            labelText: '密码',
            suffixIcon: IconButton(
              tooltip: _see ? '藏起来' : '看一眼密码',
              icon: Icon(
                _see
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: () => setState(() => _see = !_see),
            ),
          ),
        ),
        _Oops(err),
        const SizedBox(height: Sp.l),
        _Go('登录', busy: busy, onTap: _login),
      ],
    ),
  );
}

/// B站 登录页底下也有的那几句，原意照搬：登录就是同意它的协议，没注册过的号会直接开新号
class LoginRules extends StatelessWidget {
  const LoginRules({super.key});

  @override
  Widget build(BuildContext context) {
    Widget link(String s, String url) => InkWell(
      onTap: () async {
        final e = await Native.openLink(url);
        if (e != null && context.mounted) toast(context, e);
      },
      child: Text(
        s,
        style: Ty.sub(
          context,
          color: Theme.of(context).colorScheme.primary,
        ).copyWith(decoration: TextDecoration.underline),
      ),
    );
    return Column(
      children: [
        Text(
          // iPhone 不让 App 拦截屏，不能说截不了
          '没注册过的手机号，用验证码登录会直接开一个新号。\n账号和密码只发给 B站，喵载不存；'
          '${Plat.ios ? '这两页别截图，也别录屏。' : '这两页截不了图。'}',
          textAlign: TextAlign.center,
          style: Ty.sub(context),
        ),
        const SizedBox(height: Sp.xs),
        Wrap(
          alignment: WrapAlignment.center,
          children: [
            Text('登录就是同意 B站 的', style: Ty.sub(context)),
            link('用户协议', 'https://www.bilibili.com/protocal/licence.html'),
            Text('和', style: Ty.sub(context)),
            link(
              '隐私政策',
              'https://www.bilibili.com/blackboard/privacy-policy.html',
            ),
          ],
        ),
      ],
    );
  }
}

/// 密码对了，B站 还要核对一下手机：发条短信，填回来
class PhoneCheckPage extends StatefulWidget {
  final LoginPhoneCheck check;
  const PhoneCheckPage(this.check, {super.key});
  @override
  State<PhoneCheckPage> createState() => _PhoneCheckPageState();
}

class _PhoneCheckPageState extends State<PhoneCheckPage> with _Busy {
  final _code = TextEditingController();
  String? _tel, _key;
  bool _asked = false;

  @override
  void initState() {
    super.initState();
    _who();
  }

  Future<void> _who() => run(() async {
    _tel = await LoginApi.phoneOf(widget.check);
    if (mounted) setState(() => _asked = true);
  });

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<bool> _send() => run(() async {
    _key = await LoginApi.phoneSend(
      widget.check,
      (q) => askCaptcha(context, q),
    );
    if (mounted) toast(context, '短信发出去了');
  });

  Future<void> _go() => run(() async {
    final k = _key;
    if (k == null) throw const LoginOdd('先点「发验证码」');
    if (_code.text.length < 4) throw const LoginOdd('验证码没填全');
    final s = await LoginApi.phoneVerify(widget.check, _code.text, k);
    _code.clear();
    if (mounted) Navigator.pop(context, s);
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('再核对一下手机')),
    body: ListView(
      padding: padWide(context, const EdgeInsets.all(Sp.page), max: 460),
      children: [
        MzCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _tel == null ? 'B站 觉得这次登录有点眼生' : '发短信到 $_tel',
                style: Ty.card(context),
              ),
              const SizedBox(height: Sp.xs),
              Text(
                _asked && _tel == null
                    ? '这个账号没绑手机，这条路核对不了。退回去，用 B站 App 确认来登'
                    : '密码是对的，B站 要再收一条短信确认是你本人。这是它的规矩，喵载绕不过去',
                style: Ty.sub(context),
              ),
              if (_tel != null) ...[
                const SizedBox(height: Sp.l),
                SmsCodeRow(code: _code, send: _send, onSubmit: _go, busy: busy),
              ],
              _Oops(err),
              const SizedBox(height: Sp.l),
              if (_tel != null)
                _Go('确认', busy: busy, onTap: _go)
              else if (err.isNotEmpty)
                _Go('再试一次', busy: busy, onTap: _who),
            ],
          ),
        ),
      ],
    ),
  );
}
