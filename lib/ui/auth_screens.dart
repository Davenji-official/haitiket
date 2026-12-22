import 'package:flutter/material.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'fx.dart';
import 'widgets.dart';

const termsVersion = '2026-10';

class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key});

  static const _updated = 'Dernière mise à jour : décembre 2026';

  static const List<List<Object>> _terms = [
    ['1. Objet et acceptation', [
      "HAITIKET est une plateforme de commerce en ligne haïtienne qui met en relation des acheteurs, des boutiques professionnelles, des particuliers (Bazar) et des livreurs indépendants. HAITIKET fournit l’outil technique (catalogue, messagerie, portefeuille, suivi de commande, livraison) ; HAITIKET n’est ni le vendeur, ni le fabricant des produits proposés par les boutiques professionnelles et les particuliers.",
      "En créant un compte ou en utilisant l’application, vous acceptez les présentes conditions et la politique de confidentialité ci-dessous. Si vous n’êtes pas d’accord, n’utilisez pas le service.",
    ]],
    ['2. Compte et vérification d’identité', [
      "Les informations fournies à l’inscription doivent être exactes. Chaque nom d’utilisateur et chaque nom de boutique ou de Bazar est unique. Vous êtes responsable de la confidentialité de votre mot de passe et de toute activité réalisée depuis votre compte.",
      "Pour vendre ou livrer, une vérification d’identité (KYC) est requise : pièce d’identité (CIN/NINU ou permis de conduire : recto et verso ; passeport : page photo), photo récente et, pour les mineurs, les pièces prévues. Un dossier incomplet, falsifié ou appartenant à un tiers est refusé et peut entraîner la fermeture du compte.",
    ]],
    ['3. Types de vendeurs', [
      "Boutique officielle HAITIKET : boutique exploitée par la plateforme, présente dans le Marketplace et dans le Bazar.",
      "Boutique professionnelle : réservée aux commerçants. Elle nécessite un abonnement payé (mensuel ou annuel) avant toute publication, ouvre l’accès aux outils avancés (variantes, stock, prix de gros, coupons, personnalisation, livreurs rattachés) et apparaît dans le Marketplace avec le badge « Boutique pro ».",
      "Bazar : espace des particuliers, distinct des boutiques. Un forfait payé couvre jusqu’à 10 annonces pendant 14 jours. Au-delà, ou pour une activité commerciale régulière, une boutique professionnelle est requise. Les annonces Bazar apparaissent uniquement dans le Bazar.",
    ]],
    ['4. Tarifs, commissions et portefeuille', [
      "Les tarifs en vigueur (abonnement boutique, forfait Bazar, commission sur les ventes, frais éventuels de transfert) sont affichés dans l’application avant chaque paiement et peuvent évoluer ; la modification ne s’applique pas aux périodes déjà payées.",
      "Le portefeuille HAITIKET (HTG et USD) sert à payer, recevoir et retirer des fonds. Les dépôts et retraits transitent par des prestataires de paiement partenaires (par exemple MonCash, NatCash, KashPaw via Plop Plop) et sont soumis à leurs conditions et délais. Les frais facturés par ces prestataires sont indiqués avant validation. Les abonnements et forfaits payés ne sont pas remboursables, sauf erreur de HAITIKET.",
    ]],
    ['5. Commandes, remise et livraison', [
      "L’acheteur choisit, lorsque l’option est proposée, le retrait auprès du vendeur ou la livraison HAITIKET. Le prix, les frais de livraison et la commission sont affichés avant le paiement. Les fonds sont conservés par la plateforme jusqu’à la remise confirmée au moyen du code de livraison, puis reversés au vendeur et au livreur.",
      "Les livreurs sont des partenaires indépendants. Le code de remise ne doit être communiqué qu’au moment de recevoir la commande.",
    ]],
    ['6. Litiges, annulations et remboursements', [
      "En cas de problème (produit non reçu, non conforme), l’acheteur peut ouvrir un litige depuis la commande dans les délais indiqués dans l’application. HAITIKET examine les éléments fournis par les parties et peut décider d’un remboursement, d’un reversement ou d’un rejet. Cette décision est motivée et journalisée.",
    ]],
    ['7. Contenus et comportements interdits', [
      "Sont interdits : produits illégaux, dangereux, contrefaits ou volés ; armes, stupéfiants, médicaments sans autorisation ; contenus haineux, pornographiques ou trompeurs ; faux avis ; contournement des paiements de la plateforme ; collecte de données d’autres utilisateurs ; usurpation d’identité ; tentative de fraude ou d’intrusion.",
      "HAITIKET peut retirer un contenu, suspendre ou fermer un compte, retenir des fonds liés à une fraude présumée et, si la loi l’exige, transmettre les informations nécessaires aux autorités compétentes.",
    ]],
    ['8. Fermeture de boutique ou de Bazar', [
      "Vous pouvez fermer votre boutique ou votre Bazar. La fermeture définitive retire vos produits de la vente et libère le nom. L’ouverture d’une nouvelle boutique ou d’un nouveau Bazar suit les règles et tarifs en vigueur ; l’abonnement d’une boutique fermée n’est ni remboursé ni transférable.",
    ]],
    ['9. Responsabilité', [
      "HAITIKET met en œuvre les moyens raisonnables pour assurer la disponibilité et la sécurité du service, sans garantie d’absence d’interruption. Dans les limites permises par la loi, HAITIKET n’est pas responsable des transactions conclues hors plateforme, de la qualité des produits vendus par des tiers ni des retards de réseau ou de paiement imputables à des prestataires.",
    ]],
    ['10. Modification et contact', [
      "Les présentes conditions peuvent être mises à jour ; les changements importants vous sont signalés dans l’application. Pour toute question ou réclamation, utilisez la messagerie et le support de l’application.",
    ]],
  ];

  static const List<List<Object>> _privacy = [
    ['A. Qui est responsable de vos données', [
      "HAITIKET est responsable du traitement des données personnelles collectées via l’application et le site web. Cette politique explique quelles données nous utilisons, pourquoi, avec qui nous les partageons et quels sont vos droits.",
    ]],
    ['B. Données que nous collectons', [
      "Compte : nom, e-mail, téléphone, mot de passe (stocké sous forme protégée), photo de profil, numéro d’utilisateur HAITIKET.",
      "Vérification d’identité (KYC) : date de naissance, type et images de vos pièces (recto/verso), photo récente, données du tuteur pour les mineurs.",
      "Transactions : commandes, paiements, écritures du portefeuille, références de paiement, numéros MonCash/NatCash utilisés pour les dépôts et retraits.",
      "Localisation : position approximative ou précise, uniquement avec votre autorisation, pour afficher les vendeurs proches, calculer les itinéraires et suivre une livraison en cours.",
      "Contenus : produits, photos, messages échangés, avis, favoris, recherches.",
      "Données techniques : type d’appareil, version de l’application, journaux d’erreurs, jeton de notification.",
    ]],
    ['C. Pourquoi nous les utilisons', [
      "Fournir le service (compte, commandes, paiements, livraison, messagerie) ; vérifier l’identité des vendeurs et livreurs ; prévenir la fraude et protéger la sécurité des utilisateurs ; envoyer des notifications utiles (commande, paiement, livraison) ; améliorer l’application, notamment les suggestions de recherche, calculées à partir de recherches anonymisées ; respecter nos obligations légales.",
      "Nous ne vendons pas vos données personnelles.",
    ]],
    ['D. Qui peut voir vos données', [
      "Autres utilisateurs : seules les informations nécessaires à une transaction (nom affiché, nom de boutique ou de Bazar, ville, produits, notes, numéro de commande, position pendant une livraison). Vos pièces KYC, votre e-mail, votre téléphone complet et votre solde ne sont jamais publics.",
      "Administration HAITIKET : accès restreint et journalisé, uniquement pour la vérification, le support, les litiges et la lutte contre la fraude. Les pièces d’identité sont stockées dans un espace privé.",
      "Prestataires techniques : hébergement et base de données (Supabase), paiements (Plop Plop et opérateurs mobiles), cartes et itinéraires (Mapbox, OpenStreetMap, OSRM, OpenRouteService, Esri), notifications (Firebase). Ils n’agissent que sur nos instructions pour fournir leur service.",
      "Autorités : sur demande légale valide, nous pouvons transmettre les informations strictement nécessaires à une enquête, notamment le dossier d’un utilisateur.",
    ]],
    ['E. Durée de conservation', [
      "Les données de compte sont conservées tant que le compte est actif. Les pièces KYC sont conservées le temps nécessaire à la vérification et à la prévention de la fraude, puis supprimées ou archivées selon nos obligations. Les écritures financières sont conservées pour des raisons comptables et de preuve. Vous pouvez demander la suppression de votre compte ; certaines données peuvent être conservées si la loi ou un litige en cours l’exige.",
    ]],
    ['F. Sécurité', [
      "Nous utilisons le chiffrement des échanges (HTTPS), des règles d’accès strictes par utilisateur, un stockage privé pour les pièces d’identité, la séparation des rôles et un journal des actions d’administration. Aucun système n’étant infaillible, protégez votre mot de passe et ne partagez jamais votre code de remise ni vos codes de paiement.",
    ]],
    ['G. Vos droits', [
      "Vous pouvez consulter et corriger vos informations depuis votre profil, demander une copie de vos données, demander la suppression de votre compte, vous opposer à certains usages (notifications, localisation en désactivant l’autorisation dans votre téléphone) et retirer votre consentement. Pour exercer ces droits, contactez le support depuis l’application ; nous répondrons dans un délai raisonnable.",
    ]],
    ['H. Mineurs', [
      "Les mineurs ne peuvent utiliser le service que dans le cadre prévu par la vérification d’identité (avec les pièces du tuteur). Nous ne collectons pas sciemment de données de mineurs en dehors de ce cadre.",
    ]],
    ['I. Stockage local et cookies', [
      "L’application et le site utilisent le stockage local de votre appareil pour conserver votre session, vos préférences (langue, mode sombre) et améliorer les performances. Aucun traceur publicitaire tiers n’est utilisé.",
    ]],
    ['J. Transferts et modifications', [
      "Nos prestataires peuvent traiter des données en dehors d’Haïti ; nous choisissons des prestataires qui appliquent des mesures de sécurité adaptées. Cette politique peut être mise à jour ; en cas de changement important, nous vous en informons dans l’application.",
    ]],
  ];

  Widget h(String t) => Padding(padding: const EdgeInsets.only(top: 18, bottom: 6), child: Text(t, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: C.ink)));
  Widget p(String t) => Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t, style: TextStyle(fontSize: 14.5, color: C.muted, height: 1.5)));

  List<Widget> block(List<List<Object>> sections) => [
        for (final s in sections) ...[h(s[0] as String), for (final t in (s[1] as List)) p('$t')],
      ];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Conditions et confidentialité', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink))),
        body: ListView(padding: const EdgeInsets.all(18), children: [
          Text('Conditions d’utilisation', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: C.ink)),
          Text('$_updated · version $termsVersion', style: TextStyle(color: C.muted, fontSize: 12)),
          ...block(_terms),
          const Divider(height: 40),
          Text('Politique de confidentialité', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: C.ink)),
          Text(_updated, style: TextStyle(color: C.muted, fontSize: 12)),
          ...block(_privacy),
          const SizedBox(height: 30),
        ]),
      );
}

