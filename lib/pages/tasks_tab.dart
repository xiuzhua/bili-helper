import 'package:flutter/material.dart';

import 'net_err.dart';
import '../api.dart';
import '../batch.dart';
import '../store.dart';
import '../ui.dart';
import '../widgets.dart';
import 'downloads_page.dart';
import 'plan_page.dart';
import 'login_warn.dart';
import '../desk_keys.dart';
import '../adapt.dart';
import '../plat.dart';

/// 「任务」页：批量点赞 / 投币 / 评论 / 下载的进度。
/// 下载好的任务：点一下打开，长按或点「⋮」可以分享 / 删除 / 复制位置
class TasksTab extends StatelessWidget {
  const TasksTab({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Batch.I,
      builder: (context, _) {
        final b = Batch.I;
        final jobs = b.jobs.reversed.toList(); // 新加的在上面
        final running = jobs.where((j) => j.state == JobState.running).toList();
        final waiting = jobs.where((j) => j.state == JobState.waiting).toList();
        final paused = jobs.where((j) => j.state == JobState.paused).toList();
        final ended = jobs.where((j) => j.finished).toList();
        // v1.3：等着的按真正的下载顺序排，排在上面的先下
        final shown = [...running, ...waiting, ...paused.reversed, ...ended];
        final dlWait = waiting.where((j) => j.kind.isDownload).length;
        final dlActive =
            dlWait + running.where((j) => j.kind.isDownload).length;
        final pad = MediaQuery.paddingOf(context);
        final gap = 16 + wideSide(context, 1080);
        // 窄屏大字放不下两个带字的按钮，只留图标，长按有说明
        final tight =
            MediaQuery.sizeOf(context).width /
                MediaQuery.textScalerOf(context).scale(1) <
            300;
        final head = <Widget>[
          if (dlActive > 0)
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 12, 2, 0),
              child: Text(
                '同时下 ${Store.I.dlConcurrency} 个 · 每个 ${Store.I.dlConns} 条连接'
                '${Plat.ios
                    ? ' · 切走一会儿会停，回来接着下'
                    : Store.I.dlNotify
                    ? Plat.desktop
                          ? ' · 缩到托盘也会继续'
                          : ' · 切到后台也会继续（看通知栏）'
                    : ''}',
                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
              ),
            ),
          if (b.actPaused)
            GlassCard(
              margin: const EdgeInsets.only(top: 10),
              color: cs.errorContainer,
              padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
              child: Row(
                children: [
                  Icon(Icons.pause_circle, color: cs.onErrorContainer),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '点赞 / 投币 / 评论被风控，已暂停\n下载不受影响。建议等十几分钟再继续',
                      style: TextStyle(
                        color: cs.onErrorContainer,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  FilledButton(onPressed: b.resume, child: const Text('继续')),
                ],
              ),
            ),
          const OfflineBar(margin: EdgeInsets.only(top: 12)),
          const LoginWarnBanner(margin: EdgeInsets.only(top: 12)),
          const SizedBox(height: 14),
          if (jobs.isNotEmpty)
            HDrag(
              child: SingleChildScrollView(
                clipBehavior: Clip.none,
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (paused.isNotEmpty)
                      _act(
                        context,
                        Icons.play_arrow_rounded,
                        '继续 ${paused.length} 个',
                        b.resumePaused,
                        main: true,
                      ),
                    if (dlActive > 0)
                      _act(
                        context,
                        Icons.pause_rounded,
                        '暂停下载',
                        b.pauseDownloads,
                      ),
                    if (dlWait > 1)
                      _act(
                        context,
                        Icons.sort_rounded,
                        '短的先下',
                        b.sortWaitingShortFirst,
                      ),
                    _act(
                      context,
                      Icons.stop_circle_outlined,
                      '全部取消',
                      b.pending == 0 ? null : b.cancelAll,
                    ),
                    _act(
                      context,
                      Icons.replay_rounded,
                      '重试失败',
                      b.count(JobState.failed) == 0 ? null : b.retryFailed,
                    ),
                    _act(
                      context,
                      Icons.restart_alt_rounded,
                      '失败的全部重下',
                      b.jobs.any(
                            (j) =>
                                j.kind.isDownload && j.state == JobState.failed,
                          )
                          ? b.redownloadFailed
                          : null,
                    ),
                    _act(
                      context,
                      Icons.cleaning_services_outlined,
                      '清除已结束',
                      ended.isNotEmpty ? b.clearFinished : null,
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 4),
        ];
        // 分组标题插在任务中间
        final rows = <Object>[
          for (final (t, l) in [
            ('正在做', running),
            ('排队中', waiting),
            ('暂停的', paused.reversed.toList()),
            ('做完的', ended),
          ])
            if (l.isNotEmpty) ...[(t, l.length), ...l],
        ];
        Widget inset(Widget w) => Padding(
          padding: EdgeInsets.symmetric(horizontal: gap),
          child: w,
        );
        final top = _top(context, b, jobs, ended.length, tight);
        final end = pad.bottom + 16;
        if (shown.isEmpty) {
          return ListView(
            padding: EdgeInsets.only(bottom: end),
            children: [
              top,
              for (final w in head) inset(w),
              const SizedBox(height: 36),
              inset(
                const MzEmpty(
                  title: '没有任务',
                  sub: '去「UP 主」或「发现」页多选视频，\n点下载就会排到这里',
                  icon: Icons.inbox_rounded,
                  sticker: 'sleep',
                ),
              ),
            ],
          );
        }
        final order = {for (final (i, j) in waiting.indexed) j: i + 1};
        return ListView.builder(
          padding: EdgeInsets.only(bottom: end),
          itemCount: 1 + head.length + rows.length,
          itemBuilder: (_, i) {
            if (i == 0) return top;
            if (i <= head.length) return inset(head[i - 1]);
            final r = rows[i - head.length - 1];
            if (r is (String, int)) {
              return inset(
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 16, 2, 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(r.$1, style: Ty.section(context)),
                      const SizedBox(width: 7),
                      Text(
                        '${r.$2}',
                        style: Ty.num(17, color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              );
            }
            final j = r as Job;
            return inset(_JobTile(j, order: order[j] ?? 0));
          },
        );
      },
    );
  }

  /// 页头：整个队列做到哪了。大数字是总进度，那只猫沿着色块的下沿往前够鱼
  Widget _top(
    BuildContext context,
    Batch b,
    List<Job> jobs,
    int ended,
    bool tight,
  ) {
    final hue = context.mz.down;
    final on = headTone(context, hue).on;
    final gap = 16 + wideSide(context, 1080);
    final part = jobs
        .where((j) => !j.finished)
        .fold<double>(0, (a, j) => a + j.progress.clamp(0, 1));
    final v = jobs.isEmpty ? 0.0 : (ended + part) / jobs.length;
    final bad = b.count(JobState.failed);
    final mood = b.count(JobState.running) + b.count(JobState.waiting) > 0
        ? CatMood.run
        : b.count(JobState.paused) > 0
        ? CatMood.rest
        : bad > 0
        ? CatMood.fail
        : CatMood.done;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MzHead(
          hue: hue,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MzTopBar(
                fg: on,
                actions: [
                  GlassButton(
                    icon: Icons.event_note_outlined,
                    label: tight ? null : '明天预告',
                    tooltip: '明天预告',
                    fg: on,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const PlanPage()),
                    ),
                  ),
                  GlassButton(
                    icon: Icons.folder_special_outlined,
                    label: tight ? null : '已下载 ${Store.I.dlHistory.length}',
                    tooltip: '已下载',
                    fg: on,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const DownloadsPage()),
                    ),
                  ),
                ],
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  gap + 4,
                  8,
                  gap + 2,
                  jobs.isEmpty ? 22 : 2,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '任务',
                            maxLines: 1,
                            style: Ty.hero(context, color: on),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            b.pending > 0 ? '还有 ${b.pending} 个没做完' : '队列空闲',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: on.withValues(alpha: 0.8),
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                      ),
                    ),
                    if (jobs.isNotEmpty)
                      capText(
                        RollingNum(
                          (v * 100).floor(),
                          suffix: '%',
                          size: MediaQuery.sizeOf(context).width < 340
                              ? 56
                              : 72,
                          color: on,
                        ),
                      ),
                  ],
                ),
              ),
              if (jobs.isNotEmpty)
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: gap),
                  child: LongCat(
                    v,
                    mood: mood,
                    height: 50,
                    track: Colors.transparent,
                  ),
                ),
            ],
          ),
        ),
        if (jobs.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(gap, 14, gap, 0),
            child: _counts(context, b),
          ),
      ],
    );
  }

  /// 六个数一排。没有的灰掉，有失败才会亮红
  Widget _counts(BuildContext context, Batch b) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    return capText(
      max: 1.2,
      Row(
        children: [
          for (final (t, n, c) in [
            ('进行中', b.count(JobState.running), z.find.base),
            ('等待', b.count(JobState.waiting), cs.onSurface),
            ('暂停', b.count(JobState.paused), z.ai.base),
            ('完成', b.count(JobState.done), z.down.base),
            ('跳过', b.count(JobState.skipped), cs.onSurface),
            ('失败', b.count(JobState.failed), cs.error),
          ])
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  children: [
                    Text(
                      '$n',
                      style: Ty.num(26, color: n == 0 ? cs.outline : c),
                    ),
                    Text(t, style: Ty.sub(context)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _act(
    BuildContext context,
    IconData i,
    String t,
    VoidCallback? f, {
    bool main = false,
  }) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: main
        ? FilledButton.icon(
            icon: Icon(i, size: 18),
            label: Text(t),
            onPressed: f,
          )
        : GlassButton(icon: i, label: t, onTap: f, onDark: false),
  );
}

class _JobTile extends StatelessWidget {
  final Job j;

  /// 排第几个（排队中的才有）
  final int order;
  const _JobTile(this.j, {this.order = 0});

  void _menu(BuildContext context) {
    fileSheet(
      context,
      title: j.v.title,
      paths: List.of(j.files),
      onDeleted: () => Batch.I.filesDeleted(j),
    );
  }

  void _tap(BuildContext context) {
    if (j.files.length == 1) {
      openFile(context, j.files.first);
    } else {
      _menu(context); // 多 P：让用户挑打开哪个
    }
  }

  @override
  Widget build(BuildContext context) =>
      j.kind.isDownload &&
          (j.state == JobState.running || j.state == JobState.paused)
      ? _big(context)
      : _row(context);

  /// 小字：类型 · 清晰度 · UP · 现在在干嘛
  Widget _meta(BuildContext context, {int lines = 2}) {
    final cs = Theme.of(context).colorScheme;
    final isFace = j.kind == JobKind.face;
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(kindIcon(j.kind), size: 14, color: cs.outline),
            ),
          ),
          TextSpan(
            text: [
              j.kind.label,
              // v1.5：一次挑了好几个清晰度 / 格式时标出来
              if (j.qn > 0) qnLabel(j.qn),
              if (j.afmt.isNotEmpty) j.afmt.toUpperCase(),
              if (j.v.cids.isNotEmpty) '挑了 ${j.v.cids.length} 个分P',
              if (!isFace && j.v.upName.isNotEmpty) j.v.upName,
              if (j.msg.isNotEmpty) j.msg,
            ].join(' · '),
          ),
        ],
      ),
      maxLines: lines,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, height: 1.4, color: cs.onSurfaceVariant),
    );
  }

  /// 正在下（或停在半路）：封面斜切一刀，下面是百分比和那只猫
  Widget _big(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    final rest = j.state == JobState.paused;
    final pct = (j.progress * 100).round();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: MzCard(
        padding: EdgeInsets.zero,
        radius: 20,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 82),
                    child: SizedBox(
                      width: 142,
                      child: SlantEdge(
                        color: z.card,
                        child: _pic(context, fade: rest),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 11, 14, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            j.v.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              height: 1.32,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          _meta(context),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 6, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  capText(
                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 62),
                      child: Text(
                        j.progress > 0 || rest ? '$pct%' : '准备',
                        maxLines: 1,
                        style: Ty.num(
                          33,
                          color: rest ? cs.onSurfaceVariant : cs.onSurface,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: LongCat(
                        j.progress,
                        height: 36,
                        mood: rest ? CatMood.rest : CatMood.run,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _mini(
                    rest ? Icons.play_arrow_rounded : Icons.pause_rounded,
                    rest ? '继续' : '暂停',
                    cs.onSurface,
                    () => Batch.I.togglePause(j),
                  ),
                  _mini(
                    Icons.close_rounded,
                    '取消',
                    cs.onSurfaceVariant,
                    () => Batch.I.cancelJob(j),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pic(BuildContext context, {bool fade = false}) {
    final url = httpsImg(j.v.cover, '320w_200h_1c');
    final z = context.mz;
    final blank = ColoredBox(color: z.sunk);
    return url.isEmpty
        ? blank
        : Image.network(
            url,
            fit: BoxFit.cover,
            cacheWidth: 320,
            gaplessPlayback: true,
            opacity: fade ? const AlwaysStoppedAnimation(0.5) : null,
            errorBuilder: (_, _, _) => blank,
          );
  }

  /// 排队的、做完的、点赞投币评论：不要卡片，直接躺在页面上
  Widget _row(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final z = context.mz;
    final (word, color) = switch (j.state) {
      JobState.waiting => ('等待', cs.onSurfaceVariant),
      JobState.running => ('进行中', z.find.base),
      JobState.done => ('完成', z.down.base),
      JobState.skipped => ('跳过', cs.onSurfaceVariant),
      JobState.failed => ('失败', cs.error),
      JobState.paused => ('暂停', z.ai.base),
    };
    final isFace = j.kind == JobKind.face;
    final hasFiles = j.finished && j.files.isNotEmpty;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: hasFiles ? () => _tap(context) : null,
      onLongPress: hasFiles ? () => _menu(context) : null,
      onSecondaryTap: hasFiles ? () => _menu(context) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            // 排队的把次序写大：从上往下就是下载顺序
            if (order > 0)
              capText(
                SizedBox(
                  width: 34,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text('$order', style: Ty.num(30, color: cs.outline)),
                  ),
                ),
              ),
            isFace
                ? SizedBox(
                    width: 88,
                    height: 55,
                    child: Center(child: Avatar(j.v.cover, r: 24)),
                  )
                : Cover(j.v, w: 88, radius: 11),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    j.v.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.32,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 3),
                  if (j.state != JobState.waiting)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(word, style: Ty.title(context, 13, color: color)),
                        const SizedBox(width: 7),
                        Expanded(child: _meta(context, lines: 3)),
                      ],
                    )
                  else
                    // 三个按钮放在字下面这一排，标题才有地方
                    Row(
                      children: [
                        Expanded(child: _meta(context)),
                        if (j.kind.isDownload) ...[
                          // v1.3：插到最前
                          _mini(
                            Icons.vertical_align_top_rounded,
                            '插到最前',
                            cs.onSurface,
                            () => Batch.I.moveFront(j),
                          ),
                          _mini(
                            Icons.pause_rounded,
                            '暂停',
                            cs.onSurface,
                            () => Batch.I.togglePause(j),
                          ),
                        ],
                        _mini(
                          Icons.close_rounded,
                          '取消',
                          cs.onSurfaceVariant,
                          () => Batch.I.cancelJob(j),
                        ),
                      ],
                    ),
                  if (hasFiles)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        j.files.length == 1
                            ? Plat.words('点一下打开 · 长按分享 / 删除')
                            : '${j.files.length} 个文件 · 点一下选择',
                        style: TextStyle(fontSize: 11.5, color: cs.primary),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            if (!j.finished && j.state != JobState.waiting)
              _mini(
                Icons.close_rounded,
                '取消',
                cs.onSurfaceVariant,
                () => Batch.I.cancelJob(j),
              )
            else if (j.finished) ...[
              // v1.4.0：失败的下载可以删掉半成品从头重下（坏文件导致合并失败时有用）
              if (j.kind.isDownload && j.state == JobState.failed)
                _mini(
                  Icons.restart_alt_rounded,
                  '删掉重下',
                  cs.onSurface,
                  () => Batch.I.redownload(j),
                ),
              if (hasFiles)
                _mini(
                  Icons.more_horiz_rounded,
                  '更多',
                  cs.onSurfaceVariant,
                  () => _menu(context),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _mini(IconData i, String tip, Color c, VoidCallback f) => IconButton(
    tooltip: tip,
    // v1.3：一行最多放 3 个按钮，收窄一点
    style: IconButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(34, 40),
      fixedSize: const Size(34, 40),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: Icon(i, size: 22, color: c),
    onPressed: f,
  );
}
