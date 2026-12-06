import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/engine/draft_engine.dart';
import 'package:npb_pennant_app/screens/draft_screen.dart';
import 'package:npb_pennant_app/utils/standings.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/roster_engine.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// トレードで2つ以上の球団から指名権をもらったとき、その球団の枠で自球団が指名できる
void main() {
  test('2球団から2位を譲渡されたら、2位で3人指名できる', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    a.myTeamId = a.teams[1].id;
    final my = a.myTeam!;
    while (RosterEngine.freeSlots(my) < 12) {
      a.releasePlayer(my.players.where((p) => !p.ikusei).last);
    }
    final others = a.leagueTeams.where((t) => t.id != my.id).toList();
    final ta = others[0], tb = others[5];
    a.pickOwner = {'2|${ta.id}': my.id, '2|${tb.id}': my.id, '3|${tb.id}': my.id};
    expect(a.tradablePicks(my).length, 4 + 3, reason: '自分の2〜5位＋もらった3つ');
    final s = a.createDraftSession();
    final turns = <String>[]; // 自球団の番が来たときの「元の球団|巡」
    var guard = 0;
    while (s.stage != 'ikusei' && s.stage != 'done' && guard++ < 800) {
      if (s.stage == 'first') {
        s.bidFirst(s.firstPending.contains(my.id) ? s.pool.firstWhere((p) => !p.ikuseiTier && p.knownTo(my.id)) : null);
      } else if (s.stage == 'comp') {
        s.bidComp(s.myCompPending ? s.autoCompBids(my.id) : null);
      } else if (s.currentTeamId == my.id) {
        final ord = s.orderFor(s.round);
        turns.add('${ord[s.cursor]}|${s.round}');
        if (s.round > 4) {
          s.pass();
        } else {
          s.pick(s.pool.firstWhere((p) => !p.ikuseiTier && p.knownTo(my.id)));
        }
      } else {
        s.runUntilMine();
      }
    }
    final mine = s.picks.where((p) => p.teamId == my.id && !p.ikusei).toList();
    // ignore: avoid_print
    print(turns);
    // ignore: avoid_print
    print([for (final p in mine) '${p.round}${p.traded ? '(譲渡)' : ''}']);
    expect(mine.where((p) => p.round == 2).length, 3);
    expect(mine.where((p) => p.round == 2 && p.traded).length, 2);
    expect(mine.where((p) => p.round == 3).length, 2);
  });

  Future<AppState> app(int free) async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    a.myTeamId = a.teams[1].id;
    while (RosterEngine.freeSlots(a.myTeam!) < free) {
      a.releasePlayer(a.myTeam!.players.where((p) => !p.ikusei).last);
    }
    return a;
  }

  test('おまかせ：★は全員指名（本指名は10人まで、残りは育成）', () async {
    final a = await app(14);
    final my = a.myTeamId;
    final s0 = a.createDraftSession();
    // 自球団が知っている候補のうち、CPU があまり欲しがらない13人に★（本指名の候補）
    final known = s0.pool.where((p) => p.knownTo(my) && !p.ikuseiTier).toList()..sort((x, y) => s0.score(my, x).compareTo(s0.score(my, y)));
    final fav = known.take(13).toList();
    for (final p in fav) {
      p.watched = true;
    }
    final s = a.createDraftSession();
    s.runAll();
    final mine = s.picks.where((p) => p.teamId == my).toList();
    final main = mine.where((p) => !p.ikusei).toList(), ik = mine.where((p) => p.ikusei).toList();
    // ignore: avoid_print
    print('本指名 ${main.length}（★${main.where((p) => p.prospect.watched).length}） 育成 ${ik.length}（★${ik.where((p) => p.prospect.watched).length}）');
    expect(main.length, 10, reason: '本指名は10人（枠は14）');
    expect(main.every((p) => p.prospect.watched), isTrue, reason: '本指名は★から');
    final takenByOthers = s.picks.where((p) => p.teamId != my && p.prospect.watched).length;
    expect(main.length + ik.where((p) => p.prospect.watched).length + takenByOthers, 13, reason: '★は全員、自球団か（先に取られた）他球団へ');
    for (final p in fav) {
      p.watched = false;
    }
  });

  test('おまかせ：★がなければ、見立ての下限で「全盛期までの年数×成長率」が基準以上の候補を大きい順に。本指名は枠（9）まで、残りは育成', () async {
    final keep = DraftSession.myPickMin;
    DraftSession.myPickMin = 12;
    addTearDown(() => DraftSession.myPickMin = keep);
    final a = await app(9);
    final my = a.myTeamId;
    for (final p in a.prospects) {
      p.watched = false;
    }
    final s = a.createDraftSession();
    expect(s.myMainCap, 9);
    s.runAll();
    final main = s.picks.where((p) => p.teamId == my && !p.ikusei).toList();
    final all = s.picks.where((p) => p.teamId == my).toList();
    expect(all.every((p) => s.myValue(p.prospect) >= DraftSession.myPickMin), isTrue, reason: '基準以上だけ');
    expect(main.length, lessThanOrEqualTo(9));
    // ignore: avoid_print
    print('本指名 ${main.length} 育成 ${all.length - main.length}  基準以上で残った自球団の候補 ${s.pool.where((p) => p.knownTo(my) && s.myValue(p) >= DraftSession.myPickMin).length}');
    // 2位以降の指名は、その時点で残っていた候補の中で順位がいちばん上
    final rest = main.where((p) => p.round >= 2 && !p.comp).toList();
    for (final pk in rest) {
      expect(s.myRank(pk.prospect), greaterThan(0), reason: '${pk.prospect.player.registeredName}');
    }
    final ranks = [for (final pk in rest) s.myRank(pk.prospect)];
    // ignore: avoid_print
    print([for (final pk in rest) '${pk.prospect.player.age}歳 才${pk.prospect.talentLo} 向${pk.prospect.ambitionLo} ${s.myValue(pk.prospect).toStringAsFixed(1)}']);
    for (var i = 1; i < ranks.length; i++) {
      expect(ranks[i], lessThanOrEqualTo(ranks[i - 1]), reason: '大きい順');
    }
  });

  testWidgets('ビジョン：譲渡された2位は、元の球団の枠に「→ 自球団（譲渡）」で出る', (tester) async {
    final keep = DraftSession.myPickMin;
    DraftSession.myPickMin = 0; // 表示だけを見る（基準で指名が減らないように）
    addTearDown(() => DraftSession.myPickMin = keep);
    late AppState a;
    await tester.runAsync(() async => a = await app(12));
    final my = a.myTeamId;
    final ta = a.leagueTeams.firstWhere((t) => t.id != my);
    a.pickOwner = {'2|${ta.id}': my};
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: DraftScreen(appState: a)));
    await tester.pump();
    await tester.tap(find.text('残りをおまかせ'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // おまかせのあとはビジョンのタブ。発表を全部出す
    expect(find.text('第1巡　選択希望選手'), findsOneWidget);
    final skip = find.textContaining('発表を飛ばす');
    await tester.ensureVisible(skip.first);
    await tester.tap(skip.first);
    await tester.pump(const Duration(milliseconds: 600));
    final chip2 = find.widgetWithText(ChoiceChip, '2位');
    await tester.ensureVisible(chip2);
    await tester.tap(chip2);
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('→ ${teamShort(a.myTeam!)}（譲渡）'), findsOneWidget);
    // その札は元の球団の枠の中にある（同じ枠に元の球団の名前）
    final card = find.ancestor(of: find.textContaining('（譲渡）'), matching: find.byType(Container)).first;
    expect(find.descendant(of: card, matching: find.text(teamShort(ta))), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(DraftPick(2, my, a.prospects.first, traded: true, fromTeamId: ta.id).slotTeamId, ta.id);
  });

  test('おまかせ：譲渡された指名権で取る分は、自球団の枠の10人に数えない', () async {
    final keep = DraftSession.myPickMin;
    DraftSession.myPickMin = 0; // 人数だけを見る
    addTearDown(() => DraftSession.myPickMin = keep);
    final a = await app(20);
    final my = a.myTeamId;
    final others = a.leagueTeams.where((t) => t.id != my).toList();
    a.pickOwner = {for (final rd in [2, 3, 4, 5]) '$rd|${others[0].id}': my, '2|${others[4].id}': my};
    final s = a.createDraftSession();
    s.runAll();
    final main = s.picks.where((p) => p.teamId == my && !p.ikusei).toList();
    // ignore: avoid_print
    print([for (final p in main) p.label]);
    expect(main.where((p) => !p.traded).length, 10);
    expect(main.where((p) => p.traded).length, 5);
  });

  test('おまかせで会議が終わったあとも、自球団だけ育成の続きを指名できる', () async {
    final a = await app(12);
    final my = a.myTeamId;
    final s = a.createDraftSession();
    s.runAll();
    expect(s.stage, 'done');
    final before = s.picks.where((p) => p.teamId == my && p.ikusei).toList();
    final others = s.picks.where((p) => p.teamId != my).length;
    expect(s.canContinueIkusei, isTrue);
    s.continueIkusei();
    expect(s.stage, 'ikusei');
    expect(s.currentTeamId, my, reason: 'すぐ自球団の番');
    for (var i = 0; i < 3; i++) {
      expect(s.myTurn, isTrue);
      s.pick(s.pool.firstWhere((p) => p.knownTo(my)));
    }
    s.pass();
    expect(s.stage, 'done');
    final after = s.picks.where((p) => p.teamId == my && p.ikusei).toList();
    expect(after.length, before.length + 3);
    expect(s.picks.where((p) => p.teamId != my).length, others, reason: 'ほかの球団は指名しない');
    final lastBefore = before.isEmpty ? 0 : before.map((p) => p.round).reduce((x, y) => x > y ? x : y);
    expect(after.skip(before.length).every((p) => p.round > lastBefore), isTrue, reason: '続きの巡');
  });

  testWidgets('会議のあとの「育成で続けて指名」ボタン', (tester) async {
    late AppState a;
    await tester.runAsync(() async => a = await app(12));
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: DraftScreen(appState: a)));
    await tester.pump();
    await tester.tap(find.text('残りをおまかせ'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('育成で続けて指名'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('育成ドラフト'), findsWidgets);
    expect(find.text('育成指名を終える'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
