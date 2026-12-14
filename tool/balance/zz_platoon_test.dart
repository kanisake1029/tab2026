// ignore_for_file: avoid_print
// 左右のミートの偏りで、打率がどう変わるか。全野手のミートの平均（表示）を70にそろえ、3分の1ずつ「対右だけ高い・対左だけ高い・差なし」にして DAYS 日進める
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('platoon', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    a.myTeamId = a.teams.first.id;
    a.autoMode = true;
    a.onTeamChosen();
    final gap = double.parse(Platform.environment['GAP'] ?? '30'), days = int.parse(Platform.environment['DAYS'] ?? '150');
    final l = Player.leftShare;
    final bats = [for (final t in a.teams) ...t.players.where((p) => !p.isPitcher)]..sort((x, y) => y.power.compareTo(x.power)); // パワーが偏らないように並べて順に割り振る
    final kind = <String, int>{};
    for (var i = 0; i < bats.length; i++) {
      final k = i % 3;
      kind[bats[i].id] = k;
      final d = k == 0 ? gap : (k == 1 ? -gap : 0.0); // 対右 − 対左
      bats[i].contactRight = (70 + d * l).round();
      bats[i].contactLeft = (70 - d * (1 - l)).round();
    }
    print('左投手の割合 ${l.toStringAsFixed(3)}');
    for (var d = 0; d < days && !a.seasonOver; d++) { a.playNextDay(); }
    final name = ['対右だけ高い', '対左だけ高い', '差なし'];
    for (var k = 0; k < 3; k++) {
      var ab = 0, h = 0, hr = 0;
      for (final p in bats.where((p) => kind[p.id] == k)) { ab += p.seasonStats.atBats; h += p.seasonStats.hits; hr += p.seasonStats.homeRuns; }
      final e = bats.firstWhere((p) => kind[p.id] == k);
      print('${name[k]}（対右${e.contactRight} 対左${e.contactLeft} 表示${e.contact}） 打数$ab 打率${(h / ab).toStringAsFixed(3)} 本塁打/600打数${(hr * 600 / ab).toStringAsFixed(1)}');
    }
    a.updateLeftShare();
    print('実際の左投手の割合（投球回） ${Player.leftShare.toStringAsFixed(3)}');
  }, timeout: const Timeout(Duration(minutes: 30)));
}
