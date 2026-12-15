import 'dart:math' as m;
import '../models/player.dart';
import 'ball_flight.dart';
import 'ball_spec.dart';
import 'grip_model.dart';
import 'pitch_catalog.dart';
import 'vec3.dart';

/// 握りと回転の結果（1球種）
class SpinResult {
  final String name, group;
  final double speed; // 初速 m/s
  final double rpm; // 全体の回転数
  final double efficiency; // 回転効率（変化に効く回転の割合。残りはジャイロ）
  final V3 omega; // 角速度 rad/s（本塁基準の座標）
  final double moveH, moveV; // 回転・縫い目で生まれた変化（cm。本塁の前の縁で、回転の無い球との差。H は＋＝投げる腕の側、V は＋＝上）
  final double targetH, targetV; // 目標にした変化
  final SeamForce seam;
  final double seamOrient; // 縫い目の向き（4シーム 0.9・2シーム 1.1）
  final double clock; // 回転の向き（時計の針。12:00＝真上へ浮く回転、投手の後ろから見て）
  final Grip grip; // 握り（6つの量。これが元になって回転・球速・縫い目の力が決まる）
  const SpinResult(this.name, this.group, this.speed, this.rpm, this.efficiency, this.omega, this.moveH, this.moveV, this.targetH, this.targetV, this.seam, this.seamOrient, this.clock, this.grip);

  double get gyroDeg => m.acos(efficiency.clamp(0.0, 1.0)) * 180 / m.pi;
  double get ballEnergy => 0.5 * BallSpec.mass * speed * speed; // J
  double get spinEnergy => 0.5 * BallSpec.inertia * omega.length2; // J
  String get clockText {
    var h = clock;
    while (h < 0.5) {
      h += 12;
    }
    while (h >= 12.5) {
      h -= 12;
    }
    final hh = h.floor(), mm = ((h - hh) * 60 / 15).round() * 15;
    final hOut = mm == 60 ? (hh == 12 ? 1 : hh + 1) : hh;
    return '$hOut:${(mm % 60).toString().padLeft(2, '0')}';
  }
}

