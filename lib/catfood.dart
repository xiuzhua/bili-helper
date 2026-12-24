import 'package:flutter/material.dart';

import 'bigfish.dart';
import 'kit.dart';
import 'store.dart';

/// v1.4：猫粮模式。打开后界面换成猫娘贴纸和猫娘口吻，AI 也会发表情包。
/// 关着的时候，这里的每个组件都和原来一模一样。
///
/// 还有一个大肥鱼模式（bigfish.dart），和猫粮二选一。页面不用管是谁：
/// 照旧问 [on]、用 [asset] / [say] / [CatSticker]，这里按开着的那个给图和口气。
class CatFood {
  CatFood._();

  /// 猫粮模式自己的开关
  static final ValueNotifier<bool> mode = ValueNotifier(_read());

  static bool _read() {
    try {
      // 两个都记着开（比如合并备份以后）就算大肥鱼的
      return Store.I.flag('catFood') && !Store.I.flag('bigFish');
    } catch (_) {
      return false; // Store 还没初始化（测试里）
    }
  }

  static bool get cat => mode.value;

  static set cat(bool v) {
    if (v && BigFish.on) BigFish.on = false;
    try {
      Store.I.setFlag('catFood', v);
    } catch (_) {}
    mode.value = v;
  }

  /// 有没有看板娘在：猫娘或大肥鱼，哪个都算
  static bool get on => mode.value || BigFish.on;

  /// 关 = 谁在都请走；开 = 猫娘（要大肥鱼用 BigFish.on）
  static set on(bool v) {
    if (!v) BigFish.on = false;
    cat = v;
  }

  /// 要实时跟着换的组件听这个，两个开关谁动了都会通知
  static final Listenable any = Listenable.merge([mode, BigFish.mode]);

  /// 贴纸：key → 文件名（assets/catfood/<key>.webp）
  static const stickers = <String>{
    'hi', 'ok', 'shy', 'search', 'watch', 'read', 'tablet', //
    'download', 'sign', 'party', 'sing', 'sleep', 'door', 'audio', 'work', //
    'oops', 'box', 'heart',
  };

  static String asset(String key) => BigFish.on
      ? BigFish.asset(key)
      : 'assets/catfood/${stickers.contains(key) ? key : 'hi'}.webp';

  /// 主页、学习页探头的那张：平时就是橘猫
  static String get peek =>
      BigFish.on ? BigFish.peek : 'assets/miao/peek.webp';

  /// 贴纸铺满一块地方时垫的底色
  static Color get paper =>
      BigFish.on ? BigFish.paper : const Color(0xFFFEFAF6);

  /// 戳探头那只说的话、AI 空对话页的招呼；null = 用原来的
  static List<String>? get pokes => BigFish.on ? BigFish.pokes : null;
  static String? get hello => BigFish.on ? BigFish.hello() : null;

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

  /// 两个模式的标记都认，换了模式以前的对话也不会露出标记
  static final tagRe = RegExp(r'\[[喵鱼][:：]([^\]\s]{1,4})\]');

  static String? _stickerOf(String? tag) =>
      aiTags[tag] ?? BigFish.extraTags[tag];

  /// 把一段 AI 回复切成「文字 / 贴纸」片段；不认识的标记原样当文字
  static List<({String? text, String? sticker})> split(String s) {
    final out = <({String? text, String? sticker})>[];
    var at = 0;
    for (final m in tagRe.allMatches(s)) {
      final k = _stickerOf(m.group(1));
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
    (m) => _stickerOf(m.group(1)) != null ? '' : m.group(0)!,
  );

  /// AI 人设（只在模式打开时加到提示词后面）
  static String get aiPersona => BigFish.on ? BigFish.aiPersona : _catPersona;

  static String get _catPersona =>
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
    if (BigFish.on) return BigFish.say(s);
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
  Widget build(BuildContext context) => ListenableBuilder(
    // 很多地方写的是 const CatSticker(…)，得自己听着才会跟着换
    listenable: CatFood.any,
    builder: (_, _) => Image.asset(
      CatFood.asset(name),
      width: size,
      height: size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      errorBuilder: (_, _, _) => SizedBox(width: size, height: size),
    ),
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: CatFood.any,
    builder: (context, _) {
      if (!CatFood.on) return Text(text, textAlign: textAlign, style: style);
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: CatFood.any,
    builder: (context, _) => !CatFood.on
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
                style: TextStyle(
                  color: Color(BigFish.on ? 0xFF3A408C : 0xFF8A5A44),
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
