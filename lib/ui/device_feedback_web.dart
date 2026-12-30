import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Vibration du navigateur mobile (Chrome Android) : motif en millisecondes.
Future<void> webVibrate(List<int> pattern) async {
  try {
    final nav = globalContext['navigator'] as JSObject?;
    if (nav == null) return;
    nav.callMethod<JSAny?>('vibrate'.toJS, [for (final v in pattern) v.toJS].toJS);
  } catch (_) {}
}