/// 球種の握り → 回転（数・軸・効率）と縫い目の力
///  変化の目標：ストレートは腕の角度と球速・キレから（オーバーほど縦に浮き、サイドほど横へ）。
///  ほかの球種は「ストレートの変化 ＋ 球種表の変化（向き angle・量 breakLevel。100 で約70cm）」。
///  スライダー系・カーブ系は、ストレートの浮き上がる回転を失う分（breakLevel に比例）も下へ
///  その変化を生む回転を、実際に飛ばして（ニュートン法）逆算する。回転数は系統ごとの回転効率から決める
class GripSpin {
  static const _eff = <String, double>{
    'ストレート': 0.93, 'ツーシーム': 0.88, 'ワンシーム': 0.80, 'シュート': 0.85, '高速シュート': 0.88, 'ムービングファスト': 0.72, 'イーファスピッチ': 0.90,
    'スイーパー': 0.85, 'スライダー': 0.40, 'ハードスライダー': 0.35, 'カットボール': 0.45, 'スパイクジャイロ': 0.15, 'スロースライダー': 0.50, 'ナックルスライダー': 0.50, 'スラッター': 0.35, 'スラーブ': 0.65,
    'カーブ': 0.85, 'スローカーブ': 0.85, '超スローカーブ': 0.80, 'ナックルカーブ': 0.90, 'ドロップカーブ': 0.90, 'パワーカーブ': 0.80,
    'フォーク': 0.60, 'スプリット': 0.80, 'スプリットファスト': 0.85, 'スポンカー': 0.85, 'ジャイロフォーク': 0.20, 'スプリットチェンジ': 0.80,
    'チェンジアップ': 0.88, 'チェンジオブペース': 0.90, 'シンカー': 0.90, 'スローシンカー': 0.88, 'ハードシンカー': 0.90, 'サークルチェンジ': 0.88, 'バルカンチェンジ': 0.60, 'エアベンダー': 0.95,
  };
  static const _groupEff = {'ストレート系': 0.9, 'スライダー系': 0.45, 'カーブ系': 0.85, 'フォーク系': 0.7, 'シンカー系': 0.88};
  /// 球種ごとの回転数の範囲（rpm）：キレ20 で下の端、キレ100 で上の端（フォーク系だけは逆で、キレが高いほど回転が少ない）。2026-12-11
  ///  大リーグの球種ごとの回転数の分布（およそ下位〜上位）をもとにした値。ここに無い球種は系統の範囲（_rpmRange）
  static const rpmTable = <String, (double, double)>{
    // ストレート系（直球の回転に近い。ストレートそのものは球速と球威で決まる）
    'ツーシーム': (1900, 2600), 'ワンシーム': (1700, 2400), 'シュート': (2000, 2700), '高速シュート': (2000, 2700), 'ムービングファスト': (1800, 2500), 'イーファスピッチ': (700, 1400),
    // スライダー系
    'スイーパー': (2300, 3000), 'スライダー': (2100, 2800), 'ハードスライダー': (2100, 2800), 'カットボール': (2100, 2700), 'スパイクジャイロ': (2000, 2700),
    'スロースライダー': (1900, 2600), 'ナックルスライダー': (2200, 2900), '縦スライダー': (2200, 2900), 'スラッター': (2200, 2900), 'スラーブ': (2200, 2900),
    // カーブ系
    'カーブ': (2200, 3000), 'スローカーブ': (2000, 2800), '超スローカーブ': (1500, 2400), 'ナックルカーブ': (2400, 3200), 'ドロップカーブ': (2300, 3100), 'パワーカーブ': (2400, 3200),
    // フォーク系（キレが高いほど回転が少ない）
    'フォーク': (800, 1600), 'スプリット': (1100, 1700), 'スプリットファスト': (1300, 1900), 'スポンカー': (1400, 2000), 'ジャイロフォーク': (800, 1500), 'スプリットチェンジ': (1100, 1700),
    // シンカー系
    'チェンジアップ': (1500, 2100), 'チェンジオブペース': (1600, 2200), 'シンカー': (1900, 2500), 'スローシンカー': (1700, 2300), 'ハードシンカー': (2000, 2600),
    'サークルチェンジ': (1500, 2100), 'バルカンチェンジ': (1000, 1700), 'エアベンダー': (2300, 3000),
  };
  static const _rpmRange = {'ストレート系': (1800.0, 2900.0), 'スライダー系': (1900.0, 3000.0), 'カーブ系': (1900.0, 3300.0), 'フォーク系': (700.0, 1900.0), 'シンカー系': (1300.0, 2600.0)};

  /// 縫い目の力（シームシフテッドウェイク）を使う球：投げる腕の側・下へ
  static const _ssw = <String, double>{
    'ツーシーム': 0.035, 'ワンシーム': 0.055, 'ハードシンカー': 0.04, 'シンカー': 0.04, 'スローシンカー': 0.03, 'チェンジアップ': 0.03, 'サークルチェンジ': 0.035,
    'スプリット': 0.025, 'スプリットファスト': 0.02, 'スポンカー': 0.04, 'スプリットチェンジ': 0.03, 'フォーク': 0.015, 'エアベンダー': 0.07, 'シュート': 0.03,
  };
  /// 親指の使い方：カーブ系は支点で突き上げ、フォーク系・抜く球は早く外す
  static double _thumbOf(String name, String g) => switch (name) {
        'バルカンチェンジ' => 0.5,
        'チェンジアップ' || 'サークルチェンジ' || 'スプリットチェンジ' || 'チェンジオブペース' => -0.3,
        _ => g == 'カーブ系' ? 0.5 : (g == 'フォーク系' ? -0.5 : 0.0),
      };

