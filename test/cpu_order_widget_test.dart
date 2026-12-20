import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/models/team.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/screens/cpu_order_screen.dart';
import 'package:npb_pennant_app/screens/team_roster_screen.dart';
import 'package:npb_pennant_app/utils/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 他球団の起用の画面：開ける・役割の欄が出る・「すべて固定」で固定が入る
void main() {
  testWidgets('他球団の起用を決めて固定する画面', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late AppState app;
    await tester.runAsync(() async {
      app = AppState(AppDatabase(NativeDatabase.memory()));
      while (!app.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    app.myTeamId = app.teams.first.id;
    final t = app.leagueTeams.firstWhere((x) => x.id != app.myTeamId);
    tester.view.physicalSize = const Size(1600, 2400);
    tester.view.devicePixelRatio = 2.0;
    await tester.pumpWidget(MaterialApp(theme: AppTheme.modernLight, home: TeamRosterScreen(appState: app, team: t)));
    await tester.pumpAndSettle();
    expect(find.textContaining('起用を決める'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(theme: AppTheme.modernLight, home: CpuOrderScreen(appState: app, team: t)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('投手'));
    await tester.pumpAndSettle();
    expect(find.text('中継ぎの役割'), findsOneWidget);
    expect(find.textContaining('＋ ここへドラッグで${Team.roleMopUp}'), findsOneWidget);
    await tester.tap(find.textContaining('固定 '));
    await tester.pumpAndSettle();
    await tester.tap(find.text('今のスタメン・先発・役割をすべて固定'));
    await tester.pumpAndSettle();
    expect(t.cpuLocks.length, greaterThanOrEqualTo(9 + t.rotationCount - 1));
    expect(t.cpuLocks.values.where((v) => v.startsWith('L:')).length, t.lineup.length);
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
  });
}
