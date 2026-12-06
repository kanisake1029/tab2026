// 補強まわりの制度の案内（オフの流れ・ことばの違い）と、育成テンダー・大リーグ移籍／提携枠の画面
import 'package:flutter/material.dart';
import '../engine/roster_engine.dart';
import '../engine/transfer_engine.dart';
import '../models/player.dart';
import '../providers/app_state.dart';
import '../utils/salary_utils.dart';
import '../utils/standings.dart';
import '../widgets/note_box.dart';
import '../widgets/player_detail_dialog.dart';
import 'contract_screen.dart';
import 'reinforce_screens.dart';

const _ink = Color(0xFF1C1917);
const _sub = Color(0xFF78716C);
const _line = Color(0xFFE7E5E4);
const _bg = Color(0xFFF5F5F4);
const _red = Color(0xFFDC2626);
const _blue = Color(0xFF0369A1);

Widget _box({required Widget child, Color? border, Color? color}) => Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: color ?? Colors.white, border: Border.all(color: border ?? _line), borderRadius: BorderRadius.circular(10)),
      child: child,
    );

Widget _head(String t) => Padding(padding: const EdgeInsets.fromLTRB(2, 14, 2, 6), child: Text(t, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15, color: _ink)));

void _toast(BuildContext context, String? err, String ok) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err ?? ok)));

Future<bool> _confirm(BuildContext context, String title, String body, String ok) async =>
    await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('やめる')), FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(ok))],
      ),
    ) ==
    true;

String _teamName(AppState app, String id) {
  final t = app.teamById(id);
  return t == null ? '-' : teamShort(t);
}

// ───────── 自球団が決めること（補強タブの上・案内の画面で共通） ─────────

/// 自球団がいま決めること：（文言, 期限, 開く画面）
List<(String, String, Widget Function())> myTodos(AppState app) {
  final my = app.myTeam;
  if (my == null) return const [];
  final out = <(String, String, Widget Function())>[];
  final tender = app.myTenderUndecided;
  if (tender.isNotEmpty) out.add(('育成テンダー：${tender.map((p) => p.registeredName).join('、')}の再契約を選ぶ（選ばないと自由契約）', '12/1まで', () => TenderScreen(app: app)));
  final post = my.players.where((p) => app.postingAsk[p.id] == 'ask').toList();
  if (post.isNotEmpty) out.add(('ポスティング：${post.map((p) => p.registeredName).join('、')}の希望を認めるか決める', '12/1まで', () => MlbPartnerScreen(app: app)));
  final stay = my.players.where((p) => app.partnerStay.contains(p.id)).toList();
  if (stay.isNotEmpty) out.add(('提携期間満了：${stay.map((p) => p.registeredName).join('、')}を残すか決める', '12/1まで', () => MlbPartnerScreen(app: app)));
  final slots = app.partnerSlots.where((s) => s['team'] == my.id).length;
  if (slots > 0) out.add(('提携枠：大リーグの球団から迎える選手を選ぶ（$slots枠）', '3/1まで', () => MlbPartnerScreen(app: app)));
  if (app.pendingComp.isNotEmpty) out.add(('FA の補償を選ぶ（${app.pendingComp.length}件）', '', () => FaScreen(app: app)));
  if (app.priorityForeigns.isNotEmpty) out.add(('契約満了の外国人：${app.priorityForeigns.length}人と優先して再契約できる', '12/14まで', () => ContractScreen(app: app)));
  if (app.renewalOpen) {
    final left = my.players.where((p) => app.canRenewPlayer(p)).length;
    if (left > 0) out.add(('契約更改：まだ$left人（決めないと希望額で更改）', '12/1まで', () => ContractScreen(app: app)));
  }
  return out;
}

/// 補強タブの上に出す「オフの流れと制度」と、決めることの一覧
class TransferTodoCard extends StatelessWidget {
  final AppState app;
  final Future<void> Function(Widget) open;
  const TransferTodoCard({super.key, required this.app, required this.open});