  /// 握りから決める（球種の握りが決まっていればこちら）。name は表示用
  static SpinResult fromGrip(Grip grip, {required String name, required V3 pos, required bool lefty, required int velocity, int seed = 0, double targetH = 0, double targetV = 0}) {
    final side = lefty ? 1.0 : -1.0;
    final speed = velocity * grip.speedRatio / 3.6;
    final (v0, vu) = _launch(pos, speed);
    final omega = grip.omega(vu, velocity, side, seed: seed);
    final seam = grip.seamForce(side, seed: seed);
    final orient = grip.seamOrient;
    final base = BallFlight.fly(pos, v0, V3.zero, seamOrient: orient).cross;
    final c = BallFlight.fly(pos, v0, omega, seam: seam, seamOrient: orient).cross;
    final g = PitchCatalog.groupOf(name);
    final clockDeg = grip.moveClock;
    return SpinResult(name, g, speed, grip.rpmAt(velocity), grip.knuckle ? 0 : grip.efficiency, omega, (c.x - base.x) * 100 * side, (c.z - base.z) * 100, targetH, targetV, seam, orient,
        clockDeg / 30 == 0 ? 12 : clockDeg / 30, grip);
  }

  /// 打ち出し：ゾーンの真ん中へ（重力の分だけ上へ）
  static (V3, V3) _launch(V3 pos, double speed) {
    final d = V3(0, FieldSpec.plateFrontY, 0.80) - pos;
    final horiz = m.sqrt(d.x * d.x + d.y * d.y), tG = horiz / (speed * 0.95);
    final v0 = BallFlight.dirOf(m.atan2(d.x, -d.y), m.atan2(d.z + 0.5 * BallSpec.gravity * tG * tG, horiz)) * speed;
    return (v0, v0.unit);
  }

  /// 投手の持ち球の1つを、握りが決まっていればその握りで、無ければ球種表から握りを決めて求める
  static SpinResult of(Pitch p, {required V3 pos, required int armAngle, required bool lefty, required int velocity, required int fbSharp, required int fbHeavy, int seed = 0}) {
    final g = p.grip;
    if (g != null) return fromGrip(g, name: p.name, pos: pos, lefty: lefty, velocity: velocity, seed: seed);
    return solve(p, pos: pos, armAngle: armAngle, lefty: lefty, velocity: velocity, fbSharp: fbSharp, fbHeavy: fbHeavy, seed: seed);
  }

  /// 球種の完成度 → 球の物理（2026-12-10）
  ///  キレ：直球は回転数（1あたり sharpRpm 倍）。浮き上がり（sharpRide）は 2026-12-15 に 0 にした：キレの低い直球が沈んでゴロになり、キレが高いほど被本塁打が増えて防御率が悪くなっていた（キレ40→80 で防御率 4.00→5.78。0 にすると 6.20→4.73）。変化球は回転数（系統の範囲の中で）と、曲がり始めの遅さ（打者が球種に気づくのが遅れる：SwingModel）。
  ///   変化球の曲がりの大きさは変化量だけで決まる
  ///  重さ：球の変化には効かない（2026-12-11。球質の重さ＝打たれても飛ばない・ゴロになりやすい。SwingModel・BatPhysics.collide で効かせる）。
  ///   heavySink・heavyDrop は以前の「重さで沈む」の名残（0 で効かない）
  static double sharpRide = 0.0, heavySink = 0.0, heavyDrop = 0.0, sharpRpm = 0.006;

  /// ストレートの変化（cm。H＋＝投げる腕の側、V＋＝上）
  static (double, double) fastballMove(int armAngle, int velocity, int sharp, int heavy) {
    final mag = (43 + (velocity - 145) * 0.5 + (sharp - 60) * sharpRide - (heavy - 60) * heavySink).clamp(20.0, 62.0);
    final dir = m.min(88.0, armAngle * 0.72 + 5) * deg; // 真上から投げる腕の側へ
    return (mag * m.sin(dir), mag * m.cos(dir));
  }

