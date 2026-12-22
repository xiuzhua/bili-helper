// v1.5：专注模式的页面。开着时主页换成这个：只有网课、学习笔记、单词卡、打卡；
// 推荐、热门、评论、UP 动态都先藏起来。提前结束要等几秒（防手滑）。
import 'dart:async';

import 'package:flutter/material.dart';

import '../ai_study.dart' show WrongBook;
import '../api.dart';
import '../gaokao.dart';
import '../lesson.dart';
import '../store.dart';
import '../study_focus.dart';
import '../ui.dart';
import '../widgets.dart';
import '../words.dart';
import 'ai_learn_pages.dart';
import 'courses_page.dart';
import 'gaokao_page.dart';
import 'lesson_page.dart';
import 'me_page.dart' show FolderPage;
import 'music_page.dart';
import 'notebook_page.dart';
import 'study_page.dart' show WrongBookPage, errText;
import 'study_plan_page.dart' show StudyPlanTile;
import 'words_page.dart';

/// 开始专注：选多久、提前结束要等几秒、藏哪些
Future<bool> showFocusStart(BuildContext context) async {
  final f = StudyFocus.I;
  var mins = Store.I.integer('focusLastPlan', 45);
  var lock = f.lockSec;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) {
        final cs = Theme.of(ctx).colorScheme;
        Widget chip(String t, bool on, VoidCallback tap) => ChoiceChip(
          label: Text(t),
          selected: on,
          onSelected: (_) => set(tap),
        );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('开始专注', style: serifStyle(22, color: cs.onSurface)),
                const SizedBox(height: 4),
                Text(
                  '主页只留网课和学习的东西，推荐、热门、评论、UP 动态先藏起来。',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 14),
                const Text('专注多久'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final m in const [25, 45, 60, 90])
                      chip('$m 分钟', mins == m, () => mins = m),
                    chip('不限时', mins == 0, () => mins = 0),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('没到点就想结束，要等几秒'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final s in StudyFocus.lockChoices)
                      chip(s == 0 ? '不用等' : '$s 秒', lock == s, () => lock = s),
                  ],
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('藏起推荐和热门'),
                  subtitle: const Text('「发现」页只留搜索'),
                  value: f.hideFeed,
                  onChanged: (v) async {
                    await f.setHide('focusHideFeed', v);
                    set(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('藏起评论区'),
                  value: f.hideComments,
                  onChanged: (v) async {
                    await f.setHide('focusHideComments', v);
                    set(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('藏起 UP 主和动态'),
                  value: f.hideUps,
                  onChanged: (v) async {
                    await f.setHide('focusHideUps', v);
                    set(() {});
                  },
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.center_focus_strong_rounded),
                    label: Text(mins == 0 ? '开始（不限时）' : '开始专注 $mins 分钟'),
                    onPressed: () => Navigator.pop(ctx, true),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
  if (ok != true) return false;
  await f.setLockSec(lock);
  await Store.I.setInteger('focusLastPlan', mins);
  await f.start(minutes: mins);
  return true;
}

/// 结束专注：没到点要等几秒
Future<bool> stopFocus(BuildContext context) async {
  final f = StudyFocus.I;
  if (!f.on) return true;
  if (f.needsWait) {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _WaitDialog(sec: f.lockSec),
    );
    if (ok != true) return false;
  }
  final mins = await f.stop();
  if (context.mounted) {
    toast(
      context,
      mins > 0 ? '这次专注了 ${StudyFocus.minText(mins)}，辛苦啦' : '专注结束了',
    );
  }
  return true;
}

class _WaitDialog extends StatefulWidget {
  final int sec;
  const _WaitDialog({required this.sec});
  @override
  State<_WaitDialog> createState() => _WaitDialogState();
}

class _WaitDialogState extends State<_WaitDialog> {
  late int left = widget.sec;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => left--);
      if (left <= 0) _t?.cancel();
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = StudyFocus.I.left;
    return AlertDialog(
      scrollable: true,
      title: const Text('现在就结束？'),
      content: Text(
        l == null
            ? '已经专注 ${StudyFocus.minText(StudyFocus.I.elapsed.inMinutes)} 了，要不要再坚持一下？'
            : '还剩 ${StudyFocus.clock(l)}，要不要再坚持一下？',
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('继续学'),
        ),
        TextButton(
          onPressed: left > 0 ? null : () => Navigator.pop(context, true),
          child: Text(left > 0 ? '结束（$left 秒）' : '结束'),
        ),
      ],
    );
  }
}

