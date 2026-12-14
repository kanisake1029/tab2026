// ignore_for_file: avoid_print
// 野手のパワー（とミート）の分布を変えると、リーグの本塁打・打率・得点がどうなるか。目安の分布を決めるための測定
//  スタメンの順位はそのまま、値だけを平均 mu・ばらつき sd の釣り鐘形に並べ直す（控えは順位の近いスタメンに合わせる）
import 'dart:convert';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';

String dist(List<int> l) {
  l.sort();
  int q(double f) => l[((l.length - 1) * f).round()];
  return '平均${(l.reduce((a, b) => a + b) / l.length).toStringAsFixed(1)} 下位10%${q(.1)} 中央${q(.5)} 上位10%${q(.9)} 最高${l.last} 80以上${l.where((v) => v >= 80).length} 90以上${l.where((v) => v >= 90).length}（${l.length}人）';
}

/// 正規分布の逆関数（二分法）
double probit(double q) {
  var a = -5.0, b = 5.0;
  double cdf(double x) {
    var s = 0.0;
    const n = 200;
    for (var i = 0; i < n; i++) { final t = x * (i + .5) / n; s += exp(-t * t / 2); }
    return .5 + s * x / n / sqrt(2 * pi);
  }
  for (var i = 0; i < 40; i++) { final m = (a + b) / 2; if (cdf(m) < q) { a = m; } else { b = m; } }
  return a;
}

void main() {
  test('power', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
    List<Player> line(Team t) => [for (final e in t.lineup) ...t.players.where((p) => p.id == e.playerId && !p.isPitcher)];
    final reg = [for (final t in npb) ...line(t)];
    print('スタメン パワー ${dist([for (final p in reg) p.power])}');
    print('スタメン ミート ${dist([for (final p in reg) p.contact])}');
    print('スタメン 弾道値 ${dist([for (final p in reg) p.trajectoryVal])}');
    final pit = [for (final t in npb) ...t.players.where((p) => p.isPitcher && t.roster1G.contains(p.id))];
    print('1軍投手 球威 ${dist([for (final p in pit) p.pitchPower])}');
    print('1軍投手 制球 ${dist([for (final p in pit) p.control])}');
    print('1軍投手 球速 ${dist([for (final p in pit) p.velocity])}');
    final sorted = [for (final p in reg) p.power]..sort();
    for (final (mu, sd) in [(70.0, 9.5), (72.0, 9.0)]) {
      int map(int v) {
        if (sd == 0) return v;
        final lo = sorted.where((x) => x < v).length, hi = sorted.where((x) => x <= v).length;
        return (mu + sd * probit(((lo + hi) / 2 + 0.5) / (sorted.length + 1))).round().clamp(20, 100);
      }
      num r = 0, hr = 0, h = 0, ab = 0, so = 0, pa = 0;
      final pw = <int>[];
      for (var g = 0; g < 480; g++) {
        final h0 = copy(npb[g % 12]), w = copy(npb[(g + 1 + (g ~/ 12) % 11) % 12]);
        for (final t in [h0, w]) {
          for (final p in t.players) {
            p.seasonStats = PlayerStats();
            if (!p.isPitcher) { p.power = map(p.power); p.contactLeft = min(p.contactLeft + 3, 99); p.contactRight = min(p.contactRight + 3, 99); } // ミートは成長で3ほど上がる
          }
          if (g < 12 && t == h0) pw.addAll([for (final p in line(t)) p.power]);
        }
        final sim = MatchSimulator();
        final s = sim.startGame(Match(homeTeamId: h0.id, awayTeamId: w.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), h0, w);
        while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
        sim.finishGame(s);
        r += s.state.homeScore + s.state.awayScore;
        for (final t in [h0, w]) {
          for (final p in t.players.where((p) => !p.isPitcher)) {
            final q = p.seasonStats;
            hr += q.homeRuns; h += q.hits; ab += q.atBats; so += q.strikeouts; pa += q.plateAppearances;
          }
        }
      }
      print('k=平均$mu ばらつき$sd  ${dist(pw)}');
      print('    得点${(r / 480).toStringAsFixed(2)} 本塁打${(hr / 480).toStringAsFixed(2)} 打率${(h / ab).toStringAsFixed(3)} 三振率${(so * 100 / pa).toStringAsFixed(1)}%');
    }
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 20)));
}
