import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'screens5.dart' show askText;
import 'widgets.dart';

/// Dossier complet d'un utilisateur (V84) : profil, pièces KYC (visualisation, impression, suppression),
/// boutiques, commandes, portefeuille, adresses, tickets, avis, signalements, journal admin.
/// Tout est regroupé ici et exportable en PDF (remise aux forces de l'ordre sur réquisition).
class AdminDossierScreen extends StatefulWidget {
  final String userId;
  const AdminDossierScreen({super.key, required this.userId});
  @override
  State<AdminDossierScreen> createState() => _AdminDossierScreenState();
}

const _kycFields = <String, String>{
  'identity_document_path': 'Pièce d’identité (recto)',
  'identity_document_back_path': 'Pièce d’identité (verso)',
  'birth_certificate_path': 'Acte de naissance',
  'guardian_document_path': 'Pièce du tuteur',
  'recent_photo_path': 'Photo récente',
};

String _clean(Object? v) {
  // Les polices PDF standard ne couvrent pas tous les caractères typographiques.
  return '${v ?? ''}'
      .replaceAll('’', "'")
      .replaceAll('‘', "'")
      .replaceAll('“', '"')
      .replaceAll('”', '"')
      .replaceAll('–', '-')
      .replaceAll('—', '-')
      .replaceAll('…', '...')
      .replaceAll('•', '-')
      .replaceAll('→', '->')
      .replaceAll('œ', 'oe')
      .replaceAll('Œ', 'OE');
}

String _dt(Object? v) {
  final s = '${v ?? ''}';
  if (s.isEmpty || s == 'null') return '—';
  return s.length >= 16 ? s.substring(0, 16).replaceFirst('T', ' ') : s;
}

num _num(Object? v) => v is num ? v : (num.tryParse('$v') ?? 0);

List<Map<String, dynamic>> _list(Object? v) => v is List ? v.map((e) => Map<String, dynamic>.from(e as Map)).toList() : <Map<String, dynamic>>[];

bool _isPdf(String path) => path.toLowerCase().endsWith('.pdf');

class _AdminDossierScreenState extends State<AdminDossierScreen> {
  late Future<Map<String, dynamic>> future = Repo.adminUserDossier(widget.userId);
  final Map<String, String> _urls = {};
  bool printing = false;

  void reload() => setState(() => future = Repo.adminUserDossier(widget.userId));

  Future<String?> signed(String path) async {
    if (path.isEmpty) return null;
    final cached = _urls[path];
    if (cached != null) return cached;
    try {
      final u = await Repo.adminSignedKycDocumentUrl(path);
      _urls[path] = u;
      return u;
    } catch (_) {
      return null;
    }
  }

