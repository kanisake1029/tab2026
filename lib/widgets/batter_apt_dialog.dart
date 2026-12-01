import 'package:flutter/material.dart';
import '../engine/batting_splits.dart';
import '../models/player.dart';

/// 打者の得意・苦手（ストライクゾーン9マス × 球種 × 球速帯）
Future<void> showBatterApt(BuildContext context, Player p) => showDialog(context: context, builder: (_) => BatterAptDialog(p));

class BatterAptDialog extends StatefulWidget {
  final Player p;
  const BatterAptDialog(this.p, {super.key});
  @override
  State<BatterAptDialog> createState() => _BatterAptDialogState();
}

class _BatterAptDialogState extends State<BatterAptDialog> {
  int? _type, _speed; // null＝すべて

  static const _sub = Color(0xFF78716C);
  static const _ink = Color(0xFF1C1917);

  Color _heat(double v) => Color.lerp(Colors.white, v >= 0 ? const Color(0xFFF87171) : const Color(0xFF60A5FA), v.abs().clamp(0.0, 1.0))!;
  String _mark(double v) => v >= 0.6 ? '◎' : (v >= 0.2 ? '○' : (v > -0.2 ? '−' : (v > -0.6 ? '△' : '×')));
  String _pct(double v) {
    final n = (v * BattingSplits.aptMeet * 100).round();
    return 'ミート${n > 0 ? '+' : ''}$n%';
  }

  Widget _chips(String label, List<String> names, int? sel, ValueChanged<int?> on) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(fontSize: 10.5, color: _sub)),
          Wrap(spacing: 4, runSpacing: 2, children: [
            for (var i = -1; i < names.length; i++)
              ChoiceChip(
                label: Text(i < 0 ? 'すべて' : names[i], style: const TextStyle(fontSize: 11)),
                selected: (sel ?? -1) == i,
                showCheckmark: false,
                visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 2),
                onSelected: (_) => setState(() => on(i < 0 ? null : i)),
              ),
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final a = BattingSplits.aptOf(widget.p);
    return AlertDialog(
      title: Text('${widget.p.registeredName}　得意・苦手', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
      contentPadding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _chips('球種', BattingSplits.typeNames, _type, (v) => _type = v),
            _chips('球速（km/h）', BattingSplits.speedNames, _speed, (v) => _speed = v),
            const SizedBox(height: 4),
            const Row(children: [
              Text('◀ 内角', style: TextStyle(fontSize: 10, color: _sub)),
              Expanded(child: Text('▲ 高め', textAlign: TextAlign.center, style: TextStyle(fontSize: 10, color: _sub))),
              Text('外角 ▶', style: TextStyle(fontSize: 10, color: _sub)),
            ]),
            for (var r = 0; r < 3; r++) Row(children: [for (var c = 0; c < 3; c++) Expanded(child: _cell(a.at(r * 3 + c, _type, _speed)))]),
            const SizedBox(height: 6),
            Text(
              '打者から見たマス。得意な球ではミートとパワーが少し上がり、苦手な球では少し下がります（ミート最大±${(BattingSplits.aptMeet * 100).round()}%、パワー最大±${(BattingSplits.aptPower * 100).round()}%）。どの選手も得意と苦手が両方あり、平均はほぼ0です。ボール球は近いマスで決まります。',
              style: const TextStyle(fontSize: 10, color: _sub),
            ),
          ]),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('閉じる'))],
    );
  }

  Widget _cell(double v) => Container(
        height: 56,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: _heat(v), border: Border.all(color: _ink, width: 0.7)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_mark(v), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: _ink, height: 1.1)),
          Text(_pct(v), style: const TextStyle(fontSize: 10, color: _ink)),
        ]),
      );
}
