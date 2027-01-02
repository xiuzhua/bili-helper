// 陪刷悬浮窗的开关页：开始、要给哪些权限、用哪个模型、看得多清楚、花多少。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../adapt.dart';
import '../ai.dart';
import '../oops.dart';
import '../plat.dart';
import '../talk.dart';
import '../talk_cfg.dart';
import '../talk_host.dart';
import '../ui.dart';
import '../voice_out.dart';
import '../widgets.dart';
import '../win.dart';
import 'ai_chat_page.dart' show AiSettingsPage;
import 'talk_panel.dart';
import 'voice_page.dart';

String tokText(int n) => n < 10000
    ? '$n'
    : '${(n / 10000).toStringAsFixed(n < 100000 ? 1 : 0).replaceAll('.0', '')} 万';

/// 开陪刷。没开成会说为什么。[bili]：开好顺手去 B站
Future<bool> startTalk(BuildContext context, {bool bili = false}) async {
  final why = await TalkCtl.open();
  if (!context.mounted) return why.isEmpty;
  if (why.isNotEmpty) {
    toast(context, why);
    return false;
  }
  if (Plat.desktop) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const TalkDeskPage()),
    );
    return true;
  }
  if (bili && !await TalkCtl.openBili() && context.mounted) {
    toast(context, '没找到 B站 App，切到别的地方它也会浮着');
  }
  return true;
}

class TalkPage extends StatefulWidget {
  const TalkPage({super.key});
  @override
  State<TalkPage> createState() => _TalkPageState();
}