/// Connexion et inscription complète.
class AuthPanel extends StatefulWidget {
  final VoidCallback onChanged;
  const AuthPanel({super.key, required this.onChanged});
  @override
  State<AuthPanel> createState() => _AuthPanelState();
}

class _AuthPanelState extends State<AuthPanel> {
  bool signup = false, busy = false, accepted = false, hide = true;
  final first = TextEditingController(), last = TextEditingController(), phone = TextEditingController(), city = TextEditingController();
  final email = TextEditingController(), pass = TextEditingController(), pass2 = TextEditingController(), ref = TextEditingController();

  @override
  void initState() {
    super.initState();
    final r = Uri.base.queryParameters['ref'];
    if (r != null && r.trim().isNotEmpty) {
      ref.text = r.trim();
      signup = true; // lien d'invitation : on ouvre directement l'inscription
    }
  }

  Future<void> submit() async {
    final e = email.text.trim();
    if (!e.contains('@') || !e.contains('.')) return toast(context, 'Adresse e-mail invalide.');
    if (pass.text.length < 8) return toast(context, 'Le mot de passe doit contenir au moins 8 caractères.');
    if (signup) {
      if (first.text.trim().length < 2 || last.text.trim().length < 2) return toast(context, 'Prénom et nom requis.');
      if (phone.text.replaceAll(RegExp(r'[^0-9]'), '').length < 8) return toast(context, 'Numéro de téléphone invalide.');
      if (pass.text != pass2.text) return toast(context, 'Les deux mots de passe ne correspondent pas.');
      if (!accepted) return toast(context, 'Vous devez accepter les conditions et la politique de confidentialité.');
    }
    setState(() => busy = true);
    try {
      if (signup) {
        final needsConfirm = await Repo.signUpFull(
          email: e,
          password: pass.text,
          fullName: '${first.text.trim()} ${last.text.trim()}',
          phone: phone.text.trim(),
          city: city.text.trim(),
          referral: ref.text.trim(),
        );
        if (mounted && needsConfirm) {
          await showDialog<void>(
            context: context,
            builder: (d) => AlertDialog(
              title: const Text('Vérifiez votre e-mail'),
              content: Text('Un message de confirmation a été envoyé à $e. Ouvrez le lien qu\'il contient, puis revenez vous connecter.'),
              actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
            ),
          );
          if (mounted) setState(() => signup = false);
        }
      } else {
        await Repo.signIn(e, pass.text);
      }
      widget.onChanged();
    } catch (err) {
      if (mounted) toast(context, Repo.err(err));
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> forgot() async {
    final c = TextEditingController(text: email.text.trim());
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Mot de passe oublié'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Entrez l’adresse e-mail de votre compte. Nous vous envoyons un lien pour choisir un nouveau mot de passe.'),
          const SizedBox(height: 10),
          TextField(controller: c, keyboardType: TextInputType.emailAddress, autofocus: true, decoration: const InputDecoration(labelText: 'Adresse e-mail')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Envoyer le lien'))],
      ),
    );
    if (go != true || !mounted) return;
    final e = c.text.trim();
    if (!e.contains('@') || !e.contains('.')) {
      await showDialog<void>(context: context, builder: (d) => AlertDialog(title: const Text('Adresse invalide'), content: const Text('Saisissez une adresse e-mail valide.'), actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))]));
      return;
    }
    String title = 'E-mail envoyé';
    String body = 'Si un compte existe pour $e, un e-mail avec un lien de réinitialisation vient d’être envoyé. Vérifiez aussi vos courriers indésirables (spam). Le lien ouvre HAITIKET pour choisir un nouveau mot de passe.';
    try {
      await Repo.resetPassword(e);
    } catch (err) {
      title = 'Envoi impossible';
      body = Repo.err(err);
    }
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (d) => AlertDialog(title: Text(title), content: Text(body), actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))]));
  }

  Widget tab(String label, bool value) => Expanded(
        child: Pressable(
          onTap: () => setState(() => signup = value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            padding: const EdgeInsets.symmetric(vertical: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: signup == value ? C.deep : C.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.line)),
            child: Text(label, style: TextStyle(fontWeight: FontWeight.w800, color: signup == value ? Colors.white : C.ink)),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [tab('Se connecter', false), const SizedBox(width: 10), tab('Créer un compte', true)]),
        const SizedBox(height: 18),
        if (signup) ...[
          Row(children: [Expanded(child: Field(first, 'Prénom')), const SizedBox(width: 10), Expanded(child: Field(last, 'Nom'))]),
          Field(phone, 'Téléphone (ex. +509 3xxx xxxx)', type: TextInputType.phone),
          Field(city, 'Commune ou ville (ex. Delmas)'),
        ],
        Field(email, 'E-mail', type: TextInputType.emailAddress),
        TextField(
          controller: pass,
          obscureText: hide,
          decoration: InputDecoration(labelText: 'Mot de passe (8 caractères minimum)', suffixIcon: IconButton(icon: Icon(hide ? Icons.visibility_off_outlined : Icons.visibility_outlined), onPressed: () => setState(() => hide = !hide))),
        ),
        const SizedBox(height: 12),
        if (signup) ...[
          Field(pass2, 'Confirmer le mot de passe', obscure: true),
          Field(ref, 'Code de parrainage (facultatif)'),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: accepted,
            onChanged: (v) => setState(() => accepted = v ?? false),
            title: const Text("J'accepte les conditions d'utilisation et la politique de confidentialité", style: TextStyle(fontSize: 14)),
            subtitle: GestureDetector(onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LegalScreen())), child: Text('Lire le texte', style: TextStyle(color: C.green, fontWeight: FontWeight.w800, decoration: TextDecoration.underline))),
          ),
        ] else
          Align(alignment: Alignment.centerRight, child: TextButton(onPressed: forgot, child: const Text('Mot de passe oublié ?'))),
        const SizedBox(height: 10),
        PrimaryButton(label: busy ? 'Patientez…' : (signup ? 'Créer mon compte' : 'Me connecter'), icon: signup ? Icons.person_add_alt : Icons.login, onPressed: busy ? null : submit),
      ]);
}

/// Nouveau mot de passe après un lien de réinitialisation reçu par e-mail.
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key});
  @override
  State<ResetPasswordScreen> createState() => _ResetState();
}

class _ResetState extends State<ResetPasswordScreen> {
  final a = TextEditingController(), b = TextEditingController();
  bool busy = false;

  Future<void> save() async {
    if (a.text.length < 8) return toast(context, '8 caractères minimum.');
    if (a.text != b.text) return toast(context, 'Les deux mots de passe ne correspondent pas.');
    setState(() => busy = true);
    try {
      await Repo.updatePassword(a.text);
      if (!mounted) return;
      Navigator.of(context).pop();
      toast(context, 'Mot de passe modifié.');
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Nouveau mot de passe', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink))),
        body: ListView(padding: const EdgeInsets.all(18), children: [
          Field(a, 'Nouveau mot de passe', obscure: true),
          Field(b, 'Confirmer le mot de passe', obscure: true),
          PrimaryButton(label: busy ? 'Enregistrement…' : 'Enregistrer', icon: Icons.lock_reset, onPressed: busy ? null : save),
        ]),
      );
}
