import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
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

  Future<List<Map<String, dynamic>>> _load() async {
    if (currentUser() == null) return [];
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
            padding: const EdgeInsets.only(top: 12, bottom: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Status de vos boutiques et Bazars', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink)),
              const SizedBox(height: 8),
              SizedBox(
                height: 96,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: l.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (_, i) {
                    final x = l[i];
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

  Future<void> like(Map<String, dynamic> s) async {
    try {
      final on = await _db.rpc('like_status_v95', params: {'p_status': s['id']}) as bool;
      setState(() {
        s['liked'] = on;
        s['likes'] = ((s['likes'] as num?)?.toInt() ?? 0) + (on ? 1 : -1);
      });
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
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
      final shops = (await Repo.myShops()).where((x) => x['status'] == 'active').toList();
      if (shops.isEmpty) {
        if (mounted) toast(context, 'Pour repartager, ouvrez d’abord une boutique ou un Bazar.');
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
          if (kind == 'text' || (s['body'] ?? '').toString().isNotEmpty)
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
                    IconButton(
                      onPressed: mine ? null : () => like(s),
                      icon: Icon(s['liked'] == true ? Icons.favorite : Icons.favorite_border, color: s['liked'] == true ? Colors.redAccent : Colors.white),
                    ),
                    Text('${s['likes'] ?? 0}', style: const TextStyle(color: Colors.white)),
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

/// Espace vendeur : publier et gérer les status (photo, vidéo, texte), voir les likes et les réponses.
class StatusComposerScreen extends StatefulWidget {
  final Map<String, dynamic> shop;
  const StatusComposerScreen({super.key, required this.shop});
  @override
  State<StatusComposerScreen> createState() => _StatusComposerState();
}

class _StatusComposerState extends State<StatusComposerScreen> {
  final text = TextEditingController(), link = TextEditingController();
  Uint8List? media;
  String? mediaExt;
  bool isVideo = false;
  String bg = '#0F3D2E';
  String? productId;
  bool reshare = false, busy = false;
  late Future<List<Map<String, dynamic>>> mine = _loadMine();
  late Future<List<Map<String, dynamic>>> products = Repo.shopProducts('${widget.shop['id']}');

  Future<List<Map<String, dynamic>>> _loadMine() async => _maps(await _db.rpc('my_shop_statuses_v94', params: {'p_shop': widget.shop['id']}));

  Future<void> pickPhoto(ImageSource src) async {
    try {
      final x = await ImagePicker().pickImage(source: src, imageQuality: 85, maxWidth: 1600);
      if (x == null) return;
      final b = await x.readAsBytes();
      setState(() {
        media = b;
        isVideo = false;
        mediaExt = x.name.contains('.') ? x.name.split('.').last.toLowerCase() : 'jpg';
      });
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  Future<void> pickVideo(ImageSource src) async {
    try {
      final x = await ImagePicker().pickVideo(source: src, maxDuration: const Duration(seconds: 30));
      if (x == null) return;
      final b = await x.readAsBytes();
      if (b.length > 30 * 1024 * 1024) {
        if (mounted) toast(context, 'Vidéo trop lourde (30 Mo maximum, 30 secondes).');
        return;
      }
      setState(() {
        media = b;
        isVideo = true;
        mediaExt = x.name.contains('.') ? x.name.split('.').last.toLowerCase() : 'mp4';
      });
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  Future<void> publish() async {
    if (media == null && text.text.trim().isEmpty) return toast(context, 'Ajoutez une photo, une vidéo ou un texte.');
    setState(() => busy = true);
    try {
      String? url;
      if (media != null) {
        var ext = (mediaExt ?? (isVideo ? 'mp4' : 'jpg')).toLowerCase();
        if (isVideo && !['mp4', 'webm', 'mov'].contains(ext)) ext = 'mp4';
        if (!isVideo && !['jpg', 'jpeg', 'png', 'webp'].contains(ext)) ext = 'jpg';
        final mime = isVideo ? (ext == 'webm' ? 'video/webm' : (ext == 'mov' ? 'video/quicktime' : 'video/mp4')) : (ext == 'png' ? 'image/png' : (ext == 'webp' ? 'image/webp' : 'image/jpeg'));
        url = await _uploadStatusMedia(media!, ext, mime);
      }
      await _db.rpc('post_shop_status_v94', params: {
        'p_shop': widget.shop['id'],
        'p_kind': media != null ? (isVideo ? 'video' : 'photo') : 'text',
        'p_body': text.text.trim(),
        'p_bg': bg,
        'p_media': url,
        'p_link': link.text.trim().isEmpty ? null : link.text.trim(),
        'p_product': productId,
        'p_allow_reshare': reshare,
      });
      if (mounted) {
        toast(context, 'Status publié pour 24 heures (visible par vos abonnés).');
        setState(() {
          media = null;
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

  Future<void> showReplies(Map<String, dynamic> x) async {
    try {
      final l = _maps(await _db.rpc('status_replies_v95', params: {'p_status': x['id']}));
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        builder: (c) => SafeArea(
          child: l.isEmpty
              ? const Padding(padding: EdgeInsets.all(24), child: Text('Aucune réponse pour le moment.'))
              : ListView(shrinkWrap: true, padding: const EdgeInsets.all(14), children: [for (final r in l) ListTile(dense: true, leading: const Icon(Icons.chat_bubble_outline), title: Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text('${r['body']}'))]),
        ),
      );
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('Mes status', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink)), actions: [
          IconButton(
            tooltip: 'Voir mes status',
            icon: const Icon(Icons.play_circle_outline),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => StatusViewer(shopId: '${widget.shop['id']}', shopName: '${widget.shop['name']}', logo: widget.shop['logo_url'] as String?))),
          ),
        ]),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Text('Un status reste visible 24 heures, uniquement pour les personnes qui suivent votre boutique ou votre Bazar. Photo, vidéo (30 s), texte avec émojis, lien ou produit.', style: TextStyle(color: C.muted, fontSize: 12)),
          const SizedBox(height: 10),
          Container(
            height: 200,
            decoration: BoxDecoration(color: _bg(bg), borderRadius: BorderRadius.circular(18), image: (media == null || isVideo) ? null : DecorationImage(image: MemoryImage(media!), fit: BoxFit.cover)),
            alignment: Alignment.center,
            padding: const EdgeInsets.all(16),
            child: isVideo && media != null
                ? const Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.videocam, color: Colors.white, size: 54), Text('Vidéo prête', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))])
                : Text(text.text.isEmpty ? 'Votre texte ici ✨' : text.text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            OutlinedButton.icon(onPressed: () => pickPhoto(ImageSource.camera), icon: const Icon(Icons.photo_camera_outlined), label: const Text('Photo')),
            OutlinedButton.icon(onPressed: () => pickPhoto(ImageSource.gallery), icon: const Icon(Icons.photo_library_outlined), label: const Text('Galerie')),
            OutlinedButton.icon(onPressed: () => pickVideo(ImageSource.camera), icon: const Icon(Icons.videocam_outlined), label: const Text('Filmer')),
            OutlinedButton.icon(onPressed: () => pickVideo(ImageSource.gallery), icon: const Icon(Icons.video_library_outlined), label: const Text('Vidéo')),
            if (media != null) TextButton(onPressed: () => setState(() => media = null), child: const Text('Retirer le média')),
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
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Autoriser le repartage'), subtitle: const Text('Vos abonnés qui ont une boutique ou un Bazar pourront republier ce status.'), value: reshare, onChanged: (v) => setState(() => reshare = v)),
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
                    leading: x['kind'] == 'photo' && x['media_url'] != null ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network('${x['media_url']}', width: 48, height: 48, fit: BoxFit.cover)) : Icon(x['kind'] == 'video' ? Icons.videocam : Icons.text_fields),
                    title: Text((x['body'] ?? (x['kind'] == 'video' ? 'Vidéo' : 'Photo')).toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('❤️ ${x['likes'] ?? 0} · 💬 ${x['replies'] ?? 0} · expire ${'${x['expires_at']}'.substring(11, 16)}${x['source_shop_name'] != null ? ' · repartagé' : ''}'),
                    onTap: () => showReplies(x),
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
