import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'product_detail.dart';
import 'screens5.dart' show ShopScreen;
import 'widgets.dart';

SupabaseClient get _db => Supabase.instance.client;

List<Map<String, dynamic>> _maps(Object? v) => v is List ? v.map((e) => Map<String, dynamic>.from(e as Map)).toList() : <Map<String, dynamic>>[];

const _bgColors = <String, Color>{
  '#0F3D2E': Color(0xFF0F3D2E),
  '#B91C1C': Color(0xFFB91C1C),
  '#1D4ED8': Color(0xFF1D4ED8),
  '#7B3FE4': Color(0xFF7B3FE4),
  '#B45309': Color(0xFFB45309),
  '#111827': Color(0xFF111827),
};

Color _bg(String? hex) => _bgColors[hex] ?? const Color(0xFF0F3D2E);

/// Rangée de « status » en haut de l'accueil : boutiques (officielle et professionnelles au forfait payé) ayant un status actif.
class StatusBar extends StatefulWidget {
  const StatusBar({super.key});
  @override
  State<StatusBar> createState() => _StatusBarState();
}

class _StatusBarState extends State<StatusBar> {
  late Future<List<Map<String, dynamic>>> f = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    try {
      return _maps(await _db.rpc('list_status_shops_v94'));
    } catch (_) {
      return [];
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
        future: f,
        builder: (_, s) {
          final l = s.data ?? const <Map<String, dynamic>>[];
          if (l.isEmpty) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: l.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (_, i) {
                  final x = l[i];
                  final logo = x['logo_url'] as String?;
                  final off = x['is_official'] == true;
                  return GestureDetector(
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => StatusViewer(shopId: '${x['shop_id']}', shopName: '${x['name']}', logo: logo))),
                    child: SizedBox(
                      width: 70,
                      child: Column(children: [
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: off ? const [Color(0xFF1B7F4C), Color(0xFF7BE0A5)] : const [Color(0xFF1565C0), Color(0xFF7B3FE4)])),
                          child: CircleAvatar(radius: 28, backgroundColor: C.mint, backgroundImage: (logo != null && logo.isNotEmpty) ? NetworkImage(logo) : null, child: (logo == null || logo.isEmpty) ? Icon(Icons.storefront, color: C.green) : null),
                        ),
                        const SizedBox(height: 4),
                        Text('${x['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: C.ink)),
                      ]),
                    ),
                  );
                },
              ),
            ),
          );
        },
      );
}

/// Visionneuse plein écran : défilement automatique, appui à droite / à gauche pour avancer / reculer.
class StatusViewer extends StatefulWidget {
  final String shopId, shopName;
  final String? logo;
  const StatusViewer({super.key, required this.shopId, required this.shopName, this.logo});
  @override
  State<StatusViewer> createState() => _StatusViewerState();
}

