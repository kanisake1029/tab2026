import 'dart:math' as m;
import 'velo.dart';
import 'spec_constants.dart';
import '../models/equipment.dart';
import 'bat_physics.dart';
import 'vec3.dart';

/// 打者の能力（スイングに使うもの）
class BatterSkill {
  final int meet, power, eye, trajectory; // ミート・パワー・選球眼・弾道（1〜4）
  final double? trajectoryCont; // 連続弾道（1.0〜4.5程度。null なら trajectory を使用）
  final double pull; // 引っ張りの癖（0〜1）
  final bool lefty; // 左打席
  final Bat bat;
  const BatterSkill({required this.meet, required this.power, required this.eye, required this.trajectory, this.trajectoryCont, required this.pull, required this.lefty, required this.bat});
  double get traj => trajectoryCont ?? trajectory.toDouble();
}

/// 打者の読み（配球の読み合い：第1層のベイズ事前分布）
class SwingRead {
  final double pFast; // 直球系を待つ確率（0〜1）
  final double vFast, vSlow; // 直球系・変化球の予想の速さ（km/h）
  final double slowDrop; // 変化球を待つときに見込む落ち（m/s²。本塁の手前0.17秒の加速度の差）
  const SwingRead(this.pFast, this.vFast, this.vSlow, this.slowDrop);
  double get vPred => pFast * vFast + (1 - pFast) * vSlow;
}

/// 来た球（物理）
class IncomingPitch {
  final double speedKmh; // 初速
  final double time; // 到達までの秒
  final V3 vel; // 本塁での速度
  /// 変化量（0〜1）：大きく曲がる球ほど、球種を読めても合わせきれない
  final double brk;
  /// 失投（真ん中に甘く入った）：芯でとらえやすい
  final bool hanging;
  final V3 omega; // 本塁での回転
  final V3 aLate; // 直球と比べた終盤の加速度の差
  final double zoneX, zoneZ; // 到達点（ゾーン座標。x の＋＝投手から見て右）
  final bool fastLike;
  final int sharp; // キレ
  /// 投手の直球の体感の速さ（腕の角度の上乗せ込み）と球威。0 なら考えない
  final double perceivedKmh;
  final int stuff;
  /// 打者の待ち球（仕様書 batter_response_spec §1）：速さ・直球との加速度の差・来た球と同じか。guessKmh が 0 なら古い計算
  final double guessKmh;
  final V3 guessALate;
  final bool guessSame;
  /// 直前の球の速さ（打席の初球は 0）：緩急（§2）
  final double prevKmh;
  /// この打席で同じ球種を見た回数（打席内の慣れ）
  final int seenInPa;
  /// その球種としての速さ（その球種のふつうの速さ＝0、速い方の端＝+1）
  final double typeFast;
  /// 打ちにくさの上乗せ（無回転で揺れる・山なりで待ちきれない球）。芯ずれの倍率
  final double odd;
  /// 重さ
  final int heavy;
  /// この投手の球の平均の速さ（追い込まれた打者が備える速さ。0 なら考えない）
  final double mixKmh;
  /// 直球との見分けにくさ（フォークは直球と同じ軌道から落ちる＝大、カーブは一度浮くので見分けやすい＝小）
  final double disguise;
  /// 打者が見込む「ふつうの直球」と比べた、この投手の直球の浮き・沈み・横の加速度の差（m/s²。慣れた分は縮めてある）
  final V3 aRide;
  const IncomingPitch({this.aRide = V3.zero, this.seenInPa = 0, this.typeFast = 0, this.odd = 1, this.heavy = 60, this.mixKmh = 0, this.disguise = 1, this.guessKmh = 0, this.guessALate = V3.zero, this.guessSame = false, this.prevKmh = 0, this.perceivedKmh = 0, this.stuff = 70, this.brk = 0.35, this.hanging = false, required this.speedKmh, required this.time, required this.vel, required this.omega, required this.aLate, required this.zoneX, required this.zoneZ, required this.fastLike, required this.sharp});
  double get vaa => m.atan2(vel.z, -vel.y) * 180 / m.pi; // 垂直進入角（下向きが −）
}

/// スイングの結果
class SwingOutcome {
  final bool whiff;
  final Impact impact;
  final BattedBall? ball;
  final double dt; // タイミングのずれ（秒。＋＝早い＝バットが先に来た）
  const SwingOutcome(this.whiff, this.impact, this.ball, this.dt);
}

