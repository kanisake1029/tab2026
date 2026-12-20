import 'package:flutter/material.dart';
import '../engine/roster_engine.dart';
import '../models/player.dart';
import '../models/team.dart';
import '../providers/app_state.dart';
import '../widgets/player_row.dart';
import 'order_tabs/lineup_tab.dart';
import 'order_tabs/order_shared.dart';
import 'order_tabs/pitcher_tab.dart';

/// 他球団（CPU）の起用を決めて固定する
///  ・打順・投手は自球団のオーダーと同じ画面（ドラッグで入れ替え）。動かした選手は自動で固定される
///  ・固定した選手は、毎週の組み直しやトレードのあとの組み直しでも、その起用のまま（怪我で出られない間は代わりが入る）
class CpuOrderScreen extends StatefulWidget {
  final AppState appState;
  final Team team;
  const CpuOrderScreen({super.key, required this.appState, required this.team});

  @override
  State<CpuOrderScreen> createState() => _CpuOrderScreenState();
}

const _sub = Color(0xFF78716C);

/// 選手の今の起用（固定の文字列と同じ形）。1軍にいなければ null
String? cpuAssignment(Team t, String id) {
  for (var i = 0; i < t.lineup.length; i++) {
    if (t.lineup[i].playerId == id) return 'L:$i:${t.lineup[i].position}';
  }
  final ri = t.activeRotation.indexOf(id);
  if (ri >= 0) return 'R:$ri';
  final role = t.pitcherRoles[id];
  if (role != null && t.roster1G.contains(id)) return 'P:$role';
  return t.roster1G.contains(id) ? '1' : null;
}

/// 固定の文字列を読める形に
String cpuLockText(String v) {
  final s = v.split(':');
  return switch (s[0]) {
    'L' when s.length >= 3 => '${(int.tryParse(s[1]) ?? 0) + 1}番・${s[2]}',
    'R' when s.length >= 2 => '先発${(int.tryParse(s[1]) ?? 0) + 1}番手',
    'P' when s.length >= 2 => s[1],
    _ => '1軍',
  };
}

