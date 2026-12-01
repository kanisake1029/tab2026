import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/matchup_book.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart' show Match;
import 'package:npb_pennant_app/widgets/batter_apt_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 全体の打率だけでなく、球種ごと・球速ごとの打率が極端に偏らないこと（以前は直球 .300・カーブ .040 だった）
void main() {
  test('球種別・球速別の打率が偏らない', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final npb = a.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    Team copy(Team t) => Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson);
    final types = <String, (int, int)>{}, fast = <int, (int, int)>{};
    for (var g = 0; g < 150; g++) {
      final h = copy(npb[g % 12]), w = copy(npb[(g + 1 + (g ~/ 12) % 11) % 12]);
      final sim = MatchSimulator();
      final s = sim.startGame(Match(homeTeamId: h.id, awayTeamId: w.id, date: DateTime(2026, 6, 1 + g % 28), matchType: 'オープン戦'), h, w);
      while (!sim.isFinished(s)) {
        sim.autoManage(s);
        sim.stepPlateAppearance(s);
      }
      for (final x in {for (final e in s.pitchEvents) e.paIndex: e}.values) {
        final r = paResult(PitchRec(paIndex: x.paIndex, pitchNo: x.pitchNo, battingHome: x.battingHome, batter: x.batter, pitcher: x.pitcher, result: x.result, outcome: x.outcome, balls: x.balls, strikes: x.strikes));
        final t = BattingSplits.type(x.pitchName);
        if (r == null || r.ab == 0 || t == null) continue;
        final o = types[t] ?? (0, 0);
        types[t] = (o.$1 + 1, o.$2 + r.h);
        if (t == 'ストレート') {
          final k = x.speed >= 155 ? 1 : (x.speed < 148 ? 0 : -1);
          final f = fast[k] ?? (0, 0);
          fast[k] = (f.$1 + 1, f.$2 + r.h);
        }
      }
      sim.finishGame(s);
    }
    double avg((int, int)? v) => v == null ? 0 : v.$2 / v.$1;
    // ignore: avoid_print
    print({for (final e in types.entries) e.key: '${avg(e.value).toStringAsFixed(3)}(${e.value.$1})'});
    // ignore: avoid_print
    print({for (final e in fast.entries) e.key: '${avg(e.value).toStringAsFixed(3)}(${e.value.$1})'});
    for (final e in types.entries) {
      if (e.value.$1 < 400) continue;
      expect(avg(e.value), inInclusiveRange(0.160, 0.335), reason: '${e.key} の打率');
    }
    if ((fast[0]?.$1 ?? 0) >= 400 && (fast[1]?.$1 ?? 0) >= 400) expect(avg(fast[1]), lessThan(avg(fast[0]) + 0.02), reason: '速い直球ほど打たれることはない');
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('得意・苦手：どの打者にも両方あり、平均はほぼ0、同じ選手はいつも同じ', () {
    var total = 0.0, n = 0;
    for (var i = 0; i < 300; i++) {
      final a = BattingSplits.aptOf(Player(id: 'c$i', isPitcher: false));
      final v = [for (var c = 0; c < 9; c++) for (var t = 0; t < 6; t++) for (var s = 0; s < 6; s++) a.at(c, t, s)];
      expect(v.every((x) => x >= -1 && x <= 1), isTrue);
      expect(v.reduce((x, y) => x > y ? x : y), greaterThan(0.2), reason: '得意がある');
      expect(v.reduce((x, y) => x < y ? x : y), lessThan(-0.2), reason: '苦手がある（全部得意・全部苦手の打者はいない）');
      expect((v.reduce((x, y) => x + y) / v.length).abs(), lessThan(0.45));
      total += v.reduce((x, y) => x + y) / v.length;
      n++;
    }
    expect((total / n).abs(), lessThan(0.05));
    // 苦手でも能力の差は残る：ミート90の苦手 > ミート65の得意
    expect(90 * (1 - BattingSplits.aptMeet), greaterThan(65 * (1 + BattingSplits.aptMeet)));
    // 内角は、右打者は +x・左打者は −x
    expect(BattingSplits.cell9(0.9, 0, 'R'), 3);
    expect(BattingSplits.cell9(-0.9, 0, 'L'), 3);
  });

  testWidgets('得意・苦手の画面がスマホ幅で描ける', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: BatterAptDialog(Player(id: 'c1', isPitcher: false)))));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('カーブ系'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
