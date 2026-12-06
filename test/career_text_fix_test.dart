import 'dart:convert';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/transfer_engine.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/standings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('career text generation and repair V3 clean up all anomalies', () async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase(NativeDatabase.memory());
    final app = AppState(db);
    while (!app.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    app.myTeamId = app.teams.first.id;
    final my = app.myTeam!;
    final short = teamShort(my);
    final y = app.startYear;
    final p = my.players.firstWhere((x) => !x.isPartner);

    // 1. logMove with `から` suffix produces clean `...から東新へ入団` and deduplicates
    app.currentDate = DateTime(y, 4, 29);
    app.logMove(p, '1Aのボルチモア・フラッシュから', null, my);
    app.logMove(p, '1Aのボルチモア・フラッシュから', null, my);
    expect(p.moves.where((m) => m.contains('ボルチモア・フラッシュ')).length, 1);
    expect(p.moves.last, '${y}年4月29日 1Aのボルチモア・フラッシュから$shortへ入団');
    expect(p.moves.last.contains('から入団で'), isFalse);

    // 2. reSignIkusei prevents same-day duplicates
    app.matches.clear();
    app.currentDate = DateTime(y, 11, 5);
    p.ikusei = false;
    final err1 = app.reSignIkusei(p);
    expect(err1, isNull);
    final err2 = app.reSignIkusei(p);
    expect(err2, isNotNull);
    expect(p.moves.where((m) => m.contains('${y}年11月5日 育成再契約で')).length, 1);

    // 3. releasePlayer always uses 戦力外 even for 3+ year ikusei
    p.ikusei = true;
    p.ikuseiYears = 3;
    final relErr = app.releasePlayer(p);
    expect(relErr, isNull);
    final fa = app.freeAgents.firstWhere((f) => f.player.id == p.id);
    expect(fa.reason, '戦力外');

    // 4. Reload with broken legacy data in kv and verify careerTextV3 repairs everything
    final p2 = my.players.firstWhere((x) => x.id != p.id);
    p2.moves = [
      '${y}年4月29日 1Aのボルチモア・フラッシュから入団で$shortへ',
      '${y}年11月9日 自由契約から入団で$shortへ（←$short）',
      '${y + 1}年10月22日 育成再契約で${my.name}へ',
      '${y + 1}年10月22日 育成再契約で$shortへ',
    ];
    app.freeAgents.add(FreeAgent(p, my.id, '育成満了'));
    app.transactions.insert(0, '$y/10/23 $short テスト 育成再契約');
    app.transactions.insert(0, '$y/10/23 $short テスト 育成再契約');
    await app.saveData();
    await db.setKvBatch({
      'careerTextV3': '0',
      'chron_$y': jsonEncode([
        {'d': '$y-04-29', 'team': my.id, 'k': 'join', 'pid': p2.id, 't': '投手 ${p2.registeredName}(22)が1Aのボルチモア・フラッシュから入団で$shortへ。', 'pt': '1Aのボルチモア・フラッシュから入団で$shortへ。'},
        {'d': '$y-10-23', 'team': my.id, 'k': 'leave', 'pid': p.id, 't': '投手 テスト育成(23)が育成契約が満了して退団。', 'pt': '育成契約が満了して${my.name}を退団。'},
        {'d': '$y-11-01', 'team': my.id, 'k': 'leave', 'pid': p2.id, 't': '投手 ${p2.registeredName}(22)が退団（帰国）。', 'pt': '${my.name}を退団（帰国）。'},
        {'d': '$y-11-01', 'team': my.id, 'k': 'join', 'pid': p2.id, 't': '投手 ${p2.registeredName}(22)が1Aのボルチモア・フラッシュから入団で$shortへ。', 'pt': '1Aのボルチモア・フラッシュから入団で$shortへ。'},
        {'d': '$y-11-09', 'team': my.id, 'k': 'join', 'pid': 'p_dollar', 't': '投手 ドル(24)が再契約。', 'pt': r'$1と再契約。'},
        {'d': '$y-10-23', 'team': my.id, 'k': 'reg', 'pid': p2.id, 't': '投手 ${p2.registeredName}(22)と育成再契約。', 'pt': '${my.name}と育成再契約。'},
        {'d': '$y-10-23', 'team': my.id, 'k': 'reg', 'pid': p2.id, 't': '投手 ${p2.registeredName}(22)と育成再契約。', 'pt': '${my.name}と育成再契約。'},
      ]),
    });

    final app2 = AppState(db);
    while (!app2.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final my2 = app2.myTeam!;
    final short2 = teamShort(my2);
    final repairedP2 = my2.players.firstWhere((x) => x.id == p2.id);
    expect(repairedP2.moves, [
      '${y}年4月29日 1Aのボルチモア・フラッシュから$short2へ入団',
      '${y}年11月9日 自由契約から再契約で$short2へ',
      '${y + 1}年10月22日 育成再契約で$short2へ',
    ]);
    expect(app2.freeAgents.any((f) => f.reason == '育成満了'), isFalse);
    expect(app2.transactions.where((t) => t == '$y/10/23 $short2 テスト 育成再契約').length, 1);

    final cY = await app2.chronicleOf(y);
    expect(cY.any((e) => '${e['pt']}'.contains(r'$1')), isFalse);
    expect(cY.any((e) => '${e['t']}'.contains('から入団で') || '${e['pt']}'.contains('から入団で')), isFalse);
    expect(cY.any((e) => '${e['t']}'.contains('退団（帰国）') || '${e['pt']}'.contains('退団（帰国）')), isFalse);
    expect(cY.any((e) => '${e['t']}'.contains('育成契約が満了して退団')), isFalse);
    expect(cY.where((e) => e['k'] == 'reg' && e['pid'] == p2.id).length, 1);
    expect(cY.firstWhere((e) => e['pid'] == 'p_dollar')['pt'], '${my2.name}と再契約。');

    await db.close();
  });
}
