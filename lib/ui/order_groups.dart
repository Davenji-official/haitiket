import 'package:flutter/material.dart';
import '../theme.dart';

/// Catégories d'une liste de commandes / missions (client, vendeur, livreur) : chaque action fait passer la commande d'une catégorie à l'autre.
enum OrderGroup { all, topay, fresh, prep, ready, transit, done, cancelled, other }

OrderGroup groupOf(String status) {
  switch (status) {
    case 'PENDING_PAYMENT':
      return OrderGroup.topay;
    case 'PAID':
      return OrderGroup.fresh;
    case 'CONFIRMED':
    case 'PREPARING':
      return OrderGroup.prep;
    case 'READY_FOR_PICKUP':
      return OrderGroup.ready;
    case 'IN_TRANSIT':
      return OrderGroup.transit;
    case 'DELIVERED':
    case 'COMPLETED':
      return OrderGroup.done;
    case 'CANCELLED':
    case 'REFUNDED':
    case 'FAILED':
      return OrderGroup.cancelled;
    default:
      return OrderGroup.other;
  }
}

bool isFinishedStatus(String s) => const ['CANCELLED', 'REFUNDED', 'COMPLETED', 'DELIVERED', 'FAILED'].contains(s);

String groupLabel(OrderGroup g, {bool seller = false}) {
  switch (g) {
    case OrderGroup.all:
      return 'Toutes';
    case OrderGroup.topay:
      return 'À payer';
    case OrderGroup.fresh:
      return seller ? 'Nouvelles (à confirmer)' : 'Payées';
    case OrderGroup.prep:
      return 'En préparation';
    case OrderGroup.ready:
      return 'Prêtes';
    case OrderGroup.transit:
      return 'En livraison';
    case OrderGroup.done:
      return 'Livrées / terminées';
    case OrderGroup.cancelled:
      return 'Annulées / remboursées';
    case OrderGroup.other:
      return 'Autres (litiges…)';
  }
}

/// Barre de catégories avec compteurs ; masque les catégories vides.
class OrderGroupBar extends StatelessWidget {
  final List<Map<String, dynamic>> orders;
  final OrderGroup selected;
  final bool seller;
  final ValueChanged<OrderGroup> onSelect;
  const OrderGroupBar({super.key, required this.orders, required this.selected, required this.onSelect, this.seller = false});

  @override
  Widget build(BuildContext context) {
    final counts = <OrderGroup, int>{};
    for (final o in orders) {
      final g = groupOf('${o['status']}');
      counts[g] = (counts[g] ?? 0) + 1;
    }
    final groups = [OrderGroup.all, for (final g in OrderGroup.values) if (g != OrderGroup.all && (counts[g] ?? 0) > 0) g];
    return SizedBox(
      height: 46,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final g in groups)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text('${groupLabel(g, seller: seller)} (${g == OrderGroup.all ? orders.length : counts[g]})'),
              selected: selected == g,
              onSelected: (_) => onSelect(g),
              labelStyle: TextStyle(color: selected == g ? Colors.white : C.ink, fontWeight: FontWeight.w700, fontSize: 12),
              selectedColor: C.deep,
              backgroundColor: C.card,
            ),
          ),
      ]),
    );
  }
}

/// Durée lisible : minutes, heures, jours ou mois (délais de préparation jusqu'à 12 mois).
String fmtDuration(num minutes) {
  final v = minutes.toInt();
  if (v < 90) return '$v min';
  if (v < 60 * 48) return '${(v / 60).toStringAsFixed(v % 60 == 0 ? 0 : 1)} h';
  if (v < 1440 * 60) return '${(v / 1440).toStringAsFixed(v % 1440 == 0 ? 0 : 1)} jours';
  return '${(v / 43200).toStringAsFixed(v % 43200 == 0 ? 0 : 1)} mois';
}
