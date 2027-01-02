// 语音朗读：文字转语音用哪家、Key、模型、音色、语速，当场试听。
// 「AI 对话」的念出来、陪刷悬浮窗的念出来、复习音频，用的都是这里填的。
import 'dart:async';

import 'package:dio/dio.dart' show CancelToken, DioException, DioExceptionType;
import 'package:flutter/material.dart';

import '../adapt.dart';
import '../ai.dart';
import '../aloud.dart';
import '../api.dart' show friendly;
import '../native.dart';
import '../oops.dart';
import '../plat.dart';
import '../speaker.dart' show VoiceSink;
import '../talk.dart';
import '../ui.dart';
import '../voice_cfg.dart';
import '../voice_out.dart';
import '../widgets.dart';
import 'study_kit.dart' show badColor, goodColor;

class VoicePage extends StatefulWidget {
  const VoicePage({super.key});

  static const line = '你好呀，我是喵载。以后回你的话，就用这个声音念给你听。';

  @override
  State<VoicePage> createState() => _VoicePageState();
}

/// 一家填了一半的东西：换去看别家再换回来，不用重填
typedef _Draft = ({String base, String key, String model, String voice});

class _VoicePageState extends State<VoicePage> {
  final _base = TextEditingController(), _key = TextEditingController();
  final _model = TextEditingController(), _voice = TextEditingController();
  late bool _same;
  late String _maker;
  late double _speed;

  /// 键是哪家；跟聊天用同一个的那份记在 '' 下面
  final _drafts = <String, _Draft>{};
  bool _show = false, _all = false, _dirty = false;

  /// 手机有没有自带的朗读
  bool _sys = false;

  /// 试听到哪一步：null = 没在试
  String? _trying;
  String _msg = '';
  bool _good = false;
  CancelToken? _cancel;
  VoiceSink? _sink;
  bool _held = false;

  @override
  void initState() {
    super.initState();
    final c = VoiceSet.cur;
    _same = c.same;
    _maker = c.maker;
    _speed = c.speed.clamp(0.5, 2.0);
    _put((base: c.base, key: c.key, model: c.model, voice: c.voice));
    // 头一次来：聊天那家有语音就把推荐的模型摆上，没有就直接让填一家
    if (c.same && c.model.isEmpty) {
      final m = VoiceSet.guess(AiConfig.current);
      final none =
          !AiConfig.current.ready ||
          VoiceSet.mute(AiConfig.current) ||
          m.id == 'openai';
      if (none) {
        _same = false;
        _load();
      } else if (m.models.isNotEmpty) {
        _model.text = m.models.first;
      }
    }
    _seen = _typed;
    for (final t in [_base, _key, _model, _voice]) {
      t.addListener(_edited);
    }
    unawaited(
      Native.ttsStatus().then((s) {
        if (mounted) setState(() => _sys = s.$1 && s.$2);
      }),
    );
  }

  @override
  void dispose() {
    _cancel?.cancel();
    unawaited(_hush());
    for (final t in [_base, _key, _model, _voice]) {
      t.dispose();
    }
    super.dispose();
  }

  // ---------------- 填 ----------------

  _Draft get _typed => (
    base: _base.text,
    key: _key.text,
    model: _model.text,
    voice: _voice.text,
  );

  /// 上次看到的样子。光标动一下也会来通知，字没变就不算改过
  late _Draft _seen;
  bool _loading = false;

  void _edited() {
    if (_loading || _typed == _seen) return;
    _seen = _typed;
    setState(() => _dirty = true);
  }

  void _put(_Draft d) {
    _loading = true;
    _base.text = d.base;
    _key.text = d.key;
    _model.text = d.model;
    _voice.text = d.voice;
    _loading = false;
    _seen = d;
  }

  String get _slot => _same ? '' : _maker;
  void _stash() => _drafts[_slot] = _typed;

  /// 换了一家：填过的拿回来，没填过的用这家推荐的
  void _load() {
    final m = _now;
    final c = VoiceSet.cur;
    _put(
      _drafts[_slot] ??
          (_same == c.same && (_same || _maker == c.maker)
              ? (base: c.base, key: c.key, model: c.model, voice: c.voice)
              : (
                  base: '',
                  key: _same ? '' : VoiceSet.keyOf(_maker),
                  model: m.models.isEmpty ? '' : m.models.first,
                  voice: '',
                )),
    );
  }

