import 'package:en_check/services/pause_service.dart';
import 'package:en_check/services/semaine_pause_transition.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const jour = '2026-12-15';
  const jeton = 'jeton-local-test';
  const employee = 'employee-test';
  const enterprise = 'enterprise-test';

  SemainePauseTransition lecteurHistorique({
    required PauseRpc rpc,
    ResoudreSalarieJeton? resoudre,
    bool actif = false,
  }) => SemainePauseTransition(
    actif: actif,
    appelRpc: rpc,
    resoudreSalarieJeton:
        resoudre ??
        (_) async => const IdentiteSalarie(
          employeeId: employee,
          enterpriseId: enterprise,
        ),
  );

  test('le nouveau lecteur versionné reste désactivé en production', () {
    expect(PauseService.semaineVersionneePauseActive, isFalse);
  });

  test(
    'option coupée : le parcours salarié garde la pause prévue historique',
    () async {
      final ordre = <String>[];
      final lecteur = lecteurHistorique(
        resoudre: (jetonRecu) async {
          ordre.add('identite');
          expect(jetonRecu, jeton);
          return const IdentiteSalarie(
            employeeId: employee,
            enterpriseId: enterprise,
          );
        },
        rpc: (nom, params) async {
          ordre.add(nom);
          expect(nom, SemainePauseTransition.rpcAncienne);
          expect(params, {
            'p_employee': employee,
            'p_enterprise': enterprise,
            'p_jour': jour,
          });
          return {
            'trouvee': true,
            'debut': '12:00',
            'fin': '12:30',
            'minutes': 30,
          };
        },
      );

      final resultat = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.salarie,
      );

      expect(ordre, ['identite', SemainePauseTransition.rpcAncienne]);
      expect(resultat['systeme'], 'ancien');
      expect(resultat['etat'], 'prevue');
      expect(resultat['trouvee'], isTrue);
      expect(resultat['minutes'], 30);
      expect(
        PauseService.seuilRappelPause(
          etat: resultat['etat'] as String?,
          trouvee: resultat['trouvee'] == true,
          prevueMinutes: resultat['minutes'] as int?,
          toleranceMinutes: 15,
        ),
        45,
      );
    },
  );

  test(
    'option coupée : le parcours borne conserve aussi la lecture historique',
    () async {
      var appellee = false;
      final lecteur = lecteurHistorique(
        rpc: (nom, params) async {
          appellee = true;
          expect(nom, SemainePauseTransition.rpcAncienne);
          expect(params, {
            'p_employee': employee,
            'p_enterprise': enterprise,
            'p_jour': jour,
          });
          return {
            'trouvee': true,
            'debut': '13:00',
            'fin': '13:30',
            'minutes': 30,
          };
        },
      );

      final resultat = await lecteur.lire(
        jeton: 'jeton-borne-test',
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.borne,
      );

      expect(appellee, isTrue);
      expect(resultat['etat'], 'prevue');
      expect(resultat['minutes'], 30);
    },
  );

  test(
    'une identité salarié qui ne correspond pas bloque encore l’ancienne RPC',
    () async {
      var ancienAppelee = false;
      final lecteur = lecteurHistorique(
        resoudre:
            (_) async => const IdentiteSalarie(
              employeeId: 'autre-personne',
              enterpriseId: enterprise,
            ),
        rpc: (nom, _) async {
          if (nom == SemainePauseTransition.rpcAncienne) ancienAppelee = true;
          return {
            'trouvee': true,
            'debut': '12:00',
            'fin': '12:30',
            'minutes': 30,
          };
        },
      );

      final resultat = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.salarie,
      );

      expect(resultat['etat'], 'session');
      expect(ancienAppelee, isFalse);
    },
  );

  test(
    'l’ancien lecteur ne peut pas être appelé depuis une voie activée',
    () async {
      var appels = 0;
      final lecteur = lecteurHistorique(
        actif: true,
        rpc: (_, __) async {
          appels++;
          return {
            'trouvee': true,
            'debut': '12:00',
            'fin': '12:30',
            'minutes': 30,
          };
        },
      );

      final resultat = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.salarie,
      );

      expect(appels, 0);
      expect(resultat['trouvee'], isFalse);
      expect(resultat['etat'], 'inconnu');
    },
  );
}
