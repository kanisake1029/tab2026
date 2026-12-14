// ignore_for_file: avoid_print
// 全38球種の変化：右投手と、同じ体格・フォームの左投手で、投手から見た向き（＋＝投手の右、＋＝上。cm）を出す
//  「絶対」＝回転の無い球と比べた変化（Statcast と同じ見方）、「直球比」＝その投手の直球と比べた変化（球種表 docs/pitch_catalog.md の見方）
//  球種表の角度・変化量は真ん中の値。キレ・重さは 60
import 'dart:math' as m;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/grip_spin.dart';
import 'package:npb_pennant_app/engine/pitch_catalog.dart';
import 'package:npb_pennant_app/engine/pitch_engine.dart';
import 'package:npb_pennant_app/engine/vec3.dart';
import 'package:npb_pennant_app/engine/body_model.dart';
import 'package:npb_pennant_app/engine/pitch_motion.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

String f(num v) => v.toStringAsFixed(0).padLeft(4);

void main() {
  test('pitch movement', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final pits = [for (final t in a.teams) ...t.players.where((p) => p.isPitcher && p.pitches.isNotEmpty)];
    final slot = const String.fromEnvironment('SLOT', defaultValue: 'スリークォーター');
    final r = pits.firstWhere((p) => p.throws == 'R' && p.armSlot == slot);
    final l = Player.fromJson({...r.toJson(), 'id': '${r.id}_L'})
      ..throws = 'L'
      ..spinAxisSet = r.spinAxis
      ..formSet = r.form; // 同じ腕の角度・フォーム（自動の値は id から決まるので、写しにそのまま渡す）
    const velo = 150;
    {
      final pr = PitcherPhysics.of(r).normal.pos, pl = PitcherPhysics.of(l).normal.pos;
      {
        final b = BodyModel.ofPlayer(r);
        final mr = PitchMotion(b, r.form, armAngleDeg: r.spinAxis, lefty: false, velocity: r.velocity).release.pos;
        final ml = PitchMotion(b, r.form, armAngleDeg: r.spinAxis, lefty: true, velocity: r.velocity).release.pos;
        print("同じ体・フォームで PitchMotion：右 ${mr.x.toStringAsFixed(3)},${mr.z.toStringAsFixed(3)} 左 ${ml.x.toStringAsFixed(3)},${ml.z.toStringAsFixed(3)}  体：右 ${BodyModel.ofPlayer(r).height} 左 ${BodyModel.ofPlayer(l).height} フォーム同じ ${r.form.toJson().toString() == l.form.toJson().toString()} 腕 ${r.spinAxis}/${l.spinAxis}");
      }
      print("リリース 右 ${pr.x.toStringAsFixed(3)},${pr.y.toStringAsFixed(3)},${pr.z.toStringAsFixed(3)} 左 ${pl.x.toStringAsFixed(3)},${pl.y.toStringAsFixed(3)},${pl.z.toStringAsFixed(3)}");
      final m1 = V3(-pr.x, pr.y, pr.z);
      final a1 = GripSpin.of(Pitch(name: "ストレート", breakLevel: 0, angle: 90, speed: velo), pos: pr, armAngle: r.spinAxis, lefty: false, velocity: velo, fbSharp: 60, fbHeavy: 60);
      final a2 = GripSpin.of(Pitch(name: "ストレート", breakLevel: 0, angle: 90, speed: velo), pos: m1, armAngle: r.spinAxis, lefty: true, velocity: velo, fbSharp: 60, fbHeavy: 60);
      print("鏡写しのリリースで：右 ${a1.moveH.toStringAsFixed(1)},${a1.moveV.toStringAsFixed(1)} 左 ${a2.moveH.toStringAsFixed(1)},${a2.moveV.toStringAsFixed(1)}");
    }
    print('投手：${r.armSlot}（腕の角度${r.spinAxis}）身長${r.height}cm 直球$velo km。左投手は同じ体格・フォームを左右反対にしたもの');
    print('列：球種 | 球種表の角度・変化量 | 右投手 絶対(横,縦) 直球比(横,縦) 回転 | 左投手 絶対(横,縦) 直球比(横,縦)   （横は投手から見て ＋＝右）');
    for (final s in PitchCatalog.all) {
      final ang = (s.aLo + s.aHi) ~/ 2, brk = (s.bLo + s.bHi) ~/ 2, spd = velo + (s.dLo + s.dHi) ~/ 2;
      final cells = <String>[];
      for (final p in [r, l]) {
        final ph = PitcherPhysics.of(p);
        final rel = ph.normal.pos;
        final side = p.throws == 'L' ? -1.0 : 1.0; // 腕の側（moveH の＋）→ 投手から見た右（＋）
        final fb = GripSpin.of(Pitch(name: 'ストレート', breakLevel: 0, angle: 90, speed: velo), pos: rel, armAngle: p.spinAxis, lefty: p.throws == 'L', velocity: velo, fbSharp: 60, fbHeavy: 60);
        final x = GripSpin.of(Pitch(name: s.name, breakLevel: brk, angle: ang, speed: spd, sharpness: 60, heaviness: 60), pos: rel, armAngle: p.spinAxis, lefty: p.throws == 'L', velocity: velo, fbSharp: 60, fbHeavy: 60);
        final h = x.moveH * side, v = x.moveV, fh = fb.moveH * side, fv = fb.moveV;
        cells.add('(${f(h)},${f(v)}) 直球比(${f(h - fh)},${f(v - fv)})${p.throws == 'R' ? ' ${x.rpm.round().toString().padLeft(4)}rpm' : ''}');
      }
      // 球種表の向き（右投手）：角度0＝利き腕側（投手から見て右）、90＝真下、180＝グラブ側
      final ex = m.cos(ang * m.pi / 180) * brk / 100 * 70, ey = -m.sin(ang * m.pi / 180) * brk / 100 * 70;
      print('${s.name.padRight(9, '　')} | 角${ang.toString().padLeft(3)} 量${brk.toString().padLeft(2)}（表の直球比 右投手(${f(ex)},${f(ey)})） | 右 ${cells[0]} | 左 ${cells[1]}');
    }
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
