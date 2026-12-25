import 'package:flutter/material.dart';
import '../theme.dart';
import 'screens4.dart' show ShopRequestScreen;

/// Montré aux particuliers (Bazar) : ce que la boutique professionnelle apporte en plus.
class ProUpgradeCard extends StatelessWidget {
  const ProUpgradeCard({super.key});

  static const _rows = <List<String>>[
    ['Annonces / produits', '10 maximum', 'Illimités'],
    ['Page boutique publique', '—', 'Oui'],
    ['Logo, bannière, couleurs, slogan', 'Photo de profil', 'Oui'],
    ['Badge Boutique pro / vérifiée', '—', 'Oui'],
    ['Visibilité dans le Marketplace', '—', 'Oui'],
    ['Mise en avant (accueil, plus vendus, rayons)', '—', 'Oui'],
    ['Variantes (taille, couleur) + stock par variante', '—', 'Oui'],
    ['Alertes de stock bas', '—', 'Oui'],
    ['Prix de gros et tarifs par quantité', '—', 'Oui'],
    ['Coupons et promotions', '—', 'Oui'],
    ['Livreurs rattachés + mode de livraison', '—', 'Oui'],
    ['Délais de préparation standard / immédiat', 'Oui', 'Oui, par produit aussi'],
    ['Taux USD personnalisé', 'Oui', 'Oui'],
    ['Status 24 h : photos, vidéos, textes, stickers', '—', 'Oui'],
    ['Vues, réactions et réponses sur vos status', '—', 'Oui'],
    ['Abonnés + notification des nouveautés', '—', 'Oui'],
    ['Tableau de bord : ventes, commandes, stock', 'Simple', 'Complet'],
    ['Messagerie avec cartes produit', 'Oui', 'Oui'],
  ];


  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF0F3D2E), Color(0xFF1565C0)]), borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.rocket_launch_outlined, color: Colors.white),
            SizedBox(width: 8),
            Expanded(child: Text('Passez à la boutique professionnelle', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 17))),
          ]),
          const SizedBox(height: 4),
          const Text('Vendez plus, plus sérieusement, avec les outils des commerçants.', style: TextStyle(color: Colors.white70)),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.white.withOpacity(0.10), borderRadius: BorderRadius.circular(14)),
            child: Column(children: [
              const Row(children: [
                Expanded(flex: 5, child: SizedBox()),
                Expanded(flex: 3, child: Text('Bazar', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w800, fontSize: 12))),
                Expanded(flex: 3, child: Text('Boutique pro', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 12))),
              ]),
              for (final r in _rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(flex: 5, child: Text(r[0], style: const TextStyle(color: Colors.white, fontSize: 12))),
                    Expanded(flex: 3, child: Text(r[1], textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60, fontSize: 12))),
                    Expanded(flex: 3, child: Text(r[2], textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB9F6CA), fontWeight: FontWeight.w800, fontSize: 12))),
                  ]),
                ),
            ]),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: C.terracotta),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ShopRequestScreen())),
              icon: const Icon(Icons.storefront),
              label: const Text('Ouvrir ma boutique professionnelle'),
            ),
          ),
        ]),
      );
}