/// 打撃の一般化モデル（第3章）：読み → タイミングと高さのずれ → インパクトの6変数 → 衝突
///  タイミング：予想の速さとの差（Δt ＝ 実際の到達時間 − 予想）を、球の見極めで縮める。残りがスイングのずれ
///  高さ：終盤の変化（直球との差）を見込めなかった分＋タイミングのずれ×（ボールの落ちる速さ − バットの上がる速さ）＋ばらつき
///   → アタックアングルが進入角に合う（α ＝ −VAA）ほど、タイミングのずれが高さのずれにならない
///  横：引っ張りの癖・内外角・タイミング（早いと引っ張り、遅いと流し打ち）
///  長さ方向：内角ほど手元、外角ほど先。先から外れると空振り
class SwingModel {
  /// 物理だけで打つ（2026-12-10 第2段）：球威・重さ・キレ・変化量・速さの「芯ずれ・反発の上乗せ」を外し、球の物理（変化・回転・速さ）と打者の体・読みだけで決める。
  ///  false で以前の上乗せに戻る（比べる用）
  static bool pure = true;
  /// 検証用：空振りの理由を数える（null で数えない）
  static Map<String, int>? missLog;
  /// 検証用：予測の通過点で振るかを決める（false で実際の通過点）・キレと重さを元の値で使う（false で物差しで写した値）
  static bool percDecide = true, rawSharp = true;
  /// 物理だけのときの速さの効き：打者が球を見て判断できる時間（本塁までの時間 − スイングの時間 viewSwing）が短いほど、
  ///  タイミングのばらつき・見誤りが増える：（viewRef ÷ 見られる時間）^ viewPow。viewRef・viewPow：150km の直球（本塁まで約0.42秒）で約0.93倍、160km で約1.37倍、140km で約0.61倍
  static double viewSwing = 0.15, viewRef = 0.265, viewPow = 3.4;
  static double vBatScale = 0.94; // バランス調整（第3段階で守備と合わせて合わせた値）
  static double noiseScale = 0.83; // ミートのばらつき（守備の判断を入れた後に、打球の種類の割合と合わせた値）
  static double timingScale = 0.75; // タイミングのばらつき（早い・遅い → 引っ張り・流しのファウル、空振り）
  static double contactScale = 0.85; // 当たる高さのばらつき（芯の上下 → ゴロ・ポップ・空振り）
  static double aimBase = 0.0085; // 狙う高さ（ボールの中心より少し下）
  static double misScale = 0.82;
  static double veloContact = 1.0; // 速い球ほど芯を外す（タイミングの倍率の何乗）
  static double stuffK = 0.008; // 球威1あたりの芯ずれの増え方
  /// 直球系の芯ずれの倍率（打者は直球に合わせて待つので、ほかの球種より打たれやすい分をならす。2026-12-10）
  static double fastSigK = 1.3;
  static double stuffCor = 0.002;
  /// 球種を読めても打ち消しきれない変化の割合：resid0 ＋ 変化量（0〜1）× residK
  static double breakResid0 = 0.15, breakResidK = 0.4;
  /// 待ち球と違う球に気づけない割合の基準・気づいたときに直せずに残るずれ（待ち球の速さとの差に掛ける）・見誤ったときの曲がりのずれの倍率
  static double notIdBase = 0.97, idRecog = 0.2, misBreakK = 2.5;
  /// ── 打席の組み立て（2026-12）──
  /// 待ち球と速さが違うほど、遅い軌道で早く気づける：見誤りの割合 ÷ (1 ＋ (速さの差 ÷ distinctKm)²)
  static double distinctKm = 50;
  /// 待ち球と違ったときに残るタイミングのずれの上限（秒）：気づいたとき・見誤ったとき。見誤ったときに残る割合
  static double idCap = 0.013, misCap = 0.035, misRecog = 0.5;
  /// 待ち球より速い球が来たとき（変化球を待っていて直球）：始動を遅い球に合わせてしまっているので、早める向きには直しにくい。
  ///  気づいても残るずれの割合と上限（秒）。遅い球が来たとき（直球を待っていて変化球）は、手を残して待てるので idRecog・idCap のまま（2026-12-11）
  static double fastLateRecog = 0.8, fastLateCap = 0.05;
  /// 待ち球より遅い球（直球を待っていてチェンジアップ・カーブ）：違うと気づいても、腕の振りが直球と同じほど体が先に出る。
  ///  残るずれの割合 slowRecog と上限 slowCap（秒）に、球種の見分けにくさ（PitchCatalog.disguise）を掛ける（2026-12-11）
  static double slowRecog = 0.25, slowCap = 0.015;
  /// ── 体の使い方（2026-12-11）──
  /// スイングは、待ち球の速さに合わせて踏み出し、腰を回し始めてから腕・バットへ力を伝える。途中で合わせ直すと、このつながりが切れてバットが走らない。
  ///  adjLoss：途中で合わせ直した時間（予想とのずれのうち、直した分）adjRef 秒あたりのバットの速さの減り（手を残す・慌てて出す）。
  ///  損は気づくのが遅いほど大きい（adjustLate）：足が着く前に気づけば踏み出しを遅らせるだけで済み、腰が回り始めてからだと手だけが残る
  static double adjLoss = 0.08, adjRef = 0.04;
  /// 気づく遅さ（0.1〜1.5。1＝チェンジアップくらい）：腕の振りが直球と同じ球（disguise 大）ほど遅く、速さが大きく違う・手元から浮く球（カーブ）ほど早い
  static double adjustLate(IncomingPitch p) {
    final dv = (p.speedKmh - p.guessKmh).abs() / distinctKm;
    return (((p.disguise - 0.7) / 0.5) / (1 + dv * dv)).clamp(0.1, 1.5);
  }
  /// 前に出された（早い）とき：体重が前の足に移りきってから当てるので、腕だけのスイングになる（frontLoss：ずれ 0.03 秒で減る割合）。
  ///  手首が返ってボールの上をこする（frontTop：0.03 秒で、バットがボールの中心より上に当たる量 m）→ 引っ張りのゴロ
  static double frontLoss = 0.06, frontTop = 0.008;
  /// 差し込まれた（遅い）とき：バットの先が出てくる前にボールが来て、芯より手元寄りに当たる（詰まる）。遅れ1秒あたりの手元へのずれ（m）と上限。手元に当たったときの弱まり（手元ほど遅い分も込み）は BatPhysics.corAt に入っている
  static double jamK = 2.5, jamCap = 0.10;
  /// 検証用：1スイングごとに呼ぶ（打者・投球・見誤ったか・結果）。普段は null
  static void Function(BatterSkill b, IncomingPitch p, bool misread, SwingOutcome o)? onSwing;
  /// 遅い球を待っていて直球系が来たときの、見誤りやすさの倍率
  static double fastSeenK = 0.25;
  /// 見誤ったときの左右のずれの倍率
  static double misExK = 0.6;
  /// 見誤ったときの高さのずれの上限（m）
  static double misEyCap = 0.13;
  /// 見極めた変化球の高さ・左右のずれ：毎回同じ向きに残る割合／球ごとのばらつきになる割合。待ち球どおりならさらに knownMul 倍
  static double residBias = 0.20, residSpread = 0.60, knownMul = 0.7;
  /// 追い込まれると、待ち球を1つに絞らず平均の速さにも備える割合
  static double coverMix = 0.25;
  /// 打席内の慣れ：同じ球種を1球見るごとに famK（最大 famMax）
  static double famK = 0.12, famMax = 0.3;
  /// A（物理だけのとき）：1試合でこの投手からこの球種を1球見るごとの慣れ（選球眼60 で。最大 famMax）
  static double famGameK = 0.05;
  /// 振るかどうかの判断：予測の通過点のぶれ（ゾーンの半分を1。見られる時間・選球眼で変わる）・判断する時点（本塁の何秒前）
  static double percSig = 0.08, percTime = 0.17;
  /// 予測のぶれのうち、バットの位置にそのまま出る割合（打者は予測した通過点へバットを出す。速い球ほど見られる時間が短く、ぶれが大きい）
  static double aimPercK = 0.58;
  /// ミートが高いほど、振り始めたあとも手元で合わせて、見えた位置へ正確にバットを運べる（計算上のミート 76 を基準に1ごと。2026-12-13）。
  ///  選球眼は「どこを通るかの見え方（振る・見送る）」、ミートは「そこへバットを運ぶ正確さ」
  static double aimMeetK = 0.025; // 2026-12-15：0.015 → 0.025
  /// スイングの軌道：前で捉える（早い）ほどバットは上を向き、差し込まれる（遅い）ほどまだ下を向いている（度／秒。0.01秒で attDt×0.01 度）。
  ///  引っ張った打球が上がって本塁打になりやすく、流した打球は上がりにくい（2026-12-13）
  static double attDt = 400;
  /// スイングの速い打者ほど、バットが下から入って打球が上がる（計算上のパワー 60 を基準に1ごと：attPowK 度・狙う高さ eyPowK m。角度は ±attPowMax 度まで）。
  ///  速さで強くなった分が、ゴロのヒットより本塁打・フライに回る（2026-12-15：打率がミートよりパワーで決まりすぎていた）
  static double attPowK = 0.25, eyPowK = 0, attPowMax = 5;
  /// 強振（計算上のパワー 70 より上）1ごとに、タイミングと芯のぶれが増える割合
  static double powSpreadK = 0.021;
  /// 制御を超える強振：計算上のパワーが計算上のミートを gapOff より上回るとき、1ごとに芯（上下・長さ方向）と狙いのぶれが gapK 増える。
  ///  ミートがパワーに追いついている打者は、速いスイングをそのまま芯に運べる（2026-12-15）
  static double gapK = 0.08, gapOff = 0;
  static double aimSpread(int meet) => aimPercK * (1 - (meet - 76) * aimMeetK).clamp(0.35, 1.7);
  /// 予測のぶれが、見られる時間（viewMul）の何乗で増えるか
  static double percPow = 1.5;
  /// 球種ごとの速さ（その球種の標準からの差）：見極めの時間（typeFastId）・芯ずれ（typeFastCon）
  static double typeFastId = 0.10, typeFastCon = 0.04;
  /// 重さ1あたりの芯ずれ（重い球は芯でとらえにくい）
  static double heavyConK = 0.0012;
  /// 球質の重さ（2026-12-11）：重さ1あたり、バットがボールの中心より上に当たる量（m。打球が下を向く＝ゴロ）と、打球の逆回転が減る割合（伸びない＝飛ばない）。60 が基準
  static double heavyEy = 0.00015, heavyBack = 0.015;
  /// 投手の球威も「飛ばない」に効く：球威1あたり、重さ heavyStuff 分（押し込まれて打球が伸びない）。ゴロの増え方には効かない（球威は直球の浮き＝ゴロと逆向きでも効くため）
  static double heavyStuff = 0.5;
  /// キレ（変化球）：曲がり始めの遅さ。打者が曲がりに気づいて合わせられない終盤の時間（秒）＝ lateBase ＋ キレ×lateSharpK（キレ20 で0.152、60 で0.176、100 で0.20）
  static double lateBase = 0.14, lateSharpK = 0.0006;
  /// 飛びやすさ：キレ1あたり・体感球速1km/hあたりの反発の減り方（差し込まれて押し返せない）
  static double sharpCor = 0.0004, veloCor = 0.0005;
  /// 直球のキレ（2026-12-15）：手元で伸びて芯でとらえにくい（浮き上がり GripSpin.sharpRide を 0 にした代わり。直球の被打率 .326→.320）。キレ1あたり、高さのずれ（sigY）が fbSharpCon 増える（fbSharpRef が基準）
  static double fbSharpCon = 0.01, fbSharpRef = 50;
  /// ゾーンの外（上下）の球：バットの出が窮屈で振りが弱い（端から0.7外れて outVBat だけ）
  static double outVBat = 0.10;
  /// 早い・遅いスイングの円弧で芯が先へずれる量の倍率と上限（m）
  static double arcK = 0.3, arcCap = 0.06;
  /// 見誤ったとき、体勢を崩してスイングが弱くなる割合（残ったずれ 0.03 秒あたり）
  static double offBalance = 0.10;
  /// 緩急：直前の球の速さに引っ張られる割合（ミート60）
  static double prevPull = 0.25;
  /// 芯ずれ：変化量の山形（ピーク brkPeak）の効き・キレ1あたりの効き
  static double brkConK = 0.05, brkPeak = 0.25, sharpConK = 0.002;
  /// 大きい変化（変化量 55 超）：合わせきれずに空振り（bigWhiff）。当たれば芯ずれは小さめ（bigEase の分だけ高さのずれを減らす）
  static double bigWhiff = 0.06, bigEase = 0.4; // 球威1あたりの反発の減り方 // 球種の見誤りやすさ（三振の多さ。NPB の三振率 約19% に合わせた値）

