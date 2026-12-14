import 'dart:math';
import 'facility_engine.dart';
import '../models/finance.dart';
import '../models/player.dart';
import '../models/seat_area.dart';
import '../models/team.dart';

/// 球団経営の計算（単位：万円）
///  目安：平均的な球団は 収入 約130億（入場料95・グッズ飲食（原価を引いて）15・放映権14・スポンサー5〜15・ファンクラブ3）、
///  支出 約130億（年俸30＋コーチ3＋運営費約100）で、ほぼ収支が釣り合う
class FinanceEngine {
  static const operatingPerMonth = 88000; // 運営費（年105億。試合のある月が重く、オフは軽い）
  static const capacity = 50000;          // 球場の収容人数（ver1.0 は12球団とも同じ球場）
  static const initialFunds = 1500000;    // 初期の資金（150億円）。自球団は開始時に50億〜200億円から選べる
  static const _demandBase = 41000;       // 観客の需要の基準（平均のファンの数の球団で、1試合平均が NPB の 31,675人（2026年）になるように）
  static const goodsPerFan = 2000;        // 観客1人あたりのグッズ・飲食の売上（円）。原価（FacilityEngine.costRate、標準65%）を引くと 700円
  static const maxSponsors = 6;

  static double _g(Random r) {
    final u1 = 1.0 - r.nextDouble();
    final u2 = r.nextDouble();
    return sqrt(-2.0 * log(u1)) * cos(2.0 * pi * u2);
  }

  /// 球団ごとの初期値（人気はばらつかせる。球場と資金は全球団同じ）
  static TeamFinance create(Team t, Random r, {required bool cpu}) => TeamFinance(
        teamId: t.id,
        capacity: capacity,
        popularity: (49 + _g(r) * 9).round().clamp(27, 77),
        funds: initialFunds,
        autoManage: cpu,
        ownerSat: 60,
      );

  // ───────── 観客と1試合の収入 ─────────

  /// 価格による需要の変化：標準の価格より高いほど客が減る（席種ごと）。
  ///  満席にならない席では、標準の価格のとき、入場料と飲食・グッズの利益（1人 700円）の合計が最も大きくなる
  static double elasticity(SeatArea a, int price) => exp(-(price - a.base) / (a.base + 700.0));

  static final double _appealSum = SeatArea.all.fold(0.0, (s, a) => s + a.share * a.appeal);

  /// ファンの数による観客の増減：平均の球団で 1。NPB の実績（阪神 477万人・4万1644人、平均 185万人・3万1675人）から、ファンが2倍で約 1.23 倍
  static double fanDemand(TeamFinance f) => pow(f.fans / TeamFinance.avgFans, 0.3).toDouble();

  /// 1試合の席種ごとの観客数。満席であふれた客の半分は、空いているほかの席へ回る
  static Map<String, int> seats(TeamFinance f, {required double winPct, required double gamesBehind, required bool weekend, required String type, Map<String, int>? prices, Random? r}) {
    final pr = prices ?? f.seatPrices;
    var demand = _demandBase * (0.70 * fanDemand(f) + 0.30 * (winPct - 0.5) + (gamesBehind <= 5 ? 0.05 : 0) + (weekend ? 0.08 : 0));
    demand *= 1 + fanBoost(f.fanMembers);
    if (type == 'OPEN') demand *= 0.55;
    if (type == 'CS' || type == 'JS') demand *= 1.3;
    if (r != null) demand *= 0.94 + r.nextDouble() * 0.12;
    final cap = {for (final a in SeatArea.all) a.key: f.capacity * a.share};
    final out = <String, double>{};
    var over = 0.0;
    for (final a in SeatArea.all) {
      final want = demand * a.share * a.appeal / _appealSum * elasticity(a, pr[a.key] ?? a.base);
      out[a.key] = min(want, cap[a.key]!);
      over += want - out[a.key]!;
    }
    // あふれた客は、標準より割高でない席ほど選ばれやすい
    if (over > 0) {
      final w = {for (final a in SeatArea.all) a.key: (cap[a.key]! - out[a.key]!) * elasticity(a, pr[a.key] ?? a.base)};
      final sum = w.values.fold(0.0, (x, y) => x + y);
      if (sum > 0) {
        for (final k in out.keys.toList()) {
          out[k] = min(cap[k]!, out[k]! + over * 0.5 * w[k]! / sum);
        }
      }
    }
    return {for (final e in out.entries) e.key: e.value.round()};
  }