class _TalkPageState extends State<TalkPage> with WidgetsBindingObserver {
  FloatState? _s;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    TalkCtl.on.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    TalkCtl.on.removeListener(_load);
    super.dispose();
  }

  /// 从系统设置里开完权限回来，马上变成打勾的
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    final s = await TalkCtl.state();
    if (mounted) setState(() => _s = s);
  }

  Future<void> _go({bool bili = false}) async {
    if (_busy) return;
    if (TalkCtl.on.value) {
      await TalkCtl.close();
      return;
    }
    if (!(_s?.overlay ?? false)) {
      await TalkCtl.overlayPage();
      return;
    }
    setState(() => _busy = true);
    try {
      await startTalk(context, bili: bili);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _set(String k, Object? v) async {
    // 正陪着的时候关掉「念出来」，它得马上闭嘴
    if (Talk.I.on && (k == 'say' || k == 'loop')) {
      await Talk.I.act(k, v);
    } else {
      await TalkCfg.set(k, v);
    }
    if (Talk.I.on) Talk.I.refresh();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = _s ?? const FloatState();
    return Scaffold(
      appBar: HueBar((z) => z.ai, title: const Text('陪刷悬浮窗')),
      body: ListView(
        padding: padWide(
          context,
          const EdgeInsets.fromLTRB(Sp.page, Sp.s, Sp.page, 40),
        ),
        children: [
          HeadLap((z) => z.ai, child: _hero(context, s)),
          if (!Plat.desktop) ...[const MzSection('权限'), _perms(context, s)],
          const MzSection(
            '用哪个模型',
            sub: '想用声音聊，填「听写」和「语音朗读」就行，不用实时语音模型',
          ),
          _models(context, s),
          const MzSection('看一眼有多清楚'),
          _sharp(context),
          const MzSection('习惯'),
          _habits(context),
          const MzSection('花多少'),
          _cost(context),
          const MzSection('它看得到什么'),
          _privacy(context),
        ],
      ),
    );
  }

  Widget _hero(BuildContext context, FloatState s) {
    final on = TalkCtl.on.value;
    final ready = AiConfig.current.ready || TalkCfg.live;
    return MzCard(
      padding: const EdgeInsets.all(Sp.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(on ? '正在旁边陪着' : '刷 B站 的时候，我浮在边上', style: Ty.card(context)),
          const SizedBox(height: 6),
          Text(
            Plat.desktop
                ? '喵载缩成右下角一块置顶小窗，盖在浏览器上面。打字、说话都能聊，点眼睛才看一眼屏幕。'
                : '小球能拖，点开就是聊天。打字、说话都行；点眼睛，或者长按小球，我才看一眼屏幕。',
            style: Ty.sub(context),
          ),
          const SizedBox(height: Sp.l),
          if (!ready)
            MzButton(
              '先填 AI 模型',
              icon: Icons.key_rounded,
              wide: true,
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AiSettingsPage()),
                );
                if (mounted) setState(() {});
              },
            )
          else if (on)
            MzButton('收起来', icon: Icons.stop_rounded, wide: true, onTap: _go)
          else if (!s.overlay)
            MzButton(
              '先打开悬浮窗权限',
              icon: Icons.layers_rounded,
              wide: true,
              onTap: _s == null ? null : _go,
            )
          else ...[
            MzButton(
              s.bili ? '开始，去 B站' : '开始陪刷',
              icon: Icons.play_arrow_rounded,
              wide: true,
              onTap: _busy ? null : () => _go(bili: s.bili),
            ),
            if (s.bili)
              Center(
                child: TextButton(
                  onPressed: _busy ? null : _go,
                  child: const Text('就在这儿开'),
                ),
              ),
          ],
          if (!Plat.desktop && s.sdk >= 24)
            Padding(
              padding: const EdgeInsets.only(top: Sp.s),
              child: Text(
                '也能放进下拉通知栏：编辑快捷开关，把「喵载陪刷」拖上去',
                style: Ty.sub(context),
              ),
            ),
        ],
      ),
    );
  }

  Widget _ok(BuildContext context, bool ok, [String no = '去打开']) => Text(
    ok ? '开着' : no,
    style: Ty.sub(
      context,
      color: ok ? context.mz.down.ink : context.mz.find.ink,
    ).copyWith(fontWeight: FontWeight.w700),
  );

  Widget _perms(BuildContext context, FloatState s) {
    final z = context.mz;
    return MzGroup(
      children: [
        MzRow(
          icon: Icons.layers_rounded,
          hue: z.ai,
          title: '显示在其他应用上层',
          sub: '没有它就浮不到 B站 上面',
          trailing: _ok(context, s.overlay),
          onTap: TalkCtl.overlayPage,
        ),
        MzRow(
          icon: Icons.mic_rounded,
          hue: z.music,
          title: '麦克风',
          sub: '要说话才用得着，点了麦克风才会开',
          trailing: _ok(context, s.mic),
          onTap: () async {
            await TalkCtl.askMic();
            await _load();
          },
        ),
        if (s.blocksPopup)
          MzRow(
            icon: Icons.open_in_new_rounded,
            hue: z.find,
            title: '后台弹出界面',
            sub: '系统问「能不能看屏幕」的框要靠它弹出来。没开的话，点通知栏那条也能继续',
            onTap: TalkCtl.popupPage,
          ),
      ],
    );
  }

  Widget _models(BuildContext context, FloatState s) {
    final z = context.mz;
    final ear = TalkCfg.ear;
    Future<void> edit(String k) async {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (_) => SideModelSheet(k, systemEar: s.hear),
      );
      if (mounted) setState(() {});
    }

    return MzGroup(
      children: [
        MzRow(
          icon: Icons.chat_bubble_rounded,
          hue: z.ai,
          title: '聊天',
          sub: AiConfig.current.ready
              ? '${AiConfig.current.label}（就是「AI 模型」里那个）'
              : '还没填',
          onTap: () async {
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AiSettingsPage()),
            );
            if (mounted) setState(() {});
          },
        ),
        MzRow(
          key: const ValueKey('talkEye'),
          icon: Icons.visibility_rounded,
          hue: z.down,
          title: '看图',
          sub: TalkCfg.eyeSet.model.isEmpty
              ? '跟聊天用同一个。它看不了图的话，在这里换一个'
              : TalkCfg.eye.label,
          onTap: () => edit('eye'),
        ),
        MzRow(
          key: const ValueKey('talkEar'),
          icon: Icons.subtitles_rounded,
          hue: z.study,
          title: '听写（把你说的变成字）',
          sub: switch (TalkCfg.way) {
            'system' => '手机自带的',
            _ when ear != null => ear.model,
            _ when Plat.desktop => '还没填，填了才能说话',
            _ when s.hear => '手机自带的，不花钱',
            _ => '这台手机没有自带的，要填一个',
          },
          onTap: () => edit('ear'),
        ),
        MzRow(
          key: const ValueKey('talkVoice'),
          icon: Icons.record_voice_over_rounded,
          hue: z.ai,
          title: '语音朗读（把回的字念出来）',
          sub: VoiceOut.ready
              ? VoiceOut.label
              : Plat.desktop
              ? '还没填。有文字转语音的模型就能念'
              : '手机自带的，不花钱。有文字转语音的模型，填上更好听',
          onTap: () async {
            await Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const VoicePage()),
            );
            if (Talk.I.on) Talk.I.refresh();
            if (mounted) setState(() {});
          },
        ),
        MzRow(
          key: const ValueKey('talkLive'),
          icon: Icons.graphic_eq_rounded,
          hue: z.music,
          title: '实时语音通话（可不填）',
          sub: TalkCfg.voice.ready
              ? TalkCfg.voice.model
              : '声音进、声音出，要专门的实时语音模型。跟上面的语音朗读是两回事，没有也不耽误聊',
          onTap: () => edit('live'),
        ),
        if (TalkCfg.keyLost)
          MzRow(
            icon: Icons.key_off_rounded,
            hue: z.find,
            title: '单独填的 Key 解不开了',
            sub: '换过手机、恢复过系统会这样，点上面重新填一下',
          ),
      ],
    );
  }

  static const _sides = [540, 720, 1080];

  int _look(BuildContext context, int side) {
    final m = MediaQuery.of(context);
    final w = m.size.shortestSide, h = m.size.longestSide;
    return Plat.desktop
        ? TalkCost.look(side * 16 ~/ 9, side)
        : TalkCost.look(side, w <= 0 ? side * 2 : (side * h / w).round());
  }

  Widget _sharp(BuildContext context) => MzCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MzSeg(
          labels: const ['省着用', '一般', '看小字'],
          index: _sides.indexOf(TalkCfg.side),
          onTap: (i) => _set('side', _sides[i]),
        ),
        const SizedBox(height: Sp.s),
        Text(
          '图的短边缩到 ${TalkCfg.side} 像素，一眼大约 ${_look(context, TalkCfg.side)} token。'
          '做题、看弹幕小字用「看小字」。',
          style: Ty.sub(context),
        ),
      ],
    ),
  );

  Widget _habits(BuildContext context) {
    final z = context.mz;
    Widget sw(IconData i, Hue h, String t, String sub, String k, bool v) =>
        MzRow(
          icon: i,
          hue: h,
          title: t,
          sub: sub,
          trailing: Switch(value: v, onChanged: (x) => _set(k, x)),
          onTap: () => _set(k, !v),
        );
    return MzGroup(
      children: [
        sw(
          Icons.volume_up_rounded,
          z.music,
          '把回的话念出来',
          VoiceOut.ready
              ? '用 ${VoiceOut.label}'
              : Plat.desktop
              ? '电脑没有自带的朗读，先在上面填「语音朗读」'
              : '用手机自带的声音，不花钱',
          'say',
          TalkCfg.say,
        ),
        sw(
          Icons.hearing_rounded,
          z.ai,
          '说完接着听',
          '你说一句，它念完自己再开麦克风。连着两次没听到你说话就关掉'
              '${Plat.desktop && TalkCfg.ear == null ? '。电脑上要先填听写模型' : ''}'
              '${TalkCfg.live ? '。实时语音通话开着的时候用不上' : ''}',
          'loop',
          TalkCfg.loop,
        ),
        if (!Plat.desktop)
          sw(
            Icons.pause_circle_rounded,
            z.find,
            '说话时让 B站 先停',
            '说完它自己接着放',
            'hush',
            TalkCfg.hush,
          ),
        sw(
          Icons.history_rounded,
          z.ai,
          '聊天留在「AI 对话」里',
          '只存文字。看过的图从来不存',
          'keep',
          TalkCfg.keep,
        ),
        sw(
          Icons.auto_stories_rounded,
          z.study,
          '聊过的事写进长记忆',
          '看着屏幕聊的那几句不写',
          'learn',
          TalkCfg.learn,
        ),
      ],
    );
  }

  Widget _cost(BuildContext context) {
    final (i, o) = TalkCost.minute(TalkCfg.liveKind);
    final look = _look(context, TalkCfg.side);
    Widget row(String a, String b) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(a, style: Ty.row(context))),
          const SizedBox(width: Sp.m),
          Text(b, style: Ty.sub(context)),
        ],
      ),
    );
    return MzCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          row('看一眼', '约 $look token'),
          row('实时语音听你说一分钟', '约 $i token'),
          row('实时语音说一分钟', '约 $o token'),
          row('今天陪刷用了', '${tokText(TalkCost.today)} token'),
          const SizedBox(height: 4),
          Text(
            '图按通义的算法估的，别家差不太多。看完三分钟里接着问，每问一句都会再带一次那张图；'
            '点「忘掉」就不带了。实时语音每轮都会把前面的话重新算一遍，三分钟没人说话会自己挂断。'
            '语音朗读按字数收钱，要看你填的那家。',
            style: Ty.sub(context),
          ),
        ],
      ),
    );
  }

  Widget _privacy(BuildContext context) => MzCard(
    child: Text(
      '你点了才看，点一次看一张，看的时候屏幕边上会亮一圈绿的。\n'
      '图只发给你自己填的那个模型，不存到${Plat.desktop ? '电脑' : '手机'}里；三分钟后就忘。\n'
      '麦克风开着的时候，小球是红的。\n'
      '它只聊、只看，不会替你点赞、评论，也按不了别的 App。\n'
      '屏幕上有密码、和别人的聊天时，别点眼睛。'
      '${Plat.desktop ? '' : '\n安卓 14 以上，系统会一直亮着「正在共享屏幕」的小图标：那是许可还留着，没在看；点「忘掉」就还回去，十分钟没用也会自己还。'}',
      style: Ty.sub(context).copyWith(height: 1.7),
    ),
  );
}