  @override
  Widget build(BuildContext context) {
    final todos = myTodos(app);
    return _box(
      border: todos.isEmpty ? _line : const Color(0xFFF59E0B),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(todos.isEmpty ? 'いま決めることはありません' : '決めること ${todos.length}件', style: const TextStyle(fontWeight: FontWeight.w900))),
          TextButton.icon(onPressed: () => open(OffseasonGuideScreen(app: app)), icon: const Icon(Icons.help_outline, size: 18), label: const Text('オフの流れと制度')),
        ]),
        for (final t in todos)
          InkWell(
            onTap: () => open(t.$3()),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.priority_high, size: 15, color: Color(0xFFD97706))),
                const SizedBox(width: 4),
                Expanded(child: Text(t.$1, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700))),
                if (t.$2.isNotEmpty) Text(t.$2, style: const TextStyle(fontSize: 11.5, color: _red, fontWeight: FontWeight.w800)),
                const Icon(Icons.chevron_right, size: 18, color: _sub),
              ]),
            ),
          ),
      ]),
    );
  }
}

// ───────── オフの流れと制度 ─────────

class OffseasonGuideScreen extends StatelessWidget {
  final AppState app;
  const OffseasonGuideScreen({super.key, required this.app});

  @override
  Widget build(BuildContext context) {
    Future<void> open(Widget w) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => w));
    final d = app.currentDate;
    final fa = app.faDeclareDate(d.month >= 3 ? d.year : d.year - 1);
    // 日程：(月, 日, できごと, 自球団がすること, 開く画面)
    final rows = <(int, int, String, String, Widget Function()?)>[
      (10, 1, '戦力外リストを作れる（〜シーズン終了）', 'リストの選手は、シーズン終了時にまとめて戦力外通告', () => ContractScreen(app: app)),
      (10, 25, 'シーズン終了：引退・FA 権の取得・他球団の戦力外通告', '他球団が手放した選手は「自由契約」の一覧へ', () => FreeAgentScreen(app: app)),
      (10, 31, 'ドラフト会議', '本指名は支配下の空きの分だけ', null),
      (11, 1, 'ポスティングの希望・提携期間の満了・外国人の契約満了', 'ポスティングと提携満了は12/1まで、外国人の再契約は12/14まで', () => MlbPartnerScreen(app: app)),
      (11, 1, '契約更改の期間（11月いっぱい）', '年俸と年数を提示。決めない選手は12/1に希望額で', () => ContractScreen(app: app)),
      (11, 12, 'トライアウト', '他球団が自由契約の選手を獲る', () => FreeAgentScreen(app: app)),
      (11, fa.day, 'FA 宣言（11月の第2月曜日）・海外FA', 'FA 選手と12/31まで交渉', () => FaScreen(app: app)),
      (11, 20, '育成テンダーの開始', '自球団の対象選手は12/1までに「支配下で再契約／育成で再契約／自由契約」', () => TenderScreen(app: app)),
      (12, 1, 'ポスティング・育成テンダーの結果、契約更改の締め切り', '', null),
      (12, 9, '現役ドラフト', '', null),
      (12, 14, '外国人の優先交渉の期限', '', null),
      (12, 31, 'FA 交渉の期限', 'どことも契約しなかった FA 選手は自由契約へ', null),
      (1, 15, '他球団が自由契約の選手を獲る', '', () => FreeAgentScreen(app: app)),
      (2, 1, '1/31までに契約がなかった自由契約の選手は引退', '', null),
      (3, 1, '埋まらなかった提携枠が消える', '', () => MlbPartnerScreen(app: app)),
      (7, 31, '支配下登録・トレードの期限', '', () => RosterManageScreen(app: app)),
    ];
    // 10月から始まる1年の中での位置
    int key(int m, int dd) => ((m - 10 + 12) % 12) * 40 + dd;
    final now = key(d.month, d.day);
    final nextIdx = rows.indexWhere((r) => key(r.$1, r.$2) >= now);

    final terms = <(String, String, List<String>, Widget Function()?)>[
      ('戦力外通告', '自球団が選手を手放すこと。手放した選手は「自由契約」になります。',
          ['いつでもできます（10月1日からは「戦力外リスト」に入れて、シーズン終了時にまとめて通告することもできます）', '支配下の選手なら、支配下の枠が1つ空きます', '提携選手は提携の期間中はできません', '画面：「戦力外通告・育成」か、契約更改で選手を選んで「戦力外通告」'],
          () => RosterManageScreen(app: app)),
      ('自由契約', 'どの球団とも契約していない状態の選手です（戦力外通告はその理由の1つ）。',
          ['理由：戦力外・育成満了・FA 未契約・契約更改の決裂・提携期間満了・外国人の契約満了など', 'どの球団も獲れます（他球団は11/12のトライアウトと1/15に獲る）', '1月31日までに契約がなければ引退します', '画面：「自由契約・トライアウト」'],
          () => FreeAgentScreen(app: app)),
      ('支配下登録', '育成選手を支配下に上げることです（背番号が2桁に）。',
          ['7月31日まで。支配下（${RosterEngine.maxShihaika}人）に空きが要ります', '育成選手は1軍の試合に出られません'],
          () => RosterManageScreen(app: app)),
      ('育成再契約', '支配下の選手を、育成選手として結び直すことです。',
          ['オフシーズン（シーズン終了後〜開幕前）だけ', '支配下の枠が1つ空きます。年俸は600万円まで、背番号は3桁に', '育成の年数は通算で数えます（支配下に上げて戻しても0には戻りません）'],
          () => RosterManageScreen(app: app)),
      ('育成テンダー', '育成で通算3年（3年目のシーズンを終えたオフ）の選手が対象になる制度です。',
          ['11月20日に対象が決まり、他球団が支配下契約を提示できます', '自球団の対象選手は、12月1日までに1人ずつ「支配下で再契約／育成で再契約／自由契約」を選びます。選ばないと自由契約', '12月1日に選手が条件（年俸・出場機会・人気）を比べて行き先を選びます。元の球団に優先権はありません', '他球団の支配下の提示があると、育成での再契約よりそちらを選びます', '他球団へ移ると、元の球団に補償（300万円）'],
          () => TenderScreen(app: app)),
      ('契約更改', '来季の年俸と年数を決めることです。',
          ['11月が期間。12月1日に、決めていない選手は希望額（1年）で更改', '大きく下げると、信頼の低い選手は退団（自由契約）することがあります'],
          () => ContractScreen(app: app)),
      ('FA（国内）', '8年で FA 権を取った選手が、ほかの球団と自由に交渉できる制度です。',
          ['11月の第2月曜日に宣言、12月31日まで交渉', 'A・B ランクの選手を獲ると、元の球団に補償（金銭や指名権）', '12月31日までにどことも契約しないと自由契約'],
          () => FaScreen(app: app)),
      ('ポスティング・海外FA', '選手が大リーグへ移る道です。',
          ['ポスティング：11月1日に選手が希望。自球団は12月1日までに認めるか決める（認めないと監督への信頼が下がる）。移籍すると譲渡金と提携枠1つ', '海外FA：9年で取得。FA 宣言の日に移ることがあり、元の球団は提携枠1つ'],
          () => MlbPartnerScreen(app: app)),
      ('提携枠・提携選手', '大リーグへ選手が出た球団が、その移籍先の若手を期限付きで迎えられる枠です。',
          ['移籍先の球団の若手（5人）から1人を、3〜5年の期限付きで迎えます。受けてくれるかは期間と出場機会しだい', '外国人枠とは別。支配下の枠は使います', '提携の期間中は戦力外通告・トレード・転任はできません', '3月1日までに迎えないと枠は消えます', '期間が終わると基本は大リーグへ戻ります。日本に残りたい選手は、外国人枠の選手として残せます（12月1日まで）'],
          () => MlbPartnerScreen(app: app)),
      ('外国人の契約満了', '契約が切れた外国人選手は、11月1日に自由契約になります。',
          ['元の球団は12月14日まで優先して再契約の交渉ができます（契約更改の画面）'],
          () => ContractScreen(app: app)),
    ];

    final todos = myTodos(app);
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(title: const Text('オフの流れと制度')),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), children: [
        if (todos.isNotEmpty) ...[
          _head('いま決めること'),
          for (final t in todos)
            _box(
              border: const Color(0xFFF59E0B),
              child: InkWell(
                onTap: () => open(t.$3()),
                child: Row(children: [
                  Expanded(child: Text(t.$1, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13))),
                  if (t.$2.isNotEmpty) Text(t.$2, style: const TextStyle(fontSize: 12, color: _red, fontWeight: FontWeight.w800)),
                  const Icon(Icons.chevron_right, color: _sub),
                ]),
              ),
            ),
        ],
        _head('オフの流れ（今日 ${d.month}/${d.day}）'),
        _box(
          child: Column(children: [
            for (var i = 0; i < rows.length; i++)
              Builder(builder: (_) {
                final r = rows[i];
                final past = key(r.$1, r.$2) < now;
                final next = i == nextIdx;
                final c = past ? _sub : _ink;
                return InkWell(
                  onTap: r.$5 == null ? null : () => open(r.$5!()),
                  child: Container(
                    color: next ? const Color(0xFFFFFBEB) : null,
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 50, child: Text(r.$3.startsWith('シーズン終了') ? '終了後' : '${r.$1}/${r.$2}', style: TextStyle(fontWeight: FontWeight.w900, color: next ? const Color(0xFFB45309) : c, fontSize: 13))),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(r.$3, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: c)),
                          if (r.$4.isNotEmpty) Text(r.$4, style: const TextStyle(fontSize: 11.5, color: _sub)),
                        ]),
                      ),
                      if (next) const Text('次', style: TextStyle(fontSize: 11, color: Color(0xFFB45309), fontWeight: FontWeight.w900)),
                      if (r.$5 != null) const Icon(Icons.chevron_right, size: 18, color: _sub),
                    ]),
                  ),
                );
              }),
          ]),
        ),
        const Text('※ 11月1日・11月20日・12月1日などの行事は、シーズンを終えたあとのオフに行います。', style: TextStyle(fontSize: 11, color: _sub)),
        _head('ことばの違い'),
        for (final t in terms)
          _box(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(t.$1, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 14.5))),
                if (t.$4 != null) TextButton(onPressed: () => open(t.$4!()), child: const Text('画面を開く')),
              ]),
              Text(t.$2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              const SizedBox(height: 4),
              for (final s in t.$3)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('・', style: TextStyle(fontSize: 12, color: _sub)),
                    Expanded(child: Text(s, style: const TextStyle(fontSize: 12, color: _sub, height: 1.4))),
                  ]),
                ),
            ]),
          ),
      ]),
    );
  }
}