  static int total(Map<String, int> seats) => seats.values.fold(0, (a, b) => a + b);

  /// 1試合の収入（入場料・グッズ・放映権）と、飲食・グッズの原価（マイナス）。ポストシーズンは単価・放映権が高い
  static Map<String, int> gameRevenue(TeamFinance f, Map<String, int> seats, String type, {double goodsMult = 1.0}) {
    final post = type == 'CS' || type == 'JS';
    final open = type == 'OPEN';
    final k = post ? 1.5 : (open ? 0.6 : 1.0);
    final gate = SeatArea.all.fold(0.0, (s, a) => s + (seats[a.key] ?? 0) * (f.seatPrices[a.key] ?? a.base) * k);
    final sales = total(seats) * goodsPerFan * goodsMult / 10000;
    return {
      '入場料': (gate / 10000).round(),
      'グッズ・飲食': sales.round(),
      '飲食・グッズの原価': -(sales * FacilityEngine.costRate(f.fac('stadium'))).round(),
      '放映権': ((open ? 300 : 1500) * (0.6 + f.popularity / 100) * (post ? 3 : 1)).round(),
    };
  }

  /// 収入が最も大きくなる席種ごとの価格（手腕が低いほど外れる）
  static Map<String, int> bestPrices(TeamFinance f, int skill, Random r) {
    final net = goodsPerFan * (1 - FacilityEngine.costRate(f.fac('stadium')));
    final demand = _demandBase * 0.70 * fanDemand(f) * (1 + fanBoost(f.fanMembers));
    return {
      for (final a in SeatArea.all)
        a.key: () {
          var best = a.base, bestRev = 0.0;
          for (var p = a.minPrice; p <= a.maxPrice; p += 100) {
            final n = min(f.capacity * a.share, demand * a.share * a.appeal / _appealSum * elasticity(a, p));
            final rev = n * (p + net);
            if (rev > bestRev) {
              bestRev = rev;
              best = p;
            }
          }
          final err = (100 - skill) / 100 * 0.22 * a.base * _g(r);
          return (((best + err) / 100).round() * 100).clamp(a.minPrice, a.maxPrice);
        }(),
    };
  }

  // ───────── ファンクラブ ─────────

  static const fanPerks = ['控えめ', '標準', '充実'];
  static const _perkCost = [800, 1800, 3000]; // 会員1人の1年の特典の費用（円）
  static const _perkJoin = [0.75, 1.0, 1.25]; // 入りたい人の数
  static const perkFans = [-0.015, 0.0, 0.015]; // 1年のファンの増減
  static const minFanFee = 1000, maxFanFee = 10000;

  /// 会員が多いほど観客が増える（10万人ごとに +1%、最大 +6%）
  static double fanBoost(int members) => (members / 10000000).clamp(0.0, 0.06);

  /// 会員数の落ち着く先：ファンの数に比例し、勝率が高いほど多く、会費が高いほど減り、特典が良いほど増える（平均の球団・会費4000円・標準で約10万人）
  static int fanTarget(TeamFinance f, {double winPct = 0.5}) =>
      (100000 * f.fans / TeamFinance.avgFans * (1 + (winPct - 0.5)) * exp(-(f.fanFee - 4000) / 2500) * _perkJoin[f.fanPerk]).round().clamp(1000, 600000);

  /// 会員1人の1年の特典の費用（円）
  static double perkCost(TeamFinance f) => _perkCost[f.fanPerk] * FacilityEngine.makeCost(f.fac('stadium'));

  /// 1か月ぶんの会費の収入と、特典の費用（万円）
  static (int, int) fanMonthly(TeamFinance f) => ((f.fanMembers * f.fanFee / 12 / 10000).round(), (f.fanMembers * perkCost(f) / 12 / 10000).round());

  // ───────── スポンサー ─────────

