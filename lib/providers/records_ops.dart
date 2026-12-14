part of 'app_state.dart';

/// 記録（企画書 5章）：月間MVP・表彰の記録
/// 試合ごとの選手の記録（選手 id → 古い順）と、球団ごとの公式戦の並び（連続試合出場の判定）
typedef GameLogs = (Map<String, List<GameLine>>, Map<String, List<String>>);

extension RecordOps on AppState {
  /// 今季の1軍の犠打・併殺打を、試合の実況から数え直す（以前は数えていなかったため）。犠飛は試合の中で数えている
  ///  打者は「…vs 球団 N番 名前」の行で分かり、そのあとの結果の行で数える
  void recountSacAndGidp() {
    if (seasonFinished) return;
    final byName = <String, Player?>{};
    for (final p in [...teams.expand((t) => t.players), ...freeAgents.map((f) => f.player)]) {
      byName[p.registeredName] = byName.containsKey(p.registeredName) ? null : p;
    }
    final sac = <String, int>{}, dp = <String, int>{};
    final vs = RegExp(r' vs .+? \d+番 (.+)$');
    for (final m in matches) {
      if (!m.isPlayed || !AppState._officialTypes.contains(m.matchType) || m.playByPlay == null) continue;
      String? cur;
      for (final l in m.playByPlay!) {
        final mm = vs.firstMatch(l);
        if (mm != null) {
          cur = mm.group(1);
          continue;
        }
        if (cur == null) continue;
        if ((l.contains('送りバント成功') && !l.contains('点追加')) || l.contains('スクイズ成功')) sac[cur] = (sac[cur] ?? 0) + 1;
        if (l.contains('(ダブルプレー)') && l.contains('ゴロ')) dp[cur] = (dp[cur] ?? 0) + 1;
      }
    }
    for (final e in byName.entries) {
      final p = e.value;
      if (p == null) continue;
      p.seasonStats.sacBunts = sac[e.key] ?? 0;
      p.seasonStats.gidp = dp[e.key] ?? 0;
    }
    debugPrint('SAC/GIDP RECOUNT: 犠打${sac.values.fold<int>(0, (a, b) => a + b)} 併殺打${dp.values.fold<int>(0, (a, b) => a + b)}');
  }

  // ───────── 試合ごとの記録（記録タブの条件検索） ─────────

  /// ゲームの中の公式戦すべて（過去のシーズンは保存から）。新しい試合が終わるまでは作り直さない
  Future<GameLogs> gameLogs() {
    final key = '$startYear|${matches.where((m) => m.isPlayed).length}';
    if (_glogCache != null && _glogKey == key) return _glogCache!;
    _glogKey = key;
    return _glogCache = _buildGameLogs();
  }

  Future<GameLogs> _buildGameLogs() async {
    final rows = await (db.select(db.seasonRecords)..where((t) => t.kind.equals('player'))).get();
    var first = startYear;
    for (final r in rows) {
      if (r.season < first) first = r.season;
    }
    final all = <Match>[];
    for (var y = first; y < startYear; y++) {
      for (final r in await db.loadMatchRows(y)) {
        if (r.idx >= AppState.farmIdxBase) continue;
        try {
          all.add(Match.fromJson(jsonDecode(r.json) as Map<String, dynamic>));
        } catch (_) {}
      }
    }
    all.addAll(matches);
    final official = all.where((m) => m.isPlayed && m.boxScore != null && AppState._officialTypes.contains(m.matchType)).toList()
      ..sort((a, b) => a.date.compareTo(b.date) != 0 ? a.date.compareTo(b.date) : a.dh.compareTo(b.dh));
    // 名前 → 選手（glog の無い以前の試合用。同じ名前が2人いれば使わない）
    final byName = <String, Player?>{};
    for (final p in [...teams.expand((t) => t.players), ...freeAgents.map((f) => f.player)]) {
      byName[p.registeredName] = byName.containsKey(p.registeredName) ? null : p;
    }
    final out = <String, List<GameLine>>{};
    final teamGames = <String, List<String>>{};
    int outsOf(Object? ip) {
      final a = '${ip ?? '0'}'.split('.');
      return (int.tryParse(a[0]) ?? 0) * 3 + (a.length > 1 ? int.tryParse(a[1]) ?? 0 : 0);
    }

    for (final m in official) {
      final box = m.boxScore!;
      final k = '${m.date.toIso8601String().substring(0, 10)}#${m.dh}';
      teamGames.putIfAbsent(m.homeTeamId, () => []).add(k);
      teamGames.putIfAbsent(m.awayTeamId, () => []).add(k);
      final gl = box['glog'];
      if (gl is Map) {
        for (final e in gl.entries) {
          final v = Map<String, dynamic>.from(e.value as Map);
          final tid = '${v['t']}';
          out.putIfAbsent('${e.key}', () => []).add(GameLine(m.date, m.dh, tid, tid == m.homeTeamId ? m.awayTeamId : m.homeTeamId, v));
        }
        continue;
      }
      for (final home in [true, false]) {
        final tid = home ? m.homeTeamId : m.awayTeamId, opp = home ? m.awayTeamId : m.homeTeamId;
        final lines = <String, Map<String, dynamic>>{};
        final bat = box[home ? 'homeBatters' : 'awayBatters'];
        if (bat is Map) {
          for (final e in bat.entries) {
            final p = byName['${e.key}'];
            if (p == null || e.value is! Map) continue;
            final r = e.value as Map;
            lines[p.id] = {'ab': r['ab'] ?? 0, 'h': r['h'] ?? 0, 'hr': r['hr'] ?? 0, 'rbi': r['rbi'] ?? 0, 'bb': r['bb'] ?? 0, 'so': r['so'] ?? 0};
          }
        }
        final pit = box[home ? 'homePitcher' : 'awayPitcher'];
        if (pit is Map) {
          var i = 0;
          for (final e in pit.entries) {
            final p = byName['${e.key}'];
            final r = e.value;
            if (p != null && r is Map) {
              (lines[p.id] ??= {})['p'] = {'outs': outsOf(r['ip']), 'er': r['er'] ?? 0, 'so': r['so'] ?? 0, 'bb': r['bb'] ?? 0, 'dec': r['dec'] ?? '', 'st': i == 0 ? 1 : 0};
            }
            i++;
          }
        }
        for (final e in lines.entries) {
          out.putIfAbsent(e.key, () => []).add(GameLine(m.date, m.dh, tid, opp, e.value));
        }
      }
    }
    return (out, teamGames);
  }

  // ───────── 月間MVP ─────────
  // 月の初めの成績を控え、その月の分（差）で選ぶ。3・4月と9・10月は合算（NPB と同じ）

  static List<int> _snapOf(PlayerStats s) => [
        s.atBats, s.hits, s.doubles, s.triples, s.homeRuns, s.rbi, s.walks, s.stolenBases, s.sacFlies, s.games,
        s.inningsPitched, s.earnedRuns, s.pitcherStrikeouts, s.pitcherWalks, s.wins, s.saves, s.holds,
      ];

  /// 月の初めの成績を控える
  void _takeMonthSnap() {
    monthSnap = {for (final t in teams) for (final p in t.players) p.id: _snapOf(p.seasonStats)};
  }

