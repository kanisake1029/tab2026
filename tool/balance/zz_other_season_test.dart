// ignore_for_file: avoid_print
// 他リーグの1シーズン（簡易の試合計算）：NPB に合わせて水準をそろえ（OtherLeagueEngine.alignLevels）、3/22〜10/1 を回す。
//  リーグごとの打率・本塁打・首位打者・本塁打王と、NPB の上位打者を MLB に入れたときの成績（日本の前年の成績と比べる）
//  目標：MLB は投高（日本で .310〜.320・40本 → .280・30本くらい）、メキシカン以下は打高（首位打者 .400 がたまに出る）
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/other_league_engine.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

String f3(num v) => v.toStringAsFixed(3).replaceFirst('0.', '.');

void main() {
  test('other season', () async {
    SharedPreferences.setMockInitialValues({});
    final tmp = File('${Directory.systemTemp.path}/s25_other_$pid.sqlite');
    await File(Platform.environment['DB'] ?? 'backup/s25_20261206_slot1_fixed3.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(NativeDatabase(tmp)));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    final w = a.otherWorld!;
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    final nb = [for (final t in npb) for (final e in t.lineup) ...t.players.where((p) => p.id == e.playerId && !p.isPitcher)];
    final np = [for (final t in npb) for (final id in t.roster1G) ...t.players.where((p) => p.id == id && p.isPitcher)];
    double avg(Iterable<double> l) => l.reduce((x, y) => x + y) / l.length;
    final bl = avg(nb.map((p) => (p.contact + p.power) / 2)), pl = avg(np.map((p) => (p.pitchPower + p.control) / 2));
    print('NPB 打者${bl.toStringAsFixed(1)} 投手${pl.toStringAsFixed(1)}');
    OtherLeagueEngine.alignLevels(w, bl, pl);
    // NPB の上位打者を MLB の各球団に1人ずつ（写しを入れる）
    final hist = await a.allPlayerSeasons();
    final last = hist.map((h) => h.$1).reduce((x, y) => x > y ? x : y);
    final stars = (List.of(nb)..sort((x, y) => (y.contact + y.power).compareTo(x.contact + x.power))).take(15).toList();
    final mlb = w.teamsOf('MLB');
    final copies = <(Player, PlayerStats?)>[];
    for (var i = 0; i < stars.length && i < mlb.length; i++) {
      final c = Player.fromJson(stars[i].toJson())..seasonStats = PlayerStats();
      mlb[i].players.add(c);
      w.fromNpb[c.id] = 'test';
      copies.add((c, hist.where((h) => h.$1 == last && h.$3 == stars[i].registeredName).map((h) => h.$4).firstOrNull));
    }
    for (final t in w.teams) {
      for (final p in t.players) {
        p.seasonStats = PlayerStats();
      }
      t.w = 0;
      t.l = 0;
      t.d = 0;
    }
    final y = a.currentDate.year + 1;
    for (var d = DateTime(y, 3, 22); d.isBefore(DateTime(y, 10, 2)); d = d.add(const Duration(days: 1))) {
      OtherLeagueEngine.playDay(w, d);
    }
    for (final lg in OtherLeagueEngine.leagues.values) {
      final ts = w.teamsOf(lg.id);
      final ps = [for (final t in ts) ...t.players];
      final g = ts.map((t) => t.w + t.l + t.d).fold<int>(0, (x, v) => v > x ? v : x);
      var ab = 0, h = 0, hr = 0, pa = 0;
      for (final p in ps) {
        ab += p.seasonStats.atBats; h += p.seasonStats.hits; hr += p.seasonStats.homeRuns; pa += p.seasonStats.plateAppearances;
      }
      if (ab == 0) continue;
      final q = ps.where((p) => p.seasonStats.plateAppearances >= g * 3.1).toList()..sort((x, z) => (z.seasonStats.hits / z.seasonStats.atBats).compareTo(x.seasonStats.hits / x.seasonStats.atBats));
      final hrs = ps.map((p) => p.seasonStats.homeRuns).toList()..sort();
      final lv = avg([for (final t in ts) ...OtherLeagueEngine.side(t).lineup].map((p) => (p.contact + p.power) / 2));
      print('${lg.name.padRight(10)} 打者水準${lv.toStringAsFixed(1)} $g試合 打率${f3(h / ab)} 本%${(hr / pa * 100).toStringAsFixed(2)} 首位打者${q.isEmpty ? '-' : f3(q.first.seasonStats.hits / q.first.seasonStats.atBats)} 3位${q.length < 3 ? '-' : f3(q[2].seasonStats.hits / q[2].seasonStats.atBats)} 本塁打王${hrs.last} 規定.200未満${q.where((p) => p.seasonStats.hits / p.seasonStats.atBats < .2).length}/${q.length}');
    }
    {
      final ts = w.teamsOf('MLB');
      final g = ts.map((t) => t.w + t.l + t.d).fold<int>(0, (x, v) => v > x ? v : x);
      final lineupIds = {for (final t in ts) ...OtherLeagueEngine.side(t).lineup.map((p) => p.id)};
      final bad = [for (final t in ts) ...t.players.where((p) => p.seasonStats.plateAppearances >= g * 3.1 && p.seasonStats.hits / p.seasonStats.atBats < .2)];
      final allB = [for (final t in ts) ...t.players.where((p) => !p.isPitcher)];
      print("MLB 野手 ミート平均${avg(allB.map((p) => p.contact.toDouble())).toStringAsFixed(1)} パワー平均${avg(allB.map((p) => p.power.toDouble())).toStringAsFixed(1)}");
      for (final p in bad.take(12)) {
        print("MLB .200未満 ${p.registeredName} ${p.age}歳 ミ${p.contact} パ${p.power} 選${p.eye} 走${p.run} 守${OtherLeagueEngine.fieldAt(p, p.mainPosition)} ${p.mainPosition} 打率${f3(p.seasonStats.hits / p.seasonStats.atBats)} OPS${p.seasonStats.ops.toStringAsFixed(3)} 終盤スタメン${lineupIds.contains(p.id)} 元NPB${w.fromNpb.containsKey(p.id)} 同球団の控え${(ts.firstWhere((t) => t.players.contains(p)).players.where((x) => !x.isPitcher).length) - 9}人");
      }
    }
    print('--- NPB の上位打者を MLB に（$last年の NPB の成績 → MLB） ---');
    for (final (c, prev) in copies) {
      final s = c.seasonStats;
      final pr = prev == null || prev.atBats == 0 ? '-' : '${f3(prev.hits / prev.atBats)} ${prev.homeRuns}本 (${prev.atBats}打数)';
      print('${c.registeredName.padRight(8)} ミ${c.contact} パ${c.power} 弾${c.trajectory} | NPB $pr → MLB ${s.atBats == 0 ? '-' : '${f3(s.hits / s.atBats)} ${s.homeRuns}本 (${s.atBats}打数)'}');
    }
  }, timeout: const Timeout(Duration(minutes: 30)));
}