class _StatusViewerState extends State<StatusViewer> {
  List<Map<String, dynamic>> items = [];
  int idx = 0;
  bool loading = true;
  Timer? t;
  double progress = 0;
  bool holding = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    t?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    try {
      items = _maps(await _db.rpc('shop_statuses_v94', params: {'p_shop': widget.shopId}));
    } catch (_) {}
    if (!mounted) return;
    setState(() => loading = false);
    if (items.isEmpty) {
      Navigator.of(context).maybePop();
      return;
    }
    startTimer();
  }

  void startTimer() {
    t?.cancel();
    progress = 0;
    t = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (holding || !mounted) return;
      setState(() => progress += 0.05 / 6);
      if (progress >= 1) next();
    });
  }

  void next() {
    if (idx + 1 >= items.length) {
      t?.cancel();
      Navigator.of(context).maybePop();
    } else {
      setState(() => idx++);
      startTimer();
    }
  }

  void prev() {
    if (idx > 0) setState(() => idx--);
    startTimer();
  }

  Future<void> openProduct(String id) async {
    holding = true;
    try {
      final r = await Repo.productsByIds([id]);
      if (r.isNotEmpty && mounted) await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProductDetailScreen(r.first)));
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    holding = false;
  }

  Future<void> reshare(Map<String, dynamic> s) async {
    holding = true;
    try {
      final shops = (await Repo.myShops()).where((x) => x['kind'] != 'personal' && x['status'] == 'active').toList();
      if (shops.isEmpty) {
        if (mounted) toast(context, 'Seules les boutiques professionnelles au forfait payé peuvent repartager un status.');
      } else {
        String? target = shops.length == 1 ? '${shops.first['id']}' : null;
        if (target == null && mounted) {
          target = await showModalBottomSheet<String>(context: context, builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final x in shops) ListTile(title: Text('${x['name']}'), onTap: () => Navigator.pop(c, '${x['id']}'))])));
        }
        if (target != null) {
          await _db.rpc('reshare_status_v94', params: {'p_status': s['id'], 'p_shop': target});
          if (mounted) toast(context, 'Status repartagé dans votre boutique pour 24 h.');
        }
      }
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    holding = false;
  }

  @override
  Widget build(BuildContext context) {
    if (loading || items.isEmpty) return const Scaffold(backgroundColor: Colors.black, body: Center(child: CircularProgressIndicator()));
    final s = items[idx];
    final isPhoto = s['kind'] == 'photo';
    final link = s['link_url'] as String?;
    final product = s['product_id'] as String?;
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapUp: (d) => d.localPosition.dx < MediaQuery.of(context).size.width / 3 ? prev() : next(),
        onLongPressStart: (_) => holding = true,
        onLongPressEnd: (_) => holding = false,
        child: Stack(fit: StackFit.expand, children: [
          if (isPhoto) Image.network('${s['media_url']}', fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image, color: Colors.white54, size: 60))) else Container(color: _bg(s['bg_color'] as String?)),
          if (!isPhoto || (s['body'] ?? '').toString().isNotEmpty)
            Align(
              alignment: isPhoto ? Alignment.bottomCenter : Alignment.center,
              child: Container(
                margin: EdgeInsets.fromLTRB(22, 0, 22, isPhoto ? 150 : 0),
                padding: isPhoto ? const EdgeInsets.all(12) : EdgeInsets.zero,
                decoration: isPhoto ? BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)) : null,
                child: Text('${s['body'] ?? ''}', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: isPhoto ? 18 : 28, fontWeight: FontWeight.w800)),
              ),
            ),
          SafeArea(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                child: Row(children: [
                  for (var i = 0; i < items.length; i++) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: LinearProgressIndicator(value: i < idx ? 1 : (i == idx ? progress.clamp(0, 1) : 0), minHeight: 3, color: Colors.white, backgroundColor: Colors.white30))),
                ]),
              ),
              ListTile(
                leading: CircleAvatar(backgroundColor: C.mint, backgroundImage: (widget.logo != null && widget.logo!.isNotEmpty) ? NetworkImage(widget.logo!) : null, child: (widget.logo == null || widget.logo!.isEmpty) ? Icon(Icons.storefront, color: C.green) : null),
                title: Text(widget.shopName, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                subtitle: s['source_shop_name'] != null ? Text('Repartagé de ${s['source_shop_name']}', style: const TextStyle(color: Colors.white70)) : null,
                trailing: IconButton(onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.close, color: Colors.white)),
              ),
            ]),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                  if (product != null) FilledButton.icon(onPressed: () => openProduct(product), icon: const Icon(Icons.shopping_bag_outlined), label: const Text('Voir le produit')),
                  if (link != null && link.isNotEmpty) FilledButton.tonalIcon(onPressed: () => launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication), icon: const Icon(Icons.link), label: const Text('Ouvrir le lien')),
                  OutlinedButton.icon(style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white54)), onPressed: () { holding = true; Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ShopScreen(widget.shopId))).then((_) => holding = false); }, icon: const Icon(Icons.storefront_outlined), label: const Text('Voir la boutique')),
                  if (s['allow_reshare'] == true) OutlinedButton.icon(style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white54)), onPressed: () => reshare(s), icon: const Icon(Icons.repeat), label: const Text('Repartager')),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Espace vendeur : publier et gérer les status d'une boutique (officielle ou professionnelle au forfait payé).
class StatusComposerScreen extends StatefulWidget {
  final Map<String, dynamic> shop;
  const StatusComposerScreen({super.key, required this.shop});
  @override
  State<StatusComposerScreen> createState() => _StatusComposerState();
}

class _StatusComposerState extends State<StatusComposerScreen> {
  final text = TextEditingController(), link = TextEditingController();
  Uint8List? photo;
  String? photoExt;
  String bg = '#0F3D2E';
  String? productId;
  bool reshare = false, busy = false;
  late Future<List<Map<String, dynamic>>> mine = _loadMine();
  late Future<List<Map<String, dynamic>>> products = Repo.shopProducts('${widget.shop['id']}');

  Future<List<Map<String, dynamic>>> _loadMine() async => _maps(await _db.rpc('my_shop_statuses_v94', params: {'p_shop': widget.shop['id']}));

