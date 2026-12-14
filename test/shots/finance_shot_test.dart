import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/screens/finance_screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 経営の画面（席の図・ファンクラブ）をスマホの大きさで PNG に描き出す。出力先は環境変数 SHOT_DIR（無ければ飛ばす）
void main() {
  final out = Platform.environment['SHOT_DIR'];
  testWidgets('経営', (tester) async {
    if (out == null) return;
    SharedPreferences.setMockInitialValues({});
    late AppState a;
    await tester.runAsync(() async {
      final font = FontLoader('JP')..addFont(File('C:/Windows/Fonts/NotoSansJP-VF.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
      await font.load();
      a = AppState(AppDatabase(NativeDatabase.memory()));
      while (!a.loaded) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
    });
    a.myTeamId = a.teams.first.id;
    a.onTeamChosen();
    a.myFin!.seatPrices['right'] = 1700;
    a.myFin!.lastFans = a.myFin!.fans * 0.95;
    for (final (name, w, h) in [('finance_phone', 412.0, 2300.0), ('finance_narrow', 320.0, 2500.0), ('finance_wide', 1000.0, 2100.0)]) {
      tester.view.physicalSize = Size(w * 1.5, h * 1.5);
      tester.view.devicePixelRatio = 1.5;
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: key, child: MaterialApp(theme: ThemeData(fontFamily: 'JP'), home: Scaffold(body: FinanceTab(app: a, team: a.myTeam!)))));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final img = await (key.currentContext!.findRenderObject() as RenderRepaintBoundary).toImage(pixelRatio: 1.5);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        await File('$out/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      });
      await tester.pumpWidget(const SizedBox());
    }
  });
}
