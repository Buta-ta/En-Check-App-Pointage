import 'package:en_check/services/pause_service.dart';
import 'package:en_check/services/semaine_pause_transition.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const jour = '2026-12-15';
  const jeton = 'jeton-test-sans-donnee-personnelle';
  const employee = 'employee-test';
  const enterprise = 'enterprise-test';

  SemainePauseTransition creerLecteur({
    required bool actif,
    required PauseRpc appelRpc,
    ResoudreSalarieJeton? resoudreSalarieJeton,
  }) =>
      SemainePauseTransition(
        actif: actif,
        appelRpc: appelRpc,
        resoudreSalarieJeton: resoudreSalarieJeton ??
            ((_) async => const IdentiteSalarie(
                  employeeId: employee,
                  enterpriseId: enterprise,
                )),
      );

  group('SemainePauseTransition', () {
    test('l’option de transition en production reste désactivée', () {
      expect(PauseService.semaineVersionneePauseActive, isFalse);
    });

    test('option désactivée : ancienne RPC après correspondance du jeton',
        () async {
      final appels = <String>[];
      final ordre = <String>[];
      final lecteur = creerLecteur(
        actif: false,
        resoudreSalarieJeton: (jetonRecu) async {
          ordre.add('identite');
          expect(jetonRecu, jeton);
          return const IdentiteSalarie(
            employeeId: employee,
            enterpriseId: enterprise,
          );
        },
        appelRpc: (fonction, params) async {
          ordre.add(fonction);
          appels.add(fonction);
          expect(params, {
            'p_employee': employee,
            'p_enterprise': enterprise,
            'p_jour': jour,
          });
          return {'trouvee': false};
        },
      );

      final resultat = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.salarie,
      );

      expect(appels, [SemainePauseTransition.rpcAncienne]);
      expect(ordre, ['identite', SemainePauseTransition.rpcAncienne]);
      expect(resultat['etat'], 'inconnu');
      expect(resultat['systeme'], 'ancien');
    });

    test('jeton salarié d’une autre personne : bloque aussi l’ancienne RPC',
        () async {
      var ancienAppelee = false;
      final lecteur = creerLecteur(
        actif: false,
        resoudreSalarieJeton: (_) async => const IdentiteSalarie(
          employeeId: 'autre-personne',
          enterpriseId: enterprise,
        ),
        appelRpc: (fonction, params) async {
          if (fonction == SemainePauseTransition.rpcAncienne) {
            ancienAppelee = true;
          }
          return {'trouvee': true};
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
    });

    test('même salarié mais entreprise différente : bloque l’ancienne RPC',
        () async {
      var ancienAppelee = false;
      final lecteur = creerLecteur(
        actif: false,
        resoudreSalarieJeton: (_) async => const IdentiteSalarie(
          employeeId: employee,
          enterpriseId: 'autre-entreprise',
        ),
        appelRpc: (fonction, params) async {
          if (fonction == SemainePauseTransition.rpcAncienne) {
            ancienAppelee = true;
          }
          return {'trouvee': true};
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
    });

    test('salarié : utilise son jeton et ne transmet pas l’identifiant employé',
        () async {
      final lecteur = creerLecteur(
        actif: true,
        appelRpc: (fonction, params) async {
          expect(fonction, SemainePauseTransition.rpcSalarie);
          expect(params, {'p_jeton': jeton, 'p_jour': jour});
          return {
            'ok': true,
            'systeme': 'versionne',
            'etat': 'prevue',
            'debut': '12:00',
            'fin': '13:00',
            'minutes': 60,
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

      expect(resultat, containsPair('trouvee', true));
      expect(resultat, containsPair('minutes', 60));
    });

    test('borne : transmet le jeton borne et la personne ciblée', () async {
      final lecteur = creerLecteur(
        actif: true,
        appelRpc: (fonction, params) async {
          expect(fonction, SemainePauseTransition.rpcBorne);
          expect(params, {
            'p_jeton': jeton,
            'p_employee': employee,
            'p_jour': jour,
          });
          return {'ok': true, 'systeme': 'versionne', 'etat': 'repos'};
        },
      );

      final resultat = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.borne,
      );

      expect(resultat['etat'], 'repos');
      expect(resultat['trouvee'], false);
    });

    for (final etat in ['sans_pause', 'repos', 'inconnu']) {
      test('ne transforme pas l’état versionné $etat en ancienne lecture',
          () async {
        var appelsAnciens = 0;
        final lecteur = creerLecteur(
          actif: true,
          appelRpc: (fonction, params) async {
            if (fonction == SemainePauseTransition.rpcAncienne) {
              appelsAnciens++;
            }
            return {'ok': true, 'systeme': 'versionne', 'etat': etat};
          },
        );

        final resultat = await lecteur.lire(
          jeton: jeton,
          employeeId: employee,
          enterpriseId: enterprise,
          jour: jour,
          mode: PauseLectureMode.salarie,
        );

        expect(resultat['etat'], etat);
        expect(appelsAnciens, 0);
      });
    }

    test('ancien système : seule cette réponse autorise l’ancienne RPC',
        () async {
      final appels = <String>[];
      final lecteur = creerLecteur(
        actif: true,
        appelRpc: (fonction, params) async {
          appels.add(fonction);
          if (fonction == SemainePauseTransition.rpcSalarie) {
            return {'ok': true, 'systeme': 'ancien'};
          }
          return {'trouvee': true, 'debut': '11:30', 'fin': '12:00', 'minutes': 30};
        },
      );

      final resultat = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.salarie,
      );

      expect(appels, [
        SemainePauseTransition.rpcSalarie,
        SemainePauseTransition.rpcAncienne,
      ]);
      expect(resultat['systeme'], 'ancien');
      expect(resultat['minutes'], 30);
    });

    test('refus du serveur : pas de repli ancien', () async {
      final appels = <String>[];
      final lecteur = creerLecteur(
        actif: true,
        appelRpc: (fonction, params) async {
          appels.add(fonction);
          return {'ok': false, 'raison': 'session invalide'};
        },
      );

      final resultat = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.borne,
      );

      expect(appels, [SemainePauseTransition.rpcBorne]);
      expect(resultat['etat'], 'inconnu');
    });

    test('réponse versionnée mal formée : pas de repli ancien', () async {
      final appels = <String>[];
      final lecteur = creerLecteur(
        actif: true,
        appelRpc: (fonction, params) async {
          appels.add(fonction);
          return {
            'ok': true,
            'systeme': 'versionne',
            'etat': 'prevue',
            'debut': '12:00',
            'fin': '13:00',
            'minutes': 'soixante',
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

      expect(appels, [SemainePauseTransition.rpcSalarie]);
      expect(resultat['etat'], 'inconnu');
    });

    test('erreur RPC : état indisponible sans repli ancien', () async {
      final appels = <String>[];
      final lecteur = creerLecteur(
        actif: true,
        appelRpc: (fonction, params) async {
          appels.add(fonction);
          throw StateError('exception simulée');
        },
      );

      final resultat = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.salarie,
      );

      expect(appels, [SemainePauseTransition.rpcSalarie]);
      expect(resultat['etat'], 'indisponible');
    });

    test('jeton absent ou réponse invalide : pas de lecture ancienne',
        () async {
      var nombreAppels = 0;
      final lecteur = creerLecteur(
        actif: true,
        appelRpc: (fonction, params) async {
          nombreAppels++;
          return {'ok': true, 'systeme': 'non-reconnu'};
        },
      );

      final sansJeton = await lecteur.lire(
        jeton: null,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.salarie,
      );
      final systemeInconnu = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: jour,
        mode: PauseLectureMode.salarie,
      );

      expect(sansJeton['etat'], 'session');
      expect(systemeInconnu['etat'], 'inconnu');
      expect(nombreAppels, 1);
    });

    test('jour mal formé : ne lance aucune RPC', () async {
      var nombreAppels = 0;
      final lecteur = creerLecteur(
        actif: true,
        appelRpc: (fonction, params) async {
          nombreAppels++;
          return {'ok': true, 'systeme': 'ancien'};
        },
      );

      final resultat = await lecteur.lire(
        jeton: jeton,
        employeeId: employee,
        enterpriseId: enterprise,
        jour: '15/12/2026',
        mode: PauseLectureMode.salarie,
      );

      expect(resultat['etat'], 'inconnu');
      expect(nombreAppels, 0);
    });
  });
}