  /// 球種ごとの変化の表（2026-12-10）：（直球の横の変化を残す割合, 縦を残す割合, 変化量100 の横, 変化量100 の縦）
  ///  cm。右投手・投手から見て、横＋＝腕の側、縦＋＝上。左投手は横が左右反対になる（投げる腕の側を＋に取っているので、値は同じ）
  ///  変化 ＝ 直球の変化 × 残す割合 ＋ 変化量100 の変化 × 変化量/100 （− 重さの沈み）
  ///  残す割合：回転の軸が横を向く球（スライダー・カーブ）や、回転の少ない球（フォーク）ほど、直球の浮き上がり・シュート回転が残らない
  ///  イーファスピッチ・ナックル・球種表に無い球は、ここに無い（下の式）
  static const Map<String, (double, double, double, double)> moveTable = {
    // ストレート系
    'ツーシーム': (0.85, 0.85, 60, -35),
    'ワンシーム': (0.82, 0.82, 45, -55),
    'シュート': (0.78, 0.78, 70, -12),
    '高速シュート': (0.87, 0.87, 68, -15),
    'ムービングファスト': (0.92, 0.92, 0, -70),
    // スライダー系
    'スイーパー': (0.10, 0.20, -70, -18),
    'スライダー': (0.20, 0.43, -68, -38),
    'ハードスライダー': (0.28, 0.60, -66, -44),
    'カットボール': (0.35, 0.76, -70, -24),
    'スパイクジャイロ': (0.28, 0.60, -24, -86),
    'スロースライダー': (0.17, 0.35, -63, -50),
    'ナックルスライダー': (0.19, 0.41, -57, -60),
    '縦スライダー': (0.24, 0.52, -18, -88),
    'スラッター': (0.25, 0.54, -26, -85),
    'スラーブ': (0.14, 0.29, -55, -63),
    // カーブ系
    'カーブ': (0.14, 0.29, -47, -72),
    'スローカーブ': (0.09, 0.20, -42, -76),
    '超スローカーブ': (0.03, 0.20, -30, -83),
    'ナックルカーブ': (0.14, 0.29, -24, -86),
    'ドロップカーブ': (0.10, 0.20, -9, -89),
    'パワーカーブ': (0.19, 0.41, -40, -77),
    // フォーク系
    'フォーク': (0.43, 1.00, 0, -70),
    'スプリット': (0.64, 1.00, 4, -70),
    'スプリットファスト': (0.77, 1.00, 4, -70),
    'スポンカー': (0.60, 1.00, 35, -61),
    'ジャイロフォーク': (0.51, 1.00, -6, -70),
    'スプリットチェンジ': (0.55, 1.00, 16, -68),
    // シンカー系
    'チェンジアップ': (1.00, 1.00, 30, -63),
    'チェンジオブペース': (1.00, 1.00, 12, -69),
    'シンカー': (1.00, 1.00, 45, -54),
    'スローシンカー': (1.00, 1.00, 40, -57),
    'ハードシンカー': (1.00, 1.00, 54, -45),
    'サークルチェンジ': (1.00, 1.00, 40, -57),
    'バルカンチェンジ': (1.00, 1.00, 12, -69),
    'エアベンダー': (1.00, 1.00, 63, -30),
  };

