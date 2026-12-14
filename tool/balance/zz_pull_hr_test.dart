// ignore_for_file: avoid_print
// 実際の試合で、本塁打・打球の方向（引っ張り・中・流し）と速さを測る。体の動きの値を1つずつ切って、効きを見る
import 'dart:convert';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('pull', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
    final al = SwingModel.adjLoss, fl = SwingModel.frontLoss, ft = SwingModel.frontTop, jk = SwingModel.jamK;
    void reset() { SwingModel.adjLoss = al; SwingModel.frontLoss = fl; SwingModel.frontTop = ft; SwingModel.jamK = jk; }
    final cases = <String, void Function()>{
      '今の値': () {},
      'こすり無し': () => SwingModel.frontTop = 0,
      '詰まり無し': () => SwingModel.jamK = 0,
      '全部無し': () { SwingModel.adjLoss = 0; SwingModel.frontLoss = 0; SwingModel.frontTop = 0; SwingModel.jamK = 0; },
    };
    for (final c in cases.entries) {
      reset();
      c.value();
      final n = List.filled(3, 0), hr = List.filled(3, 0), gb = List.filled(3, 0), ev = List.filled(3, 0.0), la2 = List.filled(3, 0.0);
      for (var g = 0; g < 240; g++) {
        final h = copy(npb[g % 12]), w = copy(npb[(g + 1 + (g ~/ 12) % 11) % 12]);
        final sim = MatchSimulator();
        final s = sim.startGame(Match(homeTeamId: h.id, awayTeamId: w.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), h, w);
        while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
        for (final e in s.pitchEvents) {
          final lx = e.landX, ly = e.landY;
          if (e.result != 'インプレー' || lx == null || ly == null || e.batterHand == 'S') continue;
          final ang = atan2(lx, ly) * 180 / pi * (e.batterHand == 'L' ? 1 : -1); // ＋＝引っ張り
          final i = ang > 15 ? 0 : ang < -15 ? 2 : 1;
          n[i]++;
          ev[i] += e.exitSpeed * 3.6;
          la2[i] += e.launch ?? 0;
          if ((e.launch ?? 0) < 10) gb[i]++;
          if (e.outcome.contains('ホームラン') || e.outcome.contains('本塁打')) hr[i]++;
        }
        sim.finishGame(s);
      }
      final t = n.reduce((x, y) => x + y), th = hr.reduce((x, y) => x + y);
      print('■ ${c.key}');
      for (var i = 0; i < 3; i++) {
        print('  ${['引っ張り', '中', '流し'][i]} 打球${(n[i] * 100 / t).round()}% 本塁打${hr[i]}（${(hr[i] * 100 / max(1, th)).round()}%） 初速${(ev[i] / n[i]).toStringAsFixed(0)} 角度${(la2[i] / n[i]).toStringAsFixed(0)} ゴロ${(gb[i] * 100 / n[i]).round()}%');
      }
    }
    reset();
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 20)));
}
