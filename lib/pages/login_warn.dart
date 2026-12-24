// v1.4.0：登录快过期 / 掉了的提醒条，放在主页和任务页顶上
// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../accounts.dart' show appReboot;
import '../login_watch.dart';
import 'login_page.dart';

class LoginWarnBanner extends StatelessWidget {
  final EdgeInsetsGeometry margin;
  const LoginWarnBanner({
    super.key,
    this.margin = const EdgeInsets.only(top: 10),
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: LoginWatch.I,
      builder: (context, _) {
        final w = LoginWatch.I.warning;
        if (w == null) return const SizedBox.shrink();
        final cs = Theme.of(context).colorScheme;
        return Container(
          margin: margin,
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 6),
          decoration: BoxDecoration(
            color: cs.errorContainer,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.qr_code_scanner,
                    color: cs.onErrorContainer,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      w,
                      style: TextStyle(
                        color: cs.onErrorContainer,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: LoginWatch.I.hide,
                    child: Text(
                      '知道了',
                      style: TextStyle(color: cs.onErrorContainer),
                    ),
                  ),
                  FilledButton(
                    onPressed: () => relogin(context),
                    child: const Text('重新扫码'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 不退出当前账号，直接再扫一次码（新登录信息会盖掉旧的）
Future<void> relogin(BuildContext context) async {
  final ok = await Navigator.push<bool>(
    context,
    MaterialPageRoute(builder: (_) => const LoginPage()),
  );
  await LoginWatch.I.relogged();
  if (ok == true) appReboot?.call(); // 主页也换成登着的样子
}
