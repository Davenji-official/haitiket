import 'dart:math' as math;
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'device_feedback_stub.dart' if (dart.library.js_interop) 'device_feedback_web.dart';

/// Retour de confirmation : SON (double bip généré, fonctionne sur le web et sur mobile) + VIBRATION (mobile et navigateur mobile).
class Confirm {
  static AudioPlayer? _player;
  static Uint8List? _wav;

  static Uint8List _tone() {
    const rate = 22050;
    final samples = <int>[];
    void tone(double hz, double seconds) {
      final n = (rate * seconds).round();
      for (var i = 0; i < n; i++) {
        final fade = i > n * 0.7 ? (n - i) / (n * 0.3) : 1.0;
        samples.add((math.sin(2 * math.pi * hz * i / rate) * 0.6 * fade * 32767).round());
      }
    }

    void silence(double seconds) => samples.addAll(List<int>.filled((rate * seconds).round(), 0));
    tone(880, 0.12);
    silence(0.05);
    tone(1175, 0.2);
    final data = ByteData(44 + samples.length * 2);
    void str(int o, String s) {
      for (var i = 0; i < s.length; i++) {
        data.setUint8(o + i, s.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    data.setUint32(4, 36 + samples.length * 2, Endian.little);
    str(8, 'WAVEfmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little);
    data.setUint16(22, 1, Endian.little);
    data.setUint32(24, rate, Endian.little);
    data.setUint32(28, rate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    str(36, 'data');
    data.setUint32(40, samples.length * 2, Endian.little);
    for (var i = 0; i < samples.length; i++) {
      data.setInt16(44 + i * 2, samples[i], Endian.little);
    }
    return data.buffer.asUint8List();
  }

  static Future<void> vibrate() async {
    webVibrate(const [200, 100, 200, 100, 300]);
    try {
      await HapticFeedback.vibrate();
      await Future<void>.delayed(const Duration(milliseconds: 160));
      await HapticFeedback.heavyImpact();
      await Future<void>.delayed(const Duration(milliseconds: 160));
      await HapticFeedback.vibrate();
    } catch (_) {}
  }

  static Future<void> beep() async {
    vibrate();
    try {
      await SystemSound.play(SystemSoundType.click);
    } catch (_) {}
    try {
      _player ??= AudioPlayer();
      await _player!.play(BytesSource(_wav ??= _tone()));
    } catch (_) {}
  }

  /// Affiche une coche verte qui se referme toute seule après ~1,6 s, avec son et vibration.
  static Future<void> flash(BuildContext context, String message) async {
    beep();
    if (!context.mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (d) {
        Future.delayed(const Duration(milliseconds: 1600), () {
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
