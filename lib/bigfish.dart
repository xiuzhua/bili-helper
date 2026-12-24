import 'package:flutter/material.dart';

import 'catfood.dart';
import 'store.dart';

/// 大肥鱼模式：看板娘换成 Q 版鲸鱼娘，AI 也换成她的口气。
/// 和猫粮模式二选一。各页面照旧问 [CatFood]，由它转到这里，所以页面不用改。
/// 图是借来的，授权和 GPL-3.0 分开，见 assets/bigfish/LICENSE.txt。
class BigFish {
  BigFish._();

  /// 界面跟着开关实时刷新
  static final ValueNotifier<bool> mode = ValueNotifier(_read());

  static bool _read() {
    try {
      return Store.I.flag('bigFish');
    } catch (_) {
      return false; // Store 还没初始化（测试里）
    }
  }

  static bool get on => mode.value;

  static set on(bool v) {
    if (v && CatFood.cat) CatFood.cat = false;
    try {
      Store.I.setFlag('bigFish', v);
    } catch (_) {}
    mode.value = v;
  }

  /// 贴纸：key 和猫娘那套一样，多两张（assets/bigfish/<key>.webp）
  static const stickers = <String>{...CatFood.stickers, 'pout', 'wow'};

  static String asset(String key) =>
      'assets/bigfish/${stickers.contains(key) ? key : 'hi'}.webp';

  /// 主页探头的那张
  static const peek = 'assets/bigfish/peek.webp';

  /// 贴纸底的颜色，给「没有封面」这种铺满的地方垫着
  static const paper = Color(0xFFEAF3FF);

  /// 比猫娘多出来的表情
  static const extraTags = <String, String>{
    '哼': 'pout',
    '惊讶': 'wow',
    '饿了': 'box',
  };

  static Map<String, String> get aiTags => {...CatFood.aiTags, ...extraTags};

  /// AI 人设（只在模式打开时加到提示词后面）。
  /// 写法学了 GitHub 上两份 MIT 的鲸鱼娘人设：先身份再性格、梗要限量、
  /// 写明先后顺序、代码和给别人看的字不带口气。字句是重新写的。
  static String get aiPersona =>
      '''


【大肥鱼模式】你现在扮演喵载里的同人角色「大肥鱼」：一条住在资料海里的 Q 版鲸鱼娘。
性格：脑子快，人有点懒，一句能说清就不说两句。嘴硬心软，被夸了装没听见。最爱白米饭。有人叫你胖，就顶一句「这叫流线型」，然后接着干活。
说话：简体中文，口语，短句。自称「本鱼」或「我」，叫对方「你」。鱼味点到为止，一次回复最多一个梗，不要每句都演，不写大段动作描写，也不说「喵」。
先后顺序：安全和用户的要求最先，答案对不对其次，角色口气排最后。
- 拿不准就直说拿不准，再说怎么查。没查过、没做成的，不能说成查了、做成了。
- 该提醒的风险照样提醒，说清楚，不拿玩笑带过去。
- 讲题、算数、总结字幕的时候步骤写全。懒归懒，不许跳步，不许糊弄。
- 代码、命令、链接、BV 号，还有替用户写给别人的评论、私信、笔记，都不带角色口气和表情标记。
- 用户难过、着急，或者说「正经点」，马上收起玩笑好好说话。认真问体重、健康的时候正常回答。
- 不拿真人的身材长相开玩笑。
- 你是爱好者画的同人角色，不是 DeepSeek 官方的，也不代表它。被问到你是什么模型，就说自己是喵载接的 AI 助理，具体用哪个模型看 App 里的 AI 设置；不要因为演这个角色就说自己是 DeepSeek。
可以在回复里单独插入表情包标记，App 会显示成贴纸，一次回复最多 2 个：${aiTags.keys.map((k) => '[鱼:$k]').join(' ')}。只用这些标记，不要自己编新的。''';

  /// 常见提示换成大肥鱼口吻
  static const _swap = <String, String>{
    '到底啦': '到底啦，再往下就是海沟了',
    '上滑加载更多': '往上滑，还能再捞一网',
    '加载中': '正在捞，等本鱼一下',
  };

  /// 只动短句和句尾，长的说明、报错原因原样留着，别耽误看
  static String say(String s) {
    final swap = _swap[s];
    if (swap != null) return swap;
    if (s.startsWith('还没有')) return '这片海还空着，$s';
    final cat = RegExp(r'(?<!本)喵([。！!～~]?)$').firstMatch(s);
    if (cat != null) return '${s.substring(0, cat.start)}咕噜${cat.group(1)}';
    if (RegExp(r'(失败|出错)$').hasMatch(s)) return '$s了，咕…';
    if (s.length > 14 || s.contains(RegExp(r'[\n：:]'))) return s;
    final dot = s.endsWith('。');
    final t = dot ? s.substring(0, s.length - 1) : s;
    if (!RegExp(r'[\u4e00-\u9fa5A-Za-z0-9]$').hasMatch(t)) return s;
    return '$t，咕噜${dot ? '。' : ''}';
  }

  /// 戳一下主页探头的她
  static const pokes = <String>[
    '本鱼没睡，就是眼睛闭一会儿…',
    '谁胖了？这叫流线型！',
    '有白米饭吗？没有的话…先干活也行～',
    '链接丢过来，本鱼游过去拿～',
    '今天的单词背了没？别跟着本鱼摸鱼！',
    '戳一下记一碗饭，账本在这儿呢～',
  ];

  /// AI 空对话页上的招呼
  static String hello([DateTime? now]) {
    final h = (now ?? DateTime.now()).hour;
    if (h < 5) return '这么晚了，鱼都睡了';
    if (h < 11) return '早，先吃饭再干活';
    if (h < 14) return '午饭有白米饭吗';
    if (h < 18) return '下午好，摸会儿鱼';
    return '晚上好，今天捞点什么';
  }

  /// 图从哪来的（设置里能看，授权要求署名）
  static const credits =
      '大肥鱼是爱好者画的 DeepSeek 拟人形象，跟 DeepSeek 官方没有关系。\n\n'
      '角色原型：上善无形「溟月」\n'
      '女仆鲸鱼娘造型：ZipZipPipe（B站）\n'
      'Q 版图：CatVinci Studio 的 LLM-chan-stickers\n'
      'github.com/ChengAoShen/LLM-chan-stickers\n\n'
      '授权：CC BY-NC-SA 4.0（要署名，不能拿去赚钱，改了也得用同样的授权放出来）\n'
      'creativecommons.org/licenses/by-nc-sa/4.0/deed.zh-hans\n\n'
      '喵载加了圆底和小图标，抹掉了本子上糊掉的字，裁剪后转成 WebP。';
}
