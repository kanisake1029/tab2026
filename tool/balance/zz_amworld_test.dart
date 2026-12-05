// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
// アマチュア球界の顔ぶれ：区分ごとのチーム数・選手数・ドラフトの学年の選手と、見つかっている数
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/amateur_scout.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('amworld', () async {
    SharedPreferences.setMockInitialValues({});
    final env = Platform.environment;
    final tmp = File('${Directory.systemTemp.path}/s25_aw_$pid.sqlite');
    await File(env['DB'] ?? 'backup/s25_20261206_slot1.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(NativeDatabase(tmp)));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 20)); }
    final w = a.amWorld!;
    print('年 ${w.year}  日付 ${a.currentDate}');
    for (final k in ['高校', '大学', '社会人']) {
      final ts = w.teams.where((t) => t.kind == k).toList();
      final ps = w.players.where((p) => w.team(p.teamId)?.kind == k).toList();
      final el = ps.where((p) => AmateurScout.eligible(p, w.team(p.teamId)!)).toList();
      final hid = ts.fold<int>(0, (s, t) => s + AmateurScout.hiddenOf(w, t));
      final gen = ts.fold<int>(0, (s, t) => s + t.gen);
      print('$k チーム${ts.length} 選手${ps.length} 指名できる学年${el.length}（見つかっている${el.where((p) => p.foundBy.isNotEmpty).length}） 今年の原石 $hid（発掘済み$gen） 強さ平均${(ts.fold<int>(0, (s, t) => s + t.strength) / ts.length).toStringAsFixed(1)}');
      final grades = <int, int>{};
      for (final p in ps) { grades[p.grade] = (grades[p.grade] ?? 0) + 1; }
      print('   学年 ${(grades.keys.toList()..sort()).map((g) => '$g年${grades[g]}').join(' ')}');
    }
  });
}
