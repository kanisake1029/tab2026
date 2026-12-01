// ignore_for_file: avoid_print
// ゾーンを「画面の枠＝ルール＝審判」にそろえた変更（2026-12-01）に合わせて、セーブのコピーの過去の記録を集計し直す。
//  - 1球ごとの記録：高さを打者の身長のゾーンに直し、ゾーンの内外を付け直す
//  - コース（c1〜c25・pc1〜pc25）：1球の記録が全部ある選手の年は数え直し。他は、身長ごとの動き方（1球の記録から）で打数を移す。
//    そのうえで、安打・本塁打・三振（合計は変えない）を tool/fix_splits_test.dart と同じやり方で割り振る
//  - 最後に、枠の中・外の打たれ方を年ごとにまとめて表示する
//  IN・OUT・BASE（コースの基準の率）
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/engine/batting_splits.dart';
import 'package:npb_pennant_app/engine/matchup_book.dart';
import 'package:npb_pennant_app/engine/pitch_engine.dart';
import 'package:npb_pennant_app/engine/spec_constants.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:sqlite3/sqlite3.dart';
import 'fix_splits_test.dart' as fs;

class Z { int p = 0, sw = 0, ab = 0, h = 0, hr = 0, so = 0; }

void main() {
  test('fix zone', () {
    final env = Platform.environment;
    File(env['IN']!).copySync(env['OUT']!);
    final raw = jsonDecode(File(env['BASE']!).readAsStringSync()) as Map<String, dynamic>;
    fs.newBase = {for (final e in raw.entries) e.key: () { final v = (e.value as List).cast<int>(); return [(v[1] + 5) / (v[0] + 20), (v[2] + 0.3) / (v[0] + 20), (v[3] + 4) / (v[0] + 20)]; }()};
    final db = sqlite3.open(env['OUT']!);

    // ── 選手の身長と名前 ──
    final height = <String, int>{}, ids = <String, Set<String>>{}; // id → 身長、登録名 → id
    void people(dynamic o) {
      if (o is Map<String, dynamic>) {
        if (o['id'] is String && o['height'] is num && o.containsKey('lastName')) {
          final p = Player.fromJson(o);
          height[p.id] = p.height;
          (ids[p.registeredName] ??= {}).add(p.id);
        }
        o.values.forEach(people);
      } else if (o is List) {
        o.forEach(people);
      }
    }

    for (final x in db.select('select json from team_rows')) { people(jsonDecode(x['json'] as String)); }
    for (final x in db.select("select value from kv_entries where value like '%\"height\"%'")) { people(jsonDecode(x['value'] as String)); }
    int hOf(String name) { final s = ids[name]; return s == null ? 180 : (s.fold<int>(0, (a, b) => a + height[b]!) / s.length).round(); }
    double conv(double z, int h) => Spec.zoneZ(Zone.worldZ(z), h / 100);

    // ── 1球ごとの記録 ──
    final official = <(int, int)>{}, teamsOf = <(int, int), (String, String)>{};
    for (final x in db.select("select season, idx, json from match_rows where played=1")) {
      final j = jsonDecode(x['json'] as String) as Map<String, dynamic>;
      final k = (x['season'] as int, x['idx'] as int);
      teamsOf[k] = (j['homeTeamId'] as String, j['awayTeamId'] as String);
      if (const {'LEAGUE', 'INTERLEAGUE'}.contains(j['matchType'])) official.add(k);
    }
    final rows = db.select('select rowid r, * from pitch_rows order by season, match_idx, seq');
    final sum = <String, Z>{};
    final last = <String, (Row, double)>{};
    var changed = 0, unknown = 0, flipped = 0;
    final up = db.prepare('update pitch_rows set z=?, in_zone=? where rowid=?');
    db.execute('begin');
    for (final r in rows) {
      final name = r['batter'] as String;
      if (ids[name] == null) unknown++;
      final z = conv(r['z'] as double, hOf(name)), x = r['x'] as double;
      final inNew = x.abs() <= 1 && z.abs() <= 1, inOld = r['in_zone'] == 1;
      if ((z - (r['z'] as double)).abs() > 1e-9) changed++;
      if (inNew != inOld) flipped++;
      up.execute([z, inNew ? 1 : 0, r['r']]);
      last['${r['season']}|${r['match_idx']}|${r['batting_home']}|${r['pa_index']}'] = (r, z);
      if (!official.contains((r['season'] as int, r['match_idx'] as int))) continue;
      for (final k in ['${r['season']} 以前の判定 ${inOld ? '中' : '外'}', '${r['season']} 直した判定 ${inNew ? '中' : '外'}']) {
        final c = sum[k] ??= Z();
        c.p++;
        if (const ['空振り', 'ファウル', 'インプレー'].contains(r['result'])) c.sw++;
      }
    }
    db.execute('commit');
    up.dispose();
    print('1球の記録 ${rows.length}：高さを直した $changed、ゾーンの内外が変わった $flipped、身長が分からない打者の球 $unknown');

    // ── 打席の最後の1球：コースの数え直しと、高さの動き方 ──
    final cntOld = <String, Map<String, int>>{}, cntNew = <String, Map<String, int>>{}; // '年|p?|名前' → c → 打数
    final zs = <int, List<double>>{}; // 古いマス → 高さ（直す前）
    final mix = <int, Map<int, int>>{}; // 古いマス → 新しいマス → 打数（投手用：打者の身長が混ざったもの）
    for (final (r, z) in last.values) {
      final res = paResult(PitchRec(paIndex: r['pa_index'] as int, pitchNo: r['pitch_no'] as int, battingHome: r['batting_home'] == 1, batter: r['batter'] as String, pitcher: r['pitcher'] as String, result: r['result'] as String, outcome: r['outcome'] as String, balls: r['balls'] as int, strikes: r['strikes'] as int));
      final key = (r['season'] as int, r['match_idx'] as int);
      if (res == null || res.ab == 0 || !official.contains(key)) continue;
      final x = r['x'] as double, oz = r['z'] as double, bats = r['batter_hand'] as String;
      final co = BattingSplits.cell(x, oz, bats), cn = BattingSplits.cell(x, z, bats);
      (zs[co] ??= []).add(oz);
      final m = mix[co] ??= {};
      m[cn] = (m[cn] ?? 0) + 1;
      final tm = teamsOf[key]!;
      final bt = r['batting_home'] == 1 ? tm.$1 : tm.$2;
      for (final (pre, name) in [('', r['batter'] as String), ('p', r['pitcher'] as String)]) {
        final k = '${r['season']}|$pre|$name';
        (cntOld[k] ??= {})['${pre}c$co'] = ((cntOld[k]!)['${pre}c$co'] ?? 0) + 1;
        (cntNew[k] ??= {})['${pre}c$cn'] = ((cntNew[k]!)['${pre}c$cn'] ?? 0) + 1;
      }
      if (bt.isEmpty) continue;
      final inNew = x.abs() <= 1 && z.abs() <= 1;
      for (final k in ['${r['season']} 以前の判定 ${r['in_zone'] == 1 ? '中' : '外'}', '${r['season']} 直した判定 ${inNew ? '中' : '外'}']) {
        final c = sum[k]!;
        c.ab++; c.h += res.h; c.hr += res.hr; c.so += res.so;
      }
    }

    // ── コースの成績 ──
    final docs = <(String, Object?, dynamic, String?, int)>[]; // (UPDATE文, 主キー, JSON, ID, 年。0＝セーブの中)
    final year = int.parse(db.select("select value from kv_entries where key='startYear'").first['value'] as String);
    for (final x in db.select("select rowid r, season, ref_id, json from season_records where kind='player' and json like '%\"spl\":{\"%'")) { docs.add(('update season_records set json=? where rowid=?', x['r'], jsonDecode(x['json'] as String), x['ref_id'] as String, x['season'] as int)); }
    for (final x in db.select("select id, json from team_rows where json like '%\"spl\":{\"%'")) { docs.add(('update team_rows set json=? where id=?', x['id'], jsonDecode(x['json'] as String), null, 0)); }
    for (final x in db.select("select rowid r, value from kv_entries where value like '%\"spl\":{\"%'")) { docs.add(('update kv_entries set value=? where rowid=?', x['r'], jsonDecode(x['value'] as String), null, 0)); }
    void walk(dynamic o, String? id, String path, void Function(String, String, Map<String, dynamic>) f) {
      if (o is Map<String, dynamic>) {
        final my = (o['id'] is String && (o.containsKey('seasonStats') || o.containsKey('career'))) ? o['id'] as String : id;
        if (o['spl'] is Map && (o['spl'] as Map).isNotEmpty) f(my ?? '', path, o['spl'] as Map<String, dynamic>);
        for (final e in o.entries) { if (e.key != 'spl') walk(e.value, my, '$path/${e.key}', f); }
      } else if (o is List) {
        for (final v in o) { walk(v, id, '$path[]', f); }
      }
    }

    bool isC(String k) => RegExp(r'^p?c\d').hasMatch(k);
    List<int> tot(Map<String, dynamic> spl, String pre) { final t = [0, 0, 0, 0]; spl.forEach((k, v) { if (isC(k) && k.startsWith('${pre}c')) { for (var i = 0; i < 4; i++) { t[i] += (v as List)[i] as int; } } }); return t; }
    // 移し方：割合 → 端数は確率で
    int pick(Map<int, double> w, Random r) { var x = r.nextDouble() * w.values.fold<double>(0, (a, b) => a + b); for (final e in w.entries) { x -= e.value; if (x < 0) return e.key; } return w.keys.last; }
    final nameOf = <String, String>{for (final e in ids.entries) for (final i in e.value) i: e.key};
    fs.oldBase.clear();
    final agg = <String, List<int>>{};
    for (final d in docs) { walk(d.$3, d.$4, '', (id, path, spl) => spl.forEach((k, v) { if (!isC(k) || k.startsWith('p')) return; final o = agg[k] ??= [0, 0, 0, 0]; for (var i = 0; i < 4; i++) { o[i] += (v as List)[i] as int; } })); }
    for (var i = 1; i <= 25; i++) { final v = agg['c$i'] ?? [0, 0, 0, 0]; fs.oldBase['c$i'] = [(v[1] + 5) / (v[0] + 20), (v[2] + 0.3) / (v[0] + 20), (v[3] + 4) / (v[0] + 20)]; }
    final cellCache = <int, Map<int, Map<int, double>>>{};
    Map<int, double> moveOf(int cell, int h) => (cellCache[h] ??= {})[cell] ??= () {
      final m = <int, double>{};
      for (final z in zs[cell] ?? const <double>[]) { final nz = conv(z, h); final c = BattingSplits.cell(0, nz, 'R') ~/ 5 * 5 + (cell - 1) % 5 + 1; m[c] = (m[c] ?? 0) + 1; }
      return m.isEmpty ? {cell: 1.0} : m;
    }();
    var exact = 0, moved = 0, bad = 0, abMoved = 0, abAll = 0;
    final oldSum = <String, Map<String, int>>{}, newSum = <String, Map<String, List<int>>>{};
    void fix(String id, String path, Map<String, dynamic> spl, int season) {
      for (final pre in ['', 'p']) {
        final keys = [for (final k in spl.keys) if (isC(k) && (pre.isEmpty ? !k.startsWith('p') : k.startsWith('p'))) k];
        if (keys.isEmpty) continue;
        final before = tot(spl, pre);
        final rowKey = '$season|$pre|${nameOf[id]}';
        final co = cntOld[rowKey];
        final same = co != null && co.length == keys.length && keys.every((k) => co[k] == (spl[k] as List)[0]);
        final Map<String, int> ab;
        if (same) {
          ab = cntNew[rowKey]!;
          exact++;
        } else {
          final r = Random(fs.hash('$id|$path|$season|$pre|z'));
          ab = {};
          for (final k in keys) {
            final c = int.parse(k.substring(pre.length + 1)), n = (spl[k] as List)[0] as int;
            final w = pre.isEmpty ? moveOf(c, height[id] ?? 180) : {for (final e in (mix[c] ?? {c: 1}).entries) e.key: e.value.toDouble()};
            for (var i = 0; i < n; i++) { final to = pick(w, r); ab['${pre}c$to'] = (ab['${pre}c$to'] ?? 0) + 1; if (to != c) abMoved++; }
            abAll += n;
          }
          moved++;
        }
        // 投手の得手不得手（これまでの率）は、同じマスの前の値から見る
        final prev = {for (final k in keys) k: List<int>.from(spl[k] as List)};
        for (final k in keys) { spl.remove(k); }
        ab.forEach((k, n) { final p = prev[k]; spl[k] = p == null ? [n, 0, 0, 0] : [n, (p[1] * n / max(1, p[0])).round(), (p[2] * n / max(1, p[0])).round(), (p[3] * n / max(1, p[0])).round()]; });
        // 合計を元に合わせてから割り振る（redo は合計を保って配り直す）
        final first = ab.keys.first;
        final now = tot(spl, pre);
        for (var i = 1; i <= 3; i++) { (spl[first] as List)[i] = ((spl[first] as List)[i] as int) + before[i] - now[i]; }
        // 配り直しは全部のマスの合計で決まるので、一時的な端数は残らない
        final keep = {for (final k in ab.keys) k: spl[k]};
        fs.redo(spl, pre, 'c', id, '$path|$season|zone');
        final after = tot(spl, pre);
        for (var i = 0; i < 4; i++) { if (after[i] != before[i]) bad++; }
        for (final k in ab.keys) { final v = (spl[k] as List).cast<int>(); if (v[1] < v[2] || v[1] + v[3] > v[0] || v.any((y) => y < 0)) { bad++; print('おかしい $id $k $v ${keep[k]}'); } }
      }
    }

    for (final d in docs) {
      walk(d.$3, d.$4, '', (id, path, spl) {
        if (path.endsWith('/career')) return;
        final main = d.$5 > 0 && path == '/stats';
        if (main) { final o = oldSum[id] ??= {}; spl.forEach((k, v) { if (isC(k)) o[k] = (o[k] ?? 0) + ((v as List)[0] as int); }); }
        fix(id, path, spl, d.$5 > 0 ? d.$5 : (path.endsWith('seasonStats') ? year : 0));
        if (main) { final o = newSum[id] ??= {}; spl.forEach((k, v) { if (!isC(k)) return; final t = o[k] ??= [0, 0, 0, 0]; for (var i = 0; i < 4; i++) { t[i] += (v as List)[i] as int; } }); }
      });
    }
    for (final d in docs) {
      walk(d.$3, d.$4, '', (id, path, spl) {
        if (!path.endsWith('/career')) return;
        final o = oldSum[id], keys = [for (final k in spl.keys) if (isC(k)) k];
        if (o != null && o.length == keys.length && keys.every((k) => o[k] == (spl[k] as List)[0])) {
          for (final k in keys) { spl.remove(k); }
          newSum[id]!.forEach((k, v) => spl[k] = v);
        } else {
          fix(id, path, spl, 0);
        }
      });
    }
    print('コースの成績：1球の記録から数え直し $exact、身長から移した $moved（打数 $abAll のうち $abMoved が別のマスへ）、合わない所 $bad');
    expect(bad, 0);
    db.execute('begin');
    for (final d in docs) { db.execute(d.$1, [jsonEncode(d.$3), d.$2]); }
    db.execute('commit');
    print(db.select('pragma integrity_check').first.values);
    db.close();
    for (final k in sum.keys.toList()..sort()) {
      final c = sum[k]!, o = sum[k.replaceFirst(RegExp('[中外]\$'), k.endsWith('中') ? '外' : '中')]!;
      print('$k 球${c.p}（${(c.p * 100 / (c.p + o.p)).toStringAsFixed(1)}%） 振${(c.sw * 100 / c.p).round()}% 打数${c.ab} 打率${(c.h / c.ab).toStringAsFixed(3)} 本${c.hr} 三振${(c.so * 100 / c.ab).round()}% 安打の${(c.h * 100 / (c.h + o.h)).toStringAsFixed(1)}%');
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
