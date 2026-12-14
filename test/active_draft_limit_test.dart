import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/draft_engine.dart';
import 'package:npb_pennant_app/engine/roster_engine.dart';
import 'package:npb_pennant_app/engine/transfer_engine.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('現役ドラフト：支配下が70人の球団どうしでも、終わったあと70人を超えない', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    // 全球団を支配下70人にそろえる（育成の選手も候補に入るよう、在籍の年数を足す）
    for (final t in a.teams) {
      var i = 0;
      while (RosterEngine.shihaikaCount(t) < RosterEngine.maxShihaika) {
        final src = t.players.firstWhere((p) => !p.ikusei);
        t.players.add(Player.fromJson({...src.toJson(), 'id': '${t.id}_x${i++}'}));
      }
      // 育成の選手も候補に入るようにする
      for (var k = 0; k < 10; k++) {
        t.players.add(Player.fromJson({...t.players[k].toJson(), 'id': '${t.id}_ik$k', 'ikusei': true, 'proYears': 3, 'age': 21, 'faService': 0}));
      }
    }
    for (final fullTeams in [12, 11, 6, 1]) {
      // 70人の球団の数を変える（残りは60人）
      for (final t in a.teams.skip(fullTeams)) {
        while (RosterEngine.shihaikaCount(t) > 60) {
          t.players.remove(t.players.lastWhere((p) => !p.ikusei));
        }
      }
      var ik = 0, total = 0;
      // 選び方を変えても（先頭・末尾・支配下を優先）超えない
      final rnd = Random(1);
      for (final pick in <Player? Function(List<Player>)>[(c) => c.firstOrNull, (c) => c.lastOrNull, (c) => c.where((p) => !p.ikusei).firstOrNull ?? c.firstOrNull, (c) => c.where((p) => p.ikusei).firstOrNull ?? c.firstOrNull, for (var k = 0; k < 40; k++) (c) => c.isEmpty ? null : c[rnd.nextInt(c.length)]]) {
        final n = {for (final t in a.teams) t.id: RosterEngine.shihaikaCount(t)};
        for (final (from, to, p) in TransferEngine.runActiveDraft(a.teams, 2027, (t, c) => pick(c))) {
          total++;
          if (p.ikusei) {
            ik++;
            continue;
          }
          n[from.id] = n[from.id]! - 1;
          n[to.id] = n[to.id]! + 1;
        }
        expect(n.values.every((x) => x <= RosterEngine.maxShihaika), true, reason: '$n');
      }
      expect(total, greaterThan(44 * 10), reason: 'ほとんどの球団が1人ずつ指名できる');
      expect(total - ik, greaterThan(total ~/ 4), reason: '70人どうしでも支配下の選手が動く');
      if (fullTeams < 12) expect(ik, greaterThan(0), reason: '育成の選手も動く条件で確かめている');
    }
  });

  test('独立リーグの球団名の付け直しで、他リーグの球団名は変わらない', () {
    expect(DraftEngine.renameIndep('シンシナティ・スターズから'), 'シンシナティ・スターズから');
    expect(DraftEngine.renameIndep('シンシナティ・ステラーズから'), 'シンシナティ・スターズから');
    expect(DraftEngine.renameIndep('ブルースターズ'), 'ブルースターズ');
    expect(DraftEngine.renameIndep('青葉スターズ'), '青葉ステラーズ');
  });
}