// =====================================================================
// 单独填一家
// =====================================================================

class SideModelSheet extends StatefulWidget {
  /// eye / ear / live
  final String kind;
  final bool systemEar;
  const SideModelSheet(this.kind, {super.key, this.systemEar = false});
  @override
  State<SideModelSheet> createState() => _SideModelSheetState();
}

class _SideModelSheetState extends State<SideModelSheet> {
  late final SideModel _m = switch (widget.kind) {
    'eye' => TalkCfg.eyeSet,
    'ear' => TalkCfg.earSet,
    _ => TalkCfg.liveSet,
  }.copy();
  late final _model = TextEditingController(text: _m.model);
  late final _base = TextEditingController(text: _m.base);
  late final _key = TextEditingController(text: _m.key);
  late final _voice = TextEditingController(text: TalkCfg.liveVoice);
  late String _kind = TalkCfg.liveKind;
  late String _way = TalkCfg.way;
  bool _show = false;

  bool get live => widget.kind == 'live';
  bool get ear => widget.kind == 'ear';

  /// (名字, 地址, 模型名)：地址和模型名都是官方文档里的
  List<(String, String, String)> get _presets => switch (widget.kind) {
    'eye' => const [
      (
        '通义看图',
        'https://dashscope.aliyuncs.com/compatible-mode/v1',
        'qwen3-vl-plus',
      ),
    ],
    'ear' => const [
      (
        '通义听写',
        'https://dashscope.aliyuncs.com/compatible-mode/v1',
        'qwen3-asr-flash',
      ),
      ('硅基流动', 'https://api.siliconflow.cn/v1', 'FunAudioLLM/SenseVoiceSmall'),
    ],
    _ =>
      _kind == 'openai'
          ? const [('gpt-realtime', '', 'gpt-realtime')]
          : const [
              ('3.5 快', '', 'qwen3.5-omni-flash-realtime'),
              ('3.8 快（便宜）', '', 'qwen3.8-omni-flash-realtime'),
            ],
  };