  /// バットの芯の速さ（m/s）：パワー → 約30〜36m/s（時速110〜130km）。バットの慣性モーメントで変わる
  static double batSpeed(BatterSkill b) => Spec.bat ? Spec.batSpeed(b.power) * b.bat.swingSpeedRatio : (25.0 + b.power * 0.08) * b.bat.swingSpeedRatio * vBatScale;

  static double _tanh(double x) {
    final e = m.exp(2 * x.clamp(-8.0, 8.0));
    return (e - 1) / (e + 1);
  }

  static double _g(m.Random r) => m.sqrt(-2 * m.log(1 - r.nextDouble())) * m.cos(2 * m.pi * r.nextDouble());

  /// 見られる時間による乱れの倍率（タイミングのばらつき）と、見誤りやすさの増え方
  static (double, double) viewMul(IncomingPitch p, BatterSkill b) {
    if (pure) {
      final view = m.max(0.12, p.time - viewSwing);
      final v = m.pow(viewRef / view, viewPow).toDouble().clamp(0.4, 3.0);
      return (v, ((v - 1) * 0.5).clamp(-0.25, 0.3));
    }
    final vMul = p.perceivedKmh > 0 ? Velo.timingMul(p.perceivedKmh, adapt: Velo.adapt(b.meet, b.eye, b.power)) : 1.0; // 速い投手ほど指数関数的に差し込まれる
    final vLin = p.perceivedKmh > 0 ? ((p.perceivedKmh - Velo.pivot) * 0.012).clamp(-0.25, 0.3) : 0.0;
    return (vMul, vLin);
  }

