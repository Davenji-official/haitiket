import '../mapbox.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'screens5.dart' show myPosition, distKm, fmtKm;
import 'widgets.dart';


const kHazardLabels = <String, String>{
  'accident': 'Accident',
  'roadblock': 'Route barrée',
  'flood': 'Inondation',
  'police': 'Contrôle / barrage',
  'construction': 'Travaux',
  'traffic': 'Embouteillage',
  'other': 'Autre obstacle',
};

IconData hazardIcon(String k) {
  switch (k) {
    case 'accident':
      return Icons.car_crash;
    case 'roadblock':
      return Icons.block;
    case 'flood':
      return Icons.water;
    case 'police':
      return Icons.local_police;
    case 'construction':
      return Icons.construction;
    case 'traffic':
      return Icons.traffic;
    default:
      return Icons.warning_amber_rounded;
  }
}

/// Navigation DANS la plateforme : itinéraire en temps réel depuis le GPS, directions virage par virage,
/// obstacles signalés par les utilisateurs (évités quand une alternative existe), signalement d'un obstacle.
class InAppNavScreen extends StatefulWidget {
  final double destLat, destLng;
  final String title;
  const InAppNavScreen({super.key, required this.destLat, required this.destLng, required this.title});
  @override
  State<InAppNavScreen> createState() => _InAppNavScreenState();
}

class _InAppNavScreenState extends State<InAppNavScreen> {
  final mc = MapController();
  Position? me;
  StreamSubscription<Position>? sub;
  Timer? hazTimer;
  List<LatLng> route = [];
  List<Polyline> traffic = [];
  double totalKm = 0;
  int baseMin = 0;
  List<Map<String, dynamic>> steps = [];
  List<Map<String, dynamic>> hazards = [];
  int stepIdx = 1;
  double remainKm = 0;
  bool loading = true, arrived = false, follow = true, ready = false;
  String? note;
  DateTime? lastReroute;

  @override
  void initState() {
    super.initState();
    start();
  }

  @override
  void dispose() {
    sub?.cancel();
    hazTimer?.cancel();
    super.dispose();
  }

  Future<void> start() async {
    final p = await myPosition(context);
    if (p == null || !mounted) {
      if (mounted) setState(() => loading = false);
      return;
    }
    setState(() => me = p);
    sub = Geolocator.getPositionStream(locationSettings: const LocationSettings(accuracy: LocationAccuracy.best, distanceFilter: 4)).listen(onMove, onError: (_) {});
    await refreshHazards();
    await fetchRoute();
    hazTimer = Timer.periodic(const Duration(seconds: 60), (_) async {
      await refreshHazards();
    });
  }

  Future<void> refreshHazards() async {
    final p = me;
    if (p == null) return;
    final h = await Repo.roadHazards(p.latitude, p.longitude, radiusKm: 40);
    if (mounted) setState(() => hazards = h);
  }

  int hazardHits(List<LatLng> pts) {
    if (hazards.isEmpty || pts.isEmpty) return 0;
    final stride = math.max(1, pts.length ~/ 400);
    var hits = 0;
    for (final h in hazards) {
      final hp = LatLng((h['lat'] as num).toDouble(), (h['lng'] as num).toDouble());
      for (var i = 0; i < pts.length; i += stride) {
        if (distKm(hp.latitude, hp.longitude, pts[i].latitude, pts[i].longitude) < 0.06) {
          hits++;
          break;
        }
      }
    }
    return hits;
  }

