import 'package:en_check/services/pause_service.dart';
import 'package:en_check/services/semaine_pause_transition.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('l’intégration de lecture de session reste désactivée en production', () {
    expect(PauseService.semaineVersionneePauseActive, isFalse);
  });

  test('le service de production ne lance aucune RPC tant que l’option est coupée',
      () async {
    final resultat = await PauseService.pausePrevue(
      employeeId: 'employee',
      enterpriseId: 'enterprise',
    );
    expect(resultat['etat'], 'desactive');
    expect(resultat['trouvee'], isFalse);
  });

  test('l’ancien appelant avec un jour client ne peut plus lire aucun planning',
      () async {
    var appels = 0;
    final lecteur = SemainePauseTransition(
      actif: true,
      appelRpc: (_, __) async {
        appels++;
        return {'trouvee': true, 'minutes': 60};
      },
      resoudreSalarieJeton: (_) async => const IdentiteSalarie(
        employeeId: 'employee',
        enterpriseId: 'enterprise',
      ),
    );

    final resultat = await lecteur.lire(
      jeton: 'jeton-local-test',
      employeeId: 'employee',
      enterpriseId: 'enterprise',
      jour: '2026-12-15',
      mode: PauseLectureMode.salarie,
    );

    expect(appels, 0);
    expect(resultat['etat'], 'desactive');
    expect(resultat['trouvee'], isFalse);
  });
}
