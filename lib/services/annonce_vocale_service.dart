import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Voix trouvée dans le moteur de synthèse installé sur cette tablette.
class VoixDisponible {
  const VoixDisponible({
    required this.nom,
    required this.locale,
    this.identifiant,
    this.qualite,
  });

  final String nom;
  final String locale;
  final String? identifiant;
  final String? qualite;

  // iOS peut exposer plusieurs voix de même nom et locale (qualités/variantes
  // distinctes). Son identifiant système permet de les garder sélectionnables.
  String get id => identifiant == null || identifiant!.isEmpty
      ? '$locale::$nom'
      : '$locale::$nom::$identifiant';

  Map<String, String> toTtsMap() => {
        'name': nom,
        'locale': locale,
        if (identifiant != null && identifiant!.isNotEmpty)
          'identifier': identifiant!,
      };

  static List<VoixDisponible> filtrerPourLangue(
    Iterable<dynamic> voix, {
    required String langue,
  }) {
    final prefixe = langue.toLowerCase();
    final resultat = <VoixDisponible>[];
    final identifiants = <String>{};

    for (final item in voix) {
      if (item is! Map) continue;
      final nom = item['name']?.toString().trim() ?? '';
      final locale = (item['locale'] ?? item['lang'])?.toString().trim() ?? '';
      final identifiant = item['identifier']?.toString().trim();
      final qualite = item['quality']?.toString().trim();
      if (nom.isEmpty || !locale.toLowerCase().startsWith(prefixe)) continue;
      final voix = VoixDisponible(
        nom: nom,
        locale: locale,
        identifiant: identifiant?.isEmpty == true ? null : identifiant,
        qualite: qualite?.isEmpty == true ? null : qualite,
      );
      if (identifiants.add(voix.id)) resultat.add(voix);
    }

    resultat.sort((a, b) {
      final localeCompare = a.locale.compareTo(b.locale);
      if (localeCompare != 0) return localeCompare;
      final nomCompare = a.nom.compareTo(b.nom);
      if (nomCompare != 0) return nomCompare;
      return (a.qualite ?? '').compareTo(b.qualite ?? '');
    });
    return resultat;
  }
}

class ReglageAnnonceVocale {
  const ReglageAnnonceVocale({
    required this.active,
    required this.langue,
    this.voix,
  });

  final bool active;
  final String langue; // 'fr' ou 'en'
  final VoixDisponible? voix;
}

/// Synthèse vocale locale : aucun nom ni pointage n'est envoyé à un service
/// distant. Les réglages sont stockés dans les préférences de cette tablette.
class AnnonceVocaleService {
  AnnonceVocaleService._();

  static final AnnonceVocaleService instance = AnnonceVocaleService._();

  static const String _cleActive = 'pointage_annonce_vocale_active_v1';
  static const String _cleLangue = 'pointage_annonce_vocale_langue_v1';
  static const String _cleNomVoix = 'pointage_annonce_vocale_nom_v1';
  static const String _cleLocaleVoix = 'pointage_annonce_vocale_locale_v1';
  static const String _cleIdentifiantVoix =
      'pointage_annonce_vocale_identifiant_v1';
  static const String _cleQualiteVoix = 'pointage_annonce_vocale_qualite_v1';

  final FlutterTts _tts = FlutterTts();

  Future<ReglageAnnonceVocale> chargerReglage() async {
    final prefs = await SharedPreferences.getInstance();
    final langue = prefs.getString(_cleLangue) == 'en' ? 'en' : 'fr';
    final nom = prefs.getString(_cleNomVoix);
    final locale = prefs.getString(_cleLocaleVoix);
    return ReglageAnnonceVocale(
      active: prefs.getBool(_cleActive) ?? false,
      langue: langue,
      voix: nom == null || locale == null
          ? null
          : VoixDisponible(
              nom: nom,
              locale: locale,
              identifiant: prefs.getString(_cleIdentifiantVoix),
              qualite: prefs.getString(_cleQualiteVoix),
            ),
    );
  }

