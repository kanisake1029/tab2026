import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/growth_engine.dart';
import 'package:npb_pennant_app/engine/growth_gap.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 成長の新旧の差の上乗せ（スロット1に1度だけ）：全盛期を過ぎた選手には足さない・守れない位置はそのまま・45 未満は 45 に
void main() {
  test('成長の差の上乗せ', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 20)); }
    final all = a.teams.expand((t) => t.players).toList();
    final old = all.firstWhere((p) => GrowthEngine.phaseOf(p) == GrowthPhase.decline);
    expect(GrowthGap.amount(old).$1, 0);
    final young = all.firstWhere((p) => !p.isPitcher && GrowthEngine.phaseOf(p) == GrowthPhase.developing && p.growthRate >= 1.0);
    final (add, _) = GrowthGap.amount(young);
    expect(add, greaterThan(1.0));
    young.eye = 30;
    final c0 = young.contactLeft, cantPlay = young.fieldP;
    GrowthGap.apply(young);
    expect(young.eye, greaterThanOrEqualTo(45));
    expect(young.contactLeft, (c0 + add.round()).clamp(1, 100));
    expect(young.fieldP, cantPlay <= 1 ? cantPlay : greaterThanOrEqualTo(cantPlay));
  });
}
