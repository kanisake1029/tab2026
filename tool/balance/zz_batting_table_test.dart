// ignore_for_file: avoid_print
// 打撃・四球・制球の表（打者9人をみな同じ能力にして、はじめからの世界の投手と対戦させる）。結果は build/probe.txt。セルは ミート:パワー:選球眼:弾道値
//  打撃の目標（弾道4・ミート＝パワー）：60 .240〜.250・5本 / 70 .260〜.270・10本 / 80 .300〜.310・30本 / 90 .320〜.330・50本 / 100 .350〜.360・60本
//  四球の目標（620打席）：選球眼 60〜70 で約50個（NPB の平均）、90 で 90〜100個
//  REAL=200 で、実際のスタメンどうしの打率・球種ごとの打率も出す。弾道4 だけでなく弾道55前後の打者とリーグ全体も必ず見る
//  例：--dart-define=N=84 --dart-define=REAL=110 --dart-define=CELLS=60:60:65:88,80:80:65:88,100:100:65:88,72:74:60:55,72:74:90:55
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';

import 'package:npb_pennant_app/engine/matchup_book.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/models/equipment.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';
String zs() { final m = MatchSimulator.debugStats; double g(String k) => (m[k] ?? 0).toDouble(); return 'ゾ${(g('zonePitches') / g('pitches') * 100).round()} 外振${(g('ballSwings') / g('ballPitches') * 100).round()} 内振${(g('zoneSwings') / g('zonePitches') * 100).round()}'; }
void main() { test('probe', () async {
  SharedPreferences.setMockInitialValues({});
  final a = AppState(AppDatabase(NativeDatabase.memory()));
  while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 20)); }
  final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
  Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
  const n = int.fromEnvironment('N', defaultValue: 48);
  final out = File('build/probe.txt')..writeAsStringSync('');
  Spec.batA = Spec.batA;
  const ea = String.fromEnvironment('EYA'), at = String.fromEnvironment('ATTA');
  if (ea.isNotEmpty) Spec.eyA = double.parse(ea);
  if (at.isNotEmpty) Spec.attA = double.parse(at);
  double d(String v, double o) => v.isEmpty ? o : double.parse(v);
  MatchSimulator.levelGainMeet = d(const String.fromEnvironment('GM'), MatchSimulator.levelGainMeet);
  MatchSimulator.meetBase = d(const String.fromEnvironment('MB'), MatchSimulator.meetBase);
  MatchSimulator.levelGainPow = d(const String.fromEnvironment('GP'), MatchSimulator.levelGainPow);
  Spec.batA = d(const String.fromEnvironment('BATA'), Spec.batA);
  Spec.batB = d(const String.fromEnvironment('BATB'), Spec.batB);
  SwingModel.aimPercK = d(const String.fromEnvironment('APK'), SwingModel.aimPercK);
  SwingModel.aimMeetK = d(const String.fromEnvironment('AMK'), SwingModel.aimMeetK);
  SwingModel.percSig = d(const String.fromEnvironment('PS'), SwingModel.percSig);
  SwingModel.jamK = d(const String.fromEnvironment('JAM'), SwingModel.jamK);
  SwingModel.timingScale = d(const String.fromEnvironment('TS'), SwingModel.timingScale);
  SwingModel.frontTop = d(const String.fromEnvironment('FT'), SwingModel.frontTop);
  Spec.attK = d(const String.fromEnvironment('ATTK'), Spec.attK);
  Spec.eyK = d(const String.fromEnvironment('EYK'), Spec.eyK);
  Spec.sigEyBase = d(const String.fromEnvironment('SEY'), Spec.sigEyBase);
  SwingModel.powSpreadK = d(const String.fromEnvironment('PWS'), SwingModel.powSpreadK);
  SwingModel.breakResid0 = d(const String.fromEnvironment('BR'), SwingModel.breakResid0);
  SwingModel.attDt = d(const String.fromEnvironment('ADT'), SwingModel.attDt);
  List<double> ls(String v, List<double> o) => v.isEmpty ? o : v.split('/').map(double.parse).toList();
  MatchSimulator.chaseTable = ls(const String.fromEnvironment('CH'), MatchSimulator.chaseTable);
  MatchSimulator.zoneAim = d(const String.fromEnvironment('ZA'), MatchSimulator.zoneAim);
  MatchSimulator.ctrlZoneK = d(const String.fromEnvironment('CZK'), MatchSimulator.ctrlZoneK);
  MatchSimulator.chaseBase = d(const String.fromEnvironment('CB'), MatchSimulator.chaseBase);
  MatchSimulator.seeTable = ls(const String.fromEnvironment('SEE'), MatchSimulator.seeTable);
  MatchSimulator.waitTable = ls(const String.fromEnvironment('WT'), MatchSimulator.waitTable);
  MatchSimulator.zoneSwingBase = d(const String.fromEnvironment('ZS'), MatchSimulator.zoneSwingBase);
  SwingModel.percPow = d(const String.fromEnvironment('PP'), SwingModel.percPow);
  SwingModel.viewPow = d(const String.fromEnvironment('VP'), SwingModel.viewPow);
  SwingModel.fastLateRecog = d(const String.fromEnvironment('FLR'), SwingModel.fastLateRecog);
  SwingModel.fastLateCap = d(const String.fromEnvironment('FLC'), SwingModel.fastLateCap);
  SwingModel.notIdBase = d(const String.fromEnvironment('NID'), SwingModel.notIdBase);
  final la = <double>[]; 
  SwingModel.onSwing = (b, p, mis, o) { final x = o.ball; if (x != null && x.vel.y > 0 && x.direction.abs() < 45) la.add(x.launch); };
  if (const int.fromEnvironment('REAL') > 0) {
    var ab = 0, h = 0, hr = 0, so = 0, pa = 0, r = 0, bb = 0, sf = 0, run = 0;
    final ty = <String, List<int>>{}, fa = <int, List<int>>{};
    const gn = int.fromEnvironment('REAL');
    for (var g = 0; g < gn; g++) {
      final x = copy(npb[g % 12]), w = copy(npb[(g + 1 + (g ~/ 12) % 11) % 12]);
      for (final p in [...x.players, ...w.players]) { p.seasonStats = PlayerStats(); }
      final sim = MatchSimulator();
      final s = sim.startGame(Match(homeTeamId: x.id, awayTeamId: w.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), x, w);
      while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
      for (final e in {for (final e in s.pitchEvents) e.paIndex: e}.values) {
        final q = paResult(PitchRec(paIndex: e.paIndex, pitchNo: e.pitchNo, battingHome: e.battingHome, batter: e.batter, pitcher: e.pitcher, result: e.result, outcome: e.outcome, balls: e.balls, strikes: e.strikes));
        final t = BattingSplits.type(e.pitchName);
        if (q == null || q.ab == 0 || t == null) continue;
        final o = ty[t] ??= [0, 0]; o[0]++; o[1] += q.h;
        if (t == 'ストレート') { final k = e.speed >= 155 ? 155 : (e.speed < 148 ? 0 : 148); final f = fa[k] ??= [0, 0]; f[0]++; f[1] += q.h; }
      }
      sim.finishGame(s);
      for (final p in [...x.players, ...w.players]) { final z = p.seasonStats; ab += z.atBats; h += z.hits; hr += z.homeRuns; so += z.strikeouts; pa += z.plateAppearances; bb += z.walks; sf += z.sacFlies; run += z.runs; }
      await Future.delayed(Duration.zero);
    }
    String f(Map m) => m.entries.map((e) => '${e.key}${(e.value[1] / e.value[0]).toStringAsFixed(3)}').join(' ');
    out.writeAsStringSync('実際 打率${(h / ab).toStringAsFixed(3)} 得点${(run / gn).toStringAsFixed(2)} 本${(hr / gn).toStringAsFixed(2)} BABIP${((h - hr) / (ab - so - hr + sf)).toStringAsFixed(3)} 三振${(so / pa * 100).toStringAsFixed(1)}% 四${(bb / pa * 100).toStringAsFixed(1)}% ／ ${f(ty)} ／ 直 ${f(fa)} 角度 -\n');
  }
  for (final c in const String.fromEnvironment('PC', defaultValue: '40,60,75,90').split(',').map(int.parse)) {
    var bb = 0, outs = 0, so = 0; double ip = 0; final sim = MatchSimulator(); MatchSimulator.startStats(); MatchSimulator.debugStats.clear();
    for (var g = 0; g < n ~/ 2; g++) {
      final x = copy(npb[g % 12]), w = copy(npb[(g + 5) % 12]);
      for (final p in [...x.players, ...w.players]) { p.seasonStats = PlayerStats(); if (p.isPitcher) p.control = c; }
      final s = sim.startGame(Match(homeTeamId: x.id, awayTeamId: w.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), x, w);
      while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
      sim.finishGame(s);
      for (final p in [...x.players, ...w.players]) { bb += p.seasonStats.pitcherWalks; so += p.seasonStats.pitcherStrikeouts; }
      outs += 54; ip += 18; await Future.delayed(Duration.zero);
    }
    out.writeAsStringSync('制球$c 四球/9 ${(bb / ip * 9).toStringAsFixed(2)} 三振/9 ${(so / ip * 9).toStringAsFixed(1)} ${zs()}\n', mode: FileMode.append);
  }
  for (final c in const String.fromEnvironment('CELLS').split(',')) {
    final v = c.split(':').map(int.parse).toList();
    la.clear(); MatchSimulator.startStats(); MatchSimulator.debugStats.clear();
    var pa = 0, ab = 0, h = 0, hr = 0, so = 0, bb = 0, d2 = 0, sf = 0;
    final sim = MatchSimulator();
    for (var g = 0; g < n; g++) {
      final bat = copy(npb[g % 12]), fld = copy(npb[(g + 5) % 12]);
      for (final p in bat.players) {
        p.seasonStats = PlayerStats();
        if (p.isPitcher) continue;
        p.contactLeft = v[0]; p.contactRight = v[0]; p.power = v[1]; p.eye = v[2]; p.setTrajectoryVal(v[3]); p.run = 65; if (const bool.fromEnvironment('SAMEBAT')) p.batSet = Bat(); p.clutch = 65;
      }
      for (final p in fld.players) { p.seasonStats = PlayerStats(); }
      final s = sim.startGame(Match(homeTeamId: fld.id, awayTeamId: bat.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), fld, bat);
      while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
      sim.finishGame(s);
      for (final p in bat.players) { if (p.isPitcher) continue; final z = p.seasonStats;
        pa += z.plateAppearances; ab += z.atBats; h += z.hits; hr += z.homeRuns; so += z.strikeouts; bb += z.walks; d2 += z.doubles; sf += z.sacFlies; }
      await Future.delayed(Duration.zero);
    }
    out.writeAsStringSync('ミ${v[0]} パ${v[1]} 眼${v[2]} 弾${v[3]} 四${(bb / pa * 620).toStringAsFixed(0)}個 ／ $pa打席 ${zs()} 打率${(h / ab).toStringAsFixed(3)} 本/620打席${(hr / pa * 620).toStringAsFixed(1)} BABIP${((h - hr) / (ab - so - hr + sf)).toStringAsFixed(3)} 三振${(so / pa * 100).toStringAsFixed(1)}% 四球${(bb / pa * 100).toStringAsFixed(1)}% 本/打球${(hr / (ab - so + sf) * 100).toStringAsFixed(1)}% 角度 <0°${(la.where((v) => v < 0).length * 100 / la.length).round()} 0-10°${(la.where((v) => v >= 0 && v < 10).length * 100 / la.length).round()} 10-25°${(la.where((v) => v >= 10 && v < 25).length * 100 / la.length).round()} 25-40°${(la.where((v) => v >= 25 && v < 40).length * 100 / la.length).round()} 40°+${(la.where((v) => v >= 40).length * 100 / la.length).round()}\n', mode: FileMode.append);
  }
}, timeout: const Timeout(Duration(minutes: 60))); }
