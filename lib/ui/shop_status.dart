import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../site.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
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

/// Calque déplaçable posé sur un status : texte ou sticker (position en fractions, taille pour un écran de 360 px).
class _Ov {
  String kind; // 'text' | 'sticker'
  String v;
  double x, y, s;
  String c;
  _Ov(this.kind, this.v, {this.x = 0.5, this.y = 0.5, this.s = 28, this.c = '#FFFFFF'});
  Map<String, dynamic> toJson() => {'t': kind, 'v': v, 'x': double.parse(x.toStringAsFixed(4)), 'y': double.parse(y.toStringAsFixed(4)), 's': double.parse(s.toStringAsFixed(1)), 'c': c};
  factory _Ov.fromJson(Map<String, dynamic> j) => _Ov('${j['t'] ?? 'text'}', '${j['v'] ?? ''}', x: (j['x'] as num?)?.toDouble() ?? 0.5, y: (j['y'] as num?)?.toDouble() ?? 0.5, s: (j['s'] as num?)?.toDouble() ?? 28, c: '${j['c'] ?? '#FFFFFF'}');
}

Color _hex(String h) {
  final v = int.tryParse(h.replaceFirst('#', ''), radix: 16) ?? 0xFFFFFF;
  return Color(0xFF000000 | v);
}

const _textColors = ['#FFFFFF', '#FFE082', '#FF8A80', '#80D8FF', '#B9F6CA', '#111827'];

class _OverlayLayer extends StatelessWidget {
  final List<_Ov> items;
  final _Ov? selected;
  final void Function(_Ov)? onTap;
  final void Function()? onChanged;
  const _OverlayLayer(this.items, {this.selected, this.onTap, this.onChanged});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, box) {
        final w = box.maxWidth, h = box.maxHeight;
        return Stack(clipBehavior: Clip.none, children: [
          for (final o in items)
            Positioned(
              left: o.x * w,
              top: o.y * h,
              child: FractionalTranslation(
                translation: const Offset(-0.5, -0.5),
                child: GestureDetector(
                  onTap: onTap == null ? null : () => onTap!(o),
                  onScaleStart: onChanged == null ? null : (_) => onTap?.call(o),
                  onScaleUpdate: onChanged == null
                      ? null
                      : (d) {
                          o.x = (o.x + d.focalPointDelta.dx / w).clamp(0.02, 0.98);
                          o.y = (o.y + d.focalPointDelta.dy / h).clamp(0.02, 0.98);
                          if (d.scale != 1.0) o.s = (o.s * (1 + (d.scale - 1) * 0.06)).clamp(12, 120);
                          onChanged!();
                        },
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: (selected == o) ? BoxDecoration(border: Border.all(color: Colors.white, width: 1.5), borderRadius: BorderRadius.circular(8)) : null,
                    child: Text(o.v, textAlign: TextAlign.center, style: TextStyle(fontSize: o.s * (w / 360), fontWeight: FontWeight.w800, color: o.kind == 'sticker' ? Colors.white : _hex(o.c), shadows: const [Shadow(color: Colors.black54, blurRadius: 6)])),
                  ),
                ),
              ),
            ),
        ]);
      });
}

/// Téléverse une photo ou une vidéo de status dans le stockage public « shop-status » (dossier de l'utilisateur).
Future<String> _uploadStatusMedia(Uint8List bytes, String ext, String mime) async {
  final u = Supabase.instance.client.auth.currentUser;
  if (u == null) throw 'Connectez-vous pour publier.';
  final path = '${u.id}/${DateTime.now().microsecondsSinceEpoch}.$ext';
  await _db.storage.from('shop-status').uploadBinary(path, bytes, fileOptions: FileOptions(contentType: mime, upsert: false));
  return _db.storage.from('shop-status').getPublicUrl(path);
}

/// Rangée de status (Marketplace) : uniquement les boutiques / Bazars que l'utilisateur suit, et les siens.
class StatusBar extends StatefulWidget {
  const StatusBar({super.key});
  @override
  State<StatusBar> createState() => _StatusBarState();
}

class _StatusBarState extends State<StatusBar> {
  late Future<List<Map<String, dynamic>>> f = _load();
  List<Map<String, dynamic>> myPro = [];

