// ignore_for_file: avoid_print, invalid_use_of_visible_for_testing_member
// 経歴の記述の点検（DB＝セーブのコピー）：再契約・退団・テンダー・提携・大リーグ移籍まわりの、選手の移籍記録と年表の文
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:npb_pennant_app/db/app_database.dart';
import 'package:npb_pennant_app/providers/app_state.dart';
import 'package:npb_pennant_app/utils/standings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('career audit', () async {
    SharedPreferences.setMockInitialValues({});
    final env = Platform.environment;
    final tmp = File('${Directory.systemTemp.path}/s25_ca_$pid.sqlite');
    await File(env['DB'] ?? 'backup/s25_20261206_slot1_fixed3.sqlite').copy(tmp.path);
    final a = AppState(AppDatabase(NativeDatabase(tmp)));
    while (!a.loaded) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    print('今日 ${a.currentDate}  開始 ${a.startYear}');
    final all = [for (final t in a.teams) for (final p in t.players) (teamShort(t), p), for (final f in a.freeAgents) ('自由契約', f.player)];
    final stay = RegExp(r'再契約|育成テンダー|提携|自由契約');
    var n = 0;
    for (final (t, p) in all) {
      final ms = p.moves.where((m) => stay.hasMatch(m)).toList();
      if (ms.isEmpty) continue;
      if (n++ < 60) print('[$t] ${p.registeredName}${p.ikusei ? '（育成${p.ikuseiYears}年）' : ''}：${p.moves.join(' / ')}');
    }
    print('再契約などの記録がある選手 $n人');
    // 1度目の移籍記録が「←」なしの選手（初めの顔ぶれの推定から漏れる）
    final noArrow = [for (final (t, p) in all) if (p.moves.isNotEmpty && !p.moves.first.contains('（←') && p.draftYear < a.startYear - 1) '[$t] ${p.registeredName}：${p.moves.first}'];
    print('1つ目の記録に←がない、はじめからの選手 ${noArrow.length}人：${noArrow.take(20).join('、')}');
    // 年表の退団の文
    final why = <String, int>{};
    for (var y = a.startYear - 3; y <= a.startYear; y++) {
      for (final e in await a.chronicleOf(y)) {
        if (e['k'] != 'leave') continue;
        final t = '${e['t']}'.replaceFirst(RegExp(r'^\S+ \S+?\(\d+\)が'), '');
        why[t.length > 40 ? t.substring(0, 40) : t] = (why[t.length > 40 ? t.substring(0, 40) : t] ?? 0) + 1;
      }
    }
    final ws = why.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
    print('退団の文：${ws.take(40).map((e) => '${e.key}×${e.value}').join('、')}');
    final reg = <String, int>{};
    for (var y = a.startYear - 3; y <= a.startYear; y++) {
      for (final e in await a.chronicleOf(y)) {
        if (e['k'] != 'reg' && e['k'] != 'join') continue;
        final t = '${e['t']}'.replaceFirst(RegExp(r'^\S+ \S+?\(\d+\)'), '').replaceAll(RegExp(r'背番号は\S+'), '').replaceAll(RegExp(r'[^\s]+から'), '〇から');
        reg[t] = (reg[t] ?? 0) + 1;
      }
    }
    final rs = reg.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
    print('入団・登録の文：${rs.take(40).map((e) => '${e.key}×${e.value}').join('、')}');
    for (var y = a.startYear - 3; y <= a.startYear; y++) {
      for (final e in await a.chronicleOf(y)) {
        final t = '${e['t']}';
        if (t.contains('帰国') || t.endsWith('が再契約。') || t.contains('入団で') || t.contains('育成契約が満了')) {
          final pid = e['pid'];
          final p = [...a.teams.expand((t) => t.players), ...a.freeAgents.map((f) => f.player)].where((x) => x.id == pid).firstOrNull;
          final fa = a.freeAgents.where((f) => f.player.id == pid).firstOrNull;
          final ob = a.retirees.any((r) => r['id'] == pid);
          print('  ${e['d']} ${e['team']} $t / pt=${e['pt']} / 今=${p == null ? (ob ? 'OB' : '球界外') : (fa != null ? '自由契約(${fa.reason})' : 'NPB')} moves=${p?.moves}');
        }
      }
    }
    for (final nm in ['山下 誠貴', 'ラッセル・ペンウッド', 'リーランド・ロング', '宮田 孝弘']) {
      final p = all.where((x) => x.$2.registeredName == nm).firstOrNull?.$2;
      if (p == null) continue;
      print('■$nm ${p.draftInfo} プロ${p.proYears}年 育成${p.ikusei} ${p.ikuseiYears}年 年俸${p.salary} 前${p.prevSalary}');
      for (var y = a.startYear - 3; y <= a.startYear; y++) {
        for (final e in await a.chronicleOf(y)) {
          if (e['pid'] == p.id) print('   ${e['d']} ${e['k']} ${e['t']}');
        }
      }
      print('   tx: ${a.transactions.where((t) => t.contains(nm)).join(' | ')}');
    }
    print('自由契約の区分：${{for (final f in a.freeAgents) f.reason: a.freeAgents.where((x) => x.reason == f.reason).length}}');
    final tx = a.transactions.where((s) => s.contains('テンダー') || s.contains('再契約') || s.contains('提携')).take(30);
    print('記録：\n${tx.join('\n')}');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
