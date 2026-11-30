import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'widgets.dart';

String _uuid() {
  final r = math.Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String h(int i) => b[i].toRadixString(16).padLeft(2, '0');
  return '${h(0)}${h(1)}${h(2)}${h(3)}-${h(4)}${h(5)}-${h(6)}${h(7)}-${h(8)}${h(9)}-${h(10)}${h(11)}${h(12)}${h(13)}${h(14)}${h(15)}';
}

/// Envoyer de l'argent à un autre utilisateur HAITIKET (portefeuille à portefeuille, même devise).
Future<bool?> showWalletTransfer(BuildContext context, {required int htgMinor, required int usdMinor}) => showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => Padding(padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom), child: _TransferSheet(htgMinor: htgMinor, usdMinor: usdMinor)),
    );

class _TransferSheet extends StatefulWidget {
  final int htgMinor, usdMinor;
  const _TransferSheet({required this.htgMinor, required this.usdMinor});
  @override
  State<_TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends State<_TransferSheet> {
  final who = TextEditingController(), amount = TextEditingController(), note = TextEditingController();
  String currency = 'HTG';
  Map<String, dynamic>? recipient;
  bool busy = false;
  final String request = _uuid();

  int get available => currency == 'HTG' ? widget.htgMinor : widget.usdMinor;
  int? get minor {
    final v = double.tryParse(amount.text.trim().replaceAll(',', '.'));
    return v == null ? null : (v * 100).round();
  }

  Future<void> search() async {
    setState(() => busy = true);
    try {
      final r = await Repo.findWalletRecipient(who.text.trim());
      if (mounted) setState(() => recipient = r);
    } catch (e) {
      if (mounted) {
        setState(() => recipient = null);
        toast(context, Repo.err(e));
      }
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> send() async {
    final m = minor;
    final r = recipient;
    if (r == null) return toast(context, 'Recherchez d’abord le destinataire.');
    if (m == null || m <= 0) return toast(context, 'Entrez un montant.');
    if (m > available) return toast(context, 'Solde $currency insuffisant.');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Confirmer le transfert'),
        content: Text('Envoyer ${money(m, currency)} à ${r['name']} ? Cette opération est immédiate et ne peut pas être annulée par vous.'),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Envoyer'))],
      ),
    );
    if (ok != true) return;
    setState(() => busy = true);
    try {
      await Repo.walletTransfer('${r['id']}', currency, m, request, note: note.text);
      if (mounted) {
        toast(context, 'Transfert envoyé à ${r['name']}.');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        toast(context, Repo.err(e));
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Envoyer de l’argent', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: C.ink)),
            Text('Vers le portefeuille d’un autre utilisateur HAITIKET, dans la même devise. Retrouvez-le par son numéro de téléphone ou son e-mail complet.', style: TextStyle(color: C.muted, fontSize: 12)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: TextField(controller: who, onChanged: (_) => setState(() => recipient = null), decoration: const InputDecoration(labelText: 'Téléphone (509…) ou e-mail du destinataire'))),
              const SizedBox(width: 8),
              FilledButton(onPressed: busy ? null : search, child: const Text('Chercher')),
            ]),
            if (recipient != null)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: C.mint, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [Icon(Icons.verified_user_outlined, color: C.green), const SizedBox(width: 8), Expanded(child: Text('Destinataire : ${recipient!['name']}', style: const TextStyle(fontWeight: FontWeight.w800)))]),
              ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              ChoiceChip(label: Text('HTG · ${money(widget.htgMinor, 'HTG')}'), selected: currency == 'HTG', onSelected: (_) => setState(() => currency = 'HTG')),
              ChoiceChip(label: Text('USD · ${money(widget.usdMinor, 'USD')}'), selected: currency == 'USD', onSelected: (_) => setState(() => currency = 'USD')),
            ]),
            TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Montant en $currency')),
            TextField(controller: note, maxLength: 140, decoration: const InputDecoration(labelText: 'Message (facultatif)')),
            SizedBox(width: double.infinity, child: FilledButton(onPressed: busy || recipient == null ? null : send, child: Text(busy ? 'Un instant…' : 'Envoyer'))),
          ]),
        ),
      );
}