  /// 慣れ（0〜famMax）。物理だけのときは A：1試合でこの投手からこの球種を見た数 × famGameK × 選球眼（60 で1倍）
  static double famOf(BatterSkill b, IncomingPitch p) =>
      pure ? (p.seenInPa * famGameK * (b.eye / 60).clamp(0.5, 1.6)).clamp(0.0, famMax) : (p.seenInPa * famK).clamp(0.0, famMax);

  /// 球種を見誤る確率（待ち球と違う球に気づけない・直球と変化球を取り違える）
  static double misreadProb(BatterSkill b, SwingRead read, IncomingPitch p, bool twoStrikes) {
    final vLin = viewMul(p, b).$2;
    final bool guessed = p.guessKmh > 0;
    final fam = famOf(b, p);
    final dvG = guessed ? (p.speedKmh - p.guessKmh).abs() : 0.0;
    final distinct = 1 / (1 + (dvG / distinctKm) * (dvG / distinctKm));
    final double notId = (notIdBase * (1 + vLin) * (1 - (b.eye - 60) * 0.005 - (b.meet - 60) * 0.011) * (1 + (p.sharp - 60) * 0.015) * misScale * (twoStrikes ? 0.75 : 1.0) * (p.hanging ? 0.6 : 1.0)).clamp(0.02, 0.9);
    // 遅い球を待っていて直球系が来た：速さですぐ直球とわかる（見誤りは fastSeenK 倍）。合わないのは高さではなくタイミング（振り遅れ：fastLateRecog）
    final fastSeen = pure && p.fastLike && p.speedKmh > p.guessKmh + 5 ? fastSeenK : 1.0;
    return guessed ? (p.guessSame ? 0.0 : (notId * distinct * p.disguise * (1 + p.typeFast * typeFastId) * (1 - fam) * fastSeen).clamp(0.0, 0.95)) : ((1 + vLin) * (p.fastLike ? (1 - read.pFast) * 0.55 : read.pFast * 0.75) * (1 - (b.eye - 60) * 0.005 - (b.meet - 60) * 0.011) * (1 + (p.sharp - 60) * 0.015) * misScale * (twoStrikes ? 0.75 : 1.0) * (p.hanging ? 0.6 : 1.0)).clamp(0.02, 0.9);
  }

