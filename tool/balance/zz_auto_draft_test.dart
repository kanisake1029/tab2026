// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
// おまかせ指名（自球団）の人数：「全盛期までの年数×成長率」の分布と、基準ごとに何人になるか（DB＝セーブのコピー）
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/draft_engine.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('auto draft', () async {
    SharedPreferences.setMockInitialValues({});
    final env = Platform.environment;
    final tmp = File('${Directory.systemTemp.path}/s25_ad_$pid.sqlite');
    await File(env['DB'] ?? 'backup/s25_20261206_slot1_fixed3.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(NativeDatabase(tmp)));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 20)); }
    final my = a.myTeamId;
    final s0 = a.createDraftSession();
    final known = s0.pool.where((p) => p.knownTo(my)).toList()..sort((x, y) => s0.myValue(y).compareTo(s0.myValue(x)));
    print('自球団が知る候補 ${known.length}人 支配下の空き ${s0.slots[my]}');
    for (final th in [12.0, 15.0]) {
      final l = known.where((p) => s0.myValue(p) >= th).toList();
      print('基準$th以上 ${l.length}人（${['高校', '大学', '社会人', '独立'].map((c) => '$c${l.where((p) => p.category == c).length}').join(' ')}）');
    }
    print('上位：${[for (final p in known.take(15)) '${p.player.registeredName}${p.player.age}歳 ${p.category} 才${p.talentLo}向${p.ambitionLo} ${s0.myValue(p).toStringAsFixed(1)}'].join('、')}');
    for (final th in [12.0, 15.0]) {
      DraftSession.myPickMin = th;
      final s = a.createDraftSession();
      s.runAll();
      final mine = s.picks.where((p) => p.teamId == my).toList();
      print('基準$th でおまかせ：本指名${mine.where((p) => !p.ikusei).length}人 育成${mine.where((p) => p.ikusei).length}人');
      if (th == 15.0) {
        print('  順番：${[for (final p in mine) '${p.label} ${p.prospect.player.registeredName}(${s.myValue(p.prospect).toStringAsFixed(1)})'].join('、')}');
        print('  続けられる ${s.canContinueIkusei}');
        s.continueIkusei();
        print('  続き：${s.stage} 育成${s.round}巡目 番=${s.currentTeamId == my}');
        s.pick(s.pool.firstWhere((p) => p.knownTo(my)));
        print('  1人取った：${s.picks.last.label}（${s.picks.last.teamId == my}）  次も自球団 ${s.myTurn}');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
