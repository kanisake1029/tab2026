import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/abroad_stats.dart';
import 'package:npb_pennant_app/engine/career_engine.dart';
import 'package:npb_pennant_app/engine/pre_career.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Initial JP players are university-assumed with unique regular draft ranks by OVR', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory(), false));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    addTearDown(app.db.close);

    final rankRe = RegExp(r'^(\d{4})年ドラフト(\d+)位$');
    for (final t in app.teams) {
      final byYear = <String, List<Player>>{};
      for (final p in t.players) {
        if (p.nationality == '海外' || p.joinedInGame) continue;
        expect(p.draftType, equals('B'));
        final expectedProYears = max(2, p.age - 22);
        expect(p.proYears, equals(expectedProYears), reason: '${p.registeredName} age=${p.age}');
        final m = rankRe.firstMatch(p.draftInfo);
        if (m == null) fail('${p.registeredName} draftInfo=${p.draftInfo}');
        expect(int.parse(m.group(1)!), lessThanOrEqualTo(2024));
        expect(p.draftInfo.contains('育成'), isFalse);
        byYear.putIfAbsent(m.group(1)!, () => []).add(p);
      }
      for (final e in byYear.entries) {
        final ranks = <int, Player>{};
        for (final p in e.value) {
          final r = int.parse(rankRe.firstMatch(p.draftInfo)!.group(2)!);
          expect(ranks.containsKey(r), isFalse, reason: 'Duplicate rank $r in ${t.id} ${e.key}');
          ranks[r] = p;
        }
        for (var r = 1; r <= e.value.length; r++) {
          expect(ranks.containsKey(r), isTrue);
          if (r > 1) {
            expect(ranks[r - 1]!.ovr, greaterThanOrEqualTo(ranks[r]!.ovr));
          }
        }
      }
    }
  });

  test('CareerEngine, AbroadStats, and PreCareer zero-game rows are balanced and complete', () {
    final vet = Player(
      id: 'C0_P99',
      isPitcher: false,
      firstName: '太郎',
      lastName: 'ベテラン',
      age: 36,
      proYears: 14,
      contactLeft: 82,
      contactRight: 84,
      power: 86,
      eye: 75,
      run: 60,
    );
    final years = CareerEngine.estimateYears(vet);
    expect(years.length, 13);
    for (final y in years) {
      expect(y.games, lessThanOrEqualTo(143));
      expect(y.battingAverage, lessThanOrEqualTo(0.360));
      expect(y.homeRuns, lessThanOrEqualTo(48));
    }

    final foreign = Player(
      id: 'F1',
      isPitcher: false,
      firstName: 'マイク',
      lastName: 'テスト',
      nationality: '海外',
      age: 28,
      contactLeft: 76,
      contactRight: 78,
      power: 80,
      eye: 70,
    );
    final (_, fs) = AbroadStats.generateForeign(foreign, 'KBO', 2025, 1.0, Random(42), avgAdj: 0.020, eraAdj: 0.4, hrMul: 1.05);
    expect(fs.battingAverage, lessThanOrEqualTo(0.350));

    // Zero 1G games still produces PreYear rows for each pre-2026 season
    final zeroPre = PreCareer.split(vet, PlayerStats(), 2023, 3, 'C0');
    expect(zeroPre.length, 3);
    expect(zeroPre.every((y) => y.stats.games == 0), isTrue);
  });
}
