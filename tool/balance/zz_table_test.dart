// ignore_for_file: avoid_print
// 打撃の表の検証：打順9人をみな「ミート＝パワー＝X・弾道4・選球眼 EYE」にして、はじめからの世界の投手と対戦させ、X ごとの打率・本塁打（600打席あたり）を測る。
//  目標（弾道4）：60→.240〜.250・5本 / 70→.260〜.270・10本 / 80→.300〜.310・30本 / 90→.320〜.330・50本 / 100→.350〜.360・60本
//  環境変数：ANCHOR（MatchSimulator.levelAnchor）・SIGEY/SIGEX（Spec）・G（試合数）
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/matchup_book.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart' show Match;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('batting table', () async {
    final env = Platform.environment;
    if (env['ANCHOR'] != null) MatchSimulator.levelAnchor = double.parse(env['ANCHOR']!);
    if (env['SIGEY'] != null) Spec.sigEyBase = double.parse(env['SIGEY']!);
    if (env['SIGEX'] != null) Spec.sigExBase = double.parse(env['SIGEX']!);
    if (env['LG'] != null) MatchSimulator.levelGain = double.parse(env['LG']!);
    if (env['LGP'] != null) MatchSimulator.levelGainP = double.parse(env['LGP']!);
    if (env["POWG"] != null) MatchSimulator.levelGainPow = double.parse(env["POWG"]!);
    if (env["BSH"] != null) MatchSimulator.batAnchorShift = double.parse(env["BSH"]!);
    if (env["FSK"] != null) SwingModel.fastSigK = double.parse(env["FSK"]!);
    if (env["PURE"] != null) SwingModel.pure = env["PURE"] == "1";
    if (env["VPOW"] != null) SwingModel.viewPow = double.parse(env["VPOW"]!);
    if (env["PD"] != null) SwingModel.percDecide = env["PD"] == "1";
    if (env["RS"] != null) SwingModel.rawSharp = env["RS"] == "1";
    if (env["FGK"] != null) SwingModel.famGameK = double.parse(env["FGK"]!);
    if (env["VREF"] != null) SwingModel.viewRef = double.parse(env["VREF"]!);
    if (env["APK"] != null) SwingModel.aimPercK = double.parse(env["APK"]!);
    if (env["PSIG"] != null) SwingModel.percSig = double.parse(env["PSIG"]!);
    SwingModel.missLog = {};
    if (env["ADJ"] != null) SwingModel.adjLoss = double.parse(env["ADJ"]!);
    if (env["FRL"] != null) SwingModel.frontLoss = double.parse(env["FRL"]!);
    if (env["FRT"] != null) SwingModel.frontTop = double.parse(env["FRT"]!);
    if (env["JAM"] != null) SwingModel.jamK = double.parse(env["JAM"]!);
    // 打球の速さの散らばり（ファウルも含む、当たった球すべて）：計算上のパワー・状況ごと
    final evs = <String, List<double>>{}, vbs = <String, List<double>>{};
    SwingModel.onSwing = (b, p, mis, o) {
      final ball = o.ball;
      if (ball == null) return;
      final how = p.guessKmh <= 0 ? '1読みなし' : p.guessSame ? '1待っていた球' : mis ? '3見誤り' : '2見分けて合わせ直し';
      final tm = o.dt > 0.012 ? '早い' : o.dt < -0.012 ? '遅い' : '合う';
      final sp = p.fastLike ? '直球系' : p.disguise >= 1.05 ? '落ちる・遅い球' : p.disguise < 0.95 ? 'カーブほか' : 'スライダーほか';
      final pw = 'パワー（計算上）${((b.power / 10).round() * 10).toString().padLeft(3)}';
      for (final k in [pw, '$how $sp', '時 $tm $sp', if (b.power >= 108) '最強 $how $tm']) {
        (evs[k] ??= []).add(ball.speed * 3.6);
        (vbs[k] ??= []).add(o.impact.vBat * 3.6);
      }
    };
    if (env["CB"] != null) MatchSimulator.chaseBase = double.parse(env["CB"]!);
    if (env["ZB"] != null) MatchSimulator.zoneSwingBase = double.parse(env["ZB"]!);
    if (env["FST"] != null) SwingModel.fastSeenK = double.parse(env["FST"]!);
    if (env["BATA"] != null) Spec.batA = double.parse(env["BATA"]!);
    if (env["BATB"] != null) Spec.batB = double.parse(env["BATB"]!);
    if (env["EYA"] != null) Spec.eyA = double.parse(env["EYA"]!);
    if (env["PPOW"] != null) SwingModel.percPow = double.parse(env["PPOW"]!);
    if (env["FLR"] != null) SwingModel.fastLateRecog = double.parse(env["FLR"]!);
    print("pure ${SwingModel.pure} viewPow ${SwingModel.viewPow}");
    final eye = int.parse(env['EYE'] ?? '65');
    print('anchor ${MatchSimulator.levelAnchor} sigEy ${Spec.sigEyBase} sigEx ${Spec.sigExBase} gain ${MatchSimulator.levelGain}/${MatchSimulator.levelGainP} eye $eye');
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    final pit = [for (final t in npb) for (final id in t.roster1G) ...t.players.where((p) => p.id == id && p.isPitcher)];
    double avg(Iterable<num> l) => l.reduce((x, y) => x + y) / l.length;
    print('相手の1軍投手 球速${avg(pit.map((p) => p.velocity)).toStringAsFixed(1)} 球威${avg(pit.map((p) => p.pitchPower)).toStringAsFixed(1)} 制球${avg(pit.map((p) => p.control)).toStringAsFixed(1)}');
    Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
    final xs = [60, 65, 70, 75, 80, 85, 90, 95, 100];
    final res = {for (final x in xs) x: [0, 0, 0, 0, 0]}; // 打席・打数・安打・本塁打・三振
    final pd = List.filled(8, 0); // ゾーン内の球・そのスイング・ゾーン外の球・そのスイング・空振り・ファウル・インプレー・見逃しストライク
    final pw = <String, List<int>>{}; // 球種ごとのスイング・空振り
    final bq = <String, List<double>>{};
    final types = <String, List<int>>{};
    final games = int.parse(env['G'] ?? '360');
    for (var g = 0; g < games; g++) {
      final h = copy(npb[g % 12]), w = copy(npb[(g + 1 + (g ~/ 12) % 11) % 12]);
      final xh = xs[(2 * g) % xs.length], xw = xs[(2 * g + 1) % xs.length];
      final tag = <String, int>{};
      for (final (t, x) in [(h, xh), (w, xw)]) {
        for (final e in t.lineup) {
          final p = t.players.firstWhere((q) => q.id == e.playerId);
          if (p.isPitcher) continue;
          p.contactLeft = x;
          p.contactRight = x;
          p.power = x;
          p.eye = eye;
          p.setTrajectoryVal(88);
          tag[p.registeredName] = x;
        }
      }
      final sim = MatchSimulator();
      final s = sim.startGame(Match(homeTeamId: h.id, awayTeamId: w.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), h, w);
      while (!sim.isFinished(s)) {
        sim.autoManage(s);
        sim.stepPlateAppearance(s);
      }
      for (final e in s.pitchEvents) {
        if (tag[e.batter] == null) continue;
        final sw = e.result == '空振り' || e.result == 'ファウル' || e.result == 'インプレー';
        pd[e.inZone ? 0 : 2]++;
        if (sw) pd[e.inZone ? 1 : 3]++;
        if (e.result == '空振り') pd[4]++;
        if (e.result == 'ファウル') pd[5]++;
        if (e.result == 'インプレー') pd[6]++;
        if (e.result == '見逃し') pd[7]++;
        final ty = BattingSplits.type(e.pitchName) ?? 'ストレート';
        final w = pw.putIfAbsent(ty, () => [0, 0]);
        if (sw) { w[0]++; if (e.result == '空振り') w[1]++; }
        if (e.result == 'インプレー') {
          // 打球：数・ヒット・本塁打・初速の和・ゴロ・ライナー・フライ・ポップ・バレル級（初速158km 以上・角度8〜32°）
          final q = bq.putIfAbsent(ty, () => List.filled(9, 0.0));
          q[0]++;
          final hit = ['単打', '二塁打', '三塁打', 'ホームラン', '本塁打'].any((k) => e.outcome.contains(k));
          if (hit) q[1]++;
          if (e.outcome.contains('ホームラン') || e.outcome.contains('本塁打')) q[2]++;
          q[3] += e.exitSpeed * 3.6;
          final c = e.contact;
          if (c == 'ゴロ') q[4]++; else if (c == 'ライナー') q[5]++; else if (c == 'ポップフライ') q[7]++; else q[6]++;
          if (e.exitSpeed * 3.6 >= 158 && (e.launch ?? 0) >= 8 && (e.launch ?? 0) <= 32) q[8]++;
        }
      }
      for (final x in {for (final e in s.pitchEvents) e.paIndex: e}.values) {
        final r = paResult(PitchRec(paIndex: x.paIndex, pitchNo: x.pitchNo, battingHome: x.battingHome, batter: x.batter, pitcher: x.pitcher, result: x.result, outcome: x.outcome, balls: x.balls, strikes: x.strikes));
        final xv = tag[x.batter];
        if (r == null || xv == null) continue;
        final ty = BattingSplits.type(x.pitchName);
        if (ty != null && r.ab > 0) {
          final tt = types.putIfAbsent(ty, () => [0, 0]);
          tt[0]++;
          tt[1] += r.h;
        }
        final o = res[xv]!;
        o[0]++;
        o[1] += r.ab;
        o[2] += r.h;
        if (x.outcome.contains('ホームラン') || x.outcome.contains('本塁打')) o[3]++;
        o[4] += r.so;
      }
      sim.finishGame(s);
    }
    for (final x in xs) {
      final o = res[x]!;
      if (o[1] == 0) continue;
      print('ミート・パワー$x 弾道4: 打席${o[0]} 打率${(o[2] / o[1]).toStringAsFixed(3)} 本/600打席${(o[3] * 600 / o[0]).toStringAsFixed(1)} 三振%${(o[4] * 100 / o[0]).toStringAsFixed(1)}');
    }
    print({for (final e in types.entries) e.key: (e.value[1] / e.value[0]).toStringAsFixed(3)});
    final sws = pd[1] + pd[3], all = pd[0] + pd[2];
    print('ゾーン内スイング率${(pd[1] * 100 / pd[0]).toStringAsFixed(0)}% ボール球スイング率${(pd[3] * 100 / pd[2]).toStringAsFixed(0)}% ゾーン率${(pd[0] * 100 / all).toStringAsFixed(0)}% 空振り/スイング${(pd[4] * 100 / sws).toStringAsFixed(0)}% ファウル/スイング${(pd[5] * 100 / sws).toStringAsFixed(0)}% インプレー/スイング${(pd[6] * 100 / sws).toStringAsFixed(0)}% 見逃しストライク/全球${(pd[7] * 100 / all).toStringAsFixed(0)}%');
    for (final e in bq.entries) {
      final q = e.value, n = q[0];
      String pc(double v) => '${(v * 100 / n).toStringAsFixed(0)}%';
      print('打球 ${e.key}: ${n.toInt()}本 インプレー打率${((q[1] - q[2]) / (n - q[2])).toStringAsFixed(3)} 本塁打/打球${pc(q[2])} 初速${(q[3] / n).toStringAsFixed(0)}km ゴロ${pc(q[4])} ライナー${pc(q[5])} フライ${pc(q[6])} ポップ${pc(q[7])} 強い打球${pc(q[8])}');
    }
    {
      final ml = SwingModel.missLog!;
      final tot = ml.values.fold<int>(0, (a, b) => a + b);
      final ks = ml.keys.toList()..sort((a, b) => ml[b]!.compareTo(ml[a]!));
      print('空振りの理由（全空振り $tot）：${ks.take(14).map((k) => '$k ${(ml[k]! * 100 / tot).toStringAsFixed(1)}%').join(' / ')}');
    }
    {
      final t = List.filled(9, 0.0);
      for (final q in bq.values) {
        for (var i = 0; i < 9; i++) {
          t[i] += q[i];
        }
      }
      final n = t[0];
      String pc(double v) => '${(v * 100 / n).toStringAsFixed(0)}%';
      print('打球 全体: ${n.toInt()}本 インプレー打率${((t[1] - t[2]) / (n - t[2])).toStringAsFixed(3)} 初速${(t[3] / n).toStringAsFixed(0)}km ゴロ${pc(t[4])} ライナー${pc(t[5])} フライ${pc(t[6])} ポップ${pc(t[7])} 本塁打/フライ${(t[2] * 100 / (t[6] + t[7])).toStringAsFixed(0)}% 強い打球${pc(t[8])}');
    }
    print('球種ごとの空振り/スイング ${{for (final e in pw.entries) e.key: '${(e.value[1] * 100 / e.value[0]).toStringAsFixed(0)}%'}}');
    for (final k in evs.keys.toList()..sort()) {
      final l = evs[k]!..sort();
      String q(double f) => l[((l.length - 1) * f).round()].toStringAsFixed(0);
      print('初速 ${k.padRight(18)} ${l.length}本 平均${(l.fold(0.0, (x, y) => x + y) / l.length).toStringAsFixed(0)} 中央${q(0.5)} 上位10%${q(0.9)} 上位1%${q(0.99)} 最高${q(1)} 170km以上${(l.where((v) => v >= 170).length * 100 / l.length).toStringAsFixed(1)}% バット${(vbs[k]!.fold(0.0, (x, y) => x + y) / l.length).toStringAsFixed(0)}');
    }
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 30)));
}
