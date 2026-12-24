import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../online.dart';
import '../adapt.dart';
import '../api.dart';
import '../ui.dart';

/// 扫码登录：用另一台手机上的 B站 App 扫，或截图后在 B站 App 里识别
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> with BackOnline {
  @override
  bool get stuck => _url == null;
  @override
  void again() => _newQr();

  String? _url;
  String _key = '';
  String _tip = '正在获取二维码…';
  Timer? _timer;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    _newQr();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _newQr() async {
    _timer?.cancel();
    setState(() {
      _url = null;
      _tip = '正在获取二维码…';
    });
    try {
      final (url, key) = await BiliApi.I.qrGenerate();
      _key = key;
      if (!mounted) return;
      setState(() {
        _url = url;
        _tip = '用小号的 B站 App 扫码';
      });
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _tip = isOffline(e)
            ? '没连上网，拿不到二维码。连上会自己再来'
            : '没拿到二维码：${friendly(e)}',
      );
    }
  }

  Future<void> _poll() async {
    if (_polling) return;
    _polling = true;
    try {
      final code = await BiliApi.I.qrPoll(_key);
      switch (code) {
        case 0:
          _timer?.cancel();
          final nav = await BiliApi.I.nav();
          if (!mounted) return;
          if (nav.isLogin) {
            Navigator.pop(context, true);
          } else {
            setState(() => _tip = '扫码成功但登录状态没生效，请重试');
          }
        case 86090:
          setState(() => _tip = '已扫码，请在手机上点确认');
        case 86038:
          _timer?.cancel();
          setState(() => _tip = '二维码过期了，点下面刷新');
        default:
          break;
      }
    } catch (e) {
      if (mounted)
        setState(
          () =>
              _tip = isOffline(e) ? '网断了一下，连上接着等你扫' : '没问到扫码结果：${friendly(e)}',
        );
    } finally {
      _polling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('扫码登录')),
      body: CenterScroll(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
                    // 分屏、小屏放不下 240 就缩一点，别把码切掉
                    size: (MediaQuery.sizeOf(context).width - 84).clamp(
                      140.0,
                      240.0,
                    ),
                  ),
                )
              else
                const SizedBox(height: 276, child: Center(child: MzLoading())),
              const SizedBox(height: 16),
              Text(_tip, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              const Text(
                '只有一台手机的话：截图 → 在 B站 App 的扫一扫里选相册识别',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                icon: const Icon(Icons.refresh),
                label: const Text('刷新二维码'),
                onPressed: _newQr,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
