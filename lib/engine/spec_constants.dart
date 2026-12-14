import 'dart:math' as m;
import 'fielding_times.dart';

/// マスター仕様書（第0章・第6章）の数値。on のとき、試合の計算はこの数値を使う（off なら以前の実測合わせの値）
///  能力（0〜100）→ 物理の変換式と、球場・用具・守備位置の定数
class Spec {
  static bool on = true;

  // ── 係数（式の形は仕様書。大きさは NPB に合わせ直した値。仕様書の原値はコメント）──
  static double batA = 87, batB = 0.36; // スイングの速さ（km/h。バットの重さの補正の前）。2026-12-13：パワーの低い打者も実際のプロの振りの速さ（100km/h台）に。それまでは 76.3 ＋ 0.45×パワー。2026-12-11 第4段：本塁打の表（60→5本 … 100→60本）と打球の初速（平均 約143km）に合わせた（パワーの写し方 MatchSimulator.levelGainPow 1.7 と組）
  static double attA = 3.0, attK = 1.5; // 弾道1=3.0° / 2=4.5° / 3=6.0° / 4=7.5°（タイミングで ±：SwingModel.attDt）（2026-12-13：2.4 → 1.5。弾道だけで打率が2分以上変わっていた）
  static double eyA = 0.0, eyK = 0.0020; // 狙う高さ（＋＝ボールの中心より下）：弾道1 は中心、弾道4 は6mm下（2026-12-11 第4段：ゴロ・ライナー・フライ・ポップの割合と本塁打/フライに合わせた）
  static double sigEyBase = 0.008, sigExBase = 0.016; // 芯ブレの基準（ミートの効き）。2026-12-11：半分にして、残りは「予測のぶれ」（見られる時間で変わる：SwingModel.aimPercK）に回した
  static double ctrlBase = 0.92; // 放出角のぶれの基準（本塁で1方向：制球40 約18cm・60 約14cm・90 約9cm・100 約8cm。与四死球/9：40 約5、60 約3、90 約1.0、100 約0.7。2026-12-10）
  static double thrBase = 1.6; // 仕様書 3.5°（GGクラスが年40失策にならないようNPB実測の悪送球率へ調整）
  static double ofDepth = 1.0; // 外野の定位置の深さの倍率（仕様書 1.0）
  static double ifDepth = 1.17; // 内野（一塁・二塁・三塁・遊撃）の定位置の深さの倍率。2026-12-11 第5段：計測の平均（二遊間 約46m・一三塁 約34m）に合わせた（仕様書の値は前すぎて、内野安打が少なく併殺が多かった）
  static double umpEdge = 0.97; // 審判のゾーンの端（ゾーンの何割の所で五分五分になるか。1＝画面の枠の線）
  static double stealBias = -0.16; // 盗塁の時間の勝負の調整（成功率 約70%）

  /// 分野ごとの切り替え（on と両方が true のときだけ仕様書の数値）
  static bool batting = true, pitching = true, zone = true, fielding = true, throwing = true, running = true, field = true;
  static bool get bat => on && batting;
  static bool get pit => on && pitching;
  static bool get zon => on && zone;
  static bool get fld => on && fielding;
  static bool get thr => on && throwing;
  static bool get run => on && running;
  static bool get fie => on && field;

  // ── 第5章 5.1 守備の初期配置（定位置）──
  static const positions = <String, List<double>>{
    'P': [0.0, 18.0],
    'C': [0.0, -1.2],
    '1B': [18.5, 22.5],
    '2B': [11.0, 38.0],
    '3B': [-18.0, 22.0],
    'SS': [-11.0, 38.0],
    'LF': [-38.0, 72.0],
    'CF': [0.0, 88.0],
    'RF': [38.0, 72.0],
  };
  static const firstBaseHolding = [19.0, 19.5]; // 一塁走者がいるとき（ベースに付く）

  // ── 第2章 2.1 地面（反発・1回のバウンドでの水平の減速）──
  static const artificial = (0.60, 0.15), natural = (0.40, 0.28), dirt = (0.52, 0.20);

  // ── 第6章 6.1 打者・野手 ──
  /// 最高走速度（m/s）
  static double sprint(int run) => FieldTimes.sprintMs.at(run); // 6.8 + 0.028×走力

