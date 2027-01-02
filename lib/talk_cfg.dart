// 陪刷的设置。能省就省：聊天直接用「AI 模型」里那个；看图、听写、语音模型都能
// 「跟它用同一个 Key，只换模型名」，也能单独填别家的。
//
// 存成一份 talkCfg（JSON）；单独填的 Key 加密存在 talkKeys，不进备份、不同步、不进日志。
import 'dart:convert';

import 'ai.dart';
import 'keep.dart';
import 'native.dart';
import 'oops.dart';
import 'plat.dart';
import 'store.dart';

/// 单独填的一家：看图 eye / 听写 ear / 语音模型 live
class SideModel {
  /// 跟「AI 模型」用同一个地址和 Key
  bool same;
  String base, model;

  /// 只在内存里是明文
  String key;
  SideModel({this.same = true, this.base = '', this.model = '', this.key = ''});

  Map<String, dynamic> toJson() => {'s': same, 'b': base, 'm': model};
  factory SideModel.fromJson(Object? j) => j is Map
      ? SideModel(
          same: j['s'] != false,
          base: '${j['b'] ?? ''}',
          model: '${j['m'] ?? ''}',
        )
      : SideModel();

  SideModel copy() => SideModel(same: same, base: base, model: model, key: key);

  String get useBase => (same ? AiConfig.current.base : base).trim();
  String get useKey => (same ? AiConfig.current.key : key).trim();
}

/// 语音模型怎么连
class VoiceCfg {
  /// qwen = 通义实时；openai = OpenAI 实时（也认照它做的中转）
  final String kind;
  final String url, key, model, voice;
  const VoiceCfg(this.kind, this.url, this.key, this.model, this.voice);

  bool get ready => url.startsWith('ws') && key.isNotEmpty && model.isNotEmpty;

  /// 麦克风要用的采样率 / 它说话的采样率
  int get inRate => kind == 'openai' ? 24000 : 16000;
  int get outRate => 24000;
}

class TalkCfg {
  TalkCfg._();

  static const _k = 'talkCfg', _ks = 'talkKeys';

  static SideModel eyeSet = SideModel();
  static SideModel earSet = SideModel();
  static SideModel liveSet = SideModel(same: false);

  static Map<String, Object?> _m = {};

  static bool _b(String k, [bool d = false]) =>
      _m[k] is bool ? _m[k] as bool : d;

  /// 回的话读出来
  static bool get say => _b('say');

  /// 说完接着听：念完自己再开麦克风。只在不用实时语音模型的时候有意义
  static bool get loop => _b('loop');

  /// 走实时语音模型
  static bool get live => _b('live');

  /// 语音模型：不用按着说（一直开着麦克风）
  static bool get hands => _b('hands');

  /// 聊天记录留在「AI 对话」里
  static bool get keep => _b('keep', true);

  /// 聊过的事写进长记忆（看过屏幕的那几句永远不写）
  static bool get learn => _b('learn', true);

  /// 说话的时候让 B站 先停一下
  static bool get hush => _b('hush', true);

  /// 听写用谁：auto 填了模型就用模型，不然用手机自带的 / cloud / system
  static String get way =>
      const {'cloud', 'system'}.contains(_m['way']) ? '${_m['way']}' : 'auto';

  /// 看一眼时短边缩到多少像素：540 省 / 720 一般 / 1080 看小字
  static int get side => switch (_m['side']) {
    540 => 540,
    1080 => 1080,
    _ => 720,
  };

  // ---- 自动看屏陪聊（开发者选项里，默认关）----

  /// 关了开发者选项就跟着关；iPhone 上看不了别的 App 的屏幕，一直是关的
  static bool get auto => _b('auto') && Store.I.devMode && !Plat.ios;

  /// 只在 B站 里看，切走了一张都不截
  static bool get autoOnly => _b('autoOnly', true);

  /// 两次开口最少隔几秒：话少 45 / 一般 20 / 话多 10
  static int get autoGap => switch (_m['autoGap']) {
    10 => 10,
    45 => 45,
    _ => 20,
  };
  static int get autoSide => _m['autoSide'] == 720 ? 720 : 540;

  /// 一天最多花多少分钱，0 = 不管
  static int get autoCap => switch (_m['autoCap']) {
    0 => 0,
    50 => 50,
    300 => 300,
    _ => 100,
  };

  static String get liveKind => _m['kind'] == 'openai' ? 'openai' : 'qwen';
  static String get liveVoice => '${_m['voice'] ?? ''}'.trim();

  static Future<void> set(String k, Object? v) async {
    _m[k] = v;
    // 接着听是「听 → 念 → 听」，不念就没法接：两个开关跟着走
    if (k == 'loop' && v == true) _m['say'] = true;
    if (k == 'say' && v != true) _m['loop'] = false;
    await _save();
  }

  static Future<void> setSay(bool v) => set('say', v);
  static Future<void> setLoop(bool v) => set('loop', v);
  static Future<void> setLive(bool v) => set('live', v);
  static Future<void> setHands(bool v) => set('hands', v);

