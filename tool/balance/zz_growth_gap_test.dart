// ignore_for_file: avoid_print
// 成長の新旧の差：同じ選手（TJ= の球団データ。無ければ今の版で作って TJOUT= に書く）を、1シーズン分の試合と練習で育て、能力ごとの伸びを JSON 行で OUT= に書く。
// main と v1.0.4.test の両方で動かして、同じ選手の伸びを比べる（スロット1の上乗せの量を出すため）
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/growth_engine.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void setLeagueRate(List<Team> teams) { final l = [for (final t in teams) for (final p in t.players) if (t.roster1G.contains(p.id)) p.growthRate]; GrowthEngine.leagueRate = l.reduce((a, b) => a + b) / l.length; }

void main() {
  test('growth gap', () async {
    SharedPreferences.setMockInitialValues({});
    const tj = String.fromEnvironment('TJ'), tjOut = String.fromEnvironment('TJOUT'), out = String.fromEnvironment('OUT', defaultValue: 'gap.jsonl');
    List<Team> teams;
    if (tj.isNotEmpty) {
      teams = [for (final j in jsonDecode(File(tj).readAsStringSync()) as List) Team.fromJson((j as Map).cast<String, dynamic>(), Player.fromJson)];
    } else {
      final a = AppState(AppDatabase(NativeDatabase.memory()));
      while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 20)); }
      teams = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
      if (tjOut.isNotEmpty) File(tjOut).writeAsStringSync(jsonEncode([for (final t in teams) t.toJson()]));
    }
    setLeagueRate(teams);
    double fr(Player p, GrowthStat s) => s.get(p) + (p.exp[s.key] ?? 0) / GrowthEngine.needExp(s, s.get(p)) * s.step;
    final before = {for (final t in teams) for (final p in t.players) p.id: {for (final s in GrowthEngine.allStatsOf(p)) s.key: fr(p, s)}};
    for (final t in teams) {
      final starters = t.rotation.where((x) => x.isNotEmpty).toSet(), lineup = t.lineup.map((e) => e.playerId).toSet();
      for (final p in t.players) {
        final first = t.roster1G.contains(p.id);
        if (p.isPitcher) {
          final st = starters.contains(p.id);
          final n = first ? (st ? 24 : 50) : 20;
          for (var i = 0; i < n; i++) { GrowthEngine.gameExp(p, first ? 1.0 : 0.5, innings: st || !first ? 6 : 1); }
        } else {
          final n = first ? (lineup.contains(p.id) ? 140 : 70) : 100;
          for (var i = 0; i < n; i++) { GrowthEngine.gameExp(p, first ? 1.0 : 0.5); }
        }
      }
    }
    GrowthEngine.advanceDays(teams, DateTime(2026, 2, 1), DateTime(2026, 11, 30));
    final f = File(out)..writeAsStringSync('');
    for (final t in teams) {
      for (final p in t.players) {
        final b = before[p.id]!;
        f.writeAsStringSync('${jsonEncode({'id': p.id, 'team': t.shortName, 'age': p.age, 'pit': p.isPitcher, 'talent': p.talent, 'ambition': p.ambition, 'gr': p.growthRate, 'phase': GrowthEngine.phaseOf(p).name, 'first': t.roster1G.contains(p.id), 'b': b, 'a': {for (final s in GrowthEngine.allStatsOf(p)) s.key: fr(p, s)}})}\n', mode: FileMode.append);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 30)));
}
