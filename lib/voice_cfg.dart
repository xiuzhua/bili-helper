// 语音朗读（文字转语音）的设置：用哪家、地址、Key、模型、音色、语速。
// 念出来的活儿在 voice_out.dart，一句一句念在 speaker.dart。
//
// 两种填法：
//  - 跟聊天模型用同一个地址和 Key：只填模型和音色，是哪家看地址就知道。模型名、音色还存在
//    以前的 aiTtsModel / aiTtsVoice 里，老用户不用重填
//  - 单独填一家：存成一份 voiceCfg（JSON）。Key 加密存在 voiceKeys，不进备份、不同步、不进日志；
//    一家一把，换来换去不会把这家的 Key 送到那家去
//
// 各家的模型名、音色名、单次最多几个字，都照 2027-01-02 看到的官方文档抄，地址写在每家旁边。
import 'dart:convert';

import 'ai.dart';
import 'keep.dart';
import 'native.dart';
import 'oops.dart';
import 'plat.dart';
import 'store.dart';

/// 请求怎么写。同一种写法可以有好几家
enum VoiceWire { openai, azure, qwen, minimax, volc, mimo, gemini }

/// 一个音色：[id] 发给接口的，[name] 给人看的
class VoiceName {
  final String id, name;
  const VoiceName(this.id, this.name);
}

/// 同一家分国内、国际两边的，一边一个：[base] 接口地址，[home] 去哪儿拿 Key，
/// [hosts] 算这一边的网址（老地址也认）
class VoiceSite {
  final String name, base, home;
  final List<String> hosts;
  const VoiceSite(this.name, this.base, this.home, this.hosts);
}

/// 一家
class VoiceMaker {
  final String id, name;
  final VoiceWire wire;

  /// 默认地址；空 = 没有默认的，要自己填
  final String base;

  /// 分国内、国际的，点一下就换；不分的是空的
  final List<VoiceSite> sites;

  /// 常用模型，第一个是推荐的
  final List<String> models;

  /// 音色，按模型名的开头分；空串 = 这家的模型都能用
  final Map<String, List<VoiceName>> packs;

  /// 一次最多送几个字
  final int max;

  /// 一句句念的时候，平时凑到几个字才送一次。一分钟不让请求几次的，凑多一点
  final int enough;

  /// 给人看的一句提醒：Key 去哪儿拿、哪儿容易填错
  final String tip;

  const VoiceMaker({
    required this.id,
    required this.name,
    required this.wire,
    required this.base,
    this.sites = const [],
    required this.models,
    required this.packs,
    required this.max,
    this.enough = 14,
    required this.tip,
  });

  /// [base] 是哪一边的；空着用的是默认那边，中转站之类的哪边都不是
  VoiceSite? siteOf(String base) {
    if (sites.isEmpty) return null;
    final t = base.trim().isEmpty ? this.base : base.trim();
    final h = (Uri.tryParse(t.contains('://') ? t : 'https://$t')?.host ?? '')
        .toLowerCase();
    for (final s in sites) {
      if (s.hosts.any((x) => h == x || h.endsWith('.$x'))) return s;
    }
    return null;
  }

  /// 这个模型能用的音色。认不出来的模型返回空，让人自己填
  List<VoiceName> voicesFor(String model) {
    final m = model.trim().isEmpty && models.isNotEmpty
        ? models.first
        : model.trim();
    for (final e in packs.entries) {
      if (m.startsWith(e.key)) return e.value;
    }
    return const [];
  }
}

const _openaiVoices = [
  VoiceName('alloy', 'Alloy，中性'),
  VoiceName('nova', 'Nova，女声'),
  VoiceName('shimmer', 'Shimmer，女声'),
  VoiceName('coral', 'Coral，女声'),
  VoiceName('sage', 'Sage，女声'),
  VoiceName('echo', 'Echo，男声'),
  VoiceName('onyx', 'Onyx，低沉男声'),
  VoiceName('ash', 'Ash，男声'),
  VoiceName('fable', 'Fable，讲故事'),
];

