// ignore_for_file: avoid_print
// おまかせで何年も進めて、スタメンの能力とリーグの成績の移り変わりを見る（1年 約7分。--dart-define=SEASONS=12）
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('long', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    a.myTeamId = a.teams.first.id;
    a.autoMode = true;
    a.onTeamChosen();
    for (var y = 0; y < const int.fromEnvironment('SEASONS', defaultValue: 12); y++) {
      var guard = 0;
      final st = [for (final t in a.teams) for (final l in t.lineup) ...t.players.where((p) => p.id == l.playerId && !p.isPitcher)];
      final pit = [for (final t in a.teams) for (final p in t.players) if (p.isPitcher && t.roster1G.contains(p.id)) p];
      double av(Iterable<int> v) => v.reduce((x, z) => x + z) / v.length;
      final pw = [for (final p in st) p.power], m = av(pw);
      final sd = sqrt(pw.fold(0.0, (x, v) => x + (v - m) * (v - m)) / pw.length);
      print('■${a.startYear} パワー 平均${m.toStringAsFixed(1)} ばらつき${sd.toStringAsFixed(1)} 80以上${pw.where((v) => v >= 80).length} 85以上${pw.where((v) => v >= 85).length} 90以上${pw.where((v) => v >= 90).length} ／ ミート${av(st.map((p) => p.contact)).toStringAsFixed(1)} 年齢${av(st.map((p) => p.age)).toStringAsFixed(1)} ／ 投手 球速${av(pit.map((p) => p.velocity)).toStringAsFixed(1)} 球威${av(pit.map((p) => p.pitchPower)).toStringAsFixed(1)} 制球${av(pit.map((p) => p.control)).toStringAsFixed(1)}');
      print('   左投手と対戦する割合 ${Player.leftShare.toStringAsFixed(3)}');
      while (!a.seasonOver && guard++ < 400) { a.playNextDay(); await Future.delayed(Duration.zero); } // 途中の表示が出るように、1日ごとに手を離す
      final all = [for (final t in a.teams) ...t.players];
      final hr = [for (final p in all) p.seasonStats.homeRuns]..sort((x, z) => z.compareTo(x));
      final q = [for (final p in all) if (!p.isPitcher && p.seasonStats.plateAppearances >= 443) p.seasonStats.battingAverage]..sort((x, z) => z.compareTo(x));
      final era = [for (final p in all) if (p.isPitcher && p.seasonStats.inningsPitched >= 143 * 3) p.seasonStats.era]..sort();
      var pa = 0, so = 0;
      for (final p in all) { if (!p.isPitcher) { pa += p.seasonStats.plateAppearances; so += p.seasonStats.strikeouts; } }
      print('   本塁打上位${hr.take(6).toList()} 30本以上${hr.where((v) => v >= 30).length}人 ／ 打率上位${q.take(4).map((v) => v.toStringAsFixed(3)).toList()} 3割${q.where((v) => v >= .3).length}人 ／ 防御率上位${era.take(4).map((v) => v.toStringAsFixed(2)).toList()} 三振率${(so * 100 / pa).toStringAsFixed(1)}%');
      final yr = a.startYear;
      final r = await a.finishSeason();
      final s = r!.summary;
      print('   1試合（両軍） 得点${((s['runsPerTeamGame'] as num) * 2).toStringAsFixed(2)} 本塁打${((s['hrPerTeamGame'] as num) * 2).toStringAsFixed(2)} 打率${(s['avg'] as num).toStringAsFixed(3)}');
      var g2 = 0;
      while (!(a.currentDate.year == yr + 1 && a.currentDate.month == 1) && g2++ < 60) { a.playNextDay(); }
    }
  }, timeout: const Timeout(Duration(hours: 4)));
}