  static const _local = ['北斗製菓', '青葉信用金庫', '港町運輸', '白峰酒造', '桜丘ハウジング', '旭電設', '若竹不動産', '清流ガス', '光陽印刷', '富岳食品', '湖南交通', '鳴門水産', '飛鳥建設', '明星ベーカリー',
    '山吹商店街振興会', '波止場食堂', '松葉運送', '野辺山牧場', '川端造園', '石畳珈琲', '鶴見歯科クリニック', '霧ヶ峰温泉旅館', '白樺ベーカリー', '小町呉服店', '岬観光バス', '杉並ミシン'];
  static const _middle = ['双葉精工', 'みなと物流', '青嵐システム', '銀杏ハウス', '若葉ドラッグ', '北辰建機', '翠嶺リゾート', '丸十ストア', 'ひかり家電', '桜井ゴム工業',
    '千歳製粉', '朝日ヶ丘乳業', '瀬戸内ケミカル', '三笠オート', 'はるか旅行', '曙ゼミナール', '琥珀ビール', '凪ホテルズ'];
  static const _big = ['ネクスト通信', 'グローバル自動車', 'ユニオン銀行', 'サンライズ飲料', 'アーク電機', 'スカイ航空', 'メトロ百貨店', 'ニューウェーブ保険',
    '大和重工', '帝都ホールディングス', 'コスモス化学', '銀河電子', '日昇製薬', 'パシフィック海運', 'オリオン食品', '東亜商事'];

  /// 候補の数（大企業・中企業・地方企業）
  static const offerCounts = {'大企業': 8, '中企業': 14, '地方企業': 18};

  /// その年のスポンサー候補（地元企業・大企業。条件つきの契約もある）
  /// スポンサーの候補（大企業・中企業・地方企業。同じ会社は1年に1社ずつ）。counts を省くと offerCounts
  ///  大企業：年2億〜5億・人気45〜69以上　中企業：年1億〜2億・人気25〜49以上　地方企業：年3000万〜1億・条件なし
  static List<Sponsor> offers(int year, Random r, {Map<String, int>? counts}) {
    final out = <Sponsor>[];
    var i = 0;
    for (final e in (counts ?? offerCounts).entries) {
      final names = [...switch (e.key) { '大企業' => _big, '中企業' => _middle, _ => _local }]..shuffle(r);
      for (var k = 0; k < e.value && k < names.length; k++) {
        final amount = switch (e.key) { '大企業' => 20000 + r.nextInt(31) * 1000, '中企業' => 10000 + r.nextInt(11) * 1000, _ => 3000 + r.nextInt(8) * 1000 };
        final cond = ['なし', 'なし', 'Aクラス', '優勝', '観客動員'][r.nextInt(5)];
        out.add(Sponsor(
          id: 'S${year}_${i++}',
          name: names[k],
          big: e.key == '大企業',
          tier: e.key,
          amount: cond == 'なし' ? amount : (amount * 0.7).round(),
          condition: cond,
          bonus: cond == 'なし' ? 0 : (amount * (cond == '優勝' ? 1.2 : 0.6)).round(),
          minPopularity: switch (e.key) { '大企業' => 45 + r.nextInt(25), '中企業' => 25 + r.nextInt(25), _ => 0 },
          years: 1 + r.nextInt(3),
        ));
      }
    }
    return out;
  }

  /// 更新の額：人気で増減（人気50で同じ、高いほど上がる。×0.85〜×1.25）
  static int renewAmount(Sponsor s, int popularity) => ((s.amount * (0.85 + popularity / 250).clamp(0.85, 1.25)) / 100).round() * 100;

  /// スポンサーのボーナスの条件を満たしたか
  static bool conditionMet(Sponsor s, {required int rank, required int avgAttendance}) => switch (s.condition) {
        'Aクラス' => rank <= 3,
        '優勝' => rank == 1,
        '観客動員' => avgAttendance >= 30000,
        _ => false,
      };

  // ───────── コンサルタント ─────────

  static const _cLast = ['神崎', '早瀬', '柏木', '真田', '藤堂', '水島', '芹沢', '東條', '久我', '朝倉', '一ノ瀬', '桐生'];
  static const _cFirst = ['誠一', '彩香', '恭平', '真理子', '達郎', '玲奈', '修司', '沙織', '健吾', '美和'];

  static List<Consultant> consultants(int year, Random r, {int count = 8}) => [
        for (var i = 0; i < count; i++)
          () {
            final skill = (55 + _g(r) * 15).round().clamp(20, 95);
            return Consultant(
              id: 'K${year}_$i',
              name: '${_cLast[r.nextInt(_cLast.length)]} ${_cFirst[r.nextInt(_cFirst.length)]}',
              skill: skill,
              salary: ((800 + skill * 45 + r.nextInt(800)) / 10).round() * 10,
            );
          }(),
      ];