  Future<List<Map<String, dynamic>>> _load() async {
    if (currentUser() == null) return [];
    try {
      final mine = await Repo.myShops();
      final now = DateTime.now();
      myPro = mine.where((x) {
        if (x['status'] != 'active') return false;
        if (x['is_official'] == true) return true;
        final u = DateTime.tryParse('${x['plan_paid_until'] ?? ''}');
        return x['kind'] == 'pro' && u != null && u.isAfter(now);
      }).toList();
    } catch (_) {}
    try {
      return _maps(await _db.rpc('list_status_shops_v94'));
    } catch (_) {
      return [];
    }
  }

  Future<void> addStatus() async {
    if (myPro.isEmpty) return;
    Map<String, dynamic>? shop = myPro.length == 1 ? myPro.first : null;
    if (shop == null) {
      final id = await showModalBottomSheet<String>(context: context, builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final x in myPro) ListTile(title: Text('${x['name']}'), onTap: () => Navigator.pop(c, '${x['id']}'))])));
      if (id == null) return;
      shop = myPro.firstWhere((x) => '${x['id']}' == id);
    }
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StatusComposerScreen(shop: shop!)));
    if (mounted) setState(() => f = _load());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Map<String, dynamic>>>(
        future: f,
        builder: (_, s) {
          final l = s.data ?? const <Map<String, dynamic>>[];
          final canAdd = myPro.isNotEmpty;
          if (l.isEmpty && !canAdd) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Status', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink)),
              const SizedBox(height: 8),
              SizedBox(
                height: 96,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: l.length + (canAdd ? 1 : 0),
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (_, i) {
                    if (canAdd && i == 0) {
                      return GestureDetector(
                        onTap: addStatus,
                        child: SizedBox(
                          width: 70,
                          child: Column(children: [
                            Container(width: 64, height: 64, decoration: BoxDecoration(shape: BoxShape.circle, color: C.mint, border: Border.all(color: C.green, width: 2)), child: Icon(Icons.add, color: C.green, size: 30)),
                            const SizedBox(height: 4),
                            Text('Ajouter', maxLines: 1, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: C.green)),
                          ]),
                        ),
                      );
                    }
                    final x = l[i - (canAdd ? 1 : 0)];
                    final logo = x['logo_url'] as String?;
                    final kind = x['kind'] == 'personal' ? const [Color(0xFF7B3FE4), Color(0xFFEC4899)] : (x['is_official'] == true ? const [Color(0xFF1B7F4C), Color(0xFF7BE0A5)] : const [Color(0xFF1565C0), Color(0xFF38BDF8)]);
                    return GestureDetector(
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => StatusViewer(shopId: '${x['shop_id']}', shopName: '${x['name']}', logo: logo))),
                      child: SizedBox(
                        width: 70,
                        child: Column(children: [
                          Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: kind)),
                            child: CircleAvatar(radius: 28, backgroundColor: C.mint, backgroundImage: (logo != null && logo.isNotEmpty) ? NetworkImage(logo) : null, child: (logo == null || logo.isEmpty) ? Icon(Icons.storefront, color: C.green) : null),
                          ),
                          const SizedBox(height: 4),
                          Text(x['mine'] == true ? 'Mes status' : '${x['name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: C.ink)),
                        ]),
                      ),
                    );
                  },
                ),
              ),
            ]),
          );
        },
      );
}

/// Bouton sur la page d'une boutique : voir ses status (abonnés et propriétaire seulement).
class ShopStatusButton extends StatelessWidget {
  final String shopId, shopName;
  final String? logo;
  final bool follower;
  const ShopStatusButton({super.key, required this.shopId, required this.shopName, this.logo, required this.follower});

  @override
  Widget build(BuildContext context) {
    if (currentUser() == null) return const SizedBox.shrink();
    return FutureBuilder<dynamic>(
      future: _db.rpc('shop_statuses_v94', params: {'p_shop': shopId}).then<dynamic>((v) => v, onError: (_) => <dynamic>[]),
      builder: (_, s) {
        final n = (s.data is List) ? (s.data as List).length : 0;
        if (n > 0) {
          return Padding(
            padding: const EdgeInsets.only(top: 10),
            child: FilledButton.tonalIcon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => StatusViewer(shopId: shopId, shopName: shopName, logo: logo))),
              icon: const Icon(Icons.auto_awesome),
              label: Text('Voir les status ($n)'),
            ),
          );
        }
        if (!follower) return Padding(padding: const EdgeInsets.only(top: 8), child: Text('Les status de cette boutique sont réservés à ses abonnés.', style: TextStyle(color: C.muted, fontSize: 12)));
        return const SizedBox.shrink();
      },
    );
  }
}