  @override
  void dispose() {
    for (final c in [_model, _base, _key, _voice]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final t = switch (widget.kind) {
      'eye' => TalkCfg.eyeSet,
      'ear' => TalkCfg.earSet,
      _ => TalkCfg.liveSet,
    };
    t
      ..same = _m.same
      ..model = _model.text.trim()
      ..base = _base.text.trim()
      ..key = _key.text.trim();
    try {
      if (ear) await TalkCfg.set('way', _way);
      if (live) {
        await TalkCfg.set('kind', _kind);
        await TalkCfg.set('voice', _voice.text.trim());
      }
      await TalkCfg.saveModels();
      if (Talk.I.on) Talk.I.refresh();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, '没存上：${Oops.text(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final z = context.mz;
    final off = ear && _way == 'system';
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(switch (widget.kind) {
                'eye' => '看图用哪个模型',
                'ear' => '听写用什么',
                _ => '实时语音通话',
              }, style: Ty.card(context)),
              const SizedBox(height: 4),
              Text(switch (widget.kind) {
                'eye' => '不填就跟聊天用同一个。像 DeepSeek 这种看不了图的，要在这里填一个能看图的。',
                'ear' => '说完的话先变成字，再拿去问。手机自带的不花钱，但不是每台都给用。',
                _ =>
                  '声音直接送过去，它直接用声音回。要能「实时语音」的模型，聊天模型、文字转语音的模型都不行。'
                      '只有文字转语音的，回去填「语音朗读」。',
              }, style: Ty.sub(context)),
              const SizedBox(height: Sp.m),
              if (ear && !Plat.desktop) ...[
                MzSeg(
                  labels: const ['自动', '手机自带', '用模型'],
                  index: const ['auto', 'system', 'cloud'].indexOf(_way),
                  onTap: (i) =>
                      setState(() => _way = ['auto', 'system', 'cloud'][i]),
                ),
                const SizedBox(height: Sp.s),
                Text(
                  !widget.systemEar && _way != 'cloud'
                      ? '这台手机好像没有自带的听写，得填一个模型'
                      : _way == 'auto'
                      ? '填了模型就用模型，没填就用手机自带的'
                      : '',
                  style: Ty.sub(context),
                ),
                const SizedBox(height: Sp.s),
              ],
              if (live) ...[
                MzSeg(
                  labels: const ['通义', 'OpenAI'],
                  index: _kind == 'openai' ? 1 : 0,
                  onTap: (i) => setState(() {
                    _kind = i == 1 ? 'openai' : 'qwen';
                    _model.clear();
                    _voice.clear();
                  }),
                ),
                const SizedBox(height: Sp.m),
              ],
              if (!off) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (n, b, m) in _presets)
                      MzChip(
                        n,
                        icon: Icons.bolt_rounded,
                        hue: z.ai,
                        onTap: () => setState(() {
                          _model.text = m;
                          if (b.isNotEmpty) {
                            _base.text = b;
                            // 聊天就是这家的话，直接用同一个 Key
                            _m.same =
                                Uri.tryParse(AiConfig.current.base)?.host ==
                                Uri.parse(b).host;
                          }
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: Sp.m),
                TextField(
                  controller: _model,
                  decoration: InputDecoration(
                    labelText: '模型名',
                    hintText: live ? TalkCfg.defLive[_kind] : null,
                  ),
                ),
                const SizedBox(height: Sp.s),
                if (!live)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('跟「AI 模型」用同一个地址和 Key'),
                    value: _m.same,
                    onChanged: (v) => setState(() => _m.same = v),
                  ),
                if (live || !_m.same) ...[
                  TextField(
                    controller: _base,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: '地址',
                      hintText: live ? '不填就用官方的公共地址' : 'https://…/v1',
                    ),
                  ),
                  if (live && _kind == 'qwen')
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '3.8 要填你自己业务空间的地址，在百炼控制台里看，长这样：'
                        '业务空间ID.cn-beijing.maas.aliyuncs.com',
                        style: Ty.sub(context),
                      ),
                    ),
                  const SizedBox(height: Sp.m),
                  TextField(
                    controller: _key,
                    obscureText: !_show,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: 'Key（加密存在这台${Plat.desktop ? '电脑' : '手机'}里）',
                      suffixIcon: IconButton(
                        tooltip: _show ? '藏起来' : '看一下',
                        icon: Icon(
                          _show
                              ? Icons.visibility_off_rounded
                              : Icons.visibility_rounded,
                        ),
                        onPressed: () => setState(() => _show = !_show),
                      ),
                    ),
                  ),
                ],
                if (live) ...[
                  const SizedBox(height: Sp.m),
                  TextField(
                    controller: _voice,
                    decoration: InputDecoration(
                      labelText: '音色',
                      hintText: _kind == 'openai'
                          ? '不填用默认的'
                          : '不填用默认的，比如 Cherry',
                    ),
                  ),
                ],
              ],
              const SizedBox(height: Sp.l),
              MzButton('存好', wide: true, onTap: _save),
            ],
          ),
        ),
      ),
    );
  }
}

// =====================================================================
// 电脑：整个窗口就是那块面板
// =====================================================================

class TalkDeskPage extends StatefulWidget {
  const TalkDeskPage({super.key});
  @override
  State<TalkDeskPage> createState() => _TalkDeskPageState();
}

class _TalkDeskPageState extends State<TalkDeskPage> {
  @override
  void initState() {
    super.initState();
    TalkCtl.on.addListener(_off);
  }

  @override
  void dispose() {
    TalkCtl.on.removeListener(_off);
    super.dispose();
  }

  void _off() {
    if (!TalkCtl.on.value && mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !TalkCtl.on.value,
    onPopInvokedWithResult: (did, _) {
      if (!did) unawaited(TalkCtl.close());
    },
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            unawaited(TalkCtl.close()),
      },
      child: Scaffold(
        body: SafeArea(
          child: TalkPanel(
            feed: TalkCtl.feed,
            radius: 0,
            onAct: (a, [arg]) => unawaited(Talk.I.act(a, arg)),
            onDrag: Win.drag,
          ),
        ),
      ),
    ),
  );
}