  /// 7/1 などの月初め：前の月の月間MVP を選ぶ（label は「5月」「3・4月」など）
  void _monthlyMvp(String label) {
    final year = startYear;
    for (final lg in const ['CL', 'PL']) {
      (Player, Team, double, String)? bestBat, bestPit;
      for (final t in teams.where((t) => t.league == lg)) {
        for (final p in t.players) {
          final now = _snapOf(p.seasonStats);
          final was = monthSnap[p.id] ?? List.filled(now.length, 0);
          int d(int i) => now[i] - (i < was.length ? was[i] : 0);
          final ab = d(0), h = d(1), d2 = d(2), d3 = d(3), hr = d(4), rbi = d(5), bb = d(6), sb = d(7), sf = d(8);
          final pa = ab + bb + sf;
          if (!p.isPitcher && pa >= 50) {
            final obp = (h + bb) / pa;
            final slg = ab == 0 ? 0.0 : (h + d2 + d3 * 2 + hr * 3) / ab;
            final score = (obp + slg) * pa / 4 + hr * 1.5 + rbi * 0.3 + sb * 0.3;
            final line = '打率${ab == 0 ? '-' : (h / ab).toStringAsFixed(3).replaceFirst(RegExp(r'^0'), '')} $hr本 $rbi打点';
            if (bestBat == null || score > bestBat.$3) bestBat = (p, t, score, line);
          }
          final outs = d(10), er = d(11), k = d(12), w = d(14), sv = d(15), hld = d(16);
          if (p.isPitcher && (outs >= 45 || sv + hld >= 5)) {
            final score = outs / 3 * 0.8 + k * 0.2 + w * 3 + sv * 2 + hld * 1.2 - er * 1.5;
            final era = outs == 0 ? 0.0 : er * 27 / outs;
            final line = '$w勝${sv > 0 ? ' $svセーブ' : ''}${hld > 0 ? ' $hldホールド' : ''} 防御率${era.toStringAsFixed(2)} ${outs ~/ 3}回';
            if (bestPit == null || score > bestPit.$3) bestPit = (p, t, score, line);
          }
        }
      }
      for (final (kind, e) in [('野手', bestBat), ('投手', bestPit)]) {
        if (e == null) continue;
        monthlyMvps.add({'year': year, 'month': label, 'league': lg, 'kind': kind, 'id': e.$1.id, 'name': e.$1.registeredName, 'team': e.$2.id, 'teamName': teamShort(e.$2), 'line': e.$4});
        e.$1.honors.add('$year年${currentDate.month}月${currentDate.day}日 $label 月間MVP（$kind）');
        if (e.$2.id == myTeamId) _addNews(['$label の月間MVP（$kind）に ${e.$1.registeredName} が選ばれました（${e.$4}）']);
      }
    }
    _takeMonthSnap();
  }

  /// 毎日の処理から呼ぶ：5〜9月の1日に、前の月の月間MVP（5/1 は 3・4月の分）
  void _monthlyMvpOn(DateTime d) {
    if (d.day != 1 || seasonFinished || d.year != startYear) return;
    if (d.month < 5 || d.month > 9) return;
    _monthlyMvp(d.month == 5 ? '3・4月' : '${d.month - 1}月');
  }

  /// 交流戦全試合終了時：交流戦優勝・交流戦MVP・主要タイトル（首位打者・本塁打王・最優秀防御率・最多勝）を確定して記録
  void _interleagueAwardsCheck(DateTime d) {
    if (seasonFinished || d.year != startYear) return;
    final inter = matches.where((m) => m.matchType == 'INTERLEAGUE').toList();
    if (inter.isEmpty || !inter.every((m) => m.done)) return;
    if ((newsLog[startYear] ?? const <String>[]).any((e) => e.contains('交流戦優勝'))) return;
    if (teams.any((t) => t.players.any((p) => p.honors.any((h) => h.startsWith('$startYear年') && h.contains('交流戦MVP'))))) return;

    final st = computeStandings(teams, matches, 'ALL', StandingsKind.interleague);
    if (st.isEmpty) return;
    final champ = st.first;

    // 交流戦の個人成績を boxScore から集計
    final bat = <String, ({Player p, Team t, int ab, int h, int hr, int rbi, int bb})>{};
    final pit = <String, ({Player p, Team t, int outs, int er, int w, int k, int sv})>{};
    final pMap = <String, (Player, Team)>{
      for (final t in teams)
        for (final p in t.players) p.id: (p, t),
    };
    final nameMap = <String, (Player, Team)>{
      for (final t in teams)
        for (final p in t.players) p.registeredName: (p, t),
    };

    for (final m in inter) {
      final bs = m.boxScore;
      if (bs == null) continue;
      for (final side in const ['awayBatters', 'homeBatters']) {
        final map = bs[side];
        if (map is! Map) continue;
        for (final e in map.entries) {
          final found = nameMap['${e.key}'] ?? pMap['${e.key}'];
          if (found == null || e.value is! Map) continue;
          final v = e.value as Map;
          final cur = bat[found.$1.id];
          bat[found.$1.id] = (
            p: found.$1,
            t: found.$2,
            ab: (cur?.ab ?? 0) + ((v['ab'] as num?)?.toInt() ?? 0),
            h: (cur?.h ?? 0) + ((v['h'] as num?)?.toInt() ?? 0),
            hr: (cur?.hr ?? 0) + ((v['hr'] as num?)?.toInt() ?? 0),
            rbi: (cur?.rbi ?? 0) + ((v['rbi'] as num?)?.toInt() ?? 0),
            bb: (cur?.bb ?? 0) + ((v['bb'] as num?)?.toInt() ?? 0),
          );
        }
      }
      for (final side in const ['awayPitcher', 'homePitcher']) {
        final map = bs[side];
        if (map is! Map) continue;
        for (final e in map.entries) {
          final found = nameMap['${e.key}'] ?? pMap['${e.key}'];
          if (found == null || e.value is! Map) continue;
          final v = e.value as Map;
          final cur = pit[found.$1.id];
          pit[found.$1.id] = (
            p: found.$1,
            t: found.$2,
            outs: (cur?.outs ?? 0) + ((v['outs'] as num?)?.toInt() ?? 0),
            er: (cur?.er ?? 0) + ((v['er'] as num?)?.toInt() ?? 0),
            w: (cur?.w ?? 0) + ((v['w'] as num?)?.toInt() ?? 0),
            k: (cur?.k ?? 0) + ((v['k'] as num?)?.toInt() ?? 0),
            sv: (cur?.sv ?? 0) + ((v['sv'] as num?)?.toInt() ?? 0),
          );
        }
      }
    }

    final interGames = (inter.length / 6).round().clamp(18, 36);
    final qPa = (interGames * 2.5).round();
    final qOuts = (interGames * 2.4).round();
    final dateStr = '$startYear年${d.month}月${d.day}日';

    // 交流戦MVP（優勝チームから最優秀選手を優先選出）
    (Player, Team, double)? mvp;
    for (final b in bat.values) {
      if (b.t.id != champ.team.id || b.ab + b.bb < qPa ~/ 2) continue;
      final avg = b.ab == 0 ? 0.0 : b.h / b.ab;
      final sc = avg * 100 + b.hr * 3.5 + b.rbi * 0.8 + b.bb * 0.5;
      if (mvp == null || sc > mvp.$3) mvp = (b.p, b.t, sc);
    }
    for (final x in pit.values) {
      if (x.t.id != champ.team.id || x.outs < qOuts ~/ 2) continue;
      final era = x.outs == 0 ? 9.99 : x.er * 27 / x.outs;
      final sc = x.w * 12 + x.sv * 6 + x.outs / 3.0 * 1.2 + x.k * 0.4 - era * 5;
      if (mvp == null || sc > mvp.$3) mvp = (x.p, x.t, sc);
    }
    if (mvp != null) {
      mvp.$1.honors.add('$dateStr 交流戦MVP');
    }

    final avgCand = bat.values.where((b) => b.ab + b.bb >= qPa && b.ab > 0).toList()
      ..sort((a, b) => (b.h / b.ab).compareTo(a.h / a.ab));
    final hrCand = bat.values.where((b) => b.hr > 0).toList()..sort((a, b) => b.hr.compareTo(a.hr));
    final eraCand = pit.values.where((x) => x.outs >= qOuts).toList()
      ..sort((a, b) => (a.er * 27 / a.outs).compareTo(b.er * 27 / b.outs));
    final winCand = pit.values.where((x) => x.w > 0).toList()..sort((a, b) => b.w.compareTo(a.w));

    final notes = <String>[
      '交流戦優勝：${champ.team.name}（${champ.w}勝${champ.l}敗${champ.d > 0 ? '${champ.d}分' : ''}）${mvp == null ? '' : '　交流戦MVP：${mvp.$1.registeredName}（${teamShort(mvp.$2)}）'}',
    ];
    if (avgCand.isNotEmpty) {
      final b = avgCand.first;
      b.p.honors.add('$dateStr 交流戦首位打者');
      notes.add('交流戦 首位打者：${b.p.registeredName}（${teamShort(b.t)}・${(b.h / b.ab).toStringAsFixed(3).replaceFirst(RegExp(r'^0'), '')}）');
    }
    if (hrCand.isNotEmpty) {
      final b = hrCand.first;
      b.p.honors.add('$dateStr 交流戦本塁打王');
      notes.add('交流戦 本塁打王：${b.p.registeredName}（${teamShort(b.t)}・${b.hr}本）');
    }
    if (eraCand.isNotEmpty) {
      final x = eraCand.first;
      x.p.honors.add('$dateStr 交流戦最優秀防御率');
      notes.add('交流戦 最優秀防御率：${x.p.registeredName}（${teamShort(x.t)}・${(x.er * 27 / x.outs).toStringAsFixed(2)}）');
    }
    if (winCand.isNotEmpty) {
      final x = winCand.first;
      x.p.honors.add('$dateStr 交流戦最多勝');
      notes.add('交流戦 最多勝：${x.p.registeredName}（${teamShort(x.t)}・${x.w}勝）');
    }
    _addNews(notes);
  }

