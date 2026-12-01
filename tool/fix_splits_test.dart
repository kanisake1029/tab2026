// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
// コース・球種・球速ごとの成績（PlayerStats.spl）の内訳を、新しい打撃バランスと各打者の得意・苦手に合わせて付け直す（セーブのコピーに対して1回だけ）。
//  - 1人・1年ごとに、打数の内訳と、安打・本塁打・三振の合計は変えない（どのコース・球種・球速で打ったかの割り振りだけ直す）
//  - 打者：新しい基準の率 × 得意・苦手。投手：新しい基準の率 × その投手の今までの得手不得手（半分に縮める）
//  - 打球方向（d・pd）・試合・1球ごとの記録・ほかの成績には触らない
//  IN＝元のセーブ、OUT＝書き出す先、BASE＝基準の率の JSON（tool/balance/zz_era_test.dart の DUMP）
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:sqlite3/sqlite3.dart';

late Map<String, List<double>> newBase; // 項目 → [打率, 本塁打率, 三振率]
final oldBase = <String, List<double>>{};

int hash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) { h = ((h ^ c) * 31) & 0x3fffffff; }
  return h;
}

/// 得意・苦手（−1〜+1）。項目の種類ごとに、ほかの条件をならした値
double aptFor(BatterApt a, String k) {
  final body = k.substring(1);
  switch (k[0]) {
    case 'c':
      final n = int.parse(body) - 1, row = n ~/ 5, col = n % 5;
      return a.cells[(row <= 1 ? 0 : (row == 2 ? 1 : 2)) * 3 + (col <= 1 ? 0 : (col == 2 ? 1 : 2))];
    case 't':
      return a.types[BattingSplits.typeNames.indexOf(body)];
    default:
      return a.speeds[int.parse(body)];
  }
}

/// spl の1つの種類（c・t・v、投手は p を付けたもの）を割り振り直す
void redo(Map<String, dynamic> spl, String prefix, String kind, String id, String salt) {
  final keys = [for (final k in spl.keys) if (k.startsWith('$prefix$kind') && k.length > prefix.length + 1 && newBase.containsKey(k.substring(prefix.length))) k]..sort();
  if (keys.isEmpty) return;
  final r = Random(hash('$id|$salt|$prefix$kind'));
  final apt = prefix.isEmpty ? BattingSplits.aptOf(Player(id: id, isPitcher: false)) : null;
  final ab = [for (final k in keys) (spl[k] as List)[0] as int];
  final tot = [for (var i = 1; i <= 3; i++) keys.fold<int>(0, (s, k) => s + ((spl[k] as List)[i] as int))];
  final w = <List<double>>[]; // [安打, 本塁打, 三振]
  for (final k in keys) {
    final b = newBase[k.substring(prefix.length)]!;
    if (apt != null) {
      final x = aptFor(apt, k.substring(prefix.length));
      w.add([b[0] * (1 + 0.12 * x), b[1] * (1 + 0.22 * x), b[2] * (1 - 0.10 * x)]);
    } else {
      final o = oldBase[k.substring(prefix.length)]!, v = spl[k] as List;
      double rel(int i, int oi) => pow(((v[i] as int) + 80 * o[oi]) / (v[0] + 80) / max(1e-6, o[oi]), 0.5).toDouble();
      w.add([b[0] * rel(1, 0), b[1], b[2] * rel(3, 2)]);
    }
  }
  final left = [...ab];
  // 残りの打数 × 率 に比例して1つずつ割り振る（三振 → 本塁打 → ほかの安打）
  List<int> deal(int n, double Function(int) rate) {
    final out = List.filled(keys.length, 0);
    for (var j = 0; j < n; j++) {
      var sum = 0.0;
      for (var i = 0; i < keys.length; i++) { sum += left[i] * rate(i); }
      var x = r.nextDouble() * sum, pick = -1;
      for (var i = 0; i < keys.length; i++) {
        if (left[i] <= 0) continue;
        pick = i;
        x -= left[i] * rate(i);
        if (x < 0) break;
      }
      out[pick]++;
      left[pick]--;
    }
    return out;
  }

  final so = deal(tot[2], (i) => max(1e-6, w[i][2]));
  final hr = deal(tot[1], (i) => max(1e-6, w[i][1]));
  // 三振の分の打数が減った後なので、三振を除いた打数あたりの率にする
  final hh = deal(tot[0] - tot[1], (i) => max(1e-6, (w[i][0] - w[i][1]) / max(0.2, 1 - w[i][2] - w[i][1])));
  for (var i = 0; i < keys.length; i++) { spl[keys[i]] = [ab[i], hr[i] + hh[i], hr[i], so[i]]; }
}