// ───────── 育成テンダー ─────────

class TenderScreen extends StatefulWidget {
  final AppState app;
  const TenderScreen({super.key, required this.app});
  @override
  State<TenderScreen> createState() => _TenderScreenState();
}

class _TenderScreenState extends State<TenderScreen> {
  AppState get app => widget.app;

  Player? _player(Map<String, dynamic> c) => app.teams.expand((t) => t.players).where((x) => x.id == c['pid']).firstOrNull;

  Future<void> _choose(Map<String, dynamic> c, Player p, String choice) async {
    if (choice == 'release' &&
        !await _confirm(context, '${p.registeredName}を自由契約にしますか？', 'いま戦力外通告をして、自由契約の一覧に移します。1月31日までにどこの球団とも契約しなければ引退します。', '自由契約にする')) {
      return;
    }
    if (!mounted) return;
    final err = app.tenderChoose(c, choice);
    _toast(context, err, switch (choice) {
      'shihaika' => '支配下で再契約を提示しました',
      'ikusei' => '育成で再契約することにしました',
      'release' => '${p.registeredName}を自由契約にしました',
      _ => '選び直せます',
    });
    setState(() {});
  }

  Widget _mine(Map<String, dynamic> c, Player p) {
    final my = app.myTeamId;
    final choice = app.tenderChoice(c);
    final others = (c['offers'] as Map).keys.where((k) => k != my).map((k) => _teamName(app, '$k')).toList();
    final sal = app.tenderSalary(p);
    final ikuSal = p.salary < 600 ? p.salary : 600;
    final otherText = others.isEmpty ? '他球団の提示はまだありません' : '他球団の提示：${others.join('、')}';
    final (String status, Color col) = switch (choice) {
      'shihaika' => ('支配下で再契約を提示（${formatSalary(sal)}）。12月1日に、他球団の提示と比べて選手が選びます', const Color(0xFF15803D)),
      'ikusei' => ('育成で再契約（${formatSalary(ikuSal)}）。他球団から支配下の提示があれば、選手はそちらを選びます', const Color(0xFF0F766E)),
      _ => (others.isEmpty ? 'まだ選んでいません。このままだと12月1日に自由契約になります' : 'まだ選んでいません。12月1日に、提示した他球団のどこかへ移ります', _red),
    };
    Widget btn(String v, String label) {
      final on = choice == v;
      return on
          ? FilledButton(onPressed: () => _choose(c, p, ''), style: FilledButton.styleFrom(visualDensity: VisualDensity.compact), child: Text('✓ $label'))
          : OutlinedButton(
              onPressed: () => _choose(c, p, v),
              style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: v == 'release' ? _red : null),
              child: Text(label),
            );
    }