  // ───────── 表彰の記録 ─────────

  /// シーズンの表彰を、選手ごとの表彰の記録に書き込む
  void _recordHonors(int year, Map<String, dynamic> awards) {
    final byId = {for (final t in teams) for (final p in t.players) p.id: p};
    final awardDate = currentDate.add(const Duration(days: 1)); // 年間表彰日：日本シリーズ終了の翌日
    void give(dynamic winners, String label) {
      if (winners is! List) return;
      for (final w in winners) {
        if (w is Map && byId[w['id']] != null) byId[w['id']]!.honors.add('${awardDate.year}年${awardDate.month}月${awardDate.day}日 $label');
      }
    }
    void giveBlock(dynamic block, String label) {
      if (block is! Map || block['none'] == true) return;
      if (block['winners'] is List) {
        give(block['winners'], label);
      } else if (block['id'] != null && byId[block['id']] != null) {
        byId[block['id']]!.honors.add('${awardDate.year}年${awardDate.month}月${awardDate.day}日 $label');
      }
    }
    final leagues = awards['leagues'];
    if (leagues is Map) {
      for (final lgEntry in leagues.values) {
        if (lgEntry is! Map) continue;
        for (final tt in (lgEntry['titles'] as List? ?? const [])) {
          if (tt is Map) give(tt['winners'], '${tt['title']}');
        }
        for (final ld in (lgEntry['leaders'] as List? ?? const [])) {
          if (ld is Map) give(ld['winners'], '${ld['title']}');
        }
        if (lgEntry['mvp'] is Map) give(lgEntry['mvp']['winners'], 'MVP');
        if (lgEntry['rookie'] is Map) give(lgEntry['rookie']['winners'], '新人王');
        for (final b in (lgEntry['b9'] as List? ?? const [])) {
          if (b is Map) give(b['winners'], 'ベストナイン（${b['pos']}）');
        }
        for (final g in (lgEntry['gg'] as List? ?? const [])) {
          if (g is Map) give(g['winners'], 'ゴールデングラブ（${g['pos']}）');
        }
      }
    }
    giveBlock(awards['sawamura'], '沢村賞');
    giveBlock(awards['comeback'], 'カムバック賞');
    _applySeasonHonors(year, awardDate);
    _makerCollabsFromAwards(year, awards);
  }

