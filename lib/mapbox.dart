import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'theme.dart';

/// Mapbox pour TOUTES les cartes de HAITIKET : fonds de carte (clair, sombre, satellite, navigation avec trafic),
/// itinéraires avec trafic en temps réel (Directions API « driving-traffic »), obstacles à éviter, recherche d'adresses (Geocoding).
/// Le jeton « pk. » est un jeton PUBLIC conçu pour être dans l'application : restreignez-le par URL dans votre compte Mapbox.
class Mapbox {
  static const token = String.fromEnvironment(
    'MAPBOX_TOKEN',
    defaultValue: 'pk.eyJ1IjoibmFyY2lzc2VkYXZlMjAwMCIsImEiOiJjbXg5dmFvc3Awb213MnhvZ292NWo2MmF6In0.mMbN7PT5RI4YahcC3zJQQQ',
  );
  static bool get enabled => token.startsWith('pk.');
  static const _api = 'https://api.mapbox.com';

  /// style : streets (défaut, sombre en mode nuit) | satellite | navigation (trafic, clair/nuit)
  /// Sans jeton Mapbox : OpenStreetMap (plan) et Esri World Imagery (satellite, « œil de Dieu ») — gratuits.
  static TileLayer tiles({String style = 'streets'}) {
    if (!enabled) {
      if (style == 'satellite') {
        return TileLayer(
          urlTemplate: 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
          maxNativeZoom: 19,
          userAgentPackageName: 'com.haitiket.haitiket',
        );
      }
      return TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', maxNativeZoom: 19, userAgentPackageName: 'com.haitiket.haitiket');
    }
    final id = style == 'satellite'
        ? 'mapbox/satellite-streets-v12'
        : (style == 'navigation' ? (C.dark ? 'mapbox/navigation-night-v1' : 'mapbox/navigation-day-v1') : (C.dark ? 'mapbox/dark-v11' : 'mapbox/streets-v12'));
    return TileLayer(
      urlTemplate: '$_api/styles/v1/$id/tiles/512/{z}/{x}/{y}?access_token=$token',
      tileSize: 512,
      zoomOffset: -1,
      maxNativeZoom: 21,
      userAgentPackageName: 'com.haitiket.haitiket',
      panBuffer: 2,
      keepBuffer: 4,
    );
  }

  /// Mention légale obligatoire des cartes Mapbox / OpenStreetMap.
  static Widget attribution() => RichAttributionWidget(attributions: [TextSourceAttribution(enabled ? '© Mapbox' : 'Imagerie © Esri', prependCopyright: false), TextSourceAttribution('© OpenStreetMap contributors', prependCopyright: false), TextSourceAttribution('Itinéraires : Mapbox / OSRM / OpenRouteService', prependCopyright: false)]);

  /// Moteur d'itinéraire réellement utilisé lors du dernier calcul : 'mapbox' | 'osrm' | 'ors'.
  static String lastEngine = '';
  static const orsKey = String.fromEnvironment('ORS_KEY');

  /// Itinéraires routiers (le meilleur en premier). Chaîne de secours 100 % gratuite :
  /// 1) Mapbox « driving-traffic » (trafic en temps réel, obstacles évités) ; 2) OSRM public ; 3) OpenRouteService (clé facultative ORS_KEY).
  static Future<List<Map<String, dynamic>>> routes(LatLng from, LatLng to, {List<LatLng> avoid = const []}) async {
    if (enabled) {
      try {
        final r = await _mapboxRoutes(from, to, avoid: avoid);
        lastEngine = 'mapbox';
        return r;
      } catch (_) {/* repli */}
    }
    try {
      final r = await _osrmRoutes(from, to);
      lastEngine = 'osrm';
      return r;
    } catch (_) {/* repli */}
    if (orsKey.isNotEmpty) {
      final r = await _orsRoutes(from, to);
      lastEngine = 'ors';
      return r;
    }
    throw StateError('Aucun service d\'itinéraire disponible');
  }

