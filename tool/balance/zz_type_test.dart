// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/matchup_book.dart';
import 'package:npb_pennant_app/engine/pitch_catalog.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/engine/velo.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';

class C { int p = 0, z = 0, sw = 0, wh = 0, foul = 0, ip = 0, ab = 0, h = 0, hr = 0, so = 0; }
/// 球種別・球速別の打率を測る（環境変数で値を変えられる）。実機のセーブのコピー（backup/）が要る。N＝試合数、BRIEF＝短く、DB＝セーブ
void main() {
  test('type', () async {
    SharedPreferences.setMockInitialValues({});
    final env = Platform.environment;
    final tmp = File('${Directory.systemTemp.path}/s25_ty_$pid.sqlite');
    final isNew = env['DB'] == 'new'; // 新しく始めた世界
    if (!isNew) await File(env['DB'] ?? 'backup/s25_20261113_dev_patched.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(isNew ? NativeDatabase.memory() : NativeDatabase(tmp)));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 20)); }
    double? e(String k) => env[k] == null ? null : double.parse(env[k]!);
    SwingModel.idCap = e('IDC') ?? SwingModel.idCap;
    SwingModel.misCap = e('MISC') ?? SwingModel.misCap;
    SwingModel.misRecog = e('MISR') ?? SwingModel.misRecog;
    SwingModel.residBias = e('RB') ?? SwingModel.residBias;
    SwingModel.residSpread = e('RS') ?? SwingModel.residSpread;
    SwingModel.knownMul = e('KM') ?? SwingModel.knownMul;
    SwingModel.coverMix = e('COV') ?? SwingModel.coverMix;
    SwingModel.distinctKm = e('DIST') ?? SwingModel.distinctKm;
    SwingModel.arcK = e('ARC') ?? SwingModel.arcK;
    SwingModel.notIdBase = e('NOTID') ?? SwingModel.notIdBase;
    SwingModel.misBreakK = e('MBK') ?? SwingModel.misBreakK;
    SwingModel.misEyCap = e('MEY') ?? SwingModel.misEyCap;
    SwingModel.misExK = e('MEX') ?? SwingModel.misExK;
    SwingModel.bigWhiff = e('BIGW') ?? SwingModel.bigWhiff;
    SwingModel.offBalance = e('OFFB') ?? SwingModel.offBalance;
    SwingModel.idRecog = e('IDR') ?? SwingModel.idRecog;
    SwingModel.veloContact = e('VC') ?? SwingModel.veloContact;
    SwingModel.timingScale = e('TIMS') ?? SwingModel.timingScale;
    SwingModel.breakResid0 = e('R0') ?? SwingModel.breakResid0;
    SwingModel.breakResidK = e('RK') ?? SwingModel.breakResidK;
    SwingModel.prevPull = e('PP') ?? SwingModel.prevPull;
    SwingModel.brkConK = e('BCK') ?? SwingModel.brkConK;
    Velo.pivot = e('PIV') ?? Velo.pivot;
    Velo.scaleKm = e('VS') ?? Velo.scaleKm;
    Velo.fastMix = e('FM') ?? Velo.fastMix;
    Velo.adaptK = e('ADK') ?? Velo.adaptK;
    MatchSimulator.readFastBase = e('RFB') ?? MatchSimulator.readFastBase;
    MatchSimulator.levelGainP = e('GAINP') ?? MatchSimulator.levelGainP;
    MatchSimulator.levelGain = e('GAIN') ?? MatchSimulator.levelGain;
    PitchCatalog.forkDisguise = e('FD') ?? PitchCatalog.forkDisguise;
    PitchCatalog.curveDisguise = e('CD') ?? PitchCatalog.curveDisguise;
    MatchSimulator.dropChase = e('DC') ?? MatchSimulator.dropChase;
    MatchSimulator.edgeOutK = e('EOK') ?? MatchSimulator.edgeOutK;
    SwingModel.famK = e('FAM') ?? SwingModel.famK;
    SwingModel.sharpConK = e('SCK') ?? SwingModel.sharpConK;
    MatchSimulator.chaseBase = e('CH') ?? MatchSimulator.chaseBase;
    MatchSimulator.zoneSwingBase = e('ZS') ?? MatchSimulator.zoneSwingBase;
    Spec.sigEyBase = e('EYB') ?? Spec.sigEyBase;
    Spec.sigExBase = e('EXB') ?? Spec.sigExBase;
    Spec.batA = e('BA') ?? Spec.batA;
    Spec.batB = e('BB') ?? Spec.batB;
    MatchSimulator.readFastMul = 1 - MatchSimulator.readFastBase;
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
    final n = int.parse(env['N'] ?? '300');
    final ty = <String, C>{}, sp = <String, C>{}, sps = <String, C>{}, spf = <String, C>{};
    final ab = <String, List<int>>{};
    for (final t in npb) { for (final p in t.players) { p.seasonStats = PlayerStats(); } }
    for (var g = 0; g < n; g++) {
      final h = copy(npb[g % 12]), w = copy(npb[(g + 1 + (g ~/ 12) % 11) % 12]);
      final sim = MatchSimulator();
      final s = sim.startGame(Match(homeTeamId: h.id, awayTeamId: w.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), h, w);
      while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
      final last = <int, PitchEvent>{};
      final strong = <String>{for (final p in [...h.players, ...w.players]) if (!p.isPitcher && (p.contact + p.power) / 2 >= 80) p.registeredName};
      void each(PitchEvent x, void Function(C) f) {
        final t = BattingSplits.type(x.pitchName);
        if (t == null) return;
        f(ty['1全 $t'] ??= C());
        if (strong.contains(x.batter)) f(ty['2強 $t'] ??= C());
        final b = BattingSplits.speedBand(x.speed);
        final v = '$b ${BattingSplits.speedNames[b]}';
        f(sp[v] ??= C());
        if (strong.contains(x.batter)) f(sps[v] ??= C());
        if (t == 'ストレート') f(spf['${(x.speed / 4).floor() * 4}〜'] ??= C());
      }
      for (final x in s.pitchEvents) {
        last[x.paIndex] = x;
        each(x, (c) {
          c.p++;
          if (x.inZone) c.z++;
          if (['空振り', 'ファウル', 'インプレー'].contains(x.result)) c.sw++;
          if (x.result == '空振り') c.wh++;
          if (x.result == 'ファウル') c.foul++;
          if (x.result == 'インプレー') c.ip++;
        });
      }
      for (final x in last.values) {
        final r = paResult(PitchRec(paIndex: x.paIndex, pitchNo: x.pitchNo, battingHome: x.battingHome, batter: x.batter, pitcher: x.pitcher, result: x.result, outcome: x.outcome, balls: x.balls, strikes: x.strikes));
        if (r == null || r.ab == 0) continue;
        each(x, (c) { c.ab++; c.h += r.h; c.hr += r.hr; c.so += r.so; });
      }
      sim.finishGame(s);
      for (final p in [...h.players, ...w.players]) {
        final st = p.seasonStats;
        if (p.isPitcher) continue;
        for (final k in ['ミート${p.contact ~/ 5 * 5}', 'パワー${p.power ~/ 5 * 5}']) {
          final c = ab[k] ??= [0, 0, 0, 0, 0, 0];
          c[0] += st.atBats; c[1] += st.hits; c[2] += st.homeRuns; c[3] += st.strikeouts; c[4] += st.walks; c[5] += st.rbi;
        }
      }
    }
    void show(String t, Map<String, C> m) {
      print('■ $t');
      for (final k in m.keys.toList()..sort()) {
        final c = m[k]!;
        if (c.ab < 60) continue;
        print('${k.padRight(12)} 球${c.p} ゾーン${(c.z * 100 / c.p).round()}% スイング${(c.sw * 100 / c.p).round()}% 空振/振${(c.wh * 100 / c.sw).round()}% ファ/振${(c.foul * 100 / c.sw).round()}% | 打数${c.ab} 打率${(c.h / c.ab).toStringAsFixed(3)} 三振${(c.so * 100 / c.ab).round()}% 本${c.hr} 三振除く打率${(c.h / (c.ab - c.so)).toStringAsFixed(3)}');
      }
      final tot = C();
      for (final c in m.values) { tot.ab += c.ab; tot.h += c.h; tot.so += c.so; tot.hr += c.hr; }
      if (t != '球種') print('  計 打率${(tot.h / tot.ab).toStringAsFixed(3)} 三振${(tot.so * 100 / tot.ab).toStringAsFixed(1)}% 本/チーム試合${(tot.hr / n / 2).toStringAsFixed(2)}');
    }
    for (final k in ab.keys.toList()..sort()) {
      final c = ab[k]!;
      if (c[0] < 200) continue;
      final pa = c[0] + c[4];
      print('能力 $k 打席$pa 打率${(c[1] / c[0]).toStringAsFixed(3)} 本/600 ${(c[2] * 600 / pa).toStringAsFixed(1)} 点/600 ${(c[5] * 600 / pa).toStringAsFixed(0)} K%${(c[3] * 100 / pa).toStringAsFixed(1)} 四球%${(c[4] * 100 / pa).toStringAsFixed(1)}');
    }
    show('球種', ty);
    show('球速（全）', sp);
    if (env['BRIEF'] == null) { show('球速（強打者）', sps); show('ストレートだけの球速', spf); }
  }, timeout: const Timeout(Duration(minutes: 40)));
}
