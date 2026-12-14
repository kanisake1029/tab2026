import 'package:npb_pennant_app/models/stadium.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/balance_report.dart';
import 'package:npb_pennant_app/engine/base_path.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/play_resolver.dart';
import 'package:npb_pennant_app/engine/physics_engine.dart';
import 'package:npb_pennant_app/engine/bat_physics.dart';
import 'package:npb_pennant_app/engine/field_time.dart';
import 'package:npb_pennant_app/engine/fielder_ai.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// バランス検証（画面と同じ計算）を、12球団の写しの総当たりで多めに回す
///  flutter test test/balance_lab_test.dart --dart-define=GAMES=240
void main() {
  test('バランス検証（5分野）', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    const n = int.fromEnvironment('GAMES', defaultValue: 132);
    double? d(String k) { final v = const {
        'ZA': String.fromEnvironment('ZA'), 'ZS': String.fromEnvironment('ZS'), 'CH': String.fromEnvironment('CH'), 'MSC': String.fromEnvironment('MSC'),
        'VBS': String.fromEnvironment('VBS'), 'NSC': String.fromEnvironment('NSC'), 'TE': String.fromEnvironment('TE'), 'TS': String.fromEnvironment('TS'), 'CO': String.fromEnvironment('CO'), 'AIM': String.fromEnvironment('AIM'), 'CS': String.fromEnvironment('CS')}[k]!; return v.isEmpty ? null : double.parse(v); }
    MatchSimulator.zoneAim = d('ZA') ?? MatchSimulator.zoneAim;
    MatchSimulator.zoneSwingBase = d('ZS') ?? MatchSimulator.zoneSwingBase;
    MatchSimulator.chaseBase = d('CH') ?? MatchSimulator.chaseBase;
    MatchSimulator.throwErrorBase = d('TE') ?? MatchSimulator.throwErrorBase;
    MatchSimulator.cpuStealRate = d('CS') ?? MatchSimulator.cpuStealRate;
    SwingModel.timingScale = d('TS') ?? SwingModel.timingScale;
    SwingModel.contactScale = d('CO') ?? SwingModel.contactScale;
    SwingModel.aimBase = d('AIM') ?? SwingModel.aimBase;
    SwingModel.misScale = d('MSC') ?? SwingModel.misScale;
    if (const String.fromEnvironment('STAD').isNotEmpty) Stadium.forceId = const String.fromEnvironment('STAD');
    if (const String.fromEnvironment('SPEC') == '0') Spec.on = false;
    double? sd(String v) => v.isEmpty ? null : double.parse(v);
    Spec.batA = sd(const String.fromEnvironment('BATA')) ?? Spec.batA;
    Spec.attK = sd(const String.fromEnvironment('ATTK')) ?? Spec.attK;
    Spec.sigEyBase = sd(const String.fromEnvironment('SEY')) ?? Spec.sigEyBase;
    Spec.ctrlBase = sd(const String.fromEnvironment('CTRL')) ?? Spec.ctrlBase;
    Spec.thrBase = sd(const String.fromEnvironment('THR')) ?? Spec.thrBase;
    Spec.ofDepth = sd(const String.fromEnvironment('OFD')) ?? Spec.ofDepth;
    MatchSimulator.throwRangeErr = sd(const String.fromEnvironment('TRE')) ?? MatchSimulator.throwRangeErr;
    Spec.baseError = sd(const String.fromEnvironment('FUM')) ?? Spec.baseError;
    Spec.ifDepth = sd(const String.fromEnvironment('IFD')) ?? Spec.ifDepth;
    if (const String.fromEnvironment('FBP') == '0') MatchSimulator.foulByPath = false;
    if (const String.fromEnvironment('BPATH') == '0') BasePath.curves = false;
    MatchSimulator.hitStartMode = int.tryParse(const String.fromEnvironment('HSM')) ?? MatchSimulator.hitStartMode;
    FielderAI.chaseWindow = sd(const String.fromEnvironment('CHW')) ?? FielderAI.chaseWindow;
    FielderAI.linerJudge = sd(const String.fromEnvironment('LJ')) ?? FielderAI.linerJudge;
    ThrowStyle.drag = sd(const String.fromEnvironment('DRAG')) ?? ThrowStyle.drag;
    PlayResolver.secondaryLead = sd(const String.fromEnvironment('SLD')) ?? PlayResolver.secondaryLead;
    PlayResolver.offBalK = sd(const String.fromEnvironment('OBK')) ?? PlayResolver.offBalK;
    PlayResolver.offBalMax = sd(const String.fromEnvironment('OBM')) ?? PlayResolver.offBalMax;
    PlayResolver.pivotTime = sd(const String.fromEnvironment('PIV')) ?? PlayResolver.pivotTime;
    MatchSimulator.cpuStealSel0 = sd(const String.fromEnvironment('SEL0')) ?? MatchSimulator.cpuStealSel0;
    PlayResolver.tagTime = sd(const String.fromEnvironment('TAG')) ?? PlayResolver.tagTime;
    BatPhysics.axialSpin = sd(const String.fromEnvironment('AXS')) ?? BatPhysics.axialSpin;
    PhysicsEngine.hardBounceLoss = sd(const String.fromEnvironment('HBL')) ?? PhysicsEngine.hardBounceLoss;
    PhysicsEngine.battedDrag = sd(const String.fromEnvironment('BDRAG')) ?? PhysicsEngine.battedDrag;
    PhysicsEngine.ofRollMul = sd(const String.fromEnvironment('OFROLL')) ?? PhysicsEngine.ofRollMul;
    FielderAI.ofReachBonus = sd(const String.fromEnvironment('OFREACH')) ?? FielderAI.ofReachBonus;
    Spec.umpEdge = sd(const String.fromEnvironment('UMP')) ?? Spec.umpEdge;
    Spec.stealBias = sd(const String.fromEnvironment('STB')) ?? Spec.stealBias;
    const only = String.fromEnvironment('SPECONLY'); // 例：bat,pit（この分野だけ仕様書の数値）
    if (only.isNotEmpty) {
      final o = only.split(',');
      Spec.batting = o.contains('bat');
      Spec.pitching = o.contains('pit');
      Spec.zone = o.contains('zon');
      Spec.fielding = o.contains('fld');
      Spec.throwing = o.contains('thr');
      Spec.running = o.contains('run');
      Spec.field = o.contains('fie');
    }
    SwingModel.vBatScale = d('VBS') ?? SwingModel.vBatScale;
    SwingModel.noiseScale = d('NSC') ?? SwingModel.noiseScale;
    MatchSimulator.startStats();
    PlayResolver.stats.clear();
    PlayResolver.firstMargins = [];
    PlayResolver.r2Home = [];
    final sim = MatchSimulator();
    final rnd = math.Random(7);
    final events = <PitchEvent>[];
    final gameOf = Map<PitchEvent, int>.identity();
    final envs = <String>[];
    var runs = 0;
    Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
    final teams = a.teams;
    for (var g = 0; g < n; g++) {
      final h = copy(teams[g % teams.length]), w = copy(teams[(g * 5 + 1 + g ~/ teams.length) % teams.length]);
      if (h.id == w.id) continue;
      final date = DateTime(2026, 4 + rnd.nextInt(7), 1 + rnd.nextInt(28));
      final s = sim.startGame(Match(homeTeamId: h.id, awayTeamId: w.id, date: date, matchType: 'オープン戦'), h, w);
      while (!sim.isFinished(s)) {
        sim.autoManage(s);
        sim.stepPlateAppearance(s);
      }
      sim.finishGame(s);
      runs += s.state.homeScore + s.state.awayScore;
      for (final e in s.pitchEvents) {
        e.path = const [];
        gameOf[e] = g;
      }
      events.addAll(s.pitchEvents);
      envs.add('${date.month}/${date.day} ${s.env.tempC.round()}℃ ${s.env.windText}');
    }
    final played = gameOf.values.toSet().length;
    final rep = BalanceReport(events: events, gameOf: gameOf, dbg: MatchSimulator.debugStats, pr: PlayResolver.stats, runs: runs, played: played, envs: envs.take(4).toList());
    // ignore: avoid_print
    print('$played 試合\n$rep');
    // ignore: avoid_print
    // 打球の種類 × 結果、ゴロの二塁打の方向・速さ・処理した野手（調整の手がかり）
    final oc = <String, int>{};
    final gd = <String, int>{};
    for (final e in events.where((e) => e.result == 'インプレー')) {
      oc['${e.contact}:${e.outcome}'] = (oc['${e.contact}:${e.outcome}'] ?? 0) + 1;
      if (e.contact == 'ライナー' && e.outcome == '二塁打' && e.landX != null) {
        final d = math.sqrt(e.landX! * e.landX! + e.landY! * e.landY!);
        final k = 'L ${(d / 10).floor() * 10}m ${e.flightTime.toStringAsFixed(0)}s ${e.fielder}';
        gd[k] = (gd[k] ?? 0) + 1;
      }
      if (e.contact == 'ゴロ' && e.outcome == '二塁打') {
        final k = '${(e.spray.abs() / 10).floor() * 10}° ${(e.exitSpeed * 3.6 / 20).floor() * 20}km ${e.fielder}';
        gd[k] = (gd[k] ?? 0) + 1;
      }
    }
    // ignore: avoid_print
    print('結果 $oc');
    // ignore: avoid_print
    print('通り道で決まった ${MatchSimulator.debugStats.entries.where((e) => e.key.contains('ByPath') || e.key.startsWith('drift_') || e.key.startsWith('side_')).toList()} インプレー ${MatchSimulator.debugStats['inplay']}');
    // ignore: avoid_print
    {
      final m = PlayResolver.r2Home!;
      String row(Iterable<(double, bool, double, double, int)> mm) {
        final l = mm.toList();
        if (l.isEmpty) return '-';
        double av(double Function((double, bool, double, double, int)) f) => l.map(f).reduce((a, b) => a + b) / l.length;
        return '${l.length}回 狙う${(l.where((x) => x.$2).length * 100 / l.length).toStringAsFixed(0)}% 余裕${av((x) => x.$1).toStringAsFixed(2)}s 捕球${av((x) => x.$3).toStringAsFixed(2)}s 距離${av((x) => x.$4).toStringAsFixed(0)}m';
      }
      // ignore: avoid_print
      print('ワンバウンド ${MatchSimulator.debugStats['dirtPitch']}球（全${events.length}球）');
      // ignore: avoid_print
      print('併殺の場面のゴロ ${PlayResolver.stats['gbDPopp']} 併殺 ${PlayResolver.stats['gbDP']} 野選 ${PlayResolver.stats['gbFC']} フォース ${PlayResolver.stats['gbForce']} 一塁 ${PlayResolver.stats['gb1B']}');
      // ignore: avoid_print
      print('外野への単打で二塁走者 ${MatchSimulator.debugStats['r2OnOfSingle']}回 生還${MatchSimulator.debugStats['r2ScoredOnOfSingle']} 本塁でアウト${MatchSimulator.debugStats['r2OutHomeOnOfSingle']}（単打全体では${MatchSimulator.debugStats['r2OnSingle']}回）');
      // ignore: avoid_print
      print('単打で二塁走者 全体 ${row(m)} | 0死 ${row(m.where((x) => x.$5 == 0))} | 1死 ${row(m.where((x) => x.$5 == 1))} | 2死 ${row(m.where((x) => x.$5 == 2))}');
      final h = <int, List<int>>{};
      for (final x in m) {
        final k = (x.$1 / 0.5).floor().clamp(-6, 6);
        final v = h.putIfAbsent(k, () => [0, 0]);
        v[0]++;
        if (x.$2) v[1]++;
      }
      // ignore: avoid_print
      print('  余裕ごと（狙った/全体） ${(h.keys.toList()..sort()).map((k) => '${(k * 0.5).toStringAsFixed(1)}:${h[k]![1]}/${h[k]![0]}').join(' ')}');
    }
    {
      // 内野ゴロの一塁送球：届いた時刻 − 打者が着いた時刻（−＝アウト）
      final m = PlayResolver.firstMargins!;
      final h = <int, int>{};
      for (final x in m) {
        final k = (x.$1 / 0.2).floor().clamp(-10, 3);
        h[k] = (h[k] ?? 0) + 1;
      }
      final ks = h.keys.toList()..sort();
      double avg(double Function((double, double, double, String, double, bool)) f) => m.isEmpty ? 0 : m.map(f).reduce((a, b) => a + b) / m.length;
      // ignore: avoid_print
      print('一塁送球 ${m.length}回 セーフ${(m.where((x) => x.$1 >= 0).length * 100 / m.length).toStringAsFixed(1)}% 差の平均${avg((x) => x.$1).toStringAsFixed(2)}s 捕球${avg((x) => x.$2).toStringAsFixed(2)}s 打者${avg((x) => x.$3).toStringAsFixed(2)}s  ${ks.map((k) => '${(k * 0.2).toStringAsFixed(1)}:${h[k]}').join(' ')}');
    }
    for (final r in ['P', 'C', '1B', '2B', '3B', 'SS']) {
      final mm = PlayResolver.firstMargins!.where((x) => x.$4 == r).toList();
      if (mm.isEmpty) continue;
      double av(double Function((double, double, double, String, double, bool)) f) => mm.map(f).reduce((a, b) => a + b) / mm.length;
      // ignore: avoid_print
      print('  $r ${mm.length}回 自分で踏む${mm.where((x) => x.$6).length} セーフ${(mm.where((x) => x.$1 >= 0).length * 100 / mm.length).toStringAsFixed(1)}% 差${av((x) => x.$1).toStringAsFixed(2)} 捕球${av((x) => x.$2).toStringAsFixed(2)} 捕→届${av((x) => x.$5).toStringAsFixed(2)}');
    }
    {
      final m = PlayResolver.firstMargins!.where((x) => !x.$6).toList();
      final out = <String>[];
      for (var t = 0.5; t < 3.5; t += 0.25) {
        final mm = m.where((x) => x.$2 >= t && x.$2 < t + 0.25).toList();
        if (mm.isEmpty) continue;
        out.add('${t.toStringAsFixed(2)}s:${mm.length}本/セーフ${mm.where((x) => x.$1 >= 0).length}/差${(mm.map((x) => x.$1).reduce((a, b) => a + b) / mm.length).toStringAsFixed(2)}');
      }
      // ignore: avoid_print
      print('捕った時刻ごと ${out.join('  ')}');
    }
    {
      final g = events.where((e) => e.result == 'インプレー' && e.contact == 'ゴロ').toList();
      final h = <int, List<int>>{};
      for (final e in g) {
        final k = (e.exitSpeed * 3.6 / 20).floor() * 20;
        final v = h.putIfAbsent(k, () => [0, 0, 0]);
        v[0]++;
        if (e.outcome == '単打' || e.outcome == '二塁打' || e.outcome == '三塁打') v[1]++;
        if (e.landX != null && math.sqrt(e.landX! * e.landX! + e.landY! * e.landY!) < 40 && e.outcome == '単打') v[2]++;
      }
      final ks = h.keys.toList()..sort();
      // ignore: avoid_print
      print('ゴロの初速 ${ks.map((k) => '$k:${h[k]![0]}(安${h[k]![1]})').join(' ')}');
      final la = <int, int>{};
      for (final e in g) {
        final k = ((e.launch ?? 0) / 10).floor() * 10;
        la[k] = (la[k] ?? 0) + 1;
      }
      // ignore: avoid_print
      print('ゴロの角度 ${(la.keys.toList()..sort()).map((k) => '$k°:${la[k]}').join(' ')}');
    }
    // ignore: avoid_print
    print('ゴロの二塁打 ${(gd.entries.toList()..sort((a, b) => b.value - a.value)).take(15).map((e) => '${e.key}:${e.value}').join('  ')}');
  });
}
