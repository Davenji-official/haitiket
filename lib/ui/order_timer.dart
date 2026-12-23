import 'dart:async';
import 'package:flutter/material.dart';
import '../theme.dart';

/// Chronomètre d'une commande : temps écoulé depuis la commande, temps restant avant l'échéance de livraison,
/// ou retard une fois l'échéance dépassée. Se met à jour chaque seconde.
class OrderTimer extends StatefulWidget {
  final Map<String, dynamic> order;
  const OrderTimer(this.order, {super.key});
  @override
  State<OrderTimer> createState() => _OrderTimerState();
}

class _OrderTimerState extends State<OrderTimer> {
  Timer? t;

  @override
  void initState() {
    super.initState();
    t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  static String fmt(Duration d) {
    final s = d.inSeconds.abs();
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '${h}h ${two(m)}min ${two(sec)}s' : '${two(m)}min ${two(sec)}s';
  }

  @override
  Widget build(BuildContext context) {
    const active = ['PAID', 'CONFIRMED', 'PREPARING', 'READY_FOR_PICKUP', 'IN_TRANSIT'];
    final o = widget.order;
    if (!active.contains(o['status'])) return const SizedBox.shrink();
    final due = DateTime.tryParse('${o['delivery_due_at'] ?? ''}')?.toLocal();
    final start = DateTime.tryParse('${o['created_at'] ?? ''}')?.toLocal();
    if (due == null) return const SizedBox.shrink();
    final now = DateTime.now();
    final late = now.isAfter(due);
    final total = start == null ? null : due.difference(start);
    final elapsed = start == null ? null : now.difference(start);
    final progress = (total == null || elapsed == null || total.inSeconds <= 0) ? null : (elapsed.inSeconds / total.inSeconds).clamp(0.0, 1.0);
    final color = late ? C.terracotta : (progress != null && progress > 0.8 ? const Color(0xFFE08A00) : C.green);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: color.withOpacity(0.10), borderRadius: BorderRadius.circular(12), border: Border.all(color: color.withOpacity(0.5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(late ? Icons.alarm_off : Icons.timer_outlined, size: 18, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              late ? 'En retard de ${fmt(now.difference(due))}' : 'Temps restant : ${fmt(due.difference(now))}',
              style: TextStyle(fontWeight: FontWeight.w900, color: color),
            ),
          ),
        ]),
        if (elapsed != null) Text('Écoulé depuis la commande : ${fmt(elapsed)}', style: TextStyle(color: C.muted, fontSize: 12)),
        if (progress != null) Padding(padding: const EdgeInsets.only(top: 6), child: ClipRRect(borderRadius: BorderRadius.circular(6), child: LinearProgressIndicator(value: progress, minHeight: 6, color: color, backgroundColor: color.withOpacity(0.15)))),
        if (late) const Padding(padding: EdgeInsets.only(top: 4), child: Text('Le client peut être remboursé automatiquement dans son portefeuille.', style: TextStyle(fontSize: 12))),
      ]),
    );
  }
}
