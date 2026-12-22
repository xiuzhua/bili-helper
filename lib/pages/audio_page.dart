import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../media.dart';
import '../song_meta.dart';
import '../ui.dart';
import 'lyrics_view.dart';
import 'music_page.dart';
import 'sleep_sheet.dart';
import '../catfood.dart';
import '../adapt.dart';

/// 打开「正在听」页
void openAudioPage(BuildContext context) => Navigator.push(
  context,
  MaterialPageRoute(builder: (_) => const AudioPage()),
);

/// v1.2.0：App 内听音频（只听不看）。切到后台 / 锁屏继续放，通知栏可以暂停、切歌
class AudioPage extends StatelessWidget {
  const AudioPage({super.key});

  @override
  Widget build(BuildContext context) {
    final hub = AudioHub.I;
    final p = hub.player;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('正在听'), actions: const [SleepButton()]),
      body: StreamBuilder<int?>(
        stream: p.currentIndexStream,
        builder: (context, _) {
          final cur = hub.current;
          return ListView(
            padding: padSafe(context, const EdgeInsets.fromLTRB(20, 8, 20, 24)),
            children: [
              LimitedAspect(
                aspectRatio: 16 / 10,
                maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: cur == null || cur.cover.isEmpty
                      ? Container(
                          color: cs.surfaceContainerHighest,
                          child: CatFood.on
                              ? const Center(
                                  child: CatSticker('audio', size: 150),
                                )
                              : Icon(
                                  Icons.headphones_rounded,
                                  size: 72,
                                  color: cs.onSurfaceVariant,
                                ),
                        )
                      : _bigCover(cur.cover, cs),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                cur?.title ?? '没有在放',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: serifStyle(19, color: cs.onSurface),
              ),
              if ((cur?.artist ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    cur!.artist,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                ),
              if (cur != null) ...[
                NowPlayingActions(cur, key: ValueKey(cur.id)),
                LyricsView(entry: cur, player: p),
              ],
              const SizedBox(height: 12),
              StreamBuilder<Duration>(
                stream: p.positionStream,
                builder: (context, snap) {
                  final pos = snap.data ?? Duration.zero;
                  final dur = p.duration ?? Duration.zero;
                  final max = dur.inMilliseconds.toDouble();
                  return Column(
                    children: [
                      Slider(
                        value: max <= 0
                            ? 0
                            : pos.inMilliseconds.clamp(0, max).toDouble(),
                        max: max <= 0 ? 1 : max,
                        onChanged: max <= 0
                            ? null
                            : (v) => p.seek(Duration(milliseconds: v.round())),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [Text(clock(pos)), Text(clock(dur))],
                      ),
                    ],
                  );
                },
              ),
              StreamBuilder<PlayerState>(
                stream: p.playerStateStream,
                builder: (context, snap) {
                  final st = snap.data;
                  final playing = st?.playing ?? false;
                  final busy =
                      st?.processingState == ProcessingState.loading ||
                      st?.processingState == ProcessingState.buffering;
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: '后退 15 秒',
                        icon: const Icon(Icons.replay_10_rounded),
                        onPressed: () =>
                            p.seek(p.position - const Duration(seconds: 15)),
                      ),
                      IconButton(
                        tooltip: '上一个',
                        icon: const Icon(Icons.skip_previous_rounded),
                        onPressed: p.hasPrevious ? p.seekToPrevious : null,
                      ),
                      const SizedBox(width: 6),
                      busy
                          ? const SizedBox(
                              width: 64,
                              height: 64,
                              child: Padding(
                                padding: EdgeInsets.all(16),
                                child: CircularProgressIndicator(),
                              ),
                            )
                          : IconButton.filled(
                              iconSize: 40,
                              icon: Icon(
                                playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                              ),
                              onPressed: playing ? p.pause : p.play,
                            ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: '下一个',
                        icon: const Icon(Icons.skip_next_rounded),
                        onPressed: p.hasNext ? p.seekToNext : null,
                      ),
                      IconButton(
                        tooltip: '快进 30 秒',
                        icon: const Icon(Icons.forward_30_rounded),
                        onPressed: () =>
                            p.seek(p.position + const Duration(seconds: 30)),
                      ),
                    ],
                  );
                },
              ),
              StreamBuilder<double>(
                stream: p.speedStream,
                builder: (context, snap) {
                  final sp = snap.data ?? 1;
                  return Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    children: [
                      for (final x in const [0.75, 1.0, 1.25, 1.5, 2.0])
                        ChoiceChip(
                          label: Text('${x}x'),
                          selected: (sp - x).abs() < 0.01,
                          onSelected: (_) => p.setSpeed(x),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
              Text(
                AudioHub.backgroundReady
                    ? '切到后台或锁屏会接着放，通知栏里能暂停、切换。'
                    : '这台手机没开成后台播放，切走后可能会停。',
                textAlign: TextAlign.center,
                style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12),
              ),
              if (hub.queue.length > 1) ...[
                const SizedBox(height: 12),
                Text(
                  '播放列表（${hub.queue.length}）',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (var i = 0; i < hub.queue.length; i++)
                  ListTile(
                    dense: true,
                    selected: p.currentIndex == i,
                    leading: Text('${i + 1}'),
                    title: Text(
                      hub.queue[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => p.seek(Duration.zero, index: i),
                  ),
              ],
              const SizedBox(height: 12),
              TextButton.icon(
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text('停止并关掉通知'),
                onPressed: () async {
                  await hub.stop();
                  if (context.mounted) Navigator.pop(context);
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

/// v1.6：「正在听」的大封面。本机图片（下载时存的封面）直接读文件；网上的先用本机缓存
Widget _bigCover(String c, ColorScheme cs) {
  Widget empty() => Container(color: cs.surfaceContainerHighest);
  final local = c.startsWith('http') || c.startsWith('//')
      ? CoverCache.cachedSync(c)
      : c;
  if (local != null && local.isNotEmpty && File(local).existsSync()) {
    return Image.file(
      File(local),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => empty(),
    );
  }
  if (!c.startsWith('http') && !c.startsWith('//')) return empty();
  return Image.network(
    httpsUrl(c),
    fit: BoxFit.cover,
    errorBuilder: (_, _, _) => empty(),
  );
}
