import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'data/repo.dart';
import 'theme.dart';
import 'ui/notif_router.dart' show appNavKey;
import 'ui/widgets.dart' show toast;

/// Verrouillage facultatif de l'application : code PIN (4 à 6 chiffres) OU schéma, + biométrie (empreinte / visage).
/// Le secret n'est jamais stocké en clair : seulement un hash salé (SHA-256) sur l'appareil.
class AppLock {
  static const _kType = 'lock.type', _kSalt = 'lock.salt', _kHash = 'lock.hash', _kBio = 'lock.bio', _kLen = 'lock.len';
  static final ValueNotifier<bool> enabled = ValueNotifier(false);
  static String type = 'pin'; // 'pin' | 'pattern'
  static int pinLen = 4;
  static bool bio = false;
  static String _salt = '', _hash = '';

  static Future<void> restore() async {
    try {
      final p = await SharedPreferences.getInstance();
      type = p.getString(_kType) ?? 'pin';
      _salt = p.getString(_kSalt) ?? '';
      _hash = p.getString(_kHash) ?? '';
      bio = p.getBool(_kBio) ?? false;
      pinLen = p.getInt(_kLen) ?? 4;
      enabled.value = _hash.isNotEmpty;
    } catch (_) {}
  }

  static String _digest(String secret, String salt) => sha256.convert(utf8.encode('$salt|$secret')).toString();

  static Future<void> set(String t, String secret, {bool useBio = false}) async {
    final rnd = math.Random.secure();
    final salt = base64UrlEncode(List<int>.generate(16, (_) => rnd.nextInt(256)));
    final p = await SharedPreferences.getInstance();
    type = t;
    _salt = salt;
    _hash = _digest(secret, salt);
    bio = useBio;
    pinLen = t == 'pin' ? secret.length : 4;
    await p.setString(_kType, t);
    await p.setString(_kSalt, _salt);
    await p.setString(_kHash, _hash);
    await p.setBool(_kBio, bio);
    await p.setInt(_kLen, pinLen);
    enabled.value = true;
  }

  static bool verify(String secret) => _hash.isNotEmpty && _digest(secret, _salt) == _hash;

  static Future<void> setBio(bool v) async {
    bio = v;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kBio, v);
  }

  static Future<void> disable() async {
    final p = await SharedPreferences.getInstance();
    for (final k in [_kType, _kSalt, _kHash, _kBio, _kLen]) {
      await p.remove(k);
    }
    _salt = '';
    _hash = '';
    bio = false;
    enabled.value = false;
  }

  static Future<bool> biometricAvailable() async {
    if (kIsWeb) return false;
    try {
      final a = LocalAuthentication();
      return await a.canCheckBiometrics && await a.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> biometricAuth() async {
    if (kIsWeb) return false;
    try {
      return await LocalAuthentication().authenticate(
        localizedReason: 'Déverrouillez HAITIKET',
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true),
      );
    } catch (_) {
      return false;
    }
  }
}

/// Enveloppe l'application : verrouille au démarrage et après 30 s en arrière-plan.
class AppLockGate extends StatefulWidget {
  final Widget child;
  const AppLockGate({super.key, required this.child});
  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  bool locked = AppLock.enabled.value;
  DateTime? pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLock.enabled.addListener(onEnabled);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppLock.enabled.removeListener(onEnabled);
    super.dispose();
  }

  void onEnabled() {
    if (!AppLock.enabled.value && locked && mounted) setState(() => locked = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) {
      pausedAt = DateTime.now();
    } else if (s == AppLifecycleState.resumed) {
      final t = pausedAt;
      pausedAt = null;
      if (AppLock.enabled.value && t != null && DateTime.now().difference(t) > const Duration(seconds: 30) && mounted) setState(() => locked = true);
    }
  }

  @override
  Widget build(BuildContext context) => Stack(children: [
        widget.child,
        if (locked) Positioned.fill(child: LockScreen(onUnlocked: () => setState(() => locked = false))),
      ]);
}

class LockScreen extends StatefulWidget {
  final VoidCallback onUnlocked;
  final bool cancellable;
  const LockScreen({super.key, required this.onUnlocked, this.cancellable = false});
  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  int fails = 0;
  DateTime? blockedUntil;
  Timer? ticker;
  String message = '';

