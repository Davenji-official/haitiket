import 'package:flutter/material.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'widgets.dart';

const _transportLabels = <String, String>{
  'pied': 'À pied',
  'velo': 'Vélo',
  'moto': 'Moto',
  'voiture': 'Voiture',
  'camionnette': 'Camionnette',
};

/// Livreur DÉJÀ approuvé : il ne refait ni candidature ni KYC, il gère seulement ses moyens de transport.
class CourierTransportsCard extends StatefulWidget {
  final Map<String, dynamic> application;
  final VoidCallback? onSaved;
  const CourierTransportsCard({super.key, required this.application, this.onSaved});
  @override
  State<CourierTransportsCard> createState() => _CourierTransportsCardState();
}

class _CourierTransportsCardState extends State<CourierTransportsCard> {
  late final Set<String> selected = {
    ...((widget.application['transports'] as List?)?.map((e) => '$e') ?? const <String>[]),
    if (((widget.application['transports'] as List?) ?? const []).isEmpty && widget.application['transport'] != null) '${widget.application['transport']}',
  }..removeWhere((e) => !_transportLabels.containsKey(e));
  bool busy = false;
  late bool shareCall = widget.application['share_call'] != false;
  late bool shareWa = widget.application['share_whatsapp'] != false;
  late final callC = TextEditingController(text: '${widget.application['call_phone'] ?? ''}');
  late final waC = TextEditingController(text: '${widget.application['whatsapp_phone'] ?? ''}');

  Future<void> saveNumbers() async {
    try {
      await Repo.updateMyCourierNumbers(callC.text, waC.text);
      if (mounted) toast(context, 'Numéros enregistrés.');
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  Future<void> saveContact() async {
    try {
      await Repo.updateMyCourierContact(shareCall, shareWa);
      if (mounted) toast(context, 'Contacts enregistrés.');
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  Future<void> save() async {
    if (selected.isEmpty) return toast(context, 'Choisissez au moins un moyen de transport.');
    setState(() => busy = true);
    try {
      await Repo.updateMyCourierTransports(selected.toList());
      if (mounted) {
        toast(context, 'Moyens de transport enregistrés.');
        widget.onSaved?.call();
      }
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 8, bottom: 8),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: C.mint, borderRadius: BorderRadius.circular(18)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.verified, color: C.green),
            const SizedBox(width: 8),
            Expanded(child: Text('Vous êtes livreur HAITIKET approuvé', style: TextStyle(fontWeight: FontWeight.w900, color: C.ink, fontSize: 16))),
          ]),
          const SizedBox(height: 4),
          Text('Votre candidature et votre vérification d’identité sont déjà validées : rien à renvoyer. Vous pouvez seulement modifier ou ajouter vos moyens de transport.', style: TextStyle(color: C.muted, fontSize: 12)),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final e in _transportLabels.entries)
              FilterChip(
                label: Text(e.value),
                selected: selected.contains(e.key),
                onSelected: (v) => setState(() => v ? selected.add(e.key) : selected.remove(e.key)),
              ),
          ]),
          const Divider(height: 24),
          Text('Contacts visibles par le client et le vendeur', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink)),
          TextField(controller: callC, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Numéro d’APPEL direct', hintText: 'ex. 50937000000')),
          TextField(controller: waC, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Numéro WHATSAPP (peut être différent)', hintText: 'ex. 50938000000')),
          Align(alignment: Alignment.centerRight, child: TextButton.icon(onPressed: saveNumbers, icon: const Icon(Icons.save_outlined), label: const Text('Enregistrer les numéros'))),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Autoriser l’appel direct'), subtitle: const Text('Affiche votre numéro d’appel'), value: shareCall, onChanged: (v) { setState(() => shareCall = v); saveContact(); }),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Autoriser WhatsApp'), subtitle: const Text('Affiche votre numéro WhatsApp'), value: shareWa, onChanged: (v) { setState(() => shareWa = v); saveContact(); }),
          const SizedBox(height: 10),
          SizedBox(width: double.infinity, child: FilledButton(onPressed: busy ? null : save, child: Text(busy ? 'Enregistrement…' : 'Enregistrer mes moyens de transport'))),
        ]),
      );
}