  /// コンサルタントの手腕による収入の効率（0.92〜1.08）
  static double efficiency(int skill) => 0.92 + skill * 0.0016;

  // ───────── グッズ ─────────

  /// 選手グッズの人気の目安（能力・今季の成績・年齢）
  static double playerAppeal(Player p) {
    final s = p.seasonStats;
    var a = 0.5 + (p.ovr - 60) / 25;
    a += p.isPitcher ? s.wins / 25 + s.saves / 60 : s.homeRuns / 40 + s.hits / 300;
    if (p.age <= 24) a += 0.15;
    return a.clamp(0.3, 2.2);
  }

  /// 企画の標準の費用（万円）。売上はこの額から決まり、実際の費用は施設で下がる
  static int planCost(String kind) => switch (kind) { '選手グッズ' => 2000, '記念グッズ' => 3000, _ => 5000 };

  /// 企画の費用と、売れ行き（隠し。当たり外れあり）
  static (int, double) planGoods(String kind, double base, TeamFinance f, Random r) {
    final cost = (planCost(kind) * FacilityEngine.makeCost(f.fac('stadium'))).round();
    final luck = exp(_g(r) * 0.45); // 当たり外れ
    final appeal = (base * (0.7 + f.popularity / 160) * luck).clamp(0.2, 3.0);
    return (cost, appeal);
  }

  /// 企画の売上（標準の費用×売れ行き×1.6）
  static int goodsRevenue(GoodsProject g) => (planCost(g.kind) * g.appeal * 1.6).round();

  // ───────── ファンの数・オーナー ─────────

  /// シーズン中の1か月のファンの増減：勝率6割で +1.2%、4割で −1.2%
  static double monthlyFans(double winPct) => 0.12 * (winPct - 0.5);

  /// シーズン終了時のファンの増減：順位（1位 +6%〜6位 −6%）・日本一 +5%。離れた分の15%だけ平均へ戻る（同じ順位が続いても、どこかで落ち着く）
  static double seasonFans(TeamFinance f, {required int rank, required bool champion}) =>
      const [0.06, 0.03, 0.01, -0.01, -0.03, -0.06][(rank - 1).clamp(0, 5)] + (champion ? 0.05 : 0) - 0.15 * log(f.fans / TeamFinance.avgFans);

  /// 期待される順位（年俸総額のリーグ内順位から。2〜5位の間）
  static double expectedRank(int payrollRank, int teams) => (teams + 1) / 2 + (payrollRank - (teams + 1) / 2) * 0.6;

  /// シーズン終了時のオーナーの評価（0〜100）と理由
  static (int, List<String>) ownerEval({
    required int rank,
    required double expected,
    required bool pennant,
    required bool champion,
    required bool cs,
    required int? prevRank,
    required int profit,
    required int avgAtt,
    required int prevAtt,
    required int sponsors,
  }) {
    final notes = <String>[];
    var v = 50.0;
    final diff = expected - rank;
    v += diff * 8;
    notes.add('順位 $rank位（期待 ${expected.toStringAsFixed(1)}位）：${diff >= 0 ? '+' : ''}${(diff * 8).round()}');
    if (champion) {
      v += 20;
      notes.add('日本一：+20');
    } else if (pennant) {
      v += 12;
      notes.add('リーグ優勝：+12');
    } else if (cs) {
      v += 4;
      notes.add('CS 進出：+4');
    }
    if (prevRank != null && prevRank != rank) {
      final d = (prevRank - rank) * 3;
      v += d;
      notes.add('前年からの順位の変化：${d >= 0 ? '+' : ''}$d');
    }
    final pf = (profit / 100000 * 5).clamp(-15.0, 15.0); // 10億円で5点
    v += pf;
    notes.add('収支 ${profit >= 0 ? '+' : ''}${(profit / 10000).toStringAsFixed(1)}億円：${pf >= 0 ? '+' : ''}${pf.round()}');
    if (prevAtt > 0) {
      final a = ((avgAtt - prevAtt) / 1000).clamp(-6.0, 6.0);
      v += a;
      notes.add('観客動員（1試合 $avgAtt人、前年 $prevAtt人）：${a >= 0 ? '+' : ''}${a.round()}');
    }
    final sp = (sponsors - 3) * 1.5;
    v += sp;
    notes.add('スポンサー $sponsors社：${sp >= 0 ? '+' : ''}${sp.round()}');
    return (v.round().clamp(0, 100), notes);
  }
}
