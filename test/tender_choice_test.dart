// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:npb_pennant_app/screens/reinforce_screens.dart';
import 'package:npb_pennant_app/screens/transfer_guide_screens.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/roster_engine.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 育成テンダー：自球団の対象選手は「支配下で再契約／育成で再契約／自由契約」を選ぶ。選ばないと12月1日に自由契約
void main() {
  test('自球団の対象選手の3つの選び方と、選ばなかったとき', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    a.myTeamId = a.teams[1].id;
    final my = a.myTeam!;
    while (RosterEngine.freeSlots(my) < 3) {
      a.releasePlayer(my.players.where((p) => !p.ikusei).last);
    }
    // はじめの世界には育成選手がいないので、支配下の4人を育成にする
    final iku = my.players.where((p) => !p.isPartner && !p.foreignSlot).toList().reversed.take(4).toList();
    for (final p in iku) {
      p.ikusei = true;
    }
    expect(iku.length, 4, reason: '育成選手が4人要る');
    for (final p in iku) {
      p.ikuseiYears = 3;
    }
    a.currentDate = DateTime(a.currentDate.year, 11, 20);
    a.tenderStartForTest();
    final mine = a.tenders.where((c) => c['from'] == my.id).toList();
    expect(mine.length, greaterThanOrEqualTo(4));
    // 他球団の提示は外して、自球団の選び方だけを見る
    for (final c in mine) {
      c['offers'] = <String, int>{};
    }
    expect(a.myTenderUndecided.length, mine.length);
    expect(a.undecidedBefore(DateTime(a.currentDate.year, 12, 1)).any((s) => s.startsWith('育成テンダー')), isTrue);
    expect(a.undecidedBefore(DateTime(a.currentDate.year, 11, 27)), isEmpty, reason: '期限の前なら知らせない');

    Map<String, dynamic> caseOf(int i) => mine.firstWhere((c) => c['pid'] == iku[i].id);
    expect(a.tenderChoose(caseOf(0), 'shihaika'), isNull);
    expect(a.tenderChoose(caseOf(1), 'ikusei'), isNull);
    expect(a.tenderChoose(caseOf(3), 'release'), isNull);
    expect(a.freeAgents.any((f) => f.player.id == iku[3].id && f.reason == '育成満了'), isTrue, reason: '自由契約を選ぶと、すぐ自由契約の一覧へ');
    expect(a.tenders.any((c) => c['pid'] == iku[3].id), isFalse);

    a.currentDate = DateTime(a.currentDate.year, 12, 1);
    a.tenderResolveForTest();
    final ids = my.players.map((p) => p.id).toSet();
    expect(ids.contains(iku[0].id) && !iku[0].ikusei, isTrue, reason: '支配下で再契約');
    expect(ids.contains(iku[1].id) && iku[1].ikusei, isTrue, reason: '育成で再契約（育成のまま残る）');
    expect(iku[1].ikuseiYears, 3, reason: '年数は通算のまま');
    expect(ids.contains(iku[2].id), isFalse, reason: '選ばなかった選手は自由契約');
    expect(a.freeAgents.any((f) => f.player.id == iku[2].id), isTrue);
  });

  test('育成で再契約を選んでも、他球団から支配下の提示があれば選手はそちらへ', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    a.myTeamId = a.teams[1].id;
    final my = a.myTeam!;
    final p = my.players.lastWhere((p) => !p.isPartner && !p.foreignSlot)
      ..ikusei = true
      ..ikuseiYears = 3;
    a.currentDate = DateTime(a.currentDate.year, 11, 20);
    a.tenderStartForTest();
    final c = a.tenders.firstWhere((c) => c['pid'] == p.id);
    final other = a.leagueTeams.firstWhere((t) => t.id != my.id && RosterEngine.freeSlots(t) > 0);
    c['offers'] = <String, int>{other.id: a.tenderSalary(p)};
    a.tenderChoose(c, 'ikusei');
    a.tenderResolveForTest();
    expect(other.players.any((x) => x.id == p.id && !x.ikusei), isTrue);
  });

  testWidgets('補強タブ・案内・テンダー・大リーグ移籍の画面が出る', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState a;
    await tester.runAsync(() async {
      a = AppState(AppDatabase(NativeDatabase.memory()));
      while (!a.loaded) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
    });
    a.myTeamId = a.teams[1].id;
    final my = a.myTeam!;
    final p = my.players.lastWhere((p) => !p.isPartner && !p.foreignSlot)
      ..ikusei = true
      ..ikuseiYears = 3;
    a.currentDate = DateTime(a.currentDate.year, 11, 20);
    a.tenderStartForTest();
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    for (final w in <Widget>[
      Scaffold(body: ReinforceTab(app: a, team: my, onChanged: () {})),
      OffseasonGuideScreen(app: a),
      TenderScreen(app: a),
      MlbPartnerScreen(app: a),
    ]) {
      await tester.pumpWidget(MaterialApp(home: w));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
    // テンダーの画面：自球団の対象に3つの選択と「選ばないと自由契約」
    await tester.pumpWidget(MaterialApp(home: TenderScreen(app: a)));
    expect(find.text('支配下で再契約'), findsWidgets);
    expect(find.textContaining('このままだと12月1日に自由契約'), findsWidgets);
    await tester.tap(find.text('育成で再契約').first);
    await tester.pump();
    expect(a.tenderChoice(a.tenders.firstWhere((c) => c['pid'] == p.id)), 'ikusei');
    expect(find.text('✓ 育成で再契約'), findsOneWidget);
  });
}
