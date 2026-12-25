import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'product_detail.dart';
import 'screens3.dart' show openChat;
import 'screens5.dart' show ShopScreen;
import 'widgets.dart';

/// Couleurs/étiquettes des trois types de vendeurs (identiques partout dans l'application).
class SellerKind {
  final String label;
  final Color color;
  final IconData icon;
  const SellerKind(this.label, this.color, this.icon);

  static const official = SellerKind('Boutique officielle', Color(0xFF1B7F4C), Icons.workspace_premium);
  static const pro = SellerKind('Boutique pro', Color(0xFF1565C0), Icons.storefront);
  static const bazar = SellerKind('Bazar · Particulier', Color(0xFF7B3FE4), Icons.person_pin_circle_outlined);

  static SellerKind of(Map<String, dynamic> p) {
    final shop = (p['shops'] as Map?) ?? const {};
    if (p['source'] == 'bazar' || shop['kind'] == 'personal') return bazar;
    if (shop['is_official'] == true || shop['kind'] == 'platform') return official;
    return pro;
  }
}

/// Carte produit compacte (bandeau et étagères d'accueil).
Widget productMiniCard(BuildContext context, Map<String, dynamic> p, {double width = 190}) {
  final k = SellerKind.of(p);
  final img = p['image_url'] as String?;
  return GestureDetector(
    onTap: () => showProductActions(context, p),
    child: Container(
      width: width,
      decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(22), border: Border.all(color: C.line)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          height: 170,
          width: double.infinity,
          child: Stack(fit: StackFit.expand, children: [
            if (img != null && img.isNotEmpty) Image.network(img, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: C.mint)) else Container(color: C.mint, child: Icon(Icons.shopping_basket_outlined, size: 40, color: C.green)),
            Positioned(left: 8, top: 8, child: _KindChip(k)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w800, color: C.ink, fontSize: 15)),
            Text('${(p['shops'] as Map?)?['name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: C.muted, fontSize: 12)),
            const SizedBox(height: 4),
            Text(money(p['price_minor'] as num, (p['currency'] ?? 'HTG') as String), style: TextStyle(fontWeight: FontWeight.w900, color: C.green)),
          ]),
        ),
      ]),
    ),
  );
}

/// Étagère horizontale classique (un rayon / une catégorie).
class ProductShelf extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Map<String, dynamic>> items;
  final VoidCallback? onMore;
  const ProductShelf(this.title, this.items, {super.key, this.subtitle, this.onMore});
  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 2),
        child: Row(children: [
          Expanded(child: Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: C.ink))),
          if (onMore != null) TextButton(onPressed: onMore, child: const Text('Voir plus ›', style: TextStyle(fontWeight: FontWeight.w800))),
        ]),
      ),
      if (subtitle != null) Text(subtitle!, style: TextStyle(color: C.muted, fontSize: 12)),
      const SizedBox(height: 8),
      SizedBox(
        height: 284,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: items.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) => productMiniCard(context, items[i]),
        ),
      ),
    ]);
  }
}

/// Bandeau de produits (Marketplace + Bazar mélangés) qui défile tout seul de droite à gauche.
/// Entraîné par une animation (aucun défilement programmé : pas de conflit avec le défilement de la page).
/// On peut le faire glisser à la main dans les deux sens ; toucher un produit ouvre ses actions.
class DiscoverMarquee extends StatefulWidget {
  final List<Map<String, dynamic>> items;
  const DiscoverMarquee(this.items, {super.key});
  @override
  State<DiscoverMarquee> createState() => _DiscoverMarqueeState();
}

class _DiscoverMarqueeState extends State<DiscoverMarquee> with SingleTickerProviderStateMixin {
  static const double cardW = 190, gap = 12;
  late final List<Map<String, dynamic>> list = (List<Map<String, dynamic>>.from(widget.items)..shuffle(math.Random())).take(12).toList();
  double offset = 0;
  bool paused = false;
  Timer? resume;
  Duration last = Duration.zero;
  late final Ticker ticker = createTicker((d) {
    final dt = (d - last).inMicroseconds / 1e6;
    last = d;
    if (!paused && dt > 0 && dt < 0.2) setState(() => offset = (offset + 38 * dt) % total);
  });

  double get total => list.length * (cardW + gap);

  @override
  void initState() {
    super.initState();
    ticker.start();
  }

  @override
  void dispose() {
    resume?.cancel();
    ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (list.isEmpty) return const SizedBox.shrink();
    final cards = [for (var r = 0; r < 5; r++) for (final p in list) Padding(padding: const EdgeInsets.only(right: gap), child: productMiniCard(context, p, width: cardW))];
    return RepaintBoundary(
      child: SizedBox(
        height: 292,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (_) {
            resume?.cancel();
            paused = true;
          },
          onHorizontalDragUpdate: (d) => setState(() => offset = (offset - d.delta.dx) % total),
          onHorizontalDragEnd: (_) {
            resume?.cancel();
            resume = Timer(const Duration(seconds: 3), () => paused = false);
          },
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: 0,
              maxWidth: double.infinity,
              child: Transform.translate(offset: Offset(-offset - total, 0), child: Row(mainAxisSize: MainAxisSize.min, children: cards)),
            ),
          ),
        ),
      ),
    );
  }
}

