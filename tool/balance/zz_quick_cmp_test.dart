// ignore_for_file: avoid_print
// 簡易の試合計算（他リーグ用 QuickGame）を NPB の選手どうしで回し、本物の試合計算（MatchSimulator）の結果と比べる。
//  同じ選手が日本と海外で別人のような成績にならないように、能力ごとの打率・本塁打を合わせるための検証。
//  本物の側は zz_avg_drop_test（DAYS=60）の「パワー×弾道」「ミート」の表と比べる
import 'dart:io';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/quick_game.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('quick vs full', () async {
    SharedPreferences.setMockInitialValues({});
    final tmp = File('${Directory.systemTemp.path}/s25_quick_$pid.sqlite');
    await File(Platform.environment['DB'] ?? 'backup/s25_20261206_slot1_fixed3.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(NativeDatabase(tmp)));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    final st = <String, PlayerStats>{};
    PlayerStats s(Player p) => st.putIfAbsent(p.id, () => PlayerStats());
    QuickSide side(Team t, int k) {
      final pm = {for (final p in t.players) p.id: p};
      final lineup = [for (final e in t.lineup) if (pm[e.playerId] != null && !pm[e.playerId]!.isPitcher) pm[e.playerId]!];
      final rot = [for (final id in t.rotation.take(t.rotationCount)) if (pm[id] != null) pm[id]!];
      final pen = [for (final id in t.roster1G) if (pm[id] != null && pm[id]!.isPitcher && !rot.contains(pm[id])) pm[id]!]..sort((x, y) => y.ovr.compareTo(x.ovr));
      return QuickSide(lineup, rot[k % rot.length], pen.skip(1).toList(), pen.isEmpty ? null : pen.first);
    }

    final env = Platform.environment;
    if (env['SOB'] != null) QuickGame.soBase = double.parse(env['SOB']!);
    if (env['HITB'] != null) QuickGame.hitBase = double.parse(env['HITB']!);
    if (env['HRB'] != null) QuickGame.hrBase = double.parse(env['HRB']!);
    if (env['HRP'] != null) QuickGame.hrPowK = double.parse(env['HRP']!);
    if (env['HRT'] != null) QuickGame.hrTrajK = double.parse(env['HRT']!);
    final r = Random(7);
    final g = QuickGame(r, s);
    for (var day = 0; day < int.parse(Platform.environment['GAMES'] ?? '143'); day++) {
      final ts = List.of(npb)..shuffle(r);
      for (var i = 0; i + 1 < ts.length; i += 2) {
        g.play(side(ts[i], day), side(ts[i + 1], day));
      }
    }
    final bs = [for (final t in npb) for (final p in t.players) if (!p.isPitcher && (st[p.id]?.atBats ?? 0) >= 90) p];
    var ab = 0, h = 0, hr = 0, so = 0, bb = 0;
    for (final x in st.values) {
      ab += x.atBats; h += x.hits; hr += x.homeRuns; so += x.strikeouts; bb += x.walks;
    }
    final pa = ab + bb;
    print('簡易 全体 打率${(h / ab).toStringAsFixed(3)} 本%${(hr / pa * 100).toStringAsFixed(2)} 三振%${(so / pa * 100).toStringAsFixed(1)} 四球%${(bb / pa * 100).toStringAsFixed(1)}');
    int paOf(Player p) => st[p.id]!.atBats + st[p.id]!.walks + st[p.id]!.sacFlies;
    for (final lo in [50, 60, 65, 70, 75, 80, 85, 90]) {
      final hi = lo == 50 ? 60 : (lo == 90 ? 101 : lo + 5);
      final row = StringBuffer('簡易 パワー$lo-${hi - 1}:');
      for (final tr in [1, 2, 3, 4]) {
        final gg = bs.where((p) => p.power >= lo && p.power < hi && p.trajectory == tr).toList();
        final n = gg.fold<int>(0, (x, p) => x + paOf(p));
        final hh = gg.fold<int>(0, (x, p) => x + st[p.id]!.homeRuns);
        row.write(' 弾$tr ${gg.length}人 ${n == 0 ? '-' : (hh / n * 600).toStringAsFixed(1)}');
      }
      print(row);
    }
    for (final lo in [50, 60, 65, 70, 75, 80, 85, 90]) {
      final hi = lo == 50 ? 60 : (lo == 90 ? 101 : lo + 5);
      final gg = bs.where((p) => p.contact >= lo && p.contact < hi).toList();
      final ab2 = gg.fold<int>(0, (x, p) => x + st[p.id]!.atBats);
      final h2 = gg.fold<int>(0, (x, p) => x + st[p.id]!.hits);
      final so2 = gg.fold<int>(0, (x, p) => x + st[p.id]!.strikeouts);
      print('簡易 ミート$lo-${hi - 1}: ${gg.length}人 打率${ab2 == 0 ? '-' : (h2 / ab2).toStringAsFixed(3)} 三振/打数${ab2 == 0 ? '-' : (so2 / ab2).toStringAsFixed(3)}');
    }
  }, timeout: const Timeout(Duration(minutes: 30)));
}
