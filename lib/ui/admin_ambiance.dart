import 'package:flutter/material.dart';
import '../ambiance.dart';
import '../data/repo.dart';
import '../theme.dart';
import 'widgets.dart';

/// Administration : choisir l'ambiance de la plateforme (fêtes, saisons, événements), la programmer, l'aperçu en direct.
class AdminAmbianceScreen extends StatefulWidget {
  const AdminAmbianceScreen({super.key});
  @override
  State<AdminAmbianceScreen> createState() => _AdminAmbianceState();
}

class _AdminAmbianceState extends State<AdminAmbianceScreen> {
  bool loading = true, saving = false;
  bool enabled = false, walker = true, music = false, shuffle = false;
  String theme = 'noel';
  int intensity = 2;
  DateTime? starts, ends;
  final message = TextEditingController(), playlist = TextEditingController(), coupon = TextEditingController(), emojis = TextEditingController();

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    AmbianceController.refresh(); // quitte l'aperçu : revient à l'ambiance réellement publiée
    message.dispose();
    playlist.dispose();
    coupon.dispose();
    emojis.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final a = Ambiance.fromJson(await Repo.adminGetAmbiance());
      setState(() {
        enabled = a.enabled;
        theme = a.theme;
        intensity = a.intensity;
        walker = a.walker;
        music = a.music;
        shuffle = a.shuffle;
        message.text = a.message;
        playlist.text = a.playlist.join('\n');
        coupon.text = a.coupon;
        emojis.text = a.customEmojis.join(' ');
        starts = DateTime.tryParse(a.startsAt ?? '')?.toLocal();
        ends = DateTime.tryParse(a.endsAt ?? '')?.toLocal();
      });
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    if (mounted) setState(() => loading = false);
  }

  Ambiance build_(bool forceOn) => Ambiance(
        enabled: forceOn || enabled,
        theme: theme,
        message: message.text,
        intensity: intensity,
        walker: walker,
        music: music,
        shuffle: shuffle,
        playlist: playlist.text.split('\n').map((e) => e.trim()).where((e) => e.startsWith('http')).toList(),
        customEmojis: emojis.text.trim().isEmpty ? const [] : emojis.text.trim().split(RegExp(r'\s+')),
        coupon: coupon.text.trim().toUpperCase(),
        startsAt: starts?.toUtc().toIso8601String(),
        endsAt: ends?.toUtc().toIso8601String(),
      );

  Future<void> pick(bool isStart) async {
    final base = (isStart ? starts : ends) ?? DateTime.now();
    final d = await showDatePicker(context: context, initialDate: base, firstDate: DateTime(2024), lastDate: DateTime(2100));
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(base));
    final dt = DateTime(d.year, d.month, d.day, t?.hour ?? (isStart ? 0 : 23), t?.minute ?? (isStart ? 0 : 59));
    setState(() => isStart ? starts = dt : ends = dt);
  }

  String fmt(DateTime? d) => d == null ? 'Non définie' : '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  Future<void> save() async {
    setState(() => saving = true);
    try {
      await Repo.adminSetAmbiance(build_(false).toJson());
      if (mounted) toast(context, enabled ? 'Ambiance enregistrée et active (selon les dates).' : 'Ambiance enregistrée (désactivée).');
    } catch (e) {
      if (mounted) toast(context, Repo.err(e));
    }
    if (mounted) setState(() => saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = presetOf(theme);
    return Scaffold(
      appBar: AppBar(title: Text('Ambiances & animations', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink))),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(gradient: LinearGradient(colors: p.gradient), borderRadius: BorderRadius.circular(18)),
                child: Text('${p.emojis.take(4).join(' ')}  ${p.label}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16)),
              ),
              SwitchListTile(title: const Text('Ambiance active'), subtitle: const Text('Visible par tous les visiteurs, dans la période choisie.'), value: enabled, onChanged: (v) => setState(() => enabled = v)),
              DropdownButtonFormField<String>(
                value: theme,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Thème'),
                items: [for (final x in kAmbiancePresets) DropdownMenuItem(value: x.key, child: Text(x.label, overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => theme = v ?? theme),
              ),
              if (p.sober) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Thème sobre : l’application passe en gris, sans animation festive ni musique conseillée.', style: TextStyle(color: C.muted, fontSize: 12))),
              TextField(controller: message, maxLength: 140, decoration: InputDecoration(labelText: 'Message du bandeau (facultatif)', hintText: p.banner)),
              if (theme == 'custom') TextField(controller: emojis, decoration: const InputDecoration(labelText: 'Vos émojis, séparés par des espaces', hintText: '🎉 ✨ 🐼')),
              const SizedBox(height: 6),
              Text('Intensité des animations', style: TextStyle(fontWeight: FontWeight.w800, color: C.ink)),
              SegmentedButton<int>(segments: const [ButtonSegment(value: 1, label: Text('Légère')), ButtonSegment(value: 2, label: Text('Normale')), ButtonSegment(value: 3, label: Text('Forte'))], selected: {intensity}, onSelectionChanged: (v) => setState(() => intensity = v.first)),
              SwitchListTile(title: const Text('Animal / personnage qui traverse l’écran'), value: walker, onChanged: (v) => setState(() => walker = v)),
              ListTile(contentPadding: EdgeInsets.zero, title: const Text('Début'), subtitle: Text(fmt(starts)), trailing: Wrap(children: [if (starts != null) IconButton(onPressed: () => setState(() => starts = null), icon: const Icon(Icons.clear)), IconButton(onPressed: () => pick(true), icon: const Icon(Icons.event))])),
              ListTile(contentPadding: EdgeInsets.zero, title: const Text('Fin'), subtitle: Text(fmt(ends)), trailing: Wrap(children: [if (ends != null) IconButton(onPressed: () => setState(() => ends = null), icon: const Icon(Icons.clear)), IconButton(onPressed: () => pick(false), icon: const Icon(Icons.event))])),
              TextField(controller: coupon, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Code promo affiché dans le bandeau (facultatif)', helperText: 'Créez d’abord le coupon dans la section Coupons, puis recopiez son code ici.')),
              const Divider(height: 28),
              SwitchListTile(title: const Text('Musique d’ambiance'), subtitle: const Text('Le visiteur lance la musique lui-même avec le bouton ♪ (exigence des navigateurs et du respect de l’utilisateur).'), value: music, onChanged: (v) => setState(() => music = v)),
              if (music) ...[
                TextField(controller: playlist, minLines: 3, maxLines: 8, decoration: const InputDecoration(labelText: 'Liste de lecture : un lien MP3 (https) par ligne', helperText: 'Utilisez uniquement de la musique libre de droits ou dont vous avez la licence.')),
                SwitchListTile(title: const Text('Ordre aléatoire'), value: shuffle, onChanged: (v) => setState(() => shuffle = v)),
              ],
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: OutlinedButton.icon(onPressed: () { AmbianceController.preview(build_(true)); toast(context, 'Aperçu actif : revenez à l’accueil pour le voir.'); }, icon: const Icon(Icons.visibility_outlined), label: const Text('Aperçu'))),
                const SizedBox(width: 10),
                Expanded(child: FilledButton.icon(onPressed: saving ? null : save, icon: const Icon(Icons.save_outlined), label: Text(saving ? 'Enregistrement…' : 'Enregistrer'))),
              ]),
              const SizedBox(height: 24),
            ]),
    );
  }
}