  /// 球種の変化の目標（cm）
  static (double, double) targetMove(Pitch p, {required int armAngle, required int velocity, required int fbSharp, required int fbHeavy}) {
    final fb = fastballMove(armAngle, velocity, fbSharp, fbHeavy);
    if (p.name == 'ストレート' || p.breakLevel <= 0 && PitchCatalog.groupOf(p.name) == 'ストレート系') return fb;
    if (p.name == 'イーファスピッチ') return (fb.$1 * 0.3, fb.$2 * 0.3);
    if (p.name == 'ナックル') return (0, 0);
    final heavyT = (p.heaviness - 60) * heavyDrop;
    final mt = moveTable[p.name];
    if (mt != null) {
      // 球種ごとの表：直球の変化を残す割合（横・縦）＋ 変化量100 の最大の変化 × 変化量/100
      //  投手ごとの角度が球種表の真ん中からずれていれば、最大の変化の向きをその分だけ回す（0＝腕の側、90＝真下、180＝グラブ側）
      final spec = PitchCatalog.of(p.name)!;
      final t = p.breakLevel / 100;
      final d = (p.angle - (spec.aLo + spec.aHi) / 2) * deg;
      final mh = mt.$3 * m.cos(d) + mt.$4 * m.sin(d), mv = mt.$4 * m.cos(d) - mt.$3 * m.sin(d);
      return (fb.$1 * mt.$1 + mh * t, fb.$2 * mt.$2 + mv * t - heavyT);
    }
    final g = PitchCatalog.groupOf(p.name);
    final mag = p.breakLevel / 100 * 70; // 曲がりの大きさは変化量だけで決まる（キレは回転数と、曲がり始めの遅さ）
    final a = p.angle * deg;
    // 曲げる球は回転の軸が傾き、ストレートの浮き上がり・シュート回転を失う（変化が大きいほど）
    final keep = switch (g) {
      'スライダー系' || 'カーブ系' => 1 - m.min(1.0, p.breakLevel / 70) * 0.8,
      'ストレート系' => 1 - p.breakLevel / 100 * 0.6,
      _ => 1.0,
    };
    // 横は別に決める（2026-12-10）：直球のシュート回転（腕の側への流れ）をどれだけ残すか
    //  スライダー系・カーブ系：回転の軸が横を向くので、ほとんど残らない（カット 約0、縦スライダー・ジャイロ 約0、カーブ 腕と反対へ）
    //  フォーク系：回転が少ないほど流れも消える（変化量67 のフォークで約4割、変化量27 のスプリットファストで約8割）
    //  ストレート系・シンカー系：そのまま（シンカー・チェンジアップは、直球より腕の側へ流れる）
    final keepH = switch (g) {
      'スライダー系' || 'カーブ系' => m.max(0.0, 0.45 - p.breakLevel / 100 * 0.5),
      'フォーク系' => 1 - m.min(1.0, p.breakLevel / 70) * 0.6,
      _ => keep,
    };
    final lose = (g == 'スライダー系' || g == 'カーブ系') ? 0.2 * p.breakLevel : 0.0;
    final heavy = (p.heaviness - 60) * heavyDrop;
    return (fb.$1 * keepH + m.cos(a) * mag, fb.$2 * keep - m.sin(a) * mag - lose - heavy);
  }

