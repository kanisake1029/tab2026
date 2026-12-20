import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/roster_engine.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 中継ぎの役割（何人でも）と、CPU 球団の起用の固定
void main() {
  late AppState a;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    a.myTeamId = a.teams.first.id;
  });

  test('以前のセーブ（[7回, 8回, 9回]）は 抑え1・セットアッパー2 になり、保存して読み直しても同じ', () {
    final t = a.leagueTeams[1];
    final j = t.toJson()..remove('pitcherRoles');
    j['winningPattern'] = [t.players[10].id, t.players[11].id, t.players[12].id];
    final t2 = Team.fromJson(j, Player.fromJson);
    // 1軍にいない投手の役割は自動で外れることがあるので、1軍にいる前提で確かめる
    final wp = (j['winningPattern'] as List).cast<String>();
    if (wp.every(t2.roster1G.contains)) {
      expect(t2.roleIds(Team.roleCloser), [wp[2]]);
      expect(t2.roleIds(Team.roleSetup), [wp[1], wp[0]]);
    }
    final t3 = Team.fromJson(t2.toJson(), Player.fromJson);
    expect(t3.pitcherRoles, t2.pitcherRoles);
  });

  test('役割には何人でも入れられ、順番を指定できる', () {
    final t = Team(id: 'X', name: 'X', league: 'CL');
    t.setRole('a', Team.roleSetup);
    t.setRole('b', Team.roleSetup);
    t.setRole('c', Team.roleSetup);
    t.setRole('d', Team.roleSetup, index: 0);
    t.setRole('e', Team.roleLong);
    expect(t.roleIds(Team.roleSetup), ['d', 'a', 'b', 'c']);
    t.setRole('c', Team.roleLeft);
    expect(t.roleIds(Team.roleSetup), ['d', 'a', 'b']);
    expect(t.roleIds(Team.roleLeft), ['c']);
    t.clearRole('a');
    expect(t.winningPattern, ['d', 'b']);
  });

  test('固定した打順・先発・役割は、CPU の組み直しのあとも残る', () {
    final t = a.leagueTeams.firstWhere((x) => x.id != a.myTeamId);
    RosterEngine.cpuReassign(t, rnd: Random(1));
    final healthy = t.players.where((p) => !p.ikusei && !p.isInjuredOut).toList();
    // 1軍にいない野手を4番・遊撃で固定、いちばん弱い投手を抑えで固定、2軍の投手を先発3番手で固定
    final bat = (healthy.where((p) => !p.isPitcher && !t.roster1G.contains(p.id)).toList()..sort((x, y) => x.ovr.compareTo(y.ovr))).first;
    final pens = healthy.where((p) => p.isPitcher && !t.roster1G.contains(p.id)).toList()..sort((x, y) => x.ovr.compareTo(y.ovr));
    final closer = pens[0], starter = pens[1];
    t.cpuLocks[bat.id] = 'L:3:遊';
    t.setRole(closer.id, Team.roleCloser);
    t.cpuLocks[closer.id] = 'P:${Team.roleCloser}';
    t.cpuLocks[starter.id] = 'R:2';
    for (var k = 0; k < 3; k++) {
      RosterEngine.cpuReassign(t, rnd: Random(k + 5));
      expect(t.lineup[3].playerId, bat.id);
      expect(t.lineup[3].position, '遊');
      expect(t.lineup.length, 9);
      expect(t.lineup.map((l) => l.position).toSet().length, 9);
      expect(t.rotation[2], starter.id);
      expect(t.roleIds(Team.roleCloser), [closer.id]);
      expect(t.roster1G, containsAll([bat.id, closer.id, starter.id]));
      expect(t.roster1G.length, lessThanOrEqualTo(RosterEngine.max1G));
    }
    // CPU の組み直しで、ロングや敗戦処理などの役割も付く
    expect(t.roleIds(Team.roleSetup).length, greaterThanOrEqualTo(2));
    expect(t.roleIds(Team.roleLong), isNotEmpty);
  });

  test('役割のある球団で試合を進めても止まらない', () {
    a.autoMode = true;
    // 公式戦が30日ぶん進むまで（開幕前から始まることがある）
    var played = 0;
    for (var d = 0; d < 250 && played < 30; d++) {
      final before = a.matches.where((m) => m.isPlayed && m.matchType == 'LEAGUE').length;
      a.playNextDay();
      if (a.matches.where((m) => m.isPlayed && m.matchType == 'LEAGUE').length > before) played++;
    }
    var holds = 0, saves = 0;
    for (final t in a.leagueTeams) {
      for (final p in t.players) {
        holds += p.seasonStats.holds;
        saves += p.seasonStats.saves;
      }
    }
    expect(saves, greaterThan(0));
    expect(holds, greaterThan(0));
  });
}
