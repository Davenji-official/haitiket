import 'dart:async';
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
  List<Map<String, dynamic>> suggestions = [];
  bool busy = false, searching = false;
  String? searchError, formError;
  Timer? _debounce;
  int _searchSeq = 0;
  final String request = _uuid();
  Map<String, dynamic> feeInfo = {'bps': 0, 'min_htg_minor': 0, 'min_usd_minor': 0};

  @override
  void initState() {
    super.initState();
    Repo.p2pFeeInfo().then((v) {
      if (mounted) setState(() => feeInfo = v);
    });
  }

  /// Frais d'envoi (centimes) : max(minimum, montant × bps / 10 000). 0 par défaut.
  int feeFor(int m) {
    final bps = (feeInfo['bps'] as num?)?.toInt() ?? 0;
    final min = ((currency == 'HTG' ? feeInfo['min_htg_minor'] : feeInfo['min_usd_minor']) as num?)?.toInt() ?? 0;
    if (bps <= 0 && min <= 0) return 0;
    final pct = (m * bps / 10000).ceil();
    return pct > min ? pct : min;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    who.dispose();
    amount.dispose();
    note.dispose();
    super.dispose();
  }

  int get available => currency == 'HTG' ? widget.htgMinor : widget.usdMinor;
  int? get minor {
    final v = double.tryParse(amount.text.trim().replaceAll(',', '.'));
    return v == null ? null : (v * 100).round();
  }

  /// Suggestions pendant la frappe : nom complet, numéro HT-123456, téléphone ou e-mail complet.
  void onQueryChanged(String text) {
    _debounce?.cancel();
    setState(() {
      recipient = null;
      searchError = null;
    });
    final q = text.trim();
    if (q.length < 3) {
      setState(() => suggestions = []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => runSearch(q));
  }

  Future<void> runSearch(String q) async {
    final seq = ++_searchSeq;
    if (mounted) setState(() => searching = true);
    try {
      final r = await Repo.searchWalletRecipients(q);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        suggestions = r;
        searching = false;
        searchError = r.isEmpty ? 'Aucun compte trouvé. Essayez le nom complet, le numéro HT-xxxxxx, le téléphone ou l’e-mail complet.' : null;
      });
    } catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        suggestions = [];
        searching = false;
        searchError = Repo.err(e);
      });
    }
  }

  void pick(Map<String, dynamic> r) {
    setState(() {
      recipient = r;
      suggestions = [];
      searchError = null;
      who.text = '${r['name']}';
    });
    FocusScope.of(context).unfocus();
  }

  String label(Map<String, dynamic> r) {
    final n = r['user_number'];
    final hint = r['phone_hint'];
    return [if (n != null) 'HT-$n', if (hint != null) '$hint'].join(' · ');
  }

  Future<void> send() async {
    final m = minor;
    final r = recipient;
    if (r == null) return setState(() => searchError = 'Choisissez d’abord le destinataire dans la liste.');
    if (m == null || m < 100) return setState(() => formError = 'Montant minimum : 1 $currency.');
    setState(() => formError = null);
    final fee = feeFor(m);
    if (m + fee > available) return setState(() => formError = 'Solde $currency insuffisant (frais de ${money(fee, currency)} inclus).');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Confirmer le transfert'),
        content: Text('Envoyer ${money(m, currency)} à ${r['name']} ?${fee > 0 ? ' Frais : ${money(fee, currency)} (total débité : ${money(m + fee, currency)}).' : ' Aucun frais.'} Cette opération est immédiate et ne peut pas être annulée par vous.'),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Envoyer'))],
      ),
    );
    if (ok != true) return;
    setState(() => busy = true);
    try {
      await Repo.walletTransfer('${r['id']}', currency, m, request, note: note.text);
      if (mounted) {
        final nav = Navigator.of(context);
        final messenger = ScaffoldMessenger.of(context);
        nav.pop(true);
        messenger.showSnackBar(SnackBar(content: Text('Transfert envoyé à ${r['name']}.')));
      }
    } catch (e) {
      if (mounted) setState(() { formError = Repo.err(e); busy = false; });
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Envoyer de l’argent', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: C.ink)),
            Text('Vers le portefeuille d’un autre utilisateur HAITIKET, dans la même devise (minimum 1 HTG ou 1 USD). Tapez son nom, son numéro HT-xxxxxx, son téléphone ou son e-mail.', style: TextStyle(color: C.muted, fontSize: 12)),
            const SizedBox(height: 8),
            TextField(
              controller: who,
              onChanged: onQueryChanged,
              decoration: InputDecoration(
                labelText: 'Destinataire (nom, numéro, téléphone, e-mail)',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: searching ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))) : null,
              ),
            ),
            if (suggestions.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 6),
                decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(12), border: Border.all(color: C.line)),
                child: Column(children: [
                  for (final s in suggestions)
                    ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 18,
                        backgroundColor: C.mint,
                        backgroundImage: (s['avatar_url'] is String && (s['avatar_url'] as String).isNotEmpty) ? NetworkImage(s['avatar_url'] as String) : null,
                        child: (s['avatar_url'] is String && (s['avatar_url'] as String).isNotEmpty) ? null : Icon(Icons.person_outline, color: C.green, size: 20),
                      ),
                      title: Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                      subtitle: Text(label(s), style: TextStyle(color: C.muted, fontSize: 12)),
                      onTap: () => pick(s),
                    ),
                ]),
              ),
            if (searchError != null && recipient == null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(searchError!, style: TextStyle(color: C.terracotta, fontSize: 12))),
            if (recipient != null)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: C.mint, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  Icon(Icons.verified_user_outlined, color: C.green),
                  const SizedBox(width: 8),
                  Expanded(child: Text('Destinataire : ${recipient!['name']}  ${label(recipient!)}', style: const TextStyle(fontWeight: FontWeight.w800))),
                ]),
              ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              ChoiceChip(label: Text('HTG · ${money(widget.htgMinor, 'HTG')}'), selected: currency == 'HTG', onSelected: (_) => setState(() => currency = 'HTG')),
              ChoiceChip(label: Text('USD · ${money(widget.usdMinor, 'USD')}'), selected: currency == 'USD', onSelected: (_) => setState(() => currency = 'USD')),
            ]),
            TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => setState(() {}), decoration: InputDecoration(labelText: 'Montant en $currency (minimum 1)')),
            TextField(controller: note, maxLength: 140, decoration: const InputDecoration(labelText: 'Message (facultatif)')),
            if ((minor ?? 0) >= 100) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(feeFor(minor!) > 0 ? 'Frais : ${money(feeFor(minor!), currency)} · total débité : ${money(minor! + feeFor(minor!), currency)}' : 'Aucun frais de transfert.', style: TextStyle(color: C.muted, fontSize: 12))),
            if (formError != null) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(formError!, style: const TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w700))),
            SizedBox(width: double.infinity, child: FilledButton(onPressed: busy || recipient == null ? null : send, child: Text(busy ? 'Un instant…' : 'Envoyer'))),
          ]),
        ),
      );
}