  /// 球種表の変化から回転を逆算し、それを生む握り（6つの量）を求める。pos：リリース位置、lefty：左投げ、seed：ナックルの揺れ（毎球変える）
  static SpinResult solve(Pitch p, {required V3 pos, required int armAngle, required bool lefty, required int velocity, required int fbSharp, required int fbHeavy, int seed = 0}) {
    final g = PitchCatalog.groupOf(p.name).isEmpty ? (p.breakLevel <= 20 ? 'ストレート系' : 'スライダー系') : PitchCatalog.groupOf(p.name);
    final speed = p.speed / 3.6;
    final tgt = targetMove(p, armAngle: armAngle, velocity: velocity, fbSharp: fbSharp, fbHeavy: fbHeavy);
    final side = lefty ? 1.0 : -1.0; // 投げる腕の側（本塁基準の x）
    final tx = tgt.$1 / 100 * side, tz = tgt.$2 / 100;
    final (v0, vu) = _launch(pos, speed);
    final d = V3(0, FieldSpec.plateFrontY, 0.80) - pos;
    final horiz = m.sqrt(d.x * d.x + d.y * d.y);
    final e1 = vu.cross(V3.ez).unit; // この向きの回転 → 上へ
    final e2 = vu.cross(V3.ex.perpTo(vu).unit).unit; // → x の＋へ
    final sswC = _ssw[p.name] ?? 0;
    final seamGrip = Grip(seamAsym: (sswC / 0.07).clamp(0.0, 1.0), seamDir: 121);
    final orient = seamGrip.seamOrient;
    final seam = seamGrip.seamForce(side);
    final base = BallFlight.fly(pos, v0, V3.zero, seamOrient: orient).cross;
    // 回転数の決め方：変化に効く回転 ÷ その球種の回転効率（系統ごとの範囲に収める）
    final e0 = _eff[p.name] ?? _groupEff[g] ?? 0.85;
    final range = rpmTable[p.name] ?? _rpmRange[g] ?? (1500.0, 2800.0);
    // 変化球の回転数はキレで決める（系統の範囲の中で、キレ20＝下の端〜キレ100＝上の端）。曲がりの大きさは変化量で決まっていて、回転数を変えても変わらない（増えた分はジャイロ）
    //  フォーク系だけは回転が少ないほど落ちる球なので、キレが高いほど回転を少なく
    final kr = ((p.sharpness - 20) / 80).clamp(0.0, 1.0);
    final rpmBreaking = g == 'フォーク系' ? range.$2 - (range.$2 - range.$1) * kr : range.$1 + (range.$2 - range.$1) * kr;
    double rpmOf(double wTrpm) {
      final r = g == 'ストレート系' ? (wTrpm / e0 * (1 + (p.sharpness - 60) * sharpRpm)).clamp(range.$1, range.$2) : rpmBreaking;
      return r < wTrpm ? wTrpm : r;
    }

    final gyroSign = (g == 'シンカー系' || g == 'フォーク系') ? -1.0 : 1.0;
    // ジャイロ成分も入れて飛ばす（重力で進む向きが曲がると、ジャイロにも少し変化が出る）
    V3 omegaOf(double a, double b) {
      final wT = m.sqrt(a * a + b * b), wTot = rpmOf(wT * 60 / (2 * m.pi)) * 2 * m.pi / 60;
      return e1 * a + e2 * b + vu * (m.sqrt(m.max(0, wTot * wTot - wT * wT)) * gyroSign * (side > 0 ? -1 : 1));
    }

    (double, double) move(double a, double b, SeamForce sf) {
      final c = BallFlight.fly(pos, v0, omegaOf(a, b), seam: sf, seamOrient: orient).cross;
      return (c.x - base.x, c.z - base.z);
    }

    // 最初の見当：必要な揚力係数 → 回転パラメータ → 角速度
    final tFl = horiz / (speed * 0.93);
    double guess(double mv) {
      final acc = 2 * mv.abs() / (tFl * tFl);
      final cl = (acc * BallSpec.mass / (0.5 * BallSpec.airDensity * BallSpec.area * speed * speed) / 0.92).clamp(0.0, 0.40);
      final s = 0.4 * cl / (1 - 2.32 * cl);
      return s * speed / BallSpec.radius * (mv < 0 ? -1 : 1);
    }

    var wa = guess(tz), wb = guess(tx);
    if (p.name != 'ナックル') {
      for (var it = 0; it < 4; it++) {
        final mv = move(wa, wb, seam);
        final ex = tx - mv.$1, ez = tz - mv.$2;
        if (ex.abs() < 0.003 && ez.abs() < 0.003) break;
        const h = 8.0;
        final ma = move(wa + h, wb, seam), mb = move(wa, wb + h, seam);
        final j11 = (ma.$1 - mv.$1) / h, j21 = (ma.$2 - mv.$2) / h, j12 = (mb.$1 - mv.$1) / h, j22 = (mb.$2 - mv.$2) / h;
        final det = j11 * j22 - j12 * j21;
        if (det.abs() < 1e-12) break;
        wa += (j22 * ex - j12 * ez) / det;
        wb += (-j21 * ex + j11 * ez) / det;
      }
    } else {
      wa = 0;
      wb = 0;
    }
    final wT = m.sqrt(wa * wa + wb * wb); // rad/s
    final wTrpm = wT * 60 / (2 * m.pi);
    double rpm;
    if (p.name == 'ナックル') {
      rpm = 80 + (seed % 150).toDouble();
    } else {
      rpm = rpmOf(wTrpm);
    }
    final eff = rpm <= 0 ? 0.0 : (wTrpm / rpm).clamp(0.0, 1.0);
    final thumb = _thumbOf(p.name, g);
    final grip = Grip.fit(
      rpm: rpm, efficiency: eff, wUp: wa, wArm: wb * side, speedRatio: p.speed / velocity, velocity: velocity,
      sswCoef: sswC, sswDir: 121, thumb: thumb, gyroSign: gyroSign, knuckle: p.name == 'ナックル',
    );
    // 握りが元：握りから回転・球速・縫い目の力を出し直す（球種表の値とほぼ一致する）
    return fromGrip(grip, name: p.name, pos: pos, lefty: lefty, velocity: velocity, seed: seed, targetH: tgt.$1, targetV: tgt.$2);
  }
}