  /// Certaines tablettes Chrome ne publient la liste qu'après le démarrage du
  /// moteur vocal ; on la relit brièvement avant d'annoncer qu'elle est vide.
  Future<List<VoixDisponible>> voixDisponibles(String langue) async {
    for (var tentative = 0; tentative < 5; tentative++) {
      try {
        final dynamic disponibles = await _tts.getVoices;
        if (disponibles is List) {
          final trouvees = VoixDisponible.filtrerPourLangue(
            disponibles,
            langue: langue,
          );
          if (trouvees.isNotEmpty) return trouvees;
        }
      } catch (error) {
        debugPrint('Voix système indisponibles : $error');
        return const [];
      }
      if (tentative < 4) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    return const [];
  }

  Future<void> enregistrerActivation(bool active) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_cleActive, active);
  }

  Future<void> enregistrerLangueEtVoix(
    String langue,
    VoixDisponible? voix,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cleLangue, langue == 'en' ? 'en' : 'fr');
    if (voix == null) {
      await prefs.remove(_cleNomVoix);
      await prefs.remove(_cleLocaleVoix);
      await prefs.remove(_cleIdentifiantVoix);
      await prefs.remove(_cleQualiteVoix);
    } else {
      await prefs.setString(_cleNomVoix, voix.nom);
      await prefs.setString(_cleLocaleVoix, voix.locale);
      if (voix.identifiant == null) {
        await prefs.remove(_cleIdentifiantVoix);
      } else {
        await prefs.setString(_cleIdentifiantVoix, voix.identifiant!);
      }
      if (voix.qualite == null) {
        await prefs.remove(_cleQualiteVoix);
      } else {
        await prefs.setString(_cleQualiteVoix, voix.qualite!);
      }
    }
  }

  static String phraseSucces({
    required String prenom,
    required String typePointage,
    required String langue,
  }) {
    final nom = prenom.trim();
    if (langue == 'en') {
      return typePointage == 'in'
          ? 'Good morning${nom.isEmpty ? '' : ', $nom'}.'
          : 'Goodbye${nom.isEmpty ? '' : ', $nom'}.';
    }
    return typePointage == 'in'
        ? 'Bonjour${nom.isEmpty ? '' : ', $nom'}.'
        : 'Au revoir${nom.isEmpty ? '' : ', $nom'}.';
  }

  Future<void> tester({
    required String langue,
    VoixDisponible? voix,
  }) async {
    final exemple = langue == 'en'
        ? 'Hello, this is the selected voice.'
        : 'Bonjour, voici la voix sélectionnée.';
    await _parler(exemple, langue: langue, voix: voix);
  }

  /// N'annonce qu'après l'enregistrement local / la confirmation de succès.
  Future<void> annoncerSucces({
    required String prenom,
    required String typePointage,
  }) async {
    try {
      final reglage = await chargerReglage();
      if (!reglage.active) return;
      final phrase = phraseSucces(
        prenom: prenom,
        typePointage: typePointage,
        langue: reglage.langue,
      );
      await _parler(
        phrase,
        langue: reglage.langue,
        voix: reglage.voix,
      );
    } catch (error) {
      // La voix est facultative et ne doit jamais empêcher un pointage.
      debugPrint('Annonce vocale du pointage ignorée : $error');
    }
  }

  Future<void> _parler(
    String texte, {
    required String langue,
    VoixDisponible? voix,
  }) async {
    final locale = voix?.locale ?? (langue == 'en' ? 'en-US' : 'fr-FR');
    try {
      await _tts.stop();
      await _tts.setVolume(1.0);
      await _tts.setSpeechRate(0.48);
      await _tts.setPitch(1.0);
      await _tts.setLanguage(locale);
      if (voix != null) await _tts.setVoice(voix.toTtsMap());
      await _tts.speak(texte);
    } catch (error) {
      debugPrint('Impossible de lire l’annonce vocale : $error');
      rethrow;
    }
  }
}
