// v1.3.0：投屏面板：找设备 → 选一台 → 投过去后能暂停 / 拖进度 / 停止
import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/material.dart';

import '../cast.dart';
import '../media.dart';
import '../plat.dart';
import '../adapt.dart';
import '../ui.dart';
import 'now_widgets.dart';

Future<void> showCastSheet(
  BuildContext context,
  String title,
  CastSource src,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: Plat.ios, // 别伸到刘海底下，不然抓不到上面那道横条、关不掉
  constraints: const BoxConstraints(maxWidth: 560),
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
    _search(all: false);
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  static const _none = '没找到能投屏的设备。确认电视 / 盒子和手机连的是同一个 Wi-Fi，电视上的投屏（DLNA）开着。';

  /// iPhone 找电视的办法受限制，找不到不一定是电视的问题，把话说全
  static const _noneIos =
      '没找到能投屏的设备。\n'
      '· 系统问「查找本地网络上的设备」时要点允许。刚点的话，再找一次。\n'
      '· 电视和 iPhone 要连同一个 Wi-Fi，电视上的投屏（DLNA）开着。\n'
      '· iPhone 只许挨个地址去问，有的电视不理，这种喵载找不到。\n'
      '电视支持苹果的隔空播放，就用 控制中心 → 屏幕镜像，一样能投。';

  /// [all]：挨个找一遍；false 时投过的电视还在就直接用（只对 iPhone 有用）
  Future<void> _search({bool all = true}) async {
    setState(() {
      _searching = true;
      _err = '';
    });
    try {
      _devs = await discoverDlna(all: all);
      if (_devs.isEmpty) _err = Plat.ios ? _noneIos : _none;
    } catch (e) {
      _err = Plat.ios && e is SocketException ? e.message : '找设备出错：$e';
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
      if (Plat.ios) unawaited(rememberTv(d.location));
      _poll?.cancel();
      // 还没投过去就把面板关了：别留一个没人停的钟
      if (mounted) {
        _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
      }
    } catch (e) {
      _err = Plat.ios && e is SocketException
          ? '投不过去：${e.message}'
          : '投不过去：$e';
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
    final z = context.mz;
    final c = _ctl;
    final small = TextStyle(
      color: cs.onSurfaceVariant,
      fontSize: 12.5,
      height: 1.5,
    );
    return SafeArea(
      child: SheetScroll(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c == null ? '投屏到电视' : '正在投到「${c.dev.name}」',
                          style: Ty.title(context, 23),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          c == null
                              ? (_searching
                                    ? '正在找同一个 Wi-Fi 里的电视和盒子…'
                                    : '挑一台，画面就过去')
                              : widget.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: small,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  MzIcon(
                    c == null
                        ? Icons.cast_rounded
                        : Icons.cast_connected_rounded,
                    hue: z.study,
                    size: 48,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_searching)
                ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: const LinearProgressIndicator(minHeight: 3),
                ),
              if (_err.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    _err,
                    style: TextStyle(color: cs.error, height: 1.5),
                  ),
                ),
              if (c == null) ...[
                for (final d in _devs)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Material(
                      color: cs.onSurface.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(Rd.l),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: const Icon(Icons.tv_rounded),
                        title: Text(d.name),
                        subtitle: Text(d.host),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: _searching ? null : () => _cast(d),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('重新找'),
                  onPressed: _searching ? null : _search,
                ),
                const SizedBox(height: 10),
                Text(
                  Plat.ios
                      ? '投的时候 iPhone 要亮着屏、停在喵载里，锁屏或者切走电视就断了。'
                            '怕它自己黑，先去 设置 → 显示与亮度 → 自动锁定 调长一点。'
                      : '手机要保持亮屏、App 开着，电视才能一直拿到画面。',
                  style: small,
                ),
              ] else ...[
                SeekBar(
                  position: _pos,
                  duration: _dur,
                  playing: _playing,
                  wave: false,
                  active: cs.primary,
                  track: cs.onSurface.withValues(alpha: 0.16),
                  onSeek: (t) {
                    setState(() => _pos = t);
                    _act((c) => c.seek(t));
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(clock(_pos), style: small),
                    Text(clock(_dur), style: small),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: '后退 10 秒',
                      iconSize: 30,
                      icon: const Icon(Icons.replay_10_rounded),
                      onPressed: () => _act(
                        (c) => c.seek(_pos - const Duration(seconds: 10)),
                      ),
                    ),
                    const SizedBox(width: 20),
                    PlayOrb(
                      playing: _playing,
                      size: 68,
                      color: cs.primary,
                      onColor: cs.onPrimary,
                      onTap: () async {
                        await _act((c) => _playing ? c.pause() : c.play());
                        if (mounted) setState(() => _playing = !_playing);
                      },
                    ),
                    const SizedBox(width: 20),
                    IconButton(
                      tooltip: '快进 30 秒',
                      iconSize: 30,
                      icon: const Icon(Icons.forward_30_rounded),
                      onPressed: () => _act(
                        (c) => c.seek(_pos + const Duration(seconds: 30)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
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
