import 'dart:math';
import '../models/player.dart';
import 'matchup_book.dart';
import 'pitch_catalog.dart';

/// 打者の詳しい成績：項目ごとに [打数, 安打, 本塁打, 三振] を PlayerStats.spl に積み上げる（1軍の公式戦）。
///  コース   c1〜c25：5×5のマス（打者から見て左上から。左＝内角、上＝高め。7〜9・12〜14・17〜19がストライクゾーン）
///  打球方向 d0〜d4 ：フェアゾーンを5等分（左・左中・中・右中・右）。前に飛んだ打球だけ
///  球種     t…     ：ストレート・速球系（ツーシームなど）・スライダー系・カーブ系・フォーク系・シンカー系
///  球速     v…     ：〜129・130〜139・140〜144・145〜149・150〜154・155〜
///  投手の被打率は、同じ項目の頭に p を付けて投手の成績に積み上げる（pc13・pt…など。コースは打者から見た向き）
class BattingSplits {
  static const dirNames = ['左', '左中', '中', '右中', '右'];
  static const typeNames = ['ストレート', '速球系', 'スライダー系', 'カーブ系', 'フォーク系', 'シンカー系'];
  static const speedNames = ['〜129', '130〜139', '140〜144', '145〜149', '150〜154', '155〜'];
  static const zoneCells = {7, 8, 9, 12, 13, 14, 17, 18, 19};

  // ── 得意・苦手：ストライクゾーン9マス × 球種6 × 球速帯6 ──
  //  打者ごとに（IDから決まり、ずっと変わらない）得意と苦手が必ず両方あり、投球の割合で重みを付けた平均は 0。
  //  効きは「ミート・パワーの何％か」で、いちばん強いところでも aptMeet・aptPower まで（能力の高い打者は苦手でも強い）
  static double aptMeet = 0.09, aptPower = 0.07;
  static const _cellW = [.09, .08, .12, .10, .11, .14, .10, .10, .16]; // 投球の割合の目安（内→外を上の段から）
  static const _typeW = [.38, .12, .20, .10, .10, .10];
  static const _speedW = [.12, .22, .16, .20, .17, .13];
  static const cellNames = ['内角高め', '真ん中高め', '外角高め', '内角', '真ん中', '外角', '内角低め', '真ん中低め', '外角低め'];
  static final Map<String, BatterApt> _aptCache = {};

