// ignore_for_file: avoid_print
// 成長の分布：ドラフトと同じ作り方の新人（高校・大学・社会人）を、毎年レギュラーとして育て（試合・練習・衰え）、
//  年齢ごとの打撃（ミート・パワーの平均）・投球（球威・制球の平均）の分布を成長率ごとに見る。
//  目標：1軍のレギュラーの平均 65〜70、85以上は各球団1〜2人、90以上はリーグに数人（80前後に固まらない）
//  環境変数：CURVE（必要経験値の曲線の倍率）・EXP（入る経験値の倍率）・N（人数）
import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/engine/draft_engine.dart';
import 'package:npb_pennant_app/engine/growth_engine.dart';
import 'package:npb_pennant_app/models/player.dart';

void year(Player p, Random r, {double level = 1.0}) {
  final games = p.isPitcher ? 25 : 130;
  for (var g = 0; g < games; g++) {
    GrowthEngine.gameExp(p, level, innings: p.isPitcher ? 6.0 : 0);
  }
  final ph = GrowthEngine.phaseOf(p);
  // 練習：1年 約330日 × 10（オフ・キャンプの倍率は平均 1 とみる）
  for (var d = 0; d < 33; d++) {
    final menu = GrowthEngine.autoPractice(p);
    final ts = GrowthEngine.practiceTargets(p, menu: menu);
    for (final s in ts) {
      GrowthEngine.addExp(p, s, GrowthEngine.practiceExpBase * 10 * p.growthRate * GrowthEngine.phaseMult(p, s, ph) * GrowthEngine.practiceMult(p, menu: menu) * s.weight);
    }
    final groups = {for (final s in ts) if (s.group != 'body' && !s.key.startsWith('pitch:')) s.group};
    for (final s in GrowthEngine.statsOf(p)) {
      if (!groups.contains(s.group) || ts.any((x) => x.key == s.key) || s.key == 'velocity' || s.key == 'trajectoryVal') continue;
      GrowthEngine.addExp(p, s, GrowthEngine.practiceExpBase * 10 * p.growthRate * GrowthEngine.phaseMult(p, s, ph) * GrowthEngine.practiceSpill);
    }
  }
  GrowthEngine.decline(p, ph, r);
}

double lv(Player p) => p.isPitcher ? (p.pitchPower + p.control) / 2 : (p.contact + p.power) / 2;

String pct(List<double> l) {
  if (l.isEmpty) return '-';
  l.sort();
  double q(double f) => l[((l.length - 1) * f).round()];
  return '平均${(l.reduce((a, b) => a + b) / l.length).toStringAsFixed(1)} 10%${q(.1).toStringAsFixed(0)} 中央${q(.5).toStringAsFixed(0)} 90%${q(.9).toStringAsFixed(0)} 最高${l.last.toStringAsFixed(0)} 85以上${(l.where((x) => x >= 85).length * 100 / l.length).toStringAsFixed(0)}% 90以上${(l.where((x) => x >= 90).length * 100 / l.length).toStringAsFixed(0)}%';
}

void main() {
  test('growth dist', () {
    final env = Platform.environment;
    if (env['CURVE'] != null) GrowthEngine.curveScale = double.parse(env['CURVE']!);
    if (env['EXP'] != null) GrowthEngine.expScale = double.parse(env['EXP']!);
    final n = int.parse(env['N'] ?? '300');
    final r = Random(11);
    final players = <Player>[];
    for (final (cat, share) in [('高校', 0.45), ('大学', 0.35), ('社会人', 0.2)]) {
      for (var i = 0; i < n * share; i++) {
        final tier = r.nextDouble() < 0.12 ? 2 : (r.nextDouble() < 0.3 ? 1 : 0);
        players.add(DraftEngine.makeAmateur(r, 2030, 'G${cat}_$i', cat, tier: tier).player);
      }
    }
    for (final pit in [false, true]) {
      final ps = players.where((p) => p.isPitcher == pit).toList();
      print('\n■ ${pit ? '投手（球威・制球の平均）' : '野手（ミート・パワーの平均）'} ${ps.length}人');
      print('入団時 ${pct([for (final p in ps) lv(p)])}');
      final snap = <int, List<(double, double)>>{}; // 年齢 → (成長率, 値)
      for (final p0 in ps) {
        final p = Player.fromJson(p0.toJson())..exp.clear();
        final rr = Random(p.id.hashCode);
        for (var age = p.age; age < 36; age++) {
          year(p, rr);
          p.age++;
          snap.putIfAbsent(p.age, () => []).add((p.growthRate, lv(p)));
        }
      }
      for (final age in [22, 25, 28, 31, 34]) {
        final l = snap[age] ?? [];
        print('$age歳 全体 ${pct([for (final x in l) x.$2])}');
        for (final (lo, hi) in [(0.0, 0.9), (0.9, 1.3), (1.3, 1.8), (1.8, 2.4), (2.4, 9.0)]) {
          final g = [for (final x in l) if (x.$1 >= lo && x.$1 < hi) x.$2];
          if (g.isNotEmpty) print('   成長率${lo.toStringAsFixed(1)}〜${hi.toStringAsFixed(1)} ${g.length}人 ${pct(g)}');
        }
      }
    }
  });
}
