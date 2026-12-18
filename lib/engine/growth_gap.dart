import '../models/player.dart';
import 'growth_engine.dart';

/// 成長の新旧の差の上乗せ（v1.0.4.test。ユーザーの指定で、S25 の dev 版のスロット1に1度だけ）
///
/// 以前の版（main）は成長が速く、選手は低い能力で入って大きく伸びる前提だった。v1.0.4.test は成長をゆるめた
/// （`GrowthEngine.rateLevel` など）ので、以前の版で作った選手はこのままでは伸びきらない。
/// その差を、全盛期に入るまでの年数ぶん、いま前もって足す。
///
/// 1年あたりの差（能力1つあたり）＝ 成長率（才能×意欲）× その年の成長フェーズの値。
///  同じ選手を両方の版で1シーズン育てて測った（`tool/balance/zz_growth_gap_test.dart`。キャンプ・コーチの倍率は入れていない）：
///  野手 育成期 1.41・成長期 1.49、投手 1.33・1.58。球速は 0.25km。100×100（成長率 3.0）の選手で 約3.1 → 約0.6。
/// 全盛期より前の年ごとに足し合わせ、全部の能力に同じだけ足す。そのあと、45 より低い能力を 45 にする。
class GrowthGap {
  static const batPerRate = {GrowthPhase.developing: 1.41, GrowthPhase.rising: 1.49};
  static const pitPerRate = {GrowthPhase.developing: 1.33, GrowthPhase.rising: 1.58};
  static const veloPerRate = 0.25;
  static const floor = 45;

  /// 体の能力・弾道は足さない（弾道はパワーから決まる・体力と回復力は単位が違う）
  static bool _skip(GrowthStat s) => const {'maxEnergy', 'recovery', 'trajectoryVal', 'velocity'}.contains(s.key);

  /// 全盛期までの差の合計：（能力1つあたり, 球速km）
  static (double, double) amount(Player p) {
    var a = 0.0, v = 0.0;
    for (var age = p.age; age < p.age + 30; age++) {
      final ph = GrowthEngine.phaseOf(p, age: age);
      final k = (p.isPitcher ? pitPerRate : batPerRate)[ph];
      if (k == null) break; // 全盛期から先は足さない
      a += k * p.growthRate;
      if (p.isPitcher || p.twoWay) v += veloPerRate * p.growthRate;
    }
    return (a, v);
  }

  /// 上乗せと底上げ。変えた能力の合計を返す
  static int apply(Player p) {
    final (a, v) = amount(p);
    final add = a.round(), addV = v.round();
    final main = GrowthEngine.fieldStatOf(p);
    var changed = 0;
    for (final s in GrowthEngine.allStatsOf(p)) {
      if (_skip(s)) continue;
      final isField = s.key.startsWith('field');
      final before = s.get(p);
      if (isField && before <= 1) continue; // 守れない位置は、そのまま
      var x = before + add;
      final floorThis = !isField || (main != null && s.key == main.key);
      if (floorThis && !s.key.endsWith(':break') && x < floor) x = floor;
      x = x.clamp(s.min, s.max);
      if (x != before) {
        s.set(p, x);
        if (p.yearStart.containsKey(s.key)) p.yearStart[s.key] = (p.yearStart[s.key]! + (x - before)).clamp(s.min, s.max); // 今年の伸びに見えないように
        changed += (x - before).abs();
      }
    }
    if (addV > 0 && (p.isPitcher || p.twoWay)) {
      final s = GrowthEngine.allStatsOf(p).where((s) => s.key == 'velocity').firstOrNull;
      if (s != null) {
        final before = s.get(p), x = (before + addV).clamp(s.min, s.max);
        s.set(p, x);
        if (p.yearStart.containsKey('velocity')) p.yearStart['velocity'] = p.yearStart['velocity']! + (x - before);
        changed += x - before;
      }
    }
    return changed;
  }
}