  @override
  void initState() {
    super.initState();
    if (AppLock.bio) WidgetsBinding.instance.addPostFrameCallback((_) => tryBio());
  }

  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  bool get blocked => blockedUntil != null && DateTime.now().isBefore(blockedUntil!);

  Future<void> tryBio() async {
    if (await AppLock.biometricAuth() && mounted) widget.onUnlocked();
  }

  void attempt(String secret) {
    if (blocked) return;
    if (AppLock.verify(secret)) {
      widget.onUnlocked();
      return;
    }
    fails++;
    if (fails >= 5) {
      fails = 0;
      blockedUntil = DateTime.now().add(const Duration(seconds: 30));
      ticker?.cancel();
      ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {});
        if (!blocked) ticker?.cancel();
      });
      setState(() => message = 'Trop d’essais. Patientez 30 secondes.');
    } else {
      setState(() => message = 'Code incorrect (${5 - fails} essai(s) restant(s)).');
    }
  }

  Future<void> forgot() async {
    final navCtx = appNavKey.currentState?.overlay?.context ?? appNavKey.currentContext;
    if (navCtx == null) return;
    final ok = await showDialog<bool>(
      context: navCtx,
      builder: (d) => AlertDialog(
        title: const Text('Code oublié ?'),
        content: const Text('Vous allez être déconnecté et le verrouillage sera désactivé. Reconnectez-vous ensuite avec votre e-mail et votre mot de passe.'),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Se déconnecter'))],
      ),
    );
    if (ok != true) return;
    try {
      await Repo.signOut();
    } catch (_) {}
    await AppLock.disable();
    if (mounted) widget.onUnlocked();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.bg,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.lock_outline, size: 46, color: C.green),
                const SizedBox(height: 10),
                Text('HAITIKET est verrouillé', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: C.ink)),
                const SizedBox(height: 4),
                Text(AppLock.type == 'pin' ? 'Entrez votre code PIN' : 'Dessinez votre schéma', style: TextStyle(color: C.muted)),
                const SizedBox(height: 18),
                if (AppLock.type == 'pin')
                  PinPad(fixedLength: AppLock.pinLen, onSubmit: attempt, enabled: !blocked)
                else
                  PatternPad(enabled: !blocked, onDone: (p) {
                    if (p.length >= 4) {
                      attempt(p.join('-'));
                    } else if (p.isNotEmpty) {
                      setState(() => message = 'Reliez au moins 4 points.');
                    }
                  }),
                const SizedBox(height: 10),
                if (message.isNotEmpty) Text(blocked ? 'Réessayez dans ${blockedUntil!.difference(DateTime.now()).inSeconds + 1} s' : message, style: TextStyle(color: C.terracotta, fontWeight: FontWeight.w700)),
                if (AppLock.bio) TextButton.icon(onPressed: tryBio, icon: const Icon(Icons.fingerprint), label: const Text('Utiliser l’empreinte / le visage')),
                TextButton(onPressed: forgot, child: const Text('Code oublié ?')),
                if (widget.cancellable) TextButton(onPressed: () => Navigator.of(context).maybePop(), child: const Text('Annuler')),
              ]),
            ),
          ),
        ),
      );
}

/// Clavier numérique. fixedLength : validation automatique ; sinon bouton OK (4 à 6 chiffres).
class PinPad extends StatefulWidget {
  final int? fixedLength;
  final void Function(String) onSubmit;
  final bool enabled;
  const PinPad({super.key, this.fixedLength, required this.onSubmit, this.enabled = true});
  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> {
  String v = '';

  void press(String d) {
    if (!widget.enabled || v.length >= (widget.fixedLength ?? 6)) return;
    setState(() => v += d);
    if (widget.fixedLength != null && v.length == widget.fixedLength) {
      final s = v;
      Future.delayed(const Duration(milliseconds: 120), () {
        if (mounted) setState(() => v = '');
        widget.onSubmit(s);
      });
    }
  }

  Widget key(String label, VoidCallback f) => SizedBox(
        width: 74,
        height: 60,
        child: TextButton(onPressed: widget.enabled ? f : null, child: Text(label, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: C.ink))),
      );

