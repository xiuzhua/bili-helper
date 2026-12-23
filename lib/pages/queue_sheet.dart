import 'package:flutter/material.dart';

import '../adapt.dart';
import '../media.dart';
import '../music.dart';
import '../ui.dart';
import 'music_page.dart' show PlayModeButton, songCover;
import 'now_widgets.dart';

/// 接下来放什么：打开就停在正在放的那首，点哪首放哪首
Future<void> showQueueSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  constraints: const BoxConstraints(maxWidth: 640),
  builder: (_) => FractionallySizedBox(
    heightFactor: 0.72,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 12, 6),
          child: Builder(
            builder: (context) => Row(
              children: [
                Expanded(
                  child: Text(
                    '播放列表',
                    style: serifStyle(
                      22,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                const PlayModeButton(),
              ],
            ),
          ),
        ),
        const Expanded(child: QueueList()),
      ],
    ),
  ),
);

class QueueList extends StatefulWidget {
  final EdgeInsets padding;
  const QueueList({
    super.key,
    this.padding = const EdgeInsets.fromLTRB(12, 0, 12, 24),
  });
  @override
  State<QueueList> createState() => _QueueListState();
}

class _QueueListState extends State<QueueList> {
  ScrollController? _sc;

  @override
  void dispose() {
    _sc?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final row = tallFor(context, 60);
    return NowBuilder(
      builder: (context, cur, playing) {
        final hub = AudioHub.I;
        if (!hub.active) {
          return Center(
            child: Text('没有在放的歌', style: TextStyle(color: cs.onSurfaceVariant)),
          );
        }
        final p = hub.player, q = hub.queue;
        final order = playOrder(p, q.length);
        final at = order.indexOf(p.currentIndex ?? 0);
        _sc ??= ScrollController(
          initialScrollOffset: at > 2 ? (at - 1) * row : 0,
        );
        return ListView.builder(
          controller: _sc,
          padding:
              widget.padding +
              EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
          itemExtent: row,
          itemCount: order.length,
          itemBuilder: (context, k) {
            final i = order[k];
            final e = q[i];
            final on = k == at;
            final past = k < at && Music.I.mode == PlayMode.order;
            return Material(
              color: on
                  ? cs.primary.withValues(alpha: 0.14)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => p.seek(Duration.zero, index: i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Opacity(
                    opacity: past ? 0.55 : 1,
                    child: Row(
                      children: [
                        songCover(e.cover, size: 44, radius: 10),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                e.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: on ? cs.primary : cs.onSurface,
                                  fontWeight: on
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                              if (e.artist.isNotEmpty)
                                Text(
                                  e.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 24,
                          child: Center(
                            child: on
                                ? EqBars(playing: playing, color: cs.primary)
                                : Text(
                                    '${k + 1}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
