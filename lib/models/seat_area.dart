/// 球場の席種（チケットの値段を席種ごとに決める）
class SeatArea {
  final String key;
  final String name;
  final String short; // 図の中に書く名前
  final double share; // 収容人数に占める割合
  final int base; // 標準の価格（円）
  final double appeal; // 標準の価格のときの人気（満席になりやすさ）。平均が1になるように使う
  final int color;
  const SeatArea(this.key, this.name, this.short, this.share, this.base, this.appeal, this.color);

  int get minPrice => (base * 0.5 / 100).ceil() * 100;
  int get maxPrice => base * 2;

  /// 良い席から順に（満席であふれた客は、空いているほかの席へ回る）
  static const all = [
    SeatArea('net', 'バックネット裏', 'ネット裏', 0.05, 10000, 1.15, 0xFF7C2D52),
    SeatArea('s', '内野S席', '内野S', 0.15, 6000, 1.10, 0xFFC2410C),
    SeatArea('a', '内野A席', '内野A', 0.18, 4600, 1.05, 0xFFBE185D),
    SeatArea('b', '内野B席', '内野B', 0.16, 3500, 0.95, 0xFF0F766E),
    SeatArea('upper', '2階席', '2階席', 0.28, 2500, 0.85, 0xFF1D4ED8),
    SeatArea('right', '外野席（ホーム応援）', 'ホーム側', 0.10, 2200, 1.30, 0xFFB45309),
    SeatArea('left', '外野席（ビジター応援）', 'ビジター側', 0.08, 2000, 1.00, 0xFF475569),
  ];

  static SeatArea byKey(String k) => all.firstWhere((a) => a.key == k);

  /// 席種ごとの価格を、席の数で重みづけした平均（円）
  static int average(Map<String, int> prices) => all.fold(0.0, (s, a) => s + a.share * (prices[a.key] ?? a.base)).round();

  /// 平均が avg になるように、標準の価格をまとめて上げ下げした価格（以前のセーブの平均チケット価格から作る）
  static Map<String, int> scaled(num factor) => {for (final a in all) a.key: (a.base * factor / 100).round().clamp(a.minPrice ~/ 100, a.maxPrice ~/ 100) * 100};
}