  @override
  Widget build(BuildContext context) {
    final len = widget.fixedLength ?? 6;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < len; i++)
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 6),
            width: 14,
            height: 14,
            decoration: BoxDecoration(shape: BoxShape.circle, color: i < v.length ? C.green : Colors.transparent, border: Border.all(color: C.green, width: 2)),
          ),
      ]),
      const SizedBox(height: 16),
      for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']])
        Row(mainAxisSize: MainAxisSize.min, children: [for (final d in row) key(d, () => press(d))]),
      Row(mainAxisSize: MainAxisSize.min, children: [
        widget.fixedLength == null
            ? key('OK', () {
                if (v.length >= 4) {
                  final s = v;
                  setState(() => v = '');
                  widget.onSubmit(s);
                }
              })
            : const SizedBox(width: 74, height: 60),
        key('0', () => press('0')),
        key('⌫', () => setState(() => v = v.isEmpty ? v : v.substring(0, v.length - 1))),
      ]),
    ]);
  }
}

/// Schéma 3×3 : relier au moins 4 points.
class PatternPad extends StatefulWidget {
  final void Function(List<int>) onDone;
  final bool enabled;
  const PatternPad({super.key, required this.onDone, this.enabled = true});
  @override
  State<PatternPad> createState() => _PatternPadState();
}

class _PatternPadState extends State<PatternPad> {
  static const double size = 260;
  List<int> sel = [];
  Offset? cur;

  Offset center(int i) => Offset((i % 3 + 0.5) * size / 3, (i ~/ 3 + 0.5) * size / 3);

  void update(Offset p) {
    if (!widget.enabled) return;
    int? hit;
    for (var i = 0; i < 9; i++) {
      if ((p - center(i)).distance < size / 3 * 0.3) hit = i;
    }
    setState(() {
      cur = p;
      if (hit != null && !sel.contains(hit)) sel.add(hit);
    });
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onPanStart: (d) {
          sel = [];
          update(d.localPosition);
        },
        onPanUpdate: (d) => update(d.localPosition),
        onPanEnd: (_) {
          final r = List<int>.from(sel);
          setState(() {
            sel = [];
            cur = null;
          });
          widget.onDone(r);
        },
        child: Container(
          width: size,
          height: size,
          color: Colors.transparent,
          child: CustomPaint(painter: _PatternPainter(sel, cur, center, C.green, C.line)),
        ),
      );
}

class _PatternPainter extends CustomPainter {
  final List<int> sel;
  final Offset? cur;
  final Offset Function(int) center;
  final Color on, off;
  _PatternPainter(this.sel, this.cur, this.center, this.on, this.off);

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = on
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i + 1 < sel.length; i++) {
      canvas.drawLine(center(sel[i]), center(sel[i + 1]), line);
    }
    if (sel.isNotEmpty && cur != null) canvas.drawLine(center(sel.last), cur!, line);
    for (var i = 0; i < 9; i++) {
      final isOn = sel.contains(i);
      canvas.drawCircle(center(i), isOn ? 14 : 10, Paint()..color = isOn ? on : off);
    }
  }

  @override
  bool shouldRepaint(covariant _PatternPainter old) => true;
}

/// Réglages : activer / modifier / désactiver le verrouillage, activer la biométrie.
class AppLockSettingsScreen extends StatefulWidget {
  const AppLockSettingsScreen({super.key});
  @override
  State<AppLockSettingsScreen> createState() => _AppLockSettingsState();
}

class _AppLockSettingsState extends State<AppLockSettingsScreen> {
  bool bioOk = false;

  @override
  void initState() {
    super.initState();
    AppLock.biometricAvailable().then((v) {
      if (mounted) setState(() => bioOk = v);
    });
  }

