// 悬浮窗里那个引擎的入口。它只画画：没有插件、不碰存储、不联网，
// 要显示什么由主引擎传过来，点了什么再传回去（中间是 android_src/FloatService.kt）。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'kit.dart' show Sp;
import 'pages/talk_panel.dart';
import 'talk.dart';
import 'talk_skin.dart';
import 'zh_text.dart';

@pragma('vm:entry-point')
void floatMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const FloatApp());
}

class FloatApp extends StatefulWidget {
  const FloatApp({super.key});
  @override
  State<FloatApp> createState() => FloatAppState();
}

class FloatAppState extends State<FloatApp> {
  static const _c = MethodChannel('bili_helper/float');
  final feed = TalkFeed();
  String mode = 'ball';
  bool left = false;
  Timer? _stripT;
  String _peek = '';
  ThemeData? _light, _dark;
  String _skin = '';

  @override
  void initState() {
    super.initState();
    _c.setMethodCallHandler(_on);
    feed.addListener(_onFeed);
    unawaited(_ready());
  }

  @override
  void dispose() {
    _stripT?.cancel();
    feed.dispose();
    super.dispose();
  }

  Future<void> _ready() async {
    try {
      final m = await _c.invokeMethod<Map>('ready') ?? const {};
      _setVm('${m['vm'] ?? '{}'}');
      setState(() {
        mode = '${m['mode'] ?? 'ball'}';
        left = m['left'] == true;
      });
    } on MissingPluginException {
      // 测试里没有那一头
    }
  }

  void _setVm(String s) {
    final v = TalkVm.fromJson(jsonDecode(s) as Map);
    TalkSkin.mascot(v);
    final k = jsonEncode(v.skin);
    if (k != _skin) {
      _skin = k;
      _light = _dark = null;
      unawaited(
        TalkSkin.font(v.skin).then((changed) {
          if (changed && mounted) setState(() => _light = _dark = null);
        }),
      );
      if (mounted) setState(() {});
    }
    feed.set(v);
  }

  Future<dynamic> _on(MethodCall c) async {
    switch (c.method) {
      case 'vm':
        _setVm('${c.arguments}');
      case 'tail':
        final m = c.arguments as Map;
        feed.tail((m['i'] as num).toInt(), '${m['t']}');
      case 'lite':
        final m = c.arguments as Map;
        feed.lite((m['v'] as num).toDouble(), '${m['d']}');
      case 'flash':
        feed.blink();
      case 'blur':
        FocusManager.instance.primaryFocus?.unfocus();
      case 'mode':
        final m = c.arguments as Map;
        setState(() {
          mode = '${m['mode']}';
          left = m['left'] == true;
        });
    }
  }

  void _tell(String m, [Object? a]) =>
      unawaited(_c.invokeMethod<void>(m, a).catchError((Object _) {}));

  /// 收成小球的时候它说话了：旁边冒一小条，说完停 8 秒再收
  void _onFeed() {
    if (mode == 'panel') {
      _peek = talkPeek(feed.vm);
      return;
    }
    final p = talkPeek(feed.vm);
    if (p == _peek) return;
    _peek = p;
    _stripT?.cancel();
    if (p.isEmpty) return _tell('strip', false);
    if (mode != 'strip') _tell('strip', true);
    _stripT = Timer(const Duration(seconds: 8), () => _tell('strip', false));
  }

  void _act(String a, [Object? arg]) => _tell('act', {'a': a, 'arg': arg});

  @override
  Widget build(BuildContext context) {
    final s = feed.vm.skin;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      color: Colors.transparent,
      locale: zhLocale,
      supportedLocales: const [zhLocale],
      localizationsDelegates: zhDelegates,
      theme: _light ??= TalkSkin.theme(s, Brightness.light),
      darkTheme: _dark ??= TalkSkin.theme(s, Brightness.dark),
      themeMode: TalkSkin.modeOf(s),
      home: Material(
        type: MaterialType.transparency,
        child: switch (mode) {
          'panel' => TalkPanel(
            feed: feed,
            onAct: _act,
            onMini: () => _tell('mini'),
            onFocus: (on) async {
              await _c.invokeMethod('focus', on);
            },
          ),
          'strip' => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            textDirection: left ? TextDirection.ltr : TextDirection.rtl,
            children: [
              TalkBall(feed: feed, size: 60),
              const SizedBox(width: Sp.xs),
              Expanded(
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: TalkStrip(feed: feed, left: left),
                ),
              ),
            ],
          ),
          _ => Align(
            alignment: Alignment.topLeft,
            child: TalkBall(feed: feed, size: 60),
          ),
        },
      ),
    );
  }
}