// =========================== 专注主页 ===========================

class FocusHome extends StatelessWidget {
  final int myMid;

  /// 去「发现」搜网课
  final VoidCallback onSearch;
  const FocusHome({super.key, required this.myMid, required this.onSearch});

  void _push(BuildContext context, Widget page) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: StudyFocus.I,
      builder: (context, _) => _body(context),
    );
  }

  Widget _body(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final f = StudyFocus.I;
    final l = f.left;
    final now = DateTime.now();
    final exam = Gaokao.next(now: now);
    final blocks = Gaokao.blocks;
    final done = Gaokao.doneOn(now);
    final wb = WordBook.I;
    final today = wb.todayNew();
    final graded = wb.gradedToday;
    final folders = f.folders;
    final lessons = Lessons.all().take(3).toList();
    Widget tile(
      IconData icon,
      String t,
      String sub,
      VoidCallback onTap, {
      Widget? trailing,
    }) => ListTile(
      leading: Icon(icon, color: cs.primary),
      title: Text(t),
      subtitle: sub.isEmpty
          ? null
          : Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: trailing ?? const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
    return ListView(
      padding: EdgeInsets.fromLTRB(
        14,
        8,
        14,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        // ---- 计时 ----
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.center_focus_strong_rounded, color: cs.primary),
                    const SizedBox(width: 8),
                    Text('专注中', style: serifStyle(20, color: cs.onSurface)),
                    const Spacer(),
                    Text(
                      '今天 ${StudyFocus.minText(f.todayMin)}',
                      style: TextStyle(
                        color: cs.onSurfaceVariant,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  l == null
                      ? '已经 ${StudyFocus.minText(f.elapsed.inMinutes)}'
                      : '还剩 ${StudyFocus.minText((l.inSeconds / 60).ceil())}',
                  style: serifStyle(30, color: cs.primary),
                ),
                if (l != null && f.plannedMin > 0) ...[
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      minHeight: 6,
                      value: 1 - l.inSeconds / (f.plannedMin * 60),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.search_rounded),
                        label: const Text('搜网课'),
                        onPressed: onSearch,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.stop_circle_outlined),
                        label: const Text('结束专注'),
                        onPressed: () => stopFocus(context),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        // ---- 打卡 + 单词 ----
        Card(
          child: Column(
            children: [
              tile(
                Icons.event_available_rounded,
                exam == null
                    ? '高考打卡'
                    : '距离${exam.name} ${Gaokao.daysLeft(exam, now: now)} 天',
                '今天打卡 ${blocks.where((b) => done.contains(b.id)).length} / ${blocks.length}',
                () => _push(context, const GaokaoPage()),
              ),
              const StudyPlanTile(), // v1.7：这周的学习计划
              tile(
                Icons.style_rounded,
                '每日单词卡',
                wb.todayDone
                    ? '今天的 ${today.length} 个背完了'
                    : '今天 ${today.where((c) => graded.contains(c.key)).length} / ${today.length}',
                () => _push(context, const WordsPage()),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        // ---- 网课 ----
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '我的网课',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TextButton.icon(
                icon: const Icon(Icons.playlist_add_check_rounded, size: 18),
                label: const Text('挑收藏夹'),
                onPressed: () =>
                    _push(context, PickCourseFoldersPage(myMid: myMid)),
              ),
            ],
          ),
        ),
        Card(
          child: Column(
            children: [
              tile(
                Icons.shopping_bag_outlined,
                '买过的课程',
                'B站 课堂里自己买的课',
                () => _push(
                  context,
                  Scaffold(
                    appBar: AppBar(title: const Text('买过的课程')),
                    body: const CoursesTab(),
                  ),
                ),
              ),
              for (final c in folders)
                tile(
                  c.isSeason
                      ? Icons.video_library_outlined
                      : Icons.folder_outlined,
                  c.title,
                  c.isSeason ? '合集' : '收藏夹',
                  () => _push(
                    context,
                    FolderPage(
                      folder: FavFolder(
                        id: c.id,
                        title: c.title,
                        isSeason: c.isSeason,
                      ),
                      myMid: myMid,
                    ),
                  ),
                ),
              // v1.5：收藏夹整理挑出来的网课
              if (StudyFocus.I.courseVids.isNotEmpty)
                tile(
                  Icons.auto_fix_high_rounded,
                  '整理出的网课',
                  StudyFocus.I.courseVids.entries
                      .map((e) => '${e.key} ${e.value.length}')
                      .join(' · '),
                  () => _push(context, const CourseVidsPage()),
                ),
              if (folders.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    '点右上角「挑收藏夹」，把放网课的收藏夹 / 合集放到这里。',
                    style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        // ---- v1.5：AI 学习工具 ----
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
          child: Text('AI 帮你学', style: Theme.of(context).textTheme.titleMedium),
        ),
        AiLearnCard(myMid: myMid),
        const SizedBox(height: 6),
        // ---- 笔记 ----
        Card(
          child: Column(
            children: [
              tile(
                Icons.task_alt_rounded,
                '网课笔记',
                lessons.isEmpty
                    ? '看完一节课会问你要不要出小结和小测'
                    : '最近：${lessons.first.title}',
                () => _push(context, const LessonsPage()),
              ),
              tile(
                Icons.school_outlined,
                '学习笔记本',
                '整个收藏夹一起学、按遗忘曲线复习',
                () => _push(context, const NotebooksPage()),
              ),
              tile(
                Icons.menu_book_outlined,
                '错题本',
                WrongBook.due().isEmpty
                    ? '小测做错的题，第二天推给你复习'
                    : '今天要复习 ${WrongBook.due().length} 道',
                () => _push(context, const WrongBookPage(today: true)),
              ),
              tile(
                Icons.headphones_rounded,
                '学习时听',
                '纯音乐、轻音乐',
                () => openMusic(context),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// =========================== 挑网课收藏夹 ===========================

class PickCourseFoldersPage extends StatefulWidget {
  final int myMid;
  const PickCourseFoldersPage({super.key, required this.myMid});
  @override
  State<PickCourseFoldersPage> createState() => _PickCourseFoldersPageState();
}

class _PickCourseFoldersPageState extends State<PickCourseFoldersPage> {
  List<FavFolder> _all = const [];
  late final Map<String, CourseFolder> _on = {
    for (final c in StudyFocus.I.folders) '${c.isSeason}${c.id}': c,
  };
  bool _loading = true;
  String _err = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final mine = await BiliApi.I.favFolders(widget.myMid);
      final (sub, _) = await BiliApi.I.collectedFolders(widget.myMid, 1);
      if (mounted) setState(() => _all = [...mine, ...sub]);
    } catch (e) {
      if (mounted) setState(() => _err = '拿不到收藏夹：${errText(e)}');
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    // 已经选了、但这次没拉到的也列出来，免得点了保存被删掉
    final have = {for (final f in _all) '${f.isSeason}${f.id}'};
    final extra = [
      for (final e in _on.entries)
        if (!have.contains(e.key))
          FavFolder(
            id: e.value.id,
            title: e.value.title,
            isSeason: e.value.isSeason,
          ),
    ];
    final list = [..._all, ...extra];
    return Scaffold(
      appBar: AppBar(
        title: const Text('哪些算网课'),
        actions: [
          TextButton(
            onPressed: () async {
              await StudyFocus.I.setFolders(_on.values.toList());
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('保存'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                if (_err.isNotEmpty)
                  Padding(padding: const EdgeInsets.all(16), child: Text(_err)),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text('勾上的收藏夹和合集会出现在专注主页的「我的网课」里。'),
                ),
                for (final f in list)
                  CheckboxListTile(
                    value: _on.containsKey('${f.isSeason}${f.id}'),
                    title: Text(f.title),
                    subtitle: Text(
                      [
                        f.isSeason ? '合集' : '收藏夹',
                        if (f.count > 0) '${f.count} 个',
                        if (f.upName.isNotEmpty) f.upName,
                      ].join(' · '),
                    ),
                    onChanged: (v) => setState(() {
                      final k = '${f.isSeason}${f.id}';
                      if (v == true) {
                        _on[k] = CourseFolder(
                          f.id,
                          f.title,
                          isSeason: f.isSeason,
                        );
                      } else {
                        _on.remove(k);
                      }
                    }),
                  ),
              ],
            ),
    );
  }
}
