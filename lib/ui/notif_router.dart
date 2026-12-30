import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/repo.dart';
import 'order_details.dart';
import 'product_detail.dart';
import 'screens2.dart';
import 'screens3.dart';
import 'screens5.dart';

/// Clé de navigation globale : permet d'ouvrir un écran depuis une notification (liste ou push), sans contexte.
final GlobalKey<NavigatorState> appNavKey = GlobalKey<NavigatorState>();

/// Demande de changement de section du menu principal (écoutée par Shell). Valeur = nom d'une section (ex. « wallet »).
class ShellNav {
  static final ValueNotifier<String?> request = ValueNotifier<String?>(null);
  static void go(String section) => request.value = section;
}

SupabaseClient get _db => Supabase.instance.client;

/// Ouvre l'endroit précis lié à une notification : produit, boutique, commande, conversation, portefeuille, mission…
Future<void> openNotificationTarget({required String kind, String? ref, String? link}) async {
  final nav = appNavKey.currentState;
  if (nav == null) return;
  final cleanRef = (ref == null || ref.isEmpty || ref == 'null') ? null : ref;
  final cleanLink = (link == null || link.isEmpty || link == 'null') ? null : link;

  Future<bool> openProduct(String id) async {
    try {
      final p = await Repo.productById(id, requireStock: false);
      nav.push(MaterialPageRoute<void>(builder: (_) => ProductDetailScreen(p)));
      return true;
    } catch (_) {
      return false;
    }
  }

  // 1. Lien explicite (diffusion admin, push) : produit HAITIKET ou lien externe.
  if (cleanLink != null && cleanLink.startsWith('https://')) {
    final u = Uri.tryParse(cleanLink);
    final pid = u?.queryParameters['product'];
    if (pid != null && await openProduct(pid)) return;
    await launchUrl(Uri.parse(cleanLink), mode: LaunchMode.externalApplication);
    return;
  }

  switch (kind) {
    case 'order':
    case 'offer':
    case 'handover':
      if (cleanRef != null) {
        try {
          final o = await _db.from('orders').select('id,customer_id,shops(name,owner_id)').eq('id', cleanRef).maybeSingle();
          final me = _db.auth.currentUser?.id;
          final shop = (o?['shops'] as Map?) ?? const {};
          if (o != null && o['customer_id'] == me) {
            // acheteur : suivi de la commande (choix de l'offre, code de remise)
            nav.push(MaterialPageRoute<void>(builder: (_) => OrderTrackingScreen(orderId: cleanRef, shopName: '${shop['name'] ?? 'Boutique'}')));
            return;
          }
          if (o != null && shop['owner_id'] == me) {
            // vendeur : espace vendeur (préparer, marquer prête, code de collecte)
            ShellNav.go('dashboard');
            return;
          }
          if (o != null) {
            // livreur : espace livreur (proposer, collecter, remettre)
            ShellNav.go('courier');
            return;
          }
        } catch (_) {}
        nav.push(MaterialPageRoute<void>(builder: (_) => OrderDetailsScreen(cleanRef)));
      } else {
        ShellNav.go('dashboard');
      }
      return;
    case 'job':
      // nouvelle mission ou offre retenue : l'espace livreur affiche la mission pour proposer son prix / collecter
      ShellNav.go('courier');
      return;
    case 'courier':
      ShellNav.go('courier');
      return;
    case 'message':
    case 'mention':
      if (cleanRef != null) {
        nav.push(MaterialPageRoute<void>(builder: (_) => ChatScreen(cleanRef)));
      } else {
        ShellNav.go('messages');
      }
      return;
    case 'wallet':
      ShellNav.go('wallet');
      return;
    case 'support':
      ShellNav.go('support');
      return;
    case 'shop':
      if (cleanRef != null) {
        try {
          final s = await _db.from('shops').select('id').eq('id', cleanRef).maybeSingle();
          if (s != null) {
            nav.push(MaterialPageRoute<void>(builder: (_) => ShopScreen(cleanRef)));
            return;
          }
        } catch (_) {}
      }
      ShellNav.go('dashboard');
      return;
    case 'listing':
    case 'product':
      if (cleanRef != null && await openProduct(cleanRef)) return;
      ShellNav.go('bazar');
      return;
    default:
      ShellNav.go('notifications');
  }
}
