import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/models/player.dart';
import 'package:npb_pennant_app/utils/codec_utils.dart';
import 'package:npb_pennant_app/utils/schedule_generator.dart';

void main() {
  test('LosslessCodec round-trips Japanese text and leaves legacy plain text intact', () {
    final big = List.generate(40, (i) => '2026/04/${i + 1} 巨人 5-3 阪神 坂本がサヨナラ本塁打').join('\n');
    final enc = LosslessCodec.encodeText(big);
    expect(LosslessCodec.isCompressed(enc), isTrue);
    expect(enc.length, lessThan(big.length));
    expect(LosslessCodec.decodeText(enc), equals(big));

    // Legacy uncompressed string passes through unchanged
    const plain = '{"legacy":true}';
    expect(LosslessCodec.decodeText(plain), equals(plain));
  });

  test('PlayerStats and Match JSON omit defaults losslessly and fix sacBunts', () {
    final empty = PlayerStats();
    expect(empty.toJson(), isEmpty);

    final st = PlayerStats(games: 120, atBats: 450, hits: 135, homeRuns: 22, sacBunts: 14, posGames: {'SS': 115});
    final j = st.toJson();
    expect(j['sacBunts'], 14);
    expect(j.containsKey('triples'), isFalse);
    final back = PlayerStats.fromJson(j);
    expect(back.games, 120);
    expect(back.sacBunts, 14);
    expect(back.posGames, {'SS': 115});
    expect(back.triples, 0);

    // Legacy 'sacB' key still loads
    expect(PlayerStats.fromJson({'sacB': 7}).sacBunts, 7);

    final unplayed = Match(homeTeamId: 'G', awayTeamId: 'T', date: DateTime(2026, 4, 1), matchType: '公式戦');
    final mj = unplayed.toJson();
    expect(mj['date'], '2026-04-01');
    expect(mj.containsKey('playByPlay'), isFalse);
    expect(mj.containsKey('isPlayed'), isFalse);
    final mBack = Match.fromJson(mj);
    expect(mBack.date, DateTime(2026, 4, 1));
    expect(mBack.isPlayed, isFalse);
  });

  test('AppDatabase.compactSeason losslessly compresses pitches and playByPlay/pitchByPitch', () async {
    final db = AppDatabase(NativeDatabase.memory(), false);
    addTearDown(db.close);

    final pitches = List.generate(120, (i) {
      final inPlay = i % 5 == 0;
      return PitchRowsCompanion.insert(
        season: 2024,
        matchIdx: 3,
        seq: i,
        paIndex: i ~/ 4,
        pitchNo: (i % 4) + 1,
        battingHome: i.isEven,
        batter: '山田 哲人',
        batterHand: 'R',
        pitcher: '菅野 智之',
        pitchName: i % 3 == 0 ? 'ストレート' : 'スライダー',
        speed: 148.5 - (i % 7),
        x: -0.42 + (i % 5) * 0.2,
        z: 0.15 - (i % 3) * 0.1,
        inZone: true,
        balls: i % 4,
        strikes: i % 3,
        result: inPlay ? 'インプレー' : '見逃し',
        contact: inPlay ? '芯' : '',
        landX: Value(inPlay ? 12.5 : null),
        landY: Value(inPlay ? 78.25 : null),
        launch: Value(inPlay ? 18.5 : null),
        fielder: inPlay ? '中' : '',
        outcome: inPlay ? '中安' : '',
        playCode: inPlay ? '1B' : '',
        breakDX: 0.125,
        breakDY: -0.25,
      );
    });
    await db.savePitches(pitches);
    final beforePitches = await db.loadPitches(2024, 3);
    expect(beforePitches.length, 120);

    final match = Match(homeTeamId: 'G', awayTeamId: 'T', date: DateTime(2024, 5, 1), matchType: '公式戦')
      ..homeScore = 4
      ..awayScore = 2
      ..isPlayed = true
      ..playByPlay = List.generate(60, (i) => '【${(i ~/ 6) + 1}回表】1球目 ストレート 150km/h ストライク')
      ..pitchByPitch = List.generate(60, (i) => '1球目 ストレート 150km/h ストライク');
    final rawMatchJson = jsonEncode(match.toJson());
    // Insert uncompressed match row directly to verify compactSeason compresses without dropping playByPlay
    await db.into(db.matchRows).insert(MatchRowsCompanion.insert(season: 2024, idx: 3, played: const Value(true), json: rawMatchJson));

    // Compact season 2026 with keepPitchSeasons: 2 -> archives 2024 pitches & compresses 2024 match
    await db.compactSeason(2026, keepPitchSeasons: 2);

    // Live pitch_rows for 2024 are moved to lossless archive
    final rawPitchCount = (await (db.select(db.pitchRows)..where((t) => t.season.equals(2024))).get()).length;
    expect(rawPitchCount, 0);

    // loadPitches and loadSeasonPitches restore every pitch bit-for-bit
    final afterPitches = await db.loadPitches(2024, 3);
    expect(afterPitches.length, beforePitches.length);
    for (var i = 0; i < beforePitches.length; i++) {
      expect(afterPitches[i], equals(beforePitches[i]));
    }
    final seasonPitches = await db.loadSeasonPitches(2024);
    expect(seasonPitches.length, 120);

    // Match row is compressed on disk, and loadMatchRows restores full playByPlay & pitchByPitch
    final rawStored = (await (db.select(db.matchRows)..where((t) => t.season.equals(2024))).getSingle()).json;
    expect(LosslessCodec.isCompressed(rawStored), isTrue);
    expect(rawStored.length, lessThan(rawMatchJson.length));

    final loadedMatches = await db.loadMatchRows(2024);
    final restoredMatch = Match.fromJson(jsonDecode(loadedMatches.single.json) as Map<String, dynamic>);
    expect(restoredMatch.playByPlay, equals(match.playByPlay));
    expect(restoredMatch.pitchByPitch, equals(match.pitchByPitch));

    // allKv hides internal pitchArc_ keys, and news_2024 round-trips compressed
    final bigNews = jsonEncode(List.generate(50, (i) => '5/${i + 1} ニュース本文テスト $i'));
    await db.setKv('news_2024', bigNews);
    final kv = await db.allKv();
    expect(kv['news_2024'], equals(bigNews));
    expect(kv.keys.any((k) => k.startsWith('pitchArc_')), isFalse);
  });
}
