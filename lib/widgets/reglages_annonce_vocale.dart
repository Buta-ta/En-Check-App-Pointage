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

    final voixMemorisee = _trouverVoix(
      voix,
      reglage.voix?.id,
      ancienneVoix: reglage.voix,
    );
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

  Future<void> _chargerVoix() async {
    final ancienneVoix = _voixChoisie;
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    final voix = await _service.voixDisponibles(_langue);
    if (!mounted) return;
    final choix = _trouverVoix(voix, ancienneVoix?.id) ??
        (voix.isEmpty ? null : voix.first);
    setState(() {
      _voix = voix;
      _voixChoisie = choix;
      _chargement = false;
      _erreur = voix.isEmpty ? _messageAucuneVoix(_langue) : null;
    });
    await _service.enregistrerLangueEtVoix(_langue, choix);
  }

  Future<void> _choisirLangue(String langue) async {
    if (langue == _langue) return;
    setState(() => _langue = langue);
    await _chargerVoix();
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
    String? identifiant, {
    VoixDisponible? ancienneVoix,
  }) {
    if (identifiant == null) return null;
    for (final option in voix) {
      if (option.id == identifiant) return option;
    }
    // Compatibilité avec les préférences enregistrées avant la prise en
    // charge des identifiants de variantes (même voix nom + locale).
    final memorisee = ancienneVoix ?? _voixChoisie;
    if (memorisee != null) {
      for (final option in voix) {
        if (option.nom == memorisee.nom &&
            option.locale == memorisee.locale &&
            (memorisee.qualite == null ||
                option.qualite == memorisee.qualite)) {
          return option;
        }
      }
    }
    return null;
  }

  String _messageAucuneVoix(String langue) => langue == 'en'
      ? 'No English voice is available on this tablet. Install or enable an English voice in the device settings.'
      : 'Aucune voix française n’est disponible. Activez-en une dans les paramètres de synthèse vocale de la tablette.';

  String _libelleVoix(VoixDisponible voix) {
    final doublons = _voix
        .where((autre) => autre.nom == voix.nom && autre.locale == voix.locale)
        .length;
    final variante = doublons > 1 && voix.qualite != null
        ? ' · ${_nomQualite(voix.qualite!)}'
        : '';
    return '${voix.nom}$variante · ${voix.locale}';
  }

  String _nomQualite(String qualite) {
    switch (qualite.toLowerCase()) {
      case 'premium':
      case '3':
        return 'Premium';
      case 'enhanced':
      case '2':
        return 'Améliorée';
      case 'default':
      case '1':
        return 'Standard';
      default:
        return qualite;
    }
  }

  @override
  Widget build(BuildContext context) {
    final idVoix = _voixChoisie?.id;
    final couleurTexte = EnCheckColors.brunProfond;
    final couleurSecondaire = EnCheckColors.texteSecondaire;

    return Container(
      key: const Key('reglages-annonce-vocale'),
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: EnCheckColors.carteClaire,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: EnCheckColors.bordureClaire),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.record_voice_over,
                  color: EnCheckColors.terreChaude, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Voix de bienvenue',
                      style: TextStyle(
                        color: couleurTexte,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Choisissez et écoutez une voix disponible sur cette tablette.',
                      style: TextStyle(color: couleurSecondaire, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: EnCheckColors.bordureClaire),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Annonce après un pointage réussi',
                      style: TextStyle(
                        color: couleurTexte,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _active ? 'Activée sur cette tablette' : 'Désactivée',
                      style: TextStyle(color: couleurSecondaire, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                key: const Key('annonce-vocale-active'),
                value: _active,
                onChanged: _chargement ? null : _changerActivation,
                activeTrackColor: EnCheckColors.succes,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Langue de l’annonce',
            style: TextStyle(
              color: couleurTexte,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 7),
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
            style: ButtonStyle(
              foregroundColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected)
                      ? EnCheckColors.brunProfond
                      : EnCheckColors.textePrincipal),
              backgroundColor: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected)
                      ? EnCheckColors.orClair
                      : Colors.white),
              textStyle: WidgetStateProperty.all(
                const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              side: WidgetStateProperty.all(
                const BorderSide(color: EnCheckColors.bordureClaire),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  _chargement
                      ? 'Recherche des voix…'
                      : '${_voix.length} ${_voix.length == 1 ? 'voix disponible' : 'voix disponibles'}',
                  style: TextStyle(
                    color: couleurSecondaire,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              IconButton(
                key: const Key('annonce-vocale-actualiser'),
                tooltip: 'Actualiser les voix de la tablette',
                onPressed: _chargement ? null : () => _chargerVoix(),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.refresh, size: 19),
                color: EnCheckColors.terreChaude,
              ),
            ],
          ),
          if (_chargement)
            Text(
              'La liste peut dépendre des voix installées dans les paramètres de la tablette.',
              style: TextStyle(color: couleurSecondaire, fontSize: 11),
            )
          else if (_voix.isNotEmpty)
            DropdownButtonFormField<String>(
              key: const Key('annonce-vocale-voix'),
              value: idVoix,
              isExpanded: true,
              dropdownColor: Colors.white,
              style: TextStyle(color: couleurTexte, fontSize: 14),
              iconEnabledColor: EnCheckColors.terreChaude,
              decoration: InputDecoration(
                labelText: 'Voix',
                labelStyle: TextStyle(color: couleurSecondaire, fontSize: 13),
                floatingLabelStyle: const TextStyle(
                  color: EnCheckColors.terreChaude,
                  fontWeight: FontWeight.w600,
                ),
                filled: true,
                fillColor: Colors.white,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide:
                      const BorderSide(color: EnCheckColors.bordureClaire),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide:
                      const BorderSide(color: EnCheckColors.terreChaude),
                ),
              ),
              items: [
                for (final voix in _voix)
                  DropdownMenuItem<String>(
                    value: voix.id,
                    child: Text(
                      _libelleVoix(voix),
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
          if (!_chargement && _voix.length == 1) ...[
            const SizedBox(height: 5),
            Text(
              'Une seule voix ${_langue == 'fr' ? 'française' : 'anglaise'} est exposée par la tablette. '
              'Installez-en d’autres dans ses paramètres de synthèse vocale, puis actualisez la liste.',
              style: TextStyle(color: couleurSecondaire, fontSize: 11),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('annonce-vocale-tester'),
              onPressed: _chargement || _voixChoisie == null || _lectureEnCours
                  ? null
                  : _testerVoix,
              style: OutlinedButton.styleFrom(
                foregroundColor: EnCheckColors.terreChaude,
                side: const BorderSide(color: EnCheckColors.orDoux),
                minimumSize: const Size.fromHeight(44),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: Icon(
                _lectureEnCours ? Icons.hourglass_top : Icons.volume_up_outlined,
              ),
              label: Text(_lectureEnCours ? 'Lecture…' : 'Écouter un exemple'),
            ),
          ),
          if (_erreur != null && _voix.isNotEmpty) ...[
            const SizedBox(height: 7),
            Text(
              _erreur!,
              style: const TextStyle(color: EnCheckColors.erreur, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}