  /// 振るかどうかを決める時点で、打者が見込めていない変化（m。本塁基準の x・z。実際の通過点 − 打者の予測）
  ///  見誤れば終盤の曲がりはまるごと、見極めても一部（resid）が残る。直球は「ふつうの直球」より浮いた・沈んだ分
  static V3 hidden(BatterSkill b, SwingRead read, IncomingPitch p, bool misread) {
    final tL = p.fastLike ? percTime : (lateBase + p.sharp * lateSharpK).clamp(0.12, 0.23);
    final k = 0.5 * tL * tL;
    final guessed = p.guessKmh > 0;
    final resid = ((breakResid0 + p.brk * breakResidK) * (1 - (b.meet - 60) * 0.006)).clamp(0.12, 0.75);
    V3 h;
    if (guessed && misread) {
      h = (p.aLate - p.guessALate) * k;
    } else if (guessed) {
      h = p.fastLike ? V3.zero : p.aLate * (k * resid * (p.guessSame ? knownMul : 1.0));
    } else if (p.fastLike) {
      h = misread ? V3(0, 0, read.slowDrop * 0.5 * percTime * percTime) : V3.zero;
    } else {
      h = p.aLate * (k * (misread ? 1.0 : resid));
    }
    return h + p.aRide * (0.5 * percTime * percTime);
  }

