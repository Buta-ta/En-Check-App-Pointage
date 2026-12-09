import 'package:flutter/material.dart';

import '../services/annonce_vocale_service.dart';
import '../theme/app_theme.dart';

/// Réglage et audition des annonces vocales, enregistré localement sur la
/// tablette (aucune configuration côté entreprise / administrateur).
class ReglagesAnnonceVocale extends StatefulWidget {
  const ReglagesAnnonceVocale({super.key});

  @override
  State<ReglagesAnnonceVocale> createState() => _ReglagesAnnonceVocaleState();
}

class _ReglagesAnnonceVocaleState extends State<ReglagesAnnonceVocale> {
  final AnnonceVocaleService _service = AnnonceVocaleService.instance;
  bool _chargement = true;
  bool _active = false;
  bool _lectureEnCours = false;
  String _langue = 'fr';
  List<VoixDisponible> _voix = const [];
  VoixDisponible? _voixChoisie;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    final reglage = await _service.chargerReglage();
    final voix = await _service.voixDisponibles(reglage.langue);
    if (!mounted) return;

    final voixMemorisee = _trouverVoix(voix, reglage.voix?.id);
    final choix = voixMemorisee ?? (voix.isEmpty ? null : voix.first);
    setState(() {
      _active = reglage.active;
      _langue = reglage.langue;
      _voix = voix;
      _voixChoisie = choix;
      _chargement = false;
      _erreur = voix.isEmpty ? _messageAucuneVoix(reglage.langue) : null;
    });
    if (voixMemorisee == null && choix != null) {
      await _service.enregistrerLangueEtVoix(reglage.langue, choix);
    }
  }

  Future<void> _choisirLangue(String langue) async {
    if (langue == _langue) return;
    setState(() {
      _langue = langue;
      _chargement = true;
      _erreur = null;
    });
    final voix = await _service.voixDisponibles(langue);
    if (!mounted) return;
    final choix = voix.isEmpty ? null : voix.first;
    setState(() {
      _voix = voix;
      _voixChoisie = choix;
      _chargement = false;
      _erreur = voix.isEmpty ? _messageAucuneVoix(langue) : null;
    });
    await _service.enregistrerLangueEtVoix(langue, choix);
  }

  Future<void> _choisirVoix(String? id) async {
    if (id == null) return;
    final choix = _trouverVoix(_voix, id);
    if (choix == null) return;
    setState(() {
      _voixChoisie = choix;
      _erreur = null;
    });
    await _service.enregistrerLangueEtVoix(_langue, choix);
  }

  Future<void> _changerActivation(bool valeur) async {
    if (valeur && _voix.isEmpty) return;
    setState(() => _active = valeur);
    await _service.enregistrerActivation(valeur);
  }

  Future<void> _testerVoix() async {
    final voix = _voixChoisie;
    if (_chargement || voix == null || _lectureEnCours) return;
    setState(() {
      _lectureEnCours = true;
      _erreur = null;
    });
    try {
      await _service.tester(langue: _langue, voix: voix);
    } catch (_) {
      if (mounted) {
        setState(() => _erreur =
            'La tablette n’a pas pu lire cette voix. Vérifiez le volume et les voix installées.');
      }
    } finally {
      if (mounted) setState(() => _lectureEnCours = false);
    }
  }

  VoixDisponible? _trouverVoix(
    List<VoixDisponible> voix,
    String? identifiant,
  ) {
    if (identifiant == null) return null;
    for (final option in voix) {
      if (option.id == identifiant) return option;
    }
    return null;
  }

  String _messageAucuneVoix(String langue) => langue == 'en'
      ? 'No English voice is available on this tablet. Install or enable an English voice in the device settings.'
      : 'Aucune voix française disponible. Installez ou activez une voix française dans les paramètres de la tablette.';

  @override
  Widget build(BuildContext context) {
    final idVoix = _voixChoisie?.id;
    return Card(
      key: const Key('reglages-annonce-vocale'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: const Color(0xFFF8F5EE),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: EnCheckColors.brunProfond.withOpacity(0.12)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.record_voice_over,
                    color: EnCheckColors.terreChaude, size: 21),
                SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Voix de bienvenue',
                    style: TextStyle(
                      color: EnCheckColors.brunProfond,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            const Text(
              'Testez les voix disponibles sur cette tablette et choisissez la plus naturelle.',
              style: TextStyle(color: EnCheckColors.gris, fontSize: 12),
            ),
            SwitchListTile.adaptive(
              key: const Key('annonce-vocale-active'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Annoncer le pointage à voix haute'),
              subtitle: Text(_active ? 'Activée sur cette tablette' : 'Désactivée'),
              value: _active,
              onChanged: _chargement ? null : _changerActivation,
              activeColor: EnCheckColors.succes,
            ),
            SegmentedButton<String>(
              key: const Key('annonce-vocale-langue'),
              segments: const [
                ButtonSegment<String>(
                  value: 'fr',
                  label: Text('Français'),
                  icon: Icon(Icons.language),
                ),
                ButtonSegment<String>(
                  value: 'en',
                  label: Text('English'),
                  icon: Icon(Icons.language),
                ),
              ],
              selected: {_langue},
              onSelectionChanged: _chargement
                  ? null
                  : (selection) => _choisirLangue(selection.first),
              showSelectedIcon: false,
            ),
            const SizedBox(height: 10),
            if (_chargement)
              const LinearProgressIndicator(minHeight: 2)
            else if (_voix.isNotEmpty)
              DropdownButtonFormField<String>(
                key: const Key('annonce-vocale-voix'),
                value: idVoix,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Voix disponible sur cette tablette',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  for (final voix in _voix)
                    DropdownMenuItem<String>(
                      value: voix.id,
                      child: Text(
                        '${voix.nom} · ${voix.locale}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _choisirVoix,
              )
            else
              Text(
                _erreur ?? _messageAucuneVoix(_langue),
                key: const Key('annonce-vocale-sans-voix'),
                style: const TextStyle(color: EnCheckColors.erreur, fontSize: 12),
              ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                key: const Key('annonce-vocale-tester'),
                onPressed: _chargement || _voixChoisie == null || _lectureEnCours
                    ? null
                    : _testerVoix,
                icon: _lectureEnCours
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.volume_up_outlined),
                label: Text(_lectureEnCours ? 'Lecture…' : 'Écouter un exemple'),
              ),
            ),
            if (_erreur != null && _voix.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _erreur!,
                style: const TextStyle(color: EnCheckColors.erreur, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