    return _box(
      border: choice.isEmpty ? const Color(0xFFFCA5A5) : _line,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PlayerLine(app: app, p: p, note: '育成${p.ikuseiYears}年（通算）', onTap: () => showPlayerDetail(context, app, p, allowActions: false)),
        const SizedBox(height: 4),
        Text(status, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: col)),
        Text(otherText, style: const TextStyle(fontSize: 11.5, color: _sub)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 6, children: [
          btn('shihaika', '支配下で再契約'),
          btn('ikusei', '育成で再契約'),
          btn('release', '自由契約'),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final my = app.myTeam;
    final mine = app.tenders.where((c) => c['from'] == my?.id).toList();
    final others = app.tenders.where((c) => c['from'] != my?.id).toList();
    final soon = my == null ? <Player>[] : (my.players.where((p) => p.ikusei && p.ikuseiYears >= 2).toList()..sort((a, b) => b.ikuseiYears.compareTo(a.ikuseiYears)));
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(title: const Text('育成テンダー')),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), children: [
        const NoteBox(null, points: [
          '育成で通算3年（3年目のシーズンを終えたオフ）の選手が対象です。11月20日に対象が決まります',
          '自球団の対象選手は、12月1日までに「支配下で再契約／育成で再契約／自由契約」を選びます。選ばないと自由契約になります',
          '他球団は支配下契約を提示できます。12月1日に選手が条件（年俸・出場機会・人気）を比べて行き先を選びます。元の球団に優先権はありません',
          '育成で再契約しても、育成の年数は通算のまま。翌年のオフもまた対象です',
          '他球団へ移ると、元の球団に補償（300万円）',
        ]),
        const SizedBox(height: 4),
        if (app.tenders.isEmpty) ...[
          _box(child: const Text('いまは育成テンダーの期間ではありません（11月20日〜12月1日）', style: TextStyle(fontWeight: FontWeight.w800))),
          if (soon.isNotEmpty) ...[
            _head('自球団で対象に近い育成選手'),
            for (final p in soon)
              PlayerLine(app: app, p: p, note: '育成${p.ikuseiYears}年（通算）${p.ikuseiYears >= 3 ? '　次の11/20に対象' : '　あと1シーズンで対象'}', onTap: () => showPlayerDetail(context, app, p, allowActions: false)),
          ],
        ],
        if (mine.isNotEmpty) ...[
          _head('自球団の対象（${mine.length}人）　12/1までに選ぶ'),
          for (final c in mine)
            if (_player(c) case final p?) _mine(c, p),
        ],
        if (others.isNotEmpty) ...[
          _head('他球団の対象（${others.length}人）　支配下契約を提示できます'),
          for (final c in others)
            if (_player(c) case final p?)
              Builder(builder: (context) {
                final offered = (c['offers'] as Map).containsKey(my?.id);
                return PlayerLine(
                  app: app,
                  p: p,
                  note: '${_teamName(app, '${c['from']}')}　提示${(c['offers'] as Map).length}球団${c['match'] == true ? '・元の球団も支配下に' : ''}　年俸${formatSalary(app.tenderSalary(p))}',
                  onTap: () => showPlayerDetail(context, app, p, allowActions: false),
                  trailing: offered
                      ? const Text('提示済み', style: TextStyle(fontSize: 12, color: _sub))
                      : FilledButton(
                          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                          onPressed: () => setState(() => _toast(context, app.tenderOffer(c), '支配下契約を提示しました')),
                          child: const Text('提示する'),
                        ),
                );
              }),
        ],
      ]),
    );
  }
}

