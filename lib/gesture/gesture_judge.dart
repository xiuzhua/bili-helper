// 看到的手势要不要真的去做。
// 手从镜头前晃过、挠个头、去拿手机，都会有一两帧长得像某个手势，照单全收就乱切歌了。
// 所以要：比得清楚、停住不动、撑够时间；做完一次要把手放下（或换个手势）才认下一次。
import 'dart:math' as math;

import 'hand_net.dart' show Sign;

/// 手势能做的事
enum GestureAct {
  pause('暂停'),
  play('继续放'),
  next('下一首'),
  louder('大声点'),
  softer('小声点');

  const GestureAct(this.label);
  final String label;

  static GestureAct? of(Sign s) => switch (s) {
    Sign.palm => pause,
    Sign.fist => play,
    Sign.victory => next,
    Sign.up => louder,
    Sign.down => softer,
    _ => null,
  };
}

/// 判断要用到的一眼：什么手势、多大把握、手在哪、手多大（位置和大小同一个单位）
class Glance {
  final Sign sign;
  final double score, sure, x, y, size;
  const Glance(this.sign, this.score, this.sure, this.x, this.y, this.size);
}

class GestureJudge {
  /// 把握不到这么多的不算
  static const minScore = .6, minSure = .6;

  /// 手挪开超过自己大小的这么多倍，就是在动，从头算
  static const still = .45;

  /// 中间断了这么久以内还算没断（手机慢、有一帧糊了）
  static const gap = 420;

  /// 换了手势要看到它撑过这么久才信
  static const glitch = 220;

  /// 至少要看清这么多眼：只看见一两眼的，撑得再久也不算
  static const looks = 4;

  /// 要停住多久（毫秒）。切歌最怕误碰，久一点
  static int holdOf(GestureAct a) => switch (a) {
    GestureAct.next => 850,
    GestureAct.pause || GestureAct.play => 650,
    _ => 550,
  };

  /// 大拇指一直竖着：隔这么久再调一格
  static const repeat = 500;

  /// 举一次最多加这么多格，还要就放下再举。万一认错了，也不会一路冲到最响
  static const most = 5;

  /// 手放下多久以后，同一个手势能再认一次
  static const rest = 600;

  Sign _sign = Sign.none;
  int _from = 0, _last = 0, _seen = 0;
  double _x = 0, _y = 0;

  /// 刚做过的，手还没放下
  Sign _spent = Sign.none;
  int _spentSeen = 0;
  int _nextRepeat = 0, _steps = 0;

  /// 正在比的手势撑到几成了，0~1。界面上的圈靠它
  double progress = 0;
  Sign get sign => _sign;

  void reset() {
    _sign = _spent = Sign.none;
    _seen = 0;
    progress = 0;
  }

  /// [ms] 只增不减的时间；[g] 这一眼看到的，没手给 null。要做事了就返回
  GestureAct? feed(int ms, Glance? g) {
    final clear =
        g != null &&
        GestureAct.of(g.sign) != null &&
        g.score >= minScore &&
        g.sure >= minSure;
    if (_spent != Sign.none) {
      if (clear && g.sign == _spent) {
        _spentSeen = ms;
      } else if (ms - _spentSeen >= rest) {
        // 只看够不够久没见着它：夹在中间的一帧认错，不算放下过
        _spent = Sign.none;
      }
    }
    if (!clear) {
      if (_sign != Sign.none && ms - _last > gap) _drop();
      return null;
    }
    final act = GestureAct.of(g.sign)!;
    // 比得好好的，中间蹦出一眼别的：先不理它。真换了手势，过一会儿它还在
    if (g.sign != _sign && _seen > 1 && ms - _last <= glitch) return null;
    if (g.sign != _sign || ms - _last > gap) {
      _begin(ms, g);
      return null;
    }
    final d = math.sqrt((g.x - _x) * (g.x - _x) + (g.y - _y) * (g.y - _y));
    if (d > still * math.max(g.size, .02)) {
      _begin(ms, g);
      return null;
    }
    _last = ms;
    _seen++;
    if (_spent == g.sign) {
      progress = 1;
      // 音量可以一直竖着一直调，别的做一次就够了
      if (act != GestureAct.louder && act != GestureAct.softer) return null;
      if (ms < _nextRepeat) return null;
      if (act == GestureAct.louder && _steps >= most) return null;
      _nextRepeat = ms + repeat;
      _steps++;
      return act;
    }
    final need = holdOf(act);
    progress = math.min(1, math.min((ms - _from) / need, _seen / looks));
    if (progress < 1) return null;
    _spent = g.sign;
    _spentSeen = ms;
    _nextRepeat = ms + repeat;
    _steps = 1;
    return act;
  }

  void _begin(int ms, Glance g) {
    _sign = g.sign;
    _from = _last = ms;
    _seen = 1;
    _x = g.x;
    _y = g.y;
    progress = _spent == g.sign ? 1 : 0;
  }

  void _drop() {
    _sign = Sign.none;
    _seen = 0;
    progress = 0;
  }
}