  /// シーズン記録（シーズン節目＋タイトル2〜3位＋タイトル外1〜3位）をシーズン表彰日に付与
  void _applySeasonHonors(int year, DateTime awardDate) {
    final day = '${awardDate.year}年${awardDate.month}月${awardDate.day}日';
    void addHonor(Player p, String label) {
      final entry = '$day $label';
      if (!p.honors.any((h) => h.startsWith('${awardDate.year}年') && h.contains(label))) {
        p.honors.add(entry);
      }
    }

    for (final t in leagueTeams) {
      for (final p in t.players) {
        final s = p.seasonStats;
        if (s.games == 0 && s.pitchApps == 0) continue;
        if (!p.isPitcher || p.twoWay) {
          if (s.hits >= 200) addHonor(p, 'シーズン200安打（${s.hits}安打）');
          final avg = s.atBats > 0 ? s.hits / s.atBats : 0.0;
          if (avg >= 0.300 && s.homeRuns >= 30 && s.stolenBases >= 30) {
            addHonor(p, 'トリプルスリー');
          } else if (avg >= 0.300 && s.homeRuns >= 30 && s.rbi >= 100) {
            addHonor(p, '3割30本100打点');
          }
          if (s.homeRuns >= 20 && s.stolenBases >= 20) {
            final m = (min(s.homeRuns, s.stolenBases) ~/ 10) * 10;
            addHonor(p, '$m本$m盗塁');
          }
        }
        if (p.isPitcher || p.twoWay) {
          if (s.wins >= 15) {
            final w = (s.wins ~/ 5) * 5;
            addHonor(p, 'シーズン$w勝（${s.wins}勝）');
          }
          if (s.holds >= 5 && s.saves >= 5) {
            final hs = (min(s.holds, s.saves) ~/ 5) * 5;
            addHonor(p, '$hsホールド$hsセーブ');
          }
        }
      }
    }

    // タイトル項目のリーグ2位・3位、およびタイトル項目以外のリーグ1〜3位
    String fmtRate(double v) => v.toStringAsFixed(3).replaceFirst(RegExp(r'^0'), '');
    void rankTop(
      List<(Player, num, String)> list,
      String title, {
      bool ascending = false,
      bool includeFirst = false,
    }) {
      if (list.isEmpty) return;
      list.sort((a, b) => ascending ? a.$2.compareTo(b.$2) : b.$2.compareTo(a.$2));
      var rank = 1;
      for (var i = 0; i < list.length; i++) {
        if (i > 0 && list[i].$2 != list[i - 1].$2) rank = i + 1;
        if (rank > 3) break;
        if (rank == 1 && !includeFirst) continue;
        final p = list[i].$1;
        final val = list[i].$3;
        final label = rank == 1 ? '$title（$val）' : '$title $rank位（$val）';
        // 1位は既に awards['leaders'] で付与済みの場合があるのでタイトル名単体一致も避ける
        if (rank == 1 && p.honors.any((h) => h.startsWith('${awardDate.year}年') && h.contains(title))) continue;
        addHonor(p, label);
      }
    }

    for (final lg in const ['CL', 'PL']) {
      final lgTeams = leagueTeams.where((t) => t.league == lg).toList();
      if (lgTeams.isEmpty) continue;
      final maxG = lgTeams.map((t) => t.wins + t.losses + t.draws).fold(0, max);
      final qPa = max(1, (maxG * 3.1).floor());
      final qOuts = max(3, maxG * 3);
      final batters = [for (final t in lgTeams) for (final p in t.players) if (!p.isPitcher || p.twoWay) p];
      final pitchers = [for (final t in lgTeams) for (final p in t.players) if (p.isPitcher || p.twoWay) p];

      // タイトル項目（2位・3位）
      rankTop([for (final p in batters) if (p.seasonStats.plateAppearances >= qPa && p.seasonStats.atBats > 0) (p, p.seasonStats.battingAverage, fmtRate(p.seasonStats.battingAverage))], '首位打者');
      rankTop([for (final p in batters) if (p.seasonStats.homeRuns > 0) (p, p.seasonStats.homeRuns, '${p.seasonStats.homeRuns}本')], '本塁打王');
      rankTop([for (final p in batters) if (p.seasonStats.rbi > 0) (p, p.seasonStats.rbi, '${p.seasonStats.rbi}打点')], '打点王');
      rankTop([for (final p in batters) if (p.seasonStats.stolenBases > 0) (p, p.seasonStats.stolenBases, '${p.seasonStats.stolenBases}盗塁')], '盗塁王');
      rankTop([for (final p in batters) if (p.seasonStats.hits > 0) (p, p.seasonStats.hits, '${p.seasonStats.hits}安打')], '最多安打');
      rankTop([for (final p in batters) if (p.seasonStats.plateAppearances >= qPa) (p, p.seasonStats.obp, fmtRate(p.seasonStats.obp))], '最高出塁率');
      rankTop([for (final p in pitchers) if (p.seasonStats.inningsPitched >= qOuts) (p, p.seasonStats.era, p.seasonStats.era.toStringAsFixed(2))], '最優秀防御率', ascending: true);
      rankTop([for (final p in pitchers) if (p.seasonStats.wins > 0) (p, p.seasonStats.wins, '${p.seasonStats.wins}勝')], '最多勝');
      rankTop([for (final p in pitchers) if (p.seasonStats.pitcherStrikeouts > 0) (p, p.seasonStats.pitcherStrikeouts, '${p.seasonStats.pitcherStrikeouts}奪三振')], '最多奪三振');
      rankTop([for (final p in pitchers) if (p.seasonStats.wins >= 13 && (p.seasonStats.wins + p.seasonStats.losses) > 0) (p, p.seasonStats.wins / (p.seasonStats.wins + p.seasonStats.losses), fmtRate(p.seasonStats.wins / (p.seasonStats.wins + p.seasonStats.losses)))], '最高勝率');
      rankTop([for (final p in pitchers) if (p.seasonStats.saves > 0) (p, p.seasonStats.saves, '${p.seasonStats.saves}S')], '最多セーブ');
      rankTop([for (final p in pitchers) if (p.seasonStats.holds > 0) (p, p.seasonStats.holds, '${p.seasonStats.holds}H')], '最優秀中継ぎ');

      // タイトル項目以外（1〜3位）
      rankTop([for (final p in batters) if (p.seasonStats.doubles > 0) (p, p.seasonStats.doubles, '${p.seasonStats.doubles}二塁打')], '最多二塁打', includeFirst: true);
      rankTop([for (final p in batters) if (p.seasonStats.triples > 0) (p, p.seasonStats.triples, '${p.seasonStats.triples}三塁打')], '最多三塁打', includeFirst: true);
      rankTop([for (final p in batters) if (p.seasonStats.walks > 0) (p, p.seasonStats.walks, '${p.seasonStats.walks}四球')], '最多四球', includeFirst: true);
      rankTop([for (final p in batters) if (p.seasonStats.plateAppearances >= qPa && p.seasonStats.atBats > 0) (p, p.seasonStats.slg, fmtRate(p.seasonStats.slg))], '最高長打率', includeFirst: true);
      rankTop([for (final p in batters) if (p.seasonStats.plateAppearances >= qPa && p.seasonStats.atBats > 0) (p, p.seasonStats.ops, fmtRate(p.seasonStats.ops))], '最高OPS', includeFirst: true);
      rankTop([for (final p in batters) if (p.seasonStats.strikeouts > 0) (p, p.seasonStats.strikeouts, '${p.seasonStats.strikeouts}三振')], '最多三振', includeFirst: true);
      rankTop([for (final p in pitchers) if (p.seasonStats.apps > 0) (p, p.seasonStats.apps, '${p.seasonStats.apps}登板')], '最多登板', includeFirst: true);

      // 2軍タイトル（1位のみ。経歴には1軍記録＋2軍タイトルのみ残す）
      void farmTitle(List<(Player, num, String)> list, String title, {bool ascending = false}) {
        if (list.isEmpty) return;
        list.sort((a, b) => ascending ? a.$2.compareTo(b.$2) : b.$2.compareTo(a.$2));
        final best = list.first.$2;
        for (final it in list) {
          if (it.$2 != best) break;
          addHonor(it.$1, '2軍$title（${it.$3}）');
        }
      }
      final fPa = max(1, (maxG * 2.0).floor());
      final fOuts = max(3, (maxG * 2.0).floor() * 3);
      farmTitle([for (final p in batters) if (p.farmStats.plateAppearances >= fPa && p.farmStats.atBats > 0) (p, p.farmStats.battingAverage, fmtRate(p.farmStats.battingAverage))], '首位打者');
      farmTitle([for (final p in batters) if (p.farmStats.homeRuns > 0) (p, p.farmStats.homeRuns, '${p.farmStats.homeRuns}本')], '本塁打王');
      farmTitle([for (final p in batters) if (p.farmStats.rbi > 0) (p, p.farmStats.rbi, '${p.farmStats.rbi}打点')], '打点王');
      farmTitle([for (final p in batters) if (p.farmStats.stolenBases > 0) (p, p.farmStats.stolenBases, '${p.farmStats.stolenBases}盗塁')], '盗塁王');
      farmTitle([for (final p in pitchers) if (p.farmStats.inningsPitched >= fOuts) (p, p.farmStats.era, p.farmStats.era.toStringAsFixed(2))], '最優秀防御率', ascending: true);
      farmTitle([for (final p in pitchers) if (p.farmStats.wins > 0) (p, p.farmStats.wins, '${p.farmStats.wins}勝')], '最多勝');
      farmTitle([for (final p in pitchers) if (p.farmStats.pitcherStrikeouts > 0) (p, p.farmStats.pitcherStrikeouts, '${p.farmStats.pitcherStrikeouts}奪三振')], '最多奪三振');
      farmTitle([for (final p in pitchers) if (p.farmStats.saves > 0) (p, p.farmStats.saves, '${p.farmStats.saves}S')], '最多セーブ');
    }
  }