/// Visionneuse plein écran : photo, texte ou vidéo ; likes, réponses, repartage ; défilement automatique.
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
  VideoPlayerController? vc;
  final reply = TextEditingController();

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    t?.cancel();
    vc?.dispose();
    reply.dispose();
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
    await startCurrent();
  }

  Future<void> startCurrent() async {
    t?.cancel();
    await vc?.dispose();
    vc = null;
    progress = 0;
    final s = items[idx];
    int ms = 6000;
    if (s['kind'] == 'video') {
      try {
        final c = VideoPlayerController.networkUrl(Uri.parse('${s['media_url']}'));
        await c.initialize();
        await c.setLooping(false);
        await c.play();
        vc = c;
        ms = c.value.duration.inMilliseconds.clamp(3000, 35000);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {});
    try {
      _db.rpc('view_status_v96', params: {'p_status': s['id']}).then((_) {}, onError: (_) {});
    } catch (_) {}
    t = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (holding || !mounted) return;
      setState(() => progress += 50 / ms);
      if (progress >= 1) next();
    });
  }

  void next() {
    if (idx + 1 >= items.length) {
      t?.cancel();
      Navigator.of(context).maybePop();
    } else {
      idx++;
      startCurrent();
    }
  }

  void prev() {
    if (idx > 0) idx--;
    startCurrent();
  }

  Future<void> openProduct(String id) async {
    holding = true;
    vc?.pause();
    try {
      final r = await Repo.productsByIds([id]);
      if (r.isNotEmpty && mounted) await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProductDetailScreen(r.first)));
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    vc?.play();
    holding = false;
  }

  Future<void> react(Map<String, dynamic> s, String emoji) async {
    try {
      final r = await _db.rpc('react_status_v96', params: {'p_status': s['id'], 'p_emoji': emoji}) as String?;
      final before = s['my_reaction'] as String?;
      setState(() {
        s['my_reaction'] = r;
        final n = (s['likes'] as num?)?.toInt() ?? 0;
        s['likes'] = before == null && r != null ? n + 1 : (before != null && r == null ? n - 1 : n);
      });
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  List<_Ov> ovsOf(Map<String, dynamic> s) => ((s['overlays'] as List?) ?? const []).map((e) => _Ov.fromJson(Map<String, dynamic>.from(e as Map))).toList();

  Future<void> viewersSheet(Map<String, dynamic> s) async {
    holding = true;
    vc?.pause();
    try {
      final l = _maps(await _db.rpc('status_viewers_v96', params: {'p_status': s['id']}));
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        builder: (c) => SafeArea(
          child: l.isEmpty
              ? const Padding(padding: EdgeInsets.all(24), child: Text('Personne n’a encore vu ce status.'))
              : ListView(shrinkWrap: true, padding: const EdgeInsets.all(14), children: [
                  Text('${l.length} personne(s) ont vu ce status', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                  for (final v in l) ListTile(dense: true, leading: const Icon(Icons.visibility_outlined), title: Text('${v['name']}', style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${v['viewed_at']}'.substring(0, 16).replaceFirst('T', ' ')), trailing: Text(v['emoji'] == null ? '' : '${v['emoji']}', style: const TextStyle(fontSize: 22))),
                ]),
        ),
      );
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    vc?.play();
    holding = false;
  }

  Future<void> repliesSheet(Map<String, dynamic> s) async {
    holding = true;
    try {
      final l = _maps(await _db.rpc('status_replies_v95', params: {'p_status': s['id']}));
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        builder: (c) => SafeArea(child: l.isEmpty ? const Padding(padding: EdgeInsets.all(24), child: Text('Aucune réponse pour le moment.')) : ListView(shrinkWrap: true, padding: const EdgeInsets.all(14), children: [for (final r in l) ListTile(dense: true, leading: const Icon(Icons.chat_bubble_outline), title: Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text('${r['body']}'))])),
      );
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    holding = false;
  }

  Future<void> sendReply(Map<String, dynamic> s) async {
    final text = reply.text.trim();
    if (text.isEmpty) return;
    try {
      await _db.rpc('reply_status_v95', params: {'p_status': s['id'], 'p_body': text});
      reply.clear();
      FocusScope.of(context).unfocus();
      holding = false;
      if (mounted) toast(context, 'Réponse envoyée au vendeur.');
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  Future<void> reshare(Map<String, dynamic> s) async {
    holding = true;
    try {
      final shops = (await Repo.myShops()).where((x) => x['status'] == 'active' && x['kind'] != 'personal').toList();
      if (shops.isEmpty) {
        // Utilisateur sans boutique professionnelle : il ne peut pas publier de status, mais il peut partager celui-ci.
        await Clipboard.setData(ClipboardData(text: 'Découvrez le status de ${widget.shopName} sur HAITIKET : ${siteBase()}'));
        if (mounted) toast(context, 'Texte copié : collez-le dans une conversation ou un réseau social.');
      } else {
        String? target = shops.length == 1 ? '${shops.first['id']}' : null;
        if (target == null && mounted) {
          target = await showModalBottomSheet<String>(context: context, builder: (c) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final x in shops) ListTile(title: Text('${x['name']}'), onTap: () => Navigator.pop(c, '${x['id']}'))])));
        }
        if (target != null) {
          await _db.rpc('reshare_status_v94', params: {'p_status': s['id'], 'p_shop': target});
          if (mounted) toast(context, 'Status repartagé pour 24 h.');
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
    final kind = '${s['kind']}';
    final link = s['link_url'] as String?;
    final product = s['product_id'] as String?;
    final mine = s['mine'] == true;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: GestureDetector(
        onTapUp: (d) {
          if (FocusScope.of(context).hasFocus) {
            FocusScope.of(context).unfocus();
            holding = false;
            return;
          }
          d.localPosition.dx < MediaQuery.of(context).size.width / 3 ? prev() : next();
        },
        onLongPressStart: (_) {
          holding = true;
          vc?.pause();
        },
        onLongPressEnd: (_) {
          holding = false;
          vc?.play();
        },
        child: Stack(fit: StackFit.expand, children: [
          if (kind == 'photo') Image.network('${s['media_url']}', fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image, color: Colors.white54, size: 60)))
          else if (kind == 'video') (vc != null && vc!.value.isInitialized ? Center(child: AspectRatio(aspectRatio: vc!.value.aspectRatio, child: VideoPlayer(vc!))) : const Center(child: CircularProgressIndicator()))
          else Container(color: _bg(s['bg_color'] as String?)),
          if (ovsOf(s).isNotEmpty) Positioned.fill(child: IgnorePointer(child: _OverlayLayer(ovsOf(s)))),
          if (ovsOf(s).isEmpty && (kind == 'text' || (s['body'] ?? '').toString().isNotEmpty))
            Align(
              alignment: kind == 'text' ? Alignment.center : Alignment.bottomCenter,
              child: Container(
                margin: EdgeInsets.fromLTRB(22, 0, 22, kind == 'text' ? 0 : 170),
                padding: kind == 'text' ? EdgeInsets.zero : const EdgeInsets.all(12),
                decoration: kind == 'text' ? null : BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)),
                child: Text('${s['body'] ?? ''}', textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: kind == 'text' ? 28 : 18, fontWeight: FontWeight.w800)),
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
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Wrap(spacing: 8, runSpacing: 6, alignment: WrapAlignment.center, children: [
                    if (product != null) FilledButton.icon(onPressed: () => openProduct(product), icon: const Icon(Icons.shopping_bag_outlined), label: const Text('Voir le produit')),
                    if (link != null && link.isNotEmpty) FilledButton.tonalIcon(onPressed: () => launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication), icon: const Icon(Icons.link), label: const Text('Ouvrir le lien')),
                    OutlinedButton.icon(style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white54)), onPressed: () { holding = true; Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ShopScreen(widget.shopId))).then((_) => holding = false); }, icon: const Icon(Icons.storefront_outlined), label: const Text('Voir la page')),
                    if (s['allow_reshare'] == true && !mine) OutlinedButton.icon(style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white54)), onPressed: () => reshare(s), icon: const Icon(Icons.repeat), label: const Text('Repartager')),
                  ]),
                  const SizedBox(height: 8),
                  if (mine)
                    Wrap(spacing: 6, children: [
                      TextButton.icon(onPressed: () => viewersSheet(s), icon: const Icon(Icons.visibility, color: Colors.white), label: Text('${s['views'] ?? 0} vues', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                      TextButton.icon(onPressed: () => viewersSheet(s), icon: const Icon(Icons.favorite, color: Colors.redAccent), label: Text('${s['likes'] ?? 0}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                      TextButton.icon(onPressed: () => repliesSheet(s), icon: const Icon(Icons.chat_bubble, color: Colors.white), label: Text('${s['replies'] ?? 0}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                    ])
                  else
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      for (final e in const ['❤️', '😂', '😮', '😢', '🙏', '🔥'])
                        GestureDetector(
                          onTap: () => react(s, e),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(shape: BoxShape.circle, color: s['my_reaction'] == e ? Colors.white24 : Colors.transparent),
                            child: Text(e, style: const TextStyle(fontSize: 26)),
                          ),
                        ),
                    ]),
                  const SizedBox(height: 6),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: reply,
                        style: const TextStyle(color: Colors.white),
                        onTap: () => holding = true,
                        onSubmitted: (_) => sendReply(s),
                        decoration: InputDecoration(hintText: mine ? 'Ceci est votre status' : 'Répondre au vendeur…', hintStyle: const TextStyle(color: Colors.white60), enabled: !mine, filled: true, fillColor: Colors.white12, border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none), contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8)),
                      ),
                    ),
                    IconButton(onPressed: mine ? null : () => sendReply(s), icon: const Icon(Icons.send, color: Colors.white)),
                  ]),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Draft {
  Uint8List? bytes;
  String ext;
  bool video;
  String bg;
  String caption = '';
  final List<_Ov> ovs = [];
  _Draft({this.bytes, this.ext = 'jpg', this.video = false, this.bg = '#0F3D2E'});
}