/// 排前面的是国内常用的。头一个是没填过时默认选中的
const voiceMakers = <VoiceMaker>[
  // 接口：https://platform.minimax.cn/docs/api-reference/speech-t2a-http.md （一次要少于 10000 字）
  // 音色：https://platform.minimax.cn/docs/faq/system-voice-id
  // 出错的编号：https://platform.minimax.cn/docs/api-reference/errorcode.md
  // 国际站：https://platform.minimax.io/docs/api-reference/speech-t2a-http.md （写法一样，只是地址不同）
  // 国内的官网和接口 2026 年从 minimaxi.com 搬到了 minimax.cn。GroupId 现在不用填了
  VoiceMaker(
    id: 'minimax',
    name: 'MiniMax（海螺）',
    wire: VoiceWire.minimax,
    base: 'https://api.minimax.cn/v1',
    sites: [
      VoiceSite('国内', 'https://api.minimax.cn/v1', 'platform.minimax.cn', [
        'minimax.cn',
        'minimaxi.com',
        'minimax.chat',
      ]),
      VoiceSite('国际', 'https://api.minimax.io/v1', 'platform.minimax.io', [
        'minimax.io',
      ]),
    ],
    models: [
      'speech-2.8-turbo',
      'speech-2.8-hd',
      'speech-2.6-turbo',
      'speech-2.6-hd',
      'speech-02-turbo',
      'speech-02-hd',
    ],
    packs: {
      '': [
        VoiceName('female-shaonv', '少女'),
        VoiceName('female-tianmei', '甜美女声'),
        VoiceName('female-yujie', '御姐'),
        VoiceName('female-chengshu', '成熟女声'),
        VoiceName('qiaopi_mengmei', '俏皮萌妹'),
        VoiceName('tianxin_xiaoling', '甜心小玲'),
        VoiceName('diadia_xuemei', '嗲嗲学妹'),
        VoiceName('danya_xuejie', '淡雅学姐'),
        VoiceName('lovely_girl', '萌萌女童'),
        VoiceName('Chinese (Mandarin)_Mature_Woman', '傲娇御姐'),
        VoiceName('Chinese (Mandarin)_Warm_Girl', '温暖少女'),
        VoiceName('Chinese (Mandarin)_Cute_Spirit', '憨憨萌兽'),
        VoiceName('Chinese (Mandarin)_News_Anchor', '新闻女声'),
        VoiceName('male-qn-qingse', '青涩青年'),
        VoiceName('male-qn-jingying', '精英青年'),
        VoiceName('male-qn-daxuesheng', '青年大学生'),
        VoiceName('junlang_nanyou', '俊朗男友'),
        VoiceName('chunzhen_xuedi', '纯真学弟'),
        VoiceName('Chinese (Mandarin)_Gentleman', '温润男声'),
        VoiceName('Chinese (Mandarin)_Radio_Host', '电台男主播'),
        VoiceName('Cantonese_CuteGirl', '可爱女孩，粤语'),
      ],
    },
    max: 1200,
    // https://platform.minimax.cn/docs/guides/rate-limits ：一分钟没充过值的 10 次，充过的 20 次
    enough: 45,
    tip: 'Key 在 MiniMax 开放平台的「接口密钥」里拿。国内、国际两边的 Key 不通用，在哪边拿的就点哪边',
  ),
  // 接口：https://help.aliyun.com/zh/model-studio/qwen-tts-api （qwen3-tts，一次最多 600 字符）
  //      https://help.aliyun.com/zh/model-studio/cosyvoice-tts-http-api （qwen-audio、cosyvoice，没写上限）
  // 音色：https://help.aliyun.com/zh/model-studio/qwen-tts-voice-list
  //      https://www.alibabacloud.com/help/zh/model-studio/qwen-audio-tts-voice-list
  //      https://help.aliyun.com/zh/model-studio/cosyvoice-voice-list
  // 阿里有的地方一个汉字算两个字符，所以 600 当 300 个汉字用，不踩线
  VoiceMaker(
    id: 'qwen',
    name: '通义千问',
    wire: VoiceWire.qwen,
    base: 'https://dashscope.aliyuncs.com',
    models: [
      'qwen3-tts-flash',
      'qwen-audio-4-tts',
      'qwen-audio-3.1-tts-flash',
      'cosyvoice-v3-flash',
    ],
    packs: {
      'qwen3-tts': [
        VoiceName('Cherry', '芊悦，阳光亲切的女声'),
        VoiceName('Serena', '苏瑶，温柔女声'),
        VoiceName('Vivian', '十三，拽拽的小暴躁'),
        VoiceName('Momo', '茉兔，撒娇搞怪'),
        VoiceName('Chelsie', '千雪，二次元女友'),
        VoiceName('Bella', '萌宝，小萝莉'),
        VoiceName('Bunny', '萌小姬，小萝莉'),
        VoiceName('Nini', '邻家妹妹，软糯甜'),
        VoiceName('Maia', '四月，知性温柔'),
        VoiceName('Mia', '乖小妹，温顺乖巧'),
        VoiceName('Stella', '少女阿月，甜美迷糊'),
        VoiceName('Seren', '小婉，舒缓助眠'),
        VoiceName('Katerina', '卡捷琳娜，御姐'),
        VoiceName('Elias', '墨讲师，讲知识点清楚'),
        VoiceName('Ethan', '晨煦，阳光男声'),
        VoiceName('Moon', '月白，率性帅气'),
        VoiceName('Kai', '凯，轻柔男声'),
        VoiceName('Ryan', '甜茶，戏剧感男声'),
        VoiceName('Neil', '阿闻，新闻主持'),
        VoiceName('Mochi', '沙小弥，小大人'),
        VoiceName('Eldric Sage', '沧明子，沉稳老者'),
        VoiceName('Vincent', '田叔，沙哑烟嗓'),
        VoiceName('Sunny', '晴儿，四川话'),
        VoiceName('Dylan', '晓东，北京话'),
        VoiceName('Jada', '阿珍，上海话'),
        VoiceName('Peter', '李彼得，天津话'),
        VoiceName('Kiki', '阿清，粤语'),
      ],
      'qwen-audio-4': [
        VoiceName('longanhuan_v4', '龙安欢，活泼女声'),
        VoiceName('longanlingxin_v4', '龙安灵心，陪聊女声'),
        VoiceName('longanlingxi_v4', '龙安灵希，陪聊女声'),
        VoiceName('longanfengyue_v4', '龙安风悦，陪聊女声'),
        VoiceName('tangxiaoning_v4', '唐小柠，小女孩'),
        VoiceName('longxiaoxia_v4', '龙小夏，语音助手'),
        VoiceName('suhuaining_v4', '苏怀宁，有声书女声'),
        VoiceName('xunanchuan_v4', '许南川，陪聊男声'),
        VoiceName('chengshuyan_v4', '程书晏，有声书男声'),
        VoiceName('liangmoheng_v4', '梁墨衡，说书人'),
      ],
      'qwen-audio-3.1-tts-flash': [
        VoiceName('longanhuan_v3.1', '龙安欢，活泼女声'),
        VoiceName('longanlingxin_v3.1', '龙安灵心，女声'),
        VoiceName('longanlingxi_v3.1', '龙安灵希，可爱甜美'),
        VoiceName('qiaoxiaojiao_v3.1', '乔小娇，俏丽可爱'),
        VoiceName('yuxiaoyun_v3.1', '于小云，元气亲切'),
        VoiceName('linxiaoling_v3.1', '林小灵，甜妹'),
        VoiceName('yeqinghe_v3.1', '叶清禾，亲切温柔'),
        VoiceName('longanyuanfei_v3.1', '龙安元妃，高傲妃子'),
        VoiceName('xunanchuan_v3.1', '许南川，男声'),
        VoiceName('longanyang_v3.1', '龙安洋，阳光大男孩'),
        VoiceName('longshu_v3.1', '龙书，沉稳男声'),
      ],
      'cosyvoice-v3-flash': [
        VoiceName('longanhuan_v3', '龙安欢，活泼女声'),
        VoiceName('longxiaochun_v3', '龙小淳，知性女声'),
        VoiceName('longhua_v3', '龙华，元气甜美'),
        VoiceName('longantai_v3', '龙安台，台湾腔'),
        VoiceName('longxian_v3', '龙仙，豪爽少女'),
        VoiceName('longyan_v3', '龙颜，温暖女声'),
        VoiceName('longanyang', '龙安洋，阳光男声'),
        VoiceName('longze_v3', '龙泽，温暖男声'),
      ],
    },
    max: 300,
    tip:
        'Key 在阿里云百炼拿。qwen-audio、cosyvoice 这两种，官方要把地址换成你自己业务空间的那个'
        '（https://业务空间编号.cn-beijing.maas.aliyuncs.com）',
  ),
  // 接口：https://docs.siliconflow.cn/cn/api-reference/audio/create-speech.md （官方上限 128000 字，切小点好停）
  // 音色：https://api-docs.siliconflow.cn/docs/userguide/capabilities/text-to-speech
  VoiceMaker(
    id: 'siliconflow',
    name: '硅基流动',
    wire: VoiceWire.openai,
    base: 'https://api.siliconflow.cn/v1',
    models: ['FunAudioLLM/CosyVoice2-0.5B'],
    packs: {
      '': [
        VoiceName('claire', '温柔女声'),
        VoiceName('anna', '沉稳女声'),
        VoiceName('bella', '激情女声'),
        VoiceName('diana', '欢快女声'),
        VoiceName('alex', '沉稳男声'),
        VoiceName('benjamin', '低沉男声'),
        VoiceName('charles', '磁性男声'),
        VoiceName('david', '欢快男声'),
      ],
    },
    max: 1200,
    tip: '音色只写名字就行，前面那截「模型名:」会自动补上',
  ),
  // 接口：https://docs.bigmodel.cn/api-reference/模型-api/文本转语音.md （一次最多 1024 字）
  VoiceMaker(
    id: 'zhipu',
    name: '智谱',
    wire: VoiceWire.openai,
    base: 'https://open.bigmodel.cn/api/paas/v4',
    models: ['glm-tts'],
    packs: {
      '': [
        VoiceName('tongtong', '彤彤'),
        VoiceName('xiaochen', '小陈'),
        VoiceName('chuichui', '锤锤'),
        VoiceName('jam', '动动动物圈 jam'),
        VoiceName('kazi', '动动动物圈 kazi'),
        VoiceName('douji', '动动动物圈 douji'),
        VoiceName('luodo', '动动动物圈 luodo'),
      ],
    },
    max: 1000,
    tip: 'Key 在智谱开放平台（open.bigmodel.cn）拿',
  ),
  // 3.0：https://docs.volcengine.com/docs/doubao-voice/seed-tts-3-0-http-streaming?lang=zh （一次最多 10000 字）
  // 2.0：https://docs.volcengine.com/docs/doubao-voice/unidirectional-streaming-text-to-speech-http?lang=zh
  // 1.0、老控制台的写法：https://docs.volcengine.com/docs/6561/1598757?lang=zh （1.0、2.0 没写上限，只说太长会报错）
  // 3.0 音色：https://docs.volcengine.com/docs/doubao-voice/voice-list-3-0-1?lang=zh
  // 1.0、2.0 的音色表那页读不出来，只放接口文档例子里出现过的，别的要自己去抄
  VoiceMaker(
    id: 'volc',
    name: '豆包',
    wire: VoiceWire.volc,
    base: '',
    models: ['doubao-seed-tts-3.0', 'seed-tts-2.0', 'seed-tts-1.0'],
    packs: {
      'doubao-seed-tts-3': [
        VoiceName('multi_female_qiaopinv_v3_uranus_bigtts', '俏皮女声'),
        VoiceName('multi_female_xiaohe_taiwan_v3_uranus_bigtts', '小何，陪聊'),
        VoiceName('multi_female_wenrouxiaoya_v3_uranus_bigtts', '温柔小雅'),
        VoiceName('multi_female_chunribu_v3_uranus_bigtts', '春日部姐姐'),
        VoiceName('multi_female_tuanzi_v3_uranus_bigtts', '团子'),
        VoiceName('multi_female_mizai_v3_uranus_bigtts', '黑猫侦探社咪仔'),
        VoiceName('multi_female_zhixingnv_v3_uranus_bigtts', '知性女声'),
        VoiceName('multi_female_yingyujiaoxue_v3_uranus_bigtts', 'Tina 老师'),
        VoiceName('multi_male_taocheng_v3_uranus_bigtts', '小天'),
        VoiceName('multi_male_m191_v3_uranus_bigtts', '云舟'),
        VoiceName('multi_male_yangguangqingnian_v3_uranus_bigtts', '阳光青年'),
        VoiceName('multi_male_kailangdidi_v3_uranus_bigtts', '开朗弟弟'),
        VoiceName('multi_male_ruyayichen_v3_uranus_bigtts', '儒雅逸辰'),
        VoiceName('multi_male_shenyeboke_v3_uranus_bigtts', '深夜播客'),
        VoiceName('multi_male_sunwukong_v3_uranus_bigtts', '猴哥'),
      ],
      'seed-tts-2.0': [
        VoiceName('zh_female_vv_uranus_bigtts', 'vv，女声'),
        VoiceName('zh_female_xiaohe_uranus_bigtts', '小何，女声'),
      ],
      'seed-tts-1.0': [
        VoiceName('zh_female_shuangkuaisisi_moon_bigtts', '爽快思思，女声'),
      ],
    },
    max: 300,
    tip:
        'Key 要在火山引擎的「豆包语音」控制台拿，跟豆包聊天模型的 Key 不是同一个；地址不用填。'
        '老控制台没有 API Key 的，填「应用编号:Access Token」',
  ),
  // 接口：https://mimo.mi.com/docs/en-US/quick-start/usage-guide/audio/speech-synthesis-v2.5
  // 请求头：https://platform.xiaomimimo.com/static/docs/quick-start/first-api-call.md
  // 没写一次最多几个字，只写了进出各 8K token，按 500 字切
  VoiceMaker(
    id: 'mimo',
    name: '小米 MiMo',
    wire: VoiceWire.mimo,
    base: 'https://api.xiaomimimo.com/v1',
    models: ['mimo-v2.5-tts'],
    packs: {
      '': [
        VoiceName('冰糖', '冰糖，女声'),
        VoiceName('茉莉', '茉莉，女声'),
        VoiceName('苏打', '苏打，男声'),
        VoiceName('白桦', '白桦，男声'),
        VoiceName('Mia', 'Mia，英文女声'),
        VoiceName('Chloe', 'Chloe，英文女声'),
        VoiceName('Milo', 'Milo，英文男声'),
        VoiceName('Dean', 'Dean，英文男声'),
      ],
    },
    max: 500,
    tip: '按量付费的 Key 和套餐的 Key 地址不一样，别混着用',
  ),
  // 接口：https://platform.stepfun.com/docs/zh/api-reference/audio/create-audio.md （一次最多 1000 字）
  // 音色：https://platform.stepfun.com/docs/zh/guides/developer/tts.md （下面这些 3、2.5 都能用）
  VoiceMaker(
    id: 'step',
    name: '阶跃星辰',
    wire: VoiceWire.openai,
    base: 'https://api.stepfun.com/v1',
    models: [
      'stepaudio-3-tts',
      'stepaudio-2.5-tts',
      'step-tts-2',
      'step-tts-mini',
    ],
    packs: {
      '': [
        VoiceName('ruanmengnvsheng', '软萌女声'),
        VoiceName('yuanqishaonv', '元气少女'),
        VoiceName('tianmeinvsheng', '甜美女声'),
        VoiceName('linjiameimei', '邻家妹妹'),
        VoiceName('jilingshaonv', '机灵少女'),
        VoiceName('wenrounvsheng', '温柔女声'),
        VoiceName('zhixingjiejie', '知性姐姐'),
        VoiceName('lengyanyujie', '冷艳御姐'),
        VoiceName('wenjingxuejie', '文静学姐'),
        VoiceName('cixingnansheng', '磁性男声'),
        VoiceName('wenrounansheng', '温柔男声'),
        VoiceName('yuanqinansheng', '元气男声'),
        VoiceName('qingniandaxuesheng', '青年大学生'),
        VoiceName('boyinnansheng', '播音男声'),
      ],
    },
    max: 1000,
    tip: 'Key 在阶跃星辰开放平台拿。买的是套餐的话，地址换成 https://api.stepfun.com/step_plan/v1',
  ),
  // 接口：https://developers.openai.com/api/reference/resources/audio/subresources/speech/methods/create.md
  //      （一次最多 4096 字）。同一页写着 tts-1、tts-1-hd、gpt-4o-mini-tts 2027-01-06 关停
  VoiceMaker(
    id: 'openai',
    name: 'OpenAI 格式',
    wire: VoiceWire.openai,
    base: '',
    models: ['gpt-4o-mini-tts', 'tts-1', 'tts-1-hd'],
    packs: {
      'tts-1': _openaiVoices,
      'gpt-4o-mini-tts': [
        VoiceName('marin', 'Marin，音质最好的两个之一'),
        VoiceName('cedar', 'Cedar，音质最好的两个之一'),
        ..._openaiVoices,
        VoiceName('ballad', 'Ballad'),
        VoiceName('verse', 'Verse'),
      ],
    },
    max: 4096,
    tip:
        '别的中转站、自己电脑上搭的，只要有 /audio/speech 就能用。'
        'OpenAI 官方那几个语音合成模型 2027 年 1 月 6 日关停',
  ),
  // 接口：https://ai.google.dev/gemini-api/docs/generate-content/speech-generation （没写上限）
  VoiceMaker(
    id: 'gemini',
    name: 'Gemini',
    wire: VoiceWire.gemini,
    base: 'https://generativelanguage.googleapis.com/v1beta',
    models: ['gemini-3.8-flash-tts', 'gemini-3.8-flash-lite-tts'],
    packs: {
      '': [
        VoiceName('Kore', 'Kore，坚定'),
        VoiceName('Leda', 'Leda，年轻'),
        VoiceName('Aoede', 'Aoede，轻快'),
        VoiceName('Achernar', 'Achernar，柔和'),
        VoiceName('Sulafat', 'Sulafat，温暖'),
        VoiceName('Puck', 'Puck，欢快'),
        VoiceName('Charon', 'Charon，讲解'),
        VoiceName('Sadaltager', 'Sadaltager，博学'),
      ],
    },
    max: 600,
    tip: '国内网络直接连不上',
  ),
  // 接口：https://learn.microsoft.com/en-my/Azure/ai-foundry/openai/text-to-speech-quickstart
  VoiceMaker(
    id: 'azure',
    name: 'Azure OpenAI',
    wire: VoiceWire.azure,
    base: '',
    models: [],
    packs: {'': _openaiVoices},
    max: 4096,
    tip: '模型那一格填你自己起的部署名',
  ),
];

