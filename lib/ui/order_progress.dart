import '../mapbox.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'contacts_widget.dart';
import 'nav_screen.dart';
import 'order_details.dart';
import 'order_groups.dart';
import 'screens2.dart' show OrderProgress;
import 'widgets.dart';

/// Suivi de la progression d'une commande pour TOUS les rôles (client, vendeur, livreur) :
/// étapes, type et délai, carte en direct (boutique, destination, livreur), navigation dans la plateforme.
class OrderProgressScreen extends StatefulWidget {
  final String orderId;
  final String role; // customer | seller | courier
  const OrderProgressScreen(this.orderId, {super.key, this.role = 'customer'});
  @override
  State<OrderProgressScreen> createState() => _OrderProgressScreenState();
}

class _OrderProgressScreenState extends State<OrderProgressScreen> {
  Map<String, dynamic>? d;
  Map<String, dynamic>? courier;
  List<Polyline> traffic = [];
  int? etaMin;
  double? etaKm;
  String? error;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    load();
    timer = Timer.periodic(const Duration(seconds: 10), (_) => load());
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final r = await Repo.orderFullDetails(widget.orderId);
      Map<String, dynamic>? loc;
      if (r['mode'] == 'delivery' && widget.role != 'courier') {
        try {
          loc = await Repo.activeCourierLocation(widget.orderId);
        } catch (_) {}
      }
      var lines = <Polyline>[];
      int? eta;
      double? km;
      final cl = loc?['lat'] ?? loc?['latitude'];
      final cg = loc?['lng'] ?? loc?['longitude'];
      if (loc != null && cl != null && cg != null && r['lat'] != null) {
        try {
          // Trajet restant du livreur jusqu'au client, avec trafic en temps réel (Mapbox)
          final rts = await Mapbox.routes(LatLng((cl as num).toDouble(), (cg as num).toDouble()), LatLng((r['lat'] as num).toDouble(), (r['lng'] as num).toDouble()));
          lines = Mapbox.trafficLines(rts.first, width: 6);
          eta = ((rts.first['duration'] as num) / 60).round();
          km = (rts.first['distance'] as num) / 1000;
        } catch (_) {}
      }
      if (mounted) setState(() { d = r; courier = loc; traffic = lines; etaMin = eta; etaKm = km; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = Repo.err(e));
    }
  }

  void nav(num lat, num lng, String title) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => InAppNavScreen(destLat: lat.toDouble(), destLng: lng.toDouble(), title: title)));

  @override
  Widget build(BuildContext context) {
    final x = d;
    return Scaffold(
      appBar: AppBar(title: Text('Suivi de la commande', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink))),
      body: x == null
          ? (error != null ? EmptyState(title: 'Commande inaccessible', text: error!) : const Center(child: CircularProgressIndicator()))
          : Builder(builder: (_) {
              final shop = Map<String, dynamic>.from((x['shop'] as Map?) ?? const {});
              final delivery = x['mode'] == 'delivery';
              final status = '${x['status']}';
              final shopPt = shop['lat'] == null ? null : LatLng((shop['lat'] as num).toDouble(), (shop['lng'] as num).toDouble());
              final destPt = x['lat'] == null ? null : LatLng((x['lat'] as num).toDouble(), (x['lng'] as num).toDouble());
              final cLat = courier?['lat'] ?? courier?['latitude'];
              final cLng = courier?['lng'] ?? courier?['longitude'];
              final cPt = cLat == null || cLng == null ? null : LatLng((cLat as num).toDouble(), (cLng as num).toDouble());
              final center = cPt ?? destPt ?? shopPt;
              return ListView(padding: const EdgeInsets.all(14), children: [
                Card(color: C.card, child: Padding(padding: const EdgeInsets.all(14), child: OrderProgress(status: status, delivery: delivery))),
                Card(
                  color: C.card,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(x['speed'] == 'immediate' ? '⚡ Commande IMMÉDIATE' : 'Commande standard', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: C.ink)),
                      Text('Délai estimé : ~${_fmt(x['promised_minutes'] ?? shop['prep_minutes'] ?? 30)} (indicatif, sans garantie)', style: TextStyle(color: C.muted)),
                      Text('${shop['name'] ?? ''}${delivery ? ' → ${x['address'] ?? 'adresse du client'}' : ' · retrait en boutique'}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      if (x['weight_class'] != null) Text('Colis : ${weightLabel(x['weight_class'])}', style: TextStyle(color: C.muted)),
                    ]),
                  ),
                ),
                if (delivery && center != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: SizedBox(
                      height: 280,
                      child: FlutterMap(
                        options: MapOptions(initialCenter: center, initialZoom: 13),
                        children: [
                          Mapbox.tiles(style: 'streets'),
            Mapbox.attribution(),
                          MarkerLayer(markers: [
                            if (shopPt != null) Marker(point: shopPt, width: 40, height: 40, child: Icon(Icons.storefront, color: C.terracotta, size: 34)),
                            if (destPt != null) Marker(point: destPt, width: 40, height: 40, child: const Icon(Icons.location_on, color: Color(0xFFE53935), size: 40)),
                            if (cPt != null) Marker(point: cPt, width: 44, height: 44, child: Container(decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: Colors.blue, width: 3)), child: const Icon(Icons.two_wheeler, color: Colors.blue))),
                          ]),
                        ],
                      ),
                    ),
                  ),
                if (delivery)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Wrap(spacing: 8, runSpacing: 6, children: [
                      if (widget.role == 'courier' && shopPt != null) FilledButton.icon(onPressed: () => nav(shopPt.latitude, shopPt.longitude, 'Vers la boutique'), icon: const Icon(Icons.storefront_outlined), label: const Text('Naviguer vers la boutique')),
                      if (widget.role == 'courier' && destPt != null) FilledButton.icon(onPressed: () => nav(destPt.latitude, destPt.longitude, 'Vers le client'), icon: const Icon(Icons.navigation_outlined), label: const Text('Naviguer vers le client')),
                      if (widget.role != 'courier' && destPt != null) OutlinedButton.icon(onPressed: () => nav(destPt.latitude, destPt.longitude, 'Destination'), icon: const Icon(Icons.map_outlined), label: const Text('Voir l’itinéraire')),
                    ]),
                  ),
                if (etaMin != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('🛵 Livreur à ~$etaMin min · ${(etaKm ?? 0).toStringAsFixed(1)} km (trafic en temps réel)', style: TextStyle(fontWeight: FontWeight.w900, color: C.green, fontSize: 15))),
                if (delivery && courier == null && widget.role != 'courier') Padding(padding: const EdgeInsets.only(top: 6), child: Text('La position du livreur apparaît dès qu’il est en route.', style: TextStyle(color: C.muted, fontSize: 12))),
                ContactsCard(orderId: widget.orderId),
                OutlinedButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => OrderDetailsScreen(widget.orderId))), icon: const Icon(Icons.receipt_long_outlined), label: const Text('Détails de la commande')),
              ]);
            }),
    );
  }

  static String _fmt(Object? m) => fmtDuration(m is num ? m : (num.tryParse('$m') ?? 30));
}