  static SwingOutcome swing(BatterSkill b, SwingRead read, IncomingPitch p,
      {required m.Random rnd, bool? misread0, V3 aimErr = V3.zero, double corScale = 1, double launchBias = 0, double betaBias = 0, double speedMul = 1, bool twoStrikes = false, double edge = 0, double reach = 0}) {
    // ── 球種の見極め：待っていない方の球が来ると見誤りやすい（キレがあるほど、選球眼が低いほど）──
    // 見られる時間が短いほど、タイミングがばらつき、見誤る（物理だけでないときは、速さの指数関数）
    final (vMul, vLin) = viewMul(p, b);
    final bool guessed = p.guessKmh > 0;
    final fam = famOf(b, p);
    final misread = misread0 ?? rnd.nextDouble() < misreadProb(b, read, p, twoStrikes);
    // ── タイミング：待っていた球の速さで振り出し、見極めた分だけ直す ──
    var vExp = misread ? (p.fastLike ? read.vSlow : read.vFast) : (p.fastLike ? read.vFast : read.vSlow);
    var recog = misread ? 0.9 : ((0.35 - (b.eye - 60) * 0.003 - (b.meet - 60) * 0.002) * (1 + vLin)).clamp(0.12, 0.7);
    if (guessed) {
      // 待ち球の速さで振り出す。待ち球どおりならずれは緩急の分だけ。違うと気づけば、待ち球との差を idRecog だけ残して直す
      vExp = p.guessSame ? p.speedKmh : p.guessKmh;
      recog = misread ? misRecog : (p.guessSame ? recog : recog * idRecog / 0.35);
      if (twoStrikes && p.mixKmh > 0) vExp += (p.mixKmh - vExp) * coverMix;
      // 緩急：体内時計が直前の球の速さに引っ張られる（ミートが高いほど引っ張られにくい）
      if (p.prevKmh > 0) {
        final pull = (prevPull * (1 - (b.meet - 60) * 0.01)).clamp(0.1, 0.4);
        vExp += (p.prevKmh - vExp) * pull;
      }
    }
    final dtRaw = p.time - p.time * p.speedKmh / vExp; // ＋＝球が予想より遅い → 打者は早い
    // 強振（高パワー）ほどスイングが大きくなり芯・タイミングのブレがわずかに増える（パワー系がアベレージ型になりすぎるのを防止）
    // 制御を超える強振は、バットを思った高さ・場所へ運べない（芯・狙いのぶれ）。タイミングは変えない（振り遅れが増えると、流し打ちの本塁打が引っ張りより多くなった）
    final gap = 1.0 + m.max(0, b.power - b.meet - gapOff) * gapK;
    final powSpread = 1.0 + m.max(0, b.power - 70) * powSpreadK;
    aimErr = aimErr * gap;
    final sigT = (0.0122 - (b.meet - 60) * 0.00018).clamp(0.0038, 0.022) * noiseScale * timingScale * powSpread * (twoStrikes ? 0.9 : 1.0) * vMul;
    // 残るずれには上限がある（違うと気づけば、手を残して合わせにいける）
    var dtCap = misread ? misCap : idCap;
    if (pure && guessed && !p.guessSame && dtRaw < 0) {
      // 待ち球より速い：直しにくい
      recog = m.max(recog, fastLateRecog);
      dtCap = m.max(dtCap, fastLateCap);
    } else if (pure && guessed && !p.guessSame && !misread && dtRaw > 0) {
      // 待ち球より遅い：気づいても、見分けにくい球ほど前に出される
      recog = m.max(recog, slowRecog * p.disguise);
      dtCap = m.max(dtCap, slowCap * p.disguise);
    }
    final dtMean = guessed ? dtCap * _tanh(dtRaw * recog / dtCap) : dtRaw * recog;
    final skill = guessed ? (1 - fam * 0.4) * (1 + p.typeFast * typeFastCon) : 1.0;
    final dt = dtMean + _g(rnd) * sigT * skill;
    // ── スイング ──
    var vBat = batSpeed(b) * speedMul * (twoStrikes ? 0.97 : 1.0) * (1 - outVBat * reach);
    if (guessed && misread) vBat *= 1 - offBalance * (dtMean.abs() / 0.03).clamp(0.0, 1.0);
    // 途中で合わせ直した分：踏み出し・腰の回転は待ち球の速さで始まっているので、手を遅らせる（遅い球）・慌てて出す（速い球）ほどバットが走らない
    final adjusted = !guessed || p.guessSame ? 0.0 : (dtRaw - dtMean).abs();
    vBat *= 1 - adjLoss * adjustLate(p) * (adjusted / adjRef).clamp(0.0, 1.5);
    // 前に出された：体重が前に移ってから当てる（腕だけ）。手首が返ってボールの上をこする
    final front = (dt / 0.03).clamp(0.0, 1.0);
    vBat *= 1 - frontLoss * front;
    if (dt.abs() > 0.06) vBat *= 0.85; // 大きく崩されると当てにいくだけ
    final zPlate = 0.75 + p.zoneZ * 0.28;
    final attack = (Spec.bat ? Spec.attack(b.traj) : 3.0 + (b.traj - 1) * 3.0) + (0.75 - zPlate) * 14 + launchBias * 0.5 + (dt * attDt).clamp(-8.0, 8.0) + ((b.power - 60) * attPowK).clamp(-attPowMax, attPowMax);
    final vBall = p.vel.length;
    // ── 高さのずれ（＋＝バットがボールの中心より下）──
    // 打者がボールを見て合わせられる最後の時間：キレがあるほど曲がり始めが遅く、合わせる時間が短い（変化の効きが大きい）
    const tRem = 0.17;
    final tLate = p.fastLike ? tRem : (lateBase + p.sharp * lateSharpK).clamp(0.12, 0.23);
    final latePow = (tLate / tRem) * (tLate / tRem);
    // 球種を読めても打ち消しきれない分：変化が大きいほど多く、ミートが高いほど少ない
    final resid = ((breakResid0 + p.brk * breakResidK) * (1 - (b.meet - 60) * 0.006)).clamp(0.12, 0.75);
    final track = (1 - (b.eye - 60) * 0.003).clamp(0.6, 1.2);
    double eyLate;
    if (guessed && misread) {
      // 待ち球と来た球の、終盤の曲がりの差の分だけ高さがずれる
      eyLate = misEyCap * _tanh(0.5 * (p.aLate.z - p.guessALate.z) * tRem * tRem * latePow * misBreakK / misEyCap);
    } else if (guessed) {
      // 見極めた変化球：少しは同じ向き（曲がり幅を小さく見積もる）に残り、あとは球ごとのばらつきになる
      final d = p.fastLike ? 0.0 : 0.5 * p.aLate.z * tRem * tRem * latePow * resid * (p.guessSame ? knownMul : 1.0) * skill;
      eyLate = d * residBias + d * residSpread * _g(rnd);
    } else if (p.fastLike) {
      // 直球：変化球と見誤ると、落ちると見込んで下を振る → 下を叩く（ポップフライ・空振り）
      eyLate = misread ? 0.5 * read.slowDrop * tRem * tRem : 0.0;
    } else {
      // 変化球：直球と見誤ると、変化を見込めない。見極めても少しは残る
      eyLate = 0.5 * p.aLate.z * tRem * tRem * latePow * (misread ? 1.8 : resid);
    }
    // 大きい変化：見極めた後のずれは「当たらない（空振り）」に回し、当たったときのずれは減らす（§3）
    final big = (guessed && !p.fastLike && !misread) ? ((p.brk - 0.55) / 0.45).clamp(0.0, 1.0) : 0.0;
    if (big > 0) eyLate *= 1 - bigEase * big;
    eyLate += 0.5 * p.aRide.z * tRem * tRem; // 直球の浮き・沈み（見込みとの差）
    eyLate *= track;
    final descend = vBall * m.sin(-p.vaa * deg); // ボールの落ちる速さ（m/s）
    final eyTiming = dt * (descend - vBat * m.sin(attack * deg)) * 0.5;
    final aim = (Spec.bat ? Spec.eyTarget(b.traj) : aimBase + (b.traj - 2) * 0.002) + launchBias * 0.0008 + (b.power - 60) * eyPowK;
    // 球威：芯を外しやすい（70 を基準に1ごとに stuffK）
    final stuffMul = pure ? 1.0 : (1 + (p.stuff - 74) * stuffK).clamp(0.75, 1.35);
    // 変化量：小〜中くらいの変化は当たるが芯を外す（山形。大きい変化は空振りで効き、当たれば芯ずれは小さめ）。キレも芯を外す
    final bs = p.brk / brkPeak;
    final brkMul = guessed && !pure ? (1 + brkConK * bs * m.exp(1 - bs)) * (1 + (p.sharp - 60) * sharpConK).clamp(0.85, 1.2) : 1.0;
    final sigY = (Spec.bat ? Spec.sigEy(b.meet) : (0.016 + (100 - b.meet) * 0.00025) * noiseScale * contactScale) * powSpread * gap * (1 + edge * 0.9).clamp(0.65, 3.0) * stuffMul * brkMul * p.odd * (pure ? 1.0 : (1 + (p.heavy - 60) * heavyConK).clamp(0.9, 1.1)) * skill * m.pow(vMul, veloContact) * (p.fastLike && !pure ? fastSigK : 1.0) * (p.fastLike && pure ? (1 + (p.sharp - fbSharpRef) * fbSharpCon).clamp(0.8, 1.35) : 1.0);
    // 予測のぶれ：予測が実際より低ければ、バットは低く出る（＝ボールの中心より下を叩く：＋）
    final ey = aim + eyLate + eyTiming + aimErr.z + _g(rnd) * sigY - (pure ? (p.heavy - 60) * heavyEy : 0.0) - frontTop * front;
    // ── 長さ方向（＋＝先）── ゾーンの x の＋は三塁側＝右打者の内角（Zone.worldX は −x）
    final outside = b.lefty ? p.zoneX : -p.zoneX;
    final exLate = (guessed && misread)
        ? 0.5 * (p.aLate.x - p.guessALate.x) * tRem * tRem * latePow * (b.lefty ? -1 : 1) * misExK
        : 0.5 * p.aLate.x * tRem * tRem * latePow * (b.lefty ? -1 : 1) * (p.fastLike ? 0 : 1) * (guessed ? resid * (p.guessSame ? knownMul : 1.0) * skill * (residBias + residSpread * _g(rnd)) : 1.0);
    final exRide = 0.5 * p.aRide.x * tRem * tRem * (b.lefty ? -1 : 1);
    final ex = outside * 0.09 + exLate + exRide + aimErr.x + _g(rnd) * gap * (Spec.bat ? Spec.sigEx(b.meet) : (0.02 + (100 - b.meet) * 0.0002) * noiseScale);
    // ── 横の向き（＋＝右翼側）とスイング円弧の幾何学・加速プロファイル ──
    final pullSign = b.lefty ? 1.0 : -1.0;
    final beta = pullSign * (b.pull * 8 + (-outside) * 10 + dt * 2200) + betaBias;
    final thetaPull = pullSign * beta;
    // 円弧半径 ~0.55m：垂直から傾くほど軌道が体側へ引かれ、芯が先端(+)側へズレる
    final arcEx = m.min(arcCap, arcK * 0.55 * (1.0 - m.cos(beta * deg)));
    // 早ければ先、遅ければ手元（詰まる）
    final exFull = ex + (dt >= 0 ? arcEx : -m.min(jamCap, jamK * -dt));
    // 人体のスイング加速：体前（+8°＋引っ張りポイント）で最大速度に達し、振り遅れ側は加速途中
    final thetaPeak = 8.0 + b.pull * 6.0;
    final dTheta = thetaPull - thetaPeak;
    final arcSpeed = dTheta < 0 ? m.cos(m.min(50.0, dTheta.abs() * 0.65) * deg) : m.cos(m.min(35.0, dTheta * 0.35) * deg);
    final im = Impact(vBat * arcSpeed, attack, beta, ey, exFull, b.bat.effectiveMass);
    // タイミングが大きくずれると、バットが打つ場所を通り過ぎている（早すぎ）／まだ来ていない（遅すぎ）
    final missT = ((dt.abs() - 0.025) / 0.03).clamp(0.0, 1.0);
    final missTiming = rnd.nextDouble() < missT, missBig = big > 0 && rnd.nextDouble() < bigWhiff * big;
    if (ey.abs() >= BatPhysics.reach || exFull > 0.17 || exFull < -0.42 || missTiming || missBig) {
      final log = missLog;
      if (log != null) {
        final why = ey.abs() >= BatPhysics.reach ? (ey > 0 ? '高さ（下を振る）' : '高さ（上を振る）') : (exFull > 0.17 ? '先に外れる' : (exFull < -0.42 ? '手元に外れる' : (missTiming ? (dt > 0 ? 'タイミング（早い）' : 'タイミング（遅い）') : '大きな変化')));
        final k = '${p.fastLike ? '直球系' : '変化球'}|${misread ? '見誤り' : '見極め'}|$why';
        log[k] = (log[k] ?? 0) + 1;
      }
      final miss = SwingOutcome(true, im, null, dt);
      onSwing?.call(b, p, misread, miss);
      return miss;
    }
    final meetCor = pure ? 1.0 : 1.0 + ((b.meet - 74) * 0.0020).clamp(-0.045, 0.055);
    final ball = BatPhysics.collide(im, p.vel, p.omega, backKeep: pure ? (1 - ((p.heavy - 60) + (p.stuff - 60) * heavyStuff) * heavyBack).clamp(0.5, 1.3) : 1.0, corBase: pure ? BatPhysics.cor0 * corScale : BatPhysics.cor0 * corScale * meetCor * (1 - (p.stuff - 74) * stuffCor).clamp(0.9, 1.06) * (1 - (p.sharp - 60) * sharpCor).clamp(0.96, 1.03) * (p.perceivedKmh > 0 ? (1 - (p.perceivedKmh - Velo.pivot) * veloCor).clamp(0.97, 1.03) : 1.0)); // 球威：押し込まれて打球が弱い
    final out = SwingOutcome(false, im, ball, dt);
    onSwing?.call(b, p, misread, out);
    return out;
  }
}