/// 填了什么
class VoiceChoice {
  /// 跟聊天模型同一个地址和 Key。这时是哪家看聊天的地址，[maker]、[base]、[key] 都不用
  bool same;
  String maker, base, model, voice;

  /// 只在内存里是明文
  String key;

  /// 语速 0.5～2
  double speed;

  /// 没选过的时候用哪家：摆在头一个的
  static const first = 'minimax';

  VoiceChoice({
    this.same = true,
    this.maker = first,
    this.base = '',
    this.key = '',
    this.model = '',
    this.voice = '',
    this.speed = 1,
  });

  Map<String, dynamic> toJson() => {
    's': same,
    'k': maker,
    'b': base,
    'm': model,
    'v': voice,
    'r': speed,
  };

  factory VoiceChoice.fromJson(Map<String, Object?> j) => VoiceChoice(
    same: j['s'] != false,
    maker: '${j['k'] ?? first}',
    base: '${j['b'] ?? ''}',
    model: '${j['m'] ?? ''}',
    voice: '${j['v'] ?? ''}',
    speed: j['r'] is num ? (j['r'] as num).toDouble() : 1,
  );
}

/// 真要去请求时用的：该补的默认值都补好了
class VoiceUse {
  final VoiceMaker maker;
  final String base, key, model, voice;

