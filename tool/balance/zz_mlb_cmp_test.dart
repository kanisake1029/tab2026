// ignore_for_file: avoid_print
// NPB と MLB・3A の能力の比べ（セーブのコピー）：スタメン級の打者・投手の平均、元 NPB 選手の日米の成績
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/other_league_engine.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

double avg(Iterable<num> l) => l.isEmpty ? 0 : l.reduce((x, y) => x + y) / l.length;
String b(List<Player> l) => '${l.length}人 ミート${avg(l.map((p) => p.contact)).toStringAsFixed(1)} パワー${avg(l.map((p) => p.power)).toStringAsFixed(1)} 弾道${avg(l.map((p) => p.trajectory)).toStringAsFixed(2)}(値${avg(l.map((p) => p.trajectoryVal)).toStringAsFixed(1)}) 選球${avg(l.map((p) => p.eye)).toStringAsFixed(1)} 走${avg(l.map((p) => p.run)).toStringAsFixed(1)} 守${avg(l.map((p) => p.catchSkill)).toStringAsFixed(1)} OVR${avg(l.map((p) => p.ovr)).toStringAsFixed(1)}';
String pi(List<Player> l) => '${l.length}人 球速${avg(l.map((p) => p.velocity)).toStringAsFixed(1)}(norm${avg(l.map((p) => p.velocityNorm)).toStringAsFixed(1)}) 球威${avg(l.map((p) => p.pitchPower)).toStringAsFixed(1)} 制球${avg(l.map((p) => p.control)).toStringAsFixed(1)} OVR${avg(l.map((p) => p.ovr)).toStringAsFixed(1)}';
String st(PlayerStats s) => s.atBats > 0 ? '打数${s.atBats} 打率${(s.hits / s.atBats).toStringAsFixed(3)} 本${s.homeRuns}' : (s.inningsPitched > 0 ? '回${s.inningsPitched ~/ 3} 防${s.era.toStringAsFixed(2)}' : '-');

void main() {
  test('mlb cmp', () async {
    SharedPreferences.setMockInitialValues({});
    final tmp = File('${Directory.systemTemp.path}/s25_mlb_$pid.sqlite');
    await File(Platform.environment['DB'] ?? 'backup/s25_20261206_slot1_fixed3.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(NativeDatabase(tmp)));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    final nb = [for (final t in npb) for (final e in t.lineup) ...t.players.where((p) => p.id == e.playerId)];
    final np = [for (final t in npb) for (final id in t.roster1G) ...t.players.where((p) => p.id == id && p.isPitcher)];
    print('NPB スタメン ${b(nb)}');
    print('NPB 1軍投手 ${pi(np)}');
    final w = a.otherWorld!;
    for (final lg in ['MLB', 'AAA', 'AA', 'KBO']) {
      final ts = w.teamsOf(lg);
      final sides = ts.map(OtherLeagueEngine.side).toList();
      print('$lg スタメン ${b([for (final s in sides) ...s.lineup])}');
      print('$lg 投手    ${pi([for (final t in ts) ...t.players.where((p) => p.isPitcher)])}');
      final all = [for (final t in ts) for (final p in t.players) p.seasonStats];
      var ab = 0, h = 0, hr = 0;
      for (final s in all) { ab += s.atBats; h += s.hits; hr += s.homeRuns; }
      print('$lg 今季 打率${ab == 0 ? '-' : (h / ab).toStringAsFixed(3)} 本/打数${ab == 0 ? '-' : (hr / ab * 600).toStringAsFixed(1)}(600打数)');
    }
    print('--- 元NPB（今いるリーグ） ---');
    for (final t in w.teams) {
      for (final p in t.players.where((p) => w.fromNpb.containsKey(p.id))) {
        final lineup = OtherLeagueEngine.side(t).lineup.contains(p);
        print('${t.leagueId.padRight(4)} ${p.registeredName.padRight(8)} ${p.age}歳 ${p.isPitcher ? 'P' : p.mainPosition} ミ${p.contact} パ${p.power} 弾${p.trajectory} 選${p.eye} 走${p.run} 守${p.catchSkill} OVR${p.ovr}${lineup ? ' [スタメン]' : ''} | 今季 ${st(p.seasonStats)} | NPB通算 ${st(p.career)} | ${w.fromNpb[p.id]}');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 30)));
}
