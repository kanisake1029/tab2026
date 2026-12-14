import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/coach_engine.dart';
import 'package:npb_pennant_app/engine/growth_engine.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('コーチの倍率：リーグ平均で1.0、最大1.2、全球団が同じ良さなら1.0', () {
    expect(CoachEngine.relative(1.0, 1.0), 1.0);
    expect(CoachEngine.relative(2.3, 2.3), 1.0);
    expect(CoachEngine.relative(2.3, 1.0), 1.2);
    expect(CoachEngine.relative(0.3, 1.0), 0.9);
  });

  test('成長率の平均は、今の1軍の選手から出す', () async {
    SharedPreferences.setMockInitialValues({});
    GrowthEngine.leagueRate = 9; // ほかのスロットの値が残っていても出し直す
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    final ps = [for (final t in a.leagueTeams) for (final p in t.players) if (t.roster1G.contains(p.id)) p];
    expect(GrowthEngine.leagueRate, closeTo(ps.fold(0.0, (x, p) => x + p.growthRate) / ps.length, 0.02));
    expect(ps.fold(0.0, (x, p) => x + GrowthEngine.rate(p)) / ps.length, closeTo(GrowthEngine.rateLevel, 0.02));
    GrowthEngine.leagueRate = 0;
  });
}
