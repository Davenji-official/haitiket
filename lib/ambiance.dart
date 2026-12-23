import 'dart:async';
import 'dart:math' as math;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'data/repo.dart';

/// Un thème saisonnier : particules animées, bandeau, animal qui traverse l'écran, couleur de décor.
class AmbiancePreset {
  final String key, label, banner;
  final List<String> emojis;
  final String motion; // fall | rise | float | rain
  final List<Color> gradient;
  final String? walker;
  final bool sober; // deuil / catastrophe : écran en gris, aucune animation joyeuse
  const AmbiancePreset(this.key, this.label, this.banner, this.emojis, this.motion, this.gradient, {this.walker, this.sober = false});
}

const kAmbiancePresets = <AmbiancePreset>[
  AmbiancePreset('independance', '1er janvier · Indépendance d’Haïti', 'Bonne fête de l’Indépendance ! 🇭🇹', ['🇭🇹', '🎆', '🎇', '💙', '❤️'], 'rise', [Color(0xFF00209F), Color(0xFFD21034)], walker: '🐼'),
  AmbiancePreset('drapeau', '18 mai · Fête du drapeau', 'Vive le drapeau haïtien ! 🇭🇹', ['🇭🇹', '💙', '❤️', '✨'], 'float', [Color(0xFF00209F), Color(0xFFD21034)], walker: '🐼'),
  AmbiancePreset('thanksgiving', 'Thanksgiving', 'Joyeux Thanksgiving ! 🦃', ['🍂', '🍁', '🦃', '🥧'], 'fall', [Color(0xFFB45309), Color(0xFF92400E)], walker: '🦃'),
  AmbiancePreset('noel', 'Noël', 'Joyeux Noël ! 🎄', ['❄️', '🎄', '⭐', '🎁', '❄️'], 'fall', [Color(0xFFB91C1C), Color(0xFF166534)], walker: '🎅'),
  AmbiancePreset('halloween', 'Halloween', 'Happy Halloween ! 🎃', ['🎃', '🦇', '👻', '🕷️'], 'float', [Color(0xFFEA580C), Color(0xFF4C1D95)], walker: '🦇'),
  AmbiancePreset('nouvel_an', 'Nouvel an', 'Bonne et heureuse année ! 🎆', ['🎆', '🎉', '✨', '🎊'], 'rise', [Color(0xFF1E3A8A), Color(0xFF7C3AED)]),
  AmbiancePreset('reveillon', 'Réveillon', 'Joyeux réveillon ! 🥂', ['🥂', '✨', '🎊', '🍾'], 'rise', [Color(0xFF111827), Color(0xFFB45309)]),
  AmbiancePreset('fete_peres', 'Fête des pères', 'Bonne fête, papa ! 👔', ['👔', '💙', '⭐', '🏆'], 'float', [Color(0xFF1D4ED8), Color(0xFF0F766E)]),
  AmbiancePreset('fete_meres', 'Fête des mères', 'Bonne fête, maman ! 💐', ['🌸', '💐', '❤️', '🌷'], 'float', [Color(0xFFDB2777), Color(0xFFF472B6)]),
  AmbiancePreset('agriculture', 'Fête de l’agriculture', 'Honneur à nos agriculteurs ! 🌾', ['🌾', '🥕', '🌽', '🍠'], 'fall', [Color(0xFF3F6212), Color(0xFFA16207)], walker: '🐓'),
  AmbiancePreset('travail', 'Fête du travail (1er mai)', 'Bonne fête du travail ! 🛠️', ['🛠️', '👷', '⚙️', '⭐'], 'float', [Color(0xFF334155), Color(0xFFB91C1C)]),
  AmbiancePreset('saint_valentin', 'Saint-Valentin', 'Joyeuse Saint-Valentin ! 💘', ['❤️', '💘', '🌹', '💕'], 'rise', [Color(0xFFBE123C), Color(0xFFEC4899)]),
  AmbiancePreset('petites_amies', 'Journée mondiale des petites amies', 'Joyeuse journée des petites amies ! 💖', ['💖', '🌹', '🎀', '✨'], 'float', [Color(0xFFDB2777), Color(0xFF9333EA)]),
  AmbiancePreset('copains', 'Journée mondiale des copains', 'Joyeuse journée des copains ! 🤝', ['🤝', '😎', '🎉', '⭐'], 'float', [Color(0xFF0369A1), Color(0xFF16A34A)]),
  AmbiancePreset('sida', 'Journée mondiale du sida (1er décembre)', 'Ensemble contre le VIH/sida 🎗️', ['🎗️', '❤️'], 'float', [Color(0xFFB91C1C), Color(0xFF7F1D1D)]),
  AmbiancePreset('black_friday', 'Black Friday', 'BLACK FRIDAY · offres exceptionnelles ! 🏷️', ['🏷️', '🖤', '💥', '🛍️'], 'fall', [Color(0xFF111827), Color(0xFFEAB308)]),
  AmbiancePreset('special', 'Événement spécial / fête locale', 'Un jour spécial sur HAITIKET ! 🎉', ['🎉', '🎊', '✨', '⭐'], 'fall', [Color(0xFF7C3AED), Color(0xFFEC4899)], walker: '🐼'),
  AmbiancePreset('mauvais_temps', 'Mauvais temps / pluie', 'Mauvais temps : prudence sur la route 🌧️', ['🌧️', '💧'], 'rain', [Color(0xFF334155), Color(0xFF0F172A)]),
  AmbiancePreset('cyclone', 'Cyclone / tempête (alerte)', 'Alerte météo : restez en sécurité ! 🌀', ['🌀', '🌧️', '💨', '⛈️'], 'rain', [Color(0xFF0F172A), Color(0xFFB91C1C)]),
  AmbiancePreset('catastrophe', 'Catastrophe (solidarité)', 'Solidarité avec les victimes. Soyez prudents. 🕯️', [], 'float', [Color(0xFF374151), Color(0xFF111827)], sober: true),
  AmbiancePreset('deuil', 'Deuil national', 'Journée de deuil. Nos pensées accompagnent les familles. 🖤', ['🕯️'], 'float', [Color(0xFF1F2937), Color(0xFF000000)], sober: true),
  AmbiancePreset('custom', 'Personnalisé (vos émojis et votre message)', 'Bienvenue sur HAITIKET ! 🎉', ['🎉', '✨'], 'fall', [Color(0xFF0F3D2E), Color(0xFF1B7F4C)]),
];