void main() {
  test('fix splits', () {
    final env = Platform.environment;
    File(env['IN']!).copySync(env['OUT']!);
    final raw = jsonDecode(File(env['BASE']!).readAsStringSync()) as Map<String, dynamic>;
    newBase = {for (final e in raw.entries) e.key: () { final v = (e.value as List).cast<int>(); return [(v[1] + 5) / (v[0] + 20), (v[2] + 0.3) / (v[0] + 20), (v[3] + 4) / (v[0] + 20)]; }()};
    final db = sqlite3.open(env['OUT']!);

    // 1人分の spl を1つ見つけるたびに f(選手ID, どこか, spl)
    void walk(dynamic o, String? id, String path, void Function(String, String, Map<String, dynamic>) f) {
      if (o is Map<String, dynamic>) {
        // 選手のデータ（成績を持つ）なら、その ID を使う
        final myId = (o['id'] is String && (o.containsKey('seasonStats') || o.containsKey('career'))) ? o['id'] as String : id;
        if (o['spl'] is Map && (o['spl'] as Map).isNotEmpty) f(myId ?? '', path, o['spl'] as Map<String, dynamic>);
        for (final e in o.entries) { if (e.key != 'spl') walk(e.value, myId, '$path/${e.key}', f); }
      } else if (o is List) {
        for (final (i, v) in o.indexed) { walk(v, id, '$path[${o.length == 1 || v is! Map || !v.containsKey('id') ? i : ''}]', f); }
      }
    }

    final docs = <(String, List<Object?>, dynamic, String?, String)>[]; // (UPDATE文, 主キー, JSON, ID, 場所)
    for (final x in db.select("select rowid r, season, ref_id, json from season_records where kind='player' and json like '%\"spl\":{\"%'")) {
      docs.add(('update season_records set json=? where rowid=?', [x['r']], jsonDecode(x['json'] as String), x['ref_id'] as String, 'S${x['season']}'));
    }
    for (final x in db.select("select id, json from team_rows where json like '%\"spl\":{\"%'")) {
      docs.add(('update team_rows set json=? where id=?', [x['id']], jsonDecode(x['json'] as String), null, 'T'));
    }
    for (final x in db.select("select rowid r, * from kv_entries where value like '%\"spl\":{\"%'")) {
      docs.add(('update kv_entries set value=? where rowid=?', [x['r']], jsonDecode(x['value'] as String), null, 'K'));
    }
    Map<String, List<int>> totals() {
      final m = <String, List<int>>{};
      for (final d in docs) { walk(d.$3, d.$4, d.$5, (id, path, spl) => spl.forEach((k, v) { final o = m['$id|$path|${k[0]}${k[0] == 'p' ? k[1] : ''}'] ??= [0, 0, 0, 0]; for (var i = 0; i < 4; i++) { o[i] += (v as List)[i] as int; } })); }
      return m;
    }

    final rawOld = <String, List<int>>{};
    for (final d in docs) { walk(d.$3, d.$4, d.$5, (id, path, spl) => spl.forEach((k, v) { if (k.startsWith('p') || k.startsWith('d')) return; final o = rawOld[k] ??= [0, 0, 0, 0]; for (var i = 0; i < 4; i++) { o[i] += (v as List)[i] as int; } })); }
    for (final e in rawOld.entries) { oldBase[e.key] = [(e.value[1] + 5) / (e.value[0] + 20), (e.value[2] + 0.3) / (e.value[0] + 20), (e.value[3] + 4) / (e.value[0] + 20)]; }
    final before = totals();
    var n = 0, noId = 0;
    final bySeason = <String, Map<String, List<int>>>{}; // 通算を作り直すための、年度の合計（選手ID → 項目）
    void fix(String id, String path, Map<String, dynamic> spl) {
      if (id.isEmpty) { noId++; return; }
      for (final p in ['', 'p']) { for (final k in ['c', 't', 'v']) { redo(spl, p, k, id, path); } }
      n++;
    }

    void acc(String id, Map<String, dynamic> spl) => spl.forEach((k, v) { final o = (bySeason[id] ??= {})[k] ??= [0, 0, 0, 0]; for (var i = 0; i < 4; i++) { o[i] += (v as List)[i] as int; } });
    for (final d in docs) {
      walk(d.$3, d.$4, d.$5, (id, path, spl) {
        if (path.endsWith('/career')) return;
        fix(id, path, spl);
        if (d.$5.startsWith('S') && path.endsWith('/stats') && !path.contains('splits')) acc(id, spl);
      });
    }
    // 通算：年度の合計と打数が同じなら、その合計をそのまま使う
    var same = 0, alone = 0;
    for (final d in docs) {
      walk(d.$3, d.$4, d.$5, (id, path, spl) {
        if (!path.endsWith('/career')) return;
        final s = bySeason[id];
        final ok = s != null && s.length == spl.length && spl.entries.every((e) => s[e.key] != null && s[e.key]![0] == (e.value as List)[0]);
        if (ok) { for (final k in spl.keys.toList()) { spl[k] = s[k]; } same++; n++; } else { fix(id, path, spl); alone++; }
      });
    }
    final after = totals();
    var bad = 0;
    for (final e in before.entries) { final b = after[e.key]!; for (var i = 0; i < 4; i++) { if (b[i] != e.value[i]) bad++; } }
    print('直した記録 $n（通算 年度の合計と一致 $same・単独 $alone）／ID不明 $noId ／合計が変わった所 $bad');
    expect(bad, 0);
    expect(noId, 0);
    var odd = 0;
    for (final d in docs) { walk(d.$3, d.$4, d.$5, (id, path, spl) => spl.forEach((k, v) { final x = (v as List).cast<int>(); if (x[1] < x[2] || x[1] + x[3] > x[0] || x.any((y) => y < 0)) odd++; })); }
    expect(odd, 0, reason: '安打＋三振 ≦ 打数、本塁打 ≦ 安打');
    db.execute('begin');
    for (final d in docs) { db.execute(d.$1, [jsonEncode(d.$3), ...d.$2]); }
    db.execute('commit');
    print(db.select('pragma integrity_check').first.values);
    db.close();
    final m = <String, List<int>>{};
    for (final d in docs) { walk(d.$3, d.$4, d.$5, (id, path, spl) => spl.forEach((k, v) { if (!RegExp('^[tv]').hasMatch(k)) return; final o = m[k] ??= [0, 0, 0, 0]; for (var i = 0; i < 4; i++) { o[i] += (v as List)[i] as int; } })); }
    for (final k in m.keys.toList()..sort()) { print('$k ${(rawOld[k]![1] / rawOld[k]![0]).toStringAsFixed(3)} → ${(m[k]![1] / m[k]![0]).toStringAsFixed(3)}（K ${(rawOld[k]![3] * 100 / rawOld[k]![0]).round()}% → ${(m[k]![3] * 100 / m[k]![0]).round()}%）'); }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
