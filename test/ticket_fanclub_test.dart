// ignore_for_file: avoid_print
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/engine/facility_engine.dart';
import 'package:npb_pennant_app/engine/finance_engine.dart';
import 'package:npb_pennant_app/models/finance.dart';
import 'package:npb_pennant_app/models/seat_area.dart';
import 'package:npb_pennant_app/widgets/seat_map.dart';

Map<String, int> day(TeamFinance f, {double wp = 0.5, bool weekend = false, String type = 'LEAGUE'}) => FinanceEngine.seats(f, winPct: wp, gamesBehind: 6, weekend: weekend, type: type);
int gate(TeamFinance f) => FinanceEngine.gameRevenue(f, day(f), 'LEAGUE')['入場料']!;
int net(TeamFinance f) {
  final r = FinanceEngine.gameRevenue(f, day(f), 'LEAGUE');
  return r.values.fold(0, (a, b) => a + b);
}

void main() {
  test('席種の割合は合計1。席は収容人数を超えない', () {
    expect(SeatArea.all.fold(0.0, (s, a) => s + a.share), closeTo(1, 1e-9));
    final f = TeamFinance(teamId: 'x', popularity: 100, fanMembers: 600000);
    final s = day(f, wp: 0.7, weekend: true, type: 'JS');
    for (final a in SeatArea.all) {
      expect(s[a.key]!, lessThanOrEqualTo((f.capacity * a.share).round()));
    }
  });

  test('観客は NPB の実績に合い、ファンの数で増減する', () {
    final hanshin = TeamFinance(teamId: 'x', fans: 4770000, fanMembers: 0), avg = TeamFinance(teamId: 'x', fanMembers: 0), few = TeamFinance(teamId: 'x', fans: 700000, fanMembers: 0);
    // 週末 45%・首位と5差以内が半分として平均する
    double year(TeamFinance f, double wp) {
      var s = 0.0;
      for (final (gb, g) in [(3.0, .5), (9.0, .5)]) {
        for (final (we, w) in [(true, .45), (false, .55)]) {
          s += FinanceEngine.total(FinanceEngine.seats(f, winPct: wp, gamesBehind: gb, weekend: we, type: 'LEAGUE')) * g * w;
        }
      }
      return s;
    }
    print('1試合平均 平均${year(avg, .5).round()} 阪神並み${year(hanshin, .5).round()} 少ない${year(few, .45).round()}');
    expect(year(avg, .5), closeTo(31675, 900));
    expect(year(hanshin, .5), closeTo(41644, 1600));
    final a = FinanceEngine.gameRevenue(hanshin, day(hanshin), 'LEAGUE'), b = FinanceEngine.gameRevenue(few, day(few), 'LEAGUE');
    expect(a['グッズ・飲食']!, greaterThan(b['グッズ・飲食']!));
    expect(FinanceEngine.fanTarget(hanshin), greaterThan(FinanceEngine.fanTarget(few)));
  });

  test('強い球団はファンが増え、弱い球団は減り、どこかで落ち着く', () {
    for (final (name, wp, rank, champ) in [('毎年日本一', .62, 1, true), ('毎年優勝', .60, 1, false), ('3位', .51, 3, false), ('毎年最下位', .40, 6, false)]) {
      final f = TeamFinance(teamId: 'x');
      final out = <int>[];
      for (var y = 0; y < 30; y++) {
        for (var m = 0; m < 7; m++) {
          f.growFans(FinanceEngine.monthlyFans(wp));
        }
        f.growFans(FinanceEngine.seasonFans(f, rank: rank, champion: champ));
        if ([0, 2, 4, 9, 29].contains(y)) out.add((f.fans / 10000).round());
      }
      print('$name 1・3・5・10・30年後 $out万人');
      if (wp >= .6) expect(out.first, greaterThan(190));
      if (wp < .45) expect(out.last, inInclusiveRange(40, 120));
    }
    final old = TeamFinance.fromJson({'teamId': 'x', 'popularity': 62});
    expect(old.popularity, 62);
  });

  test('他球団の自動の価格でも、観客が実績から大きくずれない', () {
    var n = 0, std = 0;
    for (var i = 0; i < 200; i++) {
      final f = TeamFinance(teamId: 'x', fanMembers: 100000);
      std += FinanceEngine.total(day(f));
      f.seatPrices = FinanceEngine.bestPrices(f, 55, Random(i));
      n += FinanceEngine.total(day(f));
    }
    print('自動の価格の観客 標準の${(n / std).toStringAsFixed(3)}倍');
    expect(n / std, inInclusiveRange(0.95, 1.05));
  });

  test('値上げすると客が減り、施設で原価が下がる', () {
    final f = TeamFinance(teamId: 'x', fanMembers: 0);
    final before = day(f)['a']!;
    f.seatPrices['a'] = 7000;
    expect(day(f)['a']!, lessThan(before));
    final n0 = net(f);
    f.facilities['stadium'] = 5;
    expect(net(f), greaterThan(n0));
    final fc = FacilityEngine.byKey('stadium');
    for (final pop in [40, 50, 60, 75]) {
      final out = <String>[];
      for (var lv = 1; lv <= 5; lv++) {
        final g = TeamFinance(teamId: 'x', popularity: pop);
        g.fanMembers = FinanceEngine.fanTarget(g);
        final base = net(g) * 71 + FinanceEngine.fanMonthly(g).$1 * 12 - FinanceEngine.fanMonthly(g).$2 * 12;
        g.facilities['stadium'] = lv;
        final gain = net(g) * 71 + FinanceEngine.fanMonthly(g).$1 * 12 - FinanceEngine.fanMonthly(g).$2 * 12 - base;
        out.add('Lv$lv +${(gain / 10000).toStringAsFixed(1)}億−${((fc.costs[lv - 1] + fc.upkeepPerLevel * lv) / 10000).toStringAsFixed(1)}億');
      }
      print('人気$pop $out');
    }
  });

  test('ファンクラブ', () {
    for (final pop in [40, 50, 60, 75]) {
      for (final perk in [0, 1, 2]) {
        final o = <String>[];
        for (final fee in [1000, 2000, 3000, 4000, 5000, 7000, 10000]) {
          final f = TeamFinance(teamId: 'x', popularity: pop, fanFee: fee, fanPerk: perk);
          f.fanMembers = FinanceEngine.fanTarget(f);
          final (i, c) = FinanceEngine.fanMonthly(f);
          final g0 = net(TeamFinance(teamId: 'x', popularity: pop, fanMembers: 0));
          o.add('$fee円:${f.fanMembers ~/ 1000}千人 会費${((i - c) * 12 / 10000).toStringAsFixed(1)} 計${((i - c) * 12 / 10000 + (net(f) - g0) * 71 / 10000).toStringAsFixed(1)}億');
        }
        print('人気$pop ${FinanceEngine.fanPerks[perk]} $o');
      }
    }
    final f = TeamFinance(teamId: 'x');
    final n = FinanceEngine.fanTarget(f);
    f.fanFee = 8000;
    expect(FinanceEngine.fanTarget(f), lessThan(n));
  });

  test('以前のセーブ（全席同じ価格）を読める・保存して戻せる', () {
    final f = TeamFinance.fromJson({'teamId': 'x', 'ticketPrice': 5000});
    expect(f.seatPrices['a'], 5800);
    expect(f.fanMembers, -1);
    f.seatPrices['b'] = 4100;
    f.fanMembers = 123;
    final g = TeamFinance.fromJson(f.toJson());
    expect(g.seatPrices, f.seatPrices);
    expect(g.fanMembers, 123);
    for (final v in FinanceEngine.bestPrices(f, 80, Random(1)).entries) {
      final a = SeatArea.byKey(v.key);
      expect(v.value, inInclusiveRange(a.minPrice, a.maxPrice));
    }
  });

  testWidgets('席の図は、押した席を選べる', (t) async {
    for (final w in [320.0, 460.0]) {
      String? sel;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: w, child: SeatMap(prices: SeatArea.scaled(1), selected: 'a', onSelect: (k) => sel = k))))));
      final o = t.getTopLeft(find.byType(CustomPaint).last);
      final size = t.getSize(find.byType(CustomPaint).last);
      await t.tapAt(o + Offset(size.width / 2, size.width / 2 * .92 * (.8 + .63)));
      expect(sel, 'net');
      await t.tapAt(o + Offset(size.width / 2, size.width / 2 * .92 * (.8 + .9)));
      expect(sel, 'upper');
    }
  });
}