AmbiancePreset presetOf(String? key) => kAmbiancePresets.firstWhere((p) => p.key == key, orElse: () => kAmbiancePresets.last);

class Ambiance {
  final bool enabled;
  final String theme;
  final String message;
  final int intensity; // 1..3
  final bool walker, music, shuffle;
  final List<String> playlist, customEmojis;
  final String coupon;
  final String? startsAt, endsAt;
  const Ambiance({this.enabled = false, this.theme = 'special', this.message = '', this.intensity = 2, this.walker = true, this.music = false, this.shuffle = false, this.playlist = const [], this.customEmojis = const [], this.coupon = '', this.startsAt, this.endsAt});

  factory Ambiance.fromJson(Map<String, dynamic> j) => Ambiance(
        enabled: j['enabled'] == true,
        theme: '${j['theme'] ?? 'special'}',
        message: '${j['message'] ?? ''}',
        intensity: ((j['intensity'] as num?)?.toInt() ?? 2).clamp(1, 3),
        walker: j['walker'] != false,
        music: j['music'] == true,
        shuffle: j['shuffle'] == true,
        playlist: ((j['playlist'] as List?) ?? const []).map((e) => '$e').where((e) => e.startsWith('http')).toList(),
        customEmojis: ((j['custom_emojis'] as List?) ?? const []).map((e) => '$e').where((e) => e.isNotEmpty).toList(),
        coupon: '${j['coupon'] ?? ''}',
        startsAt: (j['starts_at'] as String?)?.isEmpty == true ? null : j['starts_at'] as String?,
        endsAt: (j['ends_at'] as String?)?.isEmpty == true ? null : j['ends_at'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'theme': theme,
        'message': message,
        'intensity': intensity,
        'walker': walker,
        'music': music,
        'shuffle': shuffle,
        'playlist': playlist,
        'custom_emojis': customEmojis,
        'coupon': coupon,
        'starts_at': startsAt ?? '',
        'ends_at': endsAt ?? '',
      };

  AmbiancePreset get preset => presetOf(theme);
  List<String> get emojis => (theme == 'custom' && customEmojis.isNotEmpty) ? customEmojis : preset.emojis;
  String get text => message.trim().isNotEmpty ? message.trim() : preset.banner;
}

class AmbianceController {
  static final ValueNotifier<Ambiance?> current = ValueNotifier(null);
  static Timer? _t;