  void _turn({bool? same, String? maker}) {
    _stash();
    setState(() {
      _same = same ?? _same;
      _maker = maker ?? _maker;
      _all = false;
      _msg = '';
      _dirty = true;
      _load();
    });
  }

  /// 现在说的是哪家
  VoiceMaker get _now =>
      _same ? VoiceSet.guess(AiConfig.current) : VoiceSet.makerOf(_maker);

  void _pickModel(String m) {
    final had = _now.voicesFor(_model.text).any((v) => v.id == _voice.text);
    _model.text = m;
    // 音色跟着模型走：上一个模型的音色，换了模型多半不认
    if (had && !_now.voicesFor(m).any((v) => v.id == _voice.text)) {
      _voice.clear();
    }
  }

  VoiceChoice get _choice => VoiceChoice(
    same: _same,
    maker: _maker,
    base: _base.text,
    key: _key.text,
    model: _model.text,
    voice: _voice.text,
    speed: _speed,
  );

  Future<bool> _save() async {
    try {
      await VoiceSet.save(_choice);
      _dirty = false;
      if (Talk.I.on) Talk.I.refresh();
      if (mounted) setState(() {});
      return true;
    } catch (e) {
      if (mounted) toast(context, '没存上：${Oops.text(e)}');
      return false;
    }
  }

  // ---------------- 试听 ----------------

  Future<void> _hush() async {
    final s = _sink;
    _sink = null;
    if (_held) {
      _held = false;
      SongHush.release();
    }
    try {
      await s?.stop();
    } catch (_) {
      // 喇叭本来就没开
    }
  }

  Future<void> _try() async {
    if (_trying != null) {
      _cancel?.cancel();
      await _hush();
      if (mounted) setState(() => _trying = null);
      return;
    }
    final cancel = _cancel = CancelToken();
    setState(() {
      _trying = '正在合成…';
      _msg = '';
    });
    if (!await _save()) {
      if (mounted) setState(() => _trying = null);
      return;
    }
    Aloud.I.stop();
    await Talk.I.makeWay();
    final watch = Stopwatch()..start();
    var msg = '', good = false;
    try {
      final v = await VoiceOut.pcm(VoicePage.line, cancel: cancel);
      if (!mounted || cancel.isCancelled) return;
      final sec = (watch.elapsedMilliseconds / 1000).toStringAsFixed(1);
      setState(() => _trying = '正在念…');
      _held = true;
      SongHush.hold();
      final s = _sink = Aloud.I.sink();
      await s.play(v.pcm, v.rate);
      // 最多等到它该念完的时候，喇叭报不准也不会卡住
      final end = DateTime.now().add(
        Duration(milliseconds: v.ms + 2000),
      );
      while (!cancel.isCancelled && DateTime.now().isBefore(end)) {
        final n = await s.left();
        if (n <= 0) break;
        await Future<void>.delayed(Duration(milliseconds: n.clamp(20, 300)));
      }
      good = true;
      msg = '通了，用的是 ${VoiceOut.label}，合成花了 $sec 秒。没听到的话，看看音量是不是关着';
    } catch (e) {
      if (e is DioException && e.type == DioExceptionType.cancel) return;
      msg = e is StateError ? e.message : friendly(e);
    }
    if (!mounted || cancel.isCancelled) return;
    await _hush();
    if (!mounted) return;
    setState(() {
      _trying = null;
      _msg = msg;
      _good = good;
    });
  }

  // ---------------- 画 ----------------

  String get _machine => Plat.desktop ? '电脑' : '手机';