  Future<void> fetchRoute({bool silent = false}) async {
    final p = me;
    if (p == null) return;
    if (!silent && mounted) setState(() => loading = true);
    try {
      // Mapbox « driving-traffic » : durée avec trafic en temps réel ; obstacles signalés passés en « exclude=point() ».
      final routes = await Mapbox.routes(
        LatLng(p.latitude, p.longitude),
        LatLng(widget.destLat, widget.destLng),
        avoid: [for (final h in hazards) LatLng((h['lat'] as num).toDouble(), (h['lng'] as num).toDouble())],
      );
      Map<String, dynamic>? best;
      var bestScore = double.infinity;
      var bestHits = 0;
      for (final rt in routes) {
        final hits = hazardHits(Mapbox.points(rt));
        final score = hits * 1e6 + (rt['duration'] as num).toDouble();
        if (score < bestScore) {
          bestScore = score;
          best = rt;
          bestHits = hits;
        }
      }
      final rt = best!;
      final pts = Mapbox.points(rt);
      final st = Mapbox.steps(rt);
      var heavy = 0;
      for (final l in (rt['legs'] as List? ?? const [])) {
        for (final c in ((l['annotation'] as Map?)?['congestion'] as List? ?? const [])) {
          if (c == 'heavy' || c == 'severe') heavy++;
        }
      }
      if (!mounted) return;
      setState(() {
        route = pts;
        traffic = Mapbox.trafficLines(rt);
        steps = st;
        stepIdx = st.length > 1 ? 1 : 0;
        remainKm = (rt['distance'] as num).toDouble() / 1000;
        totalKm = remainKm;
        baseMin = ((rt['duration'] as num).toDouble() / 60).round();
        arrived = false;
        lastReroute = DateTime.now();
        loading = false;
        note = bestHits > 0
            ? '⚠ $bestHits obstacle(s) signalé(s) sur ce trajet : aucune alternative sans obstacle trouvée. Restez prudent.'
            : (heavy > 5 ? 'Circulation dense sur une partie du trajet (durée calculée avec le trafic en temps réel).' : (hazards.isNotEmpty ? 'Trajet calculé en évitant les obstacles signalés.' : null));
      });
      if (!silent && ready && pts.isNotEmpty) {
        try {
          mc.fitCamera(CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.all(70)));
        } catch (_) {}
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        route = [LatLng(p.latitude, p.longitude), LatLng(widget.destLat, widget.destLng)];
        traffic = [];
        steps = [];
        remainKm = distKm(p.latitude, p.longitude, widget.destLat, widget.destLng);
        totalKm = remainKm;
        baseMin = 0;
        loading = false;
        note = 'Itinéraire routier indisponible : direction à vol d’oiseau affichée (aucun trajet n’est inventé).';
      });
    }
  }

  LatLng stepPoint(Map<String, dynamic> st) {
    final loc = (st['maneuver'] as Map)['location'] as List;
    return LatLng((loc[1] as num).toDouble(), (loc[0] as num).toDouble());
  }

  static const _mod = {'left': 'à gauche', 'right': 'à droite', 'slight left': 'légèrement à gauche', 'slight right': 'légèrement à droite', 'sharp left': 'franchement à gauche', 'sharp right': 'franchement à droite', 'straight': 'tout droit', 'uturn': 'demi-tour'};

  String stepText(Map<String, dynamic> st) {
    final man = Map<String, dynamic>.from(st['maneuver'] as Map);
    if (man['instruction'] is String && (man['instruction'] as String).isNotEmpty) return man['instruction'] as String;
    final type = '${man['type']}';
    final mod = '${man['modifier'] ?? ''}';
    final name = '${st['name'] ?? ''}'.trim();
    final on = name.isEmpty ? '' : ' sur $name';
    if (type == 'arrive') return 'Vous arrivez à destination';
    if (type == 'roundabout' || type == 'rotary') return 'Au rond-point, ${man['exit'] != null ? 'prenez la ${man['exit']}e sortie' : 'continuez'}$on';
    if (mod == 'uturn') return 'Faites demi-tour$on';
    if (mod == 'straight' || type == 'continue' || type == 'new name') return 'Continuez tout droit$on';
    if (type == 'depart') return 'Démarrez$on';
    return 'Tournez ${_mod[mod] ?? mod}$on';
  }

  IconData stepIcon(Map<String, dynamic> st) {
    final man = Map<String, dynamic>.from(st['maneuver'] as Map);
    if ('${man['type']}' == 'arrive') return Icons.flag;
    switch ('${man['modifier'] ?? ''}') {
      case 'left':
        return Icons.turn_left;
      case 'right':
        return Icons.turn_right;
      case 'slight left':
        return Icons.turn_slight_left;
      case 'slight right':
        return Icons.turn_slight_right;
      case 'sharp left':
        return Icons.turn_sharp_left;
      case 'sharp right':
        return Icons.turn_sharp_right;
      case 'uturn':
        return Icons.u_turn_left;
      default:
        return Icons.straight;
    }
  }

  void onMove(Position np) {
    if (!mounted) return;
    setState(() => me = np);
    if (follow && ready) {
      try {
        mc.move(LatLng(np.latitude, np.longitude), mc.camera.zoom);
      } catch (_) {}
    }
    if (route.isEmpty) return;
    while (stepIdx < steps.length - 1 && distKm(np.latitude, np.longitude, stepPoint(steps[stepIdx]).latitude, stepPoint(steps[stepIdx]).longitude) < 0.03) {
      stepIdx++;
    }
    var bi = 0;
    var bd = double.infinity;
    for (var i = 0; i < route.length; i++) {
      final d = distKm(np.latitude, np.longitude, route[i].latitude, route[i].longitude);
      if (d < bd) {
        bd = d;
        bi = i;
      }
    }
    var rem = bd;
    for (var i = bi; i < route.length - 1; i++) {
      rem += distKm(route[i].latitude, route[i].longitude, route[i + 1].latitude, route[i + 1].longitude);
    }
    setState(() {
      remainKm = rem;
      arrived = distKm(np.latitude, np.longitude, widget.destLat, widget.destLng) < 0.04;
    });
    if (bd > 0.08 && !arrived && !loading) {
      final now = DateTime.now();
      if (lastReroute == null || now.difference(lastReroute!).inSeconds > 15) {
        lastReroute = now;
        fetchRoute(silent: true);
      }
    }
  }

  Future<void> report() async {
    final p = me;
    if (p == null) return;
    final kind = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(padding: EdgeInsets.all(14), child: Text('Signaler un obstacle ici', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17))),
          for (final e in kHazardLabels.entries) ListTile(leading: Icon(hazardIcon(e.key), color: C.terracotta), title: Text(e.value), onTap: () => Navigator.pop(c, e.key)),
        ]),
      ),
    );
    if (kind == null) return;
    try {
      HapticFeedback.mediumImpact();
      await Repo.reportRoadHazard(p.latitude, p.longitude, kind);
      if (mounted) toast(context, 'Obstacle signalé : visible par tous les utilisateurs pendant 3 h.');
      await refreshHazards();
      await fetchRoute(silent: true);
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  Future<void> hazardTap(Map<String, dynamic> h) async {
    final vote = await showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: Text('${kHazardLabels['${h['kind']}'] ?? 'Obstacle'} · il y a ${h['age_min']} min'),
        children: [
          SimpleDialogOption(onPressed: () => Navigator.pop(d, 'confirm'), child: const Text('Toujours là (confirmer)')),
          SimpleDialogOption(onPressed: () => Navigator.pop(d, 'dismiss'), child: const Text('Plus là (supprimer)')),
        ],
      ),
    );
    if (vote == null) return;
    try {
      await Repo.voteRoadHazard('${h['id']}', vote);
      await refreshHazards();
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final speed = ((me?.speed ?? 0) * 3.6);
    final eta = baseMin > 0 && totalKm > 0 && speed < 12 ? math.max(1, (baseMin * (remainKm / totalKm)).round()) : math.max(1, (remainKm / (speed >= 12 ? speed : 22) * 60).round());
    final step = steps.isNotEmpty && stepIdx < steps.length ? steps[stepIdx] : null;
    final dm = step == null || me == null ? 0.0 : distKm(me!.latitude, me!.longitude, stepPoint(step).latitude, stepPoint(step).longitude) * 1000;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title, style: TextStyle(fontWeight: FontWeight.w800, color: C.ink))),
      body: Stack(children: [
        FlutterMap(
          mapController: mc,
          options: MapOptions(
            initialCenter: LatLng(widget.destLat, widget.destLng),
            initialZoom: 14,
            onMapReady: () => ready = true,
            onPositionChanged: (cam, gesture) {
              if (gesture && follow) setState(() => follow = false);
            },
          ),
          children: [
            Mapbox.tiles(style: 'navigation'),
            Mapbox.attribution(),
            if (route.length > 1) PolylineLayer(polylines: traffic.isNotEmpty ? traffic : [Polyline(points: route, strokeWidth: 7, color: C.green, borderStrokeWidth: 2, borderColor: Colors.white)]),
            MarkerLayer(markers: [
              Marker(point: LatLng(widget.destLat, widget.destLng), width: 44, height: 44, child: const Icon(Icons.location_on, color: Color(0xFFE53935), size: 44)),
              for (final h in hazards)
                Marker(
                  point: LatLng((h['lat'] as num).toDouble(), (h['lng'] as num).toDouble()),
                  width: 38,
                  height: 38,
                  child: GestureDetector(
                    onTap: () => hazardTap(h),
                    child: Container(decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: C.terracotta, width: 3)), child: Icon(hazardIcon('${h['kind']}'), color: C.terracotta, size: 20)),
                  ),
                ),
              if (me != null)
                Marker(
                  point: LatLng(me!.latitude, me!.longitude),
                  width: 50,
                  height: 50,
                  child: me!.speed > 1 && me!.heading >= 0
                      ? Transform.rotate(angle: me!.heading * math.pi / 180, child: const Icon(Icons.navigation, color: Colors.blue, size: 40))
                      : Container(decoration: BoxDecoration(color: Colors.blue, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3))),
                ),
            ]),
          ],
        ),
        Positioned(
          top: 8,
          left: 8,
          right: 8,
          child: Column(children: [
            if (loading) const LinearProgressIndicator(),
            if (step != null && !arrived)
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: C.deep, borderRadius: BorderRadius.circular(16), boxShadow: const [BoxShadow(color: Color(0x44000000), blurRadius: 12)]),
                child: Row(children: [
                  Icon(stepIcon(step), color: Colors.white, size: 36),
                  const SizedBox(width: 10),
                  Expanded(child: Text('${dm < 1000 ? 'Dans ${(dm / 10).round() * 10} m' : 'Dans ${(dm / 1000).toStringAsFixed(1)} km'} · ${stepText(step)}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15))),
                ]),
              ),
            if (arrived) Container(width: double.infinity, padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: C.green, borderRadius: BorderRadius.circular(16)), child: const Text('Vous êtes arrivé à destination', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900))),
            if (note != null) Container(margin: const EdgeInsets.only(top: 6), padding: const EdgeInsets.all(8), decoration: BoxDecoration(color: C.tint, borderRadius: BorderRadius.circular(12)), child: Text(note!, style: TextStyle(color: C.terracotta, fontWeight: FontWeight.w700, fontSize: 12))),
          ]),
        ),
        Positioned(
          left: 12,
          bottom: 14,
          right: 80,
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(16), boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10)]),
            child: Text('${fmtKm(remainKm)} · ~$eta min${speed >= 3 ? ' · ${speed.round()} km/h' : ''}', style: TextStyle(fontWeight: FontWeight.w900, color: C.ink, fontSize: 16)),
          ),
        ),
        Positioned(
          right: 12,
          bottom: 14,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FloatingActionButton.small(heroTag: 'rep', backgroundColor: C.terracotta, onPressed: report, child: const Icon(Icons.report_problem_outlined, color: Colors.white)),
            const SizedBox(height: 8),
            FloatingActionButton.small(
              heroTag: 'fol',
              backgroundColor: C.card,
              onPressed: () {
                setState(() => follow = !follow);
                if (follow && me != null) mc.move(LatLng(me!.latitude, me!.longitude), math.max(mc.camera.zoom, 16));
              },
              child: Icon(follow ? Icons.gps_fixed : Icons.gps_not_fixed, color: C.green),
            ),
          ]),
        ),
      ]),
    );
  }
}
