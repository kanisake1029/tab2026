// ignore_for_file: avoid_print
// 投手の表の検証：片方の球団の投手を全員「球速・球威・制球＝X 相当、球種の完成度（キレ・重さ）＝Q」にして、はじめからの世界の打線と対戦させ、
//  X×Q ごとの失点率（9回あたりの失点。自責点はおよそ 0.9 倍）・被打率・奪三振・与四球を測る。球種そのもの（種類・変化量・割合）はその投手のまま
//  目標：S90（160km・球威90・制球90）で防御率 1.2〜1.3、タイトル級 1.8〜2.0、エース平均 2.5、ローテ平均 3.0〜3.5
//  環境変数：G（試合数）・XS（例 "60,70,80,90"）・QS（例 "50,65,80"）
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/matchup_book.dart';
import 'package:npb_pennant_app/engine/velo.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart' show Match;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('pitching table', () async {
    final env = Platform.environment;
    if (env["PURE"] != null) SwingModel.pure = env["PURE"] == "1";
    if (env["VPOW"] != null) SwingModel.viewPow = double.parse(env["VPOW"]!);
    if (env["HEY"] != null) SwingModel.heavyEy = double.parse(env["HEY"]!);
    if (env["HBK"] != null) SwingModel.heavyBack = double.parse(env["HBK"]!);
    if (env["HST"] != null) SwingModel.heavyStuff = double.parse(env["HST"]!);
    double? e(String k) => env[k] == null ? null : double.parse(env[k]!);
    MatchSimulator.aimK = e('AIMK') ?? MatchSimulator.aimK;
    MatchSimulator.ctrlZoneK = e('CZK') ?? MatchSimulator.ctrlZoneK;
    Spec.ctrlBase = e('CTRLB') ?? Spec.ctrlBase;
    Spec.ctrlK = e('CTRLK') ?? Spec.ctrlK;
    print('aimK ${MatchSimulator.aimK} ctrlZoneK ${MatchSimulator.ctrlZoneK} ctrlBase ${Spec.ctrlBase} ctrlK ${Spec.ctrlK}');
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    final bats = [for (final t in npb) for (final e in t.lineup) ...t.players.where((p) => p.id == e.playerId && !p.isPitcher)];
    double avg(Iterable<num> l) => l.reduce((x, y) => x + y) / l.length;
    print('相手のスタメン ミート${avg(bats.map((p) => p.contact)).toStringAsFixed(1)} パワー${avg(bats.map((p) => p.power)).toStringAsFixed(1)} 選球${avg(bats.map((p) => p.eye)).toStringAsFixed(1)}');
    Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
    List<int> ints(String k, String d) => (env[k] ?? d).split(',').map(int.parse).toList();
    final xs = ints('XS', '60,70,80,90'), qs = ints('QS', '50,65,80');
    final games = int.parse(env['G'] ?? '120');
    for (final q in qs) {
      final line = StringBuffer('完成度$q:');
      for (final x in xs) {
        var outs = 0, runs = 0, ab = 0, h = 0, k = 0, bb = 0, hr = 0, gb = 0, bip = 0;
        final types = <String, List<int>>{};
        for (var g = 0; g < games; g++) {
          final h0 = copy(npb[g % 12]), w = copy(npb[(g + 1 + (g ~/ 12) % 11) % 12]);
          for (final p in h0.players.where((p) => p.isPitcher)) {
            // CONLY：球速・球威は BASE に固定して、制球だけ X に
            final b = env['CONLY'] != null ? int.parse(env['BASE'] ?? '75') : x;
            Velo.setTo(p, Velo.fromNorm(b));
            p.pitchPower = b;
            p.control = x;
            for (final pt in p.pitches) {
              pt.sharpness = q;
              pt.heaviness = env['HQ'] != null ? int.parse(env['HQ']!) : q; // HQ：重さだけ別に
            }
          }
          final sim = MatchSimulator();
          final s = sim.startGame(Match(homeTeamId: h0.id, awayTeamId: w.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), h0, w);
          while (!sim.isFinished(s)) {
            sim.autoManage(s);
            sim.stepPlateAppearance(s);
          }
          outs += s.state.homeDefenseOuts;
          runs += s.state.awayScore;
          for (final e in {for (final e in s.pitchEvents) e.paIndex: e}.values) {
            if (e.battingHome) continue;
            final r = paResult(PitchRec(paIndex: e.paIndex, pitchNo: e.pitchNo, battingHome: e.battingHome, batter: e.batter, pitcher: e.pitcher, result: e.result, outcome: e.outcome, balls: e.balls, strikes: e.strikes));
            if (r == null) continue;
            ab += r.ab;
            h += r.h;
            k += r.so;
            bb += r.bb + r.hbp;
            hr += r.hr;
            if (e.result == 'インプレー') {
              bip++;
              if (e.contact == 'ゴロ') gb++;
            }
            final ty = BattingSplits.type(e.pitchName);
            if (ty != null && r.ab > 0) {
              final tt = types.putIfAbsent(ty, () => [0, 0]);
              tt[0]++;
              tt[1] += r.h;
            }
          }
          sim.finishGame(s);
        }
        final ip = outs / 3;
        line.write(' | X$x(${Velo.fromNorm(x)}km) 失点率${(runs * 9 / ip).toStringAsFixed(2)} 被打率${(h / ab).toStringAsFixed(3)} 三振/9 ${(k * 9 / ip).toStringAsFixed(1)} 四死/9 ${(bb * 9 / ip).toStringAsFixed(1)} 本/9 ${(hr * 9 / ip).toStringAsFixed(2)} ゴロ% ${(gb * 100 / bip).toStringAsFixed(0)}');
        if (env['TYPES'] != null) line.write(' ${{for (final e in types.entries) e.key: (e.value[1] / e.value[0]).toStringAsFixed(3)}}');
      }
      print(line);
    }
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 60)));
}
