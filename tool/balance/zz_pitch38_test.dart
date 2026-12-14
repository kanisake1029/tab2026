// ignore_for_file: avoid_print
// 38球種の「球速・キレ・重さ」の効きと、コース（ゾーンからの外れ）ごとの打たれ方を測る。
//  各投手の持ち球を「ストレート＋ほかの5球種」に入れ替え、球速±5km/h・キレ±20・重さ±20 を無作為に振って、
//  高い側と低い側の差を見る（同じ試合の中で比べるので、投手の差は打ち消される）
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/matchup_book.dart';
import 'package:npb_pennant_app/engine/pitch_catalog.dart';
import 'package:npb_pennant_app/engine/pitch_engine.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart';
import 'package:shared_preferences/shared_preferences.dart';

class C {
  int p = 0, sw = 0, wh = 0, ip = 0, ab = 0, h = 0, hr = 0, so = 0, tb = 0;
  double ev = 0, la = 0;
  String get avg => ab == 0 ? '-' : (h / ab).toStringAsFixed(3);
  double get a => ab == 0 ? 0 : h / ab;
  double get hrc => ip == 0 ? 0 : hr * 100 / ip; // 前に飛んだ球の本塁打%
  double get w => sw == 0 ? 0 : wh * 100 / sw;
  double get e => ip == 0 ? 0 : ev / ip * 3.6;
}

