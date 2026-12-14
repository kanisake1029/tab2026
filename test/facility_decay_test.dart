import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/facility_engine.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() => FacilityEngine.leagueBio = 0);

  test('ラボは平均との差で効く', () {
    FacilityEngine.leagueBio = 5;
    expect(FacilityEngine.labMult(5, 'power'), 1.0);
    expect(FacilityEngine.labMult(0, 'power'), closeTo(0.8, 1e-9));
    FacilityEngine.leagueBio = 0;
    expect(FacilityEngine.labMult(5, 'power'), 1.25);
    FacilityEngine.leagueBio = 3;
    expect(FacilityEngine.labMult(0, 'run'), 1.0); // 対象でない能力
  });

  test('老朽化は 1 Lv ずつ、0 で止まる', () {
    final lv = {'bio': 5, 'medical': 1, 'scout': 0};
    expect(FacilityEngine.decay(lv), ['bio', 'medical']);
    expect(lv, {'bio': 4, 'medical': 0, 'scout': 0});
  });

  test('投資するとリーグ平均に反映される', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    a.myTeamId = a.teams.first.id;
    expect(FacilityEngine.leagueBio, 0);
    expect(a.buildFacility('bio'), isNull);
    expect(FacilityEngine.leagueBio, closeTo(1 / a.leagueTeams.length, 1e-9));
    expect(FacilityEngine.labEffect(a.finOf(a.teams.first).fac('bio')), greaterThan(1.04));
  });
}
