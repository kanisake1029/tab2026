// ignore_for_file: avoid_print
// 3D 物理の点検：力学の層（投球の飛び方・回転・打球の飛び方・衝突・空気）と、人の体の層（リリース・バットの速さ・制球のぶれ）を、
//  実際の野球の値（Statcast・NPB の計測の目安）と並べて出す。試合は回さない（1球・1打球ごとの計算だけ）
import 'dart:math' as m;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/engine/bat_physics.dart';
import 'package:npb_pennant_app/engine/environment.dart';
import 'package:npb_pennant_app/engine/grip_spin.dart';
import 'package:npb_pennant_app/engine/physics_engine.dart';
import 'package:npb_pennant_app/engine/pitch_engine.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/engine/swing_model.dart';
import 'package:npb_pennant_app/engine/vec3.dart';
import 'package:npb_pennant_app/engine/velo.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/models/stadium.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

String f(num v, [int d = 1]) => v.toStringAsFixed(d);

/// 打球の飛距離（最初に地面に着いた所まで、m）と滞空時間
(double, double) carry(double evKmh, double la, double backRpm, {GameEnv? env, Stadium? st}) {
  final tr = PhysicsEngine().simulateTrajectory(HitVector(evKmh / 3.6, la, 0, backRpm, start: const V3(0, 0.45, 0.9)), env: env, stadium: st);
  for (var i = 1; i < tr.length; i++) {
    if (tr[i].z <= 0.0001) return (m.sqrt(tr[i].x * tr[i].x + tr[i].y * tr[i].y), i * 0.05);
  }
  return (double.nan, double.nan);
}

