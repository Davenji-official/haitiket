import 'community_links.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'fx.dart';
import '../i18n.dart';
import 'screens4.dart';
import 'shell.dart';
import 'widgets.dart';
import 'mascot.dart';
import 'home_marquee.dart';
import 'screens5.dart' show ShopScreen;

class SearchPill extends StatefulWidget {
  final void Function(String) onSubmit;
  final void Function(String)? onChanged;
  final String initialText;
  final VoidCallback? onClear;
  const SearchPill({super.key, required this.onSubmit, this.onChanged, this.initialText = '', this.onClear});
  @override
  State<SearchPill> createState() => _SearchPillState();
}

class _SearchPillState extends State<SearchPill> {
  late final TextEditingController c = TextEditingController(text: widget.initialText);
  final focus = FocusNode();
  Timer? _debounce;
  Map<String, dynamic>? sug;
  bool open = false;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    focus.addListener(() {
      if (focus.hasFocus) {
        load(c.text);
      } else {
        Future.delayed(const Duration(milliseconds: 250), () {
          if (mounted && !focus.hasFocus) setState(() => open = false);
        });
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    focus.dispose();
    c.dispose();
    super.dispose();
  }

  void load(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () async {
      final seq = ++_seq;
      final r = await Repo.searchSuggestions(q.trim());
      if (!mounted || seq != _seq || !focus.hasFocus) return;
      setState(() {
        sug = r;
        open = true;
      });
    });
  }

  void submit(String q) {
    setState(() => open = false);
    focus.unfocus();
    if (q.trim().length >= 3) Repo.logSearch(q);
    widget.onSubmit(q);
  }

  List<Widget> rows() {
    final s = sug;
    if (s == null) return [];
    List<Map<String, dynamic>> m(String k) => ((s[k] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final out = <Widget>[];
    Widget head(String t) => Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 2), child: Text(t, style: TextStyle(color: C.muted, fontWeight: FontWeight.w800, fontSize: 12)));
    Widget row(IconData i, String t, VoidCallback f, {String? sub, Color? color}) => ListTile(dense: true, visualDensity: VisualDensity.compact, leading: Icon(i, color: color ?? C.green, size: 20), title: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis), subtitle: sub == null ? null : Text(sub), onTap: f);
    final shops = m('shops');
    if (shops.isNotEmpty) {
      out.add(head('Boutiques et Bazars'));
      for (final x in shops) {
        final k = x['kind'] == 'personal' ? SellerKind.bazar : (x['kind'] == 'platform' ? SellerKind.official : SellerKind.pro);
        out.add(row(k.icon, '${x['name']}', () {
          setState(() => open = false);
          focus.unfocus();
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => ShopScreen('${x['id']}')));
        }, sub: k.label, color: k.color));
      }
    }
    final prods = m('products');
    if (prods.isNotEmpty) {
      out.add(head('Articles'));
      for (final x in prods) {
        out.add(row(Icons.shopping_bag_outlined, '${x['name']}', () { c.text = '${x['name']}'; submit('${x['name']}'); }, sub: x['source'] == 'bazar' ? 'Bazar' : 'Marketplace'));
      }
    }
    final cats = ((s['categories'] as List?) ?? const []).map((e) => '$e').toList();
    if (cats.isNotEmpty) {
      out.add(head('Rayons'));
      for (final x in cats) {
        out.add(row(Icons.category_outlined, x, () { c.text = x; submit(x); }));
      }
    }
    final trend = ((s['trending'] as List?) ?? const []).map((e) => '$e').toList();
    if (trend.isNotEmpty) {
      out.add(head('Recherches fréquentes'));
      for (final x in trend) {
        out.add(row(Icons.trending_up, x, () { c.text = x; submit(x); }, color: C.terracotta));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final r = open ? rows() : <Widget>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(32), border: Border.all(color: C.line), boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 3))]),
        child: Row(children: [
          Icon(Icons.search, color: C.muted, size: 30),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              controller: c,
              focusNode: focus,
              onChanged: (v) {
                widget.onChanged?.call(v);
                if (v.isEmpty) widget.onClear?.call();
                setState(() {});
                load(v);
              },
              onSubmitted: submit,
              decoration: InputDecoration(hintText: tr("Que recherchez-vous aujourd'hui ?"), border: InputBorder.none, enabledBorder: InputBorder.none, filled: false, isDense: true),
            ),
          ),
          if (c.text.isNotEmpty)
            IconButton(
              tooltip: 'Effacer la recherche',
              onPressed: () {
                c.clear();
                setState(() => open = false);
                widget.onChanged?.call('');
                widget.onClear?.call();
                load('');
              },
              icon: Icon(Icons.close, color: C.muted),
            ),
          PrimaryButton(label: tr('Rechercher'), onPressed: () => submit(c.text)),
        ]),
      ),
      if (r.isNotEmpty)
        Container(
          margin: const EdgeInsets.only(top: 6),
          constraints: const BoxConstraints(maxHeight: 360),
          decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.line), boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 12, offset: Offset(0, 4))]),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 6), children: r),
        ),
    ]);
  }
}