  /// シーズン連続記録（〇年連続…）をシーズン表彰日に付与
  Future<void> _recordConsecutiveSeasonHonors(int year, DateTime awardDate) async {
    final day = '${awardDate.year}年${awardDate.month}月${awardDate.day}日';
    final byPlayer = <String, Map<int, PlayerStats>>{};
    try {
      final rows = await (db.select(db.seasonRecords)..where((t) => t.kind.equals('player'))).get();
      for (final r in rows) {
        final j = jsonDecode(r.json) as Map<String, dynamic>;
        final st = j['stats'] is Map ? PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)) : PlayerStats();
        final m = byPlayer.putIfAbsent(r.refId, () => <int, PlayerStats>{});
        final acc = m.putIfAbsent(r.season, () => PlayerStats());
        acc.add(st);
        if (j['splits'] is List) {
          for (final sp in j['splits'] as List) {
            if (sp is Map && sp['stats'] is Map) {
              acc.add(PlayerStats.fromJson(Map<String, dynamic>.from(sp['stats'] as Map)));
            }
          }
        }
      }
      final preMap = await preCareers();
      for (final e in preMap.entries) {
        final m = byPlayer.putIfAbsent(e.key, () => <int, PlayerStats>{});
        for (final py in e.value) {
          m.putIfAbsent(py.year, () => py.stats);
        }
      }
    } catch (_) {
      return;
    }

    int streakOf(Map<int, PlayerStats> m, bool Function(PlayerStats s) cond) {
      var n = 0;
      for (var y = year; ; y--) {
        final s = m[y];
        if (s == null || !cond(s)) break;
        n++;
      }
      return n;
    }

    void addBestTier(Player p, Map<int, PlayerStats> m, List<(String, bool Function(PlayerStats))> tiers) {
      for (final (label, cond) in tiers) {
        final n = streakOf(m, cond);
        if (n >= 2) {
          final text = '$n年連続$label';
          if (!p.honors.any((h) => h.startsWith('${awardDate.year}年') && h.contains(text))) {
            p.honors.add('$day $text');
          }
          break;
        }
      }
    }

    for (final t in leagueTeams) {
      for (final p in t.players) {
        final m = byPlayer[p.id];
        if (m == null || !m.containsKey(year)) continue;
        if (!p.isPitcher || p.twoWay) {
          addBestTier(p, m, [
            ('全試合出場', (s) => s.games >= 143),
            ('100試合出場', (s) => s.games >= 100),
          ]);
          addBestTier(p, m, [
            ('200安打', (s) => s.hits >= 200),
            ('150安打', (s) => s.hits >= 150),
            ('100安打', (s) => s.hits >= 100),
          ]);
          addBestTier(p, m, [
            for (final v in const [40, 35, 30, 25, 20, 15, 10]) ('$v本塁打', (s) => s.homeRuns >= v),
          ]);
          addBestTier(p, m, [
            for (final v in const [100, 90, 80, 70, 60, 50]) ('$v打点', (s) => s.rbi >= v),
          ]);
          addBestTier(p, m, [
            for (final v in const [40, 30, 20, 10]) ('$v盗塁', (s) => s.stolenBases >= v),
          ]);
          addBestTier(p, m, [
            ('トリプルスリー', (s) => s.atBats > 0 && s.battingAverage >= 0.300 && s.homeRuns >= 30 && s.stolenBases >= 30),
            ('3割30本100打点', (s) => s.atBats > 0 && s.battingAverage >= 0.300 && s.homeRuns >= 30 && s.rbi >= 100),
            ('打率3割', (s) => s.plateAppearances >= 400 && s.atBats > 0 && s.battingAverage >= 0.300),
          ]);
        }
        if (p.isPitcher || p.twoWay) {
          addBestTier(p, m, [
            ('防御率0点台', (s) => s.inningsPitched >= 429 && s.era < 1.0),
            ('防御率1点台', (s) => s.inningsPitched >= 429 && s.era < 2.0),
            ('防御率2点台', (s) => s.inningsPitched >= 429 && s.era < 3.0),
          ]);
          addBestTier(p, m, [
            for (final v in const [60, 50, 40, 30]) ('$v登板', (s) => s.apps >= v),
          ]);
          addBestTier(p, m, [
            for (final v in const [25, 20, 15]) ('$v先発', (s) => s.starts >= v),
          ]);
          addBestTier(p, m, [
            for (final v in const [20, 15, 10]) ('$v勝', (s) => s.wins >= v),
          ]);
        }
      }
    }
  }

  // ───────── 試合ごとの記録・連続記録・節目 ─────────

  /// 試合が終わったら：猛打賞・マルチヒット・サイクル・得点・完投・完封・ノーヒットノーラン・完全試合・連続記録・節目の記録
  void _gameRecords(GameSession s) {
    if (!AppState._officialTypes.contains(s.match.matchType)) return; // 1軍公式戦のみ記録
    _gameFirsts(s); // プロ初出場・初安打・初N番起用など（年表と球団の記録）
    _recordStreaks(s);
    const hitKinds = ['単打', '二塁打', '三塁打', 'ホームラン'];
    final dMatch = s.match.date;
    final dayMatchStr = '${dMatch.year}年${dMatch.month}月${dMatch.day}日';
    // 試合ごとの選手の記録（記録タブの条件検索・連続記録に使う）：選手 id → 値
    final glog = <String, Map<String, dynamic>>{};
    s.boxScore['glog'] = glog;
    // 打席ごとの結果の並び（H安打・O凡退・Kは三振・B四死球・S犠打など）
    final seqs = <String, StringBuffer>{};
    {
      final last = <String, PitchEvent>{};
      final inningPitches = <String, List<PitchEvent>>{};
      for (final e in s.pitchEvents) {
        final k = '${e.battingHome}|${e.paIndex}';
        final l = last[k];
        if (l == null || e.pitchNo >= l.pitchNo) last[k] = e;
        inningPitches.putIfAbsent('${e.inning}|${e.battingHome}', () => []).add(e);
      }
      final ordered = last.values.toList()..sort((a, b) => a.paIndex.compareTo(b.paIndex));
      final byName = {for (final home in [true, false]) for (final p in (home ? s.homeTeam : s.awayTeam).players) '$home|${p.registeredName}': p};
      final consecK = <String, int>{};
      final maxConsecK = <String, int>{};
      for (final e in ordered) {
        final r = paResult(PitchRec(paIndex: e.paIndex, pitchNo: e.pitchNo, battingHome: e.battingHome, batter: e.batter, pitcher: e.pitcher, result: e.result, outcome: e.outcome, balls: e.balls, strikes: e.strikes));
        if (r == null) continue;
        // 打者の詳しい成績（コース・打球方向・球種・球速）
        final bp = byName['${e.battingHome}|${e.batter}'];
        if (bp != null) BattingSplits.add(bp.seasonStats, r, x: e.x, z: e.z, bats: e.batterHand, pitchName: e.pitchName, speed: e.speed, landX: e.landX, landY: e.landY);
        // 投手の被打率（同じ項目を p 付きで）
        final pp = byName['${!e.battingHome}|${e.pitcher}'];
        if (pp != null) {
          BattingSplits.add(pp.seasonStats, r, x: e.x, z: e.z, bats: e.batterHand, pitchName: e.pitchName, speed: e.speed, landX: e.landX, landY: e.landY, prefix: 'p');
          final curK = r.so > 0 ? (consecK[pp.id] ?? 0) + 1 : 0;
          consecK[pp.id] = curK;
          if (curK > (maxConsecK[pp.id] ?? 0)) maxConsecK[pp.id] = curK;
        }
        final c = r.h > 0 ? 'H' : (r.bb + r.hbp > 0 ? 'B' : (r.so > 0 ? 'K' : (r.ab > 0 ? 'O' : 'S')));
        seqs.putIfAbsent('${e.battingHome}|${e.batter}', () => StringBuffer()).write(c);
      }
      // 〇者連続奪三振（5者連続以上）
      for (final p in [...s.homePitchers, ...s.awayPitchers]) {
        final mk = maxConsecK[p.id] ?? 0;
        if (mk >= 5) p.honors.add('$dayMatchStr $mk者連続奪三振');
      }
      // イマキュレートイニング（1イニング9球・3者連続3球三振）
      for (final entry in inningPitches.entries) {
        final evs = entry.value;
        if (evs.length != 9) continue;
        final pitName = evs.first.pitcher;
        if (!evs.every((e) => e.pitcher == pitName)) continue;
        final kCount = evs.where((e) => e.result.contains('三振') || e.outcome == '三振').length;
        if (kCount == 3) {
          final pp = byName['${!evs.first.battingHome}|$pitName'];
          if (pp != null) pp.honors.add('$dayMatchStr イマキュレートイニング（3者連続3球三振）');
        }
      }
    }
    for (final home in [true, false]) {
      final t = home ? s.homeTeam : s.awayTeam;
      final names = {for (final p in t.players) p.registeredName};
      final hits = <String, Map<String, int>>{};
      final runs = <String, int>{};
      final atBat = <String>{};
      for (final e in s.pitchEvents) {
        if (e.battingHome != home) continue;
        atBat.add(e.batter);
        if (hitKinds.contains(e.outcome)) {
          final m = hits.putIfAbsent(e.batter, () => {});
          m[e.outcome] = (m[e.outcome] ?? 0) + 1;
        }
        for (final mv in e.runMoves) {
          if (mv.to == 4 && !mv.out && names.contains(mv.name)) runs[mv.name] = (runs[mv.name] ?? 0) + 1;
        }
      }
      s.forcedRuns.forEach((n, c) {
        if (names.contains(n)) runs[n] = (runs[n] ?? 0) + c;
      });
      final appeared = {for (final p in home ? s.homeAppeared : s.awayAppeared) p.id: p};
      for (final p in appeared.values) {
        final h = hits[p.registeredName]?.values.fold<int>(0, (a, b) => a + b) ?? 0;
        final st = p.seasonStats;
        st.runs += runs[p.registeredName] ?? 0;
        if (h >= 2) st.multiHit++;
        if (h >= 3) st.mouda++;
        final d = s.match.date;
        final dayStr = '${d.year}年${d.month}月${d.day}日';
        if (hitKinds.every((k) => (hits[p.registeredName]?[k] ?? 0) > 0)) {
          st.cycles++;
          _addNews(['${teamShort(t)}の${p.registeredName}がサイクル安打を達成！']);
          p.honors.add('$dayStr サイクル安打');
        }
        final hrToday = hits[p.registeredName]?['ホームラン'] ?? 0;
        final rbiToday = ((s.boxScore[home ? 'homeBatters' : 'awayBatters'] as Map?)?[p.registeredName] as Map?)?['rbi'] as int? ?? 0;
        final gameParts = <String>[
          if (h >= 4) '$h安打',
          if (hrToday >= 3) '$hrToday本塁打',
          if (rbiToday >= 6) '$rbiToday打点',
        ];
        if (gameParts.isNotEmpty) p.honors.add('$dayStr 1試合${gameParts.join('')}');
        // 連続試合出場・連続試合安打（打席に立って安打がなければ途切れる）
        p.playStreak++;
        if (p.playStreak > p.playStreakBest) p.playStreakBest = p.playStreak;
        if (h > 0) {
          p.hitStreak++;
          if (p.hitStreak > p.hitStreakBest) p.hitStreakBest = p.hitStreak;
          if (p.hitStreak == 20 || p.hitStreak == 30) _addNews(['${p.registeredName}（${teamShort(t)}）が${p.hitStreak}試合連続安打']);
        } else if (atBat.contains(p.registeredName)) {
          if (p.hitStreak >= 10) p.honors.add('$dayStr ${p.hitStreak}試合連続安打');
          p.hitStreak = 0;
        }
        // 節目の記録（プロ初も）
        final total = PlayerStats()..add(p.career)..add(st);
        final sbToday = s.playByPlay.where((l) => l.startsWith('${p.registeredName} ') && l.contains('盗成功')).length;
        {
          final row = (s.boxScore[home ? 'homeBatters' : 'awayBatters'] as Map?)?[p.registeredName];
          final seq = seqs['$home|${p.registeredName}']?.toString() ?? '';
          if (row is Map || seq.isNotEmpty) {
            final hk = hits[p.registeredName] ?? const <String, int>{};
            glog[p.id] = {
              't': t.id,
              'ab': row is Map ? row['ab'] ?? 0 : 0, 'h': h, '2b': hk['二塁打'] ?? 0, '3b': hk['三塁打'] ?? 0, 'hr': hk['ホームラン'] ?? 0,
              'rbi': rbiToday, 'bb': row is Map ? row['bb'] ?? 0 : 0, 'so': row is Map ? row['so'] ?? 0 : 0, 'sb': sbToday, 'r': runs[p.registeredName] ?? 0,
              'seq': seq,
            };
          }
        }
        if (!p.isPitcher || atBat.contains(p.registeredName)) {
          _milestone(p, t, d, '試合出場', total.games, 1, const [500, 1000, 1500, 2000, 2500], first: false);
          _milestone(p, t, d, '安打', total.hits, h, const [500, 1000, 1500, 2000, 2500, 3000]);
          _milestone(p, t, d, '本塁打', total.homeRuns, hits[p.registeredName]?['ホームラン'] ?? 0, const [50, 100, 150, 200, 250, 300, 350, 400, 450, 500]);
          _milestone(p, t, d, '打点', total.rbi, rbiToday, const [500, 1000, 1500]);
          _milestone(p, t, d, '盗塁', total.stolenBases, sbToday, const [100, 200, 300, 400]);
        }
      }
      // 出場しなかった野手は連続試合出場が途切れる
      for (final p in t.players) {
        if (!p.isPitcher && !appeared.containsKey(p.id)) p.playStreak = 0;
      }
      // 投手：完投・完封・ノーヒットノーラン・完全試合、節目（勝利・セーブ）
      final ps = home ? s.homePitchers : s.awayPitchers;
      final box = (s.boxScore[home ? 'homePitcher' : 'awayPitcher'] as Map?) ?? const {};
      if (ps.length == 1) {
        final p = ps.first;
        final oppScore = home ? s.state.awayScore : s.state.homeScore;
        final oppHits = home ? s.awayHits : s.homeHits;
        p.seasonStats.completeGames++;
        if (oppScore == 0) p.seasonStats.shutouts++;
        if (oppHits == 0) {
          final row = box[p.registeredName];
          final bb = row is Map ? (row['bb'] ?? 0) as int : 0;
          final hbp = s.pitchEvents.where((e) => e.battingHome != home && e.result == '死球').length;
          final err = s.pitchEvents.where((e) => e.battingHome != home && e.errorBy.isNotEmpty).length;
          final perfect = bb == 0 && hbp == 0 && err == 0;
          if (perfect) {
            p.seasonStats.perfects++;
          } else {
            p.seasonStats.noHitters++;
          }
          final label = perfect ? '完全試合' : 'ノーヒットノーラン';
          final md = s.match.date;
          p.honors.add('${md.year}年${md.month}月${md.day}日 $label');
          _addNews(['${teamShort(t)}の${p.registeredName}が$labelを達成！']);
        }
      }
      for (final p in ps) {
        final row = box[p.registeredName];
        final dec = row is Map ? row['dec'] : null;
        final total = PlayerStats()..add(p.career)..add(p.seasonStats);
        final d = s.match.date;
        final kToday = row is Map ? (row['so'] ?? 0) as int : 0;
        if (kToday >= 15) p.honors.add('${d.year}年${d.month}月${d.day}日 1試合$kToday奪三振');
        final e0 = glog[p.id] ?? <String, dynamic>{'t': t.id};
        e0['p'] = {'outs': s.pitcherOuts[p.id] ?? 0, 'er': row is Map ? row['er'] ?? 0 : 0, 'so': kToday, 'bb': row is Map ? row['bb'] ?? 0 : 0, 'dec': dec ?? '', 'st': identical(p, ps.first) ? 1 : 0};
        glog[p.id] = e0;
        _milestone(p, t, d, '登板', total.apps, 1, const [300, 500, 700, 800, 900], first: false);
        _milestone(p, t, d, '奪三振', total.pitcherStrikeouts, kToday, const [1000, 1500, 2000, 2500, 3000]);
        if (dec == '勝') _milestone(p, t, d, '勝', total.wins, 1, const [50, 100, 150, 200, 250]);
        if (dec == 'S') _milestone(p, t, d, 'セーブ', total.saves, 1, const [50, 100, 150, 200, 250, 300]);
        if (dec == 'H') _milestone(p, t, d, 'ホールド', total.holds, 1, const [100, 150, 200, 250, 300]);
      }
    }
  }

  /// 試合ごとの回数記録・連続記録・得点圏の成績（公式戦）
  ///  打者：連続試合安打・出塁・出場・本塁打、2本塁打以上の試合、サヨナラ打、得点圏の打数と安打
  ///  投手：連続イニング無失点、救援での連続試合無失点、クオリティスタート、2桁奪三振
  void _recordStreaks(GameSession s) {
    final d = s.match.date;
    final walkoff = s.playByPlay.any((l) => l.contains('【サヨナラ') || l.contains('サヨナラホームラン') || l.contains('サヨナラ押し出し'));
    final lastBatter = s.pitchEvents.isEmpty ? '' : s.pitchEvents.last.batter;
    for (final home in [true, false]) {
      final t = home ? s.homeTeam : s.awayTeam;
      final box = (s.boxScore[home ? 'homeBatters' : 'awayBatters'] as Map?) ?? const {};
      // 得点圏：打席ごと（最初の1球の塁の状態と、打席の結果）
      final first = <int, PitchEvent>{}, last = <int, PitchEvent>{};
      for (final e in s.pitchEvents) {
        if (e.battingHome != home) continue;
        first.putIfAbsent(e.paIndex, () => e);
        final l = last[e.paIndex];
        if (l == null || e.pitchNo >= l.pitchNo) last[e.paIndex] = e;
      }
      final risp = <String, List<int>>{}; // 名前 → [打数, 安打]
      final hbp = <String, int>{};
      for (final k in last.keys) {
        final e = last[k]!;
        if (e.result == '死球') hbp[e.batter] = (hbp[e.batter] ?? 0) + 1;
        final b = first[k]!.basesBefore;
        if (!(b.length > 2 && (b[1] || b[2]))) continue;
        final r = paResult(PitchRec(paIndex: e.paIndex, pitchNo: e.pitchNo, battingHome: e.battingHome, batter: e.batter, pitcher: e.pitcher, result: e.result, outcome: e.outcome, balls: e.balls, strikes: e.strikes));
        if (r == null) continue;
        final x = risp.putIfAbsent(e.batter, () => [0, 0]);
        x[0] += r.ab;
        x[1] += r.h;
      }
      for (final p in (home ? s.homeAppeared : s.awayAppeared)) {
        final row = box[p.registeredName];
        final st = p.seasonStats;
        final rr = risp[p.registeredName];
        if (rr != null) {
          st.rispAB += rr[0];
          st.rispH += rr[1];
        }
        if (row is! Map) continue;
        final ab = (row['ab'] ?? 0) as int, h = (row['h'] ?? 0) as int, bb = (row['bb'] ?? 0) as int, hr = (row['hr'] ?? 0) as int;
        final hp = hbp[p.registeredName] ?? 0;
        final pa = ab + bb + hp > 0;
        p.streakStep('play', true, d);
        if (pa) {
          final dayStr = '${d.year}年${d.month}月${d.day}日';
          final obCur = (p.streaks['onBase']?['cur'] as num?)?.toInt() ?? 0;
          final hrCur = (p.streaks['hr']?['cur'] as num?)?.toInt() ?? 0;
          final onBaseHit = h + bb + hp > 0;
          if (!onBaseHit && obCur >= 15) p.honors.add('$dayStr $obCur試合連続出塁');
          if (hr == 0 && hrCur >= 4) p.honors.add('$dayStr $hrCur試合連続本塁打');
          p.streakStep('hit', h > 0, d);
          p.streakStep('onBase', onBaseHit, d);
          p.streakStep('hr', hr > 0, d);
        }
        if (hr >= 2) st.multiHR++;
        if (walkoff && home && p.registeredName == lastBatter) st.walkoffs++;
      }
      // 出場しなかった野手は連続試合出場が途切れる
      final appeared = {for (final p in (home ? s.homeAppeared : s.awayAppeared)) p.id};
      for (final p in t.players) {
        if (!p.isPitcher && !appeared.contains(p.id)) p.streakStep('play', false, d);
      }
      // 投手
      final ps = home ? s.homePitchers : s.awayPitchers;
      final prow = (s.boxScore[home ? 'homePitcher' : 'awayPitcher'] as Map?) ?? const {};
      for (var i = 0; i < ps.length; i++) {
        final p = ps[i];
        final row = prow[p.registeredName];
        final er = row is Map ? (row['er'] ?? 0) as int : 0, so = row is Map ? (row['so'] ?? 0) as int : 0;
        final outs = s.pitcherOuts[p.id] ?? 0;
        final dayStr = '${d.year}年${d.month}月${d.day}日';
        final prevScOuts = (p.streaks['scoreless']?['cur'] as num?)?.toInt() ?? 0;
        final prevScGames = (p.streaks['scorelessGames']?['cur'] as num?)?.toInt() ?? 0;
        if (er > 0) {
          if (prevScGames >= 10) p.honors.add('$dayStr $prevScGames試合連続無失点');
          if (prevScOuts >= 60) p.honors.add('$dayStr ${prevScOuts ~/ 3}イニング連続無失点');
          if (p.seasonStats.earnedRuns == er && prevScOuts >= 45) {
            p.honors.add('$dayStr 開幕から${prevScOuts ~/ 3}イニング連続無失点');
          }
        }
        p.streakStep('scoreless', er == 0, d, add: outs);
        p.streakStep('scorelessGames', er == 0, d);
        if (i == 0) {
          if (outs >= 18 && er <= 3) p.seasonStats.qs++;
        } else {
          p.streakStep('relief', er == 0, d);
        }
        if (so >= 10) p.seasonStats.tenK++;
      }
    }
  }

  /// 以前のセーブ：今季の1軍・公式戦の実況ログとボックススコアから、記録していなかったものを組み立て直す（一度だけ）
  ///  ・エラーで出塁したのに安打に数えていた分を、打者・投手・チームの安打から引く
  ///  ・得点圏の打数と安打、連続記録（日付つき）、2本塁打以上の試合・サヨナラ打・QS・2桁奪三振
  ///  ・スコアボードの失策（E）とチームの盗塁の数（ボックススコアに無い試合）
  void rebuildSeasonRecords() {
    final global = <String, Player?>{};
    for (final t in teams) {
      for (final p in t.players) {
        global[p.registeredName] = global.containsKey(p.registeredName) ? null : p;
        p.streaks = {};
        final st = p.seasonStats;
        st.rispAB = 0;
        st.rispH = 0;
        st.multiHR = 0;
        st.walkoffs = 0;
        st.qs = 0;
        st.tenK = 0;
      }
    }
    final games = [
      for (final m in matches)
        if (m.homeScore != null && (m.matchType == 'LEAGUE' || m.matchType == 'INTERLEAGUE') && m.boxScore != null) m
    ]..sort((a, b) => a.date.compareTo(b.date));
    final head = RegExp(r'^【(\d+)回(表|裏)');
    final paRe = RegExp(r'^(.+?) (先発|救援) (.+?) vs (.+) (\d+)番 (.+)$');
    final pitchRe = RegExp(r'^\d+球目');
    final bracketRe = RegExp(r'\[([^\]]*)\]\s*$');
    for (final m in games) {
      final home = teamById(m.homeTeamId), away = teamById(m.awayTeamId);
      if (home == null || away == null) continue;
      Player? find(Team t, String name) => t.players.where((x) => x.registeredName == name).firstOrNull ?? global[name];
      final box = m.boxScore!;
      final log = m.playByPlay ?? const <String>[];
      // ---- 実況ログを打席ごとに ----
      var top = true;
      var bat = '', pit = '', lastLine = '';
      var risp = false, firstPitch = true;
      var hE = 0, aE = 0, hSb = 0, aSb = 0;
      final rispAB = <String, int>{}, rispH = <String, int>{}, hbp = <String, int>{};
      var lastBatHome = false;
      var lastBat = '';
      void endPa() {
        if (bat.isEmpty || lastLine.isEmpty) return;
        final l = lastLine;
        final key = '$top|$bat';
        final isHit = !l.contains('エラー') && (l.contains('ヒット') || l.contains('ツーベース') || l.contains('スリーベース') || l.contains('ホームラン'));
        final noAb = l.contains('四球') || l.contains('死球') || l.contains('敬遠') || l.contains('犠牲フライ') || l.contains('犠打') || l.contains('送りバント');
        if (l.contains('死球')) hbp[key] = (hbp[key] ?? 0) + 1;
        if (risp && !noAb) {
          rispAB[key] = (rispAB[key] ?? 0) + 1;
          if (isHit) rispH[key] = (rispH[key] ?? 0) + 1;
        }
        // エラーで出塁：以前は安打に数えていたので引く
        if (l.contains('エラー出塁')) {
          final bt = top ? away : home, pt = top ? home : away;
          final b = find(bt, bat), p = find(pt, pit);
          if (b != null && b.seasonStats.hits > 0) b.seasonStats.hits--;
          if (p != null && p.seasonStats.hitsAllowed > 0) p.seasonStats.hitsAllowed--;
          final row = (box[top ? 'awayBatters' : 'homeBatters'] as Map?)?[bat];
          if (row is Map && ((row['h'] ?? 0) as int) > 0) row['h'] = (row['h'] as int) - 1;
          if (top) {
            if ((m.awayHits ?? 0) > 0) m.awayHits = m.awayHits! - 1;
          } else {
            if ((m.homeHits ?? 0) > 0) m.homeHits = m.homeHits! - 1;
          }
        }
        lastBatHome = !top;
        lastBat = bat;
      }

      for (final l in log) {
        final h = head.firstMatch(l);
        if (h != null) {
          endPa();
          bat = '';
          lastLine = '';
          top = h.group(2) == '表';
          continue;
        }
        final pa = paRe.firstMatch(l);
        if (pa != null) {
          endPa();
          pit = pa.group(3)!;
          bat = pa.group(6)!;
          risp = false;
          firstPitch = true;
          lastLine = '';
          continue;
        }
        if (l.contains('盗成功')) {
          if (top) {
            aSb++;
          } else {
            hSb++;
          }
        }
        if (l.contains('エラー')) {
          if (top) {
            hE++;
          } else {
            aE++;
          }
        }
        if (pitchRe.hasMatch(l) || l.startsWith('敬遠')) {
          if (firstPitch) {
            final br = bracketRe.firstMatch(l)?.group(1) ?? '';
            risp = br.contains('2塁') || br.contains('3塁');
            firstPitch = false;
          }
          lastLine = l;
        }
      }
      endPa();
      box['homeE'] ??= hE;
      box['awayE'] ??= aE;
      box['homeSB'] ??= hSb;
      box['awaySB'] ??= aSb;
      final walkoff = log.any((l) => l.contains('サヨナラ')) && (m.homeScore ?? 0) > (m.awayScore ?? 0);
      // ---- ボックススコアから、選手ごとの記録 ----
      for (final side in [true, false]) {
        final t = side ? home : away;
        final topKey = !side; // 表の攻撃＝ビジター
        final rows = (box[side ? 'homeBatters' : 'awayBatters'] as Map?) ?? const {};
        final appeared = <String>{};
        for (final e in rows.entries) {
          final p = find(t, e.key as String);
          if (p == null || e.value is! Map) continue;
          final v = e.value as Map;
          final ab = (v['ab'] ?? 0) as int, hh = (v['h'] ?? 0) as int, bb = (v['bb'] ?? 0) as int, hr = (v['hr'] ?? 0) as int;
          final key = '$topKey|${e.key}';
          final hp = hbp[key] ?? 0;
          appeared.add(p.id);
          p.streakStep('play', true, m.date);
          if (ab + bb + hp > 0) {
            p.streakStep('hit', hh > 0, m.date);
            p.streakStep('onBase', hh + bb + hp > 0, m.date);
            p.streakStep('hr', hr > 0, m.date);
          }
          if (hr >= 2) p.seasonStats.multiHR++;
          p.seasonStats.rispAB += rispAB[key] ?? 0;
          p.seasonStats.rispH += rispH[key] ?? 0;
          if (walkoff && side && lastBatHome && e.key == lastBat) p.seasonStats.walkoffs++;
        }
        for (final p in t.players) {
          if (!p.isPitcher && !appeared.contains(p.id) && t.roster1G.contains(p.id)) p.streakStep('play', false, m.date);
        }
        final prow = (box[side ? 'homePitcher' : 'awayPitcher'] as Map?) ?? const {};
        var i = 0;
        for (final e in prow.entries) {
          final p = find(t, e.key as String);
          final v = e.value;
          if (p != null && v is Map) {
            final er = (v['er'] ?? 0) as int, so = (v['so'] ?? 0) as int;
            final ip = '${v['ip'] ?? '0'}'.split('.');
            final outs = (int.tryParse(ip[0]) ?? 0) * 3 + (ip.length > 1 ? int.tryParse(ip[1]) ?? 0 : 0);
            p.streakStep('scoreless', er == 0, m.date, add: outs);
            if (i == 0) {
              if (outs >= 18 && er <= 3) p.seasonStats.qs++;
            } else {
              p.streakStep('relief', er == 0, m.date);
            }
            if (so >= 10) p.seasonStats.tenK++;
          }
          i++;
        }
      }
    }
    // 以前の連続試合安打・出場の数も、組み立て直した値に合わせる
    for (final p in teams.expand((t) => t.players)) {
      final h = p.streaks['hit'], pl = p.streaks['play'];
      if (h != null) {
        p.hitStreak = (h['cur'] ?? 0) as int;
        p.hitStreakBest = max(p.hitStreakBest, (h['best'] ?? 0) as int);
      }
      if (pl != null) {
        p.playStreak = (pl['cur'] ?? 0) as int;
        p.playStreakBest = max(p.playStreakBest, (pl['best'] ?? 0) as int);
      }
    }
  }

  /// 節目の記録（その試合で total がしきい値を超えたら、お知らせと記録）。first：プロ初（初安打・初本塁打・初勝利など）も残す
  ///  記録は「2026年6月3日 通算100本塁打達成」の形で、選手の経歴に残る
  void _milestone(Player p, Team t, DateTime d, String label, int total, int gained, List<int> marks, {bool first = true}) {
    if (gained <= 0) return;
    final day = '${d.year}年${d.month}月${d.day}日';
    // プロ初の記録は年表（_gameFirsts）に書く
    for (final m in marks) {
      if (total >= m && total - gained < m) {
        final text = '通算$m$label';
        p.honors.add('$day $text達成（${teamShort(t)}）');
        _chron(d, t.id, 'milestone', '${p.registeredName}が$text達成。', pid: p.id, pt: '$text達成。');
        _addNews(['${p.registeredName}（${teamShort(t)}）が$textを達成！']);
      }
    }
  }

  // ───────── 引退した選手・殿堂入り ─────────

  /// 引退した選手の記録を残す（1軍で30試合以上の選手。歴代記録と殿堂入りの投票に使う）
  void _keepRetiree(Player p, Team t, int year) {
    if (retirees.any((e) => e['id'] == p.id)) return; // 引退した選手はすべて残す（OB の経歴・年度別成績）
    retirees.add({
      'id': p.id, 'name': p.registeredName, 'team': t.id, 'teamName': teamShort(t), 'year': year, 'age': p.age, 'proYears': p.proYears,
      'draftInfo': p.draftInfo, 'moves': List<String>.from(p.moves), 'uniform': p.uniformText,
      'pitcher': p.isPitcher, 'pos': p.mainPosition, 'career': p.career.toJson(), 'honors': List<String>.from(p.honors),
      'hitStreakBest': p.hitStreakBest, 'playStreakBest': p.playStreakBest, 'ballots': 0, 'hof': false,
    });
  }

  /// 殿堂入りの点数（通算成績・タイトル・表彰から。100点が満票の目安）
  static double hofScore(Map<String, dynamic> e) {
    final c = PlayerStats.fromJson(Map<String, dynamic>.from(e['career'] as Map));
    final honors = List<String>.from(e['honors'] as List? ?? const []);
    int count(String w) => honors.where((h) => h.contains(w)).length;
    final titles = honors.where((h) => !h.contains('月間MVP') && !h.contains('ベストナイン') && !h.contains('ゴールデングラブ') && !h.contains('達成') && !h.contains('サイクル') && !h.contains('ノーヒット') && !h.contains('完全試合') && !h.contains('MVP') && !h.contains('新人王') && !h.contains('プロ初')).length;
    double v;
    if (e['pitcher'] == true) {
      v = c.wins / 200 * 45 + c.saves / 250 * 35 + c.pitcherStrikeouts / 2500 * 15 + count('沢村賞') * 8;
    } else {
      v = c.hits / 2000 * 40 + c.homeRuns / 400 * 30 + c.stolenBases / 400 * 10 + (c.atBats >= 4000 ? (c.battingAverage - 0.270) * 200 : 0);
    }
    v += titles * 4 + count('MVP') * 8 + count('ベストナイン') * 2.5 + count('ゴールデングラブ') * 1.2 + count('月間MVP') * 0.6;
    return v;
  }

  /// 殿堂入りの投票（毎年のシーズンの終わり）。引退から5年たった選手が対象。得票率75%以上で殿堂入り、15回まで
  void _hallOfFameVote(int year) {
    final r = Random(year * 4241);
    for (final e in retirees) {
      if (e['hof'] == true) continue;
      final ry = (e['year'] as num).toInt();
      final ballots = (e['ballots'] as num? ?? 0).toInt();
      if (year - ry < 5 || ballots >= 15) continue;
      final score = hofScore(e);
      if (score < 25 && ballots == 0) {
        e['ballots'] = 15; // 候補にならない（1回目に5%未満と同じ扱い）
        continue;
      }
      final pct = (score * 0.95 + ballots * 1.5 + (r.nextDouble() - 0.5) * 16).clamp(0.0, 100.0);
      e['ballots'] = ballots + 1;
      e['lastPct'] = (pct * 10).round() / 10;
      if (pct >= 75) {
        e['hof'] = true;
        e['hofYear'] = year;
        _addNews(['殿堂入り：${e['name']}（元${e['teamName']}）が得票率${e['lastPct']}%で選ばれました']);
      } else if (pct < 5) {
        e['ballots'] = 15; // 得票率5%未満は候補から外れる
      }
    }
  }

  // ───────── 自分の戦績 ─────────

  /// シーズンの終わりに、自分（監督）の戦績を残す
  void _recordMyCareer(int year, Map<String, int> ranks, Map<String, List<int>> records, String? championId) {
    final t = myTeam;
    if (t == null) return;
    final rec = records[t.id] ?? const [0, 0, 0];
    myCareer.removeWhere((e) => e['year'] == year);
    myCareer.add({
      'year': year, 'team': t.id, 'teamName': t.name, 'league': t.league,
      'w': rec[0], 'l': rec[1], 'd': rec[2], 'rank': ranks[t.id] ?? 0,
      'pennant': ranks[t.id] == 1, 'champion': championId == t.id,
    });
  }
}