class _KindChip extends StatelessWidget {
  final SellerKind k;
  const _KindChip(this.k);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(color: k.color, borderRadius: BorderRadius.circular(12)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(k.icon, size: 12, color: Colors.white),
          const SizedBox(width: 4),
          Text(k.label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 10)),
        ]),
      );
}

/// Feuille d'actions d'un produit : voir / acheter, ouvrir la boutique ou le Bazar, contacter le vendeur, favori, partager.
Future<void> showProductActions(BuildContext context, Map<String, dynamic> p) {
  final k = SellerKind.of(p);
  final shop = (p['shops'] as Map?) ?? const {};
  final shopId = '${shop['id'] ?? p['shop_id'] ?? ''}';
  final isBazar = k == SellerKind.bazar;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${p['name']}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: C.ink))),
            _KindChip(k),
          ]),
          const SizedBox(height: 2),
          Text('${money(p['price_minor'] as num, (p['currency'] ?? 'HTG') as String)} · ${shop['name'] ?? ''}', style: TextStyle(color: C.muted)),
          const SizedBox(height: 10),
          ListTile(
            leading: Icon(Icons.shopping_bag_outlined, color: C.green),
            title: const Text('Voir le produit / acheter', style: TextStyle(fontWeight: FontWeight.w700)),
            onTap: () {
              Navigator.pop(sheet);
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProductDetailScreen(p)));
            },
          ),
          if (shopId.isNotEmpty)
            ListTile(
              leading: Icon(isBazar ? Icons.person_pin_circle_outlined : Icons.storefront_outlined, color: k.color),
              title: Text(isBazar ? 'Ouvrir ce Bazar et voir tous ses articles' : 'Ouvrir la boutique et voir tous ses articles', style: const TextStyle(fontWeight: FontWeight.w700)),
              onTap: () {
                Navigator.pop(sheet);
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => ShopScreen(shopId)));
              },
            ),
          ListTile(
            leading: Icon(Icons.chat_bubble_outline, color: C.green),
            title: const Text('Contacter le vendeur (à propos de ce produit)', style: TextStyle(fontWeight: FontWeight.w700)),
            onTap: () {
              Navigator.pop(sheet);
              openChat(context, 'product', p['id'] as String);
            },
          ),
          ListTile(
            leading: const Icon(Icons.favorite_border, color: Colors.redAccent),
            title: const Text('Ajouter aux favoris', style: TextStyle(fontWeight: FontWeight.w700)),
            onTap: () async {
              Navigator.pop(sheet);
              try {
                final on = await Repo.toggleFavorite(p['id'] as String);
                if (context.mounted) toast(context, on ? 'Ajouté à vos favoris.' : 'Retiré de vos favoris.');
              } catch (e) {
                if (context.mounted) toast(context, Repo.err(e));
              }
            },
          ),
          ListTile(
            leading: Icon(Icons.share_outlined, color: C.green),
            title: const Text('Copier le lien du produit', style: TextStyle(fontWeight: FontWeight.w700)),
            onTap: () {
              Navigator.pop(sheet);
              final id = p['id'] as String;
              final text = kIsWeb
                  ? Uri.base.replace(queryParameters: {...Uri.base.queryParameters, 'product': id}).toString()
                  : 'HAITIKET · ${p['name']} · ${money(p['price_minor'] as num, (p['currency'] ?? 'HTG') as String)} · ${shop['name'] ?? ''}';
              Clipboard.setData(ClipboardData(text: text));
              toast(context, 'Lien copié. Vous pouvez le partager.');
            },
          ),
        ]),
      ),
    ),
  );
}


/// Page « Voir plus » d'une section de l'accueil : tous les articles de la période choisie.
class FeedScreen extends StatefulWidget {
  final String title, section;
  final String? value;
  const FeedScreen({super.key, required this.title, required this.section, this.value});
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  int days = 30;
  late Future<List<Map<String, dynamic>>> f = Repo.homeSection(widget.section, value: widget.value, days: days);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.title, style: TextStyle(fontWeight: FontWeight.w800, color: C.ink))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Wrap(spacing: 8, children: [
            for (final d in const [7, 30, 90])
              ChoiceChip(label: Text('$d jours'), selected: days == d, onSelected: (_) => setState(() {
                    days = d;
                    f = Repo.homeSection(widget.section, value: widget.value, days: d);
                  })),
          ]),
          const SizedBox(height: 12),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: f,
            builder: (_, s) {
              if (s.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()));
              if (s.hasError) return Text(Repo.err(s.error!), style: TextStyle(color: C.muted));
              final l = s.data ?? [];
              if (l.isEmpty) return Padding(padding: const EdgeInsets.all(20), child: Text('Aucun article sur cette période.', style: TextStyle(color: C.muted)));
              return ProductGrid(l);
            },
          ),
        ]),
      );
}
