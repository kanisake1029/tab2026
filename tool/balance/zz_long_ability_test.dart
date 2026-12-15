// ignore_for_file: avoid_print
// おまかせで何年も進めて、スタメンの能力とリーグの成績の移り変わりを見る（1年 約7分。--dart-define=SEASONS=12）
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/growth_engine.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('long', () async {
    const vc = String.fromEnvironment('VC'); if (vc.isNotEmpty) GrowthEngine.veloCost = double.parse(vc);
    const dfm = String.fromEnvironment('DFM'); if (dfm.isNotEmpty) GrowthEngine.draftFieldMult = double.parse(dfm);
    SharedPreferences.setMockInitialValues({});
    // DB=ファイルのパス：1年ごとにセーブを書き、次に同じ DB で動かすと続きの年から回す（作業環境が途中で作り直されても続けられる）
    const dbPath = String.fromEnvironment('DB');
    final resume = dbPath.isNotEmpty && File(dbPath).existsSync();
    final a = AppState(AppDatabase(dbPath.isEmpty ? NativeDatabase.memory() : NativeDatabase(File(dbPath))));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    if (!resume || a.myTeamId.isEmpty) {
      a.myTeamId = a.teams.first.id;
      a.autoMode = true;
      a.onTeamChosen();
    } else {
      a.autoMode = true;
      print('続きから：${a.startYear}年');
    }
    const firstYear = int.fromEnvironment('FIRST', defaultValue: 2026);
    for (var y = 0; a.startYear < firstYear + const int.fromEnvironment('SEASONS', defaultValue: 12) && y < 100; y++) {
      var guard = 0;
      final st = [for (final t in a.teams) for (final l in t.lineup) ...t.players.where((p) => p.id == l.playerId && !p.isPitcher)];
      final pit = [for (final t in a.teams) for (final p in t.players) if (p.isPitcher && t.roster1G.contains(p.id)) p];
      double av(Iterable<int> v) => v.reduce((x, z) => x + z) / v.length;
      final pw = [for (final p in st) p.power], m = av(pw);
      final sd = sqrt(pw.fold(0.0, (x, v) => x + (v - m) * (v - m)) / pw.length);
      print('■${a.startYear} パワー 平均${m.toStringAsFixed(1)} ばらつき${sd.toStringAsFixed(1)} 80以上${pw.where((v) => v >= 80).length} 85以上${pw.where((v) => v >= 85).length} 90以上${pw.where((v) => v >= 90).length} ／ ミート${av(st.map((p) => p.contact)).toStringAsFixed(1)} 年齢${av(st.map((p) => p.age)).toStringAsFixed(1)} ／ 投手 球速${av(pit.map((p) => p.velocity)).toStringAsFixed(1)} 球威${av(pit.map((p) => p.pitchPower)).toStringAsFixed(1)} 制球${av(pit.map((p) => p.control)).toStringAsFixed(1)}');
      { final ps = [for (final t in a.teams) for (final p in t.players) if (p.isPitcher && t.roster1G.contains(p.id)) p]; final bs = [for (final t in a.teams) for (final l in t.lineup) ...t.players.where((p) => p.id == l.playerId && !p.isPitcher)];
        String m(Iterable<int> v) => (v.reduce((x, y) => x + y) / v.length).toStringAsFixed(1);
        print('球 キレ${m([for (final p in ps) for (final q in p.pitches) q.sharpness])} 変化${m([for (final p in ps) for (final q in p.pitches) q.breakLevel])} 眼${m(bs.map((p) => p.eye))} 捕${m(bs.map((p) => p.catchSkill))} 走${m(bs.map((p) => p.run))}'); }
      print('   ファン(万) ${[for (final t in a.teams) (a.finOf(t).fans / 10000).round()]} 去年の観客${[for (final t in a.teams) a.finOf(t).lastAttendance]} 資金(億)${[for (final t in a.teams) a.finOf(t).funds ~/ 10000]}');
      print('   左投手と対戦する割合 ${Player.leftShare.toStringAsFixed(3)}');
      while (!a.seasonOver && guard++ < 400) { a.playNextDay(); await Future.delayed(Duration.zero); } // 途中の表示が出るように、1日ごとに手を離す
      final all = [for (final t in a.teams) ...t.players];
      { final al = [for (final t in a.teams) ...t.players]; var pa = 0, bb = 0; for (final p in al) { pa += p.seasonStats.plateAppearances; bb += p.seasonStats.walks; }
        final tp = al.where((p) => p.seasonStats.plateAppearances >= 350).toList()..sort((x, y) => y.seasonStats.walks.compareTo(x.seasonStats.walks));
        print('四球率${pa == 0 ? 0 : (bb / pa * 100).toStringAsFixed(1)}% 上位 ${tp.take(5).map((p) => '${p.seasonStats.walks}個(眼${p.eye}・${p.seasonStats.plateAppearances}打席)').join(' ')}'); }
      final hr = [for (final p in all) p.seasonStats.homeRuns]..sort((x, z) => z.compareTo(x));
      final q = [for (final p in all) if (!p.isPitcher && p.seasonStats.plateAppearances >= 443) p.seasonStats.battingAverage]..sort((x, z) => z.compareTo(x));
      final era = [for (final p in all) if (p.isPitcher && p.seasonStats.inningsPitched >= 143 * 3) p.seasonStats.era]..sort();
      var pa = 0, so = 0;
      for (final p in all) { if (!p.isPitcher) { pa += p.seasonStats.plateAppearances; so += p.seasonStats.strikeouts; } }
      print('   本塁打上位${hr.take(6).toList()} 30本以上${hr.where((v) => v >= 30).length}人 ／ 打率上位${q.take(4).map((v) => v.toStringAsFixed(3)).toList()} 3割${q.where((v) => v >= .3).length}人 ／ 防御率上位${era.take(4).map((v) => v.toStringAsFixed(2)).toList()} 三振率${(so * 100 / pa).toStringAsFixed(1)}%');
      {
        final bats = all.where((p) => !p.isPitcher).toList();
        final byHr = List.of(bats)..sort((x, z) => z.seasonStats.homeRuns.compareTo(x.seasonStats.homeRuns));
        final byAv = bats.where((p) => p.seasonStats.plateAppearances >= 443).toList()..sort((x, z) => z.seasonStats.battingAverage.compareTo(x.seasonStats.battingAverage));
        for (final (k, l) in [('HR', byHr.take(8)), ('AVG', byAv.take(6))]) {
          for (final p in l) {
            final z = p.seasonStats;
            print('   選手$k ${a.teams.firstWhere((t) => t.players.contains(p)).id} ${p.registeredName} ${p.age}歳 ${p.bats} ${p.height}cm 総合${p.ovr} P${p.power} 左${p.contactLeft} 右${p.contactRight} 眼${p.eye} 勝${p.clutch} 走${p.run} 弾${p.trajectoryVal} ／ ${z.plateAppearances}打席 ${z.battingAverage.toStringAsFixed(3)} ${z.homeRuns}本 ${z.doubles}二 K${z.strikeouts} BB${z.walks}');
            File('tops.jsonl').writeAsStringSync('${jsonEncode({'y': a.startYear, 'k': k, 'p': p.toJson()})}\n', mode: FileMode.append);
          }
        }
      }
      { // 出場した量で重みを付けた、能力の平均（何が動いているかを見る）
        for (final pit in [false, true]) {
          final sum = <String, double>{}, w = <String, double>{};
          for (final p in all) {
            if (p.isPitcher != pit) continue;
            final u = pit ? p.seasonStats.inningsPitched.toDouble() : p.seasonStats.plateAppearances.toDouble();
            if (u <= 0) continue;
            for (final s in GrowthEngine.allStatsOf(p)) { final k = s.key.startsWith('pitch:') ? s.key.split(':').last : s.key; sum[k] = (sum[k] ?? 0) + s.get(p) * u; w[k] = (w[k] ?? 0) + u; }
            sum['OVR'] = (sum['OVR'] ?? 0) + p.ovr * u; w['OVR'] = (w['OVR'] ?? 0) + u;
            sum['AGE'] = (sum['AGE'] ?? 0) + p.age * u; w['AGE'] = (w['AGE'] ?? 0) + u;
          }
          print('${pit ? '投' : '打'}平均 ${sum.keys.map((k) => '$k${(sum[k]! / w[k]!).toStringAsFixed(1)}').join(' ')}');
        }
        File('teams_${a.startYear}.json').writeAsStringSync(jsonEncode([for (final t in a.teams) t.toJson()]));
      }
      final yr = a.startYear;
      final r = await a.finishSeason();
      final s = r!.summary;
      print('   1試合（両軍） 得点${((s['runsPerTeamGame'] as num) * 2).toStringAsFixed(2)} 本塁打${((s['hrPerTeamGame'] as num) * 2).toStringAsFixed(2)} 打率${(s['avg'] as num).toStringAsFixed(3)}');
      var g2 = 0;
      while (!(a.currentDate.year == yr + 1 && a.currentDate.month == 1) && g2++ < 60) { a.playNextDay(); }
      if (dbPath.isNotEmpty) {
        await a.saveData();
        // KEEP=写し先：作業中のセーブ（速い場所に置く）を、1年ごとに残る場所へ写す
        const keep = String.fromEnvironment('KEEP');
        if (keep.isNotEmpty) { File(dbPath).copySync('$keep.tmp'); File('$keep.tmp').renameSync(keep); }
      }
    }
  }, timeout: const Timeout(Duration(hours: 4)));
}
