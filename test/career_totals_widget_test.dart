import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/app_theme.dart';
import 'package:npb_pennant_app/widgets/scout_report.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 年度別成績の通算：NPB通算、MLB経験があれば MLB通算・日米通算、ほかのリーグはリーグごと
void main() {
  Future<AppState> open(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    return app;
  }

  Future<void> show(WidgetTester tester, AppState app, dynamic p) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.modernLight,
      home: Scaffold(body: SingleChildScrollView(child: ScoutReport(player: p, appState: app, onClose: () {}))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('経歴').first);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
  }

  testWidgets('MLB・KBO・3A の経験がある野手', (tester) async {
    final app = await open(tester);
    final p = (app.teams.expand((t) => t.players).where((x) => !x.isPitcher && x.abroad.isEmpty).toList()..sort((a, b) => a.proYears.compareTo(b.proYears))).first;
    p.abroad = [
      '2025　MLB・NYY　120試合 打率.260 15本 50打点 OPS.760',
      '2024　KBO・SSG　130試合 打率.310 25本 90打点 OPS.900',
      '2023　3A・SWB　100試合 打率.280 12本 45打点 OPS.800',
      '2022　MLB・NYY　40試合 打率.220 3本 10打点 OPS.640',
    ];
    p.abroadStats = [];
    await show(tester, app, p);
    expect(p.abroad.length, 4, reason: '入れた海外の成績がそのまま');
    expect(find.text('NPB通算'), findsOneWidget);
    expect(find.text('MLB通算'), findsOneWidget);
    expect(find.text('日米通算'), findsOneWidget);
    expect(find.text('KBO通算'), findsOneWidget);
    expect(find.text('3A通算'), findsOneWidget);
  });

  testWidgets('海外経験のない選手は「通算」1行のまま', (tester) async {
    final app = await open(tester);
    final p = (app.teams.expand((t) => t.players).where((x) => !x.isPitcher && x.abroad.isEmpty).toList()..sort((a, b) => a.proYears.compareTo(b.proYears))).first;
    await show(tester, app, p);
    expect(find.text('通算'), findsWidgets); // 表の通算（ほかに「打撃の詳細」の切り替えにも「通算」がある）
    expect(find.text('NPB通算'), findsNothing);
    expect(find.text('日米通算'), findsNothing);
  });

  testWidgets('MLB 経験がなく KBO だけなら、日米通算は出ない', (tester) async {
    final app = await open(tester);
    final p = (app.teams.expand((t) => t.players).where((x) => !x.isPitcher && x.abroad.isEmpty).toList()..sort((a, b) => a.proYears.compareTo(b.proYears))).first;
    p.abroad = ['2025　KBO・SSG　130試合 打率.310 25本 90打点 OPS.900'];
    p.abroadStats = [];
    await show(tester, app, p);
    expect(find.text('NPB通算'), findsOneWidget);
    expect(find.text('KBO通算'), findsOneWidget);
    expect(find.text('日米通算'), findsNothing);
    expect(find.text('MLB通算'), findsNothing);
  });
}
