part of 'app_state.dart';

/// 以前のセーブのデータの修復・作り直し（読み込み時に1度だけ行うもの）
extension RepairOps on AppState {
  /// v1.0.4.test：以前の版（成長が速い）で作ったスロット1の選手に、成長をゆるめた分の差を全盛期までの年数ぶん上乗せし、45 より低い能力を 45 にする（1度だけ。直前に控えを残す）
  bool _growthGapBoostV1(Map<String, String> kv, Map<String, String> dirtyKv) {
    if (kv['growthGapV1'] == '1') return false;
    dirtyKv['growthGapV1'] = '1';
    if (slot != 1) return false;
    var n = 0, sum = 0;
    for (final p in [...teams.expand((t) => t.players), ...freeAgents.map((f) => f.player), ...prospects.map((x) => x.player)]) {
      final c = GrowthGap.apply(p);
      if (c > 0) {
        n++;
        sum += c;
      }
    }
    if (n == 0) return false;
    _preCache = null;
    _requestBackup('成長の差の上乗せの前');
    _addNews(['成長の仕組みの変更に合わせて、$n人の能力を上乗せしました（全盛期までの成長の差・45未満は45に）']);
    debugPrint('GROWTH GAP: $n players, +$sum');
    return true;
  }

  /// 推定の通算成績を作り直す（一度だけ）：新しい推定 ＋ ゲームの中で終わったシーズンの成績
  Future<void> _fixCareerEstimates() async {
    if (_careerV2) return;
    try {
      final rows = await (db.select(db.seasonRecords)..where((t) => t.kind.equals('player'))).get();
      final hist = <String, List<PlayerStats>>{};
      for (final r in rows) {
        final j = jsonDecode(r.json) as Map<String, dynamic>;
        if (j['stats'] is Map) hist.putIfAbsent(r.refId, () => []).add(PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)));
      }
      var n = 0;
      for (final p in [...teams.expand((t) => t.players), ...freeAgents.map((f) => f.player)]) {
        if (!p.careerEstimated) continue;
        final h = hist[p.id] ?? const <PlayerStats>[];
        final c = CareerEngine.estimate(p, doneSeasons: h.length);
        for (final st in h) {
          c.add(st);
        }
        p.career = c;
        n++;
      }
      _careerV2 = true;
      debugPrint('CAREER REBUILT: $n');
      saveData();
    } catch (e) {
      debugPrint('CAREER FIX ERROR: $e');
    }
  } // 以前のセーブ：今季の勝敗・セーブ・ホールド・自責点を今の規則で付け直す // 以前のセーブ：登板数・先発数を試合の記録から数え直す（読み込みの最後に行う）

  Future<Map<String, List<PreYear>>> _buildPreCareers() async {
    final rows = await (db.select(db.seasonRecords)..where((t) => t.kind.equals('player'))).get();
    final hist = <String, PlayerStats>{};
    final firstTeam = <String, (int, String)>{};
    var gameStart = min(startYear, 2026);
    for (final r in rows) {
      if (r.season < gameStart) gameStart = r.season;
      final j = jsonDecode(r.json) as Map<String, dynamic>;
      final h = hist.putIfAbsent(r.refId, () => PlayerStats());
      if (j['stats'] is Map) h.add(PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)));
      var team = r.teamId;
      final sp = j['splits'];
      if (sp is List) {
        for (final x in sp) {
          if (x is Map && x['stats'] is Map) h.add(PlayerStats.fromJson(Map<String, dynamic>.from(x['stats'] as Map)));
        }
        if (sp.isNotEmpty && sp.first is Map) team = '${(sp.first as Map)['team']}';
      }
      final ts = j['teams'];
      if ((sp is! List || sp.isEmpty) && ts is List && ts.isNotEmpty) team = '${ts.first}';
      final f = firstTeam[r.refId];
      if (f == null || r.season < f.$1) firstTeam[r.refId] = (r.season, team);
    }
    final validTeamIds = {for (final t in teams) t.id};
    final preTeamFromChron = <String, String>{};
    final fromY = chronFirstYear == 0 ? gameStart : chronFirstYear;
    final cutoff = DateTime(gameStart, 4, 1);
    for (var y = fromY; y <= gameStart; y++) {
      for (final e in await chronicleOf(y)) {
        if (e['k'] != 'leave') continue;
        final pid = e['pid'] as String?;
        final tid = e['team'] as String?;
        final ds = e['d'] as String?;
        if (pid == null || tid == null || ds == null || !validTeamIds.contains(tid)) continue;
        final dt = DateTime.tryParse(ds);
        if (dt != null && !dt.isAfter(cutoff)) preTeamFromChron.putIfAbsent(pid, () => tid);
      }
    }
    final players = <(Player, String)>[
      for (final t in teams) for (final p in t.players) (p, t.id),
      for (final fa in freeAgents) (fa.player, fa.fromTeamId),
      if (otherWorld != null)
        for (final ot in otherWorld!.teams)
          for (final p in ot.players)
            if (otherWorld!.fromNpb.containsKey(p.id) || p.career.games > 0 || p.career.pitchApps > 0)
              (
                p,
                () {
                  final note = otherWorld!.fromNpb[p.id] ?? '';
                  final m = RegExp(r'（元(.+?)）').firstMatch(note);
                  final short = m?.group(1);
                  final t = short == null ? null : teams.where((x) => teamShort(x) == short || x.name == short).firstOrNull;
                  return firstTeam[p.id]?.$2 ?? preTeamFromChron[p.id] ?? t?.id ?? '';
                }(),
              ),
    ];
    final byId = {for (final (p, _) in players) p.id: p};
    final leagueOf = {for (final t in teams) t.id: t.league};
    // すでに終了したシーズンのタイトル外1位記録（二塁打・三塁打・四球・長打率・OPS・三振・最多登板）を既存セーブにも補完
    final seasonPool = <String, List<(Player, PlayerStats)>>{};
    for (final r in rows) {
      final p = byId[r.refId];
      final lg = leagueOf[r.teamId];
      if (p == null || (lg != 'CL' && lg != 'PL')) continue;
      final j = jsonDecode(r.json) as Map<String, dynamic>;
      final st = PlayerStats();
      if (j['stats'] is Map) st.add(PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)));
      final sp = j['splits'];
      if (sp is List) {
        for (final x in sp) {
          if (x is Map && x['stats'] is Map) st.add(PlayerStats.fromJson(Map<String, dynamic>.from(x['stats'] as Map)));
        }
      }
      seasonPool.putIfAbsent('${r.season}|$lg', () => []).add((p, st));
    }
    for (final e in seasonPool.entries) {
      final season = int.parse(e.key.split('|').first);
      final list = e.value;
      final maxG = list.map((x) => x.$2.games).fold<int>(143, max);
      final qPa = (maxG * 3.1).floor();
      final hit = list.where((x) => !x.$1.isPitcher && x.$2.plateAppearances > 0).toList();
      final qHit = hit.where((x) => x.$2.plateAppearances >= qPa).toList();
      final pit = list.where((x) => x.$1.isPitcher && x.$2.apps > 0).toList();
      void backfill(String label, List<(Player, PlayerStats)> pool, num Function(PlayerStats) f) {
        if (pool.isEmpty) return;
        if (list.any((x) => x.$1.honors.any((h) => h.startsWith('$season年') && h.contains(label)))) return;
        final best = pool.map((x) => f(x.$2)).reduce(max);
        if (best <= 0) return;
        for (final (p, st) in pool) {
          if (f(st) == best) p.honors.add('$season年 $label');
        }
      }
      backfill('最多二塁打', hit, (s) => s.doubles);
      backfill('最多三塁打', hit, (s) => s.triples);
      backfill('最多四球', hit, (s) => s.walks);
      backfill('最高長打率', qHit, (s) => s.slg);
      backfill('最高OPS', qHit, (s) => s.ops);
      backfill('最多三振', hit, (s) => s.strikeouts);
      backfill('最多登板', pit, (s) => s.apps);
    }
    final out = <String, List<PreYear>>{};
    for (final (p, tid) in players) {
      final pre = PlayerStats()..add(p.career);
      final h = hist[p.id];
      final rest = h == null ? pre : _minusStats(pre, h);
      final entry = startYear - p.proYears + 1;
      final years = gameStart - entry;
      if (years <= 0 || p.joinedInGame) continue; // ゲーム開始後に入団した選手には、開始前の年度は無い（ありもしない年を推定しない）
      if (rest.games <= 0 && rest.pitchApps <= 0 && p.nationality == '海外') continue;
      final team = preTeamFromChron[p.id] ?? firstTeam[p.id]?.$2 ?? tid;
      final ys = PreCareer.split(p, rest, gameStart - years, years, team);
      if (ys.isNotEmpty) out[p.id] = ys;
    }
    final real = <String>{for (final (p, _) in players) ...p.honors};
    final teamsOf = <String, List<String>>{};
    for (final t in teams) {
      if (t.league == 'CL' || t.league == 'PL') teamsOf.putIfAbsent(t.league, () => []).add(t.shortName.isNotEmpty ? t.shortName : t.name);
    }
    leagueHistory = LeagueHistory.build(out, {for (final (p, _) in players) p.id: p}, (id) => leagueOf[id] ?? '', teamsOf, real);
    for (final ys in out.values) {
      PreCareer.addMilestones(ys);
    }
    return out;
  }

  /// 以前の版の誤り（一度だけ）：ゲームの中で入団した選手に、開始前の推定の通算が足されていたら、
  ///  通算を「ゲームの中の年度別の記録（1軍）の合計」に戻す
  Future<bool> _fixInGameCareers() async {
    var teamChanged = false;
    if (await db.getKv('joinFixV1') != '1') {
      final bad = [for (final t in teams) for (final p in t.players) if (p.careerEstimated && p.joinedInGame) p];
      if (bad.isNotEmpty) {
        final rows = await (db.select(db.seasonRecords)..where((t) => t.kind.equals('player'))).get();
        final hist = <String, PlayerStats>{};
        for (final r in rows) {
          final j = jsonDecode(r.json) as Map<String, dynamic>;
          final h = hist.putIfAbsent(r.refId, () => PlayerStats());
          if (j['stats'] is Map) h.add(PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)));
          final sp = j['splits'];
          if (sp is List) {
            for (final x in sp) {
              if (x is Map && x['stats'] is Map) h.add(PlayerStats.fromJson(Map<String, dynamic>.from(x['stats'] as Map)));
            }
          }
        }
        for (final p in bad) {
          p.career = PlayerStats()..add(hist[p.id] ?? PlayerStats());
          p.careerEstimated = false;
        }
        _preCache = null;
        teamChanged = true;
        debugPrint('CAREER FIX: ${bad.length} players joined in game');
      }
      await db.setKv('joinFixV1', '1');
    }
    if (await db.getKv('foreignProYearsV2') != '1') {
      final re1 = RegExp(r'^外国人選手（(\d{4})年');
      final re2 = RegExp(r'から入団（(\d{4})年）');
      var fixed = 0;
      for (final t in teams) {
        for (final p in t.players) {
          if (!p.joinedInGame) continue;
          final m = re1.firstMatch(p.draftInfo) ?? re2.firstMatch(p.draftInfo);
          if (m == null) continue;
          final y = int.parse(m.group(1)!);
          final expected = max(1, startYear - y + (p.draftInfo.startsWith('外国人選手（') ? 0 : 1));
          if (p.proYears > expected) {
            p.proYears = expected;
            fixed++;
          }
        }
      }
      if (fixed > 0) {
        teamChanged = true;
        debugPrint('FOREIGN PRO YEARS FIX V2: $fixed players');
      }
      await db.setKv('foreignProYearsV2', '1');
    }
    if (await db.getKv('chronNumberFixV2') != '1') {
      if (await migrateChronNumbers()) teamChanged = true;
      await db.setKv('chronNumberFixV2', '1');
    }
    return teamChanged;
  }

  /// 既存セーブ（開発者版スロット1を含む）の年表・背番号変遷を修復する：
  ///  ・オフシーズン（10/31〜開幕前日）の join / reg に書かれた仮背番号を消し、開幕前日の「決定」として揃える
  ///  ・シーズン中（開幕後〜10/30）の join / reg から30日以内の変更は入団時の背番号に統合し、猶予期間中なら numberFreeUntil を復元する
  ///  ・leave（移籍・引退・退団）に当時の確定背番号 'num' を補完し、空き番号変遷へ表示されるようにする
  Future<bool> migrateChronNumbers() async {
    int? parseNum(String s) => s == '00' ? -1 : int.tryParse(s);
    final playerLineRe = RegExp(r'^(\S+)\s+(.+?)\(\d+\)');
    final numTagRe = RegExp(r'\s*背番号(?:は)?(00|\d+)。?');
    final chgRe = RegExp(r'^(\S+)\s+(.+?)の背番号を(00|\d+)から(00|\d+)に変更');
    final decRe = RegExp(r'^(\S+)\s+(.+?)の背番号が(00|\d+)に決定');

    var teamChanged = false;
    // 万一「未定(-2)」のまま保存されていた選手がいれば仮番号を与えて修復
    for (final t in leagueTeams) {
      for (final p in t.players) {
        if (p.uniformNumber <= -2) {
          p.uniformNumber = RosterEngine.freeNumber(t, ikusei: p.ikusei);
          p.numberPending = true;
          teamChanged = true;
        }
      }
    }

    final firstY = min(2025, chronFirstYear > 0 ? chronFirstYear : 2026);
    final byYear = <int, List<Map<String, dynamic>>>{};
    for (var y = firstY; y <= startYear; y++) {
      final list = await chronicleOf(y);
      if (list.isNotEmpty || chronYears.containsKey(y)) {
        byYear[y] = [for (final e in list) Map<String, dynamic>.from(e)];
      }
    }
    if (byYear.isEmpty) return teamChanged;

    DateTime openEveFor(int seasonY) {
      if (seasonY == startYear) {
        final fr = _regularRange().$1;
        if (fr != null && fr.year == startYear) {
          return DateUtils.dateOnly(fr).subtract(const Duration(days: 1));
        }
      }
      final list = byYear[seasonY];
      if (list != null) {
        for (final e in list) {
          if (e['k'] != 'number') continue;
          final dt = DateTime.tryParse('${e['d']}');
          if (dt != null && dt.year == seasonY && dt.month == 3 && dt.day >= 18) {
            return DateUtils.dateOnly(dt);
          }
        }
        DateTime? earliestGame;
        for (final e in list) {
          final k = e['k'];
          if (k != 'first' && k != 'manager') continue;
          final dt = DateTime.tryParse('${e['d']}');
          if (dt == null || dt.year != seasonY || (dt.month != 3 && dt.month != 4)) continue;
          final dOnly = DateUtils.dateOnly(dt);
          if (earliestGame == null || dOnly.isBefore(earliestGame)) earliestGame = dOnly;
        }
        if (earliestGame != null) {
          return earliestGame.subtract(const Duration(days: 1));
        }
      }
      return DateTime(seasonY, 3, 25);
    }

    int targetSeasonOf(DateTime dt) =>
        (dt.month >= 11 || (dt.month == 10 && dt.day >= 31)) ? dt.year + 1 : dt.year;

    bool isOffseasonDate(DateTime dt) {
      final sY = targetSeasonOf(dt);
      if (dt.month >= 11 || (dt.month == 10 && dt.day >= 31)) return true;
      return dt.month <= 3 && DateUtils.dateOnly(dt).isBefore(openEveFor(sY));
    }

    // 初期選手（2026年開幕前）と自由契約選手の初期・退団前背番号マップ
    final initByPid = <String, int>{};
    final initByName = <String, int>{};
    for (final t in _initialTeams()) {
      for (final p in t.players) {
        initByPid['${t.id}|${p.id}'] = p.uniformNumber;
        initByName['${t.id}|${p.registeredName}'] = p.uniformNumber;
        initByName['${t.id}|${p.listName}'] = p.uniformNumber;
      }
    }
    final faByPid = <String, int>{
      for (final fa in freeAgents) '${fa.fromTeamId}|${fa.player.id}': fa.player.uniformNumber,
    };

    final currentByPid = <String, (String tid, Player p)>{
      for (final t in leagueTeams)
        for (final p in t.players) p.id: (t.id, p),
    };

    // 全年度の記録を時系列に並べて処理
    final flat = <({int year, int order, Map<String, dynamic> e})>[];
    for (final entry in byYear.entries.toList()..sort((a, b) => a.key.compareTo(b.key))) {
      for (var i = 0; i < entry.value.length; i++) {
        flat.add((year: entry.key, order: i, e: entry.value[i]));
      }
    }
    flat.sort((a, b) {
      final dc = '${a.e['d']}'.compareTo('${b.e['d']}');
      if (dc != 0) return dc;
      final yc = a.year.compareTo(b.year);
      return yc != 0 ? yc : a.order.compareTo(b.order);
    });

    final toRemove = <Map<String, dynamic>>{};
    final toAdd = <(int targetY, Map<String, dynamic> ev)>[];
    final today = DateUtils.dateOnly(currentDate);
    var changed = false;

    String whoKey(Map<String, dynamic> e) {
      final pid = e['pid'] as String?;
      if (pid != null && pid.isNotEmpty) return 'id:$pid';
      final t = '${e['t'] ?? ''}';
      final m = playerLineRe.firstMatch(t) ?? chgRe.firstMatch(t) ?? decRe.firstMatch(t);
      return m == null ? '' : 'nm:${m.group(2)}';
    }

    bool samePlayerAndTeam(Map<String, dynamic> a, String tid, String wKey, String nm) {
      if ('${a['team']}' != tid) return false;
      final k = whoKey(a);
      if (k.isNotEmpty && wKey.isNotEmpty && k == wKey) return true;
      final t = '${a['t'] ?? ''}';
      final m = playerLineRe.firstMatch(t) ?? chgRe.firstMatch(t) ?? decRe.firstMatch(t);
      return m != null && nm.isNotEmpty && m.group(2) == nm;
    }

    // Pass 1: オフシーズンの join / reg から仮背番号を取り除き、シーズン中の30日以内変更を入団記録へ統合する
    for (var i = 0; i < flat.length; i++) {
      final item = flat[i];
      final e = item.e;
      final k = '${e['k'] ?? ''}';
      if (k != 'join' && k != 'reg') continue;
      final dt = DateTime.tryParse('${e['d']}');
      if (dt == null) continue;

      final tid = '${e['team'] ?? ''}';
      final pid = e['pid'] as String?;
      final wKey = whoKey(e);
      final text0 = '${e['t'] ?? ''}';
      final pm = playerLineRe.firstMatch(text0);
      final pos = pm?.group(1) ?? '選手';
      final nm = pm?.group(2) ?? '';

      if (!isOffseasonDate(dt)) {
        // Pass 1b: シーズン中の join / reg（30日以内の変更は入団時の背番号へ統合、猶予期間中なら numberFreeUntil を復元）
        final dtOnly = DateUtils.dateOnly(dt);
        final graceChanges = <({Map<String, dynamic> e, int to})>[];
        for (var j = i + 1; j < flat.length; j++) {
          final je = flat[j].e;
          if (!samePlayerAndTeam(je, tid, wKey, nm)) continue;
          final jdt = DateTime.tryParse('${je['d']}');
          if (jdt == null) continue;
          final jdOnly = DateUtils.dateOnly(jdt);
          final jk = '${je['k'] ?? ''}';
          if (jk == 'leave') break;
          if (jk == 'number') {
            final cm = chgRe.firstMatch('${je['t'] ?? ''}');
            if (cm != null && !jdOnly.isBefore(dtOnly) && jdOnly.difference(dtOnly).inDays <= 30) {
              final to = parseNum(cm.group(4)!);
              if (to != null) graceChanges.add((e: je, to: to));
            }
          }
        }
        if (graceChanges.isNotEmpty) {
          final finalLbl = uniformLabel(graceChanges.last.to);
          final curText = '${e['t'] ?? ''}';
          if (RegExp(r'背番号は(00|\d+)').hasMatch(curText)) {
            e['t'] = curText.replaceFirst(RegExp(r'背番号は(00|\d+)'), '背番号は$finalLbl');
          } else {
            e['t'] = '${curText.endsWith('。') ? curText : '$curText。'}背番号は$finalLbl。';
          }
          final pt0 = e['pt'] as String?;
          if (pt0 != null && pt0.isNotEmpty) {
            if (RegExp(r'背番号(00|\d+)').hasMatch(pt0)) {
              e['pt'] = pt0.replaceFirst(RegExp(r'背番号(00|\d+)'), '背番号$finalLbl');
            } else {
              e['pt'] = '${pt0.endsWith('。') ? pt0 : '$pt0。'}背番号$finalLbl。';
            }
          }
          for (final gc in graceChanges) {
            toRemove.add(gc.e);
          }
          changed = true;
        }
        if (tid == myTeamId && pid != null && !today.isBefore(dtOnly) && today.difference(dtOnly).inDays <= 30) {
          final cur = currentByPid[pid];
          if (cur != null && cur.$1 == tid && !cur.$2.numberPending && cur.$2.numberFreeUntil.isEmpty) {
            cur.$2.numberFreeUntil = ChronicleOps.ymd(dtOnly.add(const Duration(days: 30)));
            teamChanged = true;
          }
        }
        continue;
      }

      int? tempNum;
      final mTag = numTagRe.firstMatch(text0);
      if (mTag != null) {
        tempNum = parseNum(mTag.group(1)!);
        final stripped = text0.replaceFirst(numTagRe, '').trimRight();
        e['t'] = stripped.endsWith('。') ? stripped : '$stripped。';
        final pt0 = e['pt'] as String?;
        if (pt0 != null && pt0.isNotEmpty) {
          final strippedPt = pt0.replaceFirst(numTagRe, '').trimRight();
          e['pt'] = strippedPt.endsWith('。') ? strippedPt : '$strippedPt。';
        }
        changed = true;
      }

      final seasonY = targetSeasonOf(dt);
      final eve = openEveFor(seasonY);
      final eveStr = ChronicleOps.ymd(eve);
      final targetAddY = byYear.containsKey(eve.year)
          ? eve.year
          : (eve.year <= startYear ? eve.year : item.year);

      var hasDecide = false;
      var supersededBeforeEve = false;
      var hasLaterTeamEvent = false;
      final changeItems = <({int year, Map<String, dynamic> e, int from, int to})>[];
      var leftBeforeEve = false;
      int? postEveFrom;
      int? leaveAfterEveNum;

      for (var j = i + 1; j < flat.length; j++) {
        final je = flat[j].e;
        if (!samePlayerAndTeam(je, tid, wKey, nm)) continue;
        final jdt = DateTime.tryParse('${je['d']}');
        if (jdt == null) continue;
        final jdOnly = DateUtils.dateOnly(jdt);
        final jk = '${je['k'] ?? ''}';
        final jtext = '${je['t'] ?? ''}';
        if (jk == 'leave') {
          hasLaterTeamEvent = true;
          if (jdOnly.isBefore(eve)) {
            leftBeforeEve = true;
          } else {
            leaveAfterEveNum ??= (je['num'] as num?)?.toInt();
          }
          break;
        }
        if (jk == 'join' || jk == 'reg') {
          hasLaterTeamEvent = true;
          if (!jdOnly.isAfter(eve)) supersededBeforeEve = true;
          break;
        }
        if (jk == 'number') {
          final dm = decRe.firstMatch(jtext);
          if (dm != null && !jdOnly.isAfter(eve)) {
            if (hasDecide) {
              toRemove.add(je);
              changed = true;
            }
            hasDecide = true;
            continue;
          }
          final cm = chgRe.firstMatch(jtext);
          if (cm != null) {
            final f = parseNum(cm.group(3)!), t = parseNum(cm.group(4)!);
            if (!jdOnly.isAfter(eve) && f != null && t != null) {
              changeItems.add((year: flat[j].year, e: je, from: f, to: t));
            } else if (jdOnly.isAfter(eve) && f != null && postEveFrom == null) {
              postEveFrom = f;
            }
          }
        }
      }

      if (hasDecide || supersededBeforeEve) {
        // すでに決定があるか、同じ開幕前日までに支配下登録等で上書きされる場合、途中の仮変更イベントは除去
        for (final c in changeItems) {
          toRemove.add(c.e);
          changed = true;
        }
        continue;
      }

      if (changeItems.isNotEmpty) {
        final last = changeItems.last;
        for (var idx = 0; idx < changeItems.length - 1; idx++) {
          toRemove.add(changeItems[idx].e);
        }
        final toLabel = uniformLabel(last.to);
        last.e['d'] = eveStr;
        last.e['t'] = '$pos $nmの背番号が$toLabelに決定。';
        last.e['pt'] = '背番号が$toLabelに決定。';
        if (last.year != targetAddY) {
          toRemove.add(last.e);
          toAdd.add((targetAddY, Map<String, dynamic>.from(last.e)));
        }
        changed = true;
        continue;
      }

      if (leftBeforeEve) continue;

      if (!today.isBefore(eve)) {
        // すでにそのシーズンの開幕前日を通過済み → 開幕前日に決定イベントを補完（別年次の再入団・移籍と混同しないよう tempNum を優先）
        int? resolved = postEveFrom ?? leaveAfterEveNum ?? tempNum;
        if (resolved == null && !hasLaterTeamEvent && pid != null) {
          final cur = currentByPid[pid];
          if (cur != null && cur.$1 == tid && !cur.$2.numberPending) {
            resolved = cur.$2.uniformNumber;
          }
        }
        if (resolved != null) {
          final lbl = uniformLabel(resolved);
          toAdd.add((targetAddY, {
            'd': eveStr,
            'team': tid,
            'k': 'number',
            't': '$pos $nmの背番号が$lblに決定。',
            if (pid != null && pid.isNotEmpty) 'pid': pid,
            'pt': '背番号が$lblに決定。',
          }));
          changed = true;
        }
      } else if (pid != null) {
        final cur = currentByPid[pid];
        if (cur != null && cur.$1 == tid) {
          if (!cur.$2.numberPending) {
            cur.$2.numberPending = true;
            teamChanged = true;
          }
          if (cur.$2.numberFreeUntil.isNotEmpty) {
            cur.$2.numberFreeUntil = '';
            teamChanged = true;
          }
        }
      }
    }

    if (toRemove.isNotEmpty) {
      for (final list in byYear.values) {
        list.removeWhere((e) => toRemove.contains(e));
      }
    }
    for (final (y, ev) in toAdd) {
      byYear.putIfAbsent(y, () => []).add(ev);
    }

    // Pass 2: 再度並べ替えてから、過去の leave イベントへ確定背番号 'num' を補完
    final flat2 = <({int year, int order, Map<String, dynamic> e})>[];
    for (final entry in byYear.entries.toList()..sort((a, b) => a.key.compareTo(b.key))) {
      for (var i = 0; i < entry.value.length; i++) {
        flat2.add((year: entry.key, order: i, e: entry.value[i]));
      }
    }
    flat2.sort((a, b) {
      final dc = '${a.e['d']}'.compareTo('${b.e['d']}');
      if (dc != 0) return dc;
      final yc = a.year.compareTo(b.year);
      return yc != 0 ? yc : a.order.compareTo(b.order);
    });

    final tracked = <String, int>{}; // tid|who -> number
    final activeHolders = <String, Map<int, String>>{}; // tid -> {number -> tk}
    final pendingWho = <String>{}; // tid|who (仮番号で確定前の選手)

    String trackKey(String tid, Map<String, dynamic> e, String nm) {
      final pid = e['pid'] as String?;
      return (pid != null && pid.isNotEmpty) ? '$tid|id:$pid' : '$tid|nm:$nm';
    }

    for (final item in flat2) {
      final e = item.e;
      final tid = '${e['team'] ?? ''}';
      final k = '${e['k'] ?? ''}';
      final text = '${e['t'] ?? ''}';
      final pm = playerLineRe.firstMatch(text) ?? chgRe.firstMatch(text) ?? decRe.firstMatch(text);
      final nm = pm?.group(2) ?? '';
      final tk = trackKey(tid, e, nm);
      final holders = activeHolders.putIfAbsent(tid, () => {});

      if (k == 'join' || k == 'reg') {
        final m = RegExp(r'背番号は(00|\d+)').firstMatch(text);
        if (m != null) {
          final n = parseNum(m.group(1)!);
          if (n != null) {
            tracked[tk] = n;
            tracked['$tid|nm:$nm'] = n;
            holders[n] = tk;
            pendingWho.remove(tk);
            pendingWho.remove('$tid|nm:$nm');
          }
        } else {
          pendingWho.add(tk);
          if (nm.isNotEmpty) pendingWho.add('$tid|nm:$nm');
        }
      } else if (k == 'number') {
        final cm = chgRe.firstMatch(text);
        if (cm != null) {
          final from = parseNum(cm.group(3)!), to = parseNum(cm.group(4)!);
          if (from != null && (holders[from] == tk || (nm.isNotEmpty && holders[from] == '$tid|nm:$nm'))) {
            holders.remove(from);
          }
          if (to != null) {
            tracked[tk] = to;
            tracked['$tid|nm:$nm'] = to;
            holders[to] = tk;
            pendingWho.remove(tk);
            pendingWho.remove('$tid|nm:$nm');
          }
        } else {
          final dm = decRe.firstMatch(text);
          if (dm != null) {
            final n = parseNum(dm.group(3)!);
            if (n != null) {
              tracked[tk] = n;
              tracked['$tid|nm:$nm'] = n;
              holders[n] = tk;
              pendingWho.remove(tk);
              pendingWho.remove('$tid|nm:$nm');
            }
          }
        }
      } else if (k == 'leave') {
        final wasPending = pendingWho.remove(tk) || pendingWho.remove('$tid|nm:$nm');
        final trackedNum = tracked.remove(tk) ?? tracked.remove('$tid|nm:$nm');
        void clearHolder(int numVal) {
          if (holders[numVal] == tk || (nm.isNotEmpty && holders[numVal] == '$tid|nm:$nm')) {
            holders.remove(numVal);
          }
        }
        if (trackedNum != null) {
          if (!wasPending && e['num'] == null) {
            e['num'] = trackedNum;
            changed = true;
          }
          clearHolder(trackedNum);
        } else if (!wasPending && e['num'] == null) {
          final pid = e['pid'] as String?;
          final n = (pid != null ? faByPid['$tid|$pid'] : null) ??
              (pid != null ? initByPid['$tid|$pid'] : null) ??
              (nm.isNotEmpty ? initByName['$tid|$nm'] : null);
          final heldBy = n == null ? null : holders[n];
          if (n != null && (heldBy == null || heldBy == tk || (nm.isNotEmpty && heldBy == '$tid|nm:$nm'))) {
            e['num'] = n;
            changed = true;
            clearHolder(n);
          }
        } else if (e['num'] is num) {
          clearHolder((e['num'] as num).toInt());
        }
      }
    }

    if (!changed) return teamChanged;

    for (final entry in byYear.entries) {
      final list = entry.value;
      final indexed = [for (var i = 0; i < list.length; i++) (i, list[i])];
      indexed.sort((a, b) {
        final dc = '${a.$2['d']}'.compareTo('${b.$2['d']}');
        return dc != 0 ? dc : a.$1.compareTo(b.$1);
      });
      final sorted = [for (final x in indexed) x.$2];
      chronYears[entry.key] = sorted;
      if (chronFirstYear == 0 || entry.key < chronFirstYear) chronFirstYear = entry.key;
      await db.setKv('chron_${entry.key}', jsonEncode(sorted));
    }
    debugPrint('CHRON NUMBER FIX V2: migrated chronicles');
    return true;
  }

  /// a − b（0未満は0。守備位置ごとの値も）
  PlayerStats _minusStats(PlayerStats a, PlayerStats b) {
    final ja = a.toJson(), jb = b.toJson();
    final o = <String, dynamic>{};
    // 数・数の並び（ゾーン別など）・それらの表を、要素ごとに引く（0未満は0）
    dynamic minus(dynamic x, dynamic y) {
      if (x is int) return max(0, x - (y is int ? y : 0));
      if (x is List) {
        final yl = y is List ? y : const [];
        return [for (var i = 0; i < x.length; i++) minus(x[i], i < yl.length ? yl[i] : 0)];
      }
      if (x is Map) {
        final ym = y is Map ? y : const {};
        return {for (final e in x.entries) e.key: minus(e.value, ym[e.key])};
      }
      return x;
    }

    ja.forEach((k, v) {
      if (v is int) o[k] = minus(v, jb[k]);
      if (v is Map) {
        final m = minus(v, jb[k]) as Map;
        m.removeWhere((_, x) => x is int && x <= 0);
        o[k] = m;
      }
      if (v is List) o[k] = minus(v, jb[k]);
    });
    return PlayerStats.fromJson(o);
  }

  /// 以前のセーブ：同じ ID の選手が2球団にいたら直す。
  ///  ・同じ選手（名前と入団の記録が同じ）が二重に入っている → 1球団だけに残す（自球団 → ドラフトの記録の球団 → 先の球団）
  ///  ・別の選手が同じ ID を持っている（同じ年のドラフト候補が作り直されたときに起きた）→ 後の球団の選手に新しい ID を振る。
  ///    球団の中の打順・ローテ・登録などの ID もまとめて置き換える（選手はどこからも消さない）
  void _fixDuplicatePlayers() {
    // 同じ球団の中で2人が同じ ID：2人目に新しい ID（打順などの参照は1人目のまま）
    final used = <String>{for (final t in teams) for (final p in t.players) p.id};
    for (final t in teams) {
      final seen = <String>{};
      for (var i = 0; i < t.players.length; i++) {
        final p = t.players[i];
        if (seen.add(p.id)) continue;
        var n = 0;
        String nid;
        do {
          nid = '${p.id}_s${++n}';
        } while (used.contains(nid));
        used.add(nid);
        t.players[i] = Player.fromJson({...p.toJson(), 'id': nid});
        debugPrint('DUP IN TEAM: ${p.registeredName}（${t.name}） ${p.id} → $nid');
      }
    }
    // 自由契約の一覧の選手が、球団の選手と同じ ID：自由契約の選手に新しい ID
    for (var i = 0; i < freeAgents.length; i++) {
      final fa = freeAgents[i];
      if (!used.contains(fa.player.id)) {
        used.add(fa.player.id);
        continue;
      }
      var n = 0;
      String nid;
      do {
        nid = '${fa.player.id}_f${++n}';
      } while (used.contains(nid));
      used.add(nid);
      freeAgents[i] = FreeAgent(Player.fromJson({...fa.player.toJson(), 'id': nid}), fa.fromTeamId, fa.reason);
      debugPrint('DUP FREE AGENT: ${fa.player.registeredName} ${fa.player.id} → $nid');
    }
    final where = <String, List<Team>>{};
    for (final t in teams) {
      for (final p in t.players) {
        where.putIfAbsent(p.id, () => []).add(t);
      }
    }
    final allIds = where.keys.toSet();
    for (final e in where.entries.where((e) => e.value.length > 1)) {
      final ts = e.value;
      final p0 = ts.first.players.firstWhere((p) => p.id == e.key);
      final keep = ts.firstWhere((t) => t.id == myTeamId, orElse: () => ts.firstWhere((t) => transactions.any((l) => l.contains(' ${teamShort(t)} ${p0.draftInfo} ${p0.registeredName}')), orElse: () => ts.first));
      final kp = teams.firstWhere((x) => x.id == keep.id).players.firstWhere((p) => p.id == e.key);
      var n = 0;
      for (final t0 in ts.where((t) => t.id != keep.id)) {
        final t = teams.firstWhere((x) => x.id == t0.id); // 先に作り直した球団なら、その新しい方
        final p = t.players.firstWhere((x) => x.id == e.key);
        if (p.registeredName == kp.registeredName && p.draftInfo == kp.draftInfo) {
          RosterEngine.removePlayer(t, p);
          transactions.removeWhere((l) => p.draftInfo.isNotEmpty && l.contains(' ${teamShort(t)} ${p.draftInfo} ${p.registeredName}'));
          debugPrint('DUP SAME: ${p.registeredName} ${e.key} → ${keep.name}（${t.name}から外す）');
          continue;
        }
        String nid;
        do {
          nid = '${e.key}_r${++n}';
        } while (allIds.contains(nid));
        allIds.add(nid);
        final js = jsonEncode(t.toJson()).replaceAll('"${e.key}"', '"$nid"');
        final nt = Team.fromJson(jsonDecode(js) as Map<String, dynamic>, Player.fromJson);
        final i = teams.indexOf(t);
        teams[i] = nt;
        debugPrint('DUP NEW ID: ${p.registeredName}（${t.name}） ${e.key} → $nid');
      }
    }
  }

  /// 以前のセーブ：シーズン終了時の記録の保存が失敗していた（同じ ID の選手がいて、年度別の記録がまとめて書けなかった）。
  ///  オフシーズンの間（今季の成績がまだ選手に残っている間）なら作り直す：年度別の記録（選手・球団）・リーグの要約・表彰、表彰を選手の経歴へ。
  ///  所属は、シーズン終了時の球団（オフに移った選手は移籍の記録から元の球団、自由契約の選手は元の球団）。引退した選手の分は作れない
  Future<void> _repairLostSeasonRecords() async {
    final year = startYear;
    if (!seasonFinished || currentDate.year != year) return;
    try {
      if (await db.getKv('awards_$year') != null) return;
      final have = await (db.select(db.seasonRecords)..where((r) => r.season.equals(year))).get();
      if (have.any((r) => r.kind == 'player')) return;
      // シーズン終了時の所属（オフに動いた選手を元の球団へ）
      final byShort = {for (final t in teams) teamShort(t): t};
      String? endTeam(Player p) {
        for (final m in p.moves) {
          final mm = RegExp(r'^(\d{4})年(\d+)月\d+日 .+（←(.+)）$').firstMatch(m);
          if (mm == null) continue;
          if (int.parse(mm.group(1)!) == year && int.parse(mm.group(2)!) >= 10) return byShort[mm.group(3)!]?.id;
        }
        return null;
      }

      final snap = [for (final t in teams) Team.fromJson(jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>, Player.fromJson)];
      final snapById = {for (final t in snap) t.id: t};
      final real = {for (final t in teams) for (final p in t.players) p.id: p};
      // 作り直した球団の選手を、本物の選手に差し替える（成績・表彰を本物に書くため）
      for (final t in snap) {
        final ps = [for (final p in t.players) real[p.id] ?? p];
        t.players
          ..clear()
          ..addAll(ps);
      }
      for (final t in teams) {
        for (final p in t.players) {
          final e = endTeam(p);
          if (e == null || e == t.id || snapById[e] == null) continue;
          snapById[t.id]!.players.removeWhere((x) => x.id == p.id);
          snapById[e]!.players.add(p);
        }
      }
      for (final fa in freeAgents) {
        final t = snapById[fa.fromTeamId];
        if (t != null && !t.players.any((x) => x.id == fa.player.id)) t.players.add(fa.player);
      }
      // そのオフのドラフトの新人は、今季はいなかった
      for (final t in snap) {
        t.players.removeWhere((p) => p.draftYear == year && p.seasonStats.games == 0 && p.farmStats.games == 0);
      }

      final ranks = <String, int>{};
      final records = <String, List<int>>{};
      for (final lg in ['CL', 'PL']) {
        final st = computeStandings(snap, matches, lg, StandingsKind.official);
        for (var i = 0; i < st.length; i++) {
          ranks[st[i].team.id] = i + 1;
          records[st[i].team.id] = [st[i].w, st[i].l, st[i].d];
        }
      }
      final rows = <SeasonRecordsCompanion>[];
      for (final t in snap) {
        rows.add(SeasonRecordsCompanion.insert(
          season: year, kind: 'team', refId: t.id, teamId: t.id,
          json: jsonEncode({'name': t.name, 'league': t.league, 'wins': records[t.id]?[0], 'losses': records[t.id]?[1], 'draws': records[t.id]?[2], 'rank': ranks[t.id],
            'champion': champion?.id == t.id, 'manager': t.id == myTeamId ? 'あなた' : (staffOf(teamById(t.id) ?? t)['監督']?.name ?? '')}),
        ));
        for (final p in t.players) {
          rows.add(SeasonRecordsCompanion.insert(
            season: year, kind: 'player', refId: p.id, teamId: t.id,
            json: jsonEncode({'name': p.registeredName, 'age': p.age, 'ovr': p.ovr, 'pos': p.mainPosition, 'stats': p.seasonStats.toJson(), 'farm': p.farmStats.toJson(), 'third': p.thirdStats.toJson(), 'teams': p.seasonTeams, 'splits': p.seasonSplits}),
          ));
        }
      }
      final summary = _leagueSummary(year);
      final awards = AwardsEngine.compute(
        year: year,
        teams: snap,
        matches: matches,
        previous: null,
        prevStats: const {},
        series: [
          for (final s in postseason)
            {
              'id': s.id,
              'label': s.label,
              'high': s.high,
              'low': s.low,
              'winner': s.winner,
              'mvp': s.mvp,
              'score': _seriesScore(s),
              'games': AwardsEngine.seriesGamesOf(s.matchIdx, matches),
            }
        ],
        allStarMvps: [for (final m in matches.where((m) => m.matchType == 'ALLSTAR')) if (m.boxScore?['mvp'] is String) m.boxScore!['mvp'] as String],
        allStarGames: AwardsEngine.allStarGamesOf(matches),
        championId: champion?.id,
      );
      await db.saveRecords(year, rows);
      await db.setKv('summary_$year', jsonEncode(summary));
      await db.setKv('awards_$year', jsonEncode(awards));
      // 表彰を選手の経歴へ（まだ書いていなければ）
      final before = {for (final p in [...teams.expand((t) => t.players), ...freeAgents.map((f) => f.player)]) p.id: p.honors.length};
      final already = teams.expand((t) => t.players).any((p) => p.honors.any((h) => h == '$year年 MVP' || h.startsWith('$year年 首位打者') || h.startsWith('$year年 本塁打王')));
      if (!already) _recordHonors(year, awards);
      final added = teams.expand((t) => t.players).fold<int>(0, (a, p) => a + p.honors.length - (before[p.id] ?? p.honors.length));
      _preCache = null;
      debugPrint('SEASON RECORDS REBUILT: $year rows=${rows.length} honors+$added');
      _addNews(['$year年の年度別成績・表彰の記録を作り直しました（保存に失敗していた分）']);
      updateAndSave();
    } catch (e, st) {
      debugPrint('SEASON REPAIR ERROR: $e $st');
    }
  }

  /// 同じ ID だった選手の年度別の記録を直す（新しい ID を振った選手：ID の後ろが _r1 / _s1 など）。
  ///  記録は年度・ID ごとに1行なので、2人のうち1人分しか残っていない。残っている行は名前でどちらの選手か分かるので、
  ///  ・新しい ID の選手の行だった → 新しい ID へ移す
  ///  ・もう1人の行が無い → シーズンが終わってから年度が変わるまで（今季の成績がまだ選手に残っている間）は、その成績から作る
  Future<void> _repairRenamedRecords() async {
    final renamed = [for (final t in teams) for (final p in t.players) if (RegExp(r'_[rs]\d+$').hasMatch(p.id)) (p, t)];
    if (renamed.isEmpty) return;
    final byId = {for (final t in teams) for (final p in t.players) p.id: (p, t)};
    final canRebuild = seasonFinished && currentDate.year == startYear; // 今季の成績がまだ残っている
    try {
      final rows = await (db.select(db.seasonRecords)..where((r) => r.kind.equals('player'))).get();
      final have = {for (final r in rows) '${r.season}|${r.refId}': r};
      String nameOf(SeasonRecord r) => '${(jsonDecode(r.json) as Map)['name'] ?? ''}';
      SeasonRecordsCompanion fromData(Player p, Team t) => SeasonRecordsCompanion.insert(
            season: startYear, kind: 'player', refId: p.id, teamId: t.id,
            json: jsonEncode({'name': p.registeredName, 'age': p.age, 'ovr': p.ovr, 'pos': p.mainPosition, 'stats': p.seasonStats.toJson(), 'farm': p.farmStats.toJson(), 'third': p.thirdStats.toJson(), 'teams': p.seasonTeams, 'splits': p.seasonSplits}),
          );
      final out = <SeasonRecordsCompanion>[];
      for (final (p, t) in renamed) {
        final base = p.id.replaceFirst(RegExp(r'_[rs]\d+$'), '');
        final seasons = {for (final r in rows) if (r.refId == base) r.season};
        for (final season in seasons) {
          if (have['$season|${p.id}'] != null) continue; // 直してある
          final baseRow = have['$season|$base']!;
          final other = byId[base];
          if (nameOf(baseRow) == p.registeredName) {
            // 残っていたのはこの選手の行 → 新しい ID へ。もう1人の行は作り直す
            out.add(SeasonRecordsCompanion.insert(season: season, kind: 'player', refId: p.id, teamId: baseRow.teamId, json: baseRow.json));
            if (other != null && other.$1.registeredName != p.registeredName && season == startYear && canRebuild) out.add(fromData(other.$1, other.$2));
          } else if (season == startYear && canRebuild) {
            out.add(fromData(p, t)); // 残っていたのはもう1人の行 → この選手の行を作る
          }
        }
      }
      if (out.isEmpty) return;
      await db.upsertRecords(out);
      _preCache = null;
      debugPrint('RECORDS REPAIRED: ${out.length}');
    } catch (e, st) {
      debugPrint('RECORDS REPAIR ERROR: $e $st');
    }
  }

  /// 固有12（初期データ）の投打の左右を振り分ける（初期データは全員が右投右打だったため）。
  ///  選手の id から決めるので、何度やっても同じ結果になる。割合は実際のプロ野球に近づける：
  ///  投手は約3割が左投げ。野手は右投右打55%・右投左打32%・左投左打10%・右投両打3%（捕手・二塁・三塁・遊撃は右投げ）
  void _assignHands(Iterable<Player> ps) {
    final orig = RegExp(r'^[CP]\d_P\d+$');
    const rightOnly = {'捕手', '二塁手', '三塁手', '遊撃手'};
    for (final p in ps) {
      if (!orig.hasMatch(p.id) || p.bats != 'R' || p.throws != 'R') continue;
      final x = Random(p.id.hashCode ^ 0x4a7d).nextDouble(), y = Random(p.id.hashCode ^ 0x1b3f).nextDouble();
      if (p.isPitcher) {
        p.throws = x < 0.30 ? 'L' : 'R';
        p.bats = p.throws == 'L' ? (y < 0.85 ? 'L' : 'R') : (y < 0.75 ? 'R' : (y < 0.98 ? 'L' : 'S'));
      } else {
        if (x < 0.55) {
          p.throws = 'R';
          p.bats = 'R';
        } else if (x < 0.87) {
          p.throws = 'R';
          p.bats = 'L';
        } else if (x < 0.97) {
          p.throws = rightOnly.contains(p.mainPosition) ? 'R' : 'L';
          p.bats = 'L';
        } else {
          p.throws = 'R';
          p.bats = 'S';
        }
      }
    }
  }

  /// 固有12（初期データ）の投手の球速を現実的に：160km 以上は各球団3人ほど、165km 以上は各リーグ1人。
  ///  球団内の速い順に並べ直して割り当てる（順位は変えない）。持ち球の球速も同じだけずらす
  void _slowVelocity(List<Team> ts) {
    final orig = RegExp(r'^[CP]\d_P\d+$');
    final changed = <Player, int>{};
    for (final t in ts) {
      final ps = t.players.where((p) => p.isPitcher && orig.hasMatch(p.id)).toList()
        ..sort((a, b) => b.velocity != a.velocity ? b.velocity.compareTo(a.velocity) : b.pitchPower.compareTo(a.pitchPower));
      final r = Random(t.id.hashCode ^ 0x5e1);
      for (var i = 0; i < ps.length; i++) {
        final int v;
        if (i == 0) {
          v = 162 + r.nextInt(3);
        } else if (i == 1) {
          v = 160 + r.nextInt(3);
        } else if (i == 2) {
          v = 160 + r.nextInt(2);
        } else {
          final q = ps.length <= 4 ? 0.0 : (i - 3) / (ps.length - 4);
          v = (159 - q * 21 + r.nextInt(3) - 1).round().clamp(136, 159);
        }
        changed[ps[i]] = ps[i].velocity;
        ps[i].velocity = v;
      }
    }
    // 各リーグで元々いちばん速かった投手だけ 165km 以上に
    for (final lg in const ['CL', 'PL']) {
      final cands = changed.keys.where((p) => ts.any((t) => t.league == lg && t.players.contains(p))).toList()
        ..sort((a, b) => changed[b]!.compareTo(changed[a]!));
      if (cands.isNotEmpty) cands.first.velocity = 165 + Random(lg.hashCode).nextInt(2);
    }
    changed.forEach((p, old) {
      final d = p.velocity - old;
      for (final x in p.pitches) {
        x.speed = (x.speed + d).clamp(70, 170);
      }
    });
  }

  /// 打者の詳しい成績（コース・打球方向・球種・球速）を、保存してある今季の1球ごとの記録から作る（一度だけ）。
  ///  1球ごとの記録が全試合そろうのは自球団の試合だけなので、自球団の選手だけ（他球団の選手はこれからの試合から数える）
  void _backfillSplits(List<PitchRow> rows) {
    final my = teams.where((t) => t.id == myTeamId).firstOrNull;
    if (my == null || seasonFinished) return;
    final mine = {for (final p in my.players) p.id: p};
    for (final p in mine.values) {
      p.seasonStats.spl.clear();
    }
    final last = <String, PitchRow>{};
    for (final r in rows) {
      if (r.matchIdx < 0 || r.matchIdx >= matches.length || !AppState._officialTypes.contains(matches[r.matchIdx].matchType)) continue;
      final k = '${r.matchIdx}|${r.battingHome}|${r.paIndex}';
      final l = last[k];
      if (l == null || r.pitchNo >= l.pitchNo) last[k] = r;
    }
    final resolvers = <int, String? Function(bool, String)>{};
    var n = 0;
    for (final r in last.values) {
      final res = paResult(PitchRec(paIndex: r.paIndex, pitchNo: r.pitchNo, battingHome: r.battingHome, batter: r.batter, pitcher: r.pitcher, result: r.result, outcome: r.outcome, balls: r.balls, strikes: r.strikes));
      if (res == null) continue;
      final resolve = resolvers.putIfAbsent(r.matchIdx, () => _idResolver(matches[r.matchIdx]));
      final p = mine[resolve(r.battingHome, r.batter)];
      if (p != null) {
        BattingSplits.add(p.seasonStats, res, x: r.x, z: r.z, bats: r.batterHand, pitchName: r.pitchName, speed: r.speed, landX: r.landX, landY: r.landY);
        n++;
      }
      final pp = mine[resolve(!r.battingHome, r.pitcher)];
      if (pp != null) BattingSplits.add(pp.seasonStats, res, x: r.x, z: r.z, bats: r.batterHand, pitchName: r.pitchName, speed: r.speed, landX: r.landX, landY: r.landY, prefix: 'p');
    }
    debugPrint('SPLITS BACKFILL: $n');
  }

  /// 今季の登板数・先発数を、試合のボックススコア（先発が先頭）から数え直す。1軍は成績に入る試合、2軍は2軍の試合
  void _recountApps() {
    final global = <String, Player?>{};
    for (final t in teams) {
      for (final p in t.players) {
        global[p.registeredName] = global.containsKey(p.registeredName) ? null : p;
        for (final st in [p.seasonStats, p.farmStats]) {
          st.pitchApps = 0;
          st.starts = 0;
        }
      }
    }
    void count(Match m, bool farm) {
      final box = m.boxScore;
      if (box == null || m.homeScore == null) return;
      for (final side in ['home', 'away']) {
        final tid = side == 'home' ? m.homeTeamId : m.awayTeamId;
        final team = teams.where((t) => t.id == tid).firstOrNull;
        final rows = box['${side}Pitcher'];
        if (rows is! Map) continue;
        var first = true;
        for (final name in rows.keys) {
          final p = team?.players.where((x) => x.registeredName == name).firstOrNull ?? global[name];
          if (p != null) {
            final st = farm ? p.farmStats : p.seasonStats;
            st.pitchApps++;
            if (first) st.starts++;
          }
          first = false;
        }
      }
    }
    for (final m in matches) {
      if (!AppState._noStats(m.matchType) && m.matchType != 'ALLSTAR') count(m, false);
    }
    for (final m in farmMatches) {
      count(m, true);
    }
  }

  /// 今季の1軍の公式戦の勝利・敗戦・セーブ・ホールド・自責点を、実況ログから今の規則で付け直す（DecisionRebuild）。
  ///  ボックススコアの判定と自責点を書き換え、前の判定との差を選手の今季成績に反映する。救援勝利は数え直す
  void _rebuildDecisions() {
    final global = <String, Player?>{};
    for (final t in teams) {
      for (final p in t.players) {
        global[p.registeredName] = global.containsKey(p.registeredName) ? null : p;
        p.seasonStats.reliefWins = 0;
      }
    }
    void bump(PlayerStats st, String dec, int d) {
      switch (dec) {
        case '勝': st.wins += d; break;
        case '敗': st.losses += d; break;
        case 'S': st.saves += d; break;
        case 'H': st.holds += d; break;
      }
    }
    var changed = 0;
    for (final m in matches) {
      if (m.homeScore == null || !AppState._officialTypes.contains(m.matchType)) continue;
      final home = teams.where((t) => t.id == m.homeTeamId).firstOrNull, away = teams.where((t) => t.id == m.awayTeamId).firstOrNull;
      if (home == null || away == null) continue;
      final r = DecisionRebuild.run(m, home, away);
      if (r == null) continue;
      for (final side in [true, false]) {
        final rows = m.boxScore![side ? 'homePitcher' : 'awayPitcher'];
        if (rows is! Map) continue;
        final team = side ? home : away;
        for (final e in rows.entries) {
          final name = e.key as String;
          final row = e.value as Map;
          final p = team.players.where((x) => x.registeredName == name).firstOrNull ?? global[name];
          final old = (row['dec'] ?? '') as String, neu = r.dec[(side, name)] ?? '';
          final oldEr = (row['er'] ?? 0) as int, newEr = r.er[side]?[name] ?? oldEr;
          if (p != null) {
            if (old != neu) {
              bump(p.seasonStats, old, -1);
              bump(p.seasonStats, neu, 1);
            }
            p.seasonStats.earnedRuns += newEr - oldEr;
            if (r.reliefWin == (side, name)) p.seasonStats.reliefWins++;
          }
          if (old != neu) changed++;
          if (neu.isEmpty) {
            row.remove('dec');
          } else {
            row['dec'] = neu;
          }
          row['er'] = newEr;
        }
      }
    }
    _matchesReplaceAll = true; // 書き換えたボックススコアを保存する
    debugPrint('DECISIONS REBUILT: $changed changed');
  }

  /// 過去年度の表彰（新人王のNPB準拠精査＋オールスター/CS/日本シリーズの1戦ずつ記録バックフィル）
  Future<bool> _repairRoyAndSeriesHistory(Map<String, String> kv, Map<String, String> dirtyKv) async {
    if (kv['royAndSeriesFixV1'] == '1') return false;
    final years = <int>[];
    for (final k in kv.keys) {
      final m = RegExp(r'^awards_(\d{4})$').firstMatch(k);
      if (m != null) years.add(int.parse(m.group(1)!));
    }
    years.sort();
    dirtyKv['royAndSeriesFixV1'] = '1';
    if (years.isEmpty) return false;

    final allPlayers = <String, Player>{
      for (final t in teams)
        for (final p in t.players) p.id: p,
      for (final fa in freeAgents) fa.player.id: fa.player,
    };
    final retireeById = <String, Map<String, dynamic>>{
      for (final r in retirees)
        if (r['id'] is String) r['id'] as String: r,
    };

    // 全年度の選手成績レコードを読み込む（priorCareer 計算用）
    final allRecRows = await (db.select(db.seasonRecords)..where((t) => t.kind.equals('player'))).get();
    final recByYear = <int, List<SeasonRecord>>{};
    for (final r in allRecRows) {
      recByYear.putIfAbsent(r.season, () => []).add(r);
    }

    PlayerStats sumStatsFromYear(String pid, int fromYear) {
      final sum = PlayerStats();
      for (final entry in recByYear.entries) {
        if (entry.key < fromYear) continue;
        for (final r in entry.value) {
          if (r.refId != pid) continue;
          final j = jsonDecode(r.json) as Map<String, dynamic>;
          if (j['stats'] is Map) sum.add(PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)));
          if (j['splits'] is List) {
            for (final sp in j['splits'] as List) {
              if (sp is Map && sp['stats'] is Map) {
                sum.add(PlayerStats.fromJson(Map<String, dynamic>.from(sp['stats'] as Map)));
              }
            }
          }
        }
      }
      return sum;
    }

    PlayerStats subtractStats(PlayerStats total, PlayerStats sub) {
      int pos(int a, int b) => a > b ? a - b : 0;
      return PlayerStats(
        games: pos(total.games, sub.games),
        atBats: pos(total.atBats, sub.atBats),
        hits: pos(total.hits, sub.hits),
        homeRuns: pos(total.homeRuns, sub.homeRuns),
        rbi: pos(total.rbi, sub.rbi),
        walks: pos(total.walks, sub.walks),
        strikeouts: pos(total.strikeouts, sub.strikeouts),
        stolenBases: pos(total.stolenBases, sub.stolenBases),
        doubles: pos(total.doubles, sub.doubles),
        triples: pos(total.triples, sub.triples),
        sacFlies: pos(total.sacFlies, sub.sacFlies),
        hitsAllowed: pos(total.hitsAllowed, sub.hitsAllowed),
        hrAllowed: pos(total.hrAllowed, sub.hrAllowed),
        inningsPitched: pos(total.inningsPitched, sub.inningsPitched),
        earnedRuns: pos(total.earnedRuns, sub.earnedRuns),
        pitcherStrikeouts: pos(total.pitcherStrikeouts, sub.pitcherStrikeouts),
        pitcherWalks: pos(total.pitcherWalks, sub.pitcherWalks),
        wins: pos(total.wins, sub.wins),
        losses: pos(total.losses, sub.losses),
        saves: pos(total.saves, sub.saves),
        holds: pos(total.holds, sub.holds),
        hbp: pos(total.hbp, sub.hbp),
        pitchApps: pos(total.pitchApps, sub.pitchApps),
        starts: pos(total.starts, sub.starts),
      );
    }

    var changedPlayers = false;
    final refYear = startYear;

    for (final y in years) {
      final raw = kv['awards_$y'];
      if (raw == null) continue;
      final aw = jsonDecode(raw) as Map<String, dynamic>;
      var awDirty = false;

      // 1. match_rows からオールスター・CS・日本シリーズの1戦ずつ記録を補完
      final mRows = await db.loadMatchRows(y);
      final yearMatches = <Match>[
        for (final r in mRows.where((r) => r.idx < AppState.farmIdxBase))
          Match.fromJson(jsonDecode(r.json) as Map<String, dynamic>),
      ];
      final existingAs = aw['allStarGames'];
      if (existingAs is! List || existingAs.isEmpty) {
        final asGames = AwardsEngine.allStarGamesOf(yearMatches);
        if (asGames.isNotEmpty) {
          aw['allStarGames'] = asGames;
          awDirty = true;
        }
      }
      final seriesList = aw['series'];
      if (seriesList is List) {
        for (final s in seriesList) {
          if (s is! Map) continue;
          final g = s['games'];
          if (g is List && g.isNotEmpty) continue;
          final high = '${s['high'] ?? ''}';
          final low = '${s['low'] ?? ''}';
          final targetType = s['id'] == 'JS' ? 'JS' : 'CS';
          final games = <Map<String, dynamic>>[];
          for (final m in yearMatches) {
            if (m.matchType != targetType || m.homeScore == null || m.awayScore == null) continue;
            final matchPair = (m.homeTeamId == high && m.awayTeamId == low) || (m.homeTeamId == low && m.awayTeamId == high);
            if (!matchPair) continue;
            games.add({
              'date': m.date.toIso8601String().substring(0, 10),
              'away': m.awayTeamId,
              'home': m.homeTeamId,
              'awayScore': m.awayScore,
              'homeScore': m.homeScore,
            });
          }
          if (games.isNotEmpty) {
            s['games'] = games;
            awDirty = true;
          }
        }
      }

      // 2. 新人王のNPB準拠精査・再計算
      final recs = recByYear[y] ?? const <SeasonRecord>[];
      if (recs.isNotEmpty && aw['leagues'] is Map) {
        final snapTeams = <Team>[
          for (final t in teams)
            Team(id: t.id, name: t.name, shortName: t.shortName, league: t.league, players: []),
        ];
        final snapById = {for (final t in snapTeams) t.id: t};
        final priorCareers = <String, PlayerStats>{};
        final proYearsMap = <String, int>{};

        for (final r in recs) {
          final realP = allPlayers[r.refId];
          final t = snapById[r.teamId];
          if (realP == null || t == null) continue;
          final j = jsonDecode(r.json) as Map<String, dynamic>;
          final stMap = j['stats'];
          if (stMap is! Map) continue;
          final clone = Player.fromJson(jsonDecode(jsonEncode(realP.toJson())) as Map<String, dynamic>);
          clone.seasonStats = PlayerStats.fromJson(Map<String, dynamic>.from(stMap));
          t.players.add(clone);
          priorCareers[clone.id] = subtractStats(realP.career, sumStatsFromYear(clone.id, y));
          proYearsMap[clone.id] = realP.proYears - (refYear - y);
        }

        final recomputed = AwardsEngine.compute(
          year: y,
          teams: snapTeams,
          matches: yearMatches,
          priorCareers: priorCareers,
          proYearsMap: proYearsMap,
        );

        final leagues = aw['leagues'] as Map;
        final newLeagues = recomputed['leagues'] as Map? ?? const {};
        for (final lg in ['CL', 'PL']) {
          final oldL = leagues[lg];
          final newL = newLeagues[lg];
          if (oldL is! Map || newL is! Map) continue;
          final oldRookie = oldL['rookie'] as Map?;
          final newRookie = newL['rookie'] as Map?;
          if (newRookie == null) continue;
          final oldWs = (oldRookie?['winners'] as List? ?? const []).whereType<Map>().toList();
          final newWs = (newRookie['winners'] as List? ?? const []).whereType<Map>().toList();
          final oldIds = [for (final w in oldWs) '${w['id']}'].join(',');
          final newIds = [for (final w in newWs) '${w['id']}'].join(',');
          if (oldIds != newIds) {
            // 新人王の受賞者が変わった：awards, honors, news, chron を同期修正
            String datePrefix = '$y年10月25日';
            for (final w in oldWs) {
              final pid = '${w['id'] ?? ''}';
              final rp = allPlayers[pid];
              if (rp != null) {
                for (final h in rp.honors) {
                  if (h.startsWith('$y年') && h.contains('新人王')) {
                    datePrefix = h.split(' ').first;
                    break;
                  }
                }
                final before = rp.honors.length;
                rp.honors.removeWhere((h) => h.startsWith('$y年') && h.contains('新人王'));
                if (rp.honors.length != before) changedPlayers = true;
              }
              final ret = retireeById[pid];
              if (ret != null && ret['honors'] is List) {
                final list = (ret['honors'] as List).cast<String>();
                final before = list.length;
                list.removeWhere((h) => h.startsWith('$y年') && h.contains('新人王'));
                if (list.length != before) changedPlayers = true;
              }
            }
            for (final w in newWs) {
              final pid = '${w['id'] ?? ''}';
              final entry = '$datePrefix 新人王';
              final rp = allPlayers[pid];
              if (rp != null && !rp.honors.any((h) => h.startsWith('$y年') && h.contains('新人王'))) {
                rp.honors.add(entry);
                changedPlayers = true;
              }
              final ret = retireeById[pid];
              if (ret != null) {
                final list = List<String>.from(ret['honors'] as List? ?? const []);
                if (!list.any((h) => h.startsWith('$y年') && h.contains('新人王'))) {
                  list.add(entry);
                  ret['honors'] = list;
                  changedPlayers = true;
                }
              }
            }

            // ニュース記事の同期更新（該当年の新人王記事がある場合）
            if (oldWs.isNotEmpty && newWs.isNotEmpty) {
              final oldName = '${oldWs.first['name'] ?? ''}';
              final newName = '${newWs.first['name'] ?? ''}';
              for (final nk in ['news_$y', 'news']) {
                final nRaw = dirtyKv[nk] ?? kv[nk];
                if (nRaw == null) continue;
                try {
                  final list = List<dynamic>.from(jsonDecode(nRaw) as List);
                  var nChanged = false;
                  for (var i = 0; i < list.length; i++) {
                    final s = list[i];
                    if (s is String && s.contains('新人王') && oldName.isNotEmpty && s.contains(oldName)) {
                      list[i] = s.replaceAll(oldName, newName);
                      nChanged = true;
                    }
                  }
                  if (nChanged) dirtyKv[nk] = jsonEncode(list);
                } catch (_) {}
              }
            }

            oldL['rookie'] = newRookie;
            awDirty = true;
            debugPrint('ROY FIXED [$y $lg]: $oldIds -> $newIds');
          }
        }
      }

      if (awDirty) {
        dirtyKv['awards_$y'] = jsonEncode(aw);
      }
    }
    if (changedPlayers) {
      _preCache = null;
      leagueHistory = null;
    }
    return changedPlayers;
  }

  /// オフシーズン入団の外国人選手などで proYears が 0 始まりになっていた分を 1年目始まりに修復する
  bool _repairProYearsOnJoin(Map<String, String> kv, Map<String, String> dirtyKv) {
    if (kv['proYearsJoinFixV1'] == '1') return false;
    dirtyKv['proYearsJoinFixV1'] = '1';
    var changed = false;
    final reForeign = RegExp(r'外国人選手（(\d{4})年');
    for (final p in [...teams.expand((t) => t.players), ...freeAgents.map((f) => f.player)]) {
      if (p.proYears <= 0) {
        p.proYears = 1;
        changed = true;
      }
      if (p.draftYear == 0) {
        final m = reForeign.firstMatch(p.draftInfo);
        if (m != null) {
          final joinYear = int.parse(m.group(1)!);
          final expected = (startYear - joinYear + 1).clamp(1, 30);
          if (p.proYears < expected) {
            p.proYears = expected;
            changed = true;
          }
        }
      }
    }
    if (changed) _preCache = null;
    return changed;
  }

  /// 既存セーブの現在プレイ中の提携選手（および未選択の提携枠候補）に才能+10・向上心+20を一度だけ付与する。
  bool _boostCurrentPartnerPlayers(Map<String, String> kv, Map<String, String> dirtyKv) {
    const kKey = 'partnerBoostV1';
    if (kv[kKey] == '1') return false;
    var changed = false;
    void boost(Player p) {
      final nt = (p.talent + 10).clamp(1, 100);
      final na = (p.ambition + 20).clamp(1, 100);
      if (nt != p.talent || na != p.ambition) {
        p.talent = nt;
        p.ambition = na;
        changed = true;
      }
    }

    for (final t in teams) {
      for (final p in t.players) {
        if (p.isPartner) boost(p);
      }
    }
    for (final fa in freeAgents) {
      if (fa.player.isPartner) boost(fa.player);
    }
    for (final slot in partnerSlots) {
      final cands = slot['cands'];
      if (cands is! List) continue;
      for (final item in cands) {
        if (item is! Map) continue;
        final t0 = (item['talent'] as num?)?.toInt();
        final a0 = (item['ambition'] as num?)?.toInt();
        if (t0 != null) {
          final t1 = (t0 + 10).clamp(1, 100);
          if (t1 != t0) {
            item['talent'] = t1;
            changed = true;
          }
        }
        if (a0 != null) {
          final a1 = (a0 + 20).clamp(1, 100);
          if (a1 != a0) {
            item['ambition'] = a1;
            changed = true;
          }
        }
      }
    }
    kv[kKey] = '1';
    dirtyKv[kKey] = '1';
    if (changed) _preCache = null;
    return changed;
  }

  /// 経歴・他リーグ年度別・育成/自由契約再契約の年表修復（既存セーブおよびS25開発者版スロット1向け）
  Future<bool> _repairCareerAndChronicleV1(Map<String, String> kv, Map<String, String> dirtyKv) async {
    const kKey = 'careerChronFixV1';
    if (kv[kKey] == '1') return false;
    var changed = false;

    void cleanPlayer(Player p) {
      if (p.amPath.isNotEmpty && p.amPath.any((s) => s.startsWith('独立'))) {
        final before = p.amPath.length;
        p.amPath.removeWhere((s) => s.startsWith('大学'));
        if (p.amPath.length != before) changed = true;
      }
      if (p.abroad.isNotEmpty) {
        final seen = <String>{};
        final deduped = <String>[];
        final lineRe = RegExp(r'^(\d{4})\s*[　 ]\s*([^　 ]+)\s*[　 ](.+)$');
        for (final line in p.abroad) {
          final m = lineRe.firstMatch(line);
          if (m == null) {
            deduped.add(line);
            continue;
          }
          final key = '${m.group(1)}|${m.group(2)!.replaceAll(RegExp(r'\s+'), '')}';
          if (seen.add(key)) deduped.add(line);
        }
        if (deduped.length != p.abroad.length) {
          p.abroad
            ..clear()
            ..addAll(deduped);
          p.abroadStats.clear();
          changed = true;
        } else if (p.abroadStats.isNotEmpty && p.abroadStats.length != p.abroad.length) {
          p.abroadStats.clear();
          changed = true;
        }
      }
    }

    for (final t in teams) {
      for (final p in t.players) {
        cleanPlayer(p);
      }
    }
    for (final fa in freeAgents) {
      cleanPlayer(fa.player);
    }
    if (otherWorld != null) {
      for (final ot in otherWorld!.teams) {
        for (final p in ot.players) {
          cleanPlayer(p);
        }
      }
    }

    // transactions から育成再契約・自由契約再契約の年表/movesを補完
    final allPlayers = <Player>[
      for (final t in teams) ...t.players,
      for (final fa in freeAgents) fa.player,
    ];
    final ikRe = RegExp(r'^(\d+)/(\d+)/(\d+)\s+(\S+)\s+(.+?)\s+育成再契約');
    final faRe = RegExp(r'^(\d+)/(\d+)/(\d+)\s+(\S+)\s+(.+?)と(育成)?再契約（自由契約');
    final dirtyChronYears = <int>{};

    Future<List<Map<String, dynamic>>> loadChron(int y) async {
      final mem = chronYears[y];
      if (mem != null) return mem;
      final raw = kv['chron_$y'];
      if (raw != null && raw.isNotEmpty) {
        final list = [for (final e in jsonDecode(raw) as List) Map<String, dynamic>.from(e as Map)];
        chronYears[y] = list;
        return list;
      }
      final list = <Map<String, dynamic>>[];
      chronYears[y] = list;
      return list;
    }

    for (final tx in transactions) {
      final mIk = ikRe.firstMatch(tx);
      final mFa = mIk == null ? faRe.firstMatch(tx) : null;
      final m = mIk ?? mFa;
      if (m == null) continue;
      final y = int.parse(m.group(1)!), mo = int.parse(m.group(2)!), da = int.parse(m.group(3)!);
      final tShort = m.group(4)!, name = m.group(5)!;
      final t = teams.where((x) => teamShort(x) == tShort).firstOrNull;
      final p = (t?.players ?? allPlayers).where((x) => x.registeredName == name).firstOrNull ??
          allPlayers.where((x) => x.registeredName == name).firstOrNull;
      if (t == null || p == null) continue;
      final ymd = '$y-${mo.toString().padLeft(2, '0')}-${da.toString().padLeft(2, '0')}';
      final isIk = mIk != null;
      final ikFree = mFa != null && mFa.group(6) != null;
      final moveLabel = isIk ? '育成再契約' : (ikFree ? '自由契約から育成再契約' : '自由契約から再契約');
      final moveText = '$y年$mo月$da日 $moveLabelで${t.name}へ';
      if (!p.moves.any((mv) => mv.contains('$y年') && mv.contains('再契約'))) {
        p.moves.add(moveText);
        changed = true;
      }
      final list = await loadChron(y);
      final hasChron = list.any((e) => e['pid'] == p.id && '${e['d']}'.startsWith('$y-') && ('${e['pt']}'.contains('再契約') || '${e['t']}'.contains('再契約')));
      if (!hasChron) {
        list.add({
          'd': ymd,
          'team': t.id,
          'k': isIk ? 'reg' : 'join',
          't': '${_pos(p)} ${p.registeredName}(${p.age})と$moveLabel。',
          'pid': p.id,
          'pt': isIk ? '${t.name}と育成再契約。' : '自由契約から${t.name}と${ikFree ? '育成' : ''}再契約。',
        });
        dirtyChronYears.add(y);
        changed = true;
      }
    }

    for (final y in dirtyChronYears) {
      dirtyKv['chron_$y'] = jsonEncode(chronYears[y]);
    }
    kv[kKey] = '1';
    dirtyKv[kKey] = '1';
    if (changed) _preCache = null;
    return changed;
  }

  /// 既存セーブの過去記録を1回だけ遡及補完する：
  ///  1. awards_YYYY / monthlyMvp_YYYY にあって p.honors に未反映のタイトル・表彰
  ///  2. chron_YYYY（k == 'first'）のプロ初記録
  ///  3. seasonRecords（+ preCareers）のシーズン記録（節目・タイトル2〜3位・タイトル外1〜3位）とシーズン連続記録（〇年連続…）
  ///  4. 過去試合ログ（gameLogs）の試合記録（1試合4安打/3本塁打/6打点/15奪三振）と連続試合記録（途切れた日）
  Future<bool> _backfillPastHonorsV1(Map<String, String> kv, Map<String, String> dirtyKv) async {
    const kKey = 'honorsBackfillV1';
    if (kv[kKey] == '1') return false;
    kv[kKey] = '1';
    dirtyKv[kKey] = '1';

    final playersById = <String, Player>{
      for (final t in teams)
        for (final p in t.players) p.id: p,
      for (final f in freeAgents) f.player.id: f.player,
      for (final p in otherWorld?.allPlayers ?? const <Player>[]) p.id: p,
    };
    final retireeById = <String, Map<String, dynamic>>{
      for (final r in retirees)
        if (r['id'] != null) '${r['id']}': r,
    };
    var added = 0;

    List<String>? honorsOf(String pid) {
      final p = playersById[pid];
      if (p != null) return p.honors;
      final r = retireeById[pid];
      if (r != null) {
        final list = r['honors'];
        if (list is List<String>) return list;
        final conv = List<String>.from(list as List? ?? const []);
        r['honors'] = conv;
        return conv;
      }
      return null;
    }

    String stripDate(String h) => h.replaceFirst(RegExp(r'^\d{4}年(?:\d+月\d+日)?\s*'), '').trim();
    bool addHonor(String pid, int year, String dayPrefix, String label, {bool exactPrefix = false}) {
      final hs = honorsOf(pid);
      if (hs == null) return false;
      final clean = label.trim();
      if (clean.isEmpty) return false;
      final dup = hs.any((h) {
        if (!h.startsWith('$year年')) return false;
        final body = stripDate(h);
        if (exactPrefix) return body == clean || body.startsWith('$clean（');
        return body == clean || body.contains(clean);
      });
      if (dup) return false;
      hs.add('$dayPrefix $clean');
      added++;
      return true;
    }

    // 1. 過去の awards_YYYY / monthlyMvp_YYYY から未反映のタイトル・表彰を補完
    for (final e in kv.entries) {
      if (e.key.startsWith('awards_')) {
        final y = int.tryParse(e.key.substring(7));
        if (y == null) continue;
        try {
          final awards = jsonDecode(e.value) as Map<String, dynamic>;
          final day = '$y年11月1日';
          void give(dynamic winners, String label) {
            if (winners is! List) return;
            for (final w in winners) {
              if (w is Map && w['id'] != null) addHonor('${w['id']}', y, day, label, exactPrefix: true);
            }
          }
          void giveBlock(dynamic block, String label) {
            if (block is! Map || block['none'] == true) return;
            if (block['winners'] is List) {
              give(block['winners'], label);
            } else if (block['id'] != null) {
              addHonor('${block['id']}', y, day, label, exactPrefix: true);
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
        } catch (_) {}
      } else if (e.key.startsWith('monthlyMvp_')) {
        final y = int.tryParse(e.key.substring(11));
        if (y == null) continue;
        try {
          final list = jsonDecode(e.value) as List;
          for (final item in list) {
            if (item is! Map || item['id'] == null) continue;
            final label = '${item['month'] ?? ''}';
            final kind = '${item['kind'] ?? ''}';
            final mNum = label.contains('3・4') ? 5 : (label.contains('5') ? 6 : (label.contains('6') ? 7 : (label.contains('7') ? 8 : (label.contains('8') ? 9 : 10))));
            addHonor('${item['id']}', y, '$y年$mNum月1日', '$label 月間MVP（$kind）');
          }
        } catch (_) {}
      }
    }

    // 2. chron_YYYY（k == 'first'）からプロ初記録を補完
    final chronKeys = {
      for (final k in kv.keys)
        if (k.startsWith('chron_')) int.tryParse(k.substring(6)),
      ...chronYears.keys,
    }.whereType<int>().toList()
      ..sort();
    for (final y in chronKeys) {
      final list = await chronicleOf(y);
      for (final item in list) {
        if (item['k'] != 'first' || item['pid'] == null) continue;
        final pid = '${item['pid']}';
        final rawD = '${item['d'] ?? ''}';
        final dm = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(rawD);
        final yy = dm != null ? int.parse(dm.group(1)!) : y;
        final day = dm != null ? '$yy年${int.parse(dm.group(2)!)}月${int.parse(dm.group(3)!)}日' : '$yy年';
        final pt = '${item['pt'] ?? ''}'.replaceAll('。', '').trim();
        if (pt.contains('プロ初') || pt.contains('来日初')) {
          addHonor(pid, yy, day, pt);
        }
      }
    }

    // 3. seasonRecords（+ preCareers）から過去シーズンのシーズン記録・順位記録・シーズン連続記録を補完
    try {
      final allRows = await db.select(db.seasonRecords).get();
      final teamLeague = <String, String>{for (final t in leagueTeams) t.id: t.league};
      final leagueMaxG = <String, int>{}; // "$year|$lg" -> maxG
      final seasonPlayers = <int, Map<String, ({String teamId, PlayerStats stats, bool isPitcher, bool twoWay})>>{};
      final byPlayer = <String, Map<int, PlayerStats>>{};

      for (final r in allRows) {
        final j = jsonDecode(r.json) as Map<String, dynamic>;
        if (r.kind == 'team') {
          final lg = '${j['league'] ?? teamLeague[r.teamId] ?? ''}';
          if (lg == 'CL' || lg == 'PL') {
            teamLeague[r.teamId] = lg;
            final g = ((j['wins'] as num?)?.toInt() ?? 0) + ((j['losses'] as num?)?.toInt() ?? 0) + ((j['draws'] as num?)?.toInt() ?? 0);
            final k = '${r.season}|$lg';
            leagueMaxG[k] = max(leagueMaxG[k] ?? 0, g);
          }
          continue;
        }
        if (r.kind != 'player') continue;
        final st = j['stats'] is Map ? PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)) : PlayerStats();
        if (j['splits'] is List) {
          for (final sp in j['splits'] as List) {
            if (sp is Map && sp['stats'] is Map) {
              st.add(PlayerStats.fromJson(Map<String, dynamic>.from(sp['stats'] as Map)));
            }
          }
        }
        final pObj = playersById[r.refId];
        final isPit = pObj != null ? pObj.isPitcher : ('${j['pos'] ?? ''}' == '投手' || st.inningsPitched > 0 && st.atBats < 20);
        final twoWay = pObj?.twoWay ?? false;
        seasonPlayers.putIfAbsent(r.season, () => {})[r.refId] = (teamId: r.teamId, stats: st, isPitcher: isPit, twoWay: twoWay);
        byPlayer.putIfAbsent(r.refId, () => {})[r.season] = st;
      }

      final preMap = await preCareers();
      for (final e in preMap.entries) {
        final m = byPlayer.putIfAbsent(e.key, () => {});
        for (final py in e.value) {
          m.putIfAbsent(py.year, () => py.stats);
        }
      }

      String fmtRate(double v) => v.toStringAsFixed(3).replaceFirst(RegExp(r'^0'), '');
      final years = seasonPlayers.keys.toList()..sort();
      for (final y in years) {
        final day = '$y年11月1日';
        final entries = seasonPlayers[y]!;

        // 3a. シーズン節目
        for (final e in entries.entries) {
          final pid = e.key;
          final rec = e.value;
          final s = rec.stats;
          if (s.games == 0 && s.pitchApps == 0) continue;
          if (!rec.isPitcher || rec.twoWay) {
            if (s.hits >= 200) addHonor(pid, y, day, 'シーズン200安打（${s.hits}安打）');
            final avg = s.atBats > 0 ? s.hits / s.atBats : 0.0;
            if (avg >= 0.300 && s.homeRuns >= 30 && s.stolenBases >= 30) {
              addHonor(pid, y, day, 'トリプルスリー');
            } else if (avg >= 0.300 && s.homeRuns >= 30 && s.rbi >= 100) {
              addHonor(pid, y, day, '3割30本100打点');
            }
            if (s.homeRuns >= 20 && s.stolenBases >= 20) {
              final m = (min(s.homeRuns, s.stolenBases) ~/ 10) * 10;
              addHonor(pid, y, day, '$m本$m盗塁');
            }
          }
          if (rec.isPitcher || rec.twoWay) {
            if (s.wins >= 15) {
              final w = (s.wins ~/ 5) * 5;
              addHonor(pid, y, day, 'シーズン$w勝（${s.wins}勝）');
            }
            if (s.holds >= 5 && s.saves >= 5) {
              final hs = (min(s.holds, s.saves) ~/ 5) * 5;
              addHonor(pid, y, day, '$hsホールド$hsセーブ');
            }
          }
        }

        // 3b. リーグ2〜3位（タイトル項目）＆ 1〜3位（タイトル項目以外）
        void rankTop(List<(String, num, String)> list, String title, {bool ascending = false, bool includeFirst = false}) {
          if (list.isEmpty) return;
          list.sort((a, b) => ascending ? a.$2.compareTo(b.$2) : b.$2.compareTo(a.$2));
          var rank = 1;
          for (var i = 0; i < list.length; i++) {
            if (i > 0 && list[i].$2 != list[i - 1].$2) rank = i + 1;
            if (rank > 3) break;
            if (rank == 1 && !includeFirst) continue;
            final pid = list[i].$1;
            final val = list[i].$3;
            final label = rank == 1 ? '$title（$val）' : '$title $rank位（$val）';
            if (rank == 1) {
              final hs = honorsOf(pid);
              if (hs != null && hs.any((h) => h.startsWith('$y年') && h.contains(title))) continue;
            }
            addHonor(pid, y, day, label);
          }
        }

        for (final lg in const ['CL', 'PL']) {
          final maxG = max(1, leagueMaxG['$y|$lg'] ?? 143);
          final qPa = max(1, (maxG * 3.1).floor());
          final qOuts = max(3, maxG * 3);
          final batters = <(String, PlayerStats)>[
            for (final e in entries.entries)
              if (teamLeague[e.value.teamId] == lg && (!e.value.isPitcher || e.value.twoWay)) (e.key, e.value.stats),
          ];
          final pitchers = <(String, PlayerStats)>[
            for (final e in entries.entries)
              if (teamLeague[e.value.teamId] == lg && (e.value.isPitcher || e.value.twoWay)) (e.key, e.value.stats),
          ];
          if (batters.isEmpty && pitchers.isEmpty) continue;

          rankTop([for (final (id, s) in batters) if (s.plateAppearances >= qPa && s.atBats > 0) (id, s.battingAverage, fmtRate(s.battingAverage))], '首位打者');
          rankTop([for (final (id, s) in batters) if (s.homeRuns > 0) (id, s.homeRuns, '${s.homeRuns}本')], '本塁打王');
          rankTop([for (final (id, s) in batters) if (s.rbi > 0) (id, s.rbi, '${s.rbi}打点')], '打点王');
          rankTop([for (final (id, s) in batters) if (s.stolenBases > 0) (id, s.stolenBases, '${s.stolenBases}盗塁')], '盗塁王');
          rankTop([for (final (id, s) in batters) if (s.hits > 0) (id, s.hits, '${s.hits}安打')], '最多安打');
          rankTop([for (final (id, s) in batters) if (s.plateAppearances >= qPa) (id, s.obp, fmtRate(s.obp))], '最高出塁率');
          rankTop([for (final (id, s) in pitchers) if (s.inningsPitched >= qOuts) (id, s.era, s.era.toStringAsFixed(2))], '最優秀防御率', ascending: true);
          rankTop([for (final (id, s) in pitchers) if (s.wins > 0) (id, s.wins, '${s.wins}勝')], '最多勝');
          rankTop([for (final (id, s) in pitchers) if (s.pitcherStrikeouts > 0) (id, s.pitcherStrikeouts, '${s.pitcherStrikeouts}奪三振')], '最多奪三振');
          rankTop([for (final (id, s) in pitchers) if (s.wins >= 13 && (s.wins + s.losses) > 0) (id, s.wins / (s.wins + s.losses), fmtRate(s.wins / (s.wins + s.losses)))], '最高勝率');
          rankTop([for (final (id, s) in pitchers) if (s.saves > 0) (id, s.saves, '${s.saves}S')], '最多セーブ');
          rankTop([for (final (id, s) in pitchers) if (s.holds > 0) (id, s.holds, '${s.holds}H')], '最優秀中継ぎ');

          rankTop([for (final (id, s) in batters) if (s.doubles > 0) (id, s.doubles, '${s.doubles}二塁打')], '最多二塁打', includeFirst: true);
          rankTop([for (final (id, s) in batters) if (s.triples > 0) (id, s.triples, '${s.triples}三塁打')], '最多三塁打', includeFirst: true);
          rankTop([for (final (id, s) in batters) if (s.walks > 0) (id, s.walks, '${s.walks}四球')], '最多四球', includeFirst: true);
          rankTop([for (final (id, s) in batters) if (s.plateAppearances >= qPa && s.atBats > 0) (id, s.slg, fmtRate(s.slg))], '最高長打率', includeFirst: true);
          rankTop([for (final (id, s) in batters) if (s.plateAppearances >= qPa && s.atBats > 0) (id, s.ops, fmtRate(s.ops))], '最高OPS', includeFirst: true);
          rankTop([for (final (id, s) in batters) if (s.strikeouts > 0) (id, s.strikeouts, '${s.strikeouts}三振')], '最多三振', includeFirst: true);
          rankTop([for (final (id, s) in pitchers) if (s.apps > 0) (id, s.apps, '${s.apps}登板')], '最多登板', includeFirst: true);
        }

        // 3c. シーズン連続記録（〇年連続…）
        int streakOf(Map<int, PlayerStats> m, bool Function(PlayerStats s) cond) {
          var n = 0;
          for (var yy = y; ; yy--) {
            final s = m[yy];
            if (s == null || !cond(s)) break;
            n++;
          }
          return n;
        }
        void addBestTier(String pid, Map<int, PlayerStats> m, List<(String, bool Function(PlayerStats))> tiers) {
          for (final (label, cond) in tiers) {
            final n = streakOf(m, cond);
            if (n >= 2) {
              addHonor(pid, y, day, '$n年連続$label');
              break;
            }
          }
        }
        for (final e in entries.entries) {
          final pid = e.key;
          final rec = e.value;
          final m = byPlayer[pid];
          if (m == null) continue;
          if (!rec.isPitcher || rec.twoWay) {
            addBestTier(pid, m, [('全試合出場', (s) => s.games >= 143), ('100試合出場', (s) => s.games >= 100)]);
            addBestTier(pid, m, [('200安打', (s) => s.hits >= 200), ('150安打', (s) => s.hits >= 150), ('100安打', (s) => s.hits >= 100)]);
            addBestTier(pid, m, [for (final v in const [40, 35, 30, 25, 20, 15, 10]) ('$v本塁打', (s) => s.homeRuns >= v)]);
            addBestTier(pid, m, [for (final v in const [100, 90, 80, 70, 60, 50]) ('$v打点', (s) => s.rbi >= v)]);
            addBestTier(pid, m, [for (final v in const [40, 30, 20, 10]) ('$v盗塁', (s) => s.stolenBases >= v)]);
            addBestTier(pid, m, [
              ('トリプルスリー', (s) => s.atBats > 0 && s.battingAverage >= 0.300 && s.homeRuns >= 30 && s.stolenBases >= 30),
              ('3割30本100打点', (s) => s.atBats > 0 && s.battingAverage >= 0.300 && s.homeRuns >= 30 && s.rbi >= 100),
              ('打率3割', (s) => s.plateAppearances >= 400 && s.atBats > 0 && s.battingAverage >= 0.300),
            ]);
          }
          if (rec.isPitcher || rec.twoWay) {
            addBestTier(pid, m, [
              ('防御率0点台', (s) => s.inningsPitched >= 429 && s.era < 1.0),
              ('防御率1点台', (s) => s.inningsPitched >= 429 && s.era < 2.0),
              ('防御率2点台', (s) => s.inningsPitched >= 429 && s.era < 3.0),
            ]);
            addBestTier(pid, m, [for (final v in const [60, 50, 40, 30]) ('$v登板', (s) => s.apps >= v)]);
            addBestTier(pid, m, [for (final v in const [25, 20, 15]) ('$v先発', (s) => s.starts >= v)]);
            addBestTier(pid, m, [for (final v in const [20, 15, 10]) ('$v勝', (s) => s.wins >= v)]);
          }
        }
      }
    } catch (_) {}

    // 4. 過去試合ログ（gameLogs）から試合記録＆連続試合記録を補完
    try {
      final (glogs, _) = await gameLogs();
      for (final e in glogs.entries) {
        final pid = e.key;
        if (honorsOf(pid) == null) continue;
        final lines = [...e.value]..sort((a, b) => a.date.compareTo(b.date) != 0 ? a.date.compareTo(b.date) : a.dh.compareTo(b.dh));
        var hitCur = 0, obCur = 0, hrCur = 0;
        for (final g in lines) {
          final d = g.date;
          final day = '${d.year}年${d.month}月${d.day}日';
          final h = g.n('h'), hr = g.n('hr'), rbi = g.n('rbi'), bb = g.n('bb');
          final pSo = g.pn('so');
          if (h >= 4) addHonor(pid, d.year, day, '1試合$h安打');
          if (hr >= 3) addHonor(pid, d.year, day, '1試合$hr本塁打');
          if (rbi >= 6) addHonor(pid, d.year, day, '1試合$rbi打点');
          if (pSo >= 15) addHonor(pid, d.year, day, '1試合$pSo奪三振');
          if (g.pa > 0) {
            if (h > 0) {
              hitCur++;
            } else {
              if (hitCur >= 10) addHonor(pid, d.year, day, '$hitCur試合連続安打');
              hitCur = 0;
            }
            if (h + bb > 0) {
              obCur++;
            } else {
              if (obCur >= 15) addHonor(pid, d.year, day, '$obCur試合連続出塁');
              obCur = 0;
            }
            if (hr > 0) {
              hrCur++;
            } else {
              if (hrCur >= 4) addHonor(pid, d.year, day, '$hrCur試合連続本塁打');
              hrCur = 0;
            }
          }
        }
      }
    } catch (_) {}

    debugPrint('HONORS BACKFILL V1: +$added');
    return added > 0;
  }

  /// 既存選手の弾道分布をパワーとの相関付き正規分布へ1回だけ標準化する
  bool _standardizeTrajectoryV1(Map<String, String> kv, Map<String, String> dirtyKv) {
    const kKey = 'trajStdV1';
    if (kv[kKey] == '1') return false;
    kv[kKey] = '1';
    dirtyKv[kKey] = '1';
    final seen = Set<Player>.identity();
    final all = <Player>[
      ...teams.expand((t) => t.players),
      ...freeAgents.map((f) => f.player),
      ...foreignPool,
      ...?otherWorld?.allPlayers,
      ...prospects.map((x) => x.player),
      ...?amWorld?.players.map((x) => x.player),
    ];
    var changed = 0;
    for (final p in all) {
      if (!seen.add(p) || (p.isPitcher && !p.twoWay)) continue;
      final r = Random(p.id.hashCode ^ 0x5452414A);
      final tv = Player.standardTrajectoryVal(p.power, r);
      p.setTrajectoryVal(tv);
      changed++;
    }
    debugPrint('TRAJECTORY STANDARDIZED V1: $changed');
    return changed > 0;
  }

  /// NPB在籍年度（seasonRecords / preCareers / 連続在籍区間）と重複して生成された誤った abroad 履歴を除去する（1回限り）
  Future<bool> _repairAbroadNpbOverlapV1(Map<String, String> kv, Map<String, String> dirtyKv) async {
    const kKey = 'abroadNpbCleanV1';
    if (kv[kKey] == '1') return false;
    kv[kKey] = '1';
    dirtyKv[kKey] = '1';

    final npbYearsByPid = <String, Set<int>>{};
    try {
      final rows = await (db.select(db.seasonRecords)..where((t) => t.kind.equals('player') | t.kind.equals('pre'))).get();
      for (final r in rows) {
        npbYearsByPid.putIfAbsent(r.refId, () => <int>{}).add(r.season);
      }
      final preMap = await preCareers();
      for (final e in preMap.entries) {
        final set = npbYearsByPid.putIfAbsent(e.key, () => <int>{});
        for (final py in e.value) {
          set.add(py.year);
        }
      }
    } catch (_) {
      return false;
    }

    final seen = Set<Player>.identity();
    final all = <Player>[
      ...teams.expand((t) => t.players),
      ...freeAgents.map((f) => f.player),
      ...?otherWorld?.allPlayers,
    ];
    final npbActiveIds = {for (final t in teams) for (final p in t.players) p.id};
    final lineRe = RegExp(r'^(\d{4})\s*[　 ]');
    var fixed = 0;

    for (final p in all) {
      if (!seen.add(p) || p.abroad.isEmpty) continue;
      final npbSet = <int>{...?npbYearsByPid[p.id]};
      if (npbActiveIds.contains(p.id)) {
        final py = max(1, p.proYears);
        for (var y = startYear - py + 1; y <= startYear; y++) {
          npbSet.add(y);
        }
      }
      if (npbSet.isEmpty) continue;
      final hasLeftNpb = p.moves.any((mv) => mv.contains('ポスティング') || mv.contains('海外FA') || mv.contains('MLB') || mv.contains('退団') || mv.contains('自由契約') || mv.contains('戦力外'));
      if (npbSet.length >= 2 && !hasLeftNpb) {
        final lo = npbSet.reduce(min), hi = npbSet.reduce(max);
        if (hi - lo <= 15) {
          for (var y = lo; y <= hi; y++) {
            npbSet.add(y);
          }
        }
      }

      final aligned = p.abroadStats.length == p.abroad.length;
      final keptLines = <String>[];
      final keptStats = <PlayerStats>[];
      var removed = false;
      for (var i = 0; i < p.abroad.length; i++) {
        final line = p.abroad[i];
        final m = lineRe.firstMatch(line);
        final y = m != null ? int.tryParse(m.group(1)!) : null;
        if (y != null && npbSet.contains(y)) {
          removed = true;
          continue;
        }
        keptLines.add(line);
        if (aligned) keptStats.add(p.abroadStats[i]);
      }
      if (removed) {
        p.abroad = keptLines;
        if (aligned) p.abroadStats = keptStats;
        fixed++;
      }
    }
    debugPrint('ABROAD NPB OVERLAP CLEAN V1: $fixed');
    return fixed > 0;
  }

  /// 既存セーブの記録・経歴表記を最新ルールへ1回だけ書き換える（S25スロット1等の既存データ修復用）：
  ///  1. 同一試合日の「1試合〇安打」「1試合〇本塁打」「1試合〇打点」を1件に統合
  ///  2. オフシーズン中の未出場選手に残っていた seasonTeams（東/横）をクリア
  ///  3. 既存 chron_YYYY で契約満了後に同球団と再契約した外国人の「退団（帰国）」→「来日して入団」表記を「契約満了」→「再契約」へ整理
  Future<bool> _repairRecordsAndHonorsV2(Map<String, String> kv, Map<String, String> dirtyKv) async {
    const kKey = 'recordsRepairV2';
    if (kv[kKey] == '1') return false;
    kv[kKey] = '1';
    dirtyKv[kKey] = '1';
    var changed = false;

    final seen = Set<Player>.identity();
    final allPlayers = <Player>[
      ...teams.expand((t) => t.players),
      ...freeAgents.map((f) => f.player),
      ...?otherWorld?.allPlayers,
    ];

    final singleGameRe = RegExp(r'^(\d{4}年\d+月\d+日)\s+1試合(\d+安打|\d+本塁打|\d+打点)$');
    List<String> mergeSingleGameHonors(List<String> hs) {
      final byDay = <String, List<String>>{};
      final out = <String>[];
      final placeholderIdx = <String, int>{};
      for (final h in hs) {
        final m = singleGameRe.firstMatch(h);
        if (m == null) {
          out.add(h);
          continue;
        }
        final day = m.group(1)!, part = m.group(2)!;
        final parts = byDay.putIfAbsent(day, () {
          placeholderIdx[day] = out.length;
          out.add('');
          return <String>[];
        });
        if (!parts.contains(part)) parts.add(part);
      }
      if (byDay.isEmpty) return hs;
      int orderOf(String p) => p.endsWith('安打') ? 0 : (p.endsWith('本塁打') ? 1 : 2);
      byDay.forEach((day, parts) {
        parts.sort((a, b) => orderOf(a).compareTo(orderOf(b)));
        out[placeholderIdx[day]!] = '$day 1試合${parts.join('')}';
      });
      return out;
    }

    final isOff = seasonFinished || isBeforeOpeningDay(currentDate) || currentDate.month >= 11;
    for (final p in allPlayers) {
      if (!seen.add(p)) continue;
      final merged = mergeSingleGameHonors(p.honors);
      if (merged.length != p.honors.length) {
        p.honors = merged;
        changed = true;
      }
      if (isOff && p.seasonTeams.isNotEmpty) {
        p.seasonTeams = [];
        changed = true;
      }
    }
    for (final r in retirees) {
      final raw = List<String>.from(r['honors'] as List? ?? const []);
      final merged = mergeSingleGameHonors(raw);
      if (merged.length != raw.length) {
        r['honors'] = merged;
        changed = true;
      }
    }

    // chron_YYYY の「退団（帰国）」直後に同球団へ「来日して入団」している誤表記を再契約へ整形
    final chronKeys = {
      for (final k in kv.keys)
        if (k.startsWith('chron_')) int.tryParse(k.substring(6)),
      ...chronYears.keys,
    }.whereType<int>().toList()
      ..sort();
    for (final y in chronKeys) {
      final list = await chronicleOf(y);
      var dir = false;
      final leaveIdxByPidTeam = <String, int>{};
      for (var i = 0; i < list.length; i++) {
        final e = list[i];
        final pid = e['pid'] as String?;
        final tid = '${e['team'] ?? ''}';
        if (pid == null || tid.isEmpty) continue;
        final k = '$pid|$tid';
        final pt = '${e['pt'] ?? ''}';
        final txt = '${e['t'] ?? ''}';
        if (e['k'] == 'leave' && (pt.contains('退団（帰国）') || txt.contains('退団（帰国）'))) {
          leaveIdxByPidTeam[k] = i;
        } else if (e['k'] == 'join' && (pt.contains('来日して') || txt.contains('来日して')) && leaveIdxByPidTeam.containsKey(k)) {
          final li = leaveIdxByPidTeam.remove(k)!;
          final le = list[li];
          le['pt'] = '${le['pt'] ?? ''}'.replaceAll('を退団（帰国）。', 'を契約満了により自由契約。');
          le['t'] = '${le['t'] ?? ''}'.replaceAll('が退団（帰国）。', 'が契約満了のため自由契約。');
          e['pt'] = pt.replaceFirstMapped(RegExp(r'来日して(.+?)に入団。'), (m) => '${m.group(1)}と再契約。');
          e['t'] = txt.replaceAll('来日して入団', '再契約');
          dir = true;
          changed = true;
        }
      }
      if (dir) {
        chronYears[y] = list;
        dirtyKv['chron_$y'] = jsonEncode(list);
      }
    }

    debugPrint('RECORDS & HONORS REPAIR V2: changed=$changed');
    return changed;
  }

  /// 過去シーズンの年間表彰（awards_YYYY）と選手の表彰（honors）を最新ルールで一括再計算する（1回限り）
  ///  - 新人王（NPB準拠＋出場実績要件）、投票の多様性（MVP/新人王/B9/GG）、GG失策反映、2軍タイトルを過去年度へ反映
  ///  - 試合日付きの記録（プロ初・通算・1試合・連続試合・月間MVP・交流戦等）は保持しつつ、年間表彰・タイトル行だけを差し替える
  Future<bool> _recomputePastAwardsV1(Map<String, String> kv, Map<String, String> dirtyKv) async {
    const kKey = 'recomputePastAwardsV1';
    if (kv[kKey] == '1') return false;
    kv[kKey] = '1';
    dirtyKv[kKey] = '1';

    final years = <int>[];
    for (final k in kv.keys) {
      final m = RegExp(r'^awards_(\d{4})$').firstMatch(k);
      if (m != null) years.add(int.parse(m.group(1)!));
    }
    years.sort();
    if (years.isEmpty) return false;

    final allPlayers = <String, Player>{
      for (final t in teams)
        for (final p in t.players) p.id: p,
      for (final fa in freeAgents) fa.player.id: fa.player,
      for (final p in otherWorld?.allPlayers ?? const <Player>[]) p.id: p,
    };
    final retireeById = <String, Map<String, dynamic>>{
      for (final r in retirees)
        if (r['id'] != null) '${r['id']}': r,
    };

    final allRecRows = await db.select(db.seasonRecords).get();
    final playerRecByYear = <int, List<SeasonRecord>>{};
    final teamRecByYear = <int, List<SeasonRecord>>{};
    for (final r in allRecRows) {
      if (r.kind == 'player') {
        playerRecByYear.putIfAbsent(r.season, () => []).add(r);
      } else if (r.kind == 'team') {
        teamRecByYear.putIfAbsent(r.season, () => []).add(r);
      }
    }

    PlayerStats sumStatsFromYear(String pid, int fromYear) {
      final sum = PlayerStats();
      for (final entry in playerRecByYear.entries) {
        if (entry.key < fromYear) continue;
        for (final r in entry.value) {
          if (r.refId != pid) continue;
          final j = jsonDecode(r.json) as Map<String, dynamic>;
          if (j['stats'] is Map) sum.add(PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)));
          if (j['splits'] is List) {
            for (final sp in j['splits'] as List) {
              if (sp is Map && sp['stats'] is Map) {
                sum.add(PlayerStats.fromJson(Map<String, dynamic>.from(sp['stats'] as Map)));
              }
            }
          }
        }
      }
      return sum;
    }

    PlayerStats subtractStats(PlayerStats total, PlayerStats sub) {
      int pos(int a, int b) => a > b ? a - b : 0;
      return PlayerStats(
        games: pos(total.games, sub.games),
        atBats: pos(total.atBats, sub.atBats),
        hits: pos(total.hits, sub.hits),
        homeRuns: pos(total.homeRuns, sub.homeRuns),
        rbi: pos(total.rbi, sub.rbi),
        walks: pos(total.walks, sub.walks),
        strikeouts: pos(total.strikeouts, sub.strikeouts),
        stolenBases: pos(total.stolenBases, sub.stolenBases),
        doubles: pos(total.doubles, sub.doubles),
        triples: pos(total.triples, sub.triples),
        sacFlies: pos(total.sacFlies, sub.sacFlies),
        hitsAllowed: pos(total.hitsAllowed, sub.hitsAllowed),
        hrAllowed: pos(total.hrAllowed, sub.hrAllowed),
        inningsPitched: pos(total.inningsPitched, sub.inningsPitched),
        earnedRuns: pos(total.earnedRuns, sub.earnedRuns),
        pitcherStrikeouts: pos(total.pitcherStrikeouts, sub.pitcherStrikeouts),
        pitcherWalks: pos(total.pitcherWalks, sub.pitcherWalks),
        wins: pos(total.wins, sub.wins),
        losses: pos(total.losses, sub.losses),
        saves: pos(total.saves, sub.saves),
        holds: pos(total.holds, sub.holds),
        hbp: pos(total.hbp, sub.hbp),
        pitchApps: pos(total.pitchApps, sub.pitchApps),
        starts: pos(total.starts, sub.starts),
      );
    }

    // 年間表彰・タイトル行かどうかの判定（試合日付きの記録・月間MVP・交流戦・シーズン節目・連続記録は残す）
    const awardPrefixes = [
      'MVP', '新人王', '沢村賞', 'カムバック賞', 'ベストナイン', 'ゴールデングラブ',
      '首位打者', '本塁打王', '打点王', '盗塁王', '最多安打', '最高出塁率',
      '最優秀防御率', '最多勝利', '最多勝', '最多奪三振', '最高勝率', '最多セーブ', '最優秀中継ぎ',
      '最多二塁打', '最多三塁打', '最多四球', '最高長打率', '最高OPS', '最多三振', '最多登板',
      '2軍首位打者', '2軍本塁打王', '2軍打点王', '2軍盗塁王', '2軍最優秀防御率', '2軍最多勝', '2軍最多奪三振', '2軍最多セーブ',
    ];
    bool isRecomputedSeasonAward(String h, int year) {
      if (!h.startsWith('$year年')) return false;
      final body = h.replaceFirst(RegExp(r'^\d{4}年(?:\d+月\d+日)?\s*'), '').trim();
      if (body.contains('月間MVP') || body.contains('交流戦') || body.contains('シリーズMVP') || body.contains('球宴')) return false;
      return awardPrefixes.any((p) => body == p || body.startsWith('$p（') || body.startsWith('$p '));
    }

    List<String>? honorsListOf(String pid) {
      final p = allPlayers[pid];
      if (p != null) return p.honors;
      final r = retireeById[pid];
      if (r != null) {
        final l = r['honors'];
        if (l is List<String>) return l;
        final conv = List<String>.from(l as List? ?? const []);
        r['honors'] = conv;
        return conv;
      }
      return null;
    }

    Map<String, dynamic>? prevComputedAwards;
    var updatedYears = 0;

    for (final y in years) {
      final rawAw = kv['awards_$y'];
      if (rawAw == null) continue;
      final oldAw = jsonDecode(rawAw) as Map<String, dynamic>;
      final pRows = playerRecByYear[y] ?? const <SeasonRecord>[];
      if (pRows.isEmpty) {
        prevComputedAwards = oldAw;
        continue;
      }

      // その年のチーム・選手スナップショットを seasonRecords から再構築
      final tInfo = <String, Map<String, dynamic>>{};
      for (final tr in (teamRecByYear[y] ?? const <SeasonRecord>[])) {
        tInfo[tr.teamId] = jsonDecode(tr.json) as Map<String, dynamic>;
      }
      final snapTeams = <Team>[];
      final snapByTeam = <String, Team>{};
      for (final t in leagueTeams) {
        final ti = tInfo[t.id];
        final clone = Team(
          id: t.id,
          name: '${ti?['name'] ?? t.name}',
          shortName: t.shortName,
          league: '${ti?['league'] ?? t.league}',
          players: [],
          wins: (ti?['wins'] as num?)?.toInt() ?? 0,
          losses: (ti?['losses'] as num?)?.toInt() ?? 0,
          draws: (ti?['draws'] as num?)?.toInt() ?? 0,
        );
        snapTeams.add(clone);
        snapByTeam[t.id] = clone;
      }

      final priorCareersY = <String, PlayerStats>{};
      final proYearsY = <String, int>{};
      for (final r in pRows) {
        final stTeam = snapByTeam[r.teamId];
        if (stTeam == null) continue;
        final j = jsonDecode(r.json) as Map<String, dynamic>;
        final stats = j['stats'] is Map ? PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)) : PlayerStats();
        if (j['splits'] is List) {
          for (final sp in j['splits'] as List) {
            if (sp is Map && sp['stats'] is Map) {
              stats.add(PlayerStats.fromJson(Map<String, dynamic>.from(sp['stats'] as Map)));
            }
          }
        }
        final farm = j['farm'] is Map ? PlayerStats.fromJson(Map<String, dynamic>.from(j['farm'] as Map)) : PlayerStats();
        final orig = allPlayers[r.refId];
        final ret = retireeById[r.refId];
        final Player snapP;
        if (orig != null) {
          snapP = Player.fromJson(orig.toJson());
          snapP.seasonStats = stats;
          snapP.farmStats = farm;
          final pyAtY = orig.proYears - (startYear - y);
          proYearsY[r.refId] = pyAtY;
          priorCareersY[r.refId] = subtractStats(orig.career, sumStatsFromYear(r.refId, y));
        } else {
          final isPit = ret != null ? (ret['pitcher'] == true) : ('${j['pos'] ?? ''}' == '投手');
          final retCareer = ret != null && ret['career'] is Map ? PlayerStats.fromJson(Map<String, dynamic>.from(ret['career'] as Map)) : PlayerStats();
          final retYear = (ret?['year'] as num?)?.toInt() ?? y;
          final retPro = (ret?['proYears'] as num?)?.toInt() ?? 1;
          snapP = Player(
            id: r.refId,
            lastName: '${j['name'] ?? ''}',
            isPitcher: isPit,
            mainPos: '${j['pos'] ?? (isPit ? '投手' : '外野手')}',
            age: (j['age'] as num?)?.toInt() ?? 25,
            proYears: retPro - (retYear - y),
            draftInfo: '${ret?['draftInfo'] ?? ''}',
            honors: List<String>.from(ret?['honors'] as List? ?? const []),
          )
            ..seasonStats = stats
            ..farmStats = farm;
          proYearsY[r.refId] = snapP.proYears;
          priorCareersY[r.refId] = subtractStats(retCareer, sumStatsFromYear(r.refId, y));
        }
        stTeam.players.add(snapP);
      }

      // 前年成績（カムバック賞用）
      final prevStatsY = <String, Map<String, dynamic>>{};
      for (final pr in (playerRecByYear[y - 1] ?? const <SeasonRecord>[])) {
        final pj = jsonDecode(pr.json) as Map<String, dynamic>;
        if (pj['stats'] is Map) prevStatsY[pr.refId] = Map<String, dynamic>.from(pj['stats'] as Map);
      }

      final mRows = await db.loadMatchRows(y);
      final yearMatches = <Match>[
        for (final r in mRows.where((r) => r.idx < AppState.farmIdxBase))
          Match.fromJson(jsonDecode(r.json) as Map<String, dynamic>),
      ];

      final recomputed = AwardsEngine.compute(
        year: y,
        teams: snapTeams,
        matches: yearMatches,
        previous: prevComputedAwards,
        prevStats: prevStatsY,
        series: List<Map<String, dynamic>>.from((oldAw['series'] as List? ?? const []).whereType<Map>().map((m) => Map<String, dynamic>.from(m))),
        allStarMvps: List<String>.from(oldAw['allStarMvp'] as List? ?? const []),
        allStarGames: List<Map<String, dynamic>>.from((oldAw['allStarGames'] as List? ?? const []).whereType<Map>().map((m) => Map<String, dynamic>.from(m))),
        championId: oldAw['champion'] as String?,
        priorCareers: priorCareersY,
        proYearsMap: proYearsY,
      );

      final encoded = jsonEncode(recomputed);
      kv['awards_$y'] = encoded;
      dirtyKv['awards_$y'] = encoded;
      prevComputedAwards = recomputed;
      updatedYears++;

      // 既存の年間表彰・タイトル行（year == y）を全選手・引退選手から除去し、再計算結果を付与
      for (final p in allPlayers.values) {
        p.honors.removeWhere((h) => isRecomputedSeasonAward(h, y));
      }
      for (final r in retireeById.values) {
        final hs = honorsListOf('${r['id']}');
        hs?.removeWhere((h) => isRecomputedSeasonAward(h, y));
      }

      final day = '$y年11月1日';
      void addAw(String pid, String label) {
        final hs = honorsListOf(pid);
        if (hs == null) return;
        final entry = '$day $label';
        if (!hs.contains(entry)) hs.add(entry);
      }
      void give(dynamic winners, String label) {
        if (winners is! List) return;
        for (final w in winners) {
          if (w is Map && w['id'] != null) addAw('${w['id']}', label);
        }
      }
      void giveBlock(dynamic block, String label) {
        if (block is! Map || block['none'] == true) return;
        if (block['winners'] is List) {
          give(block['winners'], label);
        } else if (block['id'] != null) {
          addAw('${block['id']}', label);
        }
      }
      final leagues = recomputed['leagues'];
      if (leagues is Map) {
        for (final lgEntry in leagues.values) {
          if (lgEntry is! Map) continue;
          for (final tt in (lgEntry['titles'] as List? ?? const [])) {
            if (tt is Map) give(tt['winners'], '${tt['title']}');
          }
          for (final ld in (lgEntry['leaders'] as List? ?? const [])) {
            if (ld is Map) give(ld['winners'], '${ld['title']}');
          }
          for (final ft in (lgEntry['farmTitles'] as List? ?? const [])) {
            if (ft is Map) give(ft['winners'], '${ft['title']}（${ft['value']}）');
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
      giveBlock(recomputed['sawamura'], '沢村賞');
      giveBlock(recomputed['comeback'], 'カムバック賞');

      // タイトル2〜3位・タイトル外2〜3位も再付与
      String fmtRate(double v) => v.toStringAsFixed(3).replaceFirst(RegExp(r'^0'), '');
      for (final lg in const ['CL', 'PL']) {
        final lgTeams = snapTeams.where((t) => t.league == lg).toList();
        if (lgTeams.isEmpty) continue;
        final maxG = max(1, lgTeams.map((t) => t.wins + t.losses + t.draws).fold(0, max));
        final qPa = max(1, (maxG * 3.1).floor());
        final qOuts = max(3, maxG * 3);
        final batters = [for (final t in lgTeams) for (final p in t.players) if (!p.isPitcher || p.twoWay) p];
        final pitchers = [for (final t in lgTeams) for (final p in t.players) if (p.isPitcher || p.twoWay) p];
        void rank23(List<(Player, num, String)> list, String title, {bool asc = false}) {
          if (list.isEmpty) return;
          list.sort((a, b) => asc ? a.$2.compareTo(b.$2) : b.$2.compareTo(a.$2));
          var rank = 1;
          for (var i = 0; i < list.length; i++) {
            if (i > 0 && list[i].$2 != list[i - 1].$2) rank = i + 1;
            if (rank > 3) break;
            if (rank == 1) continue;
            addAw(list[i].$1.id, '$title $rank位（${list[i].$3}）');
          }
        }
        rank23([for (final p in batters) if (p.seasonStats.plateAppearances >= qPa && p.seasonStats.atBats > 0) (p, p.seasonStats.battingAverage, fmtRate(p.seasonStats.battingAverage))], '首位打者');
        rank23([for (final p in batters) if (p.seasonStats.homeRuns > 0) (p, p.seasonStats.homeRuns, '${p.seasonStats.homeRuns}本')], '本塁打王');
        rank23([for (final p in batters) if (p.seasonStats.rbi > 0) (p, p.seasonStats.rbi, '${p.seasonStats.rbi}打点')], '打点王');
        rank23([for (final p in batters) if (p.seasonStats.stolenBases > 0) (p, p.seasonStats.stolenBases, '${p.seasonStats.stolenBases}盗塁')], '盗塁王');
        rank23([for (final p in batters) if (p.seasonStats.hits > 0) (p, p.seasonStats.hits, '${p.seasonStats.hits}安打')], '最多安打');
        rank23([for (final p in batters) if (p.seasonStats.plateAppearances >= qPa) (p, p.seasonStats.obp, fmtRate(p.seasonStats.obp))], '最高出塁率');
        rank23([for (final p in pitchers) if (p.seasonStats.inningsPitched >= qOuts) (p, p.seasonStats.era, p.seasonStats.era.toStringAsFixed(2))], '最優秀防御率', asc: true);
        rank23([for (final p in pitchers) if (p.seasonStats.wins > 0) (p, p.seasonStats.wins, '${p.seasonStats.wins}勝')], '最多勝');
        rank23([for (final p in pitchers) if (p.seasonStats.pitcherStrikeouts > 0) (p, p.seasonStats.pitcherStrikeouts, '${p.seasonStats.pitcherStrikeouts}奪三振')], '最多奪三振');
        rank23([for (final p in pitchers) if (p.seasonStats.wins >= 13 && (p.seasonStats.wins + p.seasonStats.losses) > 0) (p, p.seasonStats.wins / (p.seasonStats.wins + p.seasonStats.losses), fmtRate(p.seasonStats.wins / (p.seasonStats.wins + p.seasonStats.losses)))], '最高勝率');
        rank23([for (final p in pitchers) if (p.seasonStats.saves > 0) (p, p.seasonStats.saves, '${p.seasonStats.saves}S')], '最多セーブ');
        rank23([for (final p in pitchers) if (p.seasonStats.holds > 0) (p, p.seasonStats.holds, '${p.seasonStats.holds}H')], '最優秀中継ぎ');
        rank23([for (final p in batters) if (p.seasonStats.doubles > 0) (p, p.seasonStats.doubles, '${p.seasonStats.doubles}二塁打')], '最多二塁打');
        rank23([for (final p in batters) if (p.seasonStats.triples > 0) (p, p.seasonStats.triples, '${p.seasonStats.triples}三塁打')], '最多三塁打');
        rank23([for (final p in batters) if (p.seasonStats.walks > 0) (p, p.seasonStats.walks, '${p.seasonStats.walks}四球')], '最多四球');
        rank23([for (final p in batters) if (p.seasonStats.plateAppearances >= qPa && p.seasonStats.atBats > 0) (p, p.seasonStats.slg, fmtRate(p.seasonStats.slg))], '最高長打率');
        rank23([for (final p in batters) if (p.seasonStats.plateAppearances >= qPa && p.seasonStats.atBats > 0) (p, p.seasonStats.ops, fmtRate(p.seasonStats.ops))], '最高OPS');
        rank23([for (final p in batters) if (p.seasonStats.strikeouts > 0) (p, p.seasonStats.strikeouts, '${p.seasonStats.strikeouts}三振')], '最多三振');
        rank23([for (final p in pitchers) if (p.seasonStats.apps > 0) (p, p.seasonStats.apps, '${p.seasonStats.apps}登板')], '最多登板');
      }
    }

    debugPrint('RECOMPUTE PAST AWARDS V1: years=$updatedYears');
    return updatedYears > 0;
  }

  /// 既存セーブの経歴・年表の表記ゆれ／誤表記を一括修復する（1回限り）
  ///  - `$1と再契約。` のリテラル展開漏れを球団名へ復元
  ///  - `YYYY-11-01` の外国人契約満了に付いた `退団（帰国）` を `契約満了のため自由契約` へ統一
  ///  - `...から入団で〇〇へ` の不自然な語順を整形（同オフ同球団での再契約重複は `再契約` へ）
  ///  - `自由契約から入団でXへ（←X）` を `自由契約から再契約でXへ` へ整形
  ///  - `育成再契約で<球団フルネーム>へ` を略称へ統一し、同日重複の `moves` / `chron` を除去
  Future<bool> _repairCareerTextV3(Map<String, String> kv, Map<String, String> dirtyKv) async {
    const kKey = 'careerTextV3';
    if (kv[kKey] == '1') return false;
    kv[kKey] = '1';
    dirtyKv[kKey] = '1';

    var changed = false;
    final fullToShort = <String, String>{for (final t in teams) t.name: teamShort(t)};
    final sameTeamFaRe = RegExp(r'自由契約から(育成契約|入団)で(.+?)へ（←\2）');
    final awkwardFromRe = RegExp(r'(.+?)から入団で(.+?)へ');

    String cleanMove(String m) {
      var s = m;
      s = s.replaceAllMapped(sameTeamFaRe, (x) => x.group(1) == '育成契約' ? '自由契約から育成再契約で${x.group(2)}へ' : '自由契約から再契約で${x.group(2)}へ');
      s = s.replaceAllMapped(awkwardFromRe, (x) => '${x.group(1)}から${x.group(2)}へ入団');
      for (final e in fullToShort.entries) {
        if (s.contains('育成再契約で${e.key}へ')) {
          s = s.replaceAll('育成再契約で${e.key}へ', '育成再契約で${e.value}へ');
        }
      }
      return s;
    }

    List<String> cleanMovesList(List<String> src) {
      final out = <String>[];
      final seen = <String>{};
      for (final raw in src) {
        final cleaned = cleanMove(raw);
        if (seen.add(cleaned)) out.add(cleaned);
      }
      return out;
    }

    final seenPlayers = Set<Player>.identity();
    for (final p in [
      for (final t in teams) ...t.players,
      for (final fa in freeAgents) fa.player,
      ...?otherWorld?.allPlayers,
      ...foreignPool,
    ]) {
      if (!seenPlayers.add(p) || p.moves.isEmpty) continue;
      final cleaned = cleanMovesList(p.moves);
      if (cleaned.length != p.moves.length || [for (var i = 0; i < cleaned.length; i++) if (cleaned[i] != p.moves[i]) i].isNotEmpty) {
        p.moves = cleaned;
        changed = true;
      }
    }
    for (final r in retirees) {
      final raw = r['moves'];
      if (raw is List && raw.isNotEmpty) {
        final list = [for (final x in raw) '$x'];
        final cleaned = cleanMovesList(list);
        if (cleaned.length != list.length || [for (var i = 0; i < cleaned.length; i++) if (cleaned[i] != list[i]) i].isNotEmpty) {
          r['moves'] = cleaned;
          changed = true;
        }
      }
    }

    // 10月〜11/19（育成テンダー開始前）に戦力外通告された育成選手が `育成満了` になっている自由契約区分を `戦力外` に修復
    if (currentDate.month == 10 || (currentDate.month == 11 && currentDate.day < 20)) {
      for (var i = 0; i < freeAgents.length; i++) {
        final fa = freeAgents[i];
        if (fa.reason == '育成満了') {
          freeAgents[i] = FreeAgent(fa.player, fa.fromTeamId, '戦力外', priorityTeamId: fa.priorityTeamId);
          changed = true;
        }
      }
    }

    // transactions の同日重複を除去（例：育成再契約の二重記録）
    if (transactions.length > 1) {
      final seenTx = <String>{};
      final dedupTx = [for (final tx in transactions) if (seenTx.add(tx)) tx];
      if (dedupTx.length != transactions.length) {
        transactions = dedupTx;
        changed = true;
      }
    }

    final chronKeys = {
      for (final k in kv.keys)
        if (k.startsWith('chron_')) int.tryParse(k.substring(6)),
      ...chronYears.keys,
    }.whereType<int>().toList()
      ..sort();

    // 年をまたぐ同オフの退団→再契約（例：11/1 契約満了 → 翌年 12/1 や 1月 再契約）を追跡
    final lastLeaveByPidTeam = <String, DateTime>{};
    final chronAwkwardTeamRe = RegExp(r'が(.+?)から入団で.+?へ。');
    final chronAwkwardPlayerRe = RegExp(r'^(.+?)から入団で.+?へ。?');

    for (final y in chronKeys) {
      final list = await chronicleOf(y);
      if (list.isEmpty) continue;
      var dir = false;
      final dedup = <Map<String, dynamic>>[];
      final seenEntries = <String>{};

      for (final e in list) {
        final dStr = '${e['d'] ?? ''}';
        final tid = '${e['team'] ?? ''}';
        final kind = '${e['k'] ?? ''}';
        final pid = e['pid'] as String?;
        final teamName = teamById(tid)?.name ?? '';
        var txt = '${e['t'] ?? ''}';
        var pt = '${e['pt'] ?? ''}';
        var mod = false;

        // 1) `$1と再契約。` のリテラル展開漏れ修復
        if (pt.contains(r'$1') && teamName.isNotEmpty) {
          pt = pt.replaceAll(r'$1', teamName);
          mod = true;
        }

        // 2) YYYY-11-01（外国人契約満了日）の `退団（帰国）` を `契約満了のため自由契約` へ統一
        if (kind == 'leave' && dStr.endsWith('-11-01') && (txt.contains('退団（帰国）') || pt.contains('退団（帰国）'))) {
          if (txt.contains('が退団（帰国）。')) {
            txt = txt.replaceAll('が退団（帰国）。', 'が契約満了のため自由契約。');
          } else {
            txt = txt.replaceAll('退団（帰国）', '契約満了のため自由契約');
          }
          if (pt.contains('を退団（帰国）。') && teamName.isNotEmpty) {
            pt = '契約満了により$teamNameを自由契約。';
          } else if (pt.contains('退団（帰国）')) {
            pt = pt.replaceAll('退団（帰国）', '契約満了により自由契約');
          }
          mod = true;
        }

        // 2b) 10月〜11/19（育成テンダー開始より前）の `育成契約が満了して退団` は手動の戦力外通告
        final dt = DateTime.tryParse(dStr);
        if (kind == 'leave' && dt != null && (dt.month == 10 || (dt.month == 11 && dt.day < 20)) && (txt.contains('育成契約が満了して退団') || pt.contains('育成契約が満了して'))) {
          txt = txt.replaceAll('育成契約が満了して退団', '戦力外通告を受けて退団');
          pt = pt.replaceAll('育成契約が満了して', '戦力外通告を受けて');
          mod = true;
        }

        // 退団日（契約満了・戦力外・育成満了）を記録
        if (pid != null && tid.isNotEmpty && dt != null && kind == 'leave' && (txt.contains('契約満了') || txt.contains('戦力外') || txt.contains('育成契約が満了'))) {
          lastLeaveByPidTeam['$pid|$tid'] = dt;
        }

        // 3) `...から入団で〇〇へ` の不自然な語順修復（同オフ同球団の退団直後なら再契約へ）
        if (kind == 'join' && (txt.contains('から入団で') || pt.contains('から入団で'))) {
          final key = pid == null ? '' : '$pid|$tid';
          final expDt = key.isEmpty ? null : lastLeaveByPidTeam[key];
          final isResign = expDt != null && dt != null && dt.difference(expDt).inDays >= 0 && dt.difference(expDt).inDays <= 150;
          if (isResign && teamName.isNotEmpty) {
            txt = txt.replaceFirst(chronAwkwardTeamRe, 'が再契約。');
            pt = pt.replaceFirst(chronAwkwardPlayerRe, '$teamNameと再契約。');
            lastLeaveByPidTeam.remove(key);
          } else {
            txt = txt.replaceFirstMapped(chronAwkwardTeamRe, (m) => 'が${m.group(1)}から入団。');
            if (teamName.isNotEmpty) {
              pt = pt.replaceFirstMapped(chronAwkwardPlayerRe, (m) => '${m.group(1)}から$teamNameに入団。');
            }
          }
          mod = true;
        }

        // 3b) 同オフ同球団の退団直後に `自由契約から入団` になっている記録を `自由契約から再契約` へ統一
        if (kind == 'join' && (txt.contains('自由契約から入団') || txt.contains('自由契約から育成契約で入団'))) {
          final key = pid == null ? '' : '$pid|$tid';
          final expDt = key.isEmpty ? null : lastLeaveByPidTeam[key];
          final isResign = expDt != null && dt != null && dt.difference(expDt).inDays >= 0 && dt.difference(expDt).inDays <= 150;
          if (isResign) {
            final ik = txt.contains('育成');
            txt = txt.replaceAll(ik ? '自由契約から育成契約で入団' : '自由契約から入団', ik ? '自由契約から育成再契約' : '自由契約から再契約');
            if (teamName.isNotEmpty) {
              pt = pt.replaceAll(
                ik ? '自由契約から$teamNameに育成契約で入団。' : '自由契約から$teamNameに入団。',
                ik ? '自由契約から$teamNameと育成再契約。' : '自由契約から$teamNameと再契約。',
              );
            }
            lastLeaveByPidTeam.remove(key);
            mod = true;
          }
        }

        if (mod) {
          e['t'] = txt;
          if (e.containsKey('pt') || pt.isNotEmpty) e['pt'] = pt;
          dir = true;
          changed = true;
        }

        // 4) 同日・同選手・同種別・同文面の重複を除去（例：育成再契約の二重記録）
        final sig = '${pid ?? ''}|$dStr|$tid|$kind|$txt';
        if (seenEntries.add(sig)) {
          dedup.add(e);
        } else {
          dir = true;
          changed = true;
        }
      }

      if (dir) {
        chronYears[y] = dedup;
        dirtyKv['chron_$y'] = jsonEncode(dedup);
      }
    }

    debugPrint('CAREER TEXT REPAIR V3: changed=$changed');
    return changed;
  }

  /// 初期日本人選手をすべて大卒（23歳入団）と仮定し、proYears・推測ドラフト順位（同年同球団でOVR順・支配下のみ）・
  /// 推定通算成績・開始前表彰・節目/連続記録をすべて作り直す
  Future<bool> _rebuildUnivDraftAndCareersV1(Map<String, String> kv, Map<String, String> dirtyKv) async {
    const kKey = 'univDraftV2';
    if (kv[kKey] == '1') return false;
    kv[kKey] = '1';
    dirtyKv[kKey] = '1';

    final rows = await (db.select(db.seasonRecords)..where((t) => t.kind.equals('player'))).get();
    final inGameStats = <String, PlayerStats>{};
    final firstTeam = <String, (int, String)>{};
    for (final r in rows) {
      final j = jsonDecode(r.json) as Map<String, dynamic>;
      final h = inGameStats.putIfAbsent(r.refId, () => PlayerStats());
      if (j['stats'] is Map) h.add(PlayerStats.fromJson(Map<String, dynamic>.from(j['stats'] as Map)));
      var team = r.teamId;
      final sp = j['splits'];
      if (sp is List) {
        for (final x in sp) {
          if (x is Map && x['stats'] is Map) h.add(PlayerStats.fromJson(Map<String, dynamic>.from(x['stats'] as Map)));
        }
        if (sp.isNotEmpty && sp.first is Map) team = '${(sp.first as Map)['team']}';
      }
      final ts = j['teams'];
      if ((sp is! List || sp.isEmpty) && ts is List && ts.isNotEmpty) team = '${ts.first}';
      final f = firstTeam[r.refId];
      if (f == null || r.season < f.$1) firstTeam[r.refId] = (r.season, team);
    }

    final currentTeamOf = <String, String>{};
    for (final t in teams) {
      for (final p in t.players) {
        currentTeamOf[p.id] = t.id;
      }
    }
    for (final fa in freeAgents) {
      currentTeamOf.putIfAbsent(fa.player.id, () => fa.fromTeamId);
    }

    final npbPlayers = <Player>[
      ...teams.expand((t) => t.players),
      ...freeAgents.map((f) => f.player),
    ];
    CareerEngine.rebuildInitialUnivDraftAndCareer(
      npbPlayers,
      startYear: startYear,
      initialTeamOf: (p) => firstTeam[p.id]?.$2 ?? currentTeamOf[p.id] ?? '',
      inGameStats: inGameStats,
    );

    final preHonorRe = RegExp(r'^(\d{4})年');
    void stripOldPreAndMilestones(List<String> hs) {
      hs.removeWhere((h) {
        final m = preHonorRe.firstMatch(h);
        if (m != null && int.parse(m.group(1)!) < 2026) return true;
        if (h.contains('通算') && h.contains('達成')) return true;
        if (h.contains('年連続')) return true;
        return false;
      });
    }

    for (final p in npbPlayers) {
      if (!p.joinedInGame && p.nationality != '海外') {
        stripOldPreAndMilestones(p.honors);
      }
    }

    // 引退済みの初期選手も大卒仮定で書き直す
    final idTeamRe = RegExp(r'^([CP]\d+)_P\d+$');
    for (final r in retirees) {
      final id = '${r['id'] ?? ''}';
      if (!idTeamRe.hasMatch(id)) continue;
      final hs = List<String>.from(r['honors'] as List? ?? const []);
      stripOldPreAndMilestones(hs);
      r['honors'] = hs;
    }

    _preCache = null;
    final preMap = await _buildPreCareers();
    final byId = {for (final p in npbPlayers) p.id: p};
    for (final e in preMap.entries) {
      final p = byId[e.key];
      if (p == null) continue;
      for (final py in e.value) {
        for (final h in py.honors) {
          if (!p.honors.contains(h)) p.honors.add(h);
        }
      }
    }

    // 後続の再補完・表彰再計算が新しい推定成績・proYears に基づいて走るようにする
    _careerV2 = true;
    kv['careerV3'] = '1';
    dirtyKv['careerV3'] = '1';
    kv.remove('honorsBackfillV1');
    kv.remove('recordsRepairV2');
    kv.remove('recomputePastAwardsV1');
    debugPrint('UNIV DRAFT & CAREER REBUILT V1: ${npbPlayers.length} players');
    return true;
  }
}
