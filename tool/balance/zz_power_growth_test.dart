// ignore_for_file: avoid_print
// 打者だけを速く回して、スタメンのパワーの分布が何年先にどこへ落ち着くかを見る（試合は計算しない）
//  今の12球団の野手から始め、毎年：レギュラー（守備位置ごとに上位12人＋指名打者12人）は1軍で130試合、控え・2軍は半分の経験値。練習・衰え・引退・ドラフトの新人。
//  環境変数：CASES（経験値の倍率/曲線のなだらかさ/骨格の効き/過渡期の衰え/衰退期の衰え をコンマ区切り）・YEARS・NEWN（1年の新人の野手数）
import 'dart:io';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/draft_engine.dart';
import 'package:npb_pennant_app/engine/growth_engine.dart';
import 'package:npb_pennant_app/engine/roster_engine.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void year(Player p, Random r, double level) {
  for (var g = 0; g < 130; g++) { GrowthEngine.gameExp(p, level); }
  final ph = GrowthEngine.phaseOf(p);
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
  p.age++;
}

String dist(List<int> l) {
  l.sort();
  int q(double f) => l[((l.length - 1) * f).round()];
  final m = l.reduce((a, b) => a + b) / l.length;
  final sd = sqrt(l.fold(0.0, (a, v) => a + (v - m) * (v - m)) / l.length);
  return '平均${m.toStringAsFixed(1)} ばらつき${sd.toStringAsFixed(1)} 中央${q(.5)} 上位10%${q(.9)} 最高${l.last} 80以上${l.where((v) => v >= 80).length} 85以上${l.where((v) => v >= 85).length} 90以上${l.where((v) => v >= 90).length}';
}

void main() {
  test('power growth', () async {
    final env = Platform.environment;
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    final init = [for (final t in a.teams.where((t) => t.league == 'CL' || t.league == 'PL')) for (final p in t.players) if (!p.isPitcher) p.toJson()];
    final newN = int.parse(env['NEWN'] ?? '40'), years = int.parse(env['YEARS'] ?? '20');
    for (final v in (env['CASES'] ?? '1/1.5/8/1/2.5').split(',')) {
      final [c, k, f, dt, dd] = v.split('/').map(double.parse).toList();
      GrowthEngine.powerCost = c;
      GrowthEngine.powerCurveScale = k;
      GrowthEngine.powerFrameK = f;
      GrowthEngine.powerDeclineT = dt;
      GrowthEngine.powerDeclineD = dd;
      print('■ 経験値×$c 曲線$k 骨格$f 衰え$dt/$dd');
      final r = Random(7);
      var pool = [for (final j in init) Player.fromJson(j)];
      for (var y = 0; y <= years; y++) {
        final reg = <Player>{};
        final by = List.of(pool)..sort((x, z) => z.ovr.compareTo(x.ovr));
        for (final pos in RosterEngine.posNames.take(8)) { reg.addAll(by.where((p) => p.mainPosition == pos).take(12)); }
        final bat = by.where((p) => !reg.contains(p)).toList()..sort((x, z) => (z.contact + z.power).compareTo(x.contact + x.power));
        reg.addAll(bat.take(12));
        if (y % 4 == 0 || y == 2) {
          print('${y.toString().padLeft(2)}年目 パワー ${dist([for (final p in reg) p.power])}');
          print('       ミート ${dist([for (final p in reg) p.contact])} 年齢${(reg.fold(0, (x, p) => x + p.age) / reg.length).toStringAsFixed(1)}');
        }
        for (final p in pool) { year(p, r, reg.contains(p) ? 1.0 : 0.5); }
        // 引退・戦力外：38歳以上と、人数が元を超えた分（力が低く年上から）
        pool.removeWhere((p) => p.age >= 38);
        for (var i = 0; i < newN; i++) {
          final cat = r.nextDouble() < .45 ? '高校' : r.nextDouble() < .64 ? '大学' : '社会人';
          final tier = r.nextDouble() < 0.17 ? 2 : (r.nextDouble() < 0.35 ? 1 : 0);
          Player p;
          do { p = DraftEngine.makeAmateur(r, 2030 + y, 'G${y}_$i', cat, tier: tier).player; } while (p.isPitcher);
          pool.add(p);
        }
        double keep(Player p) => p.ovr - max(0, p.age - 23) * 1.2;
        pool.sort((x, z) => keep(z).compareTo(keep(x)));
        if (pool.length > init.length) pool = pool.sublist(0, init.length);
      }
    }
    // 伸びしろの確認：パワー50で入団した高校生（18歳）を毎年レギュラーで使うと、骨格・成長率ごとに何歳でいくつになるか
    for (final fr in [-1.0, 0.0, 1.0, 2.0]) {
      for (final (tal, amb) in [(50, 50), (80, 70), (90, 100)]) {
        final at = <int, List<int>>{};
        for (var i = 0; i < 60; i++) {
          final rr = Random(i);
          final b = Player.fromJson(init[i])..age = 18..power = 50..contactLeft = 50..contactRight = 50..talent = tal..ambition = amb..height = 179;
          b.exp.clear();
          b.phaseShift = 0; b.primeStart = 0;
          b.bodyWeight = ((26.4 + fr / 0.8 * 1.8) * 1.79 * 1.79).round(); // 骨格 fr になる体重（編集の体重として）
          for (var y = 18; y < 34; y++) { year(b, rr, y < 22 ? 0.5 : 1.0); at.putIfAbsent(b.age, () => []).add(b.power); }
        }
        print('骨格$fr 才能$tal 向上心$amb 成長率${Player.rateOf(tal, amb).toStringAsFixed(2)}： ${[for (final y in [22, 25, 28, 31, 34]) '$y歳${(at[y]!.reduce((x, z) => x + z) / 60).round()}（最高${at[y]!.reduce(max)}）'].join(' ')}');
      }
    }
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 30)));
}