class HomeScreen extends StatefulWidget {
  final void Function(Sec) go;
  const HomeScreen({super.key, required this.go});
  @override
  State<HomeScreen> createState() => _HomeState();
}

class _HomeState extends State<HomeScreen> {
  Timer? timer;
  late Future<List<Map<String, dynamic>>> disc = Repo.homeMixed();

  void go(Sec s) => widget.go(s);

  @override
  void initState() {
    super.initState();
    // Nouvelle sélection variée (Marketplace et Bazar) toutes les 15 minutes.
    timer = Timer.periodic(const Duration(minutes: 15), (_) {
      if (mounted) setState(() => disc = Repo.homeMixed());
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Widget chip(IconData i, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(i, color: C.terracotta, size: 22),
        const SizedBox(width: 8),
        Text(t, style: TextStyle(fontWeight: FontWeight.w700, color: C.muted, fontSize: 16)),
      ]);

  Widget avatar(String l, Color bg, Color fg) => Container(
        width: 46,
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle, border: Border.all(color: C.mint, width: 3)),
        child: Text(l, style: TextStyle(color: fg, fontSize: 18)),
      );

  void _more(String title, String section, {String? value}) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FeedScreen(title: title, section: section, value: value)));

  List<Widget> _shelves() {
    final f = Repo.lastHomeFeed;
    List<Map<String, dynamic>> l(String k) => ((f[k] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final byCat = (f['byCategory'] as Map?) ?? const {};
    final cats = byCat.entries.toList()..sort((a, b) => (b.value as List).length.compareTo((a.value as List).length));
    return [
      ProductShelf('Boutique officielle HAITIKET', l('official'), subtitle: 'Toujours là, toujours fiable', onMore: () => _more('Boutique officielle HAITIKET', 'official')),
      ProductShelf('Les plus vendus', l('best'), subtitle: 'Les articles que tout le monde commande en ce moment', onMore: () => _more('Les plus vendus (30 jours)', 'best')),
      for (final e in cats.take(6)) ProductShelf('Rayon : ${e.key}', (e.value as List).map((x) => Map<String, dynamic>.from(x as Map)).toList(), onMore: () => _more('Rayon : ${e.key}', 'category', value: '${e.key}')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final kids = <Widget>[
      RichText(
        text: TextSpan(style: TextStyle(fontSize: 44, height: 1.05, fontWeight: FontWeight.w800, color: C.ink, letterSpacing: -1), children: [
          TextSpan(text: tr("Tout ce qu'Haïti vend, en un seul ")),
          TextSpan(text: tr('endroit.'), style: TextStyle(color: C.terracotta)),
        ]),
      ),
      const SizedBox(height: 20),
      Text(tr("Découvrez des produits uniques, soutenez les commerces d'ici et faites-vous livrer simplement, partout en Haïti."), style: TextStyle(fontSize: 19, color: C.muted, height: 1.45)),
      const SizedBox(height: 28),
      SearchPill(onSubmit: (q) {
        Repo.search.value = q;
        go(Sec.marketplace);
      }),
      const SizedBox(height: 22),
      Wrap(spacing: 28, runSpacing: 12, children: [
        chip(Icons.local_shipping_outlined, tr('Livraison suivie')),
        chip(Icons.storefront_outlined, tr('Vendeurs vérifiés')),
        chip(Icons.location_on_outlined, tr('Près de chez vous')),
      ]),
      const SizedBox(height: 22),
      const CommunityLinks(),
      const SizedBox(height: 40),
      FutureBuilder<int>(
        future: Repo.activeShops(),
        builder: (_, s) {
          final n = s.data ?? 0;
          final label = n > 0 ? '$n vendeur${n > 1 ? 's' : ''} ${n > 1 ? 'locaux' : 'local'}' : 'Ouvrez la première boutique';
          return LayoutBuilder(builder: (context, c) {
            final w = c.maxWidth;
            // La mascotte grandit avec l'écran ; sur grand écran elle dépasse du cadre par le haut.
            final mw = (w * (w >= 520 ? .5 : .64)).clamp(190.0, 340.0);
            final mh = mw / Mascot.home.ratio;
            const cardH = 330.0;
            final outerH = math.max(cardH, mh + 12);
            final textW = (w - mw * .74 - 22).clamp(120.0, 420.0);
            final big = textW >= 300;
            final headline = tr('Achetez local.\nVivez mieux.');
            return SizedBox(
              height: outerH,
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: cardH,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(40),
                    child: Container(
                      color: C.mint,
                      child: Stack(children: [
                        Positioned(right: -40, top: -60, child: Container(width: 330, height: 330, decoration: const BoxDecoration(color: C.sun, shape: BoxShape.circle))),
                        Positioned(left: -60, bottom: -110, child: Container(width: 380, height: 380, decoration: const BoxDecoration(color: C.coral, shape: BoxShape.circle))),
                        Positioned(
                          left: 22,
                          top: 22,
                          child: Container(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9), decoration: BoxDecoration(color: Colors.white.withValues(alpha: .8), borderRadius: BorderRadius.circular(24)), child: Text(tr('Fait en Haïti'), style: TextStyle(fontWeight: FontWeight.w700, color: C.green, fontSize: 15))),
                        ),
                        Positioned(
                          left: 22,
                          bottom: 22,
                          width: textW,
                          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(big ? headline : headline.replaceAll(' ', '\n'), style: TextStyle(fontSize: big ? 42 : 30, height: 1.1, fontWeight: FontWeight.w800, color: C.ink)),
                            const SizedBox(height: 14),
                            SizedBox(
                              width: 110,
                              height: 46,
                              child: Stack(children: [
                                Positioned(left: 0, child: avatar('M', C.yellow, C.ink)),
                                Positioned(left: 30, child: avatar('A', C.terracotta, C.ink)),
                                Positioned(left: 60, child: avatar('J', C.ink, Colors.white)),
                              ]),
                            ),
                            const SizedBox(height: 6),
                            Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: C.green, fontSize: 14)),
                          ]),
                        ),
                      ]),
                    ),
                  ),
                ),
                Positioned(right: -6, bottom: 10, width: mw, height: mh, child: const MascotImage(Mascot.home, delay: Duration(milliseconds: 350))),
              ]),
            );
          });
        },
      ),
      const SizedBox(height: 56),
      Text(tr('À DÉCOUVRIR'), style: const TextStyle(color: C.terracotta, fontWeight: FontWeight.w800, letterSpacing: 3, fontSize: 16)),
      const SizedBox(height: 10),
      Text(tr('Les trouvailles du moment'), style: TextStyle(fontSize: 38, height: 1.1, fontWeight: FontWeight.w800, color: C.ink, letterSpacing: -1)),
      const SizedBox(height: 14),
      InkWell(
        onTap: () => go(Sec.marketplace),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('Voir tout'), style: TextStyle(color: C.green, fontWeight: FontWeight.w800, fontSize: 18)),
          SizedBox(width: 10),
          Icon(Icons.arrow_forward, color: C.green),
        ]),
      ),
      const SizedBox(height: 20),
      FutureBuilder<List<Map<String, dynamic>>>(
        future: disc,
        builder: (_, s) {
          if (s.connectionState != ConnectionState.done) return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
          if (s.hasError) return ErrorState(s.error);
          final items = s.data ?? [];
          if (items.isEmpty) {
            return EmptyState(title: 'Aucun produit publié pour le moment', text: 'Les produits des boutiques vérifiées apparaîtront ici dès leur publication.', action: 'Ouvrir ma boutique', onAction: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ShopRequestScreen())));
          }
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (items.length >= 5) ...[
            Text('À découvrir maintenant', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: C.ink)),
            Text('Marketplace et Bazar mélangés · faites glisser, touchez un produit pour agir', style: TextStyle(color: C.muted, fontSize: 12)),
            const SizedBox(height: 10),
            DiscoverMarquee(items),
            const SizedBox(height: 6),
            ],
            ..._shelves(),
            const SizedBox(height: 14),
            Row(children: [Expanded(child: Text('Pour vous', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: C.ink))), TextButton(onPressed: () => _more('Nouveautés (30 jours)', 'new'), child: const Text('Voir plus ›', style: TextStyle(fontWeight: FontWeight.w800)))]),
            const SizedBox(height: 8),
            ProductGrid(items),
          ]);
        },
      ),
    ];
    return RefreshIndicator(
      onRefresh: () async {
        setState(() => disc = Repo.homeMixed());
        await disc;
      },
      child: ListView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, padding: const EdgeInsets.fromLTRB(18, 28, 18, 40), children: [for (var i = 0; i < kids.length; i++) FadeSlideIn(index: i, child: kids[i])]),
    );
  }
}
