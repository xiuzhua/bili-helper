// v1.3：「每天几点 / 每周几几点」定时巡检。
// 安卓不让普通 App 在后台常驻，所以只在 App 开着时到点跑；到点时没开着，
// 当天之后第一次打开 App 会补跑一次。电脑版、iPhone 版不带巡检，到点也不跑。
import 'store.dart';

class PatrolSchedule {
  /// 一天里的第几分钟；-1 = 关
  final int at;

  /// 周一～周日的位（bit0 = 周一）；0 = 每天
  final int days;
  const PatrolSchedule(this.at, this.days);

  bool get on => at >= 0 && at < 1440;

  static PatrolSchedule load() => PatrolSchedule(
    Store.I.integer('pollAt', -1),
    Store.I.integer('pollDays', 0),
  );
  Future<void> save() async {
    await Store.I.setInteger('pollAt', at);
    await Store.I.setInteger('pollDays', days);
  }

  bool dayOk(DateTime t) => days == 0 || (days >> (t.weekday - 1)) & 1 == 1;

  /// 现在该不该跑：今天是选中的日子、已过点、今天还没按计划跑过
  bool due(DateTime now, String lastDay) {
    if (!on || !dayOk(now)) return false;
    if (now.hour * 60 + now.minute < at) return false;
    return lastDay != dayKey(now);
  }

  static String dayKey(DateTime t) => '${t.year}-${t.month}-${t.day}';

  static const names = ['一', '二', '三', '四', '五', '六', '日'];

  String label() {
    if (!on) return '关';
    final hm =
        '${(at ~/ 60).toString().padLeft(2, '0')}:${(at % 60).toString().padLeft(2, '0')}';
    if (days == 0 || days == 0x7f) return '每天 $hm';
    if (days == 0x1f) return '工作日 $hm';
    if (days == 0x60) return '周末 $hm';
    return '每周${[for (var i = 0; i < 7; i++)
      if ((days >> i) & 1 == 1) names[i]].join('、')} $hm';
  }
}