// ───────── 大リーグ移籍・提携枠 ─────────

class MlbPartnerScreen extends StatefulWidget {
  final AppState app;
  const MlbPartnerScreen({super.key, required this.app});
  @override
  State<MlbPartnerScreen> createState() => _MlbPartnerScreenState();
}

class _MlbPartnerScreenState extends State<MlbPartnerScreen> {
  AppState get app => widget.app;

  @override
  Widget build(BuildContext context) {
    final my = app.myTeam;
    final asks = my == null ? <Player>[] : my.players.where((p) => app.postingAsk[p.id] == 'ask').toList();
    final stays = my == null ? <Player>[] : my.players.where((p) => app.partnerStay.contains(p.id)).toList();
    final slots = app.partnerSlots.where((s) => s['team'] == my?.id).toList();
    final partners = my == null ? <Player>[] : (my.players.where((p) => p.isPartner).toList()..sort((a, b) => a.partnerUntil.compareTo(b.partnerUntil)));
    final empty = asks.isEmpty && stays.isEmpty && slots.isEmpty;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(title: const Text('大リーグ移籍・提携枠')),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 24), children: [
        const NoteBox(null, points: [
          'ポスティング：11月1日に選手が希望します。12月1日までに認めるか決めます（認めないと監督への信頼が下がる。決めないと認めずに残留）。移籍すると譲渡金と提携枠1つ',
          '海外FA（9年）：FA 宣言の日に大リーグへ移ることがあります。元の球団は提携枠1つ',
          '提携枠：移籍先の球団の若手から1人を、3〜5年の期限付きで迎えます（外国人枠とは別・支配下の枠は使う）。3月1日までに迎えないと枠は消えます',
          '提携選手は期間中、戦力外通告・トレード・転任ができません。期間が終わると基本は戻りますが、日本に残りたい選手は外国人枠で残せます（12月1日まで。決めないと残す）',
        ]),
        const SizedBox(height: 4),
        if (empty) _box(child: const Text('いま決めることはありません', style: TextStyle(fontWeight: FontWeight.w800))),
        if (asks.isNotEmpty) _head('ポスティングの希望　12/1までに決める'),
        for (final p in asks)
          _box(
            border: const Color(0xFF0EA5E9),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PlayerLine(app: app, p: p, note: '大リーグ挑戦を希望', onTap: () => showPlayerDetail(context, app, p, allowActions: false)),
              Text('認めると12月1日に大リーグの球団と交渉し、契約すれば譲渡金（目安${formatSalary(TransferEngine.postingFee(p))}）と提携枠1つを得ます。認めないと監督への信頼が下がります。', style: const TextStyle(fontSize: 12, color: _sub)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, alignment: WrapAlignment.end, children: [
                OutlinedButton(onPressed: () => setState(() => _toast(context, app.decidePosting(p, false), '認めませんでした')), child: const Text('認めない')),
                FilledButton(onPressed: () => setState(() => _toast(context, app.decidePosting(p, true), '認めました（12月1日に交渉の結果が出ます）')), child: const Text('認める')),
              ]),
            ]),
          ),
        if (stays.isNotEmpty) _head('提携期間が終わった選手　12/1までに決める'),
        for (final p in stays)
          _box(
            border: const Color(0xFF0EA5E9),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PlayerLine(app: app, p: p, note: '日本に残ることを希望', onTap: () => showPlayerDetail(context, app, p, allowActions: false)),
              const Text('残すと、外国人枠の選手として契約します。手放すと自由契約になり、他球団も獲れます。決めないと残します。', style: TextStyle(fontSize: 12, color: _sub)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, alignment: WrapAlignment.end, children: [
                OutlinedButton(onPressed: () => setState(() => _toast(context, app.decidePartnerStay(p, false), '手放しました')), child: const Text('手放す')),
                FilledButton(onPressed: () => setState(() => _toast(context, app.decidePartnerStay(p, true), '残しました')), child: const Text('残す')),
              ]),
            ]),
          ),
        for (final slot in slots) ...[
          _head('提携枠：${slot['mlb']}（${slot['from']}の移籍先）　3/1まで'),
          _box(
            border: const Color(0xFF0EA5E9),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('この中から1人を、3〜5年の期限付きで迎えられます。期間が短いほど・出場機会があるほど受けてもらいやすくなります。支配下の空き：${my == null ? 0 : RosterEngine.freeSlots(my)}人',
                  style: const TextStyle(fontSize: 12, color: _sub)),
              for (final c in app.partnerCands(slot))
                PlayerLine(
                  app: app,
                  p: c,
                  note: '成長率×${c.growthRate.toStringAsFixed(2)}（才能${c.talent}・向上心${c.ambition}）${(slot['declined'] as List? ?? const []).contains(c.id) ? '　断られました' : ''}',
                  onTap: () => showPlayerDetail(context, app, c, allowActions: false),
                  trailing: (slot['declined'] as List? ?? const []).contains(c.id) || my == null
                      ? null
                      : PopupMenuButton<int>(
                          tooltip: '期間を選んで申し出る',
                          onSelected: (y) => setState(() => _toast(context, app.offerPartner(slot, c, y), '${c.registeredName}が受けました（$y年）')),
                          itemBuilder: (_) => [for (final y in [3, 4, 5]) PopupMenuItem(value: y, child: Text('$y年で申し出る（受ける確率${(TransferEngine.partnerAcceptChance(my, c, y) * 100).round()}%）'))],
                          child: const Padding(padding: EdgeInsets.all(6), child: Text('申し出る ▾', style: TextStyle(fontWeight: FontWeight.w800, color: _blue))),
                        ),
                ),
            ]),
          ),
        ],
        if (partners.isNotEmpty) ...[
          _head('自球団の提携選手（${partners.length}人）'),
          for (final p in partners)
            PlayerLine(app: app, p: p, note: '${p.partnerMlb}から　${p.partnerUntil}年のシーズンまで', onTap: () => showPlayerDetail(context, app, p, allowActions: false)),
        ],
      ]),
    );
  }
}
