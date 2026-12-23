import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Retour de confirmation : vibration + son système (Android). Sur le web, seul le visuel est affiché.
class Confirm {
  static Future<void> beep() async {
    try {
      await SystemSound.play(SystemSoundType.click);
      await HapticFeedback.mediumImpact();
      await Future<void>.delayed(const Duration(milliseconds: 140));
      await SystemSound.play(SystemSoundType.click);
    } catch (_) {}
  }

  /// Affiche une coche verte qui se referme toute seule après ~1,4 s.
  static Future<void> flash(BuildContext context, String message) async {
    beep();
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (d) {
        Future.delayed(const Duration(milliseconds: 1400), () {
          if (d.mounted) Navigator.of(d).maybePop();
        });
        return AlertDialog(
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.check_circle, color: Color(0xFF1B7F4C), size: 72),
            const SizedBox(height: 8),
            Text(message, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
          ]),
        );
      },
    );
  }
}
