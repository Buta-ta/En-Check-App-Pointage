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
