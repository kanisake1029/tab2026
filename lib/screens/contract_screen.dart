import 'dart:math';
import 'package:flutter/material.dart';
import '../engine/coach_engine.dart';
import '../engine/other_league_engine.dart';
import '../engine/transfer_engine.dart';
import '../models/amateur.dart';
import '../models/player.dart';
import '../providers/app_state.dart';
import '../utils/app_theme.dart';
import '../utils/grade_utils.dart';
import '../utils/salary_utils.dart';
import '../widgets/contract_offer_sheet.dart';
import '../widgets/player_detail_dialog.dart';
import 'reinforce_screens.dart';

const _sub = Color(0xFF78716C);
const _ink = Color(0xFF1C1917);

/// 契約更改（11月）：年俸（50万円単位）と年数（1〜12年）を提示する。転任・引退勧告・自由契約も打診できる
class ContractScreen extends StatefulWidget {
  final AppState app;
  const ContractScreen({super.key, required this.app});

  @override
  State<ContractScreen> createState() => _ContractScreenState();
}

class _ContractScreenState extends State<ContractScreen> {
  static bool _ikusei = false;
  int _section = 0; // 0: 契約更改・再契約, 1: 戦力外リスト（10/1〜）
  AppState get app => widget.app;

  void _toast(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  String _statsLine(Player p) {
    final s = app.lastSeasonStatsOf(p);
    final prev = app.priorSeasonStatsOf(p);
    final hasPrev = prev != null && (prev.games > 0 || prev.pitchApps > 0 || prev.inningsPitched > 0);
    if (s == null || (s.games == 0 && s.pitchApps == 0 && s.inningsPitched == 0)) return '前季1軍 出場なし';
    if (p.isPitcher) {
      final ip = s.inningsPitched;
      final ipText = '${ip ~/ 3}${ip % 3 == 0 ? '' : '.${ip % 3}'}';
      final curApps = s.apps > 0 ? s.apps : s.games;
      final yoy = hasPrev ? '（前年 ${prev.apps > 0 ? prev.apps : prev.games}→$curApps登板）' : '';
      return '前季1軍 $curApps登板 $ipText回 ${s.wins}勝${s.losses}敗 防${ip == 0 ? '-' : s.era.toStringAsFixed(2)}$yoy';
    }
    final avg = s.atBats == 0 ? '-' : s.battingAverage.toStringAsFixed(3).replaceFirst(RegExp(r'^0'), '');
    final yoy = hasPrev ? '（前年 ${prev.games}→${s.games}試合）' : '';
    return '前季1軍 ${s.games}試合 打率$avg ${s.homeRuns}本 ${s.rbi}点$yoy';
  }

  Widget _badge(String label, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
        child: Text(label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: fg)),
      );