  static Future<void> refresh() async {
    final j = await Repo.currentAmbiance();
    current.value = j == null ? null : Ambiance.fromJson(j);
  }

  static void start() {
    refresh();
    _t?.cancel();
    _t = Timer.periodic(const Duration(minutes: 10), (_) => refresh());
  }

  /// Aperçu local (administration) sans enregistrer.
  static void preview(Ambiance? a) => current.value = a;
}

/// Enveloppe l'application : décor animé + bandeau + animal + musique, sans jamais bloquer les touches.
class AmbianceLayer extends StatelessWidget {
  final Widget child;
  const AmbianceLayer({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Ambiance?>(
        valueListenable: AmbianceController.current,
        builder: (_, a, __) {
          if (a == null || !a.enabled) return child;
          Widget body = child;
          if (a.preset.sober) body = ColorFiltered(colorFilter: const ColorFilter.mode(Colors.grey, BlendMode.saturation), child: body);
          return Stack(children: [
            body,
            if (!a.preset.sober && a.emojis.isNotEmpty) Positioned.fill(child: IgnorePointer(child: _Particles(key: ValueKey('${a.theme}-${a.intensity}-${a.emojis.join()}'), a: a))),
            if (a.walker && a.preset.walker != null && !a.preset.sober) Positioned.fill(child: IgnorePointer(child: _Walker(a.preset.walker!))),
            _AmbianceBanner(a),
            if (a.music && a.playlist.isNotEmpty) _MusicButton(a),
          ]);
        },
      );
}

class _Particles extends StatefulWidget {
  final Ambiance a;
  const _Particles({super.key, required this.a});
  @override
  State<_Particles> createState() => _ParticlesState();
}

class _ParticlesState extends State<_Particles> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(seconds: 24))..repeat();
  late final List<_P> ps;

  @override
  void initState() {
    super.initState();
    final r = math.Random(7);
    final n = 10 + widget.a.intensity * 8;
    ps = List.generate(n, (i) => _P(r.nextDouble(), r.nextDouble(), 0.6 + r.nextDouble() * 0.9, 16 + r.nextDouble() * 16, r.nextDouble() * 6.28, widget.a.emojis[i % widget.a.emojis.length]));
  }

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final motion = widget.a.preset.motion;
    return LayoutBuilder(builder: (_, box) {
      final w = box.maxWidth, h = box.maxHeight;
      return AnimatedBuilder(
        animation: c,
        builder: (_, __) => Stack(children: [
          for (final p in ps)
            () {
              final cycles = motion == 'rain' ? 8 + (p.speed * 4).floor() : (motion == 'float' ? 1 : 2 + (p.speed * 2).floor());
              final t = (c.value * cycles + p.phase0) % 1.0;
              final y = motion == 'rise' ? h - t * (h + 60) + 30 : t * (h + 60) - 30;
              final sway = motion == 'rain' ? 0.0 : math.sin(c.value * 6.28 * 3 + p.phase) * 18;
              return Positioned(
                left: (p.x * w + sway).clamp(-20.0, w),
                top: y,
                child: Opacity(opacity: motion == 'float' ? 0.75 : 0.9, child: Text(p.emoji, style: TextStyle(fontSize: p.size, decoration: TextDecoration.none, color: Colors.white))),
              );
            }(),
        ]),
      );
    });
  }
}

class _P {
  final double x, phase0, speed, size, phase;
  final String emoji;
  _P(this.x, this.phase0, this.speed, this.size, this.phase, this.emoji);
}

class _Walker extends StatefulWidget {
  final String emoji;
  const _Walker(this.emoji);
  @override
  State<_Walker> createState() => _WalkerState();
}

