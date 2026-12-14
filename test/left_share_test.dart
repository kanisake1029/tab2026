import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('ミートの平均は左投手と対戦する割合で重みづけし、割合は昨季の投球回から出す', () async {
    SharedPreferences.setMockInitialValues({});
    Player.leftShare = 0.5; // ほかのスロットの値が残っていても
    final db = AppDatabase(NativeDatabase.memory());
    final a = AppState(db);
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    final first = Player.leftShare;
    expect(first, inInclusiveRange(0.15, 0.45)); // はじめ：今の投手の顔ぶれから
    a.updateLeftShare();
    expect(Player.leftShare, closeTo(first, 1e-9));
    final bat = a.teams.first.players.firstWhere((p) => !p.isPitcher)..contactLeft = 55..contactRight = 85;
    expect(bat.contact, (55 * Player.leftShare + 85 * (1 - Player.leftShare)).round());
    final pits = [for (final t in a.teams) ...t.players.where((p) => p.isPitcher)];
    expect(bat.contactVs(pits.firstWhere((p) => p.throws == 'L')), 55);
    expect(bat.contactVs(pits.firstWhere((p) => p.throws != 'L')), 85);
    // 投球回の 25% が左投手
    for (final p in pits) { p.seasonStats.inningsPitched = 0; }
    pits.firstWhere((p) => p.throws == 'L').seasonStats.inningsPitched = 1000;
    pits.firstWhere((p) => p.throws != 'L').seasonStats.inningsPitched = 3000;
    a.updateLeftShare();
    expect(Player.leftShare, closeTo(0.25, 1e-9));
    // 保存して、読み直しても同じ
    await a.saveData();
    Player.leftShare = 0.5;
    await a.loadData();
    expect(Player.leftShare, closeTo(0.25, 1e-3));
    await db.close();
  });
}
