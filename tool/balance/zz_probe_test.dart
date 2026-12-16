// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';

import 'package:npb_pennant_app/engine/matchup_book.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/engine/velo.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/engine/grip_spin.dart';
import 'package:npb_pennant_app/engine/fielder_ai.dart';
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
  List<Team> load(String f, List<Team> o) => f.isEmpty ? o : [for (final j in jsonDecode(File(f).readAsStringSync()) as List) Team.fromJson((j as Map).cast<String, dynamic>(), Player.fromJson)].where((t) => t.league == 'CL' || t.league == 'PL').toList();
  final npb = load(const String.fromEnvironment('TA'), a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList());
  final npb2 = load(const String.fromEnvironment('TB'), npb);
  {
    const dE = int.fromEnvironment('DEYE'), dF = int.fromEnvironment('DFLD'), dV = int.fromEnvironment('DVELO'), dM = int.fromEnvironment('DMEET'), dN = int.fromEnvironment('DENERGY'), dS = int.fromEnvironment('DSTUFF');
    for (final t in npb) { for (final p in t.players) {
      if (p.isPitcher) { p.velocity += dV; p.maxEnergy += dN; p.energy = p.maxEnergy; p.pitchPower = (p.pitchPower + dS).clamp(1, 100); p.control = (p.control + dS).clamp(1, 100); for (final x in p.pitches) { x.sharpness = (x.sharpness + dS).clamp(1, 100); } }
      else { p.energy = p.maxEnergy; p.eye = (p.eye + dE).clamp(1, 100); p.arm = (p.arm + dF).clamp(1, 100); p.throwAccuracy = (p.throwAccuracy + dF).clamp(1, 100); p.catchSkill = (p.catchSkill + dF).clamp(1, 100); p.contactLeft = (p.contactLeft + dM).clamp(1, 100); p.contactRight = (p.contactRight + dM).clamp(1, 100); }
    } }
    for (final t in npb2) { for (final p in t.players) { p.energy = p.maxEnergy; } }
  }
  Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
  const n = int.fromEnvironment('N', defaultValue: 48);
  // 12年後のリーグを真似る：選球眼の平均・捕球・球速のずれ
  const agE = int.fromEnvironment('AGEYE'), agC = int.fromEnvironment('AGCATCH'), agV = int.fromEnvironment('AGVELO');
  final ar = math.Random(5);
  for (final t in npb) { for (final p in t.players) {
    if (agE > 0 && !p.isPitcher) { final g = List.generate(12, (_) => ar.nextDouble()).reduce((x, y) => x + y) - 6; p.eye = (agE + g * 13).round().clamp(35, 98); }
    if (!p.isPitcher) p.catchSkill = (p.catchSkill + agC).clamp(1, 100);
    if (p.isPitcher && agV != 0) { p.velocity = p.velocity + agV; for (final x in p.pitches) { x.sharpness = x.sharpness; } }
  } }
  final out = File(const String.fromEnvironment('OUT', defaultValue: 'probe.txt'))..writeAsStringSync('');
  Spec.batA = Spec.batA;
  const ea = String.fromEnvironment('EYA'), at = String.fromEnvironment('ATTA');
  if (ea.isNotEmpty) Spec.eyA = double.parse(ea);
  if (at.isNotEmpty) Spec.attA = double.parse(at);
  double d(String v, double o) => v.isEmpty ? o : double.parse(v);
  MatchSimulator.eyeHitK = d(const String.fromEnvironment('EHK'), MatchSimulator.eyeHitK);
  MatchSimulator.levelGainMeetLow = d(const String.fromEnvironment('GML'), MatchSimulator.levelGainMeetLow); MatchSimulator.levelGainPowLow = d(const String.fromEnvironment('GPL'), MatchSimulator.levelGainPowLow);
  MatchSimulator.levelGainMeet = d(const String.fromEnvironment('GM'), MatchSimulator.levelGainMeet);
  MatchSimulator.levelGainMeetHigh = d(const String.fromEnvironment('GMH'), MatchSimulator.levelGainMeetHigh);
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
  SwingModel.attPowK = d(const String.fromEnvironment('APW'), SwingModel.attPowK);
  SwingModel.eyPowK = d(const String.fromEnvironment('EPW'), SwingModel.eyPowK);
  SwingModel.gapK = d(const String.fromEnvironment('GK'), SwingModel.gapK);
  SwingModel.gapOff = d(const String.fromEnvironment('GO'), SwingModel.gapOff);
  SwingModel.attDt = d(const String.fromEnvironment('ADT'), SwingModel.attDt);
  List<double> ls(String v, List<double> o) => v.isEmpty ? o : v.split('/').map(double.parse).toList();
  MatchSimulator.chaseTable = ls(const String.fromEnvironment('CH'), MatchSimulator.chaseTable);
  MatchSimulator.zoneAim = d(const String.fromEnvironment('ZA'), MatchSimulator.zoneAim);
  MatchSimulator.ctrlZoneK = d(const String.fromEnvironment('CZK'), MatchSimulator.ctrlZoneK);
  MatchSimulator.chaseBase = d(const String.fromEnvironment('CB'), MatchSimulator.chaseBase);
  MatchSimulator.stuffSlowK = d(const String.fromEnvironment('SSK'), MatchSimulator.stuffSlowK);
  MatchSimulator.stuffBlurK = d(const String.fromEnvironment('SBK'), MatchSimulator.stuffBlurK);
  MatchSimulator.levelGainP = d(const String.fromEnvironment('GAP'), MatchSimulator.levelGainP);
  SwingModel.heavyStuff = d(const String.fromEnvironment('HS'), SwingModel.heavyStuff);
  GripSpin.sharpRide = d(const String.fromEnvironment('SRIDE'), GripSpin.sharpRide);
  GripSpin.sharpRpm = d(const String.fromEnvironment('SRPM'), GripSpin.sharpRpm);
  SwingModel.fbSharpCon = d(const String.fromEnvironment('FSC'), SwingModel.fbSharpCon);
  SwingModel.fbSharpRef = d(const String.fromEnvironment('FSR'), SwingModel.fbSharpRef);
  MatchSimulator.heavyCorPure = d(const String.fromEnvironment('HCP'), MatchSimulator.heavyCorPure);
  SwingModel.heavyEy = d(const String.fromEnvironment('HEY'), SwingModel.heavyEy);
  SwingModel.heavyBack = d(const String.fromEnvironment('HBK'), SwingModel.heavyBack);
  FielderAI.softHi = d(const String.fromEnvironment('SFH'), FielderAI.softHi);
  FielderAI.softLo = d(const String.fromEnvironment('SFL'), FielderAI.softLo);
  SwingModel.lateSharpK = d(const String.fromEnvironment('LSK'), SwingModel.lateSharpK);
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
    const gn = int.fromEnvironment('REAL'); final sd = [List.filled(6, 0), List.filled(6, 0)];
    for (var g = 0; g < gn; g++) {
      final x = copy(npb[g % 12]), w = copy(npb2[(g + 1 + (g ~/ 12) % 11) % 12]);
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
      for (final (i, t) in [x, w].indexed) { for (final p in t.players) { final z = p.seasonStats; sd[i][0] += z.atBats; sd[i][1] += z.hits; sd[i][2] += z.strikeouts; sd[i][3] += z.walks; sd[i][4] += z.plateAppearances; sd[i][5] += z.homeRuns; } }
      for (final p in [...x.players, ...w.players]) { final z = p.seasonStats; ab += z.atBats; h += z.hits; hr += z.homeRuns; so += z.strikeouts; pa += z.plateAppearances; bb += z.walks; sf += z.sacFlies; run += z.runs; }
      await Future.delayed(Duration.zero);
    }
    String f(Map m) => m.entries.map((e) => '${e.key}${(e.value[1] / e.value[0]).toStringAsFixed(3)}').join(' ');
    out.writeAsStringSync('実際 打率${(h / ab).toStringAsFixed(3)} 得点${(run / gn).toStringAsFixed(2)} 本${(hr / gn).toStringAsFixed(2)} BABIP${((h - hr) / (ab - so - hr + sf)).toStringAsFixed(3)} 三振${(so / pa * 100).toStringAsFixed(1)}% 四${(bb / pa * 100).toStringAsFixed(1)}% ／ ${f(ty)} ／ 直 ${f(fa)} 角度 -\n');
    for (final (i, v) in sd.indexed) { out.writeAsStringSync('${i == 0 ? 'A打者' : 'B打者'} 打率${(v[1] / v[0]).toStringAsFixed(3)} K${(v[2] / v[4] * 100).toStringAsFixed(1)} 四${(v[3] / v[4] * 100).toStringAsFixed(1)} 本${(v[5] / gn).toStringAsFixed(2)} BABIP${((v[1] - v[5]) / (v[0] - v[2] - v[5])).toStringAsFixed(3)}\n', mode: FileMode.append); }
  }
  for (final c in const String.fromEnvironment('PL').split(',').where((x) => x.isNotEmpty).map(int.parse)) {
    var bb = 0, so = 0, er = 0, h = 0, hr = 0, ab = 0, o3 = 0; final sim = MatchSimulator();
    for (var g = 0; g < n; g++) {
      final bat = copy(npb[g % 12]), fld = copy(npb[(g + 5) % 12]);
      for (final p in [...bat.players, ...fld.players]) { p.seasonStats = PlayerStats(); }
      for (final p in fld.players.where((p) => p.isPitcher)) { Velo.setTo(p, Velo.fromNorm(c)); p.pitchPower = c; p.control = c; p.stamina = c; p.clutchPitching = c; for (final x in p.pitches) { x.sharpness = c - 5; x.heaviness = c - 10; } }
      final s = sim.startGame(Match(homeTeamId: fld.id, awayTeamId: bat.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), fld, bat);
      while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
      sim.finishGame(s);
      for (final p in fld.players) { final z = p.seasonStats; bb += z.pitcherWalks; so += z.pitcherStrikeouts; er += z.earnedRuns; h += z.hitsAllowed; hr += z.hrAllowed; o3 += z.inningsPitched.toInt(); }
      for (final p in bat.players) { ab += p.seasonStats.atBats; }
      await Future.delayed(Duration.zero);
    }
    out.writeAsStringSync('投手$c 防${(er * 27 / o3).toStringAsFixed(2)} 被打率${(h / ab).toStringAsFixed(3)} 本/9 ${(hr * 27 / o3).toStringAsFixed(2)} 三/9 ${(so * 27 / o3).toStringAsFixed(1)} 四/9 ${(bb * 27 / o3).toStringAsFixed(1)}\n', mode: FileMode.append);
  }
  // 守備：FD=守備適性:走力（守る側の野手全員。守備位置の適性をすべてこの値に。捕球・送球・肩はそのまま）
  for (final c in const String.fromEnvironment('FD').split(',').where((x) => x.contains(':'))) {
    final v = c.split(':').map(int.parse).toList();
    var ab = 0, h = 0, hr = 0, so = 0, sf = 0, er = 0, r = 0, e = 0, o3 = 0, d2 = 0, d3 = 0; final sim = MatchSimulator();
    for (var g = 0; g < n; g++) {
      final bat = copy(npb[g % 12]), fld = copy(npb[(g + 5) % 12]);
      for (final p in [...bat.players, ...fld.players]) { p.seasonStats = PlayerStats(); }
      for (final p in fld.players.where((p) => !p.isPitcher)) { p.fieldC = v[0]; p.field1B = v[0]; p.field2B = v[0]; p.field3B = v[0]; p.fieldSS = v[0]; p.fieldLF = v[0]; p.fieldCF = v[0]; p.fieldRF = v[0]; p.run = v[1]; }
      final s = sim.startGame(Match(homeTeamId: fld.id, awayTeamId: bat.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), fld, bat);
      while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
      sim.finishGame(s);
      for (final p in fld.players) { final z = p.seasonStats; er += z.earnedRuns; o3 += z.inningsPitched.toInt(); e += z.errors; }
      for (final p in bat.players) { final z = p.seasonStats; ab += z.atBats; h += z.hits; hr += z.homeRuns; so += z.strikeouts; sf += z.sacFlies; r += z.runs; d2 += z.doubles; d3 += z.triples; }
      await Future.delayed(Duration.zero);
    }
    out.writeAsStringSync('守 適${v[0]} 走${v[1]} 被打率${(h / ab).toStringAsFixed(3)} BABIP${((h - hr) / (ab - so - hr + sf)).toStringAsFixed(3)} 二塁打/試${(d2 / n).toStringAsFixed(2)} 三塁打/試${(d3 / n).toStringAsFixed(2)} 失策/試${(e / n).toStringAsFixed(2)} 失点/9 ${(r * 27 / o3).toStringAsFixed(2)} 自責/9 ${(er * 27 / o3).toStringAsFixed(2)}\n', mode: FileMode.append);
  }
  // 投手の質：PQ=球速の能力:球威:制球:キレ:重さ（守る側の投手全員。打つ側はそのまま）
  for (final c in const String.fromEnvironment('PQ').split(',').where((x) => x.contains(':'))) {
    final v = c.split(':').map(int.parse).toList();
    la.clear();
    var bb = 0, so = 0, er = 0, h = 0, hr = 0, ab = 0, o3 = 0, sf = 0; final sim = MatchSimulator();
    for (var g = 0; g < n; g++) {
      final bat = copy(npb[g % 12]), fld = copy(npb[(g + 5) % 12]);
      for (final p in [...bat.players, ...fld.players]) { p.seasonStats = PlayerStats(); }
      for (final p in fld.players.where((p) => p.isPitcher)) { Velo.setTo(p, Velo.fromNorm(v[0])); p.pitchPower = v[1]; p.control = v[2]; p.stamina = 75; p.clutchPitching = 60; for (final x in p.pitches) { x.sharpness = v[3]; x.heaviness = v[4]; } }
      final s = sim.startGame(Match(homeTeamId: fld.id, awayTeamId: bat.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), fld, bat);
      while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
      sim.finishGame(s);
      for (final p in fld.players) { final z = p.seasonStats; bb += z.pitcherWalks; so += z.pitcherStrikeouts; er += z.earnedRuns; h += z.hitsAllowed; hr += z.hrAllowed; o3 += z.inningsPitched.toInt(); }
      for (final p in bat.players) { ab += p.seasonStats.atBats; sf += p.seasonStats.sacFlies; }
      await Future.delayed(Duration.zero);
    }
    out.writeAsStringSync('投 速${v[0]} 威${v[1]} 制${v[2]} キ${v[3]} 重${v[4]} 防${(er * 27 / o3).toStringAsFixed(2)} 被打率${(h / ab).toStringAsFixed(3)} 本/9 ${(hr * 27 / o3).toStringAsFixed(2)} 三/9 ${(so * 27 / o3).toStringAsFixed(2)} 四/9 ${(bb * 27 / o3).toStringAsFixed(2)} BABIP${((h - hr) / (ab - so - hr + sf)).toStringAsFixed(3)} 角度 <0°${(la.where((v) => v < 0).length * 100 / la.length).round()} 0-10°${(la.where((v) => v >= 0 && v < 10).length * 100 / la.length).round()} 10-25°${(la.where((v) => v >= 10 && v < 25).length * 100 / la.length).round()} 25-40°${(la.where((v) => v >= 25 && v < 40).length * 100 / la.length).round()} 40°+${(la.where((v) => v >= 40).length * 100 / la.length).round()}\n', mode: FileMode.append);
  }
  for (final c in const String.fromEnvironment('PC', defaultValue: '').split(',').where((x) => x.isNotEmpty).map(int.parse)) {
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
  for (final c in const String.fromEnvironment('CELLS').split(',').where((x) => x.contains(':'))) {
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
