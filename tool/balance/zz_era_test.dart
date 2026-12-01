// ignore_for_file: avoid_print
// 投手の総合力（OVR）ごとの防御率・被打率を測る。セーブのコピーを DAYS 日進める（env: DB, DAYS, GAINP, GAINP2 …）
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/engine/velo.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('era', () async {
    SharedPreferences.setMockInitialValues({});
    final env = Platform.environment;
    double? e(String k) => env[k] == null ? null : double.parse(env[k]!);
    MatchSimulator.levelGainP = e('GAINP') ?? MatchSimulator.levelGainP;
    MatchSimulator.levelGain = e('GAIN') ?? MatchSimulator.levelGain;
    Spec.sigEyBase = e('EYB') ?? Spec.sigEyBase;
    // ZZ-KNOBS
    final tmp = File('${Directory.systemTemp.path}/s25_lv_$pid.sqlite');
    await File(env['DB'] ?? 'backup/s25_20261201_slot1.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(NativeDatabase(tmp)));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 20)); }
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    for (final t in a.teams) { t.wins = 0; t.losses = 0; t.draws = 0; for (final p in t.players) { p.seasonStats = PlayerStats(); } }
    // ACE=90：各球団のいちばん良い先発の能力をすべて 90 にして測る
    final ace = int.tryParse(env['ACE'] ?? ''), aces = <String>{};
    if (ace != null) {
      for (final t in npb) {
        final p = (t.players.where((x) => x.isPitcher && x.stamina >= 75 && !x.ikusei).toList()..sort((x, y) => y.ovr.compareTo(x.ovr))).first;
        Velo.setTo(p, Velo.fromNorm(ace));
        p.pitchPower = ace; p.control = ace; p.stamina = ace; p.clutchPitching = ace;
        for (final x in p.pitches) { x.sharpness = max(x.sharpness, ace - 5); x.heaviness = max(x.heaviness, ace - 10); }
        aces.add(p.id);
      }
    }
    final days = int.parse(env['DAYS'] ?? '60');
    final ovr = {for (final t in npb) for (final p in t.players) p.id: p.ovr};
    for (var i = 0; i < days; i++) { a.playNextDay(); }
    final bin = <String, List<double>>{};
    final tot = List.filled(6, 0.0);
    final list = <(double, String)>[];
    for (final t in npb) {
      for (final p in t.players) {
        final s = p.seasonStats;
        if (!p.isPitcher) { tot[0] += s.atBats; tot[1] += s.hits; tot[2] += s.homeRuns; tot[3] += s.strikeouts; tot[4] += s.walks; continue; }
        final outs = s.inningsPitched.toDouble();
        if (outs < 30) continue;
        final o = ovr[p.id] ?? p.ovr, st = s.starts * 2 > s.pitchApps;
        for (final k in [if (aces.contains(p.id)) 'エース$ace', '${st ? '先発' : '救援'} ${o >= 88 ? 88 : o ~/ 3 * 3}']) {
          final b = bin[k] ??= List.filled(7, 0.0);
          b[0]++; b[1] += outs; b[2] += s.earnedRuns; b[3] += s.hitsAllowed; b[4] += s.pitcherStrikeouts; b[5] += s.pitcherWalks; b[6] += s.hrAllowed;
        }
        if (st && outs >= 120) list.add((s.earnedRuns * 27 / outs, '${p.registeredName} OVR$o 球速${p.velocity} 威${p.pitchPower} 制${p.control} スタ${p.stamina} ピ${p.clutchPitching} | 回${(outs / 3).toStringAsFixed(0)} 防${(s.earnedRuns * 27 / outs).toStringAsFixed(2)} 被安/9 ${(s.hitsAllowed * 27 / outs).toStringAsFixed(1)}'));
      }
    }
    for (final k in bin.keys.toList()..sort()) {
      final b = bin[k]!;
      print('$k〜 ${b[0].toInt()}人 回${(b[1] / 3).round()} 防${(b[2] * 27 / b[1]).toStringAsFixed(2)} 被安/9 ${(b[3] * 27 / b[1]).toStringAsFixed(1)} 被本/9 ${(b[6] * 27 / b[1]).toStringAsFixed(2)} 三振/9 ${(b[4] * 27 / b[1]).toStringAsFixed(1)} 四/9 ${(b[5] * 27 / b[1]).toStringAsFixed(1)}');
    }
    list.sort((x, y) => x.$1.compareTo(y.$1));
    if (env['BRIEF'] == null) { for (final l in list.take(25)) { print(l.$2); } }
    if (env['DUMP'] != null) {
      final m = <String, List<int>>{};
      for (final t in npb) { for (final p in t.players) { p.seasonStats.spl.forEach((k, v) { if (k.startsWith('p')) return; final o = m[k] ??= [0, 0, 0, 0]; for (var i = 0; i < 4; i++) { o[i] += v[i]; } }); } }
      File(env['DUMP']!).writeAsStringSync(jsonEncode(m));
    }
    print('打率${(tot[1] / tot[0]).toStringAsFixed(3)} 本${tot[2].toInt()} 三振${(tot[3] * 100 / (tot[0] + tot[4])).toStringAsFixed(1)}% 四球${(tot[4] * 100 / (tot[0] + tot[4])).toStringAsFixed(1)}%');
  }, timeout: const Timeout(Duration(minutes: 60)));
}
