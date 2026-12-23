import 'package:flutter/material.dart';

import 'kit.dart';
import 'store.dart';

/// v1.4：猫粮模式。打开后界面换成猫娘贴纸和猫娘口吻，AI 也会发表情包。
/// 关着的时候，这里的每个组件都和原来一模一样。
class CatFood {
  CatFood._();

  /// 界面跟着开关实时刷新
  static final ValueNotifier<bool> mode = ValueNotifier(_read());

  static bool _read() {
    try {
      return Store.I.flag('catFood');
    } catch (_) {
      return false; // Store 还没初始化（测试里）
    }
  }

  static bool get on => mode.value;

  static set on(bool v) {
    try {
      Store.I.setFlag('catFood', v);
    } catch (_) {}
    mode.value = v;
  }

  /// 贴纸：key → 文件名（assets/catfood/<key>.webp）
  static const stickers = <String>{
    'hi', 'ok', 'shy', 'search', 'watch', 'read', 'tablet', //
    'download', 'sign', 'party', 'sing', 'sleep', 'door', 'audio', 'work', //
    'oops', 'box', 'heart',
  };

  static String asset(String key) =>
      'assets/catfood/${stickers.contains(key) ? key : 'hi'}.webp';

  /// AI 可以发的表情：[喵:开心] → 贴纸
  static const aiTags = <String, String>{
    '开心': 'hi',
    '点赞': 'ok',
    '害羞': 'shy',
    '拜托': 'shy',
    '疑惑': 'door',
    '困了': 'sleep',
    '庆祝': 'party',
    '唱歌': 'sing',
    '看书': 'read',
    '找找': 'search',
    '看视频': 'watch',
    '下载': 'download',
    '听歌': 'audio',
    '干活': 'work',
    '完成': 'party',
    '比心': 'heart',
    '委屈': 'oops',
  };

  static final tagRe = RegExp(r'\[喵[:：]([^\]\s]{1,4})\]');

  /// 把一段 AI 回复切成「文字 / 贴纸」片段；不认识的标记原样当文字
  static List<({String? text, String? sticker})> split(String s) {
    final out = <({String? text, String? sticker})>[];
    var at = 0;
    for (final m in tagRe.allMatches(s)) {
      final k = aiTags[m.group(1)];
      if (k == null) continue;
      if (m.start > at)
        out.add((text: s.substring(at, m.start), sticker: null));
      out.add((text: null, sticker: k));
      at = m.end;
    }
    if (at < s.length) out.add((text: s.substring(at), sticker: null));
    return out;
  }

  /// 模式关着时把 AI 回复里的标记去掉
  static String strip(String s) => s.replaceAllMapped(
    tagRe,
    (m) => aiTags.containsKey(m.group(1)) ? '' : m.group(0)!,
  );

  /// AI 人设（只在模式打开时加到提示词后面）
  static String get aiPersona =>
      '\n\n【猫粮模式】你现在是喵载的看板娘：一只可爱、有点傲娇的橘色猫娘。'
      '用简体中文、口语，句尾常带「喵」，偶尔用颜文字，但内容照样准确、该提醒的风险照样提醒。'
      '可以在回复里单独插入表情包标记，App 会显示成贴纸，一次回复最多 2 个：'
      '${aiTags.keys.map((k) => '[喵:$k]').join(' ')}。'
      '只用这些标记，不要自己编新的。';

  /// 常见提示换成猫娘口吻
  static const _swap = <String, String>{
    '到底啦': '到底啦，没有更多了喵',
    '上滑加载更多': '往上滑，还有喵',
    '加载中': '在找了在找了喵',
    '网络': '网络',
  };

  static String say(String s) {
    if (!on || s.isEmpty) return s;
    var t = _swap[s] ?? s;
    t = t
        .replaceAll('失败', '失败了…呜')
        .replaceAll('出错', '出错了呜')
        .replaceFirst(RegExp(r'^还没有'), '这里空空的，还没有');
    if (RegExp(r'[喵呜]$').hasMatch(t)) return t;
    final end = RegExp(r'[。！!～~]$').firstMatch(t);
    if (end != null) return '${t.substring(0, end.start)}喵${end.group(0)}';
    if (t.contains('\n')) {
      final i = t.indexOf('\n');
      return '${t.substring(0, i)}喵${t.substring(i)}';
    }
    return '$t喵';
  }

  /// 根据提示的内容挑一张贴纸
  static String pickFor(String s) {
    if (RegExp(r'失败|出错|错误|放不了|不了|断|没网|拒绝|风控|超时').hasMatch(s)) return 'oops';
    if (RegExp(r'下载').hasMatch(s)) return 'download';
    if (RegExp(r'完成|好了|保存|已存').hasMatch(s)) return 'party';
    if (RegExp(r'复制').hasMatch(s)) return 'ok';
    return 'hi';
  }
}

/// 一张贴纸
class CatSticker extends StatelessWidget {
  final String name;
  final double size;
  const CatSticker(this.name, {super.key, this.size = 96});

  @override
  Widget build(BuildContext context) => Image.asset(
    CatFood.asset(name),
    width: size,
    height: size,
    fit: BoxFit.contain,
    filterQuality: FilterQuality.medium,
    errorBuilder: (_, _, _) => SizedBox(width: size, height: size),
  );
}

/// 空页面 / 出错的文字：模式关着就是原来的 Text，打开后上面多一只猫娘（默认蹲在空纸箱里）
class CatText extends StatelessWidget {
  final String text;
  final TextAlign? textAlign;
  final TextStyle? style;
  final String sticker;
  const CatText(
    this.text, {
    super.key,
    this.textAlign,
    this.style,
    this.sticker = 'box',
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: CatFood.mode,
    builder: (context, on, _) {
      if (!on) return Text(text, textAlign: textAlign, style: style);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 贴纸底是米白方块，切个圆角，深色底上不露方角
          ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: CatSticker(sticker, size: 120),
          ),
          const SizedBox(height: 8),
          Text(
            CatFood.say(text),
            textAlign: textAlign ?? TextAlign.center,
            style: style,
          ),
        ],
      );
    },
  );
}

/// 加载中：关着是戴猫耳的爪子牌，打开后是在敲电脑的猫娘
class CatLoading extends StatelessWidget {
  const CatLoading({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: CatFood.mode,
    builder: (context, on, _) => !on
        ? const MzLoading()
        : const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CatSticker('work', size: 96),
              SizedBox(height: 8),
              SizedBox(width: 96, child: LinearProgressIndicator()),
            ],
          ),
  );
}

/// 举白板的猫娘，板子上写字
class CatSign extends StatelessWidget {
  final String text;
  final double width;
  const CatSign(this.text, {super.key, this.width = 220});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: width,
    child: Stack(
      children: [
        Positioned.fill(child: CatSticker('sign', size: width)),
        // 白板内框实测在图的 61.4%~94.1% 高、10.3%~89.7% 宽（12-18 新图）
        Positioned(
          left: width * 0.15,
          right: width * 0.15,
          top: width * 0.65,
          height: width * 0.25,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                text,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFF8A5A44),
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
