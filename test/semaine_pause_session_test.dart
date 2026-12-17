import 'package:en_check/services/pause_service.dart';
import 'package:en_check/services/semaine_pause_transition.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const employee = 'employee-session';
  const enterprise = 'enterprise-session';
  const token = 'jeton-session-test';
  const entreeServeur = '2026-12-15T22:00:00Z';
  const entreeCanonique = '2026-12-15T22:00:00.000Z';
  const jourServeur = '2026-12-15';

  Map<String, dynamic> instantane({
    bool enLigne = true,
    String etat = 'synchronise',
    int enAttente = 0,
    String instance = 'processus-test',
    int generation = 12,
  }) => {
    'enLigne': enLigne,
    'etat': etat,
    'enAttente': enAttente,
    'instance': instance,
    'generation': generation,
  };

  Map<String, dynamic> sessionPrevue({
    String? jour = jourServeur,
    String? entree = entreeServeur,
    Object? idHoraire = '9007199254740993',
    Object? idParametres = '42',
    String employeeId = employee,
    String enterpriseId = enterprise,
  }) => {
    'ok': true,
    'systeme': 'versionne',
    'etat': 'prevue',
    'trouvee': true,
    'jour': jour,
    'entree': entree,
    'enterprise_id': enterpriseId,
    'employee_id': employeeId,
    'debut': '23:30',
    'fin': '00:30',
    'minutes': 60,
    'revision_horaire': {'type': 'exception', 'id': idHoraire},
    'revision_parametres': {'type': 'semaine', 'id': idParametres},
  };

  SemainePauseTransition creer({
    required PauseRpc rpc,
    bool actif = true,
    bool enLigne = true,
    bool syncOk = true,
    List<Map<String, dynamic>>? instantanes,
  }) {
    var indexInstantane = 0;
    final etats = instantanes ?? [instantane(), instantane()];
    return SemainePauseTransition(
      actif: actif,
      appelRpc: rpc,
      resoudreSalarieJeton:
          (_) async => const IdentiteSalarie(
            employeeId: employee,
            enterpriseId: enterprise,
          ),
      synchroniserFilePointages: () async => syncOk,
      capturerFilePointages: () async {
        final index =
            indexInstantane < etats.length ? indexInstantane : etats.length - 1;
        indexInstantane++;
        return etats[index];
      },
      etatReseauPointages: () => enLigne,
    );
  }

  group('Lecture de pause par session (préparatoire)', () {
    test('le drapeau de production reste désactivé', () {
      expect(PauseService.semaineVersionneePauseActive, isFalse);
    });

    test(
      'synchronise la file avant toute résolution d’identité et avant la RPC',
      () async {
        final ordre = <String>[];
        final lecteur = SemainePauseTransition(
          actif: true,
          appelRpc: (nom, _) async {
            ordre.add('pause:$nom');
            return sessionPrevue();
          },
          resoudreSalarieJeton: (_) async {
            ordre.add('identite');
            return const IdentiteSalarie(
              employeeId: employee,
              enterpriseId: enterprise,
            );
          },
          synchroniserFilePointages: () async {
            ordre.add('synchroniser');
            return true;
          },
          capturerFilePointages: () async => instantane(),
          etatReseauPointages: () => true,
        );
        await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );
        expect(ordre, [
          'synchroniser',
          'identite',
          'pause:${SemainePauseTransition.rpcSessionSalarie}',
        ]);
      },
    );

    test(
      'salarié : envoie seulement p_jeton et conserve jour/entrée serveur et révisions texte',
      () async {
        final appels = <(String, Map<String, dynamic>)>[];
        final lecteur = creer(
          rpc: (nom, params) async {
            appels.add((nom, params));
            return sessionPrevue();
          },
        );
        final resultat = await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );
        expect(appels, hasLength(1));
        expect(appels.single.$1, SemainePauseTransition.rpcSessionSalarie);
        expect(appels.single.$2, {'p_jeton': token});
        expect(resultat, containsPair('jour', jourServeur));
        expect(resultat, containsPair('entree', entreeCanonique));
        expect(resultat['revision_horaire'], {
          'type': 'exception',
          'id': '9007199254740993',
        });
        expect(resultat['revision_parametres'], {
          'type': 'semaine',
          'id': '42',
        });
        expect(resultat['revisions_presentes'], isTrue);
        expect(resultat['revisions_verifiees'], isFalse);
        expect(resultat['file_synchronisee'], isTrue);
        expect(resultat['session'], 'entree_serveur');
        expect(resultat['cle_cache'], contains(enterprise));
        expect(resultat['cle_cache'], contains(employee));
        expect(resultat['cle_cache'], contains(jourServeur));
        expect(resultat['cle_cache'], contains(entreeCanonique));
        expect(resultat['cle_cache'], contains('9007199254740993'));
        expect(resultat['cle_cache'], contains('42'));
      },
    );

    test(
      'borne : utilise p_jeton et p_employee, puis vérifie le périmètre serveur',
      () async {
        var appels = 0;
        final lecteur = creer(
          rpc: (nom, params) async {
            appels++;
            expect(nom, SemainePauseTransition.rpcSessionBorne);
            expect(params, {'p_jeton': token, 'p_employee': employee});
            return sessionPrevue();
          },
        );
        final resultat = await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.borne,
        );
        expect(appels, 1);
        expect(resultat['etat'], 'prevue');

        final mauvaisPerimetre = creer(
          rpc: (_, __) async => sessionPrevue(employeeId: 'autre'),
        );
        final refuse = await mauvaisPerimetre.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.borne,
        );
        expect(refuse['etat'], 'session');
        expect(refuse['trouvee'], isFalse);
      },
    );

    test('refuse avant la RPC une file non vide ou non synchronisée', () async {
      var appels = 0;
      final lecteur = creer(
        rpc: (_, __) async {
          appels++;
          return sessionPrevue();
        },
        instantanes: [instantane(etat: 'erreur'), instantane()],
      );
      final resultat = await lecteur.lireSession(
        jeton: token,
        employeeId: employee,
        enterpriseId: enterprise,
        mode: PauseLectureMode.salarie,
      );
      expect(resultat['etat'], 'synchronisation');
      expect(appels, 0);
    });

    test(
      'refuse si la génération change même si la file revient à zéro',
      () async {
        var appels = 0;
        final lecteur = creer(
          rpc: (_, __) async {
            appels++;
            return sessionPrevue();
          },
          instantanes: [
            instantane(generation: 12),
            instantane(generation: 12),
            instantane(generation: 14),
          ],
        );
        final resultat = await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );
        expect(appels, 1);
        expect(resultat['etat'], 'synchronisation');
        expect(resultat['trouvee'], isFalse);
      },
    );

    test(
      'refuse si l’instance change avant la requête malgré une file vide',
      () async {
        final lecteur = creer(
          rpc: (_, __) async => sessionPrevue(),
          instantanes: [
            instantane(instance: 'processus-a'),
            instantane(instance: 'processus-b'),
          ],
        );
        final resultat = await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );
        expect(resultat['etat'], 'synchronisation');
        expect(resultat['trouvee'], isFalse);
      },
    );

    test('refuse si la file redevient non vide pendant la lecture', () async {
      final lecteur = creer(
        rpc: (_, __) async => sessionPrevue(),
        instantanes: [
          instantane(),
          instantane(),
          instantane(etat: 'inconnu', enAttente: 1, generation: 13),
        ],
      );
      final resultat = await lecteur.lireSession(
        jeton: token,
        employeeId: employee,
        enterpriseId: enterprise,
        mode: PauseLectureMode.salarie,
      );
      expect(resultat['etat'], 'synchronisation');
      expect(resultat['trouvee'], isFalse);
    });

    test(
      'ne demande pas la pause si la synchronisation préalable échoue ou si hors ligne',
      () async {
        var appels = 0;
        final syncEchouee = creer(
          syncOk: false,
          rpc: (_, __) async {
            appels++;
            return sessionPrevue();
          },
        );
        final resultatSync = await syncEchouee.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );
        expect(resultatSync['etat'], 'synchronisation');
        expect(appels, 0);

        final horsLigne = creer(
          enLigne: false,
          rpc: (_, __) async {
            appels++;
            return sessionPrevue();
          },
        );
        expect(
          (await horsLigne.lireSession(
            jeton: token,
            employeeId: employee,
            enterpriseId: enterprise,
            mode: PauseLectureMode.salarie,
          ))['etat'],
          'indisponible',
        );
        expect(appels, 0);
      },
    );

    test(
      'distingue module désactivé, refus de session et panne réseau sans repli',
      () async {
        for (final reponse in [
          {'ok': true, 'etat': 'desactive'},
          {'ok': false},
        ]) {
          var ancienAppelee = false;
          final lecteur = creer(
            rpc: (nom, _) async {
              if (nom == SemainePauseTransition.rpcAncienne)
                ancienAppelee = true;
              return reponse;
            },
          );
          final resultat = await lecteur.lireSession(
            jeton: token,
            employeeId: employee,
            enterpriseId: enterprise,
            mode: PauseLectureMode.salarie,
          );
          expect(ancienAppelee, isFalse);
          expect(
            resultat['etat'],
            reponse['etat'] == 'desactive' ? 'desactive' : 'session',
          );
          expect(
            PauseService.seuilRappelPause(
              etat: resultat['etat'] as String?,
              trouvee: false,
              prevueMinutes: null,
              toleranceMinutes: 15,
            ),
            reponse['etat'] == 'desactive'
                ? PauseService.rappelMinutes
                : isNull,
          );
        }
        final erreur = creer(rpc: (_, __) async => throw StateError('réseau'));
        expect(
          (await erreur.lireSession(
            jeton: token,
            employeeId: employee,
            enterpriseId: enterprise,
            mode: PauseLectureMode.salarie,
          ))['etat'],
          'indisponible',
        );
      },
    );

    test(
      'une réponse contradictoire ok:false etat:desactive ne désactive pas Planning',
      () async {
        final lecteur = creer(
          rpc: (_, __) async => {'ok': false, 'etat': 'desactive'},
        );
        final resultat = await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );
        expect(resultat['etat'], 'session');
        expect(
          PauseService.seuilRappelPause(
            etat: resultat['etat'] as String?,
            trouvee: false,
            prevueMinutes: null,
            toleranceMinutes: 15,
          ),
          isNull,
        );
      },
    );

    test(
      'seul un aiguillage ancien explicite utilise le jour serveur et l’ancienne RPC',
      () async {
        final appels = <(String, Map<String, dynamic>)>[];
        final lecteur = creer(
          rpc: (nom, params) async {
            appels.add((nom, params));
            if (nom == SemainePauseTransition.rpcSessionSalarie) {
              return {
                'ok': true,
                'systeme': 'ancien',
                'jour': jourServeur,
                'enterprise_id': enterprise,
                'employee_id': employee,
              };
            }
            return {'trouvee': false};
          },
        );
        final resultat = await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );
        expect(appels.last.$1, SemainePauseTransition.rpcAncienne);
        expect(appels.last.$2, {
          'p_employee': employee,
          'p_enterprise': enterprise,
          'p_jour': jourServeur,
        });
        expect(resultat['etat'], 'inconnu');
        expect(resultat['systeme'], 'ancien');
      },
    );

    test(
      'inclut aussi la lecture legacy aiguillée dans la garde après lecture',
      () async {
        final appels = <String>[];
        final lecteur = creer(
          instantanes: [
            instantane(generation: 20),
            instantane(generation: 20),
            instantane(generation: 21),
          ],
          rpc: (nom, _) async {
            appels.add(nom);
            if (nom == SemainePauseTransition.rpcSessionSalarie) {
              return {
                'ok': true,
                'systeme': 'ancien',
                'jour': jourServeur,
                'employee_id': employee,
                'enterprise_id': enterprise,
              };
            }
            return {'trouvee': false};
          },
        );
        final resultat = await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );
        expect(appels, [
          SemainePauseTransition.rpcSessionSalarie,
          SemainePauseTransition.rpcAncienne,
        ]);
        expect(resultat['etat'], 'synchronisation');
        expect(resultat['trouvee'], isFalse);
      },
    );

    test(
      'inconnu, révision numérique ou jour mal formé ne donnent jamais une pause',
      () async {
        for (final reponse in [
          {
            'ok': true,
            'systeme': 'versionne',
            'etat': 'inconnu',
            'enterprise_id': enterprise,
            'employee_id': employee,
          },
          sessionPrevue(idHoraire: 9007199254740993),
          sessionPrevue(jour: '2027-02-30'),
          sessionPrevue(entree: 'heure-mobile-sans-zone'),
        ]) {
          final lecteur = creer(rpc: (_, __) async => reponse);
          final resultat = await lecteur.lireSession(
            jeton: token,
            employeeId: employee,
            enterpriseId: enterprise,
            mode: PauseLectureMode.salarie,
          );
          expect(resultat['trouvee'], isFalse);
          expect(resultat['etat'], anyOf('inconnu', 'versionne'));
        }
      },
    );

    test(
      'etat inconnu prévaut sur systeme ancien sans identité et interdit tout repli',
      () async {
        final appels = <String>[];
        final lecteur = creer(
          rpc: (nom, _) async {
            appels.add(nom);
            if (nom == SemainePauseTransition.rpcSessionSalarie) {
              return {
                'ok': true,
                'systeme': 'ancien',
                'etat': 'inconnu',
                'raison': 'pause_ancienne_non_historisee',
              };
            }
            if (nom == SemainePauseTransition.rpcAncienne) {
              return {
                'trouvee': true,
                'debut': '12:00',
                'fin': '12:30',
                'minutes': 30,
              };
            }
            fail('RPC inattendue: $nom');
          },
        );

        final resultat = await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );

        expect(appels, [SemainePauseTransition.rpcSessionSalarie]);
        expect(resultat['ok'], isTrue);
        expect(resultat['systeme'], 'ancien');
        expect(resultat['etat'], 'inconnu');
        expect(resultat['raison'], 'pause_ancienne_non_historisee');
        expect(resultat['trouvee'], isFalse);
        expect(
          PauseService.seuilRappelPause(
            etat: resultat['etat'] as String?,
            trouvee: resultat['trouvee'] == true,
            prevueMinutes: resultat['minutes'] as int?,
            toleranceMinutes: 15,
          ),
          isNull,
        );
      },
    );

    test('sans pause et repos restent des états distincts', () async {
      for (final etat in ['sans_pause', 'repos']) {
        final lecteur = creer(
          rpc:
              (_, __) async => {
                ...sessionPrevue(),
                'etat': etat,
                'trouvee': false,
              },
        );
        final resultat = await lecteur.lireSession(
          jeton: token,
          employeeId: employee,
          enterpriseId: enterprise,
          mode: PauseLectureMode.salarie,
        );
        expect(resultat['etat'], etat);
        expect(resultat['trouvee'], isFalse);
      }
    });
  });
}