class _CpuOrderScreenState extends State<CpuOrderScreen> with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 3, vsync: this);
  late Map<String, String?> _before = _snapshot();

  Team get t => widget.team;

  Map<String, String?> _snapshot() => {for (final p in t.players) p.id: cpuAssignment(t, p.id)};

  @override
  void initState() {
    super.initState();
    _tab.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tab.dispose();
    selectedOrderPlayer.value = null;
    super.dispose();
  }

  /// 打順・投手の画面で変えたあと：起用が変わった選手を、新しい起用で固定する（スタメン・先発・役割から外れた選手は固定を外す）
  void _changed() {
    final now = _snapshot();
    for (final p in t.players) {
      final a = now[p.id], b = _before[p.id];
      if (a == b) continue;
      if (a != null && a != '1') {
        t.cpuLocks[p.id] = a;
      } else if (t.cpuLocks[p.id] != '1' || a == null) {
        t.cpuLocks.remove(p.id);
      }
    }
    _before = now;
    widget.appState.updateAndSave();
    setState(() {});
  }

  void _save() {
    _before = _snapshot();
    widget.appState.updateAndSave();
    setState(() {});
  }

  /// 2軍の選手を1軍へ上げて固定する。1軍が満員なら、固定もスタメン・先発・役割もない同じ種類の選手を2軍へ
  void _callUp(Player p) {
    final pmap = {for (final x in t.players) x.id: x};
    if (t.roster1G.length >= RosterEngine.max1G) {
      final busy = {...t.cpuLocks.keys, ...t.lineup.map((l) => l.playerId), ...t.activeRotation, ...t.pitcherRoles.keys};
      final down = (t.roster1G.map((id) => pmap[id]).whereType<Player>().where((x) => !busy.contains(x.id) && x.isPitcher == p.isPitcher).toList()
            ..sort((a, b) => a.ovr.compareTo(b.ovr)))
          .firstOrNull;
      if (down == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('1軍が満員で、入れ替えられる選手がいません')));
        return;
      }
      t.roster1G.remove(down.id);
    }
    t.roster1G.add(p.id);
    t.cpuLocks[p.id] = '1';
    t.refreshActive26();
    _save();
  }

  void _lockAll() {
    for (final l in t.lineup) {
      t.cpuLocks[l.playerId] = cpuAssignment(t, l.playerId)!;
    }
    for (final id in [...t.activeRotation.where((e) => e.isNotEmpty), ...t.pitcherRoles.keys.where(t.roster1G.contains)]) {
      final a = cpuAssignment(t, id);
      if (a != null) t.cpuLocks[id] = a;
    }
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final pmap = {for (final p in t.players) p.id: p};
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text('${t.name}　起用', overflow: TextOverflow.ellipsis),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF111827),
        elevation: 0,
        bottom: TabBar(controller: _tab, tabs: [const Tab(text: '打順'), const Tab(text: '投手'), Tab(text: '固定 ${t.cpuLocks.length}')]),
      ),
      body: Column(children: [
        Container(
          width: double.infinity,
          color: const Color(0xFFFFFBEB),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: const Text('ドラッグで動かした選手は、その起用で固定されます。固定は毎週の組み直し・トレードのあとも残ります', style: TextStyle(fontSize: 11, color: _sub)),
        ),
        Expanded(
          child: TabBarView(controller: _tab, physics: const NeverScrollableScrollPhysics(), children: [
            LineupTab(key: const ValueKey('cpuL'), team: t, appState: widget.appState, onRosterChanged: _changed, playerMap: pmap, level: 1),
            PitcherTab(key: const ValueKey('cpuP'), team: t, appState: widget.appState, onRosterChanged: _changed, playerMap: pmap, level: 1),
            _locks(pmap),
          ]),
        ),
      ]),
    );
  }

  Widget _locks(Map<String, Player> pmap) {
    final locked = t.cpuLocks.entries.where((e) => pmap.containsKey(e.key)).toList();
    final farm = t.players.where((p) => !p.ikusei && !t.roster1G.contains(p.id)).toList()..sort((a, b) => b.ovr.compareTo(a.ovr));
    return ListView(padding: const EdgeInsets.all(10), children: [
      Wrap(spacing: 8, runSpacing: 6, children: [
        FilledButton.tonal(onPressed: _lockAll, child: const Text('今のスタメン・先発・役割をすべて固定')),
        OutlinedButton(
          onPressed: locked.isEmpty
              ? null
              : () {
                  t.cpuLocks.clear();
                  _save();
                },
          child: const Text('固定をすべて外す'),
        ),
      ]),
      const SizedBox(height: 8),
      Text('固定している選手 ${locked.length}人', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
      if (locked.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('ありません（監督の判断で毎週組み直します）', style: TextStyle(color: _sub))),
      for (final e in locked)
        PlayerRow(
          player: pmap[e.key]!,
          date: widget.appState.currentDate,
          leading: SizedBox(width: 64, child: Text(cpuLockText(e.value), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800))),
          trailing: IconButton(
            tooltip: '固定を外す',
            icon: const Icon(Icons.lock_open, size: 18),
            onPressed: () {
              t.cpuLocks.remove(e.key);
              _save();
            },
          ),
        ),
      const SizedBox(height: 14),
      const Text('2軍の選手を1軍に上げて固定', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
      const Text('上げたあと、打順・投手の画面で起用を決められます', style: TextStyle(fontSize: 11, color: _sub)),
      for (final p in farm)
        PlayerRow(
          player: p,
          date: widget.appState.currentDate,
          dim: p.isInjuredOut,
          trailing: TextButton(onPressed: p.isInjuredOut ? null : () => _callUp(p), child: const Text('1軍へ')),
        ),
    ]);
  }
}