  Future<void> deleteItem(String kind, String id, String what, {String? field}) async {
    final reason = await askText(context, 'Supprimer : $what', hint: 'Motif obligatoire (journalisé)');
    if (reason == null || reason.trim().length < 3 || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Confirmer la suppression ?'),
        content: Text('« $what » sera supprimé définitivement. Action irréversible, enregistrée dans le journal administrateur.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB3261E)), onPressed: () => Navigator.pop(d, true), child: const Text('Supprimer')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await Repo.adminDossierDelete(widget.userId, kind, id, reason.trim(), field: field);
      _urls.clear();
      if (mounted) {
        toast(context, 'Élément supprimé.');
        reload();
      }
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  // ------------------------------------------------------------------ PDF
  Future<Uint8List?> _download(String path) async {
    if (_isPdf(path)) return null;
    try {
      final u = await signed(path);
      if (u == null) return null;
      final r = await http.get(Uri.parse(u));
      if (r.statusCode != 200) return null;
      return r.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> printDossier(Map<String, dynamic> d) async {
    setState(() => printing = true);
    try {
      final doc = pw.Document();
      final profile = Map<String, dynamic>.from((d['profile'] as Map?) ?? {});
      final kyc = _list(d['kyc']);

      final images = <String, Uint8List>{};
      for (final k in kyc) {
        for (final f in _kycFields.keys) {
          final p = '${k[f] ?? ''}';
          if (p.isNotEmpty && !images.containsKey(p)) {
            final b = await _download(p);
            if (b != null) images[p] = b;
          }
        }
      }

      pw.Widget h(String t) => pw.Padding(padding: const pw.EdgeInsets.only(top: 12, bottom: 4), child: pw.Text(_clean(t), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)));
      pw.Widget line(String t) => pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 1), child: pw.Text(_clean(t), style: const pw.TextStyle(fontSize: 9)));
      List<pw.Widget> rows(String title, List<String> lines) => [h('$title (${lines.length})'), if (lines.isEmpty) line('Aucun élément.') else ...lines.map(line)];

      final widgets = <pw.Widget>[
        pw.Text('HAITIKET - Dossier utilisateur', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
        pw.Text(_clean('Généré le ${_dt(d['generated_at'])} par l’administration. Document confidentiel.'), style: const pw.TextStyle(fontSize: 9)),
        h('Identité et compte'),
        line('Identifiant : ${widget.userId}'),
        line('E-mail : ${d['email'] ?? '—'}   (confirmé le ${_dt(d['email_confirmed_at'])})'),
        line('Dernière connexion : ${_dt(d['last_sign_in_at'])}'),
        line('Rôles : ${(d['roles'] is List && (d['roles'] as List).isNotEmpty) ? (d['roles'] as List).join(', ') : 'client'}'),
        for (final e in profile.entries)
          if (e.value != null && '${e.value}'.isNotEmpty) line('${e.key} : ${e.value}'),
        h('Pièces de vérification (KYC) (${kyc.length} dossier(s))'),
      ];

      for (final k in kyc) {
        widgets.add(line('Dossier ${k['id']} - statut ${k['status']} - né(e) le ${k['date_of_birth']} - type ${k['identity_document_type'] ?? '—'} - soumis le ${_dt(k['created_at'])} - note : ${k['review_note'] ?? '—'}'));
        if ('${k['guardian_full_name'] ?? ''}'.isNotEmpty) widgets.add(line('Tuteur : ${k['guardian_full_name']} (né le ${k['guardian_date_of_birth'] ?? '—'})'));
        for (final f in _kycFields.entries) {
          final p = '${k[f.key] ?? ''}';
          if (p.isEmpty) continue;
          widgets.add(pw.Padding(padding: const pw.EdgeInsets.only(top: 6), child: pw.Text(_clean(f.value), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold))));
          final img = images[p];
          if (img != null) {
            try {
              widgets.add(pw.Container(height: 260, alignment: pw.Alignment.centerLeft, child: pw.Image(pw.MemoryImage(img), fit: pw.BoxFit.contain)));
            } catch (_) {
              widgets.add(line('(image non intégrable : $p)'));
            }
          } else {
            widgets.add(line(_isPdf(p) ? 'Fichier PDF joint au dossier : $p' : 'Fichier : $p (non téléchargeable)'));
          }
        }
      }

      widgets.addAll(rows('Candidatures livreur', _list(d['courier_applications']).map((c) => 'Statut ${c['status']} - ${c['full_name'] ?? ''} - ${c['phone'] ?? ''} - ${c['transport'] ?? ''} - ${c['zone'] ?? ''} - ${_dt(c['created_at'])}').toList()));
      widgets.addAll(rows('Portefeuilles', _list(d['wallets']).map((w) => '${w['currency']} : ${money(_num(w['balance_minor']), '${w['currency']}')}').toList()));
      widgets.addAll(rows('Boutiques', _list(d['shops']).map((s) => '${s['name']} - ${s['status']} - ${s['city'] ?? ''} - créée le ${_dt(s['created_at'])} - id ${s['id']}').toList()));
      widgets.addAll(rows('Produits', _list(d['products']).map((p) => '${p['name']} - ${p['status']} - ${money(_num(p['price_minor']), '${p['currency']}')} - ${_dt(p['created_at'])}').toList()));
      widgets.addAll(rows('Commandes passées', _list(d['orders']).map((o) => '${_dt(o['created_at'])} - ${o['status']} - ${money(_num(o['total_minor']), '${o['currency']}')} - ${o['delivery_mode'] ?? ''} - ${o['id']}').toList()));
      widgets.addAll(rows('Ventes de ses boutiques', _list(d['sales']).map((o) => '${_dt(o['created_at'])} - ${o['status']} - ${money(_num(o['total_minor']), '${o['currency']}')} - ${o['id']}').toList()));
      widgets.addAll(rows('Écritures portefeuille', _list(d['transactions']).map((t) => '${_dt(t['created_at'])} - ${t['kind']} - ${t['status']} - ${money(_num(t['amount_minor']), '${t['currency']}')} (frais ${money(_num(t['fee_minor']), '${t['currency']}')}) - ${t['provider'] ?? ''} - ${t['recipient_phone'] ?? ''} - ref ${t['reference']}').toList()));
      widgets.addAll(rows('Adresses', _list(d['addresses']).map((a) => '${a['label'] ?? ''} - ${a['recipient'] ?? ''} - ${a['street'] ?? ''} ${a['quarter'] ?? ''} ${a['commune'] ?? ''} - ${a['phone'] ?? ''}').toList()));
      widgets.addAll(rows('Tickets support', _list(d['tickets']).map((t) => '${_dt(t['created_at'])} - ${t['status']} - ${t['subject']}').toList()));
      widgets.addAll(rows('Avis donnés', _list(d['reviews']).map((r) => '${_dt(r['created_at'])} - ${r['rating'] ?? ''} - ${r['comment'] ?? r['body'] ?? ''}').toList()));
      widgets.addAll(rows('Signalements reçus', _list(d['reports_against']).map((r) => '${_dt(r['created_at'])} - ${r['reason'] ?? ''} - ${r['status'] ?? ''}').toList()));
      widgets.addAll(rows('Journal administrateur', _list(d['audit']).map((l) => '${_dt(l['created_at'])} - ${l['action']} - ${l['reason'] ?? ''}').toList()));

      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        footer: (ctx) => pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text('Page ${ctx.pageNumber}/${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8))),
        build: (ctx) => widgets,
      ));

      final bytes = await doc.save();
      final name = _clean('dossier-${profile['display_name'] ?? widget.userId}').replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
      await Printing.layoutPdf(name: '$name.pdf', onLayout: (_) async => bytes);
    } catch (e) {
      if (mounted) toast(context, 'Impression impossible : ${Repo.err(e)}');
    }
    if (mounted) setState(() => printing = false);
  }

  // ------------------------------------------------------------------ UI
  Widget section(String title, List<Widget> children, {int? count}) => Card(
        color: C.card,
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(count == null ? title : '$title ($count)', style: TextStyle(fontWeight: FontWeight.w900, color: C.ink, fontSize: 16)),
            const SizedBox(height: 6),
            if (children.isEmpty) Text('Aucun élément.', style: TextStyle(color: C.muted)) else ...children,
          ]),
        ),
      );

  Widget kv(String k, Object? v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 150, child: Text(k, style: TextStyle(color: C.muted))),
          Expanded(child: SelectableText('${v ?? '—'}', style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
      );

  Widget itemRow(String text, {VoidCallback? onDelete, String deleteTip = 'Supprimer'}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: SelectableText('• $text')),
          if (onDelete != null) IconButton(tooltip: deleteTip, visualDensity: VisualDensity.compact, onPressed: onDelete, icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20)),
        ]),
      );

  Widget kycDoc(Map<String, dynamic> k, String field, String label) {
    final path = '${k[field] ?? ''}';
    if (path.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800))),
          TextButton.icon(onPressed: () => deleteItem('kyc_file', '${k['id']}', label, field: field), icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 18), label: const Text('Supprimer ce fichier', style: TextStyle(color: Colors.redAccent))),
        ]),
        FutureBuilder<String?>(
          future: signed(path),
          builder: (_, s) {
            if (s.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator());
            final u = s.data;
            if (u == null) return Text('Fichier introuvable dans le stockage : $path', style: TextStyle(color: C.terracotta));
            if (_isPdf(path)) return SelectableText('Document PDF : $u', style: TextStyle(color: C.muted, fontSize: 12));
            return GestureDetector(
              onTap: () => showDialog<void>(context: context, builder: (d) => Dialog(child: InteractiveViewer(child: Image.network(u)))),
              child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(u, height: 180, fit: BoxFit.contain, errorBuilder: (_, __, ___) => Text('Image illisible : $path'))),
            );
          },
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text('Dossier complet', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink)),
          actions: [
            FutureBuilder<Map<String, dynamic>>(
              future: future,
              builder: (_, s) => IconButton(
                tooltip: 'Imprimer / exporter en PDF',
                onPressed: (!s.hasData || printing) ? null : () => printDossier(s.data!),
                icon: printing ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.print_outlined),
              ),
            ),
            IconButton(tooltip: 'Actualiser', onPressed: reload, icon: const Icon(Icons.refresh)),
          ],
        ),
        body: FutureBuilder<Map<String, dynamic>>(
          future: future,
          builder: (_, s) {
            if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (s.hasError) return EmptyState(title: 'Erreur', text: Repo.err(s.error!));
            final d = s.data!;
            final profile = Map<String, dynamic>.from((d['profile'] as Map?) ?? {});
            final kyc = _list(d['kyc']);
            final couriers = _list(d['courier_applications']);
            final shops = _list(d['shops']);
            final products = _list(d['products']);
            final orders = _list(d['orders']);
            final sales = _list(d['sales']);
            final wallets = _list(d['wallets']);
            final txs = _list(d['transactions']);
            final addrs = _list(d['addresses']);
            final tickets = _list(d['tickets']);
            final reviews = _list(d['reviews']);
            final reports = _list(d['reports_against']);
            final notifs = _list(d['notifications']);
            final audit = _list(d['audit']);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: ListView(padding: const EdgeInsets.all(14), children: [
                  Text('${profile['display_name'] ?? d['email'] ?? widget.userId}', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: C.ink)),
                  Text('${d['email'] ?? ''}', style: TextStyle(color: C.muted)),
                  const SizedBox(height: 4),
                  Text('Toutes les informations de ce compte sont regroupées ici. Le bouton imprimante génère un PDF complet avec les pièces de vérification.', style: TextStyle(color: C.muted, fontSize: 12)),
                  const SizedBox(height: 10),
                  section('Identité et compte', [
                    kv('Identifiant', widget.userId),
                    kv('Numéro d’utilisateur', profile['user_number'] == null ? '—' : 'HT-${profile['user_number']}'),
                    kv('E-mail confirmé le', _dt(d['email_confirmed_at'])),
                    kv('Dernière connexion', _dt(d['last_sign_in_at'])),
                    kv('Rôles', (d['roles'] is List && (d['roles'] as List).isNotEmpty) ? (d['roles'] as List).join(', ') : 'client'),
                    for (final e in profile.entries)
                      if (e.value != null && '${e.value}'.isNotEmpty && e.key != 'user_number') kv(e.key, e.value is String && e.key.endsWith('_at') ? _dt(e.value) : e.value),
                  ]),
                  section('Pièces de vérification (KYC)', [
                    for (final k in kyc)
                      Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(border: Border.all(color: C.line), borderRadius: BorderRadius.circular(12)),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Expanded(child: Text('Dossier du ${_dt(k['created_at'])} — statut : ${k['status']}', style: const TextStyle(fontWeight: FontWeight.w900))),
                            TextButton.icon(onPressed: () => deleteItem('kyc_record', '${k['id']}', 'le dossier KYC entier'), icon: const Icon(Icons.delete_forever_outlined, color: Colors.redAccent, size: 18), label: const Text('Supprimer le dossier', style: TextStyle(color: Colors.redAccent))),
                          ]),
                          kv('Date de naissance', k['date_of_birth']),
                          kv('Âge à la soumission', k['age_at_submission']),
                          kv('Type de pièce', k['identity_document_type']),
                          if ('${k['guardian_full_name'] ?? ''}'.isNotEmpty) kv('Tuteur', '${k['guardian_full_name']} (né le ${k['guardian_date_of_birth'] ?? '—'})'),
                          kv('Décision', '${k['status']} ${k['reviewed_at'] != null ? 'le ${_dt(k['reviewed_at'])}' : ''}'),
                          kv('Note de revue', k['review_note']),
                          for (final f in _kycFields.entries) kycDoc(k, f.key, f.value),
                        ]),
                      ),
                  ], count: kyc.length),
                  if (couriers.isNotEmpty)
                    section('Candidatures livreur', [
                      for (final c in couriers) itemRow('${c['status']} — ${c['full_name'] ?? ''} — ${c['phone'] ?? ''} — ${c['transport'] ?? ''} — ${c['zone'] ?? ''} — ${_dt(c['created_at'])}'),
                    ], count: couriers.length),
                  section('Portefeuilles', [for (final w in wallets) kv('${w['currency']}', money(_num(w['balance_minor']), '${w['currency']}'))]),
                  section('Boutiques', [for (final sh in shops) itemRow('${sh['name']} — ${sh['status']} — ${sh['city'] ?? '—'} — créée le ${_dt(sh['created_at'])}')], count: shops.length),
                  section('Produits', [for (final p in products) itemRow('${p['name']} — ${p['status']} — ${money(_num(p['price_minor']), '${p['currency']}')}')], count: products.length),
                  section('Commandes passées', [for (final o in orders) itemRow('${_dt(o['created_at'])} — ${o['status']} — ${money(_num(o['total_minor']), '${o['currency']}')} (${o['delivery_mode'] ?? ''})')], count: orders.length),
                  section('Ventes de ses boutiques', [for (final o in sales) itemRow('${_dt(o['created_at'])} — ${o['status']} — ${money(_num(o['total_minor']), '${o['currency']}')}')], count: sales.length),
                  section('Écritures portefeuille', [for (final t in txs) itemRow('${_dt(t['created_at'])} — ${t['kind']} — ${t['status']} — ${money(_num(t['amount_minor']), '${t['currency']}')} — ${t['provider'] ?? ''} — ${t['reference']}')], count: txs.length),
                  section('Adresses', [
                    for (final a in addrs)
                      itemRow('${a['label'] ?? ''} — ${a['recipient'] ?? ''}, ${a['street'] ?? ''} ${a['quarter'] ?? ''} ${a['commune'] ?? ''} ${a['phone'] ?? ''}', onDelete: () => deleteItem('address', '${a['id']}', 'cette adresse')),
                  ], count: addrs.length),
                  section('Tickets support', [
                    for (final t in tickets) itemRow('${_dt(t['created_at'])} — ${t['status']} — ${t['subject']}', onDelete: () => deleteItem('ticket', '${t['id']}', 'ce ticket')),
                  ], count: tickets.length),
                  section('Avis donnés', [
                    for (final r in reviews) itemRow('${_dt(r['created_at'])} — ${r['rating'] ?? ''} — ${r['comment'] ?? r['body'] ?? ''}', onDelete: () => deleteItem('review', '${r['id']}', 'cet avis')),
                  ], count: reviews.length),
                  section('Signalements reçus', [for (final r in reports) itemRow('${_dt(r['created_at'])} — ${r['reason'] ?? ''} — ${r['status'] ?? ''}')], count: reports.length),
                  section('Notifications récentes', [
                    for (final n in notifs) itemRow('${_dt(n['created_at'])} — ${n['title']}', onDelete: () => deleteItem('notification', '${n['id']}', 'cette notification')),
                  ], count: notifs.length),
                  section('Journal administrateur', [for (final l in audit) itemRow('${_dt(l['created_at'])} — ${l['action']} ${l['reason'] ?? ''}')], count: audit.length),
                ]),
              ),
            );
          },
        ),
      );
}
