// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
// ドラフト候補の区分（高校・大学・社会人・独立）の人数比を、ドラフトの前日（10/30）まで進めて測る。
//  基準：実際の過去10年（2017〜2026年）の指名 高校41%・大学35%・社会人13%・独立11%（支配下＋育成）
//  DB=new なら新しい世界（開幕から）、それ以外はセーブのコピー
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('prospect mix', () async {
    SharedPreferences.setMockInitialValues({});
    final env = Platform.environment;
    final isNew = env['DB'] == 'new';
    final tmp = File('${Directory.systemTemp.path}/s25_pm_$pid.sqlite');
    if (!isNew) await File(env['DB'] ?? 'backup/s25_20261201b_slot1_fixed.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(isNew ? NativeDatabase.memory() : NativeDatabase(tmp)));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 20)); }
    if (isNew) a.myTeamId = a.teams.firstWhere((t) => t.league == 'CL').id;
    String mix(Iterable p) {
      final m = <String, int>{};
      for (final x in p) { m[x.category] = (m[x.category] ?? 0) + 1; }
      final n = m.values.fold<int>(0, (s, v) => s + v);
      return '${n}人 ${[for (final k in ['高校', '大学', '社会人', '独立']) '$k${m[k] ?? 0}(${((m[k] ?? 0) * 100 / (n == 0 ? 1 : n)).round()}%)'].join(' ')}';
    }
    print('開始 ${a.currentDate} 候補 ${mix(a.prospects)}');
    var g = 0;
    while (!(a.currentDate.month == 10 && a.currentDate.day >= 30) && g++ < 400) {
      a.playNextDay();
      if (a.currentDate.day == 1) print('${a.currentDate.month}/1 候補 ${mix(a.prospects)}  自球団が知る ${mix(a.prospects.where((p) => p.knownTo(a.myTeamId)))}');
    }
    print('10/30 候補 ${mix(a.prospects)}');
    print('10/30 自球団が知る ${mix(a.prospects.where((p) => p.knownTo(a.myTeamId)))}');
    // CPU と同じ考え方で全球団おまかせ → 指名された人の区分
    final s = a.createDraftSession();
    s.runAll();
    print('指名 支配下 ${mix(s.picks.where((p) => !p.ikusei).map((p) => p.prospect))}');
    print('指名 育成 ${mix(s.picks.where((p) => p.ikusei).map((p) => p.prospect))}');
    print('指名 計 ${mix(s.picks.map((p) => p.prospect))}');
  }, timeout: const Timeout(Duration(minutes: 40)));
}
