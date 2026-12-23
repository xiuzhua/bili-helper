// v1.7.3：复习间隔。错题和单词共用：答对了隔得越来越久，答错了第二天再来，按每道题自己的情况算。
// 算法用 dart-fsrs（MIT，https://github.com/open-spaced-repetition/dart-fsrs），这里只按「天」排，不排几分钟后。
import 'package:fsrs/fsrs.dart' as fsrs;

/// 算出来的结果：[stab] 记得多牢（天）、[diff] 多难（1～10）、[days] 隔几天再来
typedef SpacedNext = ({double stab, double diff, int days});

class Spaced {
  Spaced._();

  /// 最久隔半年，再久就过了高考了
  static const maxDays = 180;

  /// 老数据没有难度，按「第一次就答对」的初始难度算
  static const oldDiff = 4.88;

  static final _sch = fsrs.Scheduler(
    learningSteps: const [],
    relearningSteps: const [],
    maximumInterval: maxDays,
    enableFuzzing: false,
  );

  /// 只看日历上的哪天，不看几点（FSRS 要 UTC 时间）
  static DateTime _day(DateTime t) => DateTime.utc(t.year, t.month, t.day);

  /// 答了一次以后怎么排。[stab] 为 0 或没有 [last] = 第一次答
  static SpacedNext next({
    double stab = 0,
    double diff = 0,
    DateTime? last,
    required DateTime now,
    required bool ok,
  }) {
    final today = _day(now);
    final card = stab <= 0 || last == null
        ? fsrs.Card(cardId: 1, due: today)
        : fsrs.Card(
            cardId: 1,
            state: fsrs.State.review,
            stability: stab,
            difficulty: diff > 0 ? diff : oldDiff,
            due: today,
            lastReview: _day(last),
          );
    final c = _sch
        .reviewCard(
          card,
          ok ? fsrs.Rating.good : fsrs.Rating.again,
          reviewDateTime: today,
        )
        .card;
    return (
      stab: c.stability ?? 1,
      diff: c.difficulty ?? oldDiff,
      days: ok ? c.due.difference(today).inDays.clamp(1, maxDays) : 1,
    );
  }
}