  static Future<void> _save() => Store.I.setStr(
    _k,
    jsonEncode({
      ..._m,
      'eye': eyeSet.toJson(),
      'ear': earSet.toJson(),
      'liveM': liveSet.toJson(),
    }),
  );

  /// 单独填的 Key 解不开了（换过手机、恢复过系统）
  static bool keyLost = false;

  static Future<void> load() async {
    _m = Map.of(Keep.map(_k, (j) => (j as Map).cast<String, Object?>()));
    eyeSet = SideModel.fromJson(_m.remove('eye'));
    earSet = SideModel.fromJson(_m.remove('ear'));
    final l = _m.remove('liveM');
    liveSet = l == null ? SideModel(same: false) : SideModel.fromJson(l);
    keyLost = false;
    final blob = Store.I.str(_ks);
    if (blob.length <= 2) return;
    try {
      final b64 = blob.startsWith('e:')
          ? await Native.decrypt(blob.substring(2))
          : blob.substring(2);
      final j = jsonDecode(utf8.decode(base64Decode(b64))) as Map;
      eyeSet.key = '${j['eye'] ?? ''}';
      earSet.key = '${j['ear'] ?? ''}';
      liveSet.key = '${j['live'] ?? ''}';
    } catch (e) {
      keyLost = true;
      Keep.put(_ks, blob); // 也可能只是系统密钥库一时抽风，先留原件
      Oops.note('陪刷', '单独填的 Key 解不开了，要重新填', e);
    }
  }

  /// 设置页改完三家一起存
  static Future<void> saveModels() async {
    await _save();
    final b64 = base64Encode(
      utf8.encode(
        jsonEncode({
          'eye': eyeSet.key.trim(),
          'ear': earSet.key.trim(),
          'live': liveSet.key.trim(),
        }),
      ),
    );
    var out = 'p:$b64';
    if (await Native.secureOk()) {
      try {
        out = 'e:${await Native.encrypt(b64)}';
      } catch (e) {
        Oops.note('陪刷', 'Key 加密不了，先按普通方式存', e);
      }
    }
    await Store.I.setStr(_ks, out);
    keyLost = false;
  }

  // ---------------- 用的时候 ----------------

  /// 看图的那次用哪个模型：没单独填就还用聊天的
  static AiConfig get eye {
    final c = AiConfig.current;
    final m = eyeSet.model.trim();
    if (eyeSet.same) {
      if (m.isEmpty) return c;
      return c.provider == AiProvider.azure
          ? c.copy(deployment: m)
          : c.copy(model: m);
    }
    if (m.isEmpty || eyeSet.base.trim().isEmpty) return c;
    return AiConfig(base: eyeSet.base.trim(), key: eyeSet.key.trim(), model: m);
  }

  /// 听写：(地址, Key, 模型)；没填返回 null
  static ({String base, String key, String model})? get ear {
    // 学习那边已经填过「语音转文字模型」的，直接接着用
    final m = earSet.model.trim().isNotEmpty
        ? earSet.model.trim()
        : earSet.same
        ? Store.I.str('aiAsrModel').trim()
        : '';
    if (m.isEmpty) return null;
    if (earSet.same && AiConfig.current.provider == AiProvider.anthropic) {
      return null; // Anthropic 没有听写接口
    }
    final b = earSet.useBase, k = earSet.useKey;
    return b.isEmpty || k.isEmpty ? null : (base: b, key: k, model: m);
  }

  static const defLive = {
    'qwen': 'qwen3.5-omni-flash-realtime',
    'openai': 'gpt-realtime',
  };

  static VoiceCfg get voice {
    final k = liveKind;
    final m = liveSet.model.trim().isEmpty ? defLive[k]! : liveSet.model.trim();
    return VoiceCfg(
      k,
      wsUrl(k, liveSet.useBase, m),
      liveSet.useKey,
      m,
      liveVoice,
    );
  }

  /// 填的可能是网页接口的地址，也可能就是 wss 地址，都能用
  static String wsUrl(String kind, String base, String model) {
    var b = base.trim();
    if (b.isEmpty) {
      b = kind == 'openai'
          ? 'wss://api.openai.com/v1/realtime'
          : 'wss://dashscope.aliyuncs.com/api-ws/v1/realtime';
    }
    final u = Uri.tryParse(b.contains('://') ? b : 'wss://$b');
    if (u == null || u.host.isEmpty) return '';
    final scheme = u.scheme == 'http' || u.scheme == 'ws' ? 'ws' : 'wss';
    var p = u.path;
    while (p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    if (!p.endsWith('/realtime')) {
      p = kind == 'openai'
          ? '${p.isEmpty ? '/v1' : p}/realtime'
          : '/api-ws/v1/realtime';
    }
    return u
        .replace(
          scheme: scheme,
          path: p,
          queryParameters: {...u.queryParameters, 'model': model},
        )
        .toString();
  }
}
