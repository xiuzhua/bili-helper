// 整个项目都还用 material.dart（Flutter 3.47 起标了弃用），等统一迁到 material_ui 再一起换
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../native.dart';
import '../plat.dart';
import '../toy.dart';
import '../adapt.dart';
import '../sys_bars.dart';

/// v1.5.0：在 App 里玩一个 Toy 作品（系统 WebView 打开 www.bilibili.com/toy/<slug>/）。
/// 用系统 WebView 自己的身份访问，不冒充 B站 App：作者设了「仅 App 内打开」的作品
/// 会显示 B站 的引导页，这时点右上角「去 B站 App 玩」。
class ToyPlayPage extends StatefulWidget {
  final ToyWork work;
  const ToyPlayPage({super.key, required this.work});
  @override
  State<ToyPlayPage> createState() => _ToyPlayPageState();
}

class _ToyPlayPageState extends State<ToyPlayPage> {
  late final WebViewController _c;
  int _progress = 0;
  String _err = '';
  bool _full = false;
  bool _landscape = false;
  bool _wasTall = true; // 点「横屏玩」之前是竖着的

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageStarted: (_) {
            if (mounted) setState(() => _err = '');
          },
          onWebResourceError: (e) {
            // 只管整页打不开；图片、统计脚本之类加载失败不打扰
            if (e.isForMainFrame != true || !mounted) return;
            // iPhone：换了网址、被我们拦下的跳转也会报「出错」，不是真的打不开
            if (Plat.ios && (e.errorCode == -999 || e.errorCode == 102)) return;
            setState(() => _err = '打不开（${e.errorCode}）：${e.description}');
          },
          onNavigationRequest: _onNav,
        ),
      )
      ..loadRequest(Uri.parse(widget.work.url));
  }

  @override
  void dispose() {
    // 正在拆页面，不能马上通知外层重画，等这一帧结束
    if (_full) {
      WidgetsBinding.instance.addPostFrameCallback((_) => SideInset.release());
    }
    // 退出时恢复：系统栏显示、方向跟随手机
    SysBars.show();
    _freeTurn(Plat.ios && _landscape && _wasTall);
    super.dispose();
  }

  NavigationDecision _onNav(NavigationRequest r) {
    if (!r.isMainFrame) return NavigationDecision.navigate;
    switch (toyNavFor(r.url)) {
      case ToyNav.allow:
        return NavigationDecision.navigate;
      case ToyNav.external:
        _askExternal(r.url);
        return NavigationDecision.prevent;
      case ToyNav.block:
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('这个作品想打开 B站 以外的链接，已拦下')));
        }
        return NavigationDecision.prevent;
    }
  }

  /// 作品想跳到视频 / 空间 / 动态等 B站 页面：问一句再交给 B站 App
  Future<void> _askExternal(String url) async {
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: const Text('去 B站 打开？'),
        content: Text(
          '作品想打开：\n$url',
          maxLines: 6,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('不了'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('打开'),
          ),
        ],
      ),
    );
    if (ok == true) await _openOutside(url);
  }

  Future<void> _openOutside(String url) async {
    // v1.5.1：原生那边只放行 https 的 B站 链接，http 的先升成 https
    final u = url.startsWith('http://')
        ? url.replaceFirst('http://', 'https://')
        : url;
    final err = await Native.openLink(u);
    if (err != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  /// iPhone 上头一次就没打开的页面，「重新加载」是没反应的（它还没有网址可以重来），要从头开
  Future<void> _again() async {
    if (Plat.ios && (_err.isNotEmpty || await _c.currentUrl() == null)) {
      if (mounted) setState(() => _err = '');
      return _c.loadRequest(Uri.parse(widget.work.url));
    }
    await _c.reload();
  }

  /// 放开方向。iPhone 锁着竖屏时，光说「哪个方向都行」它会一直横着：先转回竖的，再放开
  static Future<void> _freeTurn(bool upright) async {
    if (upright) {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    await SystemChrome.setPreferredOrientations(const []);
  }

  Future<void> _toggleFull() async {
    setState(() => _full = !_full);
    _full ? SideInset.hold() : SideInset.release();
    _full
        ? await SystemChrome.setEnabledSystemUIMode(
            SystemUiMode.immersiveSticky,
          )
        : await SysBars.show();
  }

  Future<void> _toggleLandscape() async {
    if (!_landscape) {
      _wasTall = MediaQuery.orientationOf(context) == Orientation.portrait;
    }
    setState(() => _landscape = !_landscape);
    if (!_landscape) return _freeTurn(Plat.ios && _wasTall);
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  void _menu(String v) {
    final w = widget.work;
    switch (v) {
      case 'app':
        _openOutside(w.url);
      case 'dyn':
        _openOutside(w.dynamicUrl);
      case 'copy':
        Clipboard.setData(ClipboardData(text: w.url));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已复制链接')));
      case 'reload':
        _again();
      case 'land':
        _toggleLandscape();
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.work;
    final cs = Theme.of(context).colorScheme;
    final web = Stack(
      children: [
        WebViewWidget(controller: _c),
        if (_progress < 100)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: LinearProgressIndicator(
              value: _progress / 100,
              minHeight: 2,
            ),
          ),
        if (_err.isNotEmpty)
          Positioned.fill(
            child: ColoredBox(
              color: cs.surface,
              child: CenterScroll(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_err, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton(
                            onPressed: _again,
                            child: const Text('重试'),
                          ),
                          OutlinedButton(
                            onPressed: () => _openOutside(w.url),
                            child: const Text('去 B站 App 玩'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (_full)
          Positioned(
            // iPhone 横过来，刘海可能在右边
            right: 8 + (Plat.ios ? MediaQuery.paddingOf(context).right : 0),
            top: MediaQuery.paddingOf(context).top + 8,
            child: Material(
              color: Colors.black45,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: '退出全屏',
                color: Colors.white,
                icon: const Icon(Icons.fullscreen_exit),
                onPressed: _toggleFull,
              ),
            ),
          ),
      ],
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_full) {
          await _toggleFull();
          return;
        }
        if (await _c.canGoBack()) {
          await _c.goBack();
          return;
        }
        if (context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: _full
            ? null
            : AppBar(
                title: Text(
                  w.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                actions: [
                  // 左上角的返回是先退作品里的网页。iPhone 没有别的出路，另给一个直接关掉的
                  if (Plat.ios)
                    IconButton(
                      tooltip: '不玩了',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  IconButton(
                    tooltip: '全屏',
                    icon: const Icon(Icons.fullscreen),
                    onPressed: _toggleFull,
                  ),
                  PopupMenuButton<String>(
                    onSelected: _menu,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'app',
                        child: Text('去 B站 App 玩'),
                      ),
                      if (w.dynamicUrl.isNotEmpty)
                        const PopupMenuItem(
                          value: 'dyn',
                          child: Text('看作者的介绍和评论'),
                        ),
                      PopupMenuItem(
                        value: 'land',
                        child: Text(_landscape ? '恢复竖屏' : '横屏玩'),
                      ),
                      const PopupMenuItem(value: 'reload', child: Text('重新加载')),
                      const PopupMenuItem(value: 'copy', child: Text('复制链接')),
                    ],
                  ),
                ],
              ),
        body: _full ? web : SafeArea(top: false, child: web),
      ),
    );
  }
}