  Widget _sectionHeader(String title, int count, Color color) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
        child: Row(children: [
          Container(width: 4, height: 15, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 6),
          Text(title, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w900, color: color)),
          const SizedBox(width: 6),
          _badge('$count人', color.withValues(alpha: 0.12), color),
        ]),
      );

  Widget _playerCard(Player p, {required bool isPending}) {
    final ask = app.renewAsk(p);
    final prefY = app.renewPreferredYears(p);
    final isDraftRookie = p.draftYear == app.currentDate.year;
    final isOffJoin = !isDraftRookie && p.offJoin == app.offseasonYear;
    final isMulti = app.inMultiYear(p);
    final isDone = app.renewalDone(p) || (app.currentDate.month >= 12 && !isPending && !isMulti && !isDraftRookie && !isOffJoin);

    Widget statusBadge;
    if (app.isPostingFailedRenew(p)) {
      statusBadge = _badge('ポスティング不成立・未更改', const Color(0xFFDBEAFE), const Color(0xFF1D4ED8));
    } else if (isPending) {
      statusBadge = _badge('未更改', const Color(0xFFDBEAFE), const Color(0xFF1D4ED8));
    } else if (isDone) {
      statusBadge = _badge('更改済み${p.contractYears > 1 ? '（${p.contractYears}年）' : ''}', const Color(0xFFDCFCE7), const Color(0xFF15803D));
    } else if (isOffJoin) {
      statusBadge = _badge('契約済み${p.contractYears > 1 ? '（${p.contractYears}年）' : ''}', const Color(0xFFDCFCE7), const Color(0xFF15803D));
    } else if (isMulti) {
      statusBadge = _badge('複数年（残${p.contractYears}年）', const Color(0xFFE2E8F0), const Color(0xFF475569));
    } else if (isDraftRookie) {
      statusBadge = _badge('新人（来年から）', const Color(0xFFE2E8F0), const Color(0xFF475569));
    } else {
      statusBadge = _badge('対象外', const Color(0xFFE2E8F0), const Color(0xFF475569));
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      color: isPending ? Colors.white : const Color(0xFFF1F5F9),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: isPending ? const Color(0xFF93C5FD) : const Color(0xFFE2E8F0)),
      ),
      child: InkWell(
        onTap: () => _open(p),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          child: Row(children: [
            if (isPending) ...[
              Container(width: 3.5, height: 42, decoration: BoxDecoration(color: const Color(0xFF2563EB), borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text(
                      '${p.registeredName}　${p.isPitcher ? '投手' : p.mainPosition}　${p.age}歳',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: isPending ? _ink : _sub),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  statusBadge,
                ]),
                const SizedBox(height: 4),
                Wrap(spacing: 10, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text('今 ${formatSalary(p.salary)}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _ink)),
                  if (isPending)
                    Text(
                      '希望 ${formatSalary(ask)}（$prefY年）',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8)),
                    ),
                  Text('信頼 ${p.trust}・愛着 ${p.teamLove}', style: const TextStyle(fontSize: 11.5, color: _sub)),
                ]),
                const SizedBox(height: 2),
                Text(_statsLine(p), style: const TextStyle(fontSize: 11, color: _sub)),
              ]),
            ),
            IconButton(
              icon: const Icon(Icons.person_search_outlined, size: 20),
              tooltip: '選手詳細',
              onPressed: () => showPlayerDetail(context, app, p, allowActions: false),
            ),
            const Icon(Icons.chevron_right, color: _sub),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final my = app.myTeam;
    if (my == null) return const Scaffold(body: Center(child: Text('球団が選ばれていません')));
    final allInTab = my.players.where((p) => p.ikusei == _ikusei && !app.isPostingPending(p)).toList()..sort((a, b) => b.salary.compareTo(a.salary));
    bool isPending(Player p) => app.canRenewPlayer(p);
    final pendingList = allInTab.where(isPending).toList();
    final doneList = allInTab.where((p) => !isPending(p)).toList();
    final left = my.players.where((p) => app.canRenewPlayer(p)).length;
    final hasPostingFailed = my.players.any((p) => app.isPostingFailedRenew(p));
    final total = my.players.fold<int>(0, (a, p) => a + p.salary);
    return Scaffold(
      backgroundColor: const Color(0xFFF5F5F4),
      appBar: AppBar(
        title: const Text('契約更改・戦力外・再契約'),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.badge_outlined, size: 18),
            label: const Text('支配下・育成管理', style: TextStyle(fontSize: 12)),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => RosterManageScreen(app: app)));
              if (mounted) setState(() {});
            },
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 10, 12, 24), children: [
        SegmentedButton<int>(
          segments: [
            const ButtonSegment(value: 0, label: Text('契約更改・再契約')),
            ButtonSegment(value: 1, label: Text('戦力外リスト${app.releaseList.isNotEmpty ? '(${app.releaseList.length})' : ''}')),
          ],
          selected: {_section},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => _section = v.first),
        ),
        const SizedBox(height: 8),
        if (_section == 1) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
            child: Text(
              app.canEditReleaseList
                  ? '10月1日〜シーズン終了まで「戦力外リスト」を作れます。リストの選手は、シーズンを終えたとき（ホームの「オフシーズンへ」）にまとめて戦力外通告され、自由契約になります（いま ${app.releaseList.length}人）。すぐに手放すときは「戦力外通告・育成」の画面から。'
                  : '戦力外リストの編集は10月1日〜シーズン終了まで行えます（オフシーズン中の戦力外通告・育成再契約は「契約更改・再契約」または右上の「支配下・育成管理」から即時実行できます）。',
              style: const TextStyle(fontSize: 12, color: _sub, height: 1.5),
            ),
          ),
          const SizedBox(height: 8),
          for (final p in (my.players.where((x) => !x.isPartner).toList()..sort((a, b) => a.ovr.compareTo(b.ovr))))
            Card(
              margin: const EdgeInsets.only(bottom: 5),
              color: app.releaseList.contains(p.id) ? const Color(0xFFFEF2F2) : Colors.white,
              child: CheckboxListTile(
                dense: true,
                value: app.releaseList.contains(p.id),
                onChanged: app.canEditReleaseList
                    ? (_) {
                        app.toggleReleaseList(p.id);
                        setState(() {});
                      }
                    : null,
                title: Text('${p.registeredName}（${p.isPitcher ? '投手' : p.mainPosition}・${p.age}歳・OVR${p.ovr}${p.ikusei ? '・育成' : ''}）',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                subtitle: Text('${formatSalary(p.salary)}　${_statsLine(p)}', style: const TextStyle(fontSize: 11, color: _sub)),
                secondary: IconButton(
                  icon: const Icon(Icons.person_search_outlined, size: 18),
                  onPressed: () => showPlayerDetail(context, app, p, allowActions: false),
                ),
              ),
            ),
        ] else ...[
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
          child: Text(
            app.renewalOpen
                ? '11月が契約更改の期間です（まだ $left人）。年俸は50万円単位、年数は1〜12年で提示できます（減額制限：1億超−40%・以下−25%）。信頼の低い選手に大きな減俸を出すと退団することがあります。'
                    '12月1日に、まだの選手は希望額（1年）で更改します。年俸の総額 ${formatSalary(total)}'
                : (hasPostingFailed
                    ? 'ポスティング不成立で残留した選手の契約更改ができます（まだ $left人・12月31日まで）。年俸の総額 ${formatSalary(total)}'
                    : '契約更改は11月です（12月1日に、まだの選手は希望額で更改します）。今は見るだけです。年俸の総額 ${formatSalary(total)}'),
            style: const TextStyle(fontSize: 12, color: _sub, height: 1.5),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          SegmentedButton<bool>(
            segments: const [ButtonSegment(value: false, label: Text('支配下')), ButtonSegment(value: true, label: Text('育成'))],
            selected: {_ikusei},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _ikusei = v.first),
          ),
          const Spacer(),
          if (left > 0)
            FilledButton(
              onPressed: () {
                final n = app.renewAllAtAsk();
                _toast('$n人を希望額で更改しました');
                setState(() {});
              },
              child: const Text('残りを希望額で'),
            ),
        ]),
        const SizedBox(height: 8),
        if (app.priorityForeigns.isNotEmpty) ...[
          const Text('契約満了・優先交渉（外国人：12月14日まで）', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF1E3A8A))),
          const SizedBox(height: 4),
          for (final fa in app.priorityForeigns)
            Card(
              margin: const EdgeInsets.only(bottom: 6),
              color: const Color(0xFFEFF6FF),
              child: ListTile(
                title: Text('${fa.player.registeredName}　${fa.player.isPitcher ? '投手' : fa.player.mainPosition}　${fa.player.age}歳', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Wrap(spacing: 10, runSpacing: 2, children: [
                    Text('前年 ${formatSalary(fa.player.salary)}', style: const TextStyle(fontSize: 12)),
                    Text('希望 ${formatSalary(app.renewAsk(fa.player))}（${app.renewPreferredYears(fa.player)}年）', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
                    Text('優先期限 12/14まで　信頼 ${fa.player.trust}・愛着 ${fa.player.teamLove}', style: const TextStyle(fontSize: 12)),
                  ]),
                  Text(_statsLine(fa.player), style: const TextStyle(fontSize: 11, color: _sub)),
                ]),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    icon: const Icon(Icons.person_search_outlined, size: 20),
                    tooltip: '選手詳細',
                    onPressed: () => showPlayerDetail(context, app, fa.player, allowActions: false),
                  ),
                  const Icon(Icons.chevron_right),
                ]),
                onTap: () => _openPriorityForeign(fa),
              ),
            ),
          const SizedBox(height: 8),
        ],
        if (pendingList.isNotEmpty) ...[
          _sectionHeader('未更改選手', pendingList.length, const Color(0xFF1D4ED8)),
          for (final p in pendingList) _playerCard(p, isPending: true),
        ],
        if (doneList.isNotEmpty) ...[
          _sectionHeader('更改済み・対象外', doneList.length, const Color(0xFF475569)),
          for (final p in doneList) _playerCard(p, isPending: false),
        ],
        ],
      ]),
    );
  }

  Future<void> _openPriorityForeign(FreeAgent fa) async {
    final p = fa.player;
    final prefY = app.renewPreferredYears(p).clamp(1, 12);
    final res = await showContractOfferSheet(
      context: context,
      app: app,
      player: p,
      title: '契約満了外国人（優先再契約交渉）',
      subtitle: '優先期限：12月14日まで（3回保留で自由契約）　信頼 ${p.trust}・愛着 ${p.teamLove}',
      initialYears: prefY,
      maxYears: 12,
      preferredYears: prefY,
      askForYears: (y) => app.renewAskFor(p, y),
      allowIkusei: true,
      showCurrentSalaryDiff: true,
      submitLabel: '再契約を提示',
    );
    if (res == null || !mounted) return;
    final msg = app.offerForeignReSign(fa, res.salary, res.years, ikusei: res.ikusei);
    _toast(msg);
    setState(() {});
  }

  Future<void> _open(Player p) async {
    final prefY = app.renewPreferredYears(p).clamp(1, 12);
    final canRenew = app.canRenewPlayer(p);
    final res = await showContractOfferSheet(
      context: context,
      app: app,
      player: p,
      title: '契約更改',
      subtitle: '信頼 ${p.trust}・愛着 ${p.teamLove}　提示 ${app.renewTries[p.id] ?? 0}回',
      initialYears: prefY,
      maxYears: 12,
      preferredYears: prefY,
      askForYears: (y) => app.renewAskFor(p, y),
      initialSalary: app.renewalDone(p) ? p.salary : app.renewAskFor(p, prefY),
      minSalary: p.ikusei ? 250 : 450,
      showCurrentSalaryDiff: true,
      showOfferForm: canRenew,
      submitLabel: '提示する',
      extraSection: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('ほかの打診', style: TextStyle(fontWeight: FontWeight.w900)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, children: [
          if (!p.ikusei && app.canReSignIkusei)
            OutlinedButton(
              onPressed: () async {
                if (!await _confirm('${p.registeredName}と育成選手として再契約しますか？（年俸上限600万円・背番号3桁）')) return;
                final err = app.reSignIkusei(p);
                if (!mounted) return;
                Navigator.pop(context);
                _toast(err ?? '${p.registeredName}と育成再契約しました');
                setState(() {});
              },
              child: const Text('育成で再契約'),
            ),
          if (!p.isPartner) ...[
            OutlinedButton(onPressed: () => _role(context, p, coach: true), child: const Text('コーチに転任')),
            OutlinedButton(onPressed: () => _role(context, p, coach: false), child: const Text('スカウトに転任')),
            OutlinedButton(
              onPressed: () async {
                if (!await _confirm('${p.registeredName}に引退を勧めますか？（断られると信頼が下がり、信頼が低いと退団します）')) return;
                final msg = app.adviseRetire(p);
                if (!mounted) return;
                Navigator.pop(context);
                _toast(msg);
                setState(() {});
              },
              child: const Text('引退勧告'),
            ),
            OutlinedButton(
              onPressed: () async {
                if (!await _confirm('${p.registeredName}に戦力外を通告しますか？（自由契約の一覧に移り、どの球団も獲れます。1月31日までに契約がなければ引退）')) return;
                final err = app.releasePlayer(p);
                if (!mounted) return;
                Navigator.pop(context);
                _toast(err ?? '${p.registeredName}に戦力外を通告しました（自由契約）');
                setState(() {});
              },
              style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFDC2626)),
              child: const Text('戦力外通告'),
            ),
          ],
        ]),
        if (p.isPartner)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '提携選手（${p.partnerMlb}・${p.partnerUntil}年オフまで）は期間中の戦力外通告・引退・転任・トレードはできません（年俸交渉・育成再契約は可）。',
              style: const TextStyle(fontSize: 11, color: _sub),
            ),
          ),
        const SizedBox(height: 6),
        const Text('転任・引退は、ベテランほど受け入れやすく、信頼が高いほど受け入れやすい。主力は断りやすい。育成への切り替えは、これまでどおり自動です。', style: TextStyle(fontSize: 11, color: _sub)),
      ]),
    );
    if (res == null || !mounted || !canRenew) return;
    final msg = app.offerRenewal(p, res.salary, res.years);
    _toast(msg);
    setState(() {});
  }

  Future<bool> _confirm(String q) async =>
      await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(content: Text(q), actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('やめる')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('打診する'))]),
      ) ==
      true;

  /// 転任の役職を選ぶ（転向時の予想コーチ・スカウト能力プレビュー付き）
  Future<void> _role(BuildContext sheet, Player p, {required bool coach}) async {
    final roles = coach
        ? [...CoachEngine.roles1G, ...CoachEngine.roles2G, ...CoachEngine.roles3G]
        : [
            'チーフスカウト',
            for (final rg in amRegions) '${CoachEngine.regionScoutPrefix}$rg',
            for (final l in OtherLeagueEngine.leagues.values) '${CoachEngine.overseasScoutPrefix}${l.id}',
          ];
    final preview = TransferEngine.obFromPlayer(p, app.myTeamId, Random(p.id.hashCode ^ 0xC0AC));
    final previewKeys = coach
        ? (p.isPitcher
            ? const ['球速球威', '制球', 'スタミナ', '変化球', '人望', '育成眼']
            : const ['打撃', '守備', '走塁', '人望', '育成眼'])
        : const ['スカウト眼力', '人望', '育成眼'];
    String label(String r) => r.startsWith(CoachEngine.overseasScoutPrefix) ? '海外スカウト（${OtherLeagueEngine.leagues[r.substring(CoachEngine.overseasScoutPrefix.length)]?.name}）' : (coach && !r.startsWith('2軍') && !r.startsWith('3軍') ? '$rコーチ' : r);
    final role = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => ListView(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 6), child: Text('${p.registeredName}を${coach ? 'コーチ' : 'スカウト'}に（今その役職の人は外れます。3軍コーチ・スカウトは人数に空きがあれば加わります）', style: const TextStyle(fontSize: 12, color: _sub))),
        Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFE2E8F0))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('転向時の予想能力（タイプ：${preview.type}）', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: _ink)),
            const SizedBox(height: 6),
            Wrap(spacing: 10, runSpacing: 4, children: [
              for (final k in previewKeys)
                Builder(builder: (_) {
                  final v = preview.expected[k] ?? 50;
                  final g = GradeUtils.getGrade(v);
                  return Row(mainAxisSize: MainAxisSize.min, children: [
                    Text('$k ', style: const TextStyle(fontSize: 11, color: _sub)),
                    Text('$g$v', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: AppTheme.getGradeColor(g))),
                  ]);
                }),
            ]),
          ]),
        ),
        for (final r in roles) ListTile(dense: true, title: Text(label(r)), onTap: () => Navigator.pop(c, r)),
      ]),
    );
    if (role == null) return;
    final msg = app.offerStaffRole(p, role);
    if (sheet.mounted) Navigator.pop(sheet);
    _toast(msg);
    setState(() {});
  }
}