  /// 只有 Azure 用
  final String apiVersion;
  final double speed;
  const VoiceUse({
    required this.maker,
    required this.base,
    required this.key,
    required this.model,
    required this.voice,
    required this.speed,
    this.apiVersion = '',
  });

  String get label => model.isEmpty ? maker.name : '${maker.name} · $model';

  /// 「OpenAI 格式」可以连自己电脑上搭的，那种多半没有 Key
  bool get keyFree => maker.id == 'openai';
}

class VoiceSet {
  VoiceSet._();

  static const _k = 'voiceCfg', _ks = 'voiceKeys';

  /// null = 新设置一次都没存过，照老设置来
  static VoiceChoice? _c;
  static Map<String, String> _keys = {};

  /// 存着的 Key 解不开了（换过手机、恢复过系统）
  static bool keyLost = false;

  static VoiceMaker makerOf(String id) => voiceMakers.firstWhere(
    (m) => m.id == id,
    orElse: () => voiceMakers.first,
  );

  /// 现在填着的（改它不算数，要 [save]）
  static VoiceChoice get cur {
    final c = _c;
    final same = c?.same ?? true;
    return VoiceChoice(
      same: same,
      maker: c?.maker ?? VoiceChoice.first,
      base: c?.base ?? '',
      key: keyOf(c?.maker ?? VoiceChoice.first),
      model: same ? Store.I.str('aiTtsModel') : c!.model,
      voice: same ? Store.I.str('aiTtsVoice') : c!.voice,
      speed: c?.speed ?? 1,
    );
  }

