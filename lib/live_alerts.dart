import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'ui/feedback_sound.dart';
import 'ui/notif_router.dart';

/// Alertes en direct : dès qu'une notification importante arrive (mission, offre, collecte / remise confirmée),
/// l'appareil bipe et vibre et une bannière « Ouvrir » mène à la bonne page. Les deux côtés d'une remise sont prévenus.
class LiveAlerts {
  static RealtimeChannel? _channel;
  static String? _uid;
  static bool _listening = false;

  static void start() {
    final c = Supabase.instance.client;
    if (!_listening) {
      _listening = true;
      c.auth.onAuthStateChange.listen((_) => _bind());
    }
    _bind();
  }

  static void _bind() {
    final c = Supabase.instance.client;
    final u = c.auth.currentUser;
    if (u?.id == _uid) return;
    _channel?.unsubscribe();
    _channel = null;
    _uid = u?.id;
    if (u == null) return;
    _channel = c
        .channel('live-alerts-${u.id}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: u.id),
          callback: (payload) {
            final r = payload.newRecord;
            final kind = '${r['kind']}';
            if (!const ['handover', 'offer', 'job', 'order'].contains(kind)) return;
            final ctx = appNavKey.currentContext;
            if (ctx == null) return;
            final title = '${r['title'] ?? 'Notification'}';
            if (kind == 'handover') {
              Confirm.flash(ctx, title);
            } else {
              Confirm.beep();
            }
            ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(SnackBar(
              duration: const Duration(seconds: 8),
              content: Text('$title${r['body'] != null ? '\n${r['body']}' : ''}'),
              action: SnackBarAction(label: 'Ouvrir', onPressed: () => openNotificationTarget(kind: kind, ref: r['ref']?.toString(), link: r['link_url']?.toString())),
            ));
          },
        )
        .subscribe();
  }
}
