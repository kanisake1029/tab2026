/// 改修2：球団施設・テクノロジー投資（4部門・Lv.0〜5）と、本拠地球場の改修（テラス・高いフェンス・芝）
///  金額の単位は万円（10000＝1億円）
class Facility {
  final String key;
  final String name;
  final String effect;
  final List<int> costs; // Lv1〜5 にするための費用
  final int upkeepPerLevel; // 1 Lv あたりの年間の維持費
  const Facility(this.key, this.name, this.effect, this.costs, this.upkeepPerLevel);
}

class FacilityEngine {
  static const maxLevel = 5;

  static const all = [
    Facility('bio', 'バイオメカニクス解析ラボ', '練習・試合の経験値：投手の球威・制球・変化球のキレ、打者のミート・パワーが増える。効くのはリーグ平均の Lv との差（平均より 1 Lv 高いごとに約 +5%、低いと減る）', [50000, 100000, 150000, 200000, 250000], 4000),
    Facility('medical', 'メディカル＆リカバリーセンター', '毎日の体力の回復 +4%/Lv、怪我の起こりやすさ −6%/Lv、治るまでの日数 −5%/Lv（最大−25%）', [50000, 100000, 150000, 200000, 250000], 4000),
    Facility('scout', 'スカウト情報網＆データ分析室', 'ドラフト・外国人候補の隠れた素質（才能・向上心・環境適応力）の見立ての幅が Lv ごとに狭まる（スカウト眼力 +10/Lv）', [30000, 60000, 90000, 120000, 150000], 2500),
    Facility('stadium', '飲食・グッズの厨房と物流センター', '球場の飲食・グッズの原価率を 5 ポイント/Lv 下げる（65% → 最大 40%）。グッズ企画とファンクラブの記念品の費用も同じ割合で下がる', [10000, 22000, 38000, 60000, 90000], 5000),
  ];

  static Facility byKey(String k) => all.firstWhere((f) => f.key == k);

  /// 次の Lv にする費用（最大なら null）
  static int? nextCost(String key, int level) {
    final f = byKey(key);
    return level >= maxLevel ? null : f.costs[level];
  }

  /// 年間の維持費の合計
  static int upkeep(Map<String, int> lv) => all.fold(0, (s, f) => s + (lv[f.key] ?? 0) * f.upkeepPerLevel);

  // ───── 効果 ─────
  /// 12球団のラボの Lv の平均（AppState._syncFacilities で入れる）
  static double leagueBio = 0;

  /// 練習・試合の経験値の倍率（ラボの対象の能力だけ）。リーグ平均の球団を 1.0 とする：全球団が Lv5 なら全員 1.0 で、リーグ全体の能力は上がらない
  static double labMult(int lv, String statKey) {
    const keys = {'pitchPower', 'control', 'contactLeft', 'contactRight', 'power'};
    if (keys.contains(statKey) || (statKey.startsWith('pitch:') && statKey.endsWith(':sharpness'))) return labEffect(lv);
    return 1.0;
  }

  static double labEffect(int lv) => (1 + 0.05 * lv) / (1 + 0.05 * leagueBio);

  /// 年度替わりの老朽化：すべての施設が 1 Lv 下がる（0 より下にはならない）。下がった施設のキーを返す
  static List<String> decay(Map<String, int> lv) {
    final down = [for (final f in all) if ((lv[f.key] ?? 0) > 0) f.key];
    for (final k in down) {
      lv[k] = lv[k]! - 1;
    }
    return down;
  }

  /// スカウトの眼力の上乗せ
  static int scoutBonus(int lv) => 10 * lv;

  /// 球場の飲食・グッズの原価率
  static double costRate(int stadiumLv) => 0.65 - 0.05 * stadiumLv;

  /// グッズ企画・ファンクラブの記念品の費用の倍率（原価率と同じ割合で下がる）
  static double makeCost(int stadiumLv) => costRate(stadiumLv) / costRate(0);

  // ───── 球場の改修（オフ 11〜2月に 1 回）─────
  /// 改修の種類：(キー, 名前, 費用, 説明)
  static const parkWorks = [
    ('terrace', 'ホームランテラス', 150000, '左中間・右中間のフェンスを最大 3m 前へ出し、フェンスを 2.5m に下げる（本塁打が出やすい）。もう一度選ぶと撤去'),
    ('wall', '高層フェンス（モンスターウォール）', 120000, 'フェンスを 1.5m 高くする（本塁打が出にくい）。もう一度選ぶと元の高さへ'),
    ('turf', '芝の張り替え', 200000, '天然芝 ⇄ 人工芝。人工芝はよく跳ねて打球が速く（ゴロが抜けやすい）、天然芝は打球が死にやすい'),
  ];

  static int parkCost(String key, {bool removing = false}) {
    final c = parkWorks.firstWhere((w) => w.$1 == key).$3;
    return removing ? (c * 0.6).round() : c; // 撤去は少し安い
  }
}