/// Espace vendeur (boutiques professionnelles) : plusieurs photos / vidéos à la fois, texte et stickers déplaçables,
/// légende, lien, produit, repartage autorisé ; liste des status actifs avec vues, réactions et réponses.
class StatusComposerScreen extends StatefulWidget {
  final Map<String, dynamic> shop;
  const StatusComposerScreen({super.key, required this.shop});
  @override
  State<StatusComposerScreen> createState() => _StatusComposerState();
}

class _StatusComposerState extends State<StatusComposerScreen> {
  final drafts = <_Draft>[];
  int cur = 0;
  _Ov? selected;
  final link = TextEditingController(), caption = TextEditingController();
  String? productId;
  bool reshare = false, busy = false;
  late Future<List<Map<String, dynamic>>> mine = _loadMine();
  late Future<List<Map<String, dynamic>>> products = Repo.shopProducts('${widget.shop['id']}');

  static const _stickers = ['🔥', '❤️', '😍', '🎉', '✨', '🛍️', '💯', '🆕', '⭐', '🚚', '💸', '👍', '🙏', '😎', '🏷️', '📦', '🇭🇹', '🐼'];

  Future<List<Map<String, dynamic>>> _loadMine() async => _maps(await _db.rpc('my_shop_statuses_v94', params: {'p_shop': widget.shop['id']}));