  static Future<List<Map<String, dynamic>>> _mapboxRoutes(LatLng from, LatLng to, {List<LatLng> avoid = const []}) async {
    Future<Map<String, dynamic>> call(bool withExclude) async {
      final ex = withExclude && avoid.isNotEmpty ? '&exclude=${Uri.encodeComponent(avoid.take(50).map((p) => 'point(${p.longitude} ${p.latitude})').join(','))}' : '';
      final url = '$_api/directions/v5/mapbox/driving-traffic/${from.longitude},${from.latitude};${to.longitude},${to.latitude}'
          '?alternatives=true&geometries=geojson&overview=full&steps=true&annotations=congestion,duration&language=fr$ex&access_token=$token';
      final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
      return jsonDecode(r.body) as Map<String, dynamic>;
    }

    var d = await call(true);
    if (d['code'] != 'Ok' && avoid.isNotEmpty) d = await call(false); // repli : sans exclusion (les alternatives sont ensuite notées)
    if (d['code'] != 'Ok') throw StateError('${d['message'] ?? d['code']}');
    return [for (final r in (d['routes'] as List)) Map<String, dynamic>.from(r as Map)];
  }

  /// OSRM (OpenStreetMap) : même format que Mapbox Directions (geometry GeoJSON, legs/steps/maneuver).
  /// Le serveur de démonstration est gratuit mais sans garantie : pour un fort trafic, hébergez votre propre OSRM.
  static Future<List<Map<String, dynamic>>> _osrmRoutes(LatLng from, LatLng to) async {
    final url = 'https://router.project-osrm.org/route/v1/driving/${from.longitude},${from.latitude};${to.longitude},${to.latitude}'
        '?alternatives=true&geometries=geojson&overview=full&steps=true';
    final r = await http.get(Uri.parse(url), headers: {'User-Agent': 'HAITIKET/1.0 (com.haitiket.haitiket)'}).timeout(const Duration(seconds: 15));
    final d = jsonDecode(r.body) as Map<String, dynamic>;
    if (d['code'] != 'Ok') throw StateError('${d['message'] ?? d['code']}');
    return [for (final x in (d['routes'] as List)) Map<String, dynamic>.from(x as Map)];
  }

  /// OpenRouteService (GeoJSON) converti au format Mapbox/OSRM utilisé par l'application.
  static Future<List<Map<String, dynamic>>> _orsRoutes(LatLng from, LatLng to) async {
    final r = await http
        .post(
          Uri.parse('https://api.openrouteservice.org/v2/directions/driving-car/geojson'),
          headers: {'Authorization': orsKey, 'Content-Type': 'application/json'},
          body: jsonEncode({
            'coordinates': [
              [from.longitude, from.latitude],
              [to.longitude, to.latitude]
            ],
            'language': 'fr',
            'instructions': true,
          }),
        )
        .timeout(const Duration(seconds: 15));
    final d = jsonDecode(r.body) as Map<String, dynamic>;
    final feats = (d['features'] as List?) ?? const [];
    if (feats.isEmpty) throw StateError('ORS : aucun itinéraire');
    final out = <Map<String, dynamic>>[];
    for (final f in feats) {
      final g = f['geometry'] as Map;
      final coords = (g['coordinates'] as List);
      final sum = (f['properties']['summary'] as Map);
      final steps = <Map<String, dynamic>>[];
      for (final seg in (f['properties']['segments'] as List? ?? const [])) {
        for (final st in (seg['steps'] as List? ?? const [])) {
          final wp = (st['way_points'] as List?) ?? const [0, 0];
          final idx = (wp.first as num).toInt().clamp(0, coords.length - 1);
          final type = (st['type'] as num?)?.toInt() ?? 6;
          // Types ORS : 0 gauche, 1 droite, 2 franchement gauche, 3 franchement droite, 4 légèrement gauche, 5 légèrement droite, 6 tout droit, 10 arrivée, 11 départ, 12/13 keep.
          const mods = {0: 'left', 1: 'right', 2: 'sharp left', 3: 'sharp right', 4: 'slight left', 5: 'slight right', 6: 'straight', 7: 'straight', 8: 'straight', 9: 'uturn', 12: 'slight left', 13: 'slight right'};
          steps.add({
            'name': '${st['name'] ?? ''}',
            'distance': st['distance'],
            'duration': st['duration'],
            'maneuver': {
              'location': coords[idx],
              'type': type == 10 ? 'arrive' : (type == 11 ? 'depart' : 'turn'),
              'modifier': mods[type] ?? 'straight',
              'instruction': '${st['instruction'] ?? ''}',
            },
          });
        }
      }
      out.add({
        'geometry': {'type': 'LineString', 'coordinates': coords},
        'distance': sum['distance'],
        'duration': sum['duration'],
        'legs': [
          {'steps': steps}
        ],
      });
    }
    return out;
  }

