import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:npb_pennant_app/engine/field_time.dart';
import 'package:npb_pennant_app/models/player.dart';

/// 走塁・送球の時間の一覧（実際の計測と見比べる）
void main() {
  test('走塁と送球の時間', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final base = a.teams.first.players.first.toJson();
    Player mk(int run, int arm) => Player.fromJson({...base, 'id': 'x$run$arm', 'run': run, 'arm': arm, 'throwAccuracy': 60})..run = run..arm = arm;
    for (final r in [40, 50, 60, 70, 80, 90]) {
      final p = mk(r, 60);
      // ignore: avoid_print
      print('走力$r 一塁(右)${Running.batterTo1B(p, lefty: false).toStringAsFixed(2)} 二塁打${Running.batterToBase(p, 2, lefty: false).toStringAsFixed(2)} 三塁打${Running.batterToBase(p, 3, lefty: false).toStringAsFixed(2)}'
          ' 二塁→本塁(リード5m)${Running.runnerTo(p, from: 2, lead: 5, to: 4, react: 0, v0: 2.5).toStringAsFixed(2)} 一塁→三塁(3.5m)${Running.runnerTo(p, from: 1, lead: 3.5, to: 3, react: 0, v0: 2.5).toStringAsFixed(2)} 一塁→本塁${Running.runnerTo(p, from: 1, lead: 3.5, to: 4, react: 0, v0: 2.5).toStringAsFixed(2)}');
    }
    for (final a in [40, 60, 80, 100]) {
      final p = mk(60, a);
      final f = [for (final d in [40.0, 60.0, 77.0, 90.0]) '${d.toInt()}m:${ThrowStyle.flight(d, ThrowStyle.crowHop.speed * ThrowStyle.armFactor(p)).toStringAsFixed(2)}'].join(' ');
      // ignore: avoid_print
      print('肩$a 遠投 ${(ThrowStyle.crowHop.speed * ThrowStyle.armFactor(p) * 3.6).toStringAsFixed(0)}km 握り替え${ThrowStyle.crowHop.transferOf(p).toStringAsFixed(2)} 飛ぶ時間 $f');
    }
  });
}