  /// 以前在这家填过的 Key；界面上换一家时用它填回去
  static String keyOf(String maker) => _keys[maker] ?? '';

  static Future<void> load() async {
    _c = null;
    _keys = {};
    keyLost = false;
    final m = Keep.map(_k, (j) => j as Object);
    if (m.isNotEmpty) _c = VoiceChoice.fromJson(m);
    final blob = Store.I.str(_ks);
    if (blob.length <= 2) return;
    try {
      final b64 = blob.startsWith('e:')
          ? await Native.decrypt(blob.substring(2))
          : blob.substring(2);
      final j = jsonDecode(utf8.decode(base64Decode(b64))) as Map;
      _keys = {for (final e in j.entries) '${e.key}': '${e.value}'};
    } catch (e) {
      keyLost = true;
      Keep.put(_ks, blob); // 也可能只是系统密钥库一时抽风，先留原件
      Oops.note('语音朗读', '填的 Key 解不开了，要重新填', e);
    }
  }

  static Future<void> save(VoiceChoice c) async {
    final n = VoiceChoice(
      same: c.same,
      maker: c.maker,
      base: c.base.trim(),
      model: c.model.trim(),
      voice: c.voice.trim(),
      speed: c.speed.clamp(0.5, 2.0),
    );
    if (n.same) {
      await Store.I.setStr('aiTtsModel', n.model);
      await Store.I.setStr('aiTtsVoice', n.voice);
    }
    _c = n;
    await Store.I.setStr(_k, jsonEncode(n.toJson()));
    final key = _cleanKey(c.key);
    if (n.same || key == keyOf(n.maker)) return;
    key.isEmpty ? _keys.remove(n.maker) : _keys[n.maker] = key;
    final b64 = base64Encode(utf8.encode(jsonEncode(_keys)));
    var out = 'p:$b64';
    if (await Native.secureOk()) {
      try {
        out = 'e:${await Native.encrypt(b64)}';
      } catch (e) {
        Oops.note('语音朗读', 'Key 加密不了，先按普通方式存', e);
      }
    }
    await Store.I.setStr(_ks, out);
    keyLost = false;
  }