  Widget _chip(String label, {bool on = false, VoidCallback? onTap}) => fitText(
    MzChip(label, on: on, hue: context.mz.ai, onTap: onTap),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_dirty,
    onPopInvokedWithResult: (did, _) async {
      if (did) return;
      // 填了就走，也给存下来
      final nav = Navigator.of(context);
      if (!await _save()) _dirty = false;
      if (mounted) nav.pop();
    },
    child: Scaffold(
      appBar: HueBar((z) => z.ai, title: const Text('语音朗读')),
      body: ListView(
        padding: padWide(
          context,
          const EdgeInsets.fromLTRB(Sp.page, Sp.s, Sp.page, 40),
        ),
        children: [
          HeadLap((z) => z.ai, child: _hero(context)),
          const MzSection('用哪家'),
          _who(context),
          const MzSection('声音'),
          _sound(context),
          const SizedBox(height: Sp.l),
          MzButton(
            _trying == null ? '试听' : '停',
            icon: _trying == null
                ? Icons.play_arrow_rounded
                : Icons.stop_rounded,
            wide: true,
            onTap: _try,
          ),
          const SizedBox(height: Sp.s),
          if (_trying != null)
            Text(_trying!, style: Ty.sub(context))
          else if (_msg.isNotEmpty)
            SelectableText(
              _good ? '✓ $_msg' : '✗ $_msg',
              key: const ValueKey('voiceMsg'),
              style: TextStyle(
                height: 1.6,
                color: _good ? goodColor(context) : badColor(context),
              ),
            )
          else
            Text('会念一句话，花一点点额度。点了就把上面填的存下来', style: Ty.sub(context)),
          const MzSection('在哪儿念'),
          _where(context),
        ],
      ),
    ),
  );