  Future<bool> confirmCurrent() async {
    if (!AppLock.enabled.value) return true;
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => Builder(builder: (c) => LockScreen(cancellable: true, onUnlocked: () => Navigator.of(c).pop(true)))));
    return ok == true;
  }

  Future<void> setup(String type) async {
    if (!await confirmCurrent() || !mounted) return;
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => _SetupScreen(type: type)));
    if (done == true && mounted) {
      toast(context, 'Verrouillage activé.');
      setState(() {});
    }
  }

  Future<void> disable() async {
    if (!await confirmCurrent() || !mounted) return;
    await AppLock.disable();
    if (mounted) {
      toast(context, 'Verrouillage désactivé.');
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final on = AppLock.enabled.value;
    return Scaffold(
      appBar: AppBar(title: Text('Sécurité de l’application', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink))),
      body: ListView(padding: const EdgeInsets.all(18), children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: on ? C.mint : C.card, borderRadius: BorderRadius.circular(16), border: Border.all(color: C.line)),
          child: Row(children: [
            Icon(on ? Icons.lock : Icons.lock_open, color: on ? C.green : C.muted),
            const SizedBox(width: 10),
            Expanded(child: Text(on ? 'Verrouillage actif : ${AppLock.type == 'pin' ? 'code PIN' : 'schéma'}${AppLock.bio ? ' + biométrie' : ''}' : 'Verrouillage désactivé', style: const TextStyle(fontWeight: FontWeight.w800))),
          ]),
        ),
        const SizedBox(height: 8),
        Text('L’application se verrouille à l’ouverture et après 30 secondes en arrière-plan. Le code reste uniquement sur cet appareil.', style: TextStyle(color: C.muted, fontSize: 12)),
        const SizedBox(height: 14),
        ListTile(leading: Icon(Icons.pin_outlined, color: C.green), title: Text(on && AppLock.type == 'pin' ? 'Changer mon code PIN' : 'Utiliser un code PIN'), subtitle: const Text('4 à 6 chiffres'), onTap: () => setup('pin')),
        ListTile(leading: Icon(Icons.pattern, color: C.green), title: Text(on && AppLock.type == 'pattern' ? 'Changer mon schéma' : 'Utiliser un schéma'), subtitle: const Text('Relier au moins 4 points'), onTap: () => setup('pattern')),
        if (on && bioOk)
          SwitchListTile(
            secondary: Icon(Icons.fingerprint, color: C.green),
            title: const Text('Déverrouiller avec l’empreinte ou le visage'),
            value: AppLock.bio,
            onChanged: (v) async {
              if (v && !await AppLock.biometricAuth()) return;
              await AppLock.setBio(v);
              if (mounted) setState(() {});
            },
          ),
        if (on) ListTile(leading: const Icon(Icons.lock_open, color: Colors.redAccent), title: const Text('Désactiver le verrouillage', style: TextStyle(color: Colors.redAccent)), onTap: disable),
        if (kIsWeb) Padding(padding: const EdgeInsets.only(top: 10), child: Text('Sur la version web, seule la protection par code ou schéma est disponible (pas de biométrie).', style: TextStyle(color: C.muted, fontSize: 12))),
      ]),
    );
  }
}

class _SetupScreen extends StatefulWidget {
  final String type;
  const _SetupScreen({required this.type});
  @override
  State<_SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<_SetupScreen> {
  String? first;
  String msg = '';

  Future<void> got(String secret) async {
    if (first == null) {
      setState(() {
        first = secret;
        msg = '';
      });
      return;
    }
    if (first != secret) {
      setState(() {
        first = null;
        msg = 'Les deux saisies sont différentes. Recommencez.';
      });
      return;
    }
    await AppLock.set(widget.type, secret, useBio: AppLock.bio && AppLock.enabled.value);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.type == 'pin' ? 'Code PIN' : 'Schéma', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink))),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(first == null ? (widget.type == 'pin' ? 'Choisissez un code (4 à 6 chiffres)' : 'Dessinez votre schéma') : 'Confirmez', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: C.ink)),
              const SizedBox(height: 18),
              if (widget.type == 'pin')
                PinPad(key: ValueKey(first), onSubmit: got)
              else
                PatternPad(key: ValueKey(first), onDone: (p) {
                  if (p.length >= 4) {
                    got(p.join('-'));
                  } else if (p.isNotEmpty) {
                    setState(() => msg = 'Reliez au moins 4 points.');
                  }
                }),
              const SizedBox(height: 12),
              if (msg.isNotEmpty) Text(msg, style: TextStyle(color: C.terracotta, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
      );
}