  /// 复制 Key 常会多带空格、换行，或者把前面的 Bearer 也带上
  static String _cleanKey(String k) => k
      // 从网页、聊天里复制来的，中间会夹着看不见的字
      .replaceAll(RegExp(r'[\u200b-\u200f\u2060\ufeff]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(RegExp(r'^Bearer ', caseSensitive: false), '')
      .replaceAll(' ', '');

  // ---------------- 用的时候 ----------------

  /// 聊天那家用的是 Anthropic 的写法，又不是另有语音接口的那两家：没有语音合成
  static bool mute(AiConfig c) =>
      c.provider == AiProvider.anthropic &&
      !const {'minimax', 'qwen'}.contains(guess(c).id);

  /// 聊天用的是哪家，看地址
  static VoiceMaker guess(AiConfig c) {
    if (c.provider == AiProvider.azure) return makerOf('azure');
    final h = (Uri.tryParse(c.base.trim())?.host ?? '').toLowerCase();
    const by = {
      'aliyuncs.com': 'qwen',
      'siliconflow.': 'siliconflow',
      'bigmodel.cn': 'zhipu',
      'minimax': 'minimax',
      'xiaomimimo.com': 'mimo',
      'stepfun.': 'step',
      'generativelanguage.googleapis.com': 'gemini',
    };
    for (final e in by.entries) {
      if (h.contains(e.key)) return makerOf(e.value);
    }
    return makerOf('openai');
  }

  /// 把填的补全。[ai] 是聊天模型
  static VoiceUse fill(VoiceChoice c, AiConfig ai) {
    final m = c.same ? guess(ai) : makerOf(c.maker);
    final base = c.same ? ai.base.trim() : c.base.trim();
    // 跟聊天同一家时模型空着 = 没开语音，不替人做主；单独填的空着就用推荐的
    final model = c.model.trim().isNotEmpty || c.same || m.models.isEmpty
        ? c.model.trim()
        : m.models.first;
    var voice = c.voice.trim();
    if (voice.isEmpty) {
      final l = m.voicesFor(model);
      // 认不出来的 OpenAI 格式照老规矩用 alloy
      voice = l.isNotEmpty && m.id != 'openai'
          ? l.first.id
          : m.wire == VoiceWire.openai
          ? 'alloy'
          : '';
    }
    return VoiceUse(
      maker: m,
      base: base.isEmpty ? m.base : base,
      key: (c.same ? ai.key : c.key).trim(),
      model: model,
      voice: voice,
      speed: c.speed.clamp(0.5, 2.0),
      apiVersion: c.same ? ai.apiVersion.trim() : '2025-04-01-preview',
    );
  }

  /// 能用就返回，缺东西返回 null（缺什么看 [notReadyWhy]）
  static VoiceUse? get use {
    final c = cur;
    return _lack(c) == null ? fill(c, AiConfig.current) : null;
  }

  static String get notReadyWhy => _lack(cur) ?? '';

  static const where = '设置 → AI 助手 → 语音朗读';

  static String? _lack(VoiceChoice c) {
    final ai = AiConfig.current;
    if (c.same) {
      if (!ai.ready) return AiConfig.notReadyWhy;
      if (mute(ai)) {
        return 'Anthropic 没有语音合成。到 $where 里单独填一家';
      }
    }
    final u = fill(c, ai);
    if (u.model.isEmpty) return '还没填语音合成模型：$where';
    // 最容易填错的一种：只能打实时电话的模型，念不了一段字
    if (u.model.contains('realtime')) {
      return '「${u.model}」是实时通话用的模型，念不了字。填名字里不带 realtime 的那个';
    }
    // 小米不填音色有默认的，OpenAI 格式用 alloy，别家都得说用哪个
    if (u.voice.isEmpty && u.maker.wire != VoiceWire.mimo) {
      return '「${u.model}」用哪个音色还没填：$where';
    }
    if (u.base.isEmpty && u.maker.wire != VoiceWire.volc) {
      return '还没填语音合成的地址：$where';
    }
    if (u.key.isEmpty && !(u.keyFree && !c.same)) {
      return keyLost
          ? '存着的语音合成 Key 解不开了（换过${Plat.desktop ? '电脑' : '手机'}、恢复过系统），到 $where 里重新填'
          : '还没填${u.maker.name}的 Key：$where';
    }
    return null;
  }
}
