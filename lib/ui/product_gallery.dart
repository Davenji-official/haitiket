import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// Galerie plein écran : photos et vidéos du produit. On peut zoomer, puis passer à l'image suivante / précédente
/// avec les flèches ou la bande de miniatures SANS quitter la galerie ; le glissement horizontal reprend dès que le zoom est remis à 1.
class FullGallery extends StatefulWidget {
  final List<Map<String, dynamic>> items;
  final int initial;
  const FullGallery({super.key, required this.items, required this.initial});
  @override
  State<FullGallery> createState() => _FullGalleryState();
}

class _FullGalleryState extends State<FullGallery> {
  late final PageController pc = PageController(initialPage: widget.initial);
  late int idx = widget.initial;
  bool zoomed = false;
  final Map<int, TransformationController> tcs = {};

  TransformationController tc(int i) => tcs.putIfAbsent(i, () {
        final c = TransformationController();
        c.addListener(() {
          final z = c.value.getMaxScaleOnAxis() > 1.02;
          if (i == idx && z != zoomed && mounted) setState(() => zoomed = z);
        });
        return c;
      });

  void resetZoom() {
    tcs[idx]?.value = Matrix4.identity();
    zoomed = false;
  }

  void go(int i) {
    if (i < 0 || i >= widget.items.length) return;
    resetZoom();
    setState(() {});
    pc.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
  }

  @override
  void dispose() {
    pc.dispose();
    for (final c in tcs.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(fit: StackFit.expand, children: [
        PageView.builder(
          controller: pc,
          physics: zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
          itemCount: items.length,
          onPageChanged: (i) {
            resetZoom();
            setState(() => idx = i);
          },
          itemBuilder: (_, i) {
            final it = items[i];
            if (it['kind'] == 'video') return _FullVideo(url: '${it['url']}', active: i == idx);
            return GestureDetector(
              onDoubleTap: () {
                final c = tc(i);
                final z = c.value.getMaxScaleOnAxis() > 1.02;
                c.value = z ? Matrix4.identity() : (Matrix4.identity()..scale(2.5));
              },
              child: InteractiveViewer(
                transformationController: tc(i),
                minScale: 1,
                maxScale: 5,
                child: Center(child: Image.network('${it['url']}', fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white, size: 64))),
              ),
            );
          },
        ),
        SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)), child: Text('${idx + 1} / ${items.length}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                const Spacer(),
                IconButton.filledTonal(tooltip: 'Fermer', onPressed: () => Navigator.of(context).maybePop(), icon: const Icon(Icons.close)),
              ]),
            ),
          ),
        ),
        if (items.length > 1) ...[
          Align(alignment: Alignment.centerLeft, child: Padding(padding: const EdgeInsets.only(left: 6), child: IconButton.filledTonal(tooltip: 'Précédent', onPressed: idx > 0 ? () => go(idx - 1) : null, icon: const Icon(Icons.chevron_left)))),
          Align(alignment: Alignment.centerRight, child: Padding(padding: const EdgeInsets.only(right: 6), child: IconButton.filledTonal(tooltip: 'Suivant', onPressed: idx < items.length - 1 ? () => go(idx + 1) : null, icon: const Icon(Icons.chevron_right)))),
        ],
        SafeArea(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(zoomed ? 'Zoom actif · utilisez les flèches ou les miniatures pour changer d’image' : 'Pincez ou double-touchez pour zoomer', style: const TextStyle(color: Colors.white70, fontSize: 12)),
              const SizedBox(height: 6),
              if (items.length > 1)
                SizedBox(
                  height: 62,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    scrollDirection: Axis.horizontal,
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) => GestureDetector(
                      onTap: () => go(i),
                      child: Container(
                        width: 62,
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: i == idx ? Colors.white : Colors.white24, width: i == idx ? 3 : 1), color: Colors.white10),
                        clipBehavior: Clip.antiAlias,
                        child: items[i]['kind'] == 'video' ? const Icon(Icons.play_circle_fill, color: Colors.white, size: 30) : Image.network('${items[i]['url']}', fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.image_not_supported, color: Colors.white54)),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _FullVideo extends StatefulWidget {
  final String url;
  final bool active;
  const _FullVideo({required this.url, required this.active});
  @override
  State<_FullVideo> createState() => _FullVideoState();
}

class _FullVideoState extends State<_FullVideo> {
  VideoPlayerController? c;
  bool failed = false;

  @override
  void initState() {
    super.initState();
    final v = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    c = v;
    v.initialize().then((_) {
      if (!mounted) return;
      v.setLooping(true);
      if (widget.active) v.play();
      setState(() {});
    }).catchError((_) {
      if (mounted) setState(() => failed = true);
    });
  }

  @override
  void didUpdateWidget(covariant _FullVideo old) {
    super.didUpdateWidget(old);
    final v = c;
    if (v != null && v.value.isInitialized) {
      if (widget.active) {
        v.play();
      } else {
        v.pause();
      }
    }
  }

  @override
  void dispose() {
    c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = c;
    if (failed) return const Center(child: Text('Vidéo indisponible', style: TextStyle(color: Colors.white)));
    if (v == null || !v.value.isInitialized) return const Center(child: CircularProgressIndicator());
    return GestureDetector(
      onTap: () => setState(() => v.value.isPlaying ? v.pause() : v.play()),
      child: Stack(alignment: Alignment.center, children: [
        Center(child: AspectRatio(aspectRatio: v.value.aspectRatio, child: VideoPlayer(v))),
        if (!v.value.isPlaying) const Icon(Icons.play_circle_fill, color: Colors.white70, size: 80),
      ]),
    );
  }
}