void main() {
  test('38', () async {
    SharedPreferences.setMockInitialValues({});
    final env = Platform.environment;
    double? e(String k) => env[k] == null ? null : double.parse(env[k]!);
    MatchSimulator.chaseBase = e('CH') ?? MatchSimulator.chaseBase;
    MatchSimulator.dropChase = e('DC') ?? MatchSimulator.dropChase;
    MatchSimulator.edgeOutK = e('EOK') ?? MatchSimulator.edgeOutK;
    Spec.sigEyBase = e('EYB') ?? Spec.sigEyBase;
    SwingModel.stuffK = e('STK') ?? SwingModel.stuffK;
    MatchSimulator.edgeOutZ = e('EOZ') ?? MatchSimulator.edgeOutZ;
    MatchSimulator.nearChase = e('NC') ?? MatchSimulator.nearChase;
    MatchSimulator.zoneSwingBase = e('ZS') ?? MatchSimulator.zoneSwingBase;
    MatchSimulator.zoneAim = e('ZA') ?? MatchSimulator.zoneAim;
    Spec.umpEdge = e('UE') ?? Spec.umpEdge;
    MatchSimulator.edgeTake = e('ET') ?? MatchSimulator.edgeTake;
    SwingModel.outVBat = e('OVB') ?? SwingModel.outVBat;
    SwingModel.typeFastId = e('TFI') ?? SwingModel.typeFastId;
    SwingModel.typeFastCon = e('TFC') ?? SwingModel.typeFastCon;
    SwingModel.heavyConK = e('HCK') ?? SwingModel.heavyConK;
    SwingModel.sharpCor = e('SCO') ?? SwingModel.sharpCor;
    SwingModel.veloCor = e('VCO') ?? SwingModel.veloCor;
    MatchSimulator.dropDeep = e('DDP') ?? MatchSimulator.dropDeep;
    SwingModel.adjLoss = e('ADJ') ?? SwingModel.adjLoss;
    SwingModel.frontLoss = e('FRL') ?? SwingModel.frontLoss;
    SwingModel.frontTop = e('FRT') ?? SwingModel.frontTop;
    SwingModel.slowRecog = e('SLR') ?? SwingModel.slowRecog;
    SwingModel.slowCap = e('SLC') ?? SwingModel.slowCap;
    SwingModel.fastSigK = e('FSK') ?? SwingModel.fastSigK;
    BattingSplits.aptMeet = e('APM') ?? BattingSplits.aptMeet;
    BattingSplits.aptPower = e('APP') ?? BattingSplits.aptPower;
    final tmp = File('${Directory.systemTemp.path}/s25_p38_$pid.sqlite');
    final isNew = env['DB'] == 'new';
    if (!isNew) await File(env['DB'] ?? 'backup/s25_20261113_dev_patched.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(isNew ? NativeDatabase.memory() : NativeDatabase(tmp)));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 20)); }
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
    final n = int.parse(env['N'] ?? '600');
    final mix = env['MIX'] != '0'; // 0 なら持ち球を入れ替えない（コースの集計用）
    final r = Random(int.parse(env['SEED'] ?? '5'));
    final ty = <String, C>{}, lv = <String, C>{}, loc = <String, C>{}, zone = <String, C>{};
    for (final t in npb) { for (final p in t.players) { p.seasonStats = PlayerStats(); } }
    var dirt = 0;
    final dirtBy = <String, int>{};
    var inBall = 0, inStrike = 0, outStrike = 0, outBall = 0, walks = 0, ks = 0, hits = 0;
    for (var g = 0; g < n; g++) {
      final h = copy(npb[g % 12]), w = copy(npb[(g + 1 + (g ~/ 12) % 11) % 12]);
      final d = <String, (int, int, int)>{};
      for (final (side, t) in [(true, h), (false, w)]) {
        if (!mix) continue;
        for (final p in t.players.where((x) => x.isPitcher && x.pitches.isNotEmpty)) {
          final others = PitchCatalog.all.where((s) => s.name != 'ストレート').toList()..shuffle(r);
          p.pitches = [PitchCatalog.fromSpec(p, PitchCatalog.of('ストレート')!, r)..ratio = 30, for (final s in others.take(5)) PitchCatalog.fromSpec(p, s, r)..ratio = 14];
          for (final x in p.pitches) {
            final dv = r.nextInt(3) - 1, ds = r.nextInt(3) - 1, dh = r.nextInt(3) - 1;
            x.speed += dv * 5;
            x.sharpness = (x.sharpness + ds * 20).clamp(1, 99);
            x.heaviness = (x.heaviness + dh * 20).clamp(1, 99);
            d['$side|${p.registeredName}|${x.name}'] = (dv, ds, dh);
          }
        }
      }
      final sim = MatchSimulator();
      final s = sim.startGame(Match(homeTeamId: h.id, awayTeamId: w.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), h, w);
      while (!sim.isFinished(s)) { sim.autoManage(s); sim.stepPlateAppearance(s); }
      final last = <int, PitchEvent>{};
      for (final x in s.pitchEvents) { last[x.paIndex] = x; }
      for (final x in s.pitchEvents) {
        final k = d['${!x.battingHome}|${x.pitcher}|${x.pitchName}'];
        final zx = x.x, zz = x.z; // ±1＝画面の枠＝ゾーン
        final dist = max(zx.abs(), zz.abs());
        final cells = <C>[
          ty[x.pitchName] ??= C(),
          zone[x.inZone ? '1ストライク' : '2ボール球'] ??= C(),
          loc['${x.inZone ? 'スト' : 'ボール'} ${dist < 0.34 ? '〜0.34' : dist < 0.67 ? '0.34-0.67' : dist < 1 ? '0.67-1.0' : dist < 1.15 ? '1.0-1.15' : dist < 1.3 ? '1.15-1.3' : dist < 1.6 ? '1.3-1.6' : '1.6〜'}'] ??= C(),
          if (!x.inZone) zone['3ボール球 ${zz < -1 ? '低め' : zz > 1 ? '高め' : (zx * (x.batterHand == 'L' ? -1 : 1) > 1 ? '内' : '外')}'] ??= C(),
          if (x.batterPlayer != null && x.inZone) zone['5相性 ${(BattingSplits.aptitude(x.batterPlayer!, x.x, x.z, x.batterHand, x.pitchName, x.speed) * 2.499).round()}'] ??= C(),
          zone['4画面のゾーン${x.x.abs() <= 1 && x.z.abs() <= 1 ? '内' : '外'}'] ??= C(),
          if (k != null && k.$1 != 0) lv['${x.pitchName}|速${k.$1}'] ??= C(),
          if (k != null && k.$2 != 0) lv['${x.pitchName}|キ${k.$2}'] ??= C(),
          if (k != null && k.$3 != 0) lv['${x.pitchName}|重${k.$3}'] ??= C(),
        ];
        if (x.shot != null && Zone.worldZ(x.shot!.z) < 0.22) { dirt++; dirtBy[x.pitchName] = (dirtBy[x.pitchName] ?? 0) + 1; }
        final rr = identical(last[x.paIndex], x) ? paResult(PitchRec(paIndex: x.paIndex, pitchNo: x.pitchNo, battingHome: x.battingHome, batter: x.batter, pitcher: x.pitcher, result: x.result, outcome: x.outcome, balls: x.balls, strikes: x.strikes)) : null;
        for (final c in cells) {
          c.p++;
          if (['空振り', 'ファウル', 'インプレー'].contains(x.result)) c.sw++;
          if (x.result == '空振り') c.wh++;
          if (x.result == 'インプレー') { c.ip++; c.ev += x.exitSpeed; c.la += x.launch ?? 0; }
          if (rr != null && rr.ab > 0) { c.ab++; c.h += rr.h; c.hr += rr.hr; c.so += rr.so; }
        }
      }
      sim.finishGame(s);
      for (final p in [...h.players, ...w.players]) { if (!p.isPitcher) { walks += p.seasonStats.walks; ks += p.seasonStats.strikeouts; hits += p.seasonStats.hits; } }
      for (final x in s.pitchEvents) { if (x.result == '見逃し') { x.inZone ? inStrike++ : outStrike++; } if (x.result == 'ボール') { x.inZone ? inBall++ : outBall++; } }
    }
    String row(C c) => '球${c.p} 振${(c.sw * 100 / c.p).round()}% 空${c.w.round()}% 打数${c.ab} 打率${c.avg} K${(c.so * 100 / max(1, c.ab)).round()}% 三振除く${(c.h / max(1, c.ab - c.so)).toStringAsFixed(3)} 本/前${c.hrc.toStringAsFixed(1)}% 初速${c.e.toStringAsFixed(0)}';
    print('■ コース');
    for (final m in [zone, loc]) { for (final k in m.keys.toList()..sort()) { print('${k.padRight(14)} ${row(m[k]!)}'); } }
    print('審判：枠の中の見逃しでボール $inBall / ${inBall + inStrike}（${(inBall * 100 / max(1, inBall + inStrike)).toStringAsFixed(1)}%）  枠の外の見逃しでストライク $outStrike / ${outStrike + outBall}（${(outStrike * 100 / max(1, outStrike + outBall)).toStringAsFixed(1)}%）  四球/試合 ${(walks / n / 2).toStringAsFixed(2)} 三振/試合 ${(ks / n / 2).toStringAsFixed(2)} 安打/試合 ${(hits / n / 2).toStringAsFixed(2)}');
    print('ワンバウンド ${(dirt * 100 / max(1, zone['1ストライク']!.p + zone['2ボール球']!.p)).toStringAsFixed(2)}%（1試合 ${(dirt / n).toStringAsFixed(1)}球）');
    final hz = zone['1ストライク']!.h, hb = zone['2ボール球']!.h, pz = zone['1ストライク']!.p, pb = zone['2ボール球']!.p;
    print('ボール球の安打の割合 ${(hb * 100 / (hz + hb)).toStringAsFixed(1)}%  ゾーン率 ${(pz * 100 / (pz + pb)).toStringAsFixed(1)}%  計 ${((hz + hb) / (zone['1ストライク']!.ab + zone['2ボール球']!.ab)).toStringAsFixed(3)}');
    if (mix) {
      print('■ 球種（低い側→高い側：打率／空振率／前に飛んだ球の本塁打%／打球初速）');
      final sum = <String, List<C>>{};
      void add(C x, C y) { x.p += y.p; x.sw += y.sw; x.wh += y.wh; x.ip += y.ip; x.ab += y.ab; x.h += y.h; x.hr += y.hr; x.so += y.so; x.ev += y.ev; }
      String diff(C lo, C hi) => '打率${lo.avg}→${hi.avg} 空${lo.w.round()}→${hi.w.round()} 本${lo.hrc.toStringAsFixed(1)}→${hi.hrc.toStringAsFixed(1)} 速${lo.e.toStringAsFixed(1)}→${hi.e.toStringAsFixed(1)}';
      for (final s in PitchCatalog.all) {
        if (ty[s.name] == null) continue;
        print('${s.name} ${row(ty[s.name]!)} 地${((dirtBy[s.name] ?? 0) * 100 / ty[s.name]!.p).toStringAsFixed(1)}%');
        for (final k in ['速', 'キ', '重']) {
          final l = lv['${s.name}|$k-1'] ?? C(), hh = lv['${s.name}|${k}1'] ?? C();
          if (env['BRIEF'] == null) print('   $k ${diff(l, hh)}');
          for (final g in [s.name == 'ストレート' ? 'ストレート' : BattingSplits.type(s.name)!, '全部']) { final x = sum['$g $k'] ??= [C(), C()]; add(x[0], l); add(x[1], hh); }
        }
      }
      for (final k in sum.keys.toList()..sort()) { print('計 ${k.padRight(8)} ${diff(sum[k]![0], sum[k]![1])} (${sum[k]![0].ab})'); }
    }
  }, timeout: const Timeout(Duration(minutes: 60)));
}
