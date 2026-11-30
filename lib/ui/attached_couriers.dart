import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'widgets.dart';

/// Livreurs attitrés : une boutique (shopId) ou un utilisateur (shopId null) choisit les livreurs qui voient ses missions en priorité.
class AttachedCouriersCard extends StatefulWidget {
  final String? shopId;
  const AttachedCouriersCard({super.key, this.shopId});
  @override
  State<AttachedCouriersCard> createState() => _AttachedCouriersCardState();
}

class _AttachedCouriersCardState extends State<AttachedCouriersCard> {
  final q = TextEditingController();
  List<Map<String, dynamic>> list = [];
  String mode = 'open';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final l = await Repo.attachedCouriers(shopId: widget.shopId);
      var m = mode;
      if (widget.shopId != null) {
        final r = await Supabase.instance.client.from('shops').select('courier_mode').eq('id', widget.shopId!).maybeSingle();
        m = '${r?['courier_mode'] ?? 'open'}';
      }
      if (mounted) setState(() { list = l; mode = m; });
    } catch (_) {}
  }

  Future<void> add() async {
    setState(() => busy = true);
    try {
      final c = await Repo.searchCourier(q.text.trim());
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Ajouter ce livreur ?'),
          content: Text('${c['name']}${c['transport'] != null ? ' · ${c['transport']}' : ''}${c['zone'] != null ? ' · ${c['zone']}' : ''}'),
          actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Attitrer'))],
        ),
      );
      if (ok == true) {
        await Repo.attachCourier('${c['id']}', shopId: widget.shopId);
        q.clear();
        await load();
      }
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: C.mint, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.shopId == null ? 'Mes livreurs de confiance' : 'Livreurs attitrés de la boutique', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: C.ink)),
          Text('Les livreurs attitrés voient et reçoivent vos missions en priorité. Vous pouvez les retirer à tout moment.', style: TextStyle(color: C.muted, fontSize: 12)),
          if (widget.shopId != null)
            DropdownButtonFormField<String>(
              value: mode,
              decoration: const InputDecoration(labelText: 'Diffusion des missions'),
              items: const [
                DropdownMenuItem(value: 'open', child: Text('Tous les livreurs')),
                DropdownMenuItem(value: 'attached_first', child: Text('Mes livreurs d’abord (les autres après 10 min)')),
                DropdownMenuItem(value: 'attached_only', child: Text('Mes livreurs uniquement')),
              ],
              onChanged: (v) async {
                if (v == null) return;
                try {
                  await Repo.sellerSetCourierMode(widget.shopId!, v);
                  setState(() => mode = v);
                } catch (e) {
                  if (mounted) toast(context, Repo.err(e));
                }
              },
            ),
          for (final c in list)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.two_wheeler, color: C.green),
              title: Text('${c['name'] ?? 'Livreur'}', style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${c['transport'] ?? ''} ${c['zone'] ?? ''}'.trim()),
              trailing: IconButton(
                tooltip: 'Retirer',
                icon: const Icon(Icons.link_off, color: Colors.redAccent),
                onPressed: () async {
                  try {
                    await Repo.detachCourier('${c['courier_id']}', shopId: widget.shopId);
                    await load();
                  } catch (e) {
                    if (mounted) toast(context, Repo.err(e));
                  }
                },
              ),
            ),
          Row(children: [
            Expanded(child: Field(q, 'Téléphone ou e-mail du livreur')),
            const SizedBox(width: 8),
            FilledButton(onPressed: busy ? null : add, child: const Text('Ajouter')),
          ]),
        ]),
      );
}