  _Draft? get d => drafts.isEmpty ? null : drafts[cur.clamp(0, drafts.length - 1)];

  Future<void> pickMany() async {
    try {
      final xs = await ImagePicker().pickMultipleMedia(maxWidth: 1600, imageQuality: 85, limit: 10);
      if (xs.isEmpty) return;
      for (final x in xs) {
        final name = x.name.toLowerCase();
        final ext = name.contains('.') ? name.split('.').last : 'jpg';
        final isVid = ['mp4', 'mov', 'webm', 'm4v', '3gp'].contains(ext) || (x.mimeType ?? '').startsWith('video');
        final b = await x.readAsBytes();
        if (isVid && b.length > 30 * 1024 * 1024) {
          if (mounted) toast(context, 'Vidéo ignorée : 30 Mo maximum (${x.name}).');
          continue;
        }
        drafts.add(_Draft(bytes: b, ext: ext, video: isVid));
      }
      setState(() => cur = drafts.length - 1);
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  Future<void> shoot(bool video) async {
    try {
      final x = video ? await ImagePicker().pickVideo(source: ImageSource.camera, maxDuration: const Duration(seconds: 30)) : await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 1600);
      if (x == null) return;
      final b = await x.readAsBytes();
      final name = x.name.toLowerCase();
      drafts.add(_Draft(bytes: b, ext: name.contains('.') ? name.split('.').last : (video ? 'mp4' : 'jpg'), video: video));
      setState(() => cur = drafts.length - 1);
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  void addTextDraft() {
    final nd = _Draft(bg: _bgColors.keys.elementAt(drafts.length % _bgColors.length));
    nd.ovs.add(_Ov('text', 'Votre texte ✨', s: 32));
    setState(() {
      drafts.add(nd);
      cur = drafts.length - 1;
      selected = nd.ovs.first;
    });
  }

  Future<void> addText() async {
    if (d == null) return;
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('Ajouter un texte'),
        content: TextField(controller: c, autofocus: true, maxLength: 120, minLines: 1, maxLines: 4, decoration: const InputDecoration(hintText: 'Votre texte (émojis acceptés)')),
        actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('Ajouter'))],
      ),
    );
    if (ok != true || c.text.trim().isEmpty) return;
    final o = _Ov('text', c.text.trim(), s: 30);
    setState(() {
      d!.ovs.add(o);
      selected = o;
    });
  }

  Future<void> addSticker() async {
    if (d == null) return;
    final e = await showModalBottomSheet<String>(context: context, builder: (c) => SafeArea(child: Padding(padding: const EdgeInsets.all(14), child: Wrap(spacing: 10, runSpacing: 10, children: [for (final x in _stickers) InkWell(onTap: () => Navigator.pop(c, x), child: Padding(padding: const EdgeInsets.all(6), child: Text(x, style: const TextStyle(fontSize: 36))))]))));
    if (e == null) return;
    final o = _Ov('sticker', e, s: 56);
    setState(() {
      d!.ovs.add(o);
      selected = o;
    });
  }

  Future<void> editSelectedText() async {
    final o = selected;
    if (o == null || o.kind != 'text') return;
    final c = TextEditingController(text: o.v);
    final ok = await showDialog<bool>(context: context, builder: (x) => AlertDialog(title: const Text('Modifier le texte'), content: TextField(controller: c, autofocus: true, maxLength: 120, minLines: 1, maxLines: 4), actions: [TextButton(onPressed: () => Navigator.pop(x, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(x, true), child: const Text('OK'))]));
    if (ok == true && c.text.trim().isNotEmpty) setState(() => o.v = c.text.trim());
  }

  Future<void> publish() async {
    if (drafts.isEmpty) return toast(context, 'Ajoutez au moins une photo, une vidéo ou un texte.');
    setState(() => busy = true);
    var done = 0;
    try {
      for (final dr in drafts) {
        String? url;
        var kind = 'text';
        if (dr.bytes != null) {
          var ext = dr.ext.toLowerCase();
          if (dr.video) {
            if (!['mp4', 'webm', 'mov'].contains(ext)) ext = 'mp4';
            url = await _uploadStatusMedia(dr.bytes!, ext, ext == 'webm' ? 'video/webm' : (ext == 'mov' ? 'video/quicktime' : 'video/mp4'));
            kind = 'video';
          } else {
            if (!['jpg', 'jpeg', 'png', 'webp'].contains(ext)) ext = 'jpg';
            url = await _uploadStatusMedia(dr.bytes!, ext, ext == 'png' ? 'image/png' : (ext == 'webp' ? 'image/webp' : 'image/jpeg'));
            kind = 'photo';
          }
        }
        final textOv = dr.ovs.where((o) => o.kind == 'text').map((o) => o.v).join(' · ');
        final body = dr.caption.trim().isNotEmpty ? dr.caption.trim() : (kind == 'text' ? textOv : '');
        await _db.rpc('post_shop_status_v96', params: {
          'p_shop': widget.shop['id'],
          'p_kind': kind,
          'p_body': body,
          'p_bg': dr.bg,
          'p_media': url,
          'p_link': link.text.trim().isEmpty ? null : link.text.trim(),
          'p_product': productId,
          'p_allow_reshare': reshare,
          'p_overlays': dr.ovs.map((o) => o.toJson()).toList(),
        });
        done++;
      }
      if (mounted) {
        toast(context, '$done status publié(s) pour 24 heures (visibles par vos abonnés).');
        setState(() {
          drafts.clear();
          cur = 0;
          selected = null;
          link.clear();
          productId = null;
          mine = _loadMine();
        });
      }
    } catch (e) {
      if (mounted) {
        toast(context, '${done > 0 ? '$done publié(s), puis erreur : ' : ''}${Repo.err(e)}');
        setState(() => mine = _loadMine());
      }
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> details(Map<String, dynamic> x) async {
    try {
      final views = _maps(await _db.rpc('status_viewers_v96', params: {'p_status': x['id']}));
      final replies = _maps(await _db.rpc('status_replies_v95', params: {'p_status': x['id']}));
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (c) => DefaultTabController(
          length: 2,
          child: SafeArea(
            child: SizedBox(
              height: 420,
              child: Column(children: [
                TabBar(tabs: [Tab(text: '👁 Vues (${views.length})'), Tab(text: '💬 Réponses (${replies.length})')]),
                Expanded(
                  child: TabBarView(children: [
                    views.isEmpty ? const Center(child: Text('Personne n’a encore vu ce status.')) : ListView(children: [for (final v in views) ListTile(dense: true, leading: const Icon(Icons.visibility_outlined), title: Text('${v['name']}', style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text('${v['viewed_at']}'.substring(0, 16).replaceFirst('T', ' ')), trailing: Text(v['emoji'] == null ? '' : '${v['emoji']}', style: const TextStyle(fontSize: 22)))]),
                    replies.isEmpty ? const Center(child: Text('Aucune réponse.')) : ListView(children: [for (final r in replies) ListTile(dense: true, leading: const Icon(Icons.chat_bubble_outline), title: Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text('${r['body']}'))]),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  Widget canvas(_Draft dr) => AspectRatio(
        aspectRatio: 9 / 16,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Container(
            decoration: BoxDecoration(color: _bg(dr.bg), image: (dr.bytes == null || dr.video) ? null : DecorationImage(image: MemoryImage(dr.bytes!), fit: BoxFit.cover)),
            child: Stack(fit: StackFit.expand, children: [
              if (dr.video) const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.videocam, color: Colors.white, size: 54), Text('Vidéo prête', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))])),
              _OverlayLayer(dr.ovs, selected: selected, onTap: (o) => setState(() => selected = o), onChanged: () => setState(() {})),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final dr = d;
    return Scaffold(
      appBar: AppBar(title: Text('Mes status', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink)), actions: [
        IconButton(
          tooltip: 'Voir mes status',
          icon: const Icon(Icons.play_circle_outline),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => StatusViewer(shopId: '${widget.shop['id']}', shopName: '${widget.shop['name']}', logo: widget.shop['logo_url'] as String?))),
        ),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Réservé aux boutiques professionnelles. 24 heures, visible par vos abonnés. Sélectionnez plusieurs photos / vidéos à la fois, ajoutez des textes et des stickers, déplacez-les avec le doigt et agrandissez-les en pinçant.', style: TextStyle(color: C.muted, fontSize: 12)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 6, children: [
          FilledButton.icon(onPressed: pickMany, icon: const Icon(Icons.perm_media_outlined), label: const Text('Photos / vidéos')),
          OutlinedButton.icon(onPressed: () => shoot(false), icon: const Icon(Icons.photo_camera_outlined), label: const Text('Photo')),
          OutlinedButton.icon(onPressed: () => shoot(true), icon: const Icon(Icons.videocam_outlined), label: const Text('Filmer')),
          OutlinedButton.icon(onPressed: addTextDraft, icon: const Icon(Icons.text_fields), label: const Text('Texte')),
        ]),
        if (drafts.isNotEmpty) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 64,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: drafts.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) => GestureDetector(
                onTap: () => setState(() {
                  cur = i;
                  selected = null;
                }),
                child: Stack(children: [
                  Container(
                    width: 48,
                    height: 64,
                    decoration: BoxDecoration(color: _bg(drafts[i].bg), borderRadius: BorderRadius.circular(8), border: Border.all(color: i == cur ? C.green : Colors.transparent, width: 3), image: (drafts[i].bytes == null || drafts[i].video) ? null : DecorationImage(image: MemoryImage(drafts[i].bytes!), fit: BoxFit.cover)),
                    child: drafts[i].video ? const Icon(Icons.videocam, color: Colors.white) : null,
                  ),
                  Positioned(right: -2, top: -2, child: InkWell(onTap: () => setState(() { drafts.removeAt(i); cur = 0; selected = null; }), child: const CircleAvatar(radius: 9, backgroundColor: Colors.black54, child: Icon(Icons.close, size: 12, color: Colors.white)))),
                ]),
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        if (dr == null)
          Container(height: 120, alignment: Alignment.center, decoration: BoxDecoration(color: C.mint, borderRadius: BorderRadius.circular(16)), child: Text('Ajoutez des photos, des vidéos ou un texte pour commencer', style: TextStyle(color: C.muted)))
        else ...[
          Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: canvas(dr))),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, alignment: WrapAlignment.center, children: [
            OutlinedButton.icon(onPressed: addText, icon: const Icon(Icons.title), label: const Text('Aa Texte')),
            OutlinedButton.icon(onPressed: addSticker, icon: const Icon(Icons.emoji_emotions_outlined), label: const Text('Sticker')),
            if (selected != null && selected!.kind == 'text') OutlinedButton.icon(onPressed: editSelectedText, icon: const Icon(Icons.edit_outlined), label: const Text('Modifier')),
            if (selected != null) OutlinedButton.icon(onPressed: () => setState(() { dr.ovs.remove(selected); selected = null; }), icon: const Icon(Icons.delete_outline, color: Colors.redAccent), label: const Text('Supprimer')),
          ]),
          if (selected != null && selected!.kind == 'text') ...[
            const SizedBox(height: 6),
            Wrap(spacing: 8, alignment: WrapAlignment.center, children: [for (final h in _textColors) GestureDetector(onTap: () => setState(() => selected!.c = h), child: Container(width: 30, height: 30, decoration: BoxDecoration(color: _hex(h), shape: BoxShape.circle, border: Border.all(color: selected!.c == h ? C.green : Colors.black26, width: selected!.c == h ? 3 : 1))))]),
            Slider(value: selected!.s.clamp(12, 120).toDouble(), min: 12, max: 120, onChanged: (v) => setState(() => selected!.s = v)),
          ],
          if (dr.bytes == null) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 8, alignment: WrapAlignment.center, children: [for (final e in _bgColors.entries) GestureDetector(onTap: () => setState(() => dr.bg = e.key), child: Container(width: 30, height: 30, decoration: BoxDecoration(color: e.value, shape: BoxShape.circle, border: Border.all(color: dr.bg == e.key ? Colors.white : Colors.transparent, width: 3), boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3)])))]),
          ],
          TextFormField(key: ValueKey('cap$cur'), initialValue: dr.caption, maxLength: 200, onChanged: (v) => dr.caption = v, decoration: const InputDecoration(labelText: 'Légende de ce status (facultatif)')),
        ],
        TextField(controller: link, keyboardType: TextInputType.url, decoration: const InputDecoration(labelText: 'Lien (https://…) — facultatif, pour tous les status')),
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
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Autoriser le repartage'), subtitle: const Text('Vos abonnés pourront partager ce status ; les autres boutiques pro abonnées pourront le republier.'), value: reshare, onChanged: (v) => setState(() => reshare = v)),
        SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: busy ? null : publish, icon: const Icon(Icons.send), label: Text(busy ? 'Publication…' : 'Publier ${drafts.length > 1 ? '${drafts.length} status' : 'le status'}'))),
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
                  leading: x['kind'] == 'photo' && x['media_url'] != null ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network('${x['media_url']}', width: 48, height: 48, fit: BoxFit.cover)) : Icon(x['kind'] == 'video' ? Icons.videocam : Icons.text_fields),
                  title: Text((x['body'] ?? (x['kind'] == 'video' ? 'Vidéo' : 'Status')).toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text('👁 ${x['views'] ?? 0} · ❤️ ${x['likes'] ?? 0} · 💬 ${x['replies'] ?? 0} · expire ${'${x['expires_at']}'.substring(11, 16)}${x['source_shop_name'] != null ? ' · repartagé' : ''}'),
                  onTap: () => details(x),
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
}


/// Logo d'une boutique entouré d'un anneau coloré quand elle a des status visibles : toucher l'anneau ouvre les status.
class ShopLogoStatus extends StatelessWidget {
  final String shopId, shopName;
  final String? logo;
  final Widget child;
  const ShopLogoStatus({super.key, required this.shopId, required this.shopName, this.logo, required this.child});

  @override
  Widget build(BuildContext context) {
    if (currentUser() == null) return child;
    return FutureBuilder<dynamic>(
      future: _db.rpc('shop_statuses_v94', params: {'p_shop': shopId}).then<dynamic>((v) => v, onError: (_) => <dynamic>[]),
      builder: (_, s) {
        final n = (s.data is List) ? (s.data as List).length : 0;
        if (n == 0) return child;
        return GestureDetector(
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => StatusViewer(shopId: shopId, shopName: shopName, logo: logo))),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: const BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [Color(0xFF1565C0), Color(0xFF7B3FE4), Color(0xFFEC4899)])),
            child: child,
          ),
        );
      },
    );
  }
}