  Widget _hero(BuildContext context) => MzCard(
    padding: const EdgeInsets.all(Sp.l),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          VoiceOut.ready
              ? '现在用 ${VoiceOut.label}'
              : _sys
              ? '现在用手机自带的声音'
              : '填一个，它就能开口',
          style: Ty.card(context),
        ),
        const SizedBox(height: 6),
        Text(
          '聊天模型写字，「文字转语音」的模型照着念。有这种模型就够了，'
          '${Plat.ios ? '不用' : '跟陪刷里的「实时语音通话」是两回事，不用'}填带 realtime 的实时语音模型。'
          '${_sys && !VoiceOut.ready ? '不填也行，只是声音没那么自然。' : ''}',
          style: Ty.sub(context),
        ),
      ],
    ),
  );

  Widget _who(BuildContext context) {
    final m = _now;
    final ai = AiConfig.current;
    return MzCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            key: const ValueKey('voiceSame'),
            contentPadding: EdgeInsets.zero,
            title: const Text('跟聊天用同一个 Key'),
            subtitle: Text(
              !_same
                  ? '聊天那家也有语音合成的话，打开就不用再填一遍'
                  : !ai.ready
                  ? '聊天的模型还没填好，先去填，或者关掉这个单独填'
                  : VoiceSet.mute(ai)
                  ? 'Anthropic 没有语音合成，关掉这个单独填一家'
                  : m.id == 'openai'
                  ? '聊天那家要有语音合成（/audio/speech）才行。DeepSeek、Kimi 没有，关掉这个单独填一家'
                  : '聊天用的是${m.name}，地址和 Key 都跟它走',
            ),
            value: _same,
            onChanged: (v) => _turn(same: v),
          ),
          if (!_same) ...[
            const SizedBox(height: Sp.s),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final x in voiceMakers)
                  _chip(
                    x.name,
                    on: x.id == _maker,
                    onTap: () => _turn(maker: x.id),
                  ),
              ],
            ),
            if (m.tip.isNotEmpty) ...[
              const SizedBox(height: Sp.m),
              Text(m.tip, style: Ty.sub(context)),
            ],
            if (m.sites.isNotEmpty) ...[
              const SizedBox(height: Sp.m),
              Text('Key 在哪边拿的', style: Ty.row(context)),
              const SizedBox(height: Sp.s),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in m.sites)
                    _chip(
                      s.name,
                      on: m.siteOf(_base.text)?.name == s.name,
                      // 跟官方默认的一样就空着，以后官方换地址也跟得上
                      onTap: () =>
                          _base.text = s.base == m.base ? '' : s.base,
                    ),
                ],
              ),
              const SizedBox(height: Sp.s),
              Text(
                switch (m.siteOf(_base.text)) {
                  final s? => '拿 Key 的网站是 ${s.home}',
                  null => '现在用的是你自己填的地址，中转站就填中转站给的 Key',
                },
                style: Ty.sub(context),
              ),
            ],
            const SizedBox(height: Sp.m),
            TextField(
              key: const ValueKey('voiceKey'),
              controller: _key,
              obscureText: !_show,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: 'Key（加密存在这台$_machine里）',
                helperText: VoiceSet.keyLost
                    ? '以前填的解不开了，换过$_machine、恢复过系统会这样，重新填一下'
                    : null,
                helperMaxLines: 3,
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
            const SizedBox(height: Sp.m),
            TextField(
              key: const ValueKey('voiceBase'),
              controller: _base,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: m.base.isEmpty && m.wire != VoiceWire.volc
                    ? '地址'
                    : '地址（不填就用官方的）',
                hintText: m.base.isEmpty ? 'https://…' : m.base,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 音色没点开时先摆这么多个
  static const _few = 8;

  Widget _sound(BuildContext context) {
    final m = _now;
    final voices = m.voicesFor(_model.text);
    final now = _voice.text.trim();
    final shown = _all
        ? voices
        : [
            for (final (i, v) in voices.indexed)
              if (i < _few || v.id == now) v,
          ];
    return MzCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const ValueKey('voiceModel'),
            controller: _model,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: m.wire == VoiceWire.azure ? '部署名' : '模型名',
              hintText: m.models.isEmpty ? null : m.models.first,
            ),
          ),
          if (m.models.isNotEmpty) ...[
            const SizedBox(height: Sp.s),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final x in m.models)
                  _chip(
                    x,
                    on: x == _model.text.trim(),
                    onTap: () => _pickModel(x),
                  ),
              ],
            ),
          ],
          const SizedBox(height: Sp.l),
          TextField(
            key: const ValueKey('voiceName'),
            controller: _voice,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: '音色',
              hintText: voices.isEmpty ? '照你那家的文档填' : '不填就用 ${voices.first.id}',
              helperText: voices.isEmpty
                  ? null
                  : '点下面的，或者自己填。不填就用「${voices.first.name}」',
              helperMaxLines: 3,
            ),
          ),
          if (shown.isNotEmpty) ...[
            const SizedBox(height: Sp.s),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final v in shown)
                  _chip(
                    v.name,
                    on: v.id == now,
                    onTap: () => _voice.text = v.id,
                  ),
                if (!_all && voices.length > shown.length)
                  _chip(
                    '还有 ${voices.length - shown.length} 个…',
                    onTap: () => setState(() => _all = true),
                  ),
              ],
            ),
          ],
          const SizedBox(height: Sp.l),
          Text(
            '语速 ${_speed.toStringAsFixed(1)} 倍',
            style: Ty.row(context),
          ),
          Slider(
            value: _speed,
            min: 0.5,
            max: 2,
            divisions: 15,
            label: '${_speed.toStringAsFixed(1)} 倍',
            onChanged: (v) => setState(() {
              _speed = (v * 10).round() / 10;
              _dirty = true;
            }),
          ),
        ],
      ),
    );
  }

  Widget _where(BuildContext context) => ListenableBuilder(
    listenable: Aloud.I,
    builder: (context, _) {
      final on = Aloud.I.auto;
      Future<void> flip() async {
        if (!on && !VoiceOut.ready && !_sys) {
          return toast(context, '先填好，试听能出声了再开');
        }
        await Aloud.I.setAuto(!on);
      }

      return MzGroup(
        children: [
          MzRow(
            key: const ValueKey('voiceAuto'),
            icon: Icons.volume_up_rounded,
            hue: context.mz.ai,
            title: 'AI 对话里自动念',
            sub: '回答边写边念。不开也行，想听哪条就点它下面的喇叭',
            trailing: Switch(value: on, onChanged: (_) => flip()),
            onTap: flip,
          ),
          if (!Plat.ios)
            MzRow(
              icon: Icons.picture_in_picture_alt_rounded,
              hue: context.mz.music,
              title: '陪刷悬浮窗',
              sub: '点面板右上角的滑杆，打开「念出来」。再打开「接着听」，你说一句它念一句',
            ),
          MzRow(
            icon: Icons.headphones_rounded,
            hue: context.mz.study,
            title: '复习音频',
            sub: '把网课笔记读成 MP3，用的也是这个声音',
          ),
        ],
      );
    },
  );
}
