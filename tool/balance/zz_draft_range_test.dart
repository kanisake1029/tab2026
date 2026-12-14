// ignore_for_file: avoid_print
// 発掘 → ドラフト会議 → 進級 だけを何十年も回して（試合なし）、支配下で指名される選手の総合力の分布と、75以上が何年に1人いるかを測る
import 'dart:io';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/amateur_engine.dart';
import 'package:npb_pennant_app/engine/amateur_scout.dart';
import 'package:npb_pennant_app/engine/draft_engine.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/prospect.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('draft range', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    a.myTeamId = a.teams.first.id;
    final ids = [for (final t in a.teams) t.id];
    final years = int.parse(Platform.environment['YEARS'] ?? '60');
    final r = Random(5);
    final w = AmateurEngine.generate(2030, Random(3));
    final nets = [for (final t in ids) ScoutNet(t, {for (var g = 0; g < 9; g++) if (r.nextDouble() < .75) g: [50 + r.nextInt(35)]})];
    final main = <String, List<int>>{}, all = <String, List<Player>>{};
    var first = <int>[];
    const skip = 5; // 進学した選手がそろうまで
    for (var y = 2030; y < 2030 + years + skip; y++) {
      final rec = y >= 2030 + skip;
      final found = AmateurScout.stars(w, ids);
      for (var k = 0; k < 30; k++) { AmateurScout.week(w, nets, DateTime(y, 4, 1).add(Duration(days: 7 * k)), r); }
      final elig = [for (final p in w.players) if (p.foundBy.isNotEmpty && AmateurScout.eligible(p, w.team(p.teamId)!)) p];
      a.prospects = [for (final ap in elig) Prospect(player: ap.player, year: y, category: w.team(ap.teamId)!.kind, school: w.team(ap.teamId)!.name, knownBy: Set.of(ap.foundBy))];
      final s = a.createDraftSession()..runAll();
      if (rec) {
        for (final ap in elig) { (all[w.team(ap.teamId)!.kind] ??= []).add(ap.player); }
        for (final pk in s.picks) {
          if (!pk.ikusei) (main[pk.prospect.category] ??= []).add(pk.prospect.player.ovr);
        }
        first.addAll([for (final pk in s.picks.take(12)) pk.prospect.player.ovr]);
        for (final ap in found) { final p = ap.player; final o = s.picks.indexWhere((x) => x.prospect.id == ap.id); print('$y ${w.team(ap.teamId)!.kind} ${p.mainPosition} OVR${p.ovr} 指名${o + 1}番目 ${p.isPitcher ? '${p.velocity}km 球威${p.pitchPower} 制球${p.control} スタ${p.stamina}' : 'ミ${p.contact} パ${p.power} 走${p.run} 肩${p.arm} 捕${p.catchSkill}'} 才${p.talent} 向${p.ambition} ${p.height}cm'); }
      }
      final gone = {for (final pk in s.picks) pk.prospect.id};
      w.players.removeWhere((p) => gone.contains(p.id));
      AmateurEngine.newYear(w, y + 1, Random(y * 101 + 9));
    }
    int q(List<int> l, double f) { l.sort(); return l[((l.length - 1) * f).round()]; }
    void show(String n, List<int> l) => print('$n 年${(l.length / years).toStringAsFixed(1)}人 最低${q(l, 0)} 下位5%${q(l, .05)} 下位25%${q(l, .25)} 中央${q(l, .5)} 上位25%${q(l, .75)} 上位5%${q(l, .95)} 最高${q(l, 1)} ／ 70以上 年${(l.where((v) => v >= 70).length / years).toStringAsFixed(2)}人 75以上 年${(l.where((v) => v >= 75).length / years).toStringAsFixed(2)}人');
    main.forEach((k, v) => show('支配下指名 $k', v));
    show('1巡目ほか最初の12人', first);
    all.forEach((k, v) { show('候補全体 $k 野手', [for (final p in v) if (!p.isPitcher) p.ovr]); show('候補全体 $k 投手', [for (final p in v) if (p.isPitcher) p.ovr]); });
    print('印のない75以上：${all.values.expand((x) => x).where((p) => p.ovr >= 75 && !DraftEngine.isStar(p)).length}人');
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 30)));
}