  static List<LatLng> points(Map<String, dynamic> route) =>
      [for (final c in (route['geometry']['coordinates'] as List)) LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble())];

  static List<Map<String, dynamic>> steps(Map<String, dynamic> route) {
    final legs = (route['legs'] as List?) ?? const [];
    return [for (final l in legs) for (final x in (l['steps'] as List)) Map<String, dynamic>.from(x as Map)];
  }

  /// Tracé coloré selon la circulation en temps réel : vert fluide, orange modéré, rouge dense, rouge foncé bloqué.
  static List<Polyline> trafficLines(Map<String, dynamic> route, {double width = 7}) {
    final pts = points(route);
    final cong = <String>[];
    for (final l in (route['legs'] as List? ?? const [])) {
      final a = (l['annotation'] as Map?)?['congestion'] as List?;
      if (a != null) cong.addAll(a.map((e) => '$e'));
    }
    Color col(String c) {
      switch (c) {
        case 'moderate':
          return const Color(0xFFF2A23A);
        case 'heavy':
          return const Color(0xFFE5483B);
        case 'severe':
          return const Color(0xFF8E1B14);
        case 'low':
          return const Color(0xFF2FA46A);
        default:
          return const Color(0xFF3B82F6);
      }
    }

    if (cong.length != pts.length - 1 || pts.length < 2) return [Polyline(points: pts, strokeWidth: width, color: const Color(0xFF3B82F6), borderStrokeWidth: 2, borderColor: Colors.white)];
    final out = <Polyline>[];
    var start = 0;
    for (var i = 1; i <= cong.length; i++) {
      if (i == cong.length || cong[i] != cong[start]) {
        out.add(Polyline(points: pts.sublist(start, i + 1), strokeWidth: width, color: col(cong[start]), borderStrokeWidth: 2, borderColor: Colors.white));
        start = i;
      }
    }
    return out;
  }

  /// Recherche d'adresses et de lieux en Haïti (autocomplétion). Mapbox d'abord, puis Nominatim (OpenStreetMap, gratuit).
  static Future<List<MapboxPlace>> search(String query, {LatLng? near}) async {
    final q = query.trim();
    if (q.length < 3) return [];
    if (enabled) {
      final prox = near == null ? '' : '&proximity=${near.longitude},${near.latitude}';
      final url = '$_api/search/geocode/v6/forward?q=${Uri.encodeComponent(q)}&country=ht&language=fr&limit=6&autocomplete=true$prox&access_token=$token';
      try {
        final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
        final d = jsonDecode(r.body) as Map<String, dynamic>;
        final res = [
          for (final f in (d['features'] as List? ?? const []))
            MapboxPlace(
              name: '${f['properties']?['name'] ?? ''}',
              full: '${f['properties']?['full_address'] ?? f['properties']?['place_formatted'] ?? f['properties']?['name'] ?? ''}',
              point: LatLng(((f['geometry']['coordinates'] as List)[1] as num).toDouble(), ((f['geometry']['coordinates'] as List)[0] as num).toDouble()),
            )
        ];
        if (res.isNotEmpty) return res;
      } catch (_) {/* repli Nominatim */}
    }
    try {
      final url = 'https://nominatim.openstreetmap.org/search?format=jsonv2&countrycodes=ht&limit=6&accept-language=fr&q=${Uri.encodeComponent(q)}';
      final r = await http.get(Uri.parse(url), headers: {'User-Agent': 'HAITIKET/1.0 (com.haitiket.haitiket)'}).timeout(const Duration(seconds: 8));
      final l = jsonDecode(r.body) as List;
      return [
        for (final f in l)
          MapboxPlace(
            name: '${f['name'] ?? (f['display_name'] as String).split(',').first}',
            full: '${f['display_name']}',
            point: LatLng(double.parse('${f['lat']}'), double.parse('${f['lon']}')),
          )
      ];
    } catch (_) {
      return [];
    }
  }

  /// Diagnostic : teste le jeton sur les 3 services utilisés par l'application (fonds de carte, itinéraires, recherche).
  static Future<String> selfTest() async {
    if (!enabled) return "Aucun jeton Mapbox (pk.…) : les cartes utilisent OpenStreetMap, Esri, OSRM et Nominatim (gratuits).";
    final out = <String>[];
    Future<void> t(String name, String url, bool Function(http.Response) ok) async {
      try {
        final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
        final good = ok(r);
        out.add('${good ? '✔' : '✘'} $name (HTTP ${r.statusCode}${good ? '' : ' : ${_why(r)}'})');
      } catch (e) {
        out.add('✘ $name : réseau indisponible');
      }
    }

    await t('Fonds de carte', '$_api/styles/v1/mapbox/streets-v12/tiles/512/10/301/450?access_token=$token', (r) => r.statusCode == 200);
    await t('Itinéraires avec trafic', '$_api/directions/v5/mapbox/driving-traffic/-72.2850,18.5390;-72.3380,18.5440?geometries=geojson&access_token=$token', (r) => r.statusCode == 200 && jsonDecode(r.body)['code'] == 'Ok');
    await t("Recherche d'adresses", '$_api/search/geocode/v6/forward?q=Delmas&country=ht&limit=1&access_token=$token', (r) => r.statusCode == 200);
    await t('OSRM (secours gratuit)', 'https://router.project-osrm.org/route/v1/driving/-72.2850,18.5390;-72.3380,18.5440?overview=false', (r) => r.statusCode == 200 && jsonDecode(r.body)['code'] == 'Ok');
    return out.join('\n');
  }

  static String _why(http.Response r) {
    try {
      final d = jsonDecode(r.body);
      return '${d['message'] ?? d['code']}';
    } catch (_) {
      return 'réponse illisible';
    }
  }

  /// Adresse lisible d'un point GPS (Mapbox, sinon Nominatim).
  static Future<String?> reverse(LatLng p) async {
    if (enabled) {
      final url = '$_api/search/geocode/v6/reverse?longitude=${p.longitude}&latitude=${p.latitude}&language=fr&limit=1&access_token=$token';
      try {
        final r = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
        final d = jsonDecode(r.body) as Map<String, dynamic>;
        final f = (d['features'] as List?)?.firstOrNull;
        final t = f == null ? null : '${f['properties']?['full_address'] ?? f['properties']?['name'] ?? ''}';
        if (t != null && t.isNotEmpty) return t;
      } catch (_) {/* repli Nominatim */}
    }
    try {
      final url = 'https://nominatim.openstreetmap.org/reverse?format=jsonv2&accept-language=fr&lat=${p.latitude}&lon=${p.longitude}';
      final r = await http.get(Uri.parse(url), headers: {'User-Agent': 'HAITIKET/1.0 (com.haitiket.haitiket)'}).timeout(const Duration(seconds: 8));
      final d = jsonDecode(r.body) as Map<String, dynamic>;
      final t = '${d['display_name'] ?? ''}';
      return t.isEmpty ? null : t;
    } catch (_) {
      return null;
    }
  }
}

class MapboxPlace {
  final String name, full;
  final LatLng point;
  const MapboxPlace({required this.name, required this.full, required this.point});
}