void main() {
  test('physics audit', () async {
    SharedPreferences.setMockInitialValues({});
    final a = AppState(AppDatabase(NativeDatabase.memory()));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 10));
    }
    final all = [for (final t in a.teams.where((t) => t.league == 'CL' || t.league == 'PL')) ...t.players];
    final pits = all.where((p) => p.isPitcher && p.pitches.isNotEmpty).toList();

    print('\n=== A. 投球の飛び方（実際の投手の持ち球。回転・変化は握りから。変化は回転の無い球との差） ===');
    print('目安（MLB Statcast 平均）：直球 2300rpm 縦+40cm 横+18cm / スライダー 2400rpm 縦+3 横−15 / カーブ 2500rpm 縦−25 横−20 / チェンジ 1800rpm 縦+15 横+35 / スプリット 1400rpm 縦+8 横+25 / シンカー 2150rpm 縦+20 横+38');
    print('      150km の直球：本塁まで 約0.42秒、本塁で 約91%（137km）、進入角 約−5°');
    final groups = <String, List<(SpinResult, PitchKind, Player)>>{};
    for (final p in pits.take(150)) {
      final ph = PitcherPhysics.of(p);
      for (final x in p.pitches) {
        final k = ph.kind(x);
        groups.putIfAbsent(k.spin.group, () => []).add((k.spin, k, p));
      }
    }
    for (final e in groups.entries) {
      final l = e.value;
      double av(double Function((SpinResult, PitchKind, Player)) g) => l.map(g).reduce((x, y) => x + y) / l.length;
      print('${e.key.padRight(6)} ${l.length}球種 初速${f(av((x) => x.$1.speed * 3.6))}km 本塁${f(av((x) => x.$2.vCross.length * 3.6))}km 到達${f(av((x) => x.$2.tRef), 3)}秒 '
          '回転${f(av((x) => x.$1.rpm), 0)}rpm 効率${f(av((x) => x.$1.efficiency), 2)} 縦${f(av((x) => x.$1.moveV))}cm 横${f(av((x) => x.$1.moveH))}cm 進入角${f(av((x) => m.atan2(x.$2.vCross.z, -x.$2.vCross.y) * 180 / m.pi))}°');
    }

    print('\n=== B. リリース（体格・フォームから。PitchMotion） ===');
    print('目安（MLB）：リリースの高さ 1.75m 前後（サイド 1.3m）、エクステンション 1.9m 前後');
    final bySlot = <String, List<Player>>{};
    for (final p in pits) {
      bySlot.putIfAbsent(p.armSlot, () => []).add(p);
    }
    for (final e in bySlot.entries) {
      final rs = e.value.take(60).map((p) => PitcherPhysics.of(p).normal).toList();
      double av(double Function(dynamic) g) => rs.map(g).reduce((x, y) => x + y) / rs.length;
      print('${e.key.padRight(6)} ${e.value.length}人 高さ${f(av((r) => r.pos.z), 2)}m エクステンション${f(av((r) => r.extension), 2)}m 腕の角度${f(av((r) => r.armAngle), 0)}° 手の速さ${f(av((r) => r.handSpeed * 3.6), 0)}km（球速の平均${f(e.value.map((p) => p.velocity).reduce((x, y) => x + y) / e.value.length, 0)}km）');
    }

    print('\n=== C. 球威・キレ・重さで回転・変化がどう変わるか（ある右の上手投げの投手で） ===');
    final base = pits.firstWhere((p) => p.armSlot != 'サイド' && p.armSlot != 'アンダー' && p.throws == 'R');
    final rel = PitcherPhysics.of(base).normal.pos;
    print('直球の回転（仕様 6.2：1900＋8×球威）：球威40 ${Spec.fastballRpm(40)} / 60 ${Spec.fastballRpm(60)} / 80 ${Spec.fastballRpm(80)} / 90 ${Spec.fastballRpm(90)} rpm');
    for (final name in ['ストレート', 'スライダー', 'カーブ', 'フォーク']) {
      for (final q in [40, 60, 80]) {
        final pt = Pitch(name: name, breakLevel: name == 'ストレート' ? 0 : (name == 'カーブ' ? 55 : 45), angle: name == 'フォーク' ? 90 : (name == 'カーブ' ? 135 : 170), speed: name == 'ストレート' ? 150 : (name == 'カーブ' ? 120 : 135), sharpness: q, heaviness: q);
        final s = GripSpin.of(pt, pos: rel, armAngle: base.spinAxis, lefty: false, velocity: 150, fbSharp: q, fbHeavy: q);
        print('  $name キレ・重さ$q：回転${f(s.rpm, 0)}rpm 縦${f(s.moveV)}cm 横${f(s.moveH)}cm');
      }
    }

    print('\n=== D. 制球：リリースの向きのぶれ → 本塁でのずれ（1方向の標準偏差）と失投の割合 ===');
    print('目安（MLB の分析）：狙いからのずれは平均で約25〜30cm（1フィート前後）。制球の良い投手で 20cm 前後');
    for (final c in [30, 40, 50, 60, 70, 80, 90, 100]) {
      final sd = Spec.controlSigma(c) * m.pi / 180 * 17.5 * 100;
      print('  制球$c：${f(Spec.controlSigma(c), 3)}° → 1方向 ${f(sd)}cm（狙いからの平均のずれ ${f(sd * 1.2533)}cm） 失投${f(Spec.mistakeRate(c) * 100)}%');
    }

    print('\n=== E. バットの速さ（パワー）と、芯でとらえたときの打球速度（150km の直球） ===');
    print('目安：MLB のスイング速度 平均 116km（72mph）、強打者 125〜130km。芯の打球速度の上限 NPB 強打者 175〜185km、平均的な打者 160km 前後');
    final bat = all.firstWhere((p) => !p.isPitcher).bat;
    final fbK = PitcherPhysics.of(base).kind(base.pitches.firstWhere((x) => x.name == 'ストレート', orElse: () => base.pitches.first));
    final ballV = fbK.vCross * (150 / 3.6 / fbK.vRef);
    for (final pw in [40, 50, 60, 70, 80, 90, 100]) {
      final vb = SwingModel.batSpeed(BatterSkill(meet: 60, power: pw, eye: 60, trajectory: 3, pull: 0.5, lefty: false, bat: bat));
      var best = 0.0, bestLa = 0.0;
      for (var ey = -0.03; ey <= 0.03; ey += 0.002) {
        final bb = BatPhysics.collide(Impact(vb, Spec.attack(3), 0, ey, 0, bat.effectiveMass), ballV, fbK.spin.omega);
        if (bb.speed > best) {
          best = bb.speed;
          bestLa = bb.launch;
        }
      }
      final bb25 = [for (var ey = 0.0; ey <= 0.03; ey += 0.001) BatPhysics.collide(Impact(vb, Spec.attack(3), 0, ey, 0, bat.effectiveMass), ballV, fbK.spin.omega)].firstWhere((b) => b.launch >= 25, orElse: () => BatPhysics.collide(Impact(vb, Spec.attack(3), 0, 0.02, 0, bat.effectiveMass), ballV, fbK.spin.omega));
      print('  パワー$pw：バット${f(vb * 3.6)}km 芯の最高${f(best * 3.6)}km（角度${f(bestLa)}°） 25°の当たり${f(bb25.speed * 3.6)}km 逆回転${f(bb25.backspinRpm, 0)}rpm → 飛距離${f(carry(bb25.speed * 3.6, bb25.launch, bb25.backspinRpm).$1)}m');
    }

    print('\n=== F. 打球の飛距離（標準の空気・無風・逆回転は角度から。打球の空気抵抗 ×${PhysicsEngine.battedDrag}） ===');
    print('目安（Statcast）：160km(100mph)・28° → 約120m（395ft）/ 170km・28° → 約133m / 150km・30° → 約104m / 180km・27° → 約145m');
    for (final ev in [140.0, 150.0, 160.0, 170.0, 180.0]) {
      final row = StringBuffer('  ${f(ev, 0)}km:');
      for (final la in [10.0, 15.0, 20.0, 25.0, 28.0, 32.0, 36.0, 45.0]) {
        final spin = (1000 + 55 * la).clamp(0, 2800).toDouble();
        final c = carry(ev, la, spin);
        row.write(' ${f(la, 0)}°=${f(c.$1, 0)}m');
      }
      print(row);
    }

    print('\n=== G. 空気・球場（160km・28°・逆回転2500rpm の飛距離） ===');
    final std = carry(160, 28, 2500).$1;
    print('  標準（海抜10m・20℃・湿度60%）：${f(std)}m');
    for (final (lbl, env) in [
      ('真夏 30℃・湿度80%', GameEnv.of(altitude: 10, tempC: 30, humidity: 0.8)),
      ('春先 8℃・湿度50%', GameEnv.of(altitude: 10, tempC: 8, humidity: 0.5)),
      ('標高1600m（デンバー）', GameEnv.of(altitude: 1600, tempC: 20, humidity: 0.4)),
      ('追い風 5m/s', GameEnv.of(altitude: 10, tempC: 20, humidity: 0.6, wind: const V3(0, 5, 0))),
      ('向かい風 5m/s', GameEnv.of(altitude: 10, tempC: 20, humidity: 0.6, wind: const V3(0, -5, 0))),
    ]) {
      print('  $lbl：${f(carry(160, 28, 2500, env: env).$1)}m（${f(carry(160, 28, 2500, env: env).$1 - std)}）  空気密度${f(env.rho, 3)}');
    }
    for (final st in Stadium.all) {
      final c = carry(160, 28, 2500, st: st, env: GameEnv.of(altitude: st.altitude, tempC: 20, humidity: 0.6, dome: st.roof == 'ドーム')).$1;
      print('  ${st.name.padRight(10)} 飛び${st.carry} 標高${f(st.altitude, 0)}m：${f(c)}m（${f(c - std)}）  中堅${f(st.fenceDistance(0), 0)}m 両翼${f(st.fenceDistance(45), 0)}m');
    }

    print('\n=== H. 速さの打ちにくさ（物理の外の上乗せ：Velo.timingMul。タイミングのばらつきの倍率） ===');
    for (final ad in [50.0, 65.0, 80.0]) {
      print('  対応力${f(ad, 0)}：${[for (final v in [140, 145, 150, 155, 160, 165]) '$v km×${f(Velo.timingMul(v.toDouble(), adapt: ad), 2)}'].join(' ')}');
    }
    print('  （物理だけなら：150km→本塁まで${f(18.44 / (150 / 3.6 * 0.95), 3)}秒、160km→${f(18.44 / (160 / 3.6 * 0.95), 3)}秒。差 ${f((18.44 / (150 / 3.6 * 0.95) - 18.44 / (160 / 3.6 * 0.95)) * 1000, 0)}ミリ秒）');
    await a.db.close();
  }, timeout: const Timeout(Duration(minutes: 20)));
}
