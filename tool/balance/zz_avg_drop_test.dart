// ignore_for_file: avoid_print
// リーグ打率の落ち込みの原因探し（DB＝セーブのコピー）：
//  過去シーズンのリーグ成績と、セーブから DAYS 日（オフなら開幕まで進めてから）の今季の成績。
//  守備の値（12/2 の失策の調整）を環境変数で戻して比べる：THR（Spec.thrBase）・BASEERR（Spec.baseError）・TEB（MatchSimulator.throwErrorBase）
import 'dart:io';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

String f3(num a, num b) => b == 0 ? '-' : (a / b).toStringAsFixed(3);

String bat(List<PlayerStats> l) {
  var ab = 0, h = 0, hr = 0, bb = 0, so = 0, d2 = 0, d3 = 0, sf = 0, hbp = 0, e = 0;
  for (final s in l) {
    ab += s.atBats; h += s.hits; hr += s.homeRuns; bb += s.walks; so += s.strikeouts; d2 += s.doubles; d3 += s.triples; sf += s.sacFlies; hbp += s.hbp; e += s.errors;
  }
  final pa = ab + bb + hbp + sf;
  final babip = (h - hr) / (ab - so - hr + sf);
  return '打率${f3(h, ab)} 出塁${f3(h + bb + hbp, pa)} 長打${f3(h + d2 + 2 * d3 + 3 * hr, ab)} 本%${(hr / pa * 100).toStringAsFixed(2)} 三振%${(so / pa * 100).toStringAsFixed(1)} 四球%${(bb / pa * 100).toStringAsFixed(1)} BABIP${babip.toStringAsFixed(3)} 失策$e 打数$ab';
}