  Future<void> pick(ImageSource src) async {
    try {
      final x = await ImagePicker().pickImage(source: src, imageQuality: 85, maxWidth: 1600);
      if (x == null) return;
      final b = await x.readAsBytes();
      setState(() {
        photo = b;
        photoExt = x.name.contains('.') ? x.name.split('.').last.toLowerCase() : 'jpg';
      });
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  Future<void> publish() async {
    if (photo == null && text.text.trim().isEmpty) return toast(context, 'Ajoutez une photo ou un texte.');
    setState(() => busy = true);
    try {
      String? url;
      if (photo != null) {
        final ext = ['jpg', 'jpeg', 'png', 'webp'].contains(photoExt) ? photoExt! : 'jpg';
        url = await Repo.uploadImage(photo!, ext, ext == 'png' ? 'image/png' : (ext == 'webp' ? 'image/webp' : 'image/jpeg'));
      }
      await _db.rpc('post_shop_status_v94', params: {
        'p_shop': widget.shop['id'],
        'p_kind': photo != null ? 'photo' : 'text',
        'p_body': text.text.trim(),
        'p_bg': bg,
        'p_media': url,
        'p_link': link.text.trim().isEmpty ? null : link.text.trim(),
        'p_product': productId,
        'p_allow_reshare': reshare,
      });
      if (mounted) {
        toast(context, 'Status publié pour 24 heures.');
        setState(() {
          photo = null;
          text.clear();
          link.clear();
          productId = null;
          mine = _loadMine();
        });
      }
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Mes status', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink))),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Un status reste visible 24 heures sur l’accueil et sur le profil de votre boutique. Photo, texte avec émojis, lien ou produit à mettre en avant.', style: TextStyle(color: C.muted, fontSize: 12)),
          const SizedBox(height: 10),
          Container(
            height: 220,
            decoration: BoxDecoration(color: _bg(bg), borderRadius: BorderRadius.circular(18), image: photo == null ? null : DecorationImage(image: MemoryImage(photo!), fit: BoxFit.cover)),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(16),
            child: Text(text.text.isEmpty ? 'Votre texte ici ✨' : text.text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            OutlinedButton.icon(onPressed: () => pick(ImageSource.camera), icon: const Icon(Icons.photo_camera_outlined), label: const Text('Appareil photo')),
            OutlinedButton.icon(onPressed: () => pick(ImageSource.gallery), icon: const Icon(Icons.photo_library_outlined), label: const Text('Galerie')),
            if (photo != null) TextButton(onPressed: () => setState(() => photo = null), child: const Text('Retirer la photo')),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [for (final e in _bgColors.entries) GestureDetector(onTap: () => setState(() => bg = e.key), child: Container(width: 34, height: 34, decoration: BoxDecoration(color: e.value, shape: BoxShape.circle, border: Border.all(color: bg == e.key ? Colors.white : Colors.transparent, width: 3), boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3)])))]),
          TextField(controller: text, maxLength: 300, minLines: 1, maxLines: 4, onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Texte (émojis acceptés)')),
          TextField(controller: link, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Lien (https://…) — facultatif')),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: products,
            builder: (_, s) {
              final l = (s.data ?? []).where((p) => p['status'] == 'published').toList();
              if (l.isEmpty) return const SizedBox.shrink();
              return DropdownButtonFormField<String?>(
                value: productId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Produit à mettre en avant (facultatif)'),
                items: [const DropdownMenuItem<String?>(value: null, child: Text('Aucun')), for (final p in l) DropdownMenuItem<String?>(value: '${p['id']}', child: Text('${p['name']}', overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => productId = v),
              );
            },
          ),
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Autoriser le repartage'), subtitle: const Text('Les autres boutiques pro pourront republier ce status chez elles.'), value: reshare, onChanged: (v) => setState(() => reshare = v)),
          SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: busy ? null : publish, icon: const Icon(Icons.send), label: Text(busy ? 'Publication…' : 'Publier le status'))),
          const SizedBox(height: 20),
          Text('Status actifs', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: C.ink)),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: mine,
            builder: (_, s) {
              final l = s.data ?? [];
              if (l.isEmpty) return Padding(padding: const EdgeInsets.only(top: 8), child: Text('Aucun status actif.', style: TextStyle(color: C.muted)));
              return Column(children: [
                for (final x in l)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: x['media_url'] != null ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network('${x['media_url']}', width: 48, height: 48, fit: BoxFit.cover)) : const Icon(Icons.text_fields),
                    title: Text((x['body'] ?? 'Photo').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('Expire : ${'${x['expires_at']}'.substring(0, 16).replaceFirst('T', ' ')}${x['source_shop_name'] != null ? ' · repartagé' : ''}'),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                      onPressed: () async {
                        try {
                          await _db.rpc('delete_shop_status_v94', params: {'p_id': x['id']});
                          if (mounted) setState(() => mine = _loadMine());
                        } catch (e) {
                          if (mounted) toast(context, Repo.err(e));
                        }
                      },
                    ),
                  ),
              ]);
            },
          ),
        ]),
      );
}
