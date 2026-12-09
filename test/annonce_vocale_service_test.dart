import 'package:en_check/services/annonce_vocale_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AnnonceVocaleService', () {
    test('compose un accueil en français ou en anglais', () {
      expect(
        AnnonceVocaleService.phraseSucces(
          prenom: 'Aïcha',
          typePointage: 'in',
          langue: 'fr',
        ),
        'Bonjour, Aïcha.',
      );
      expect(
        AnnonceVocaleService.phraseSucces(
          prenom: 'Aïcha',
          typePointage: 'out',
          langue: 'fr',
        ),
        'Au revoir, Aïcha.',
      );
      expect(
        AnnonceVocaleService.phraseSucces(
          prenom: 'John',
          typePointage: 'in',
          langue: 'en',
        ),
        'Good morning, John.',
      );
      expect(
        AnnonceVocaleService.phraseSucces(
          prenom: 'John',
          typePointage: 'out',
          langue: 'en',
        ),
        'Goodbye, John.',
      );
    });

    test('ne garde que les voix de la langue demandée et les dédoublonne', () {
      final voix = VoixDisponible.filtrerPourLangue(
        [
          {'name': 'Voix française', 'locale': 'fr-FR'},
          {'name': 'English voice', 'locale': 'en-US'},
          {'name': 'Voix française', 'locale': 'fr-FR'},
          {'name': 'Voix canadienne', 'lang': 'fr-CA'},
          {'name': '', 'locale': 'fr-FR'},
        ],
        langue: 'fr',
      );

      expect(voix.map((e) => e.locale), ['fr-CA', 'fr-FR']);
      expect(voix.map((e) => e.nom), ['Voix canadienne', 'Voix française']);
    });

    test('conserve les variantes système de même nom et locale', () {
      final voix = VoixDisponible.filtrerPourLangue(
        [
          {
            'name': 'Amélie',
            'locale': 'fr-FR',
            'identifier': 'amelie-standard',
            'quality': '1',
          },
          {
            'name': 'Amélie',
            'locale': 'fr-FR',
            'identifier': 'amelie-premium',
            'quality': '3',
          },
          {
            'name': 'Amélie',
            'locale': 'fr-FR',
            'identifier': 'amelie-premium',
            'quality': '3',
          },
        ],
        langue: 'fr',
      );

      expect(voix, hasLength(2));
      expect(voix.map((v) => v.id).toSet(), hasLength(2));
      expect(voix.map((v) => v.qualite), ['1', '3']);
      expect(voix.last.toTtsMap()['identifier'], 'amelie-premium');
    });

    test('ne prononce pas un prénom vide', () {
      expect(
        AnnonceVocaleService.phraseSucces(
          prenom: '  ',
          typePointage: 'in',
          langue: 'fr',
        ),
        'Bonjour.',
      );
    });
  });
}
