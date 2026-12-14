import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../lyrics.dart';
import '../media.dart';
import '../widgets.dart';

/// v1.3.0：「正在听」里的歌词，当前句高亮、自动滚，点一句跳过去
class LyricsView extends StatefulWidget {
  final AudioEntry entry;
  final AudioPlayer player;
  const LyricsView({super.key, required this.entry, required this.player});
  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  static const _row = 34.0;
  final _sc = ScrollController();
  List<LyricLine> _lines = const [];
  String _from = '';
  bool _loading = true;
  int _cur = -2;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(LyricsView old) {
    super.didUpdateWidget(old);
    if (old.entry.id != widget.entry.id) _load();
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _cur = -2;
    });
    final (l, from) = await Lyrics.load(widget.entry);
    if (!mounted) return;
    setState(() {
      _lines = l;
      _from = from;
      _loading = false;
    });
  }

  Future<void> _import() async {
    final fs = await FilePicker.pickFiles(dialogTitle: '选歌词文件（.lrc / .srt）');
    if (fs.isEmpty) return;
    try {
      final n = await Lyrics.import(
        widget.entry,
        await fs.first.readAsBytes(),
        fs.first.name,
      );
      if (mounted) toast(context, '导入了 $n 句');
      await _load();
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, '导入失败：$e');
    }
  }

  void _follow(int i) {
    if (i == _cur || !_sc.hasClients) return;
    _cur = i;
    final target = (i * _row - _row * 2).clamp(
      0.0,
      _sc.position.maxScrollExtent,
    );
    _sc.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tools = Row(
      children: [
        Text(
          _loading ? '找歌词…' : (_lines.isEmpty ? '没有歌词' : '歌词 · $_from'),
          style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
        ),
        const Spacer(),
        if (Lyrics.imported(widget.entry))
          TextButton(
            onPressed: () async {
              await Lyrics.forget(widget.entry);
              await _load();
            },
            child: const Text('删掉导入的'),
          ),
        TextButton.icon(
          icon: const Icon(Icons.file_open_outlined, size: 18),
          label: const Text('导入歌词'),
          onPressed: _import,
        ),
      ],
    );
    if (_lines.isEmpty) return tools;
    return Column(
      children: [
        tools,
        SizedBox(
          height: _row * 6,
          child: StreamBuilder<Duration>(
            stream: widget.player.positionStream,
            builder: (context, snap) {
              final i = lyricIndexAt(_lines, snap.data ?? Duration.zero);
              WidgetsBinding.instance.addPostFrameCallback((_) => _follow(i));
              return ListView.builder(
                controller: _sc,
                itemExtent: _row,
                itemCount: _lines.length,
                itemBuilder: (_, k) => InkWell(
                  onTap: () => widget.player.seek(_lines[k].at),
                  child: Center(
                    child: Text(
                      _lines[k].text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: k == i ? 16 : 14,
                        fontWeight: k == i
                            ? FontWeight.w600
                            : FontWeight.normal,
                        color: k == i ? cs.primary : cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
