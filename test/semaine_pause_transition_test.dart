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
    etatReseauPointages: () => true,
  );

  test('le nouveau lecteur versionné reste désactivé en production', () {
    expect(PauseService.semaineVersionneePauseActive, isFalse);
  });

  group('Sélecteur serveur du lecteur par entreprise', () {
    test(
      'salarié : seul le mode historique explicite appelle l’ancienne RPC',
      () async {
        final appels = <(String, Map<String, dynamic>)>[];
        final lecteur = lecteurHistorique(
          rpc: (nom, params) async {
            appels.add((nom, params));
            if (nom == SemainePauseTransition.rpcModeSalarie) {
              return {
                'ok': true,
                'enterprise_id': enterprise,
                'planning_actif': true,
                'mode': 'historique',
              };
            }
            return {
              'trouvee': true,
              'debut': '12:00',
              'fin': '12:30',
              'minutes': 30,
            };
          },
        );

        final resultat = await lecteur.lireSelonModeEntreprise(
          jeton: jeton,
          employeeId: employee,
          enterpriseId: enterprise,
          jourHistorique: jour,
          mode: PauseLectureMode.salarie,
        );

        expect(appels, hasLength(2));
        expect(appels[0].$1, SemainePauseTransition.rpcModeSalarie);
        expect(appels[0].$2, {'p_jeton': jeton});
        expect(appels[1].$1, SemainePauseTransition.rpcAncienne);
        expect(appels[1].$2, {
          'p_employee': employee,
          'p_enterprise': enterprise,
          'p_jour': jour,
        });
        expect(resultat['mode_lecteur'], 'historique');
        expect(resultat['planning_actif'], isTrue);
        expect(resultat['etat'], 'prevue');
      },
    );

    test(
      'borne : le sélecteur reçoit uniquement le jeton; Planning reste distinct',
      () async {
        final appels = <(String, Map<String, dynamic>)>[];
        final lecteur = lecteurHistorique(
          rpc: (nom, params) async {
            appels.add((nom, params));
            if (nom == SemainePauseTransition.rpcModeBorne) {
              return {
                'ok': true,
                'enterprise_id': enterprise,
                'planning_actif': false,
                'mode': 'historique',
              };
            }
            return {'trouvee': false};
          },
        );

        final resultat = await lecteur.lireSelonModeEntreprise(
          jeton: 'jeton-borne-test',
          employeeId: employee,
          enterpriseId: enterprise,
          jourHistorique: jour,
          mode: PauseLectureMode.borne,
        );

        expect(appels.first.$1, SemainePauseTransition.rpcModeBorne);
        expect(appels.first.$2, {'p_jeton': 'jeton-borne-test'});
        expect(appels.last.$1, SemainePauseTransition.rpcAncienne);
        expect(resultat['mode_lecteur'], 'historique');
        expect(resultat['planning_actif'], isFalse);
        expect(resultat['etat'], 'inconnu');
        expect(
          PauseService.seuilRappelPause(
            etat: resultat['etat'] as String?,
            trouvee: false,
            prevueMinutes: null,
            toleranceMinutes: 15,
            planningActif: resultat['planning_actif'] as bool?,
          ),
          PauseService.rappelMinutes,
        );
      },
    );

    test(
      'refuse hors ligne et si le jeton salarié ne correspond pas au contexte',
      () async {
        var appels = 0;
        final horsLigne = SemainePauseTransition(
          actif: false,
          appelRpc: (_, __) async {
            appels++;
            return {'ok': true};
          },
          etatReseauPointages: () => false,
        );
        final resultatHorsLigne = await horsLigne.lireSelonModeEntreprise(
          jeton: jeton,
          employeeId: employee,
          enterpriseId: enterprise,
          jourHistorique: jour,
          mode: PauseLectureMode.salarie,
        );
        expect(resultatHorsLigne['etat'], 'indisponible');
        expect(appels, 0);

        final mauvaisTitulaire = lecteurHistorique(
          resoudre:
              (_) async => const IdentiteSalarie(
                employeeId: 'autre-personne',
                enterpriseId: enterprise,
              ),
          rpc: (_, __) async {
            appels++;
            return {
              'ok': true,
              'enterprise_id': enterprise,
              'planning_actif': true,
              'mode': 'historique',
            };
          },
        );
        final resultatIdentite = await mauvaisTitulaire.lireSelonModeEntreprise(
          jeton: jeton,
          employeeId: employee,
          enterpriseId: enterprise,
          jourHistorique: jour,
          mode: PauseLectureMode.salarie,
        );
        expect(resultatIdentite['etat'], 'session');
        expect(appels, 0);
      },
    );

    test(
      'mode session prématuré reste coupé et ne retombe pas en historique',
      () async {
        final appels = <String>[];
        final lecteur = lecteurHistorique(
          rpc: (nom, _) async {
            appels.add(nom);
            return {
              'ok': true,
              'enterprise_id': enterprise,
              'planning_actif': true,
              'mode': 'session',
            };
          },
        );

        final resultat = await lecteur.lireSelonModeEntreprise(
          jeton: jeton,
          employeeId: employee,
          enterpriseId: enterprise,
          jourHistorique: jour,
          mode: PauseLectureMode.salarie,
        );

        expect(appels, [SemainePauseTransition.rpcModeSalarie]);
        expect(resultat['mode_lecteur'], 'session');
        expect(resultat['etat'], 'lecteur_desactive');
        expect(resultat['trouvee'], isFalse);
      },
    );

    test(
      'le sélecteur est relu à chaque fois et une bascule serveur ne réutilise pas le mode',
      () async {
        var selectionCalls = 0;
        var legacyCalls = 0;
        final lecteur = lecteurHistorique(
          rpc: (nom, _) async {
            if (nom == SemainePauseTransition.rpcModeSalarie) {
              selectionCalls++;
              return {
                'ok': true,
                'enterprise_id': enterprise,
                'planning_actif': true,
                'mode': selectionCalls == 1 ? 'historique' : 'session',
              };
            }
            if (nom == SemainePauseTransition.rpcAncienne) {
              legacyCalls++;
              return {'trouvee': false};
            }
            fail('La RPC session doit rester coupée.');
          },
        );

        final premiere = await lecteur.lireSelonModeEntreprise(
          jeton: jeton,
          employeeId: employee,
          enterpriseId: enterprise,
          jourHistorique: jour,
          mode: PauseLectureMode.salarie,
        );
        final seconde = await lecteur.lireSelonModeEntreprise(
          jeton: jeton,
          employeeId: employee,
          enterpriseId: enterprise,
          jourHistorique: jour,
          mode: PauseLectureMode.salarie,
        );

        expect(selectionCalls, 2);
        expect(legacyCalls, 1);
        expect(premiere['mode_lecteur'], 'historique');
        expect(seconde['mode_lecteur'], 'session');
        expect(seconde['etat'], 'lecteur_desactive');
      },
    );

    test(
      'réponse invalide, entreprise incohérente ou erreur ne déclenche aucun lecteur',
      () async {
        final reponses = [
          {'ok': false, 'mode': 'historique'},
          {
            'ok': true,
            'enterprise_id': 'autre-entreprise',
            'planning_actif': true,
            'mode': 'historique',
          },
          {
            'ok': true,
            'enterprise_id': enterprise,
            'planning_actif': true,
            'mode': 'inconnu',
          },
          {'ok': true, 'enterprise_id': enterprise, 'mode': 'historique'},
        ];

        for (final reponse in reponses) {
          final appels = <String>[];
          final lecteur = lecteurHistorique(
            rpc: (nom, _) async {
              appels.add(nom);
              return reponse;
            },
          );
          final resultat = await lecteur.lireSelonModeEntreprise(
            jeton: jeton,
            employeeId: employee,
            enterpriseId: enterprise,
            jourHistorique: jour,
            mode: PauseLectureMode.salarie,
          );
          expect(appels, [SemainePauseTransition.rpcModeSalarie]);
          expect(resultat['trouvee'], isFalse);
          expect(resultat['etat'], isNot('prevue'));
        }

        final lecteurEnErreur = lecteurHistorique(
          rpc: (_, __) async => throw StateError('réseau indisponible'),
        );
        final resultatErreur = await lecteurEnErreur.lireSelonModeEntreprise(
          jeton: jeton,
          employeeId: employee,
          enterpriseId: enterprise,
          jourHistorique: jour,
          mode: PauseLectureMode.salarie,
        );
        expect(resultatErreur['etat'], 'indisponible');
      },
    );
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