void main() {
  test('avg drop', () async {
    final env = Platform.environment;
    if (env['THR'] != null) Spec.thrBase = double.parse(env['THR']!);
    if (env['BASEERR'] != null) Spec.baseError = double.parse(env['BASEERR']!);
    if (env['TEB'] != null) MatchSimulator.throwErrorBase = double.parse(env['TEB']!);
    if (env['LG'] != null) MatchSimulator.levelGain = double.parse(env['LG']!);
    if (env["ANCHOR"] != null) MatchSimulator.levelAnchor = double.parse(env["ANCHOR"]!);
    if (env['ATTA'] != null) Spec.attA = double.parse(env['ATTA']!);
    if (env['ATTK'] != null) Spec.attK = double.parse(env['ATTK']!);
    if (env['EYA'] != null) Spec.eyA = double.parse(env['EYA']!);
    if (env['EYK'] != null) Spec.eyK = double.parse(env['EYK']!);
    if (env['SIGEY'] != null) Spec.sigEyBase = double.parse(env['SIGEY']!);
    if (env['SIGEX'] != null) Spec.sigExBase = double.parse(env['SIGEX']!);
    if (env['AIM'] != null) SwingModel.aimBase = double.parse(env['AIM']!);
    print("levelAnchor=${MatchSimulator.levelAnchor}");
    print('打撃 attA=${Spec.attA} attK=${Spec.attK} eyA=${Spec.eyA} eyK=${Spec.eyK} sigEy=${Spec.sigEyBase} sigEx=${Spec.sigExBase}');
    print('設定 thrBase=${Spec.thrBase} baseError=${Spec.baseError} throwErrorBase=${MatchSimulator.throwErrorBase}');
    SharedPreferences.setMockInitialValues({});
    final tmp = File('${Directory.systemTemp.path}/s25_avg_$pid.sqlite');
    await File(env['DB'] ?? 'backup/s25_20261206_slot1_fixed3.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(NativeDatabase(tmp)));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    a.autoMode = true;
    final npbIds = {for (final t in a.teams) if (t.league == 'CL' || t.league == 'PL') t.id};
    final hist = await a.allPlayerSeasons();
    final years = {for (final h in hist) h.$1}.toList()..sort();
    for (final y in years) {
      print('$y年 ${bat([for (final h in hist) if (h.$1 == y && npbIds.contains(h.$2)) h.$4])}');
    }
    final days = int.parse(env['DAYS'] ?? '0');
    if (days == 0) return;
    // 開幕まで進める（オフのセーブなら）
    var guard = 0;
    bool reg() => a.matches.any((m) => m.homeScore != null && (m.matchType == 'LEAGUE' || m.matchType == 'INTERLEAGUE'));
    while (!reg() && guard++ < 400) {
      a.playNextDay();
    }
    print('開幕 ${a.currentDate}（$guard日）');
    for (final t in a.teams) {
      for (final p in t.players) {
        p.seasonStats = PlayerStats();
      }
    }
    final sw = Stopwatch()..start();
    for (var i = 0; i < days; i++) {
      a.playNextDay();
    }
    print('${a.currentDate} まで（${sw.elapsed.inSeconds}秒）');
    final npb = a.teams.where((t) => npbIds.contains(t.id)).toList();
    final all = [for (final t in npb) for (final p in t.players) p];
    print('今季 ${bat([for (final p in all) p.seasonStats])}');
    double avg(Iterable<num> l) => l.isEmpty ? 0 : l.reduce((x, y) => x + y) / l.length;
    final b1 = [for (final t in npb) for (final id in t.roster1G) ...t.players.where((p) => p.id == id && !p.isPitcher)];
    final p1 = [for (final t in npb) for (final id in t.roster1G) ...t.players.where((p) => p.id == id && p.isPitcher)];
    print('1軍野手 ミート${avg(b1.map((p) => p.contact)).toStringAsFixed(1)} パワー${avg(b1.map((p) => p.power)).toStringAsFixed(1)} 走力${avg(b1.map((p) => p.run)).toStringAsFixed(1)}  1軍投手 球速${avg(p1.map((p) => p.velocity)).toStringAsFixed(1)} 球威${avg(p1.map((p) => p.pitchPower)).toStringAsFixed(1)} 制球${avg(p1.map((p) => p.control)).toStringAsFixed(1)}');
    {
      final g = npb.map((t) => t.wins + t.losses + t.draws).fold<int>(0, max);
      final q = all.where((p) => !p.isPitcher && p.seasonStats.atBats + p.seasonStats.walks >= g * 3.1).toList()..sort((x, y) => (y.seasonStats.hits / y.seasonStats.atBats).compareTo(x.seasonStats.hits / x.seasonStats.atBats));
      final hrs = all.map((p) => p.seasonStats.homeRuns).toList()..sort();
      final rbis = all.map((p) => p.seasonStats.rbi).toList()..sort();
      for (final p in q.take(5)) { final s = p.seasonStats; print("打率上位 ${p.registeredName} ミ${p.contact} パ${p.power} 選${p.eye} 打率${(s.hits / s.atBats).toStringAsFixed(3)} 本${s.homeRuns} 点${s.rbi}"); }
      for (final p in (List.of(all)..sort((x, y) => y.seasonStats.homeRuns.compareTo(x.seasonStats.homeRuns))).take(5)) { final s = p.seasonStats; print("本塁打上位 ${p.registeredName} ミ${p.contact} パ${p.power} 弾${p.trajectory} 打率${s.atBats == 0 ? "-" : (s.hits / s.atBats).toStringAsFixed(3)} 本${s.homeRuns} 点${s.rbi} 打数${s.atBats}"); }
      print("試合$g 規定${q.length}人 首位打者${q.isEmpty ? "-" : (q.first.seasonStats.hits / q.first.seasonStats.atBats).toStringAsFixed(3)} 3割${q.where((p) => p.seasonStats.hits / p.seasonStats.atBats >= .3).length}人 最下位${q.isEmpty ? "-" : (q.last.seasonStats.hits / q.last.seasonStats.atBats).toStringAsFixed(3)} 本塁打王${hrs.last} 打点王${rbis.last}");
    }
    // 他リーグ（MLB・3A）：リーグ打率、本塁打の上位、打席の多い打者の低打率、元NPB
    final w = a.otherWorld;
    if (w != null) {
      for (final lg in ["MLB", "AAA", "KBO"]) {
        final ps = [for (final t in w.teamsOf(lg)) ...t.players];
        var ab = 0, h = 0, hr = 0, pa = 0;
        for (final p in ps) { ab += p.seasonStats.atBats; h += p.seasonStats.hits; hr += p.seasonStats.homeRuns; pa += p.seasonStats.plateAppearances; }
        final reg = ps.where((p) => p.seasonStats.atBats >= 300).toList();
        final hrs = ps.map((p) => p.seasonStats.homeRuns).toList()..sort();
        print("$lg 打率${ab == 0 ? "-" : (h / ab).toStringAsFixed(3)} 本%${pa == 0 ? "-" : (hr / pa * 100).toStringAsFixed(2)} 本塁打上位${hrs.reversed.take(3).toList()} 300打数以上${reg.length}人のうち.200未満${reg.where((p) => p.seasonStats.hits / p.seasonStats.atBats < .2).length}人");
      }
      for (final t in w.teams.where((t) => t.leagueId == "MLB" || t.leagueId == "AAA")) {
        for (final p in t.players.where((p) => w.fromNpb.containsKey(p.id) && !p.isPitcher && p.seasonStats.atBats > 0)) {
          final s = p.seasonStats;
          print("元NPB ${t.leagueId} ${p.registeredName} ミ${p.contact} パ${p.power} 弾${p.trajectory} 選${p.eye} | ${s.atBats}打数 打率${(s.hits / s.atBats).toStringAsFixed(3)} 本${s.homeRuns} | NPB通算 ${p.career.atBats}打数 打率${p.career.atBats == 0 ? "-" : (p.career.hits / p.career.atBats).toStringAsFixed(3)} 本${p.career.homeRuns}");
        }
      }
    }
    // 能力ごとの成績（90打数以上）：パワー×弾道 → 本/600打席、ミート → 打率
    final bs = all.where((p) => !p.isPitcher && p.seasonStats.atBats >= 90).toList();
    int pa(Player p) => p.seasonStats.atBats + p.seasonStats.walks + p.seasonStats.hbp + p.seasonStats.sacFlies;
    for (final lo in [50, 60, 65, 70, 75, 80, 85, 90]) {
      final hi = lo == 50 ? 60 : (lo == 90 ? 101 : lo + 5);
      final row = StringBuffer('パワー$lo-${hi - 1}:');
      for (final tr in [1, 2, 3, 4]) {
        final g = bs.where((p) => p.power >= lo && p.power < hi && p.trajectory == tr).toList();
        final n = g.fold<int>(0, (s, p) => s + pa(p));
        final hr = g.fold<int>(0, (s, p) => s + p.seasonStats.homeRuns);
        row.write(' 弾$tr ${g.length}人 ${n == 0 ? '-' : (hr / n * 600).toStringAsFixed(1)}');
      }
      print(row);
    }
    for (final lo in [50, 60, 65, 70, 75, 80, 85, 90]) {
      final hi = lo == 50 ? 60 : (lo == 90 ? 101 : lo + 5);
      final g = bs.where((p) => p.contact >= lo && p.contact < hi).toList();
      final ab = g.fold<int>(0, (s, p) => s + p.seasonStats.atBats);
      final h = g.fold<int>(0, (s, p) => s + p.seasonStats.hits);
      final so = g.fold<int>(0, (s, p) => s + p.seasonStats.strikeouts);
      print('ミート$lo-${hi - 1}: ${g.length}人 打率${ab == 0 ? '-' : (h / ab).toStringAsFixed(3)} 三振/打数${ab == 0 ? '-' : (so / ab).toStringAsFixed(3)}');
    }
  }, timeout: const Timeout(Duration(minutes: 90)));
}