  /// 最大送球初速（km/h）
  static double throwMaxKmh(int arm) => FieldTimes.throwKmh.at(arm); // 110 + 0.48×肩

  /// 握り替え時間（秒。標準のステップ送球）
  static double transfer(int acc) => FieldTimes.transferSec.at(acc); // 0.85 − 0.003×送球の正確さ

  /// 送球の角度の誤差（度、標準偏差）
  static double throwAngleSigma(int acc) => thrBase * (1 - 0.0085 * acc);

  /// ファンブルの確率（捕球。BaseError は仕様書に値がないので 0.10 とする）
  static double baseError = 0.09; // 捕球でこぼす確率の基準（2026-12-11 第5段：ファンブルでの出塁を失策に数えるようにして、失策 約1.0/試合）
  static double fumble(int fld) => baseError * m.pow((1 - 0.009 * fld).clamp(0.0, 1.0), 2);

  /// ファンブルしたときの拾い直し（秒）
  static const refieldTime = 1.2;

  /// 1歩目の反応（秒）
  static double reaction(int pos) => FieldTimes.reaction.at(pos); // 0.18 + 0.25×(1 − 守備/100)

  /// 最大スイング速度（m/s）
  static double batSpeed(int pow) => (batA + batB * pow) / 3.6;

  /// 基本アタックアングル（度）
  static double attack(num traj) => attA + (traj - 1) * attK;

  /// 目標の上下オフセット（m。仕様書の負＝芯がボールの下。このエンジンでは＋がバットの下）
  static double eyTarget(num traj) => eyA + (traj - 1) * eyK;

  /// 芯ずれの標準偏差（m）：上下・長さ方向（ミート70→.260 / 75→.275 / 80→.300 / 85→.330 / 90→.345）
  static double _meetSpreadFactor(int meet) {
    final mEff = meet <= 85 ? meet.toDouble() : 85.0 + (meet - 85) * 0.40;
    return (1.0 - 0.0096 * (mEff - 22)).clamp(0.28, 1.25);
  }
  static double sigEy(int meet) => sigEyBase * _meetSpreadFactor(meet);
  static double sigEx(int meet) => sigExBase * _meetSpreadFactor(meet);

  // ── 第6章 6.2 投手 ──
  /// 直球の有効なバックスピン（rpm）
  static double fastballRpm(int stuff) => 1900 + 8.0 * stuff;

  /// 重さ：バットとの反発係数の減り
  static double heavyCor(int heavy) => 1 - 0.0012 * heavy;

  /// 制球：放出角のガウス誤差（度）
  ///  制球60 で約0.44°（本塁で約14cm）。ctrlK だけ上がると e 分の1（制球90 ≈ 0.67倍、40 ≈ 1.3倍）
  static double ctrlK = 74;
  static double controlSigma(int ctrl) => ctrlBase * 0.49 * m.exp(-(ctrl - 60) / ctrlK);
  /// 失投（真ん中に甘く入り、変化球は曲がりきらない）の割合：制球60 で mistakeBase、mistakeK 上がるごとに e 分の1
  static double mistakeBase = 0.05, mistakeK = 22;
  static double mistakeRate(int ctrl) => (mistakeBase * m.exp(-(ctrl - 60) / mistakeK)).clamp(0.004, 0.25);

  /// クイック：動き始めから放すまで（秒）
  static double quickMotion(int quick) => 1.05 - 0.0038 * quick;

  // ── 第0章 0.2 ストライクゾーン ──
  //  画面の枠・ルール・審判を1つの同じゾーンにそろえる（ボールの中心で判定。枠＝±1）
  //  左右はホームベースの幅、上下は打者の身長（身長180cmで 0.47〜1.03m）
  static const zoneHalfWidth = 0.22;
  static double zoneMid(double heightM) => heightM * 0.75 / 1.80;
  static double zoneHalf(double heightM) => heightM * 0.28 / 1.80;
  /// 高さ（m）→ その打者のゾーン座標（±1＝ゾーンの端）と、その逆
  static double zoneZ(double worldZ, double heightM) => (worldZ - zoneMid(heightM)) / zoneHalf(heightM);
  static double worldZ(double zoneZ, double heightM) => zoneMid(heightM) + zoneZ * zoneHalf(heightM);
  static const ballR = 0.0365;
}
