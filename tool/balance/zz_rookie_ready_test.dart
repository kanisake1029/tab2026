// ignore_for_file: avoid_print
// 高卒・大卒・社会人の候補に、入団した年からスタメン・先発に入れる力の選手が何年に1人いるか。
//  高校・大学の世界を年ごとに作り、隠れた原石をすべて発掘したとき（＝その年の候補の全体）の力を、今の12球団のスタメン・先発・1軍と比べる
import 'dart:io';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/amateur_engine.dart';
import 'package:npb_pennant_app/engine/amateur_scout.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('rookie ready', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) { await Future.delayed(const Duration(milliseconds: 10)); }
    int q(List<int> l, double f) { l.sort(); return l[((l.length - 1) * f).round()]; }
    final bat = [for (final t in a.teams) for (final e in t.lineup) ...t.players.where((p) => p.id == e.playerId && !p.isPitcher).map((p) => p.ovr)];
    final rot = [for (final t in a.teams) for (final id in t.activeRotation) ...t.players.where((p) => p.id == id).map((p) => p.ovr)];
    final b1 = [for (final t in a.teams) for (final p in t.players) if (!p.isPitcher && t.roster1G.contains(p.id)) p.ovr];
    print('スタメン OVR 下位10%${q(bat, .1)} 下位25%${q(bat, .25)} 中央${q(bat, .5)} 上位25%${q(bat, .75)} ／ 先発 下位10%${q(rot, .1)} 下位25%${q(rot, .25)} 中央${q(rot, .5)} ／ 1軍野手 下位10%${q(b1, .1)} 中央${q(b1, .5)}');
    final bl = [q(b1, .1), q(bat, .25), q(bat, .5)], pl = [q(rot, .1), q(rot, .25), q(rot, .5)];
    final years = int.parse(Platform.environment['YEARS'] ?? '100');
    final n = <String, List<int>>{}, best = <String, List<int>>{}, top = <String, List<Player>>{};
    final cnt = <String, int>{};
    for (var y = 0; y < years; y++) {
      final w = AmateurEngine.generate(2030 + y, Random(y * 17 + 3));
      final r = Random(y * 31 + 7);
      final bestY = <String, int>{};
      for (final t in w.teams) {
        for (var i = AmateurScout.hiddenOf(w, t); i > 0; i--) {
          final p = AmateurScout.discover(w, t, r).player;
          final k = '${t.kind} ${p.isPitcher ? '投手' : '野手'}';
          cnt[k] = (cnt[k] ?? 0) + 1;
          final lv = p.isPitcher ? pl : bl;
          final c = n.putIfAbsent(k, () => [0, 0, 0]);
          for (var j = 0; j < 3; j++) { if (p.ovr >= lv[j]) c[j]++; }
          bestY[k] = max(bestY[k] ?? 0, p.ovr);
          (top[k] ??= []).add(p);
        }
      }
      bestY.forEach((k, v) => (best[k] ??= []).add(v));
    }
    for (final k in cnt.keys.toList()..sort()) {
      final c = n[k]!, l = top[k]!..sort((x, z) => z.ovr.compareTo(x.ovr));
      print('■$k 年${(cnt[k]! / years).toStringAsFixed(0)}人  ${k.contains('野手') ? '1軍の控え級以上' : '先発の端以上'} 年${(c[0] / years).toStringAsFixed(2)}人  スタメン・先発の下位25%以上 年${(c[1] / years).toStringAsFixed(2)}人  並のスタメン・先発以上 年${(c[2] / years).toStringAsFixed(2)}人  その年の一番 中央${q(best[k]!, .5)} 最高${q(best[k]!, 1)}');
      print('   歴代上位 ${[for (final p in l.take(4)) p.isPitcher ? 'OVR${p.ovr}(${p.velocity}km 球威${p.pitchPower} 制球${p.control})' : 'OVR${p.ovr}(ミ${p.contact} パ${p.power} 走${p.run} 守${p.catchSkill})'].join(' ')}');
    }
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 20)));
}
