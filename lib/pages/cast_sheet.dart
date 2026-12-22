// v1.3.0：投屏面板：找设备 → 选一台 → 投过去后能暂停 / 拖进度 / 停止
import 'dart:async';

import 'package:flutter/material.dart';

import '../cast.dart';
import '../media.dart';
import '../adapt.dart';

Future<void> showCastSheet(
  BuildContext context,
  String title,
  CastSource src,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (_) => _CastPanel(title: title, src: src),
);

class _CastPanel extends StatefulWidget {
  final String title;
  final CastSource src;
  const _CastPanel({required this.title, required this.src});
  @override
  State<_CastPanel> createState() => _CastPanelState();
}

class _CastPanelState extends State<_CastPanel> {
  List<DlnaDevice> _devs = const [];
  bool _searching = false;
  String _err = '';
  DlnaCtl? _ctl;
  bool _playing = false;
  Duration _pos = Duration.zero, _dur = Duration.zero;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _searching = true;
      _err = '';
    });
    try {
      _devs = await discoverDlna();
      if (_devs.isEmpty)
        _err = '没找到能投屏的设备。确认电视 / 盒子和手机连的是同一个 Wi-Fi，电视上的投屏（DLNA）开着。';
    } catch (e) {
      _err = '找设备出错：$e';
    }
    if (mounted) setState(() => _searching = false);
  }

  Future<void> _cast(DlnaDevice d) async {
    setState(() {
      _err = '';
      _searching = true;
    });
    try {
      final url = await CastServer.I.serve(widget.src);
      final c = DlnaCtl(d);
      await c.load(url, widget.title, mime: widget.src.mime);
      _ctl = c;
      _playing = true;
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
    } catch (e) {
      _err = '投不过去：$e';
    }
    if (mounted) setState(() => _searching = false);
  }

  Future<void> _refresh() async {
    final c = _ctl;
    if (c == null) return;
    try {
      final (p, d) = await c.position();
      if (mounted) {
        setState(() {
          _pos = p;
          _dur = d;
        });
      }
    } catch (_) {}
  }

  Future<void> _act(Future<void> Function(DlnaCtl c) f) async {
    final c = _ctl;
    if (c == null) return;
    try {
      await f(c);
    } catch (e) {
      if (mounted) setState(() => _err = '$e');
    }
  }

  Future<void> _stop() async {
    await _act((c) => c.stop());
    _poll?.cancel();
    await CastServer.I.close();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = _ctl;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: SheetScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                c == null ? '投屏到电视' : '正在投到「${c.dev.name}」',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (_searching) const LinearProgressIndicator(),
              if (_err.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(_err, style: TextStyle(color: cs.error)),
                ),
              if (c == null) ...[
                for (final d in _devs)
                  ListTile(
                    leading: const Icon(Icons.tv_rounded),
                    title: Text(d.name),
                    subtitle: Text(d.host),
                    onTap: _searching ? null : () => _cast(d),
                  ),
                TextButton.icon(
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('重新找'),
                  onPressed: _searching ? null : _search,
                ),
                Text(
                  '手机要保持亮屏、App 开着，电视才能一直拿到画面。',
                  style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
                ),
              ] else ...[
                Slider(
                  value: _dur.inSeconds <= 0
                      ? 0
                      : _pos.inSeconds.clamp(0, _dur.inSeconds).toDouble(),
                  max: _dur.inSeconds <= 0 ? 1 : _dur.inSeconds.toDouble(),
                  onChanged: _dur.inSeconds <= 0
                      ? null
                      : (v) =>
                            setState(() => _pos = Duration(seconds: v.round())),
                  onChangeEnd: (v) =>
                      _act((c) => c.seek(Duration(seconds: v.round()))),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [Text(clock(_pos)), Text(clock(_dur))],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.replay_10_rounded),
                      onPressed: () =>
                          _act((c) => c.seek(_pos - const Duration(seconds: 10))),
                    ),
                    IconButton.filled(
                      iconSize: 36,
                      icon: Icon(
                        _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      ),
                      onPressed: () async {
                        await _act((c) => _playing ? c.pause() : c.play());
                        if (mounted) setState(() => _playing = !_playing);
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.forward_30_rounded),
                      onPressed: () =>
                          _act((c) => c.seek(_pos + const Duration(seconds: 30))),
                    ),
                  ],
                ),
                TextButton.icon(
                  icon: const Icon(Icons.cast_connected_rounded),
                  label: const Text('停止投屏'),
                  onPressed: _stop,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