  static int _stableHash(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h = ((h ^ c) * 31) & 0x3fffffff; // スマホでも Web でも同じ値になる
    }
    return h;
  }

  static BatterApt aptOf(Player b) {
    final c = _aptCache[b.id];
    if (c != null) return c;
    if (_aptCache.length > 4000) _aptCache.clear();
    return _aptCache[b.id] = _makeApt(b.id);
  }

  static BatterApt _makeApt(String id) {
    final r = Random(_stableHash(id) ^ 0x4b7);
    double g() => (sqrt(-2 * log(1 - r.nextDouble())) * cos(2 * pi * r.nextDouble())).clamp(-2.0, 2.0);
    double mean(List<double> v, List<double> w) {
      var a = 0.0, t = 0.0;
      for (var i = 0; i < v.length; i++) {
        a += v[i] * w[i];
        t += w[i];
      }
      return a / t;
    }

    List<double> zero(List<double> v, List<double> w) {
      final m = mean(v, w);
      return [for (final x in v) x - m];
    }

    // コース：内外・高低の傾向 ＋ マスごとのむら
    final h = g() * 0.30, v = g() * 0.30;
    final cells = zero([for (var i = 0; i < 9; i++) h * (1 - i % 3) + v * (1 - i ~/ 3) + g() * 0.20], _cellW);
    // 球種・球速帯（速い球に強い／弱いの傾き ＋ むら）
    final types = zero([for (var i = 0; i < 6; i++) g() * 0.28], _typeW);
    final slope = g() * 0.13;
    final speeds = zero([for (var i = 0; i < 6; i++) slope * (i - 2.5) + g() * 0.12], _speedW);
    // 組み合わせ（「内角のストレート」「外角低めの遅い球」など）：行・列それぞれの平均を 0 にする
    List<List<double>> cross(List<double> w) {
      final m = [for (var i = 0; i < 9; i++) zero([for (var k = 0; k < 6; k++) g() * 0.20], w)];
      for (var k = 0; k < 6; k++) {
        final cm = mean([for (var i = 0; i < 9; i++) m[i][k]], _cellW);
        for (var i = 0; i < 9; i++) {
          m[i][k] -= cm;
        }
      }
      return m;
    }

    return BatterApt(cells, types, speeds, cross(_typeW), cross(_speedW));
  }

  /// ストライクゾーンの9マス（0＝内角高め … 8＝外角低め）。ボール球はいちばん近いマス
  static int cell9(double x, double z, String bats) {
    final u = x * (bats == 'L' ? -1 : 1);
    return (z > 1 / 3 ? 0 : (z >= -1 / 3 ? 1 : 2)) * 3 + (u > 1 / 3 ? 0 : (u >= -1 / 3 ? 1 : 2));
  }

  /// この打者が、このコース・球種・球速をどれだけ得意か（−1〜+1）。bats は 'L'／'R'（この打席の向き）
  static double aptitude(Player b, double x, double z, String bats, String pitchName, double speed) {
    final t = type(pitchName);
    return aptOf(b).at(cell9(x, z, bats), t == null ? null : typeNames.indexOf(t), speedBand(speed));
  }

  /// 傾向の短い表示（例: '得意: 内角高め・ストレート・150〜154km / 苦手: …'）
  static String aptSummary(Player b) {
    final a = aptOf(b);
    int best(List<double> v, int sign) {
      var k = 0;
      for (var i = 1; i < v.length; i++) {
        if (v[i] * sign > v[k] * sign) k = i;
      }
      return k;
    }

    String side(int s) => '${cellNames[best(a.cells, s)]}・${typeNames[best(a.types, s)]}・${speedNames[best(a.speeds, s)]}km';
    return '得意: ${side(1)} / 苦手: ${side(-1)}';
  }

  /// コースのマス（1〜25）。x は投球のゾーン座標（±1 がゾーン端）。右打者は +x が内角（シミュレーターと同じ向き）
  static int cell(double x, double z, String bats) {
    final u = x * (bats == 'L' ? -1 : 1);
    int band(double v) => v > 1 ? 0 : (v > 1 / 3 ? 1 : (v >= -1 / 3 ? 2 : (v >= -1 ? 3 : 4)));
    return band(z) * 5 + band(u) + 1;
  }

  /// 打球方向（0＝左〜4＝右）。落下地点（+x が右翼側、+y が中堅方向）から
  static int dir(double landX, double landY) {
    final a = (atan2(landX, max(0.1, landY)) * 180 / pi).clamp(-45.0, 44.99);
    return ((a + 45) / 18).floor().clamp(0, 4);
  }

  static String? type(String pitchName) {
    if (pitchName == 'ストレート') return 'ストレート';
    final g = PitchCatalog.groupOf(pitchName);
    if (g.isEmpty) return null;
    return g == 'ストレート系' ? '速球系' : g;
  }

  static int speedBand(double kmh) => kmh < 130 ? 0 : (kmh < 140 ? 1 : (kmh < 145 ? 2 : (kmh < 150 ? 3 : (kmh < 155 ? 4 : 5))));

  /// 1打席分を足す（打数のある打席だけ。四死球・犠打は数えない）
  static void add(PlayerStats st, VsLine r, {required double x, required double z, required String bats, required String pitchName, required double speed, double? landX, double? landY, String prefix = ''}) {
    if (r.ab == 0) return;
    void inc(String k) {
      final v = st.spl.putIfAbsent('$prefix$k', () => [0, 0, 0, 0]);
      v[0] += 1;
      v[1] += r.h;
      v[2] += r.hr;
      v[3] += r.so;
    }

    inc('c${cell(x, z, bats)}');
    final t = type(pitchName);
    if (t != null) {
      inc('t$t');
      inc('v${speedBand(speed)}');
    }
    if (r.so == 0 && landX != null && landY != null) inc('d${dir(landX, landY)}');
  }

  /// 表のセル：「.275(40-11) HR 1 K 3」（打数-安打）。打球方向は三振がないので K を出さない
  static String text(List<int>? v, {bool k = true, String sep = ' '}) {
    if (v == null || v[0] == 0) return '-';
    final avg = (v[1] / v[0]).toStringAsFixed(3).replaceFirst(RegExp(r'^0'), '');
    return '$avg(${v[0]}-${v[1]})${sep}HR ${v[2]}${k ? ' K ${v[3]}' : ''}';
  }
}

/// 打者1人の得意・苦手（BattingSplits.aptOf）。cells[マス]・types[球種]・speeds[球速帯] と、マスとの組み合わせ
class BatterApt {
  final List<double> cells, types, speeds;
  final List<List<double>> cellType, cellSpeed;
  const BatterApt(this.cells, this.types, this.speeds, this.cellType, this.cellSpeed);

  /// 球種・球速帯を指定しない（null）ときは、その分を含めない
  double at(int cell, int? type, int? speed) =>
      (cells[cell] + (type == null ? 0 : types[type] + cellType[cell][type]) + (speed == null ? 0 : speeds[speed] + cellSpeed[cell][speed])).clamp(-1.0, 1.0);
}