class _WalkerState extends State<_Walker> with SingleTickerProviderStateMixin {
  late final AnimationController c = AnimationController(vsync: this, duration: const Duration(seconds: 28))..repeat();
  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (_, box) => AnimatedBuilder(
          animation: c,
          builder: (_, __) {
            final x = -50 + c.value * (box.maxWidth + 100);
            final bob = math.sin(c.value * 6.28 * 40).abs() * 8;
            return Stack(children: [
              Positioned(
                left: x,
                bottom: 96 + bob,
                child: Text(widget.emoji, style: const TextStyle(fontSize: 34, decoration: TextDecoration.none)),
              ),
            ]);
          },
        ),
      );
}

class _AmbianceBanner extends StatefulWidget {
  final Ambiance a;
  const _AmbianceBanner(this.a);
  @override
  State<_AmbianceBanner> createState() => _AmbianceBannerState();
}

class _AmbianceBannerState extends State<_AmbianceBanner> {
  bool hidden = false;
  @override
  Widget build(BuildContext context) {
    if (hidden) return const SizedBox.shrink();
    final g = widget.a.preset.gradient;
    return Positioned(
      left: 10,
      right: 10,
      bottom: 82,
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
          decoration: BoxDecoration(gradient: LinearGradient(colors: g), borderRadius: BorderRadius.circular(18), boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 10, offset: Offset(0, 3))]),
          child: Row(children: [
            Expanded(child: Text(widget.a.text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13))),
            if (widget.a.coupon.isNotEmpty)
              TextButton(
                style: TextButton.styleFrom(backgroundColor: Colors.white24, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 10), minimumSize: const Size(0, 30)),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: widget.a.coupon));
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Code ${widget.a.coupon} copié : utilisez-le au panier.')));
                },
                child: Text('🎟️ ${widget.a.coupon}', style: const TextStyle(fontWeight: FontWeight.w900)),
              ),
            IconButton(visualDensity: VisualDensity.compact, onPressed: () => setState(() => hidden = true), icon: const Icon(Icons.close, color: Colors.white, size: 18)),
          ]),
        ),
      ),
    );
  }
}

/// Lecteur de musique : désactivé par défaut pour le visiteur (le navigateur exige un geste de sa part).
class _MusicButton extends StatefulWidget {
  final Ambiance a;
  const _MusicButton(this.a);
  @override
  State<_MusicButton> createState() => _MusicButtonState();
}

class _MusicButtonState extends State<_MusicButton> {
  AudioPlayer? player;
  bool playing = false;
  int index = 0;
  StreamSubscription<void>? sub;

  List<String> get list => widget.a.playlist;

  Future<void> playIndex(int i) async {
    try {
      player ??= AudioPlayer();
      await player!.setReleaseMode(ReleaseMode.stop);
      sub ??= player!.onPlayerComplete.listen((_) => next());
      index = i % list.length;
      await player!.play(UrlSource(list[index]));
      if (mounted) setState(() => playing = true);
    } catch (_) {
      if (mounted) setState(() => playing = false);
    }
  }

  void next() {
    final n = widget.a.shuffle ? math.Random().nextInt(list.length) : index + 1;
    playIndex(n);
  }

  Future<void> toggle() async {
    if (playing) {
      try {
        await player?.pause();
      } catch (_) {}
      if (mounted) setState(() => playing = false);
    } else {
      if (player == null) {
        await playIndex(widget.a.shuffle ? math.Random().nextInt(list.length) : 0);
      } else {
        try {
          await player!.resume();
        } catch (_) {}
        if (mounted) setState(() => playing = true);
      }
    }
  }

  @override
  void dispose() {
    sub?.cancel();
    player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
        right: 12,
        bottom: 136,
        child: Material(
          type: MaterialType.transparency,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (playing) IconButton.filledTonal(visualDensity: VisualDensity.compact, onPressed: next, icon: const Icon(Icons.skip_next)),
            const SizedBox(width: 6),
            FloatingActionButton.small(heroTag: 'ambiance_music', onPressed: toggle, child: Icon(playing ? Icons.music_off : Icons.music_note)),
          ]),
        ),
      );
}
