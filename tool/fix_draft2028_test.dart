// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
// 実機のスロット1（2028年）の、まだ行っていないドラフトだけに当てる一度きりの直し（2026-12-05）。
//  ① 候補の区分（高校・大学・社会人・独立）を、実際の過去10年の指名の比率にそろえる（AppState.balanceProspectMix。★は残す）
//  ② 全候補の才能・向上心を正確に分かるようにする（Prospect.reveal。このドラフトのあいだ、調査で幅を付け直さない）
//  IN＝元のセーブ、OUT＝書き出す先
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';


void main() {
  test('fix draft 2028', () async {
    final env = Platform.environment;
    if (env['TOTAL'] != null) OffseasonOps.prospectMixTotal = int.parse(env['TOTAL']!);
    File(env['IN']!).copySync(env['OUT']!);
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase(File(env['OUT']!))));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    final y = a.prospects.isEmpty ? 0 : a.prospects.first.year;
    print('日付 ${a.currentDate}  ドラフト済みの年 ${a.draftDoneYear}  候補の年 $y  候補 ${a.prospects.length}人');
    expect(y > a.draftDoneYear, isTrue, reason: 'まだ行っていないドラフトの候補');
    Map<String, int> count() {
      final m = <String, int>{};
      for (final p in a.prospects) {
        m[p.category] = (m[p.category] ?? 0) + 1;
      }
      return m;
    }

    final my = a.myTeamId;
    print('直す前 ${count()}  自球団が知っている ${a.prospects.where((p) => p.knownTo(my)).length}人');
    final added = a.topUpUniversityProspects();
    print('大学の候補を $added人 増やした ${count()}');
    final removed = a.balanceProspectMix();
    final keep = a.prospects.where((p) => p.category == '独立').map((p) => p.id).toSet();
    for (final p in a.prospects) {
      p.reveal();
    }
    print('直した後 ${count()}  自球団が知っている ${a.prospects.where((p) => p.knownTo(my)).length}人  （$removed人が志望届を出さなかった扱い。★${a.prospects.where((p) => p.watched).length}人はすべて残る）');
    expect(a.prospects.every((p) => p.revealed && p.talentLo == p.player.talent && p.ambitionHi == p.player.ambition), isTrue);
    await a.saveData();
    await a.db.close();

    // 読み直して、直したとおりに残っているか
    final b = AppState(AppDatabase(NativeDatabase(File(env['OUT']!))));
    while (!b.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    expect(b.prospects.length, a.prospects.length);
    expect(b.prospects.where((p) => p.category == '独立').length, keep.length);
    expect(b.prospects.every((p) => p.revealed && p.talentLo == p.player.talent && p.ambitionLo == p.player.ambition), isTrue);
    expect(b.currentDate, a.currentDate);
    final known = {for (final k in ['高校', '大学', '社会人', '独立']) k: b.prospects.where((p) => p.category == k && p.knownTo(b.myTeamId)).length};
    print('自球団が知る候補 ${known.values.fold<int>(0, (s, v) => s + v)}人 $known');
    print('読み直し OK：候補 ${b.prospects.length}人、日付 ${b.currentDate}');
    await b.db.close();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
