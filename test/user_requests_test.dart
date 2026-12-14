import 'dart:io';
import 'dart:math';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/awards.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';
import 'package:npb_pennant_app/engine/career_path.dart';
import 'package:npb_pennant_app/engine/condition_engine.dart';
import 'package:npb_pennant_app/engine/draft_engine.dart';
import 'package:npb_pennant_app/engine/foreign_engine.dart';
import 'package:npb_pennant_app/engine/game_news.dart';
import 'package:npb_pennant_app/engine/growth_curve.dart';
import 'package:npb_pennant_app/engine/growth_engine.dart';
import 'package:npb_pennant_app/engine/item_news.dart';
import 'package:npb_pennant_app/engine/match_simulator.dart';
import 'package:npb_pennant_app/engine/other_league_engine.dart';
import 'package:npb_pennant_app/models/other_league.dart';
import 'package:npb_pennant_app/engine/roster_engine.dart';
import 'package:npb_pennant_app/engine/trade_rumor.dart';
import 'package:npb_pennant_app/engine/transfer_engine.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/screens/active_draft_screen.dart';
import 'package:npb_pennant_app/screens/awards_screen.dart';
import 'package:npb_pennant_app/screens/contract_screen.dart';
import 'package:npb_pennant_app/screens/home_screen.dart';
import 'package:npb_pennant_app/widgets/awards_view.dart';
import 'package:npb_pennant_app/screens/number_board_screen.dart';
import 'package:npb_pennant_app/screens/office_screen.dart';
import 'package:npb_pennant_app/screens/order_tabs/lineup_tab.dart';
import 'package:npb_pennant_app/screens/order_tabs/pitcher_tab.dart';
import 'package:npb_pennant_app/screens/reinforce_screens.dart';
import 'package:npb_pennant_app/screens/title_race.dart';
import 'package:npb_pennant_app/utils/app_theme.dart';
import 'package:npb_pennant_app/widgets/contract_offer_sheet.dart';
import 'package:npb_pennant_app/widgets/player_detail_dialog.dart';
import 'package:npb_pennant_app/widgets/scout_report.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('① テーマのフォントが BIZUDPGothic である', () {
    final t = AppTheme.modernLight;
    final c = AppTheme.compact(t);
    expect(t.textTheme.bodyMedium?.fontFamily, 'BIZUDPGothic');
    expect(t.appBarTheme.titleTextStyle?.fontFamily, 'BIZUDPGothic');
    expect(c.appBarTheme.titleTextStyle?.fontFamily, 'BIZUDPGothic');
  });

  testWidgets('② 別リーグ成績は寸評欄ではなく成績表に出る／③ 球団経歴は年表へ移籍経緯付きで載る', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    final t0 = app.teams[0], t1 = app.teams[1];
    final p = t0.players.firstWhere((x) => !x.isPitcher);
    p.abroad = ['2025　3A　110試合 打率.295 18本 65打点 OPS.860'];
    p.moves.add('2026年12月9日 現役ドラフトで${t1.shortName}へ（←${t0.shortName}）');
    final tl = await app.playerTimeline(p);
    expect(tl.any((e) => e.$2.contains('現役ドラフト')), isTrue);

    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.modernLight,
      home: Scaffold(body: SingleChildScrollView(child: ScoutReport(player: p, appState: app, onClose: () {}))),
    ));
    await tester.pumpAndSettle();

    // 寸評欄に「海外での成績」は出ない
    expect(find.textContaining('海外での成績'), findsNothing);

    // 経歴タブの成績表に 3A* の成績が出る（2025以前は憶測のため * とグレー）
    await tester.tap(find.text('経歴').first);
    await tester.pumpAndSettle();
    expect(find.text('3A*'), findsOneWidget);
    expect(find.text('.295'), findsAtLeastNWidgets(1));

    // 年表タブに「移籍の歩み」は別枠で出ず、年表内に現役ドラフトが出る
    await tester.tap(find.text('年表'));
    await tester.pumpAndSettle();
    expect(find.text('移籍の歩み'), findsNothing);
    expect(find.textContaining('現役ドラフト'), findsOneWidget);
  });

  test('④ オフシーズン（11/1〜1/31）の背番号変更も予約となり、一律で開幕前日に反映される', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    final t = app.teams.first;
    final p = t.players.firstWhere((x) => !x.ikusei);
    final oldNum = p.uniformNumber;
    final newNum = [for (var n = 1; n <= 99; n++) if (!t.players.any((x) => x.uniformNumber == n)) n].first;

    app.myTeamId = t.id;
    app.currentDate = DateTime(2026, 11, 15);
    app.chron.add({
      'd': '2026-11-10',
      'team': t.id,
      'k': 'join',
      't': '内野手 ${p.registeredName}(${p.age})が入団。背番号は${p.uniformText}。',
      'pid': p.id,
      'pt': '${t.name}に入団。背番号${p.uniformText}。',
    });

    final err = app.setNumber(t, p, newNum);
    expect(err, isNull);
    expect(p.uniformNumber, oldNum);
    expect(p.nextNumber, newNum);
    expect(app.chron.any((c) => c['pid'] == p.id && c['k'] == 'number'), isFalse);

    app.applyNextNumbers(DateTime(2027, 3, 25));
    expect(p.uniformNumber, newNum);
    expect(p.nextNumber, isNull);
    final tl = await app.playerTimeline(p);
    expect(tl.any((e) => e.$2.contains('背番号を${uniformLabel(oldNum)}から${uniformLabel(newNum)}に変更。')), isTrue);
    expect(tl.any((e) => e.$2.contains('背番号${uniformLabel(oldNum)}。')), isTrue);
  });

  test('④-2 シーズン途中の入団から1か月以内は即変更・入団時背番号書換、期間外と一括入替は開幕前日反映', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    final t = app.teams.first;
    app.myTeamId = t.id;
    final p = t.players.firstWhere((x) => !x.ikusei);
    final q = t.players.firstWhere((x) => !x.ikusei && x.id != p.id);
    final n14 = [for (var n = 14; n <= 99; n++) if (!t.players.any((x) => x.uniformNumber == n)) n].first;
    final n53 = [for (var n = 53; n <= 99; n++) if (n != n14 && !t.players.any((x) => x.uniformNumber == n)) n].first;
    p.uniformNumber = n14;

    final joinDate = DateTime(2026, 4, 1);
    app.currentDate = DateTime(2026, 4, 15);
    app.markNumberFree(p, joinDate);
    expect(p.numberFreeUntil, '2026-05-01');
    expect(app.numberFreeNow(p), isTrue);
    app.chron.add({
      'd': '2026-04-01',
      'team': t.id,
      'k': 'join',
      't': '外野手 ${p.registeredName}(${p.age})が来日して入団。背番号は${uniformLabel(n14)}。',
      'pid': p.id,
      'pt': '来日して${t.name}に入団。背番号${uniformLabel(n14)}。',
    });

    // 1か月以内（4/15）は即座に空き番号へ変更され、入団時の背番号から書き換わる
    final err = app.setNumber(t, p, n53);
    expect(err, isNull);
    expect(p.uniformNumber, n53);
    expect(p.nextNumber, isNull);
    expect(app.chron.any((c) => c['pid'] == p.id && c['k'] == 'number'), isFalse);

    final tlGrace = await app.playerTimeline(p);
    expect(tlGrace.any((e) => e.$2.contains('来日して${t.name}に入団。背番号${uniformLabel(n53)}。')), isTrue);
    expect(tlGrace.any((e) => e.$2.contains('背番号${uniformLabel(n14)}')), isFalse);
    final histGrace = await app.numberHistory(t);
    expect(histGrace[n14]?.any((e) => e.$2 == p.registeredName) ?? false, isFalse);
    expect(histGrace[n53]?.any((e) => e.$1 == '2026-04-01' && e.$2 == p.registeredName), isTrue);

    // 1か月経過後（5/15）およびオフ期間の一括入替は予約となり、開幕前日に反映される
    app.currentDate = DateTime(2026, 5, 15);
    expect(app.numberFreeNow(p), isFalse);
    expect(app.setNumber(t, p, n14), isNull);
    expect(p.uniformNumber, n53);
    expect(p.nextNumber, n14);

    app.currentDate = DateTime(2026, 11, 15);
    final qOld = q.uniformNumber;
    final bulkErr = app.setNumbersBulk(t, {p.id: qOld, q.id: n53});
    expect(bulkErr, isNull);
    expect(p.uniformNumber, n53);
    expect(q.uniformNumber, qOld);
    expect(p.nextNumber, qOld);
    expect(q.nextNumber, n53);

    app.applyNextNumbers(DateTime(2027, 3, 25));
    expect(p.uniformNumber, qOld);
    expect(q.uniformNumber, n53);
    expect(p.nextNumber, isNull);
    expect(q.nextNumber, isNull);

    final tl = await app.playerTimeline(p);
    expect(tl.any((e) => e.$2.contains('来日して${t.name}に入団。背番号${uniformLabel(n53)}。')), isTrue);
    expect(tl.any((e) => e.$2.contains('背番号を${uniformLabel(n53)}から${uniformLabel(qOld)}に変更。')), isTrue);
  });

  testWidgets('支配下登録: 2027/6/12・支配下65人で選手詳細ダイアログから支配下登録できる', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    app.myTeamId = app.teams.first.id;
    app.startYear = 2027;
    app.currentDate = DateTime(2027, 6, 12);
    app.seasonFinished = false;
    final my = app.myTeam!;
    final sh = my.players.where((p) => !p.ikusei).toList();
    while (sh.length > 65) {
      my.players.remove(sh.removeLast());
    }
    final ik = my.players.firstWhere((p) => p.ikusei, orElse: () {
      final p = my.players.last;
      p.ikusei = true;
      p.uniformNumber = 101;
      return p;
    });
    expect(RosterEngine.shihaikaCount(my), lessThanOrEqualTo(65));
    expect(ik.ikusei, isTrue);

    await tester.binding.setSurfaceSize(const Size(411, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => showPlayerDetail(ctx, app, ik),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('支配下登録'), findsOneWidget);
    await tester.tap(find.text('支配下登録'));
    await tester.pumpAndSettle();

    expect(find.text('登録する'), findsOneWidget);
    await tester.tap(find.text('登録する'));
    await tester.pumpAndSettle();

    expect(ik.ikusei, isFalse);
    expect(ik.uniformNumber, lessThan(100));
  });

  test('海外球団3文字略称・外国人経歴の時系列整理・コース得手不得手', () {
    expect(OtherLeagueEngine.abbr3('ロサンゼルス・ドジャース'), 'LAD');
    expect(OtherLeagueEngine.abbr3('ソウル'), 'SEO');

    final f = Player(id: 'foreign_test', lastName: 'テスト', isPitcher: false, nationality: '海外', origin: 'アメリカ', mainPos: '外野手', age: 27, abroad: [
      '2024　3A・OKC　100試合 打率.290 15本 50打点 OPS.850',
      '2023　MLB・LAD　30試合 打率.210 2本 10打点 OPS.620',
      '2023　3A・OKC　80試合 打率.305 14本 48打点 OPS.900',
      '2022　3A・OKC　115試合 打率.280 18本 65打点 OPS.830',
    ]);
    final cp = CareerPath.of(f);
    expect(cp, ['出身　アメリカ', '3A・OKC（2022）*', 'MLB・LAD／3A・OKC（2023）*', '3A・OKC（2024）*']);

    // 得意・苦手は -1.0〜1.0 に収まり、右打席と左打席では左右が入れ替わる
    final b = Player(id: 'batter_course_1', lastName: '打者', isPitcher: false, bats: 'R', mainPos: '一塁手');
    final a1 = BattingSplits.aptitude(b, -0.8, 0.8, 'R', 'ストレート', 150);
    final a2 = BattingSplits.aptitude(b, 0.8, 0.8, 'L', 'ストレート', 150);
    expect(a1, inInclusiveRange(-1.0, 1.0));
    expect(a2, inInclusiveRange(-1.0, 1.0));
    expect(a1, closeTo(a2, 1e-9));
  });

  test('試合数118/143/156の交流戦・同一リーグ試合数内訳', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    final leagueTeams = app.teams.where((t) => t.league == 'CL' || t.league == 'PL').toList();
    for (final total in [118, 143, 156]) {
      final ms = ScheduleGenerator.generateSeasonSchedule(2026, leagueTeams, games: total);
      final t0 = leagueTeams.first;
      final lgGames = ms.where((m) => m.matchType == 'LEAGUE' && (m.homeTeamId == t0.id || m.awayTeamId == t0.id)).length;
      final ilGames = ms.where((m) => m.matchType == 'INTERLEAGUE' && (m.homeTeamId == t0.id || m.awayTeamId == t0.id)).length;
      expect(lgGames + ilGames, total);
      if (total == 118) {
        expect(lgGames, 100);
        expect(ilGames, 18);
      } else if (total == 143) {
        expect(lgGames, 125);
        expect(ilGames, 18);
      } else if (total == 156) {
        expect(lgGames, 120);
        expect(ilGames, 36);
        final other = leagueTeams.firstWhere((t) => t.league != t0.league);
        final homeVs = ms.where((m) => m.matchType == 'INTERLEAGUE' && m.homeTeamId == t0.id && m.awayTeamId == other.id).length;
        final awayVs = ms.where((m) => m.matchType == 'INTERLEAGUE' && m.homeTeamId == other.id && m.awayTeamId == t0.id).length;
        expect(homeVs, 3);
        expect(awayVs, 3);
      }
    }
  });

  test('1年目のドラフトは現在のスカウト陣で1年間調べた状態で全候補が調査済みになる', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    app.myTeamId = app.teams.first.id;
    app.startYear = 2026;
    app.resetSeason();
    app.createDraftSession();
    expect(app.prospects, isNotEmpty);
    expect(app.prospects.every((p) => p.reports > 0 && p.talentLo != null), isTrue);
  });

  test('FA市場価値: B70≒1億未満〜1億・A80≒4〜5億・S90≒7〜9億（競合で6億/10億級）', () {
    Player makeBat(int ovr) => Player(
          id: 'fa_$ovr',
          lastName: '選手$ovr',
          isPitcher: false,
          mainPos: '左翼手',
          age: 29,
          proYears: 8,
          contactLeft: ovr,
          contactRight: ovr,
          power: ovr,
          eye: ovr,
          clutch: ovr,
          run: ovr,
          arm: ovr,
          throwAccuracy: ovr,
          catchSkill: ovr,
        );
    final b70 = TransferEngine.marketValue(makeBat(70), Random(1));
    final a80 = TransferEngine.marketValue(makeBat(80), Random(1));
    final s90 = TransferEngine.marketValue(makeBat(90), Random(1));
    expect(b70, inInclusiveRange(6000, 11000));
    expect(a80, inInclusiveRange(35000, 56000));
    expect(s90, inInclusiveRange(65000, 96000));
  });

  test('ニュース見出し: FA・海外FA・ポスティング・支配下登録・新外国人・戦力外がスポーツ紙風になり確定/憶測が区別される', () {
    final team = Team(id: 'T1', name: '東新', shortName: '東新', league: 'CL', players: []);
    final p = Player(id: 'p_news', lastName: '田中', firstName: '太郎', isPitcher: false, mainPos: '遊撃手', age: 27, proYears: 6, origin: 'ドミニカ共和国');

    final faDec = ItemNews.of('11/10', '東新の田中 太郎がFA宣言（Aランク）', NewsTopic.transfer, player: p, team: team);
    expect(faDec.headline, startsWith('【東新】'));
    expect(faDec.headline, contains('国内FA権行使を表明'));
    expect(faDec.headline, contains('Aランク'));
    expect(faDec.isConfirmed, isTrue);

    final overseas = ItemNews.of('12/2', '海外FA権を行使した田中 太郎のMLB移籍が決定', NewsTopic.transfer, player: p, team: team);
    expect(overseas.headline, startsWith('【東新】'));
    expect(overseas.headline, contains('海外FAでMLB移籍決定'));

    final posting = ItemNews.of('11/18', '田中 太郎のポスティング移籍を球団が容認', NewsTopic.transfer, player: p, team: team);
    expect(posting.headline, startsWith('【東新】'));
    expect(posting.headline, contains('ポスティング挑戦を球団が容認'));

    final promote = ItemNews.of('6/12', '田中 太郎を支配下登録（背番号「68」）', NewsTopic.transfer, player: p, team: team);
    expect(promote.headline, startsWith('【東新】'));
    expect(promote.headline, contains('支配下登録'));
    expect(promote.headline, contains('68'));

    final foreign = ItemNews.of('1/15', '東新が新外国人の田中 太郎（右投右打）と契約した', NewsTopic.transfer, player: p, team: team);
    expect(foreign.headline, startsWith('【東新】'));
    expect(foreign.headline, contains('新外国人'));
    expect(foreign.headline, contains('ドミニカ共和国'));

    final rel = ItemNews.of('10/12', '東新が田中 太郎に戦力外通告', NewsTopic.release, player: p, team: team);
    expect(rel.headline, startsWith('【東新】'));
    expect(rel.headline, contains('戦力外通告で退団へ'));

    final numText = '背番号の変更（開幕前日）：田中 太郎 25→7';
    final numTopic = ItemNews.topicOf(numText);
    expect(numTopic, NewsTopic.transfer);
    final numNews = ItemNews.of('3/27', numText, numTopic!, player: p, team: team);
    expect(numNews.headline, '【東新】田中 太郎の新背番号が決定！　今季から「7」で心機一転');
    expect(numNews.player, isNull);
    expect(numNews.body.any((b) => b.contains('■背番号変更一覧')), isTrue);
    expect(numNews.body.any((b) => b.contains('・田中 太郎　25 → 7')), isTrue);
    expect(numNews.teamFans.every((f) => !f.text.contains('トレード') && !f.text.contains('背番号何番')), isTrue);

    final rumor = ItemNews(NewsTopic.rumor, '11/12', '予想', '【東新】獲得調査へ', ['予想'], p, team, const [], const []);
    expect(rumor.isConfirmed, isFalse);
  });

  test('シーズン途中から開幕戦へ巻き戻すと今季成績・試合結果がリセットされ日付が開幕戦に戻る', () async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    final app = AppState(db);
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final firstReg = app.matches.where((m) => m.matchType == 'LEAGUE' || m.matchType == 'INTERLEAGUE').map((m) => m.date).reduce((a, b) => a.isBefore(b) ? a : b);
    final firstMatch = app.matches.firstWhere((m) => m.matchType == 'LEAGUE' || m.matchType == 'INTERLEAGUE');
    firstMatch.isPlayed = true;
    firstMatch.homeScore = 4;
    firstMatch.awayScore = 2;
    app.currentDate = firstReg.add(const Duration(days: 5));
    final injured = app.teams.first.players.first;
    injured.seasonStats.atBats = 12;
    injured.seasonStats.hits = 4;
    injured.injuryName = '肉離れ';
    injured.injuryDays = 14;
    injured.injurySeverity = 2;
    await app.saveData();

    expect(app.rewindToOpeningDay(), isTrue);
    await app.saveData();
    final playedAfter = app.matches.where((m) => m.isPlayed && (m.matchType == 'LEAGUE' || m.matchType == 'INTERLEAGUE')).length;
    expect(playedAfter, 0);
    expect(app.currentDate, firstReg);
    expect(app.teams.first.players.every((p) => p.seasonStats.atBats == 0 && p.seasonStats.hits == 0 && p.injuryDays == 0 && p.injuryName.isEmpty), isTrue);
    final rows = await db.select(db.matchRows).get();
    expect(rows.any((r) => r.played), isFalse);
  });

  test('自動継投では延長戦や中継ぎ疲労時でも中継ぎを優先し、先発ローテ投手は中継ぎ不在時のみ登板する', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final home = app.teams[0], away = app.teams[1];
    final sim = MatchSimulator();
    final session = sim.startGame(Match(homeTeamId: home.id, awayTeamId: away.id, date: DateTime(2026, 4, 10), matchType: 'LEAGUE'), home, away);
    session.state.inning = 12;
    session.state.isTop = true;
    final cur = session.homePitcher;
    session.gamePitchCounts[cur.id] = 130;

    final rotIds = home.rotation.take(home.rotationCount).toSet();
    final extraStarterId = rotIds.firstWhere((id) => id != cur.id);
    if (!home.active26.contains(extraStarterId)) home.active26.add(extraStarterId);
    final avail = sim.availablePitchers(session, true);
    final relievers = avail.where((p) => !rotIds.contains(p.id)).toList();
    final starters = avail.where((p) => rotIds.contains(p.id)).toList();
    expect(relievers, isNotEmpty);
    expect(starters, isNotEmpty);

    // 1) 中継ぎの体力が低くても先発ローテではなく中継ぎを選ぶ
    for (final r in relievers) {
      r.energy = (r.maxEnergy * 0.2).round();
    }
    for (final st in starters) {
      st.energy = st.maxEnergy;
    }
    sim.autoPitching(session, true);
    expect(rotIds.contains(session.homePitcher.id), isFalse);

    // 2) 中継ぎが全員登板済みで残っていないときだけ先発ローテ投手が登板する
    for (final r in relievers) {
      session.usedIds.add(r.id);
    }
    session.gamePitchCounts[session.homePitcher.id] = 130;
    sim.autoPitching(session, true);
    expect(rotIds.contains(session.homePitcher.id), isTrue);
  });

  test('強行出場の悪化率は抑えられており、怪我しにくさ(durability)が高いほど悪化しにくい', () {
    final t = Team(id: 'T1', name: '東新', shortName: '東新', league: 'CL', players: []);
    final iron = Player(id: 'p_iron', lastName: '鉄人', isPitcher: false, mainPos: '一塁手', durability: 90);
    final avg = Player(id: 'p_avg', lastName: '標準', isPitcher: false, mainPos: '一塁手', durability: 50);
    final glass = Player(id: 'p_glass', lastName: 'スペ', isPitcher: false, mainPos: '一塁手', durability: 20);
    final pIron = ConditionEngine.aggravationProb(iron, t);
    final pAvg = ConditionEngine.aggravationProb(avg, t);
    final pGlass = ConditionEngine.aggravationProb(glass, t);
    expect(pIron, lessThan(0.012));
    expect(pAvg, lessThan(0.04));
    expect(pIron, lessThan(pAvg));
    expect(pAvg, lessThan(pGlass));
    expect(ConditionEngine.injuryProb(avg, t), lessThanOrEqualTo(0.0025));
    expect(ConditionEngine.injuryProb(iron, t), lessThan(ConditionEngine.injuryProb(glass, t)));
  });

  test('MVP査定はサヨナラ・逆転・勝ち越し・同点に加点し、サヨナラ打者以外をサヨナラ見出しにしない', () {
    final home = Team(id: 'H', name: '東新', shortName: '東新', league: 'CL', players: []);
    final away = Team(id: 'A', name: '神戸', shortName: '神戸', league: 'CL', players: []);
    final m = Match(homeTeamId: 'H', awayTeamId: 'A', date: DateTime(2026, 5, 1), matchType: 'LEAGUE')
      ..isPlayed = true
      ..homeScore = 2
      ..awayScore = 1
      ..homeInningScores = [1, 0, 0, 0, 0, 0, 0, 0, 1]
      ..awayInningScores = [1, 0, 0, 0, 0, 0, 0, 0, 0]
      ..playByPlay = [
        '1回表 神戸 攻撃',
        '1回表 高橋がタイムリー 1点',
        '1回裏 東新 攻撃',
        '1回裏 佐藤がソロホームラン！ 1点',
        '9回裏 東新 攻撃',
        '9回裏 鈴木がサヨナラタイムリー！ 1点',
      ]
      ..boxScore = {
        'homeBatters': {
          '佐藤': {'ab': 4, 'h': 2, 'hr': 1, 'rbi': 1, 'bb': 0},
          '鈴木': {'ab': 4, 'h': 1, 'hr': 0, 'rbi': 1, 'bb': 0},
        },
        'awayBatters': {
          '高橋': {'ab': 4, 'h': 2, 'hr': 0, 'rbi': 1, 'bb': 0},
        },
        'homePitcher': {
          '山本': {'ip': '6.0', 'er': 1, 'so': 5, 'dec': ''},
        },
        'awayPitcher': {
          '中村': {'ip': '8.1', 'er': 2, 'so': 4, 'dec': '敗'},
        },
      };
    final mvp = GameNews.mvpOf(m);
    expect(mvp?.name, '鈴木');
    final g = GameNews.of(m, home, away);
    expect(g.headline, contains('鈴木'));
    expect(g.headline, isNot(contains('佐藤が劇的サヨナラ')));
  });

  test('現役ドラフトは支配下・日本人扱い・FA権なし（新規入団除く）から最低20名選出方式、自球団自由契約の再契約は移籍扱いにならない', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    app.myTeamId = my.id;
    // 1) 現役ドラフト: 2年目以降の日本人選手（支配下・育成とも）が対象。1年目・外国人・FA権あり・新規入団は対象外
    final reg = Player(id: 'ad_reg', lastName: '主力', isPitcher: false, mainPos: '遊撃手', age: 25, proYears: 4, salary: 3000, prevGames: 40);
    final iku2 = Player(id: 'ad_iku2', lastName: '育成2年', isPitcher: false, mainPos: '遊撃手', age: 21, proYears: 2, ikusei: true);
    final iku1 = Player(id: 'ad_iku1', lastName: '育成1年', isPitcher: false, mainPos: '遊撃手', age: 20, proYears: 1, ikusei: true);
    final frn = Player(id: 'ad_frn', lastName: '助っ人', isPitcher: false, mainPos: '遊撃手', age: 27, proYears: 3, nationality: '海外');
    final faHold = Player(id: 'ad_fa', lastName: 'FA', isPitcher: false, mainPos: '遊撃手', age: 30, proYears: 9, faService: 8);
    final newJoin = Player(id: 'ad_new', lastName: '新人', isPitcher: false, mainPos: '遊撃手', age: 22, proYears: 1, draftYear: 2027);
    expect(TransferEngine.activeDraftEligible(reg, 2027), isTrue);
    expect(TransferEngine.activeDraftEligible(iku2, 2027), isTrue);
    expect(TransferEngine.activeDraftEligible(iku1, 2027), isFalse);
    expect(TransferEngine.activeDraftEligible(frn, 2027), isFalse);
    expect(TransferEngine.activeDraftEligible(faHold, 2027), isFalse);
    expect(TransferEngine.activeDraftEligible(newJoin, 2027), isFalse);

    // 各球団の自動選出は合計20名以上（対象20名未満なら全員）かつ支配下10名以上（育成が10名未満なら支配下で補う）
    final pool = TransferEngine.autoSelectActiveDraftPool(my, 2027);
    expect(pool.length, TransferEngine.activeDraftRequiredCount(my, 2027));
    expect(pool.length, lessThanOrEqualTo(TransferEngine.activeDraftMinPick));
    expect(pool.where((x) => !x.ikusei).length, greaterThanOrEqualTo(TransferEngine.activeDraftRequiredShihaika(my, 2027)));

    // 2) 自球団自由契約→再契約（育成含む）は「再契約」になり移籍記事にならない
    final p = my.players.firstWhere((x) => !x.ikusei);
    my.players.remove(p);
    final fa = FreeAgent(p, my.id, '戦力外');
    app.freeAgents.add(fa);
    final err = app.signFreeAgent(fa, ikusei: true);
    expect(err, isNull);
    expect(p.ikusei, isTrue);
    expect(app.news.first, contains('再契約'));
    final newsItem = ItemNews.of('11/15', app.news.first, ItemNews.topicOf(app.news.first)!, player: p, team: my);
    expect(newsItem.headline, contains('再契約'));
  });

  test('外国人来日時の適応力は S100=1.20〜60=1.00 で平均60前後になる', () {
    expect(ForeignEngine.adaptMult(100), closeTo(1.20, 1e-9));
    expect(ForeignEngine.adaptMult(90), closeTo(1.15, 1e-9));
    expect(ForeignEngine.adaptMult(80), closeTo(1.10, 1e-9));
    expect(ForeignEngine.adaptMult(70), closeTo(1.05, 1e-9));
    expect(ForeignEngine.adaptMult(60), closeTo(1.00, 1e-9));
    expect(ForeignEngine.adaptMult(50), closeTo(0.95, 1e-9));

    final r = Random(42);
    var sum = 0;
    var maxAdapt = 0;
    const n = 2000;
    for (var i = 0; i < n; i++) {
      final p = ForeignEngine.make(2026, r, ikusei: false, age: 27, mean: 70);
      sum += p.adapt;
      if (p.adapt > maxAdapt) maxAdapt = p.adapt;
    }
    final avg = sum / n;
    expect(avg, inInclusiveRange(57.0, 63.0));
    expect(maxAdapt, greaterThan(95));
  });

  test('オフ期間の育成→自由契約→支配下再契約は入団時に背番号を確定せず開幕前日に決定する', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    app.myTeamId = my.id;
    app.seasonFinished = true;
    app.draftDoneYear = 2026;
    app.currentDate = DateTime(2026, 11, 20);
    expect(app.isBeforeOpeningDay(), isTrue);

    final pIk = my.players.firstWhere((x) => !x.ikusei);
    expect(app.reSignIkusei(pIk), isNull);
    await app.saveData();
    expect(pIk.ikusei, isTrue);
    expect(app.news.first, isNot(contains('背番号')));

    expect(app.releasePlayer(pIk), isNull);
    await app.saveData();
    final fa = app.freeAgents.last;
    expect(app.signFreeAgent(fa, ikusei: false), isNull);
    await app.saveData();
    expect(pIk.ikusei, isFalse);
    expect(pIk.uniformNumber, inInclusiveRange(-1, 99));
    expect(pIk.numberPending, isTrue);

    final joinChron = app.chron.lastWhere((c) => c['pid'] == pIk.id && c['k'] == 'join');
    expect('${joinChron['t']}', contains('自由契約から再契約'));
    expect('${joinChron['t']}', isNot(contains('背番号は')));

    // 仮番号を変更予約しても開幕前日までは仮番号のまま「変更」年表は残らず、開幕前日に決定する
    final tempNum = pIk.uniformNumber;
    final desired = RosterEngine.freeNumber(my, ikusei: false);
    expect(app.setNumber(my, pIk, desired), isNull);
    expect(pIk.uniformNumber, tempNum);
    expect(pIk.nextNumber, desired);
    expect(pIk.numberPending, isTrue);
    expect(app.chron.where((c) => c['pid'] == pIk.id && c['k'] == 'number'), isEmpty);

    // 開幕前日で背番号が正式決定し、年表・ニュース・背番号の変遷に「に決定」として記録される
    app.applyNextNumbers(DateTime(2027, 3, 25));
    expect(pIk.uniformNumber, desired);
    expect(pIk.nextNumber, isNull);
    expect(pIk.numberPending, isFalse);
    final numChron = app.chron.lastWhere((c) => c['pid'] == pIk.id && c['k'] == 'number');
    expect('${numChron['t']}', contains('の背番号が${uniformLabel(desired)}に決定。'));
    expect(app.news.first, contains('背番号の決定（開幕前日）：'));
    final newsItem = ItemNews.of('3/25', app.news.first, ItemNews.topicOf(app.news.first)!, team: my);
    expect(newsItem.headline, contains('に決定'));
    final hist = await app.numberHistory(my);
    expect(hist[desired]?.any((e) => e.$2 == pIk.registeredName && e.$3 == '背番号決定'), isTrue);
  });

  test('ニュース記事の順序（同日内・球団のかたまり）と複数人記事で1人だけピックアップされないこと', () async {
    final tA = Team(id: 'A', name: '球団A', shortName: 'A', league: 'CL', players: []);
    final tB = Team(id: 'B', name: '球団B', shortName: 'B', league: 'CL', players: []);
    final tC = Team(id: 'C', name: '球団C', shortName: 'C', league: 'PL', players: []);
    final p1 = Player(id: 'p1', lastName: '一', isPitcher: false, mainPos: '一塁手', age: 25, proYears: 4);
    final p2 = Player(id: 'p2', lastName: '二', isPitcher: false, mainPos: '二塁手', age: 26, proYears: 5);
    final d1 = DateTime(2026, 11, 15, 9, 0);
    final d1Later = DateTime(2026, 11, 15, 18, 0);
    final d2 = DateTime(2026, 11, 16);

    final feed = [
      (d1, ItemNews(NewsTopic.transfer, '11/15', 'A1', '【A】A1', ['A1'], p1, tA, const [], const [])),
      (d1, ItemNews(NewsTopic.transfer, '11/15', 'C1', '【C】C1', ['C1'], p2, tC, const [], const [])),
      (d1Later, ItemNews(NewsTopic.release, '11/15', 'B1', '【B】B1', ['B1'], p1, tB, const [], const [])),
      (d1, ItemNews(NewsTopic.transfer, '11/15', 'C2', '【C】C2', ['C2'], p1, tC, const [], const [])),
      (d1Later, ItemNews(NewsTopic.transfer, '11/15', 'A2', '【A】A2', ['A2'], p2, tA, const [], const [])),
      (d2, ItemNews(NewsTopic.transfer, '11/16', 'New', '【C】New', ['New'], p1, tC, const [], const [])),
    ];
    ItemNews.sortFeed(feed, leagueTeams: [tA, tB, tC], myTeamId: tB.id, groupByTeam: true);
    expect(feed.map((e) => e.$2.headline).toList(), ['【C】New', '【B】B1', '【A】A1', '【A】A2', '【C】C1', '【C】C2']);

    final relMulti = ItemNews.releaseBatch('11/10', tA, [p1, p2]);
    expect(relMulti.player, isNull);
    final relSingle = ItemNews.releaseBatch('11/10', tA, [p1]);
    expect(relSingle.player, p1);

    final draftMulti = ItemNews.draftSummary('10/31', tA, [
      (round: '1位', player: p1, school: '甲高校'),
      (round: '2位', player: p2, school: '乙大学'),
    ]);
    expect(draftMulti.player, isNull);

    final tradeNews = ItemNews.of(
      '12/1',
      'トレード成立：Aの一とBの二',
      NewsTopic.transfer,
      player: p1,
      team: tA,
      myTeamId: tA.id,
      involved: [(p1, tB), (p2, tA)],
    );
    expect(tradeNews.player, isNull);

    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final rumors = TradeRumor.recent(app.teams, DateTime(2026, 11, 20), myTeamId: app.teams.first.id, count: 3);
    expect(rumors, isNotEmpty);
    for (final r in rumors) {
      expect(r.player, isNull);
      expect(r.team, isNotNull);
      expect(r.playerTeam, isNotNull);
    }
  });

  test('移籍・退団関連の記事はタイトル・本文・コメントが矛盾しない', () {
    final team = Team(id: 'T1', name: '東新', shortName: '東新', league: 'CL', players: []);
    final p = Player(id: 'p_consistency', lastName: '山本', firstName: '一郎', isPitcher: true, mainPos: '投手', age: 27, proYears: 7);

    // 1) ポスティング契約不成立で残留
    const postNoDealTxt = 'ポスティング：山本 一郎（東新）は大リーグの球団と契約に至らず、残留します';
    final postNoDeal = ItemNews.of('12/20', postNoDealTxt, ItemNews.topicOf(postNoDealTxt)!, player: p, team: team);
    expect(postNoDeal.headline, contains('残留'));
    expect(postNoDeal.headline, isNot(contains('移籍')));
    expect(postNoDeal.body.first, contains('契約合意に至らず残留'));
    expect(postNoDeal.teamFans.any((f) => f.text.contains('メジャーでも頑張って') || f.text.contains('穴は痛い')), isFalse);

    // 2) ポスティング不承認で残留
    const postRejTxt = 'ポスティング：東新の山本 一郎の希望を、球団が認めませんでした';
    final postRej = ItemNews.of('11/10', postRejTxt, ItemNews.topicOf(postRejTxt)!, player: p, team: team);
    expect(postRej.headline, contains('不承認で残留'));
    expect(postRej.body.first, contains('認めず'));

    // 3) ポスティングでMLB移籍決定
    const postMovedTxt = 'ポスティング：山本 一郎が東新から大リーグのLADへ移籍。東新は提携枠を1つ得ました';
    final postMoved = ItemNews.of('12/15', postMovedTxt, ItemNews.topicOf(postMovedTxt)!, player: p, team: team);
    expect(postMoved.headline, contains('LADへ電撃移籍'));

    // 4) 海外FA契約不成立で残留
    const ovStayTxt = '海外FA：山本 一郎（東新）は大リーグとの契約に至らず、残留しました';
    final ovStay = ItemNews.of('12/28', ovStayTxt, ItemNews.topicOf(ovStayTxt)!, player: p, team: team);
    expect(ovStay.headline, contains('残留'));
    expect(ovStay.headline, isNot(contains('移籍決定')));

    // 5) FA未契約で自由契約
    const faUnTxt = 'FA：山本 一郎（元東新）はどこの球団とも契約せず、自由契約になりました';
    final faUn = ItemNews.of('1/5', faUnTxt, ItemNews.topicOf(faUnTxt)!, player: p, team: team);
    expect(faUn.headline, contains('自由契約'));
    expect(faUn.headline, isNot(contains('FA獲得が決定')));
    expect(faUn.body.first, contains('自由契約となった'));

    // 6) 現役引退（コーチ就任含む）
    const retireTxt = '山本 一郎が現役を引退し、投手コーチに就任しました';
    final retire = ItemNews.of('10/25', retireTxt, ItemNews.topicOf(retireTxt)!, player: p, team: team);
    expect(retire.headline, contains('現役引退'));
    expect(retire.body.join('\n'), isNot(contains('起用法しだいで')));
    expect(retire.otherFans.every((f) => !f.text.contains('拾ってくれ') && !f.text.contains('新天地')), isTrue);

    // 7) 契約更改合意せず退団
    const holdoutTxt = '山本 一郎は契約更改で合意できず、退団しました（自由契約）';
    final holdout = ItemNews.of('12/2', holdoutTxt, ItemNews.topicOf(holdoutTxt)!, player: p, team: team);
    expect(holdout.headline, contains('契約更改で合意せず退団'));
    expect(holdout.headline, isNot(contains('戦力外通告')));
  });

  test('背番号変遷は同日内でも時系列が逆転せず、空白1日未満は「人 → 人」にまとまる', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final t = app.teams.first;
    app.startYear = 2027;
    app.chronYears[2026] = [
      // #7: 2026年にAが着用開始 → 2027-03-26 にB(25→7)がA(7→1)より先に記録された場合
      {'d': '2026-04-01', 'team': t.id, 'k': 'join', 't': '内野手 選手A(24)が入団。背番号は7。'},
      // #8: Cが退団し翌日(gapDays == 1)にDが入団
      {'d': '2026-04-01', 'team': t.id, 'k': 'join', 't': '外野手 選手C(29)が入団。背番号は8。'},
      {'d': '2026-11-10', 'team': t.id, 'k': 'leave', 't': '外野手 選手C(29)が戦力外通告を受けて退団。'},
      {'d': '2026-11-11', 'team': t.id, 'k': 'join', 't': '外野手 選手D(22)がドラフト1位で入団。背番号は8。'},
      // #9: Eが退団し2日後(gapDays == 2)にFが入団 → 1日以上空白ありなので分かれる
      {'d': '2026-04-01', 'team': t.id, 'k': 'join', 't': '投手 選手E(31)が入団。背番号は9。'},
      {'d': '2026-11-10', 'team': t.id, 'k': 'leave', 't': '投手 選手E(31)が戦力外通告を受けて退団。'},
      {'d': '2026-11-12', 'team': t.id, 'k': 'join', 't': '投手 選手F(25)が自由契約から入団。背番号は9。'},
    ];
    app.chronYears[2027] = [
      {'d': '2027-03-26', 'team': t.id, 'k': 'number', 't': '外野手 選手Bの背番号を25から7に変更。'},
      {'d': '2027-03-26', 'team': t.id, 'k': 'number', 't': '内野手 選手Aの背番号を7から1に変更。'},
    ];

    final hist = await app.numberHistory(t);
    expect(hist[7], [
      ('2026-04-01', '選手A', '入団'),
      ('2027-03-26', '選手A → 選手B', '25から変更（選手Aは1へ変更）'),
    ]);
    expect(hist[8], [
      ('2026-04-01', '選手C', '入団'),
      ('2026-11-11', '選手C → 選手D', 'ドラフト1位で入団（選手Cは退団）'),
    ]);
    expect(hist[9], [
      ('2026-04-01', '選手E', '入団'),
      ('2026-11-10', '選手E', '退団（空き番号に）'),
      ('2026-11-12', '選手F', '自由契約から入団'),
    ]);
  });

  test('入退団記録パーサが年・日付・種別・球団・内容を正しく分解する', () {
    final tA = Team(id: 'A', name: '東新', shortName: '東新', league: 'CL', players: []);
    final tB = Team(id: 'B', name: '西川', shortName: '西川', league: 'PL', players: []);
    final teams = [tA, tB];

    final rDraft = parseTransaction('2026/10/31 東新 ドラフト1位（大学・甲大） 山田 太郎（投手）', teams);
    expect(rDraft.year, 2026);
    expect(rDraft.md, '10/31');
    expect(rDraft.kind, 'ドラフト');
    expect(rDraft.teamLabel, '東新');
    expect(rDraft.detail, 'ドラフト1位（大学・甲大） 山田 太郎（投手）');

    final rTrade = parseTransaction('2027/6/10 トレード 東新：佐藤 ⇄ 西川：鈴木', teams);
    expect(rTrade.kind, 'トレード');
    expect(rTrade.teamLabel, '東新⇄西川');
    expect(rTrade.teamIds, {'A', 'B'});
    expect(rTrade.detail, '佐藤 ⇄ 鈴木');

    final rFa = parseTransaction('2026/12/5 田中 FA 移籍 東新 → 西川（Aランク・2億円×3年）', teams);
    expect(rFa.kind, 'FA移籍');
    expect(rFa.teamLabel, '東新→西川');
    expect(rFa.teamIds, {'A', 'B'});

    final rRel = parseTransaction('2026/10 東新 高橋（31歳）戦力外通告', teams);
    expect(rRel.md, '10月');
    expect(rRel.kind, '戦力外');
    expect(rRel.teamLabel, '東新');

    final rRet = parseTransaction('2026/10/20 西川 伊藤 現役引退・打撃コーチに就任', teams);
    expect(rRet.kind, '引退');
    expect(rRet.group, '引退');

    final rRenew = parseTransaction('2026/11/15 東新 渡辺 契約更改 5,000万円→6,000万円', teams);
    expect(rRenew.kind, '更改');
    expect(rRenew.teamLabel, '東新');
  });

  testWidgets('タイトル画面の規定表示が崩れず、コーチとスカウトがタブ分離されている', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    final my = app.teams.first;
    app.myTeamId = my.id;

    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(home: TitleRankingScreen(app: app, league: 'CL', initial: 0)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('規定打席'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: CoachTab(app: app, team: my, onChanged: () {}))));
    await tester.pumpAndSettle();
    expect(find.text('1軍スタッフ'), findsOneWidget);
    expect(find.text('スカウト（ドラフト候補・海外の選手）'), findsNothing);

    await tester.pumpWidget(MaterialApp(home: ScoutScreen(app: app)));
    await tester.pumpAndSettle();
    expect(find.text('ドラフト候補'), findsOneWidget);
    expect(find.text('スカウト陣'), findsOneWidget);
    await tester.tap(find.text('スカウト陣'));
    await tester.pumpAndSettle();
    expect(find.text('スカウト（ドラフト候補・海外の選手）'), findsOneWidget);
  });

  test('3軍オーダーは全9守備位置を持ち、新旧セーブ形式で永続化・復元できる', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    final used = thirdUsed(my);
    final auto = app.effectiveThirdLineup(my, used: used);
    expect(auto.length, 9);
    expect(auto.map((e) => e.position).toSet(), {'捕', '一', '二', '三', '遊', '左', '中', '右', 'DH'});

    // 新形式で保存・復元
    my.thirdAuto = false;
    my.thirdLineup = [for (final e in auto) LineupEntry(playerId: e.playerId, position: e.position)];
    my.thirdRotation = app.effectiveThirdRotation(my, used: used);
    final json = my.toJson();
    final restored = Team.fromJson(json, (p) => Player.fromJson(Map<String, dynamic>.from(p as Map)));
    expect(restored.thirdAuto, isFalse);
    expect(restored.thirdLineup.length, 9);
    expect(restored.thirdLineup.first.position, auto.first.position);
    expect(restored.thirdRotation, my.thirdRotation);

    // 旧形式(List<String>)も読み込んで欠けた守備位置を補完できる
    final legacyJson = Map<String, dynamic>.from(json)..['thirdLineup'] = [for (final e in auto) e.playerId];
    final legacyTeam = Team.fromJson(legacyJson, (p) => Player.fromJson(Map<String, dynamic>.from(p as Map)));
    final effLegacy = app.effectiveThirdLineup(legacyTeam, used: used);
    expect(effLegacy.length, 9);
    expect(effLegacy.map((e) => e.position).toSet(), {'捕', '一', '二', '三', '遊', '左', '中', '右', 'DH'});
  });

  testWidgets('3軍オーダー画面は2軍と同じく守備位置の入替・守備フィールド・先発ローテ編集ができる', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    final my = app.teams.first;
    app.myTeamId = my.id;
    final pmap = {for (final p in my.players) p.id: p};
    final before = app.effectiveThirdLineup(my, used: thirdUsed(my));
    final pos0 = before[0].position;
    final pos1 = before[1].position;

    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: LineupTab(team: my, appState: app, onRosterChanged: () {}, playerMap: pmap, level: 3),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('守備位置'), findsOneWidget);

    // 1番打者の守備位置をタップし、2番打者の守備位置に変更すると両者が入れ替わる
    await tester.tap(find.byIcon(Icons.arrow_drop_down).first);
    await tester.pumpAndSettle();
    final chipFinder = pos1 == 'DH' ? find.widgetWithText(ChoiceChip, '指') : find.byWidgetPredicate((w) => w is ChoiceChip && (w.label is Text) && ((w.label as Text).data?.startsWith('$pos1 ') ?? false));
    await tester.tap(chipFinder.first);
    await tester.pumpAndSettle();
    expect(my.thirdAuto, isFalse);
    expect(my.thirdLineup[0].position, pos1);
    expect(my.thirdLineup[1].position, pos0);

    // 3軍投手タブも2軍と同じ先発ローテ・中継ぎ構成で人数変更できる
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PitcherTab(team: my, appState: app, onRosterChanged: () {}, playerMap: pmap, level: 3),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('3軍の先発ローテ'), findsOneWidget);
    expect(find.textContaining('3軍の中継ぎ'), findsOneWidget);
    final beforeRotCount = my.thirdRotationCount;
    await tester.tap(find.byTooltip('先発を1人増やす'));
    await tester.pumpAndSettle();
    expect(my.thirdRotationCount, beforeRotCount + 1);
  });

  testWidgets('2軍・3軍の投手オーダー画面で年齢・全盛期・成長率が打者と同じサイズで並列表示され360px幅で溢れない', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    final my = app.teams.first;
    app.myTeamId = my.id;
    final pmap = {for (final p in my.players) p.id: p};

    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (final lv in [2, 3]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PitcherTab(team: my, appState: app, onRosterChanged: () {}, playerMap: pmap, level: lv),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      expect(find.text('年'), findsWidgets);
      expect(find.text('全盛'), findsWidgets);
      expect(find.text('成長'), findsWidgets);
      expect(find.text('登'), findsWidgets);
      expect(find.text('防御'), findsWidgets);
      expect(find.textContaining('歳・全盛'), findsNothing);

      final rotId = (lv == 2 ? my.farmRotation : my.thirdRotation).firstWhere((id) => pmap[id] != null, orElse: () => '');
      if (rotId.isNotEmpty) {
        final p = pmap[rotId]!;
        final (pa, pb) = GrowthCurve.primeRange(p);
        final primeFinder = find.text('$pa-$pb');
        final growthFinder = find.text(p.growthRate.toStringAsFixed(2));
        expect(primeFinder, findsWidgets);
        expect(growthFinder, findsWidgets);
        final primeText = tester.widget<Text>(primeFinder.first);
        final growthText = tester.widget<Text>(growthFinder.first);
        expect(primeText.style?.fontSize, 12);
        expect(growthText.style?.fontSize, 12);
      }
    }
  });

  testWidgets('背番号変更画面で選手名をタップすると選手詳細が開き、表彰画面の沢村賞が崩れず、表彰タブに三振(－)や二塁打・OPS・最多登板(＋)が表示される', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    final my = app.teams.first;
    app.myTeamId = my.id;
    final sortedOnBoard = my.players.toList()
      ..sort((a, b) => a.ikusei != b.ikusei ? (a.ikusei ? 1 : -1) : uniformSortKey(a.uniformNumber).compareTo(uniformSortKey(b.uniformNumber)));
    final topPlayer = sortedOnBoard.first;
    final batter = my.players.firstWhere((p) => !p.isPitcher && !p.ikusei);
    final pitcher = my.players.firstWhere((p) => p.isPitcher && !p.ikusei);

    // 1. 背番号変更画面から選手名をタップすると PlayerDetailDialog が開く
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      home: NumberBoardScreen(app: app, team: my),
    ));
    await tester.pumpAndSettle();
    expect(find.text(topPlayer.listName), findsOneWidget);
    await tester.tap(find.text(topPlayer.listName));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerDetailDialog), findsOneWidget);
    await tester.tap(find.byTooltip('閉じる'));
    await tester.pumpAndSettle();

    // 2. タイトル外シーズン1位記録（三振(－)・二塁打・三塁打・四球・長打率・OPS・最多登板(＋)）と沢村賞の集計・表示確認
    batter.seasonStats
      ..games = 143
      ..atBats = 500
      ..hits = 175
      ..doubles = 45
      ..triples = 12
      ..homeRuns = 38
      ..walks = 95
      ..strikeouts = 165
      ..rbi = 110;
    pitcher.seasonStats
      ..games = 70
      ..pitchApps = 70
      ..starts = 26
      ..inningsPitched = 195 * 3
      ..wins = 18
      ..losses = 4
      ..earnedRuns = 38
      ..pitcherStrikeouts = 220;

    final aw = AwardsEngine.compute(year: 2026, teams: app.teams, matches: app.matches, championId: my.id);
    final saw = aw['sawamura'] as Map<String, dynamic>;
    expect(saw['id'], pitcher.id);
    expect(saw['winners'], isA<List>());
    final lgAw = (aw['leagues'] as Map)[my.league] as Map<String, dynamic>;
    final leaders = (lgAw['leaders'] as List).cast<Map<String, dynamic>>();
    final leaderTitles = leaders.map((e) => e['title'] as String).toSet();
    expect(leaderTitles, containsAll(['最多二塁打', '最多三塁打', '最多四球', '最高長打率', '最高OPS', '最多三振', '最多登板']));

    // 選手に各記録を付与して選手詳細の「経歴 → 表彰」タブを確認
    batter.honors.addAll([
      '2026年11月1日 最多二塁打',
      '2026年11月1日 最多三塁打',
      '2026年11月1日 最多四球',
      '2026年11月1日 最高長打率',
      '2026年11月1日 最高OPS',
      '2026年11月1日 最多三振',
    ]);
    pitcher.honors.addAll([
      '2026年11月1日 沢村賞',
      '2026年11月1日 最多登板',
    ]);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlayerDetailDialog(player: batter, appState: app, team: my, isReadOnly: true),
      ),
    ));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('経歴').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('表彰').first);
    await tester.pumpAndSettle();

    expect(find.text('記録(＋)'), findsWidgets);
    expect(find.text('記録(－)'), findsWidgets);
    expect(find.textContaining('最多二塁打（45二塁打）'), findsOneWidget);
    expect(find.textContaining('最多三塁打（12三塁打）'), findsOneWidget);
    expect(find.textContaining('最多四球（95四球）'), findsOneWidget);
    expect(find.textContaining('最高長打率（'), findsOneWidget);
    expect(find.textContaining('最高OPS（'), findsOneWidget);
    expect(find.textContaining('最多三振（165三振）'), findsOneWidget);

    // 3. AwardsScreen（タイトル発表画面）で沢村賞が360px幅でも崩れず、選手名タップで詳細が開く
    await tester.runAsync(() async {
      await app.db.setKv('awards_2026', '{"year":2026,"champion":"${my.id}","sawamura":{"id":"${pitcher.id}","name":"${pitcher.registeredName}","team":"${my.id}","teamName":"${my.shortName}","value":"18勝4敗 防御率1.75 220奪三振 195回","met":6},"leagues":{}}');
    });
    await tester.pumpWidget(MaterialApp(
      home: AwardsScreen(appState: app, year: 2026),
    ));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('沢村賞'), findsOneWidget);
    expect(find.text('基準6項目達成'), findsOneWidget);
    expect(find.textContaining('18勝4敗 防御率1.75 220奪三振 195回'), findsOneWidget);

    await tester.tap(find.text('${pitcher.registeredName}（${my.shortName}）'));
    await tester.pumpAndSettle();
    expect(find.byType(PlayerDetailDialog), findsOneWidget);
  });

  testWidgets('プロ年数はNPB在籍時はNPB年数・他リーグ在籍時はプロ入りからの総年数になり、成績表は高校・大学卒業後の独立・海外を含むプロ開始年からすべて表示される', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    final my = app.teams.first;
    app.myTeamId = my.id;
    app.startYear = 2026;

    // 1. 他リーグ在籍選手（2026年時点で25歳 → 19歳プロ入り=2020年開始・プロ7年目）
    final otherTeam = app.otherWorld!.teams.firstWhere((t) => t.leagueId == 'AAA');
    final otherBatter = otherTeam.players.firstWhere((p) => !p.isPitcher);
    otherBatter
      ..age = 25
      ..proYears = 3
      ..abroad = []
      ..abroadStats = [];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: ScoutReport(player: otherBatter, appState: app, onClose: () {})),
      ),
    ));
    await tester.pumpAndSettle();

    // 他リーグ在籍中はプロ入り（19歳=2020年）からの総年数「7年目」と表示される
    expect(find.text('7年目'), findsOneWidget);

    // 経歴タブに切り替えるとプロ開始年（2020年）から2025年までの推定成績がすべて並ぶ
    await tester.tap(find.text('経歴').first);
    await tester.pumpAndSettle();
    for (int y = 2020; y <= 2025; y++) {
      expect(find.text('$y'), findsWidgets);
    }

    // 2. この他リーグ選手がNPB球団に入団すると、NPBでのプロ年数は1年目になる
    while (RosterEngine.freeSlots(my) <= 0) {
      my.players.removeLast();
    }
    app.currentDate = DateTime(2026, 5, 1);
    final hiSal = (app.otherSalary(otherBatter) * 2).clamp(1000, 30000);
    String? err = 'retry';
    for (int w = 0; w < 20 && err != null; w++) {
      app.currentDate = DateTime(2026, 5, 1 + w * 7);
      err = app.offerOtherPlayer(otherBatter, salary: hiSal, years: 1);
    }
    expect(err, isNull);
    expect(otherBatter.proYears, 1);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: ScoutReport(player: otherBatter, appState: app, team: my, onClose: () {})),
      ),
    ));
    await tester.pumpAndSettle();
    // 能力タブに戻してNPB在籍時はNPB在籍年数の「1年目」と表示されることを確認
    await tester.tap(find.text('能力').first);
    await tester.pumpAndSettle();
    expect(find.text('1年目'), findsOneWidget);

    // 3. 高校・大学卒業後に独立リーグを経てNPB入りした日本人選手も、独立時代のプロ開始年から成績表に推定成績が残る
    final indieNpb = Player(
      id: 'indie_npb_test',
      lastName: '独立',
      firstName: '太郎',
      isPitcher: false,
      mainPos: '遊撃手',
      age: 24, // 2026年に24歳、NPB 2年目（2025年入団=23歳入団）
      proYears: 2,
      amPath: ['高校　明徳義塾高', '独立　四国・徳島'],
      draftInfo: '2024年 ドラフト4位（独立）',
    );
    my.players.add(indieNpb);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: ScoutReport(player: indieNpb, appState: app, team: my, onClose: () {})),
      ),
    ));
    await tester.pumpAndSettle();
    // NPB在籍中なのでプロ年数はNPB年数の「2年目」
    expect(find.text('2年目'), findsOneWidget);

    // 経歴タブを開くと、高校卒業後（19歳=2021年）から2024年までの独立リーグ（四国・徳島*）推定成績と2025年のNPB成績が表示される
    await tester.tap(find.text('経歴').first);
    await tester.pumpAndSettle();
    for (int y = 2021; y <= 2025; y++) {
      expect(find.text('$y'), findsWidgets);
    }
    expect(find.text('四国・徳島*'), findsWidgets);
  });

  testWidgets('オープン戦期間中は選手詳細画面に2026(OP)として一時表示され通算に含まれず、開幕すると0から始まる', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    final my = app.teams.first;
    app.myTeamId = my.id;
    app.startYear = 2026;

    // 公式戦初日より前（オープン戦期間）にする
    final firstOpen = app.matches.firstWhere((m) => m.matchType == 'OPEN');
    final firstReg = app.matches.where((m) => m.matchType == 'LEAGUE' || m.matchType == 'INTERLEAGUE').map((m) => m.date).reduce((a, b) => a.isBefore(b) ? a : b);
    app.currentDate = firstOpen.date;
    Player.showOpen = app.openPeriod;
    expect(app.openPeriod, isTrue);

    final batter = my.players.firstWhere((p) => !p.isPitcher && !p.ikusei);
    final preCareerHits = batter.career.hits;
    batter.openStats = PlayerStats(games: 8, atBats: 25, hits: 10, homeRuns: 2, rbi: 6);
    batter.farmStats = PlayerStats(games: 5, atBats: 15, hits: 6, homeRuns: 1, rbi: 3);
    batter.thirdStats = PlayerStats(games: 4, atBats: 12, hits: 4, homeRuns: 0, rbi: 2);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: ScoutReport(player: batter, appState: app, team: my, onClose: () {})),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('経歴').first);
    await tester.pumpAndSettle();

    // オープン戦期間中は「2026(OP)」として一時表示される
    expect(find.text('2026(OP)'), findsOneWidget);

    // 開幕前日を経て開幕日（試合開始前）へ日付を進めると、オープン戦の一時表示は消え、2軍・3軍成績も0にリセットされる
    app.currentDate = firstReg.subtract(const Duration(days: 2));
    app.playNextDay(); // _nextStop() により開幕前日を通過して開幕日（firstReg）の試合前に到達
    expect(DateUtils.dateOnly(app.currentDate), DateUtils.dateOnly(firstReg));
    expect(app.openPeriod, isFalse);
    expect(Player.showOpen, isFalse);
    expect(batter.seasonStats.games, 0);
    expect(batter.farmStats.games, 0);
    expect(batter.thirdStats.games, 0);
    expect(batter.career.hits, preCareerHits);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(child: ScoutReport(player: batter, appState: app, team: my, onClose: () {})),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('経歴').first);
    await tester.pumpAndSettle();
    expect(find.text('2026(OP)'), findsNothing);
  });

  test('オフシーズン入団・トレードは仮背番号となり正式決定まで経歴・背番号変遷に残らず開幕前日に一斉決定・移籍は空き番号に記載される', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    final my = app.teams[0];
    final partner = app.teams[1];
    app.myTeamId = my.id;
    app.seasonFinished = true;

    // 1. オフシーズン（10/31 ドラフト会議日）にドラフト新人が入団すると仮背番号を持ちつつ numberPending=true、年表には背番号が出ない
    app.currentDate = DateTime(2026, 10, 31);
    app.draftDoneYear = 2025; // 2026年のドラフトを実施可能にする
    expect(app.isBeforeOpeningDay(), isTrue);
    final beforeIds = {for (final p in my.players) p.id};
    app.runAutoDraft();
    await app.saveData();
    final rookies = my.players.where((p) => !beforeIds.contains(p.id)).toList();
    expect(rookies, isNotEmpty);
    final firstRookie = rookies.first;
    final tempRookieNum = firstRookie.uniformNumber;
    for (final r in rookies) {
      expect(r.uniformNumber, r.ikusei ? greaterThanOrEqualTo(100) : inInclusiveRange(-1, 99));
      expect(r.numberPending, isTrue);
      expect(r.numberFreeUntil, isEmpty);
      expect(app.numberFreeNow(r), isFalse);
    }
    final rookieJoin = app.chron.lastWhere((c) => c['pid'] == firstRookie.id && c['k'] == 'join');
    expect('${rookieJoin['t']}', isNot(contains('背番号は')));
    expect('${rookieJoin['pt']}', isNot(contains('背番号')));

    // 2. オフシーズン（11/15）のトレードで移籍してきた選手も仮背番号になり、元の球団の背番号変遷には「移籍で空き番号に」が出る
    app.currentDate = DateTime(2026, 11, 15);
    expect(app.isBeforeOpeningDay(), isTrue);
    final giveCands = my.players.where((p) => !p.ikusei && !p.numberPending).toList()
      ..sort((a, b) => RosterEngine.value(b).compareTo(RosterEngine.value(a)));
    final getCands = partner.players.where((p) => !p.ikusei).toList()
      ..sort((a, b) => RosterEngine.value(a).compareTo(RosterEngine.value(b)));
    final give0 = giveCands[0];
    final give0OldNum = give0.uniformNumber;
    final getP = getCands.first;
    final tradeErr = app.proposeTrade(partner, [giveCands[0], giveCands[1]], [getP], 0, givePicks: [(2, my.id)]);
    expect(tradeErr, isNull);
    await app.saveData();
    expect(my.players.contains(getP), isTrue);
    expect(getP.uniformNumber, inInclusiveRange(-1, 99));
    expect(getP.numberPending, isTrue);
    expect(getP.numberFreeUntil, isEmpty);
    expect(app.numberFreeNow(getP), isFalse);

    final myHistBefore = await app.numberHistory(my);
    expect(myHistBefore[tempRookieNum]?.any((e) => e.$2 == firstRookie.registeredName) ?? false, isFalse);
    expect(myHistBefore[give0OldNum]?.any((e) => e.$2 == give0.registeredName && e.$3 == '移籍で空き番号に'), isTrue);

    // 3. 既存選手の背番号変更予約（oldNum -> freeNew）と同時に、ドラフト新人(firstRookie)へ oldNum を予約する
    final existing = my.players.firstWhere((p) => !p.ikusei && !p.numberPending);
    final oldNum = existing.uniformNumber;
    final freeNew = RosterEngine.freeNumber(my, ikusei: false);
    expect(app.setNumber(my, existing, freeNew), isNull);
    expect(app.setNumber(my, firstRookie, oldNum), isNull);
    expect(existing.uniformNumber, oldNum);
    expect(firstRookie.uniformNumber, tempRookieNum);

    // 4. 開幕前日(2027/3/25)の適用で既存選手の変更と新人の正式決定が一斉に反映され、新人の仮番号は経歴・変遷に残らない
    app.applyNextNumbers(DateTime(2027, 3, 25));
    await app.saveData();
    expect(existing.uniformNumber, freeNew);
    expect(existing.nextNumber, isNull);
    expect(firstRookie.uniformNumber, oldNum);
    expect(firstRookie.numberPending, isFalse);
    expect(getP.numberPending, isFalse);

    final tlRookie = await app.playerTimeline(firstRookie);
    expect(tlRookie.any((e) => e.$2.contains('入団') && !e.$2.contains('背番号')), isTrue);
    expect(tlRookie.any((e) => e.$2 == '背番号が${uniformLabel(oldNum)}に決定。'), isTrue);
    expect(tlRookie.any((e) => e.$2.contains('${uniformLabel(tempRookieNum)}から')), isFalse);

    final myHistAfter = await app.numberHistory(my);
    expect(myHistAfter[tempRookieNum]?.any((e) => e.$2 == firstRookie.registeredName) ?? false, isFalse);
    expect(myHistAfter[oldNum]?.any((e) => e.$2.contains(firstRookie.registeredName)), isTrue);

    // 5. シーズン中（開幕後〜ドラフト会議前日：6/15）の支配下登録とトレードでは即座に確定背番号・1か月猶予期間が付与され、入団時の背番号から書き換わる
    app.seasonFinished = false;
    app.currentDate = DateTime(2026, 6, 15);
    expect(app.isBeforeOpeningDay(), isFalse);
    expect(app.isBeforeOpeningDay(DateTime(2026, 10, 30)), isFalse);
    expect(app.isBeforeOpeningDay(DateTime(2026, 10, 31)), isTrue);

    while (RosterEngine.freeSlots(my) <= 1) {
      my.players.removeWhere((p) => !p.ikusei && p.id != existing.id && p.id != firstRookie.id && p.id != getP.id && p.id != my.players.first.id);
      if (RosterEngine.freeSlots(my) <= 1) my.players.removeLast();
    }
    final ik = my.players.firstWhere((p) => p.ikusei, orElse: () => my.players.last..ikusei = true..uniformNumber = 120);
    expect(app.promoteIkusei(ik), isNull);
    await app.saveData();
    expect(ik.ikusei, isFalse);
    expect(ik.uniformNumber, inInclusiveRange(-1, 99));
    expect(ik.numberPending, isFalse);
    expect(ik.numberFreeUntil, '2026-07-15');
    expect(app.numberFreeNow(ik), isTrue);
    final ikOld = ik.uniformNumber;

    final giveSeason = my.players.where((p) => !p.ikusei && p.id != ik.id).toList()
      ..sort((a, b) => RosterEngine.value(b).compareTo(RosterEngine.value(a)));
    final getSeason = partner.players.where((p) => !p.ikusei).toList()
      ..sort((a, b) => RosterEngine.value(a).compareTo(RosterEngine.value(b)));
    final getInSeason = getSeason.first;
    app.lastTradeWith.remove(partner.id);
    expect(app.proposeTrade(partner, [giveSeason[0], giveSeason[1]], [getInSeason], 0, givePicks: [(3, my.id)]), isNull);
    await app.saveData();
    expect(getInSeason.numberPending, isFalse);
    expect(getInSeason.numberFreeUntil, '2026-07-15');
    expect(app.numberFreeNow(getInSeason), isTrue);
    final tradeOld = getInSeason.uniformNumber;

    // 猶予期間中（6/20）の個別変更・一括変更は即時反映され、入団/支配下登録記録が書き換わる
    app.currentDate = DateTime(2026, 6, 20);
    final swapIk = RosterEngine.freeNumber(my, ikusei: false);
    expect(app.setNumber(my, ik, swapIk), isNull);
    expect(ik.uniformNumber, swapIk);
    expect(ik.nextNumber, isNull);

    final swapTrade = RosterEngine.freeNumber(my, ikusei: false);
    expect(app.setNumbersBulk(my, {getInSeason.id: swapTrade}), isNull);
    expect(getInSeason.uniformNumber, swapTrade);
    expect(getInSeason.nextNumber, isNull);

    final tlIk = await app.playerTimeline(ik);
    expect(tlIk.any((e) => e.$2 == '支配下登録。背番号${uniformLabel(swapIk)}。'), isTrue);
    expect(tlIk.any((e) => e.$2.contains('変更')), isFalse);
    final tlTrade = await app.playerTimeline(getInSeason);
    expect(tlTrade.any((e) => e.$2.contains('移籍。背番号${uniformLabel(swapTrade)}。')), isTrue);
    expect(tlTrade.any((e) => e.$2.contains('変更')), isFalse);

    final myHistGrace = await app.numberHistory(my);
    expect(myHistGrace[ikOld]?.any((e) => e.$2.contains(ik.registeredName)) ?? false, isFalse);
    expect(myHistGrace[swapIk]?.any((e) => e.$2.contains(ik.registeredName) && e.$3.contains('支配下登録')), isTrue);
    expect(myHistGrace[tradeOld]?.any((e) => e.$2.contains(getInSeason.registeredName)) ?? false, isFalse);
    expect(myHistGrace[swapTrade]?.any((e) => e.$2.contains(getInSeason.registeredName)), isTrue);

    // 1か月経過後（7/20）は通常通り開幕前日予約に戻る
    app.currentDate = DateTime(2026, 7, 20);
    expect(app.numberFreeNow(ik), isFalse);
    expect(app.numberFreeNow(getInSeason), isFalse);
    final afterGrace = RosterEngine.freeNumber(my, ikusei: false);
    expect(app.setNumber(my, ik, afterGrace), isNull);
    expect(ik.uniformNumber, swapIk);
    expect(ik.nextNumber, afterGrace);
  });

  testWidgets('背番号一括変更画面に仮番号（開幕前日に決定）が表示され保存時に例外が出ない', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
      final my = app.teams[0];
      app.myTeamId = my.id;
      app.seasonFinished = true;
      app.currentDate = DateTime(2026, 10, 31);
      app.draftDoneYear = 2025;
      app.runAutoDraft();
    });
    final my = app.teams[0];
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: NumberBoardScreen(app: app, team: my)));
    await tester.pumpAndSettle();
    for (var i = 0; i < 40 && find.textContaining('仮番号（開幕前日に決定）').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -300));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('仮番号（開幕前日に決定）'), findsWidgets);
    await tester.tap(find.text('決める'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('既存セーブ（開発者版スロット1相当・joinFixV1済）が起動時に自動修復されオフ入団・移籍空き・30日以内変更・猶予期限が整う', () async {
    SharedPreferences.setMockInitialValues({});
    final tmpDir = Directory.systemTemp.createTempSync('slot1_mig_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    final dbFile = File('${tmpDir.path}/npb_pennant.sqlite');
    NativeDatabase openTestFileDb() => NativeDatabase(
          dbFile,
          setup: (rawDb) {
            rawDb.execute('PRAGMA journal_mode=WAL;');
            rawDb.execute('PRAGMA synchronous=OFF;');
          },
        );

    final app1 = AppState(AppDatabase(openTestFileDb(), false));
    while (!app1.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app1.teams[0];
    final partner = app1.teams[1];
    app1.myTeamId = my.id;
    app1.startYear = 2026;
    app1.currentDate = DateTime(2026, 5, 1);

    final initOta = partner.players.firstWhere((p) => !p.ikusei);
    final otaNum = initOta.uniformNumber;
    final rookie = Player(
      id: 'slot1_rookie_6',
      lastName: '新人',
      firstName: '六位',
      isPitcher: true,
      mainPos: '投手',
      age: 19,
      proYears: 1,
      uniformNumber: 23,
      draftInfo: '2026年ドラフト6位（高校・テスト高）',
      draftYear: 2026,
    );
    final inSeasonNew = Player(
      id: 'slot1_inseason_new',
      lastName: '途中',
      firstName: '助っ人',
      isPitcher: false,
      mainPos: '外野手',
      age: 27,
      proYears: 1,
      uniformNumber: 53,
      nationality: '海外',
      draftInfo: '外国人選手（2026年途中に自球団へ入団）',
    );
    final activeGrace = Player(
      id: 'slot1_active_grace',
      lastName: '猶予',
      firstName: '対象',
      isPitcher: true,
      mainPos: '投手',
      age: 24,
      proYears: 1,
      uniformNumber: 62,
      nationality: '海外',
      draftInfo: '外国人選手（2026年途中に自球団へ入団）',
    );
    my.players.addAll([rookie, inSeasonNew, activeGrace]);
    await app1.saveData(); // _rosterSnap へ登録（その後、旧セーブ状態として年表とフラグを上書き保存する）

    // 旧仕様の記録：
    // ・10/31 ドラフト入団に仮番号25が書かれ、開幕前に25→23へ変更
    // ・2/1 に太田が移籍（numなし）
    // ・4/10 シーズン中入団（45）→ 4/20 変更（45→53）の30日以内変更が残っている
    // ・4/20 シーズン中入団（62）で numberFreeUntil が空のまま現在5/1（30日以内）
    rookie.numberPending = false;
    rookie.numberFreeUntil = '';
    inSeasonNew.numberPending = false;
    inSeasonNew.numberFreeUntil = '';
    activeGrace.numberPending = false;
    activeGrace.numberFreeUntil = '';
    app1.chronYears[2026] = [
      {
        'd': '2025-10-31',
        'team': my.id,
        'k': 'join',
        't': '投手 ${rookie.registeredName}(18)がドラフト6位（高校・テスト高）で入団。背番号は25。',
        'pid': rookie.id,
        'pt': '高卒ドラフト6位で${my.name}に入団（テスト高）。背番号25。',
      },
      {
        'd': '2026-02-01',
        'team': my.id,
        'k': 'number',
        't': '投手 ${rookie.registeredName}の背番号を25から23に変更。',
        'pid': rookie.id,
        'pt': '背番号を25から23に変更。',
      },
      {
        'd': '2026-02-01',
        'team': partner.id,
        'k': 'leave',
        't': '${initOta.isPitcher ? '投手' : initOta.mainPosition} ${initOta.registeredName}(${initOta.age})がトレードで${my.shortName}へ移籍。',
        'pid': initOta.id,
      },
      {
        'd': '2026-04-10',
        'team': my.id,
        'k': 'join',
        't': '外野手 ${inSeasonNew.registeredName}(27)がテスト入団。背番号は45。',
        'pid': inSeasonNew.id,
        'pt': 'テスト入団で${my.name}に入団。背番号45。',
      },
      {
        'd': '2026-04-20',
        'team': my.id,
        'k': 'number',
        't': '外野手 ${inSeasonNew.registeredName}の背番号を45から53に変更。',
        'pid': inSeasonNew.id,
        'pt': '背番号を45から53に変更。',
      },
      {
        'd': '2026-04-20',
        'team': my.id,
        'k': 'join',
        't': '投手 ${activeGrace.registeredName}(24)がテスト入団。背番号は62。',
        'pid': activeGrace.id,
        'pt': 'テスト入団で${my.name}に入団。背番号62。',
      },
    ];
    app1.chronFirstYear = 2026;
    await app1.saveData();
    // すでに joinFixV1='1' かつ chronNumberFixV2 未適用の既存セーブ状態を再現して再起動
    await app1.db.setKv('joinFixV1', '1');
    await app1.db.deleteKv('chronNumberFixV2');
    await app1.db.close();

    final app = AppState(AppDatabase(openTestFileDb(), false));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    await app.saveData();
    addTearDown(() async => app.db.close());

    final myReloaded = app.teams[0];
    final partnerReloaded = app.teams[1];
    final rReloaded = myReloaded.players.firstWhere((p) => p.id == rookie.id);
    final inNewReloaded = myReloaded.players.firstWhere((p) => p.id == inSeasonNew.id);
    final graceReloaded = myReloaded.players.firstWhere((p) => p.id == activeGrace.id);

    // 1. 新人の年表が「10/31 入団（背番号なし）」「3/25 背番号が23に決定。」になっていること
    final tl = await app.playerTimeline(rReloaded);
    expect(tl.any((e) => e.$1.month == 10 && e.$1.day == 31 && e.$2.contains('ドラフト6位') && !e.$2.contains('25')), isTrue);
    expect(tl.any((e) => e.$1.month == 3 && e.$2 == '背番号が23に決定。'), isTrue);
    expect(tl.any((e) => e.$2.contains('25から')), isFalse);

    // 2. 背番号変遷：25番に仮番号が残らず、23番に決定が記録され、太田の元番号は「移籍で空き番号に」として出ること
    final myHist = await app.numberHistory(myReloaded);
    expect(myHist[25]?.any((e) => e.$2 == rookie.registeredName) ?? false, isFalse);
    expect(myHist[23]?.any((e) => e.$2 == rookie.registeredName && e.$3 == '背番号決定'), isTrue);

    final pHist = await app.numberHistory(partnerReloaded);
    expect(pHist[otaNum]?.any((e) => e.$1 == '2026-02-01' && e.$2 == initOta.registeredName && e.$3 == '移籍で空き番号に'), isTrue);

    // 3. シーズン中の30日以内変更（45→53）が入団時の背番号（53）へ統合され、45番にも変更にも残らないこと
    final tlIn = await app.playerTimeline(inNewReloaded);
    expect(tlIn.any((e) => e.$2.contains('背番号53。')), isTrue);
    expect(tlIn.any((e) => e.$2.contains('45')), isFalse);
    expect(tlIn.any((e) => e.$2.contains('変更')), isFalse);
    expect(myHist[45]?.any((e) => e.$2 == inSeasonNew.registeredName) ?? false, isFalse);
    expect(myHist[53]?.any((e) => e.$1 == '2026-04-10' && e.$2 == inSeasonNew.registeredName), isTrue);

    // 4. 現在5/1時点で入団30日以内の選手に numberFreeUntil ('2026-05-20') が復元されていること
    expect(graceReloaded.numberFreeUntil, '2026-05-20');
    expect(app.numberFreeNow(graceReloaded), isTrue);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('S25実データ由来のマイグレーション境界ケース（オフ内昇格・複数年再入団・番号重複leave）が正しく修復される', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams[0];
    app.myTeamId = my.id;
    app.startYear = 2027;
    app.currentDate = DateTime(2027, 4, 28);

    // 1. オフ内昇格（10/31 育成 #105 → 12/15 支配下 #39）：105に決定を出さず 39に決定 のみ 1 件出ること
    final promo = Player(
      id: 's25_promo_39',
      lastName: '福島',
      firstName: '宏樹',
      isPitcher: false,
      mainPos: '遊撃手',
      age: 29,
      proYears: 2,
      uniformNumber: 39,
      draftInfo: '2025年ドラフト育成5位（独立・埼玉）',
    );
    // 2. 複数年・退団後の再入団（2026 #110 → 11/1 帰国 → 11/9 再入団 #28→#98）：2026決定・leave は #110、2027決定は #98
    final longP = Player(
      id: 's25_long_98',
      lastName: 'リーランド',
      firstName: 'ロング',
      isPitcher: true,
      mainPos: '投手',
      age: 22,
      proYears: 2,
      uniformNumber: 98,
      nationality: '海外',
      draftInfo: '外国人選手（2026年・独立）',
    );
    // 3. 初期番号 #15 を別の味方（岩本）が 3/19 に取得済みの状態で、元保持者（上田）が 7/23 に離脱した leave に bogus num=15 を付けないこと
    final takenP = my.players.firstWhere((p) => p.uniformNumber == 15);
    final takerP = my.players.firstWhere((p) => p.uniformNumber == 6);
    takerP.uniformNumber = 15;
    takenP.ikusei = true;
    takenP.uniformNumber = 114;
    my.players.remove(takenP);
    my.players.addAll([promo, longP]);

    app.chronYears[2026] = [
      {
        'd': '2025-10-31',
        'team': my.id,
        'k': 'join',
        't': '遊撃手 ${promo.registeredName}(28)が育成ドラフト5位（独立・埼玉）で入団。背番号は105。',
        'pid': promo.id,
        'pt': '育成ドラフト5位で${my.name}に入団。背番号105。',
      },
      {
        'd': '2025-12-15',
        'team': my.id,
        'k': 'reg',
        't': '遊撃手 ${promo.registeredName}(28)を支配下登録。背番号は39。',
        'pid': promo.id,
        'pt': '支配下登録。背番号39。',
      },
      {
        'd': '2025-12-01',
        'team': my.id,
        'k': 'join',
        't': '投手 ${longP.registeredName}(21)が来日して入団。背番号は110。',
        'pid': longP.id,
        'pt': '来日して${my.name}に入団。背番号110。',
      },
      {
        'd': '2026-03-19',
        'team': my.id,
        'k': 'number',
        't': '投手 ${takerP.registeredName}の背番号を6から15に変更。',
        'pid': takerP.id,
        'pt': '背番号を6から15に変更。',
      },
      {
        'd': '2026-07-23',
        'team': my.id,
        'k': 'leave',
        't': '投手 ${takenP.registeredName}(20)がトレードで他球団へ移籍。',
        'pid': takenP.id,
      },
    ];
    app.chronYears[2027] = [
      {
        'd': '2026-11-01',
        'team': my.id,
        'k': 'leave',
        't': '投手 ${longP.registeredName}(22)が退団（帰国）。',
        'pid': longP.id,
        'pt': '${my.name}を退団（帰国）。',
      },
      {
        'd': '2026-11-09',
        'team': my.id,
        'k': 'join',
        't': '投手 ${longP.registeredName}(22)が自由契約から入団。背番号は28。',
        'pid': longP.id,
        'pt': '自由契約から${my.name}に入団。背番号28。',
      },
      {
        'd': '2027-03-18',
        'team': my.id,
        'k': 'number',
        't': '投手 ${longP.registeredName}の背番号を28から98に変更。',
        'pid': longP.id,
        'pt': '背番号を28から98に変更。',
      },
    ];
    app.chronFirstYear = 2026;

    await app.migrateChronNumbers();

    final promoNums = app.chronYears[2026]!.where((c) => c['pid'] == promo.id && c['k'] == 'number').toList();
    expect(promoNums, hasLength(1));
    expect(promoNums.single['t'], contains('背番号が39に決定。'));

    final longNums26 = app.chronYears[2026]!.where((c) => c['pid'] == longP.id && c['k'] == 'number').toList();
    final longLeave27 = app.chronYears[2027]!.firstWhere((c) => c['pid'] == longP.id && c['k'] == 'leave');
    final longNums27 = app.chronYears[2027]!.where((c) => c['pid'] == longP.id && c['k'] == 'number').toList();
    expect(longNums26, hasLength(1));
    expect(longNums26.single['t'], contains('背番号が110に決定。'));
    expect(longLeave27['num'], 110);
    expect(longNums27, hasLength(1));
    expect(longNums27.single['t'], contains('背番号が98に決定。'));

    final takenLeave = app.chronYears[2026]!.firstWhere((c) => c['pid'] == takenP.id && c['k'] == 'leave');
    expect(takenLeave['num'], isNull);

    final hist = await app.numberHistory(my);
    expect(hist[15]?.any((e) => e.$2 == takenP.registeredName) ?? false, isFalse);
    expect(hist[105], isNull);
    expect(hist[39]?.any((e) => e.$2 == promo.registeredName && e.$3 == '背番号決定'), isTrue);
    expect(hist[110]?.where((e) => e.$2 == longP.registeredName), hasLength(2));
    expect(hist[98]?.single.$2, longP.registeredName);
  });

  test('新人王はNPB準拠（ドラフト外外国人・提携選手は除外、5年目以内かつ前年まで投手30回/野手60打席以内は対象）', () {
    // 1) ドラフト外の海外選手・提携選手は1年目でも対象外
    final foreignNonDraft = Player(
      id: 'roy_f1',
      lastName: 'スミス',
      isPitcher: false,
      nationality: '海外',
      proYears: 1,
      draftInfo: '外国人選手（2026年・3Aから）',
      abroad: ['2025\u3000MLB・ARI\u3000100試合'],
    );
    expect(AwardsEngine.isRookieEligible(foreignNonDraft), isFalse);

    final partner = Player(
      id: 'roy_pt',
      lastName: 'ミラー',
      isPitcher: true,
      nationality: '海外',
      proYears: 1,
      partnerMlb: 'NYY',
    );
    expect(AwardsEngine.isRookieEligible(partner), isFalse);

    // 2) ドラフト経由の外国人選手は対象
    final foreignDrafted = Player(
      id: 'roy_fd',
      lastName: 'チェン',
      isPitcher: true,
      nationality: '海外',
      proYears: 1,
      draftInfo: '2026年ドラフト2位（大学）',
      draftYear: 2026,
    );
    expect(AwardsEngine.isRookieEligible(foreignDrafted), isTrue);

    // 3) 日本人5年目以内：前年まで投手30回(90アウト)以内 / 野手60打席以内は対象、超過・6年目は対象外
    final pitOk = Player(id: 'roy_p5', lastName: '投手', isPitcher: true, proYears: 5, career: PlayerStats(inningsPitched: 90));
    final pitOver = Player(id: 'roy_po', lastName: '投手', isPitcher: true, proYears: 3, career: PlayerStats(inningsPitched: 91));
    final pitYr6 = Player(id: 'roy_p6', lastName: '投手', isPitcher: true, proYears: 6, career: PlayerStats(inningsPitched: 0));
    expect(AwardsEngine.isRookieEligible(pitOk), isTrue);
    expect(AwardsEngine.isRookieEligible(pitOver), isFalse);
    expect(AwardsEngine.isRookieEligible(pitYr6), isFalse);

    final batOk = Player(id: 'roy_b5', lastName: '野手', isPitcher: false, proYears: 4, career: PlayerStats(atBats: 50, walks: 10));
    final batOver = Player(id: 'roy_bo', lastName: '野手', isPitcher: false, proYears: 2, career: PlayerStats(atBats: 51, walks: 10));
    expect(AwardsEngine.isRookieEligible(batOk), isTrue);
    expect(AwardsEngine.isRookieEligible(batOver), isFalse);
  });

  test('ポストシーズン・オールスターの1戦ずつ表記フォーマット（○/●/△）', () {
    expect(
      AwardsEngine.formatGameLine(date: '2026-10-01', awayName: '東新', homeName: 'ラクテル', awayScore: 5, homeScore: 3),
      '10/1 ○東新 5-3 ラクテル●',
    );
    expect(
      AwardsEngine.formatGameLine(date: '2026-10-02', awayName: '東新', homeName: 'ラクテル', awayScore: 2, homeScore: 2),
      '10/2 △東新 2-2 ラクテル△',
    );
  });

  test('現役ドラフトは各球団が提出した20名プールからのみ指名され、未選出の若手は守られる', () {
    final t1 = Team(id: 'T1', name: '球団1', shortName: '球1', league: 'CL', players: [
      Player(id: 't1_star', lastName: '有望若手', isPitcher: false, mainPos: '遊撃手', age: 20, proYears: 2, contactLeft: 80, contactRight: 80, power: 80, talent: 85),
      for (var i = 0; i < 22; i++)
        Player(id: 't1_$i', lastName: '選手$i', isPitcher: i.isEven, mainPos: i.isEven ? '投手' : '外野手', age: 28, proYears: 5, contactLeft: 50, contactRight: 50),
    ]);
    final t2 = Team(id: 'T2', name: '球団2', shortName: '球2', league: 'CL', players: [
      for (var i = 0; i < 22; i++)
        Player(id: 't2_$i', lastName: '他選手$i', isPitcher: i.isEven, mainPos: i.isEven ? '投手' : '外野手', age: 28, proYears: 5, contactLeft: 50, contactRight: 50),
    ]);
    final pool1 = TransferEngine.autoSelectActiveDraftPool(t1, 2027);
    expect(pool1, hasLength(20));
    expect(pool1.any((p) => p.id == 't1_star'), isFalse);

    final moves = TransferEngine.runActiveDraft([t1, t2], 2027, (t, cands) => cands.first);
    expect(moves, hasLength(2));
    expect(moves.any((m) => m.$3.id == 't1_star'), isFalse);
  });

  testWidgets('SeasonAwardsBody はオールスター・ポストシーズンの1戦ずつ結果を表示する', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
    });
    final t0 = app.teams[0];
    final t1 = app.teams[1];
    final aw = {
      'year': 2026,
      'champion': t0.id,
      'leagues': {
        'CL': {'pennant': t0.id, 'games': 156, 'qualifiedPa': 483, 'qualifiedIp': 156, 'titles': [], 'mvp': {'ranking': []}, 'rookie': {'ranking': []}, 'b9': [], 'gg': []},
        'PL': {'pennant': app.teams[6].id, 'games': 156, 'qualifiedPa': 483, 'qualifiedIp': 156, 'titles': [], 'mvp': {'ranking': []}, 'rookie': {'ranking': []}, 'b9': [], 'gg': []},
      },
      'sawamura': {'none': true},
      'comeback': {'none': true},
      'series': [
        {
          'id': 'JS',
          'label': '日本シリーズ',
          'high': t0.id,
          'low': t1.id,
          'winner': t0.id,
          'mvp': 'テスト選手',
          'score': '4勝0敗',
          'games': [
            {'date': '2026-10-17', 'away': t1.id, 'home': t0.id, 'awayScore': 3, 'homeScore': 5},
          ],
        },
      ],
      'allStarGames': [
        {'date': '2026-07-14', 'away': 'CL_ALLSTAR', 'home': 'PL_ALLSTAR', 'awayScore': 4, 'homeScore': 2, 'mvp': '球宴MVP選手'},
      ],
    };
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SeasonAwardsBody(app: app, year: 2026, awards: aw),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('10/17'), findsOneWidget);
    expect(find.textContaining('3-5'), findsOneWidget);
    expect(find.textContaining('7/14 ○A選抜 4-2 B選抜●'), findsOneWidget);
  });

  testWidgets('ActiveDraftScreen はステップ1→事前入札→1巡目・連鎖指名へ進める', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
      app.myTeamId = app.teams.first.id;
    });
    await tester.pumpWidget(MaterialApp(home: ActiveDraftScreen(app: app)));
    await tester.pumpAndSettle();
    expect(find.textContaining('① 自球団の放出候補を選出'), findsOneWidget);
    expect(find.textContaining('提出リストを確定して事前入札へ'), findsOneWidget);
    await tester.tap(find.textContaining('提出リストを確定して事前入札へ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('② 事前入札（人気投票）'), findsOneWidget);
    await tester.tap(find.textContaining('1巡目を開始'));
    await tester.pumpAndSettle();
    expect(find.textContaining('③ 1巡目・連鎖指名'), findsOneWidget);
  });

  test('外国人選手はオフでもシーズン中でも来日1年目になり、元NPB選手は復帰時に以前のNPB年数+1になる', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    app.myTeamId = my.id;
    app.startYear = 2027;
    app.offAfterSeason = true;
    app.currentDate = DateTime(2026, 11, 20);

    final fOff = Player(id: 'f_off', lastName: 'オフ来日', isPitcher: false, nationality: '海外', mainPos: '外野手', salary: 500, proYears: 3);
    app.foreignPool.add(fOff);
    final err1 = app.signForeign(fOff, salary: 1000, years: 1);
    expect(err1, isNull);
    expect(fOff.proYears, 1);

    // シーズン途中（5月）に外国人獲得 → 1年目
    app.offAfterSeason = false;
    app.currentDate = DateTime(2027, 5, 10);
    final fMid = Player(id: 'f_mid', lastName: '途中来日', isPitcher: true, nationality: '海外', mainPos: '投手', salary: 500, proYears: 4);
    app.foreignPool.add(fMid);
    final err2 = app.signForeign(fMid, salary: 1000, years: 1);
    expect(err2, isNull);
    expect(fMid.proYears, 1);

    // NPB 5年目の選手が独立リーグから日本球界復帰 → 6年目
    final indyTeam = OTeam(id: 'IND1', name: '高知', short: '高知', leagueId: 'JP1', players: []);
    final ob = Player(id: 'npb_ret', lastName: '復帰選手', isPitcher: false, nationality: '日本', mainPos: '内野手', proYears: 5, salary: 500, age: 27);
    indyTeam.players.add(ob);
    app.otherWorld = OtherWorld(teams: [indyTeam], simDate: DateTime(2027, 5, 10), seasonYear: 2027, fromNpb: {'npb_ret': '2026年11月 戦力外'});
    for (var day = 0; day < 60; day++) {
      app.currentDate = DateTime(2027, 5, 10).add(Duration(days: day * 7));
      final r = app.offerOtherPlayer(ob, salary: 5000, years: 1);
      if (r == null) break;
    }
    expect(my.players.contains(ob), isTrue);
    expect(ob.proYears, 6);
  });

  test('シーズン終了後の翌年度にはオープン戦成績がリセットされ openPeriod が false になる', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final p = app.teams.first.players.first;
    p.openStats = PlayerStats(games: 15, atBats: 40, hits: 14);
    app.offAfterSeason = true;
    app.resetSeason(keepDate: true);
    expect(p.openStats.games, 0);
    expect(p.openStats.hits, 0);
    expect(app.openPeriod, isFalse);
  });

  test('成長フェーズが戻ると、戻ったフェーズが新たに3年間固定となり後ろにずれる', () {
    // 過渡期(31歳) → 全盛期へ戻り
    final p1 = Player(id: 'rev1', lastName: '戻り1', isPitcher: false, age: 31, primeStart: 27, riseLen: 2, primeLen: 4, transLen: 2);
    expect(GrowthEngine.phaseOf(p1), GrowthPhase.transition);
    GrowthEngine.revertPhase(p1);
    expect(GrowthEngine.phaseOf(p1), GrowthPhase.prime); // 31歳（当年）
    expect(GrowthEngine.phaseOf(p1, age: 32), GrowthPhase.prime); // 1年目
    expect(GrowthEngine.phaseOf(p1, age: 33), GrowthPhase.prime); // 2年目
    expect(GrowthEngine.phaseOf(p1, age: 34), GrowthPhase.prime); // 3年目
    expect(GrowthEngine.phaseOf(p1, age: 35), GrowthPhase.transition); // 4年目に過渡期へ

    // 衰退期(33歳) → 過渡期へ戻り（transLen=2 でも 4 に拡張されて3年間固定になる）
    final p2 = Player(id: 'rev2', lastName: '戻り2', isPitcher: false, age: 33, primeStart: 27, riseLen: 2, primeLen: 4, transLen: 2);
    expect(GrowthEngine.phaseOf(p2), GrowthPhase.decline);
    GrowthEngine.revertPhase(p2);
    expect(GrowthEngine.phaseOf(p2), GrowthPhase.transition); // 33歳（当年）
    expect(GrowthEngine.phaseOf(p2, age: 34), GrowthPhase.transition); // 1年目
    expect(GrowthEngine.phaseOf(p2, age: 35), GrowthPhase.transition); // 2年目
    expect(GrowthEngine.phaseOf(p2, age: 36), GrowthPhase.transition); // 3年目
    expect(GrowthEngine.phaseOf(p2, age: 37), GrowthPhase.decline); // 4年目に衰退期へ
  });

  test('円熟の選手は過渡期・衰退期に身体能力が衰える一方で技術系能力が上昇する', () {
    // GrowthCurve.mature(p) == true になる ID を探索
    var matureId = '';
    for (var i = 0; i < 100; i++) {
      final cand = Player(id: 'mat_$i', lastName: '円熟', isPitcher: false);
      if (GrowthCurve.mature(cand)) {
        matureId = cand.id;
        break;
      }
    }
    expect(matureId, isNotEmpty);

    final p = Player(
      id: matureId,
      lastName: '熟練',
      isPitcher: false,
      mainPos: '遊撃手',
      age: 32,
      primeStart: 27,
      riseLen: 2,
      primeLen: 4,
      transLen: 3,
      contactLeft: 60,
      contactRight: 60,
      clutch: 60,
      throwAccuracy: 60,
      catchSkill: 60,
      fieldSS: 60,
      run: 70,
      arm: 70,
      power: 70,
    );
    expect(GrowthEngine.phaseOf(p), GrowthPhase.transition);
    final runBefore = p.run, armBefore = p.arm, powerBefore = p.power;
    final contactBefore = p.contactLeft, catchBefore = p.catchSkill, fieldBefore = p.fieldSS;
    for (var y = 0; y < 3; y++) {
      GrowthEngine.decline(p, GrowthPhase.transition, Random(100 + y));
    }
    expect(p.run, lessThan(runBefore));
    expect(p.arm, lessThan(armBefore));
    expect(p.power, lessThan(powerBefore));
    expect(p.contactLeft, greaterThan(contactBefore));
    expect(p.catchSkill, greaterThan(catchBefore));
    expect(p.fieldSS, greaterThan(fieldBefore));
  });

  test('弾道が練習メニューに含まれ、1〜100と-5〜25°が比例配分されて値が上がるほど伸びにくくなり練習で成長する', () {
    final p = Player(id: 'traj_1', lastName: '強打', isPitcher: false, trajectory: 3, trajectoryVal: 75);
    expect(p.launchAngle, closeTo(17.5, 1e-9));
    p.setTrajectoryVal(1);
    expect(p.trajectory, 1);
    expect(p.launchAngle, closeTo(-4.7, 1e-9)); // マイナス打球角度
    p.setTrajectoryVal(100);
    expect(p.trajectory, 4);
    expect(p.launchAngle, closeTo(25.0, 1e-9));
    p.setTrajectoryVal(50);
    expect(p.trajectory, 2);
    expect(p.launchAngle, closeTo(10.0, 1e-9));

    final trajStat = GrowthEngine.stats.firstWhere((s) => s.key == 'trajectoryVal');
    expect(GrowthEngine.needExp(trajStat, 20), lessThan(GrowthEngine.needExp(trajStat, 50)));
    expect(GrowthEngine.needExp(trajStat, 50), lessThan(GrowthEngine.needExp(trajStat, 75)));
    expect(GrowthEngine.needExp(trajStat, 75), lessThan(GrowthEngine.needExp(trajStat, 90)));

    expect(GrowthEngine.practiceOptions(p), contains('弾道'));
    expect(GrowthEngine.menuValue(p, '弾道'), '2（10.0°）');

    p.practiceInstruction = '弾道';
    final t = Team(id: 'T1', name: 'テスト', shortName: 'テス', league: 'CL', players: [p]);
    GrowthEngine.advanceDays([t], DateTime(2026, 2, 1), DateTime(2026, 8, 1)); // 練習だけなら半年で1〜2上がる
    expect(p.trajectoryVal, greaterThan(50));
  });

  test('契約更改で1割台や1軍未出場の選手は能力が高くても昇給・倍増要求せず、好成績選手のみ昇給する', () async {
    SharedPreferences.setMockInitialValues({});
    final app = AppState(AppDatabase(NativeDatabase.memory()));
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    app.myTeamId = my.id;

    // 1) OVRが高くても打率1割台（.180）なら現年俸以下（倍増要求しない）
    final slump = Player(
      id: 'ct_slump',
      lastName: '不振選手',
      isPitcher: false,
      mainPos: '遊撃手',
      age: 26,
      proYears: 5,
      contactLeft: 78,
      contactRight: 78,
      power: 78,
      salary: 2000,
      trust: 20, // 信頼が低くても上限超えの要求をしない
    );
    final slumpStats = PlayerStats(games: 60, atBats: 200, hits: 36, homeRuns: 2, walks: 10);
    app.prevSeasonStats[slump.id] = slumpStats;
    expect(TransferEngine.maxRaiseMult(slump, stats: slumpStats), 1.0);
    expect(TransferEngine.renewTarget(slump, stats: slumpStats), lessThanOrEqualTo(slump.salary));
    expect(app.renewAsk(slump), lessThanOrEqualTo(slump.salary));

    // 2) 1軍未出場でも同様に昇給要求しない
    final unused = Player(
      id: 'ct_unused',
      lastName: '二軍暮らし',
      isPitcher: true,
      mainPos: '投手',
      age: 24,
      proYears: 4,
      velocity: 152,
      pitchPower: 75,
      control: 70,
      salary: 1500,
      trust: 25,
    );
    app.prevSeasonStats[unused.id] = PlayerStats();
    expect(app.renewAsk(unused), lessThanOrEqualTo(unused.salary));

    // 3) 好成績の主力はしっかり昇給できる
    final star = Player(
      id: 'ct_star',
      lastName: '活躍選手',
      isPitcher: false,
      mainPos: '外野手',
      age: 26,
      proYears: 5,
      contactLeft: 80,
      contactRight: 80,
      power: 82,
      salary: 1500,
    );
    final starStats = PlayerStats(games: 145, atBats: 520, hits: 162, doubles: 30, homeRuns: 32, rbi: 98, walks: 65);
    expect(TransferEngine.maxRaiseMult(star, stats: starStats), 2.0);
    expect(TransferEngine.renewTarget(star, stats: starStats), greaterThan(star.salary));

    // 4) 前年比テスト：試合数・OPSが大きく下がったら打率.260でも昇給なし
    final prevGood = PlayerStats(games: 140, atBats: 500, hits: 145, doubles: 25, homeRuns: 20, walks: 55);
    final curDrop = PlayerStats(games: 95, atBats: 320, hits: 83, doubles: 12, homeRuns: 7, walks: 25);
    expect(TransferEngine.maxRaiseMult(star, stats: curDrop, prevStats: prevGood), 1.0);
    expect(TransferEngine.renewTarget(star, stats: curDrop, prevStats: prevGood), lessThanOrEqualTo(star.salary));

    // 5) 100試合以上＋横ばい（若手1億未満=1.15、1億以上=1.05）＆1億超の減額制限40%
    final steadyStats = PlayerStats(games: 138, atBats: 495, hits: 142, doubles: 24, homeRuns: 19, walks: 52);
    expect(TransferEngine.maxRaiseMult(star, stats: steadyStats, prevStats: prevGood), 1.15);
    final highPaid = Player(id: 'ct_hi', lastName: '高年俸', isPitcher: false, salary: 20000, age: 32);
    expect(TransferEngine.maxRaiseMult(highPaid, stats: steadyStats, prevStats: prevGood), 1.05);
    expect(TransferEngine.renewTarget(highPaid, stats: slumpStats), 12000); // 2億の-40% = 1億2000万

    // 6) 試合数増（80→130試合）＋成績維持なら昇給上限が開く
    final prevSub = PlayerStats(games: 80, atBats: 240, hits: 64, homeRuns: 5, walks: 20);
    final curReg = PlayerStats(games: 130, atBats: 460, hits: 132, doubles: 20, homeRuns: 16, walks: 45);
    expect(TransferEngine.maxRaiseMult(star, stats: curReg, prevStats: prevSub), 2.0);
  });

  testWidgets('契約更改画面は未更改選手を上に・更改済み選手を下に表示し、希望金額を青字で表示する', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
      final my = app.teams.first;
      app.myTeamId = my.id;
      app.currentDate = DateTime(2026, 11, 10);
      final signed = my.players.firstWhere((p) => !p.ikusei && p.contractYears == 1);
      app.renewSigned.add(signed.id);
    });
    await tester.pumpWidget(MaterialApp(home: ContractScreen(app: app)));
    await tester.pumpAndSettle();
    expect(find.text('未更改選手'), findsOneWidget);
    expect(find.textContaining('希望 '), findsWidgets);
    await tester.scrollUntilVisible(find.text('更改済み・対象外'), 500, scrollable: find.byType(Scrollable).first);
    expect(find.text('更改済み・対象外'), findsOneWidget);
  });

  testWidgets('ポスティング希望選手は12月1日まで契約更改に表示されず交渉不可、不成立なら12月から更改できる', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    late Player ace;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
      final my = app.teams.first;
      app.myTeamId = my.id;
      app.currentDate = DateTime(2026, 11, 10);
      ace = my.players.firstWhere((p) => !p.ikusei && p.contractYears == 1);
      app.postingAsk[ace.id] = 'ok';
    });

    // 11月：ポスティング交渉中は契約更改画面に表示されず、offerRenewal も不可
    expect(app.canRenewPlayer(ace), isFalse);
    expect(app.offerRenewal(ace, ace.salary, 1), contains('ポスティング交渉中'));
    await tester.pumpWidget(MaterialApp(home: ContractScreen(app: app)));
    await tester.pumpAndSettle();
    expect(find.textContaining(ace.registeredName), findsNothing);

    // 12月1日：ポスティング不成立で残留 → 未更改選手に表示され、12月中に年俸交渉できる
    app.currentDate = DateTime(2026, 12, 1);
    app.postingAsk.clear();
    app.postingFailedRenew.add(ace.id);
    expect(app.canRenewPlayer(ace), isTrue);
    await tester.pumpWidget(MaterialApp(home: ContractScreen(app: app)));
    await tester.pumpAndSettle();
    expect(find.textContaining(ace.registeredName), findsOneWidget);
    expect(find.text('ポスティング不成立・未更改'), findsOneWidget);
  });

  test('提携枠候補は才能・向上心が高く伸びしろが長い', () {
    for (final value in [65.0, 80.0, 95.0]) {
      final cands = ForeignEngine.partnerProspects(2027, Random(value.toInt()), value, 'ニューヨーク・ヤンキース');
      expect(cands.length, 5);
      for (final p in cands) {
        expect(p.age, inInclusiveRange(19, 23));
        expect(p.talent, greaterThanOrEqualTo(70));
        expect(p.ambition, greaterThanOrEqualTo(75));
        expect(p.growthRate, greaterThanOrEqualTo(1.8));
        expect(p.primeStart, greaterThanOrEqualTo(p.age + 4));
        expect(p.riseLen, greaterThanOrEqualTo(3));
        expect(p.primeLen, greaterThanOrEqualTo(5));
      }
    }
  });

  test('提携枠ブースト: 既存セーブの提携選手に才能+10・向上心+20（100上限）が一度だけ適用される', () async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    final app1 = AppState(db);
    while (!app1.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final p1 = app1.teams.first.players.firstWhere((p) => !p.ikusei);
    p1.partnerMlb = 'ニューヨーク・ヤンキース';
    p1.talent = 65;
    p1.ambition = 70;
    final p2 = app1.teams.first.players.lastWhere((p) => !p.ikusei && p.id != p1.id);
    p2.partnerMlb = 'ロサンゼルス・ドジャース';
    p2.talent = 95;
    p2.ambition = 90;
    await app1.saveData();
    await db.setKv('partnerBoostV1', '');

    final app2 = AppState(db);
    while (!app2.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final boosted1 = app2.teams.first.players.firstWhere((p) => p.id == p1.id);
    final boosted2 = app2.teams.first.players.firstWhere((p) => p.id == p2.id);
    expect(boosted1.talent, 75);
    expect(boosted1.ambition, 90);
    expect(boosted2.talent, 100);
    expect(boosted2.ambition, 100);

    // 2回目の読み込みでは再ブーストされない
    final app3 = AppState(db);
    while (!app3.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final again1 = app3.teams.first.players.firstWhere((p) => p.id == p1.id);
    expect(again1.talent, 75);
    expect(again1.ambition, 90);
    await db.close();
  });

  test('提携選手は期間中に自由契約・戦力外・交渉決裂退団・トレード・現役ドラフト不可、満了後は通常外国人扱い', () async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    final app = AppState(db);
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    final other = app.teams[1];
    app.myTeamId = my.id;
    app.currentDate = DateTime(2026, 11, 10);

    final p = my.players.firstWhere((x) => !x.ikusei);
    p.nationality = '海外';
    p.faService = 0;
    p.partnerMlb = 'ニューヨーク・ヤンキース';
    p.partnerUntil = 2030;
    p.trust = 0;
    p.salary = 2000;

    // 提携期間中は外国人枠外
    expect(p.isPartner, isTrue);
    expect(p.foreignSlot, isFalse);

    // 戦力外・自由契約・転任・引退勧告・トレード・現役ドラフト・CPU戦力外は不可
    expect(app.releasePlayer(p), isNotNull);
    expect(my.players.contains(p), isTrue);
    expect(app.offerStaffRole(p, '打撃'), isNotNull);
    expect(app.adviseRetire(p), isNotNull);
    expect(TransferEngine.activeDraftEligible(p, 2026), isFalse);
    expect(TransferEngine.cpuReleases(my).contains(p), isFalse);

    app.currentDate = DateTime(2026, 6, 1);
    expect(app.proposeTrade(other, [p], [], 0), isNotNull);

    // 大幅減俸＋信頼0でも契約交渉決裂で自由契約にならない
    app.currentDate = DateTime(2026, 11, 10);
    for (var i = 0; i < 5; i++) {
      app.offerRenewal(p, 450, 1);
      expect(my.players.contains(p), isTrue);
      expect(app.freeAgents.any((f) => f.player.id == p.id), isFalse);
    }

    // 提携期間満了後に残留した場合、通常外国人枠として扱われる
    p.partnerMlb = '';
    expect(p.isPartner, isFalse);
    expect(p.foreignSlot, isTrue);
    await db.close();
  });

  testWidgets('ホーム画面: 現役ドラフト前は試合開始レイアウトを出さず、CS中はドラフト表記にならない', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
      final my = app.teams.first;
      final t2 = app.teams[1];
      final t3 = app.teams[2];
      app.myTeamId = my.id;

      // 1) CS期間中で自チームは試合なし・他球団のCSがある日（10/14）
      app.startYear = 2026;
      app.draftDoneYear = 2026;
      app.currentDate = DateTime(2026, 10, 14);
      app.matches.clear();
      app.matches.add(Match(homeTeamId: t2.id, awayTeamId: t3.id, date: DateTime(2026, 10, 14), matchType: 'CS'));
    });

    expect(app.nextStopLabel(), '今日のCS');
    expect(app.nextStopLabel(), isNot(contains('ドラフト')));
    await tester.pumpWidget(MaterialApp(home: HomeScreen(appState: app)));
    await tester.pumpAndSettle();
    expect(find.text('今日のCSを進める'), findsOneWidget);
    expect(find.textContaining('ドラフト会議'), findsNothing);

    // 2) 現役ドラフト前（12/5）および当日（12/9）：VSレイアウトにならず現役ドラフト予定が表示される
    app.matches.clear();
    app.matches.add(Match(homeTeamId: app.teams[1].id, awayTeamId: app.teams[2].id, date: DateTime(2026, 10, 14), matchType: 'CS')
      ..homeScore = 4
      ..awayScore = 2
      ..isPlayed = true);
    app.matches.add(Match(homeTeamId: app.teams.first.id, awayTeamId: app.teams[1].id, date: DateTime(2027, 2, 20), matchType: 'OPEN'));
    app.seasonFinished = true;
    app.offAfterSeason = true;
    app.activeDraftYear = 2025;
    app.currentDate = DateTime(2026, 12, 8);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(appState: app)));
    await tester.pumpAndSettle();
    expect(find.text('VS'), findsNothing);
    expect(find.text('現役ドラフト（12/9）まで進める'), findsOneWidget);
    // 直近の他球団試合結果カードも表示される
    expect(find.text('10/14 の試合結果（他球団含む）'), findsOneWidget);
    expect(find.text('2 - 4'), findsOneWidget);

    app.currentDate = DateTime(2026, 12, 9);
    await tester.pumpWidget(MaterialApp(home: HomeScreen(appState: app)));
    await tester.pumpAndSettle();
    expect(find.text('VS'), findsNothing);
    expect(find.text('現役ドラフトを行う'), findsOneWidget);
  });

  test('現役ドラフトは1巡目のみ・事前入札の票総和1位から連鎖指名・ループ時は逆ウェーバー・同一球団は1名上限', () async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    final app = AppState(db);
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }

    // 1) 4球団での連鎖・ループ検証（逆ウェーバー: t0, t1, t2, t3）
    //    t0=東新, t1=広島, t2=ラクテル, t3=西京 とする
    final t0 = app.teams[0], t1 = app.teams[1], t2 = app.teams[2], t3 = app.teams[3];
    final sub = [t0, t1, t2, t3];
    final pools = {for (final t in sub) t.id: TransferEngine.autoSelectActiveDraftPool(t, 2027)};
    // 事前入札: t0に1票、t1に2票（別々の選手に1票ずつ→総和2票）、t2に1票、t3に0票 → t1(2票)が1位人気で最初に指名
    final preBids = <String, Player?>{
      t0.id: pools[t1.id]![0],
      t1.id: pools[t0.id]![0],
      t2.id: pools[t1.id]![1],
      t3.id: pools[t2.id]![0],
    };
    final votes = TransferEngine.tallyActiveDraftVotes(sub, preBids);
    expect(votes[t1.id], 2);
    expect(votes[t0.id], 1);
    expect(votes[t2.id], 1);
    expect(votes[t3.id], 0);
    expect(TransferEngine.activeDraftFirstTeam(sub, votes)?.id, t1.id);

    // 連鎖を意図的にループさせる：
    //   t1 → t2から指名 → 次はt2
    //   t2 → t1から指名（t1は既に指名済み＝ループ！）→ 逆ウェーバー順で未指名トップのt0へ
    //   t0 → t3から指名 → 次はt3
    //   t3 → まだ指名されていないt0から指名（1巡終了）
    final pickOrder = <String>[];
    final moves4 = TransferEngine.runActiveDraft(
      sub,
      2027,
      (me, cands) {
        pickOrder.add(me.id);
        if (me.id == t1.id) return cands.firstWhere((p) => t2.players.contains(p));
        if (me.id == t2.id) return cands.firstWhere((p) => t1.players.contains(p));
        if (me.id == t0.id) return cands.firstWhere((p) => t3.players.contains(p));
        return cands.first;
      },
      pools: pools,
      preBids: preBids,
    );
    expect(pickOrder, [t1.id, t2.id, t0.id, t3.id]);
    expect(moves4.length, 4);
    expect(moves4.map((m) => m.$1.id).toSet().length, 4); // 各球団から最大1名のみ
    expect(moves4.map((m) => m.$2.id).toSet().length, 4); // 各球団1巡目のみ

    // 2) 全12球団でも1巡目のみ・全員1名ずつ獲得＆1名ずつ放出（デッドロックなし）
    final order12 = app.teams;
    final pools12 = {for (final t in order12) t.id: TransferEngine.autoSelectActiveDraftPool(t, 2027)};
    final preBids12 = app.buildActiveDraftPreBids(order12, pools12);
    final moves12 = TransferEngine.runActiveDraft(order12, 2027, app.pickActiveDraftCpu, pools: pools12, preBids: preBids12);
    expect(moves12.length, 12);
    expect(moves12.map((m) => m.$1.id).toSet().length, 12);
    expect(moves12.map((m) => m.$2.id).toSet().length, 12);
    await db.close();
  });

  test('経歴修正: 独立リーグ選手に大卒が付かず、統一フォーマット・育成再契約記録・同一球団まとめニュースが動く', () async {
    SharedPreferences.setMockInitialValues({});
    // 1) 独立リーグ選手に「大学」が付かない
    final indy = Player(id: 'indy_u', lastName: '独立', isPitcher: false, mainPos: '遊撃手', age: 25, proYears: 2);
    final derived = CareerPath.derive(indy, '独立', last: 'BC・新潟');
    expect(derived.any((s) => s.startsWith('大学')), isFalse);

    indy.amPath = ['高校　大阪高（大阪）', '大学　大和大', '独立　BC・新潟'];
    expect(CareerPath.amateurSteps(indy).any((s) => s.startsWith('大学')), isFalse);

    // 2) 統一経歴フォーマット（高校→大学→東新(2024〜2026)→MLB・LAA(2027〜2028)→広島(2029〜2030)）
    final exNpb = Player(
      id: 'ex_npb',
      lastName: '復帰',
      isPitcher: false,
      mainPos: '外野手',
      age: 29,
      amPath: ['高校　大阪高（大阪）', '大学　大和大'],
      abroad: [
        '2028　MLB・LAA　120試合 打率.270 15本 55打点 OPS.790',
        '2027　MLB・LAA　110試合 打率.260 12本 45打点 OPS.760',
      ],
    );
    final uni = CareerPath.unified(
      exNpb,
      npbStints: [
        (2024, '東新'),
        (2025, '東新'),
        (2026, '東新'),
        (2029, '広島'),
        (2030, '広島'),
      ],
    );
    expect(uni, ['大阪高', '大和大', '東新（2024〜2026）', 'MLB・LAA（2027〜2028）', '広島（2029〜2030）']);

    // 3) 育成再契約が moves と 年表(chron) に残る
    final db = AppDatabase(NativeDatabase.memory());
    final app = AppState(db);
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    app.myTeamId = my.id;
    app.matches.clear();
    app.seasonFinished = true;
    app.offAfterSeason = true;
    app.draftDoneYear = 2026;
    app.currentDate = DateTime(2026, 11, 20);
    final p = my.players.firstWhere((x) => !x.ikusei);
    final err = app.reSignIkusei(p);
    expect(err, isNull);
    expect(p.moves.any((m) => m.contains('育成再契約')), isTrue);
    final chronList = await app.chronicleOf(app.startYear);
    expect(chronList.any((c) => c['pid'] == p.id && '${c['t']}'.contains('育成再契約')), isTrue);

    // 4) 同一球団・複数選手のまとめニュース
    final ps = my.players.take(3).toList();
    final faBatch = ItemNews.teamEventBatch('11/10', my, ps, kind: 'fa_declare', topic: NewsTopic.transfer, myTeamId: my.id);
    expect(faBatch.headline, contains('3選手'));
    expect(faBatch.headline, contains('FA宣言'));
    final prBatch = ItemNews.teamEventBatch('7/20', my, ps, kind: 'promote', topic: NewsTopic.transfer, myTeamId: my.id);
    expect(prBatch.headline, contains('3選手'));
    expect(prBatch.headline, contains('支配下登録'));
    await db.close();
  });

  testWidgets('統一契約UIとFA1軍登録日数持ち越し（145日上限）が正しく動作する', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    late Player p;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
      final my = app.teams.first;
      app.myTeamId = my.id;
      p = my.players.firstWhere((x) => !x.ikusei);
      p.faService = 2;
      p.faCarryDays = 0;
      p.regDays = 160; // 1年で規定145日超 → faEffectiveDaysは145上限
    });

    expect(p.faEffectiveDays, 145);

    // 規定未満の持ち越し計算：carry=100 + regDays=60 -> 次年持ち越し分
    p.faCarryDays = 100;
    p.regDays = 60;
    expect(p.faEffectiveDays, 160);

    // 統一契約UIシートに直近2年の主要成績・希望額・契約年数・1年あたり年俸が表示される
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: ElevatedButton(
            onPressed: () => showContractOfferSheet(
              context: ctx,
              app: app,
              player: p,
              title: '契約更改',
              initialYears: 2,
              preferredYears: 2,
              askForYears: (y) => 3000,
            ),
            child: const Text('開く'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('開く'));
    await tester.pumpAndSettle();
    expect(find.text('直近2年の主要成績'), findsOneWidget);
    expect(find.textContaining('希望額（2年'), findsOneWidget);
    expect(find.text('契約年数'), findsOneWidget);
    expect(find.text('1年あたり '), findsOneWidget);
  });

  test('表彰8カテゴリ分類と他リーグ引退OB抽出', () {
    // ⑦ 8カテゴリ分類
    expect(ScoutReport.classifyHonor('2026年11月1日 首位打者'), 'タイトル');
    expect(ScoutReport.classifyHonor('2026年11月1日 MVP'), 'タイトル');
    expect(ScoutReport.classifyHonor('2026年11月1日 新人王'), 'タイトル');
    expect(ScoutReport.classifyHonor('2026年11月1日 沢村賞'), 'タイトル');
    expect(ScoutReport.classifyHonor('2026年11月1日 カムバック賞'), 'タイトル');
    expect(ScoutReport.classifyHonor('2026年11月1日 ベストナイン（一塁手）'), '表彰');
    expect(ScoutReport.classifyHonor('2026年11月1日 ゴールデングラブ（遊撃手）'), '表彰');
    expect(ScoutReport.classifyHonor('2026年6月1日 5月 月間MVP（野手）'), '表彰');
    expect(ScoutReport.classifyHonor('2026年6月20日 交流戦MVP'), '表彰');
    expect(ScoutReport.classifyHonor('2026年6月20日 交流戦首位打者'), '表彰');
    expect(ScoutReport.classifyHonor('2026年4月1日 プロ初安打'), 'プロ初記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 シーズン200安打（205安打）'), 'シーズン記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 トリプルスリー'), 'シーズン記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 30本30盗塁'), 'シーズン記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 シーズン15勝（17勝）'), 'シーズン記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 10ホールド10セーブ'), 'シーズン記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 首位打者 2位（.318）'), 'シーズン記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 最多二塁打（38二塁打）'), 'シーズン記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 最多三振（145三振）'), 'シーズン記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 3年連続100安打'), 'シーズン連続記録');
    expect(ScoutReport.classifyHonor('2026年6月10日 サイクル安打'), '試合記録');
    expect(ScoutReport.classifyHonor('2026年6月10日 1試合4安打'), '試合記録');
    expect(ScoutReport.classifyHonor('2026年6月10日 1試合15奪三振'), '試合記録');
    expect(ScoutReport.classifyHonor('2026年6月10日 ノーヒットノーラン'), '試合記録');
    expect(ScoutReport.classifyHonor('2026年6月10日 完全試合'), '試合記録');
    expect(ScoutReport.classifyHonor('2026年7月5日 15試合連続安打'), '連続試合記録');
    expect(ScoutReport.classifyHonor('2026年6月3日 通算100本塁打達成（東新）'), '通算記録');

    // ⑤ 他リーグで引退した元NPB選手が retiredExNpbOut に収集される
    final kboTeam = OTeam(id: 'KBO_1', name: 'ソウル', short: 'ソウル', leagueId: 'KBO');
    final vet = Player(
      id: 'ex_npb_vet_1',
      lastName: '引退',
      firstName: '太郎',
      isPitcher: false,
      mainPos: '外野手',
      age: 42,
      proYears: 18,
    );
    kboTeam.players.add(vet);
    final world = OtherWorld(
      teams: [kboTeam],
      simDate: DateTime(2026, 12, 31),
      seasonYear: 2026,
      fromNpb: {vet.id: '2026年12月 移籍（東新→ソウル）'},
    );
    final retiredOut = <(Player, String, String)>[];
    OtherLeagueEngine.newYear(world, 2027, Random(1), retiredExNpbOut: retiredOut);
    expect(retiredOut.any((e) => e.$1.id == vet.id && e.$2.contains('東新') && e.$3 == 'ソウル'), isTrue);
  });

  testWidgets('契約更改の再契約選手は新人扱いにならず、表彰タブで初・連続回数と年なし記録も表示される', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    late Team my;
    late Player vet;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
      my = app.teams.first;
      app.myTeamId = my.id;
      app.currentDate = DateTime(app.startYear, 11, 20);
      vet = my.players.firstWhere((x) => !x.ikusei && x.proYears >= 5);
      vet.offJoin = app.offseasonYear;
      vet.contractYears = 1;
      my.players = [vet];
      vet.honors = [
        '2026年11月1日 首位打者',
        '2027年11月1日 首位打者',
        '2029年11月1日 首位打者',
        '通算1000安打達成',
      ];
    });

    // ② ContractScreen で再契約済みベテランは「契約済み」になり「新人（来年から）」にならない
    await tester.pumpWidget(MaterialApp(home: ContractScreen(app: app)));
    await tester.pumpAndSettle();
    expect(find.text('契約済み'), findsWidgets);
    expect(find.text('新人（来年から）'), findsNothing);

    // ⑦ ScoutReport 表彰タブ：初・2年連続2回目・3回目＋年なし記録も欠落しない
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ScoutReport(player: vet, appState: app, team: my, onClose: () {}),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('経歴').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('表彰').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('首位打者（初）'), findsOneWidget);
    expect(find.textContaining('首位打者（2年連続2回目）'), findsOneWidget);
    expect(find.textContaining('首位打者（3回目）'), findsOneWidget);
    expect(find.textContaining('通算1000安打達成'), findsOneWidget);
  });

  test('過去記録バックフィルと3軍過去年度成績の読み込み', () async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    final app = AppState(db);
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    final p1 = my.players.firstWhere((x) => !x.isPitcher && !x.ikusei);
    final p2 = my.players.firstWhere((x) => !x.isPitcher && !x.ikusei && x.id != p1.id);

    // 過去2年分の seasonRecords（3軍成績 'third' 含む）を保存
    final s2024 = PlayerStats(games: 130, atBats: 480, hits: 140, homeRuns: 15, rbi: 60);
    final s2025 = PlayerStats(games: 143, atBats: 560, hits: 205, homeRuns: 32, rbi: 105, doubles: 35);
    final s2025Second = PlayerStats(games: 135, atBats: 500, hits: 160, homeRuns: 28, rbi: 90, doubles: 30);
    final t2025 = PlayerStats(games: 42, atBats: 120, hits: 36, homeRuns: 4, rbi: 18);
    await db.saveRecords(2024, [
      SeasonRecordsCompanion.insert(
        season: 2024,
        kind: 'team',
        refId: my.id,
        teamId: my.id,
        json: '{"name":"${my.name}","league":"${my.league}","wins":70,"losses":70,"draws":3}',
      ),
      SeasonRecordsCompanion.insert(
        season: 2024,
        kind: 'player',
        refId: p1.id,
        teamId: my.id,
        json: '{"name":"${p1.registeredName}","pos":"${p1.mainPosition}","stats":${_json(s2024.toJson())},"farm":{},"third":{}}',
      ),
    ]);
    await db.saveRecords(2025, [
      SeasonRecordsCompanion.insert(
        season: 2025,
        kind: 'team',
        refId: my.id,
        teamId: my.id,
        json: '{"name":"${my.name}","league":"${my.league}","wins":75,"losses":65,"draws":3}',
      ),
      SeasonRecordsCompanion.insert(
        season: 2025,
        kind: 'player',
        refId: p1.id,
        teamId: my.id,
        json: '{"name":"${p1.registeredName}","pos":"${p1.mainPosition}","stats":${_json(s2025.toJson())},"farm":{},"third":${_json(t2025.toJson())}}',
      ),
      SeasonRecordsCompanion.insert(
        season: 2025,
        kind: 'player',
        refId: p2.id,
        teamId: my.id,
        json: '{"name":"${p2.registeredName}","pos":"${p2.mainPosition}","stats":${_json(s2025Second.toJson())},"farm":{},"third":{}}',
      ),
    ]);
    // 3軍の過去年度成績が取得できる
    final thirdHist = await app.playerThirdHistory(p1.id);
    expect(thirdHist.length, 1);
    expect(thirdHist.first.$1, 2025);
    expect(thirdHist.first.$3.games, 42);
    expect(thirdHist.first.$3.hits, 36);

    // 過去の awards_2025・chron_2025 を保存し、フラグを消して再ロードでバックフィルを検証
    await db.setKv('awards_2025', '{"leagues":{"${my.league}":{"titles":[{"title":"首位打者","winners":[{"id":"${p1.id}"}]}],"mvp":{"winners":[{"id":"${p1.id}"}]}}}}');
    await db.setKv('chron_2025', '[{"d":"2025-04-02","team":"${my.id}","k":"first","pid":"${p1.id}","pt":"プロ初安打。"}]');
    p1.honors.clear();
    p2.honors.clear();
    await app.saveData();
    await db.setKv('honorsBackfillV1', '0');

    final app2 = AppState(db);
    while (!app2.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final rp1 = app2.teams.expand((t) => t.players).firstWhere((x) => x.id == p1.id);
    final rp2 = app2.teams.expand((t) => t.players).firstWhere((x) => x.id == p2.id);
    expect(rp1.honors.any((h) => h.contains('2025年') && h.contains('首位打者')), isTrue);
    expect(rp1.honors.any((h) => h.contains('2025年') && h.contains('MVP')), isTrue);
    expect(rp1.honors.any((h) => h.contains('2025年4月2日') && h.contains('プロ初安打')), isTrue);
    expect(rp1.honors.any((h) => h.contains('2025年') && h.contains('シーズン200安打')), isTrue);
    expect(rp1.honors.any((h) => h.contains('2025年') && h.contains('2年連続100安打')), isTrue);
    expect(rp2.honors.any((h) => h.contains('2025年') && h.contains('本塁打王 2位')), isTrue);
    await db.close();
  });

  test('弾道標準化・パワー相関・弾道経験値成長倍率と156試合打撃/走塁バランス検証', () async {
    // 1. 弾道分布の標準化とパワー相関
    final r = Random(42);
    final lowVals = [for (var i = 0; i < 400; i++) Player.standardTrajectoryVal(40, r)];
    final midVals = [for (var i = 0; i < 400; i++) Player.standardTrajectoryVal(60, r)];
    final highVals = [for (var i = 0; i < 400; i++) Player.standardTrajectoryVal(95, r)];
    double avgOf(List<int> xs) => xs.reduce((a, b) => a + b) / xs.length;
    expect(avgOf(lowVals), lessThan(avgOf(midVals) - 8));
    expect(avgOf(highVals), greaterThan(avgOf(midVals) + 12));
    // パワー60では弾道2〜3がボリュームゾーン（70%以上）
    final mid23 = midVals.where((v) => Player.trajectoryFromVal(v) == 2 || Player.trajectoryFromVal(v) == 3).length;
    expect(mid23 / midVals.length, greaterThan(0.70));

    // 2. 弾道経験値の成長倍率：パワーが高いほど伸びやすい
    expect(GrowthEngine.trajectoryPowerMult(95), greaterThan(GrowthEngine.trajectoryPowerMult(60)));
    expect(GrowthEngine.trajectoryPowerMult(60), greaterThan(GrowthEngine.trajectoryPowerMult(35)));
    final pLow = Player(id: 'tr_low', lastName: '低', isPitcher: false, mainPos: '二塁手', power: 40, trajectoryVal: 40);
    final pHigh = Player(id: 'tr_hi', lastName: '高', isPitcher: false, mainPos: '一塁手', power: 95, trajectoryVal: 40);
    final trStat = GrowthEngine.statsOf(pLow).firstWhere((s) => s.key == 'trajectoryVal');
    GrowthEngine.addExp(pLow, trStat, 2000);
    GrowthEngine.addExp(pHigh, trStat, 2000);
    expect(pHigh.trajectoryVal, greaterThan(pLow.trajectoryVal));

    // 3. 156試合シミュレーションで スラッガー(M85/P100/13.9°)・俊足(R95)・二塁打型・標準打者の成績を確認
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    final app = AppState(db);
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final home = app.teams[0], away = app.teams[1];
    final byIdH = {for (final p in home.players) p.id: p};
    final hBats = [for (final e in home.lineup) if (byIdH[e.playerId] != null) byIdH[e.playerId]!];
    // 1〜5番: ミート70/75/80/85/90（標準パワー65・弾道50）でミート→打率カーブを検証
    // 6番: スラッガー(M85/P100/13.9°), 7番: 俊足(M75/P55/R95)
    final curveBats = <int, Player>{};
    final meets = [70, 75, 80, 85, 90];
    for (var i = 0; i < meets.length; i++) {
      final m = meets[i];
      hBats[i]
        ..contactLeft = m
        ..contactRight = m
        ..power = 65
        ..run = 60
        ..eye = 65
        ..setTrajectoryVal(50);
      curveBats[m] = hBats[i];
    }
    final slugger = hBats[5]
      ..contactLeft = 85
      ..contactRight = 85
      ..power = 100
      ..run = 60
      ..eye = 78
      ..setTrajectoryVal(63);
    final speedster = hBats[6]
      ..contactLeft = 75
      ..contactRight = 75
      ..power = 55
      ..run = 95
      ..eye = 72
      ..setTrajectoryVal(45);
    for (final p in [...home.players, ...away.players]) {
      p.seasonStats = PlayerStats();
    }
    final sim = MatchSimulator();
    for (var g = 0; g < 156; g++) {
      final m = Match(date: DateTime(2026, 4, 1).add(Duration(days: g)), homeTeamId: home.id, awayTeamId: away.id, matchType: 'LEAGUE');
      sim.simulateMatch(m, home, away);
      for (final p in [...home.players, ...away.players]) {
        p.energy = p.maxEnergy;
      }
    }
    final ss = slugger.seasonStats, sp = speedster.seasonStats;
    final all3B = [for (final p in [...home.players, ...away.players]) if (!p.isPitcher) p.seasonStats.triples]..sort((a, b) => b.compareTo(a));
    for (final m in meets) {
      final st = curveBats[m]!.seasonStats;
      // ignore: avoid_print
      print('SIM156 MEET=$m(P65): AVG=${st.battingAverage.toStringAsFixed(3)} HR=${st.homeRuns} 2B=${st.doubles} 3B=${st.triples}');
    }
    // ignore: avoid_print
    print('SIM156 SLUGGER(M85/P100/13.9°): AVG=${ss.battingAverage.toStringAsFixed(3)} HR=${ss.homeRuns} 2B=${ss.doubles} 3B=${ss.triples}');
    // ignore: avoid_print
    print('SIM156 SPEEDSTER(M75/P55/R95):  AVG=${sp.battingAverage.toStringAsFixed(3)} HR=${sp.homeRuns} 2B=${sp.doubles} 3B=${sp.triples} SB=${sp.stolenBases} CS=${sp.caughtStealing}');
    // ignore: avoid_print
    print('SIM156 TOP 3B (2 teams): ${all3B.take(5).toList()}');
    expect(ss.homeRuns, greaterThanOrEqualTo(35));
    expect(ss.battingAverage, lessThan(0.400));
    expect(sp.stolenBases, lessThan(80));
    await db.close();
  });

  test('元NPB外国人選手のNPB在籍年と海外履歴の重複・往復バグが防止・除去される', () {
    final p = Player(
      id: 'reyes_test',
      lastName: 'レイエス',
      firstName: 'アドニス',
      isPitcher: false,
      nationality: '海外',
      origin: 'ドミニカ',
      mainPos: '外野手',
      age: 30,
      proYears: 5,
      abroad: [
        '2027　メキシカン・QUI　90試合 打率.280 12本 45打点 OPS.810',
        '2025　3A・OKC　80試合 打率.270 10本 40打点 OPS.790', // NPB在籍年と重複した誤データ
        '2024　メキシカン・QUI　70試合 打率.290 8本 35打点 OPS.820', // NPB連続在籍中の抜け年に入った誤データ
        '2022　3A・OKC　110試合 打率.285 15本 55打点 OPS.840',
      ],
    );
    // CareerPath.unified は NPB連続在籍(2023..2025)中の海外重複を除外し、往復しない
    final steps = CareerPath.unified(
      p,
      npbStints: const [(2023, 'ソフトクリーム'), (2025, 'ソフトクリーム')],
      currentTeamLabel: 'メキシカン・QUI',
      currentYear: 2027,
    );
    expect(steps.where((s) => s.contains('ソフトクリーム')).length, 1);
    expect(steps.any((s) => s.contains('ソフトクリーム（2023〜2025）')), isTrue);
    expect(steps.any((s) => s.contains('メキシカン・QUI（2027）')), isTrue);

    // ForeignEngine.ensureFullProHistory も npbYears の誤った abroad 行を自動除去する
    ForeignEngine.ensureFullProHistory(p, 2027, npbYears: {2023, 2024, 2025}, inOtherLeague: true);
    expect(p.abroad.any((l) => l.startsWith('2023') || l.startsWith('2024') || l.startsWith('2025')), isFalse);
    expect(p.abroad.any((l) => l.startsWith('2027')), isTrue);
  });

  test('①〜⑱総合検証：ドラフト比率/才能逆転・コーチ能力連動・配置転換・戦力外リスト・投手新記録分類', () async {
    // ⑬ ドラフト候補の出身比率と才能・向上心水準（高卒・大卒 > 独立）
    final prospects = DraftEngine.generate(2026, Random(7));
    final hs = prospects.where((x) => x.category == '高校').toList();
    final col = prospects.where((x) => x.category == '大学').toList();
    final ind = prospects.where((x) => x.category == '独立').toList();
    expect(hs.length, greaterThan(ind.length * 3));
    expect(col.length, greaterThan(ind.length * 3));
    double avg(Iterable<int> xs) => xs.reduce((a, b) => a + b) / xs.length;
    expect(avg(hs.map((x) => x.player.talent)), greaterThan(avg(ind.map((x) => x.player.talent)) + 10));
    expect(avg(col.map((x) => x.player.ambition)), greaterThan(avg(ind.map((x) => x.player.ambition)) + 8));

    // ⑦ 成績とコーチ能力の連動（2000安打レジェンド > 控え）
    final legend = Player(
      id: 'leg_1', lastName: '名選手', isPitcher: false, mainPos: '遊撃手', age: 38,
      contactLeft: 85, contactRight: 85, catchSkill: 85, run: 80,
      career: PlayerStats(games: 2000, atBats: 7000, hits: 2100, homeRuns: 250, stolenBases: 220),
      honors: ['2020年 首位打者', '2021年 ゴールデングラブ（遊）', '2022年 ゴールデングラブ（遊）'],
    );
    final bench = Player(
      id: 'ben_1', lastName: '控え', isPitcher: false, mainPos: '遊撃手', age: 30,
      contactLeft: 45, contactRight: 45, catchSkill: 45, run: 45,
      career: PlayerStats(games: 40, atBats: 80, hits: 16),
    );
    final cLeg = TransferEngine.obFromPlayer(legend, 'T1', Random(1));
    final cBen = TransferEngine.obFromPlayer(bench, 'T1', Random(1));
    expect(cLeg.expected['打撃']!, greaterThan(cBen.expected['打撃']! + 15));
    expect(cLeg.expected['守備']!, greaterThan(cBen.expected['守備']! + 10));

    // ⑮ MLBはやや投手寄り補正
    expect(OtherLeagueEngine.hitAdj['MLB'], lessThan(0.01));

    // ⑰・⑱ 新規試合・連続記録の分類
    expect(ScoutReport.classifyHonor('2026年5月10日 1試合5安打6打点'), '試合記録');
    expect(ScoutReport.classifyHonor('2026年6月1日 6者連続奪三振'), '試合記録');
    expect(ScoutReport.classifyHonor('2026年6月1日 イマキュレートイニング（3者連続3球三振）'), '試合記録');
    expect(ScoutReport.classifyHonor('2026年7月1日 12試合連続無失点'), '連続試合記録');
    expect(ScoutReport.classifyHonor('2026年7月1日 開幕から18イニング連続無失点'), '連続試合記録');
    expect(ScoutReport.classifyHonor('2026年11月1日 2軍首位打者（.335）'), 'タイトル');

    // ⑥・⑫ 戦力外リスト＆コーチ配置転換
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    final app = AppState(db);
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    app.myTeamId = my.id;
    app.currentDate = DateTime(app.startYear, 10, 5);
    expect(app.canEditReleaseList, isTrue);
    final targetP = my.players.firstWhere((p) => !p.isPartner);
    app.toggleReleaseList(targetP.id);
    expect(app.releaseList, contains(targetP.id));
    app.toggleReleaseList(targetP.id);
    expect(app.releaseList, isNot(contains(targetP.id)));

    final c1 = app.staffOf(my)['打撃'];
    final c2 = app.staffOf(my)['2軍打撃'];
    if (c1 != null && c2 != null) {
      app.reassignCoach(my, c2, '打撃');
      expect(c2.role, '打撃');
      expect(c1.role, '2軍打撃');
    }
    await db.close();
  });

  test('過去シーズンの年間表彰（awards_YYYY）と選手表彰（honors）が一括再計算される', () async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    final app = AppState(db);
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my = app.teams.first;
    final p1 = my.players.firstWhere((x) => !x.isPitcher && !x.ikusei);
    final p2 = my.players.firstWhere((x) => !x.isPitcher && !x.ikusei && x.id != p1.id);
    // p1: 2025年に2軍首位打者＋1軍タイトル、古い誤った「新人王」と試合日付き「プロ初安打」を持つ
    p1.honors = ['2025年4月1日 プロ初安打', '2025年11月1日 新人王'];
    p1.proYears = 8; // 新人王資格なし
    final s2025 = PlayerStats(games: 140, atBats: 520, hits: 182, homeRuns: 38, rbi: 110);
    final f2025 = PlayerStats(games: 80, atBats: 280, hits: 105, homeRuns: 12, rbi: 45);
    final s2025b = PlayerStats(games: 130, atBats: 460, hits: 130, homeRuns: 20, rbi: 65);
    await db.saveRecords(2025, [
      SeasonRecordsCompanion.insert(
        season: 2025,
        kind: 'team',
        refId: my.id,
        teamId: my.id,
        json: '{"name":"${my.name}","league":"${my.league}","wins":80,"losses":60,"draws":3}',
      ),
      SeasonRecordsCompanion.insert(
        season: 2025,
        kind: 'player',
        refId: p1.id,
        teamId: my.id,
        json: '{"name":"${p1.registeredName}","pos":"${p1.mainPosition}","stats":${_json(s2025.toJson())},"farm":${_json(f2025.toJson())}}',
      ),
      SeasonRecordsCompanion.insert(
        season: 2025,
        kind: 'player',
        refId: p2.id,
        teamId: my.id,
        json: '{"name":"${p2.registeredName}","pos":"${p2.mainPosition}","stats":${_json(s2025b.toJson())},"farm":{}}',
      ),
    ]);
    await db.setKv('awards_2025', '{"year":2025,"champion":"${my.id}","leagues":{}}');
    await app.saveData();
    await db.setKv('recomputePastAwardsV1', '0');

    final app2 = AppState(db);
    while (!app2.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final rp1 = app2.teams.expand((t) => t.players).firstWhere((x) => x.id == p1.id);
    // 試合日付き記録は保持される
    expect(rp1.honors.any((h) => h.contains('2025年4月1日 プロ初安打')), isTrue);
    // 資格なしの古い「新人王」は除去される
    expect(rp1.honors.any((h) => h.contains('2025年') && h.contains('新人王')), isFalse);
    // 再計算された1軍タイトル・2軍タイトルが反映され、awards_2025 も更新されている
    expect(rp1.honors.any((h) => h.contains('2025年') && h.contains('本塁打王')), isTrue);
    expect(rp1.honors.any((h) => h.contains('2025年') && h.contains('2軍首位打者')), isTrue);
    final updatedAw = await db.getKv('awards_2025');
    expect(updatedAw, isNotNull);
    expect(updatedAw!, contains('farmTitles'));
    await db.close();
  });
}

String _json(Map<String, dynamic> m) =>
    '{${m.entries.where((e) => e.value is num || e.value is String || e.value is bool).map((e) => '"${e.key}":${e.value is String ? '"${e.value}"' : e.value}').join(',')}}';
