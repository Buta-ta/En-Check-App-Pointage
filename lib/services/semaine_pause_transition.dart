/// Client préparatoire au contrat de lecture de pause par système de planning.
///
/// Le sélecteur par entreprise est publié; les RPC de session et leurs droits
/// restent à livrer. Le mode session demeure donc désactivé. Cette classe est
/// séparée de Supabase pour tester le routage avec des réponses simulées.
typedef PauseRpc =
    Future<dynamic> Function(String function, Map<String, dynamic> params);

class IdentiteSalarie {
  const IdentiteSalarie({required this.employeeId, this.enterpriseId});

  final String employeeId;
  final String? enterpriseId;
}

typedef ResoudreSalarieJeton = Future<IdentiteSalarie?> Function(String jeton);
typedef SynchroniserFilePointages = Future<bool> Function();
typedef CapturerFilePointages = Future<Map<String, dynamic>> Function();
typedef EtatReseauPointages = bool Function();

enum PauseLectureMode { salarie, borne }

class _InstantaneFilePointages {
  const _InstantaneFilePointages({
    required this.enLigne,
    required this.etat,
    required this.enAttente,
    required this.instance,
    required this.generation,
  });

  final bool enLigne;
  final String etat;
  final int enAttente;
  final String instance;
  final int generation;

  static _InstantaneFilePointages? depuis(Map<String, dynamic> brut) {
    final enLigne = brut['enLigne'];
    final etat = brut['etat'];
    final enAttente = brut['enAttente'];
    final instance = brut['instance'];
    final generation = brut['generation'];
    if (enLigne is! bool ||
        etat is! String ||
        enAttente is! int ||
        enAttente < 0 ||
        instance is! String ||
        instance.trim().isEmpty ||
        generation is! int ||
        generation < 0 ||
        generation >= 9007199254740990) {
      return null;
    }
    return _InstantaneFilePointages(
      enLigne: enLigne,
      etat: etat,
      enAttente: enAttente,
      instance: instance,
      generation: generation,
    );
  }

  bool get estPret => enLigne && etat == 'synchronise' && enAttente == 0;

  bool memeGeneration(_InstantaneFilePointages autre) =>
      instance == autre.instance && generation == autre.generation;
}

class SemainePauseTransition {
  const SemainePauseTransition({
    required this.appelRpc,
    required this.actif,
    this.resoudreSalarieJeton,
    this.synchroniserFilePointages,
    this.capturerFilePointages,
    this.etatReseauPointages,
  });

  static const String rpcModeSalarie = 'encheck_mode_pause_salarie';
  static const String rpcModeBorne = 'encheck_mode_pause_borne';
  static const String rpcSessionSalarie =
      'encheck_semaine_pause_session_salarie';
  static const String rpcSessionBorne = 'encheck_semaine_pause_session_borne';
  static const String rpcAncienne = 'encheck_pause_prevue';

  /// Faux par défaut et ne doit être activé qu'après validation de la recette.
  final bool actif;
  final PauseRpc appelRpc;
  final ResoudreSalarieJeton? resoudreSalarieJeton;
  final SynchroniserFilePointages? synchroniserFilePointages;
  final CapturerFilePointages? capturerFilePointages;
  final EtatReseauPointages? etatReseauPointages;

  /// Lecture préparatoire liée à la session serveur : aucun jour ou instant
  /// client n'est envoyé. Cette voie reste inerte tant que [actif] est faux.
  /// Elle exige une file vide et synchronisée, puis compare deux générations.
  Future<Map<String, dynamic>> lireSession({
    required String? jeton,
    required String employeeId,
    required String? enterpriseId,
    required PauseLectureMode mode,
  }) async {
    if (!actif) return _indisponible('lecteur_desactive');
    final estEnLigne = etatReseauPointages;
    final synchroniser = synchroniserFilePointages;
    final capturer = capturerFilePointages;
    if (estEnLigne == null || synchroniser == null || capturer == null) {
      return _indisponible('synchronisation');
    }
    if (!estEnLigne()) return _indisponible('indisponible');
    if (jeton == null ||
        jeton.trim().isEmpty ||
        employeeId.trim().isEmpty ||
        enterpriseId == null ||
        enterpriseId.trim().isEmpty) {
      return _indisponible('session');
    }
    try {
      if (!await synchroniser() || !estEnLigne()) {
        return _indisponible('synchronisation');
      }
      final avantIdentite = _InstantaneFilePointages.depuis(await capturer());
      if (avantIdentite == null || !avantIdentite.estPret || !estEnLigne()) {
        return _indisponible('synchronisation');
      }
      if (mode == PauseLectureMode.salarie) {
        final identiteOk = await _verifierTitulaire(
          jeton: jeton,
          employeeId: employeeId,
          enterpriseId: enterpriseId,
        );
        if (!identiteOk) return _indisponible('session');
      }
      // L'identité salarié a pu nécessiter un aller-retour réseau : reprendre
      // une capture juste avant l'appel pause et refuser toute évolution locale.
      final avantRpc = _InstantaneFilePointages.depuis(await capturer());
      if (avantRpc == null ||
          !avantRpc.estPret ||
          !estEnLigne() ||
          !avantIdentite.memeGeneration(avantRpc)) {
        return _indisponible('synchronisation');
      }

      Map<String, dynamic>? resultat;
      Object? erreurLecture;
      try {
        final brut = await appelRpc(
          mode == PauseLectureMode.borne ? rpcSessionBorne : rpcSessionSalarie,
          {
            'p_jeton': jeton,
            if (mode == PauseLectureMode.borne) 'p_employee': employeeId,
          },
        );
        // Si le serveur aiguille explicitement vers l'ancien système, sa
        // lecture est également incluse dans la garde avant/après.
        resultat = await _decoderSession(
          brut: brut,
          employeeId: employeeId,
          enterpriseId: enterpriseId,
        );
      } catch (e) {
        erreurLecture = e;
      }

      // Cette garde protège uniquement la file de cet appareil; elle ne
      // prouve ni l'absence de course ni la concordance avec une autre borne.
      final apres = _InstantaneFilePointages.depuis(await capturer());
      if (!estEnLigne() ||
          apres == null ||
          !apres.estPret ||
          !avantRpc.memeGeneration(apres)) {
        return _indisponible('synchronisation');
      }
      if (erreurLecture != null) return _indisponible('indisponible');
      return resultat ?? _indisponible('inconnu');
    } catch (_) {
      return _indisponible('indisponible');
    }
  }

  /// Appelle le sélecteur serveur à chaque lecture : aucune autorisation de
  /// mode n'est conservée en cache. Seul `mode: historique` route vers l'ancien
  /// lecteur; une erreur, une réponse invalide ou un mode inconnu n'y retombe
  /// jamais. Le mode session reste aussi protégé par le verrou client [actif].
  Future<Map<String, dynamic>> lireSelonModeEntreprise({
    required String? jeton,
    required String employeeId,
    required String? enterpriseId,
    required String jourHistorique,
    required PauseLectureMode mode,
  }) async {
    final selection = await _selectionnerMode(
      jeton: jeton,
      employeeId: employeeId,
      enterpriseId: enterpriseId,
      mode: mode,
    );
    if (selection['ok'] != true) return selection;

    final planningActif = selection['planning_actif'] as bool;
    final modeServeur = selection['mode'] as String;
    if (modeServeur == 'historique') {
      if (!_jourValide(jourHistorique)) return _indisponible('inconnu');
      final resultat = await _lireAncien(
        employeeId: employeeId,
        enterpriseId: enterpriseId,
        jour: jourHistorique,
      );
      return {
        ...resultat,
        'mode_lecteur': 'historique',
        'planning_actif': planningActif,
      };
    }

    if (modeServeur == 'session') {
      if (!actif) {
        return {
          ..._indisponible('lecteur_desactive'),
          'mode_lecteur': 'session',
          'planning_actif': planningActif,
        };
      }
      final resultat = await lireSession(
        jeton: jeton,
        employeeId: employeeId,
        enterpriseId: enterpriseId,
        mode: mode,
      );
      return {
        ...resultat,
        'mode_lecteur': 'session',
        'planning_actif': planningActif,
      };
    }

    return _indisponible('inconnu');
  }

  Future<Map<String, dynamic>> _selectionnerMode({
    required String? jeton,
    required String employeeId,
    required String? enterpriseId,
    required PauseLectureMode mode,
  }) async {
    if (etatReseauPointages?.call() != true) {
      return _indisponible('indisponible');
    }
    if (jeton == null ||
        jeton.trim().isEmpty ||
        employeeId.trim().isEmpty ||
        enterpriseId == null ||
        enterpriseId.trim().isEmpty) {
      return _indisponible('session');
    }
    if (mode == PauseLectureMode.salarie &&
        !await _verifierTitulaire(
          jeton: jeton,
          employeeId: employeeId,
          enterpriseId: enterpriseId,
        )) {
      return _indisponible('session');
    }

    try {
      final fonction =
          mode == PauseLectureMode.borne ? rpcModeBorne : rpcModeSalarie;
      final brut = await appelRpc(fonction, {'p_jeton': jeton});
      if (brut is! Map) return _indisponible('inconnu');
      final reponse = Map<String, dynamic>.from(brut);
      if (reponse['ok'] == false) return _indisponible('session');
      if (reponse['ok'] != true) return _indisponible('inconnu');

      final entrepriseServeur = reponse['enterprise_id'];
      final planningActif = reponse['planning_actif'];
      final modeServeur = reponse['mode'];
      if (entrepriseServeur is! String ||
          entrepriseServeur.trim().isEmpty ||
          entrepriseServeur.trim().toLowerCase() !=
              enterpriseId.trim().toLowerCase()) {
        return _indisponible('session');
      }
      if (planningActif is! bool ||
          modeServeur is! String ||
          !['historique', 'session'].contains(modeServeur)) {
        return _indisponible('inconnu');
      }
      return {
        'ok': true,
        'enterprise_id': entrepriseServeur,
        'planning_actif': planningActif,
        'mode': modeServeur,
      };
    } catch (_) {
      return _indisponible('indisponible');
    }
  }

  Future<bool> _verifierTitulaire({
    required String jeton,
    required String employeeId,
    required String? enterpriseId,
  }) async {
    if (resoudreSalarieJeton == null) return false;
    try {
      final titulaire = await resoudreSalarieJeton!(jeton);
      return titulaire != null &&
          titulaire.employeeId.trim().isNotEmpty &&
          titulaire.employeeId.trim().toLowerCase() ==
              employeeId.trim().toLowerCase() &&
          enterpriseId != null &&
          enterpriseId.trim().isNotEmpty &&
          titulaire.enterpriseId?.trim().toLowerCase() ==
              enterpriseId.trim().toLowerCase();
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> _decoderSession({
    required dynamic brut,
    required String employeeId,
    required String? enterpriseId,
  }) async {
    if (brut is! Map) return _indisponible('inconnu');
    final reponse = Map<String, dynamic>.from(brut);
    // Une désactivation n'est une réponse métier valide que si le serveur
    // confirme `ok: true`; `ok: false, etat: desactive` est contradictoire et
    // ne doit jamais autoriser le rappel générique.
    if (reponse['ok'] == false) return _indisponible('session');
    if (reponse['ok'] != true) return _indisponible('inconnu');
    // L'état métier a priorité sur l'aiguillage. Un serveur peut répondre
    // `systeme: ancien` avec `etat: inconnu` quand il ne peut pas prouver la
    // pause d'une session ancienne : cette combinaison ne doit jamais appeler
    // le lecteur historique, ni déclencher un rappel fondé sur une absence.
    if (reponse['etat'] == 'inconnu') {
      return {
        'ok': true,
        'systeme': reponse['systeme'] ?? 'inconnu',
        'etat': 'inconnu',
        'trouvee': false,
        if (reponse['raison'] is String) 'raison': reponse['raison'],
      };
    }
    if (reponse['etat'] == 'desactive') {
      // Aucun état personnel n'est exposé; garder distinct le module coupé,
      // même si le serveur n'inclut pas les identifiants dans cette réponse.
      return {
        'ok': true,
        'systeme': reponse['systeme'] ?? 'inconnu',
        'etat': 'desactive',
        'trouvee': false,
      };
    }
    if (!_identiteReponseValide(
      reponse,
      employeeId: employeeId,
      enterpriseId: enterpriseId,
    )) {
      return _indisponible('session');
    }
    if (reponse['systeme'] == 'ancien') {
      final jour = reponse['jour'];
      if (jour is! String || !_jourValide(jour)) {
        return _indisponible('inconnu');
      }
      // Aiguillage explicite seulement. Le résultat reste non atomique avec
      // cette seconde lecture; ne jamais entrer ici après erreur/inconnu.
      return _lireAncien(
        employeeId: employeeId,
        enterpriseId: enterpriseId,
        jour: jour,
      );
    }
    if (reponse['systeme'] != 'versionne') {
      return _indisponible('inconnu');
    }
    final etat = reponse['etat'];
    if (!['prevue', 'sans_pause', 'repos'].contains(etat)) {
      return _indisponible('inconnu');
    }
    final jour = reponse['jour'];
    final entree = reponse['entree'];
    final revisionHoraire = _revisionValide(reponse['revision_horaire']);
    final revisionParametres = _revisionValide(reponse['revision_parametres']);
    if (jour is! String ||
        !_jourValide(jour) ||
        entree is! String ||
        DateTime.tryParse(entree)?.isUtc != true ||
        revisionHoraire == null ||
        revisionParametres == null) {
      return _indisponible('inconnu');
    }
    if (etat == 'prevue') {
      final debut = reponse['debut'];
      final fin = reponse['fin'];
      final minutes = reponse['minutes'];
      if (debut is! String ||
          !_heureValide(debut) ||
          fin is! String ||
          !_heureValide(fin) ||
          minutes is! num ||
          !minutes.isFinite ||
          minutes <= 0 ||
          minutes % 1 != 0) {
        return _indisponible('inconnu');
      }
      return {
        'ok': true,
        'systeme': 'versionne',
        'etat': 'prevue',
        'trouvee': true,
        'jour': jour,
        'entree': DateTime.parse(entree).toUtc().toIso8601String(),
        'debut': debut,
        'fin': fin,
        'minutes': minutes.toInt(),
        'revision_horaire': revisionHoraire,
        'revision_parametres': revisionParametres,
        'revisions_presentes': true,
        'revisions_verifiees': false,
        'file_synchronisee': true,
        'session': 'entree_serveur',
        'cle_cache': _cleCache(
          enterpriseId,
          employeeId,
          jour,
          DateTime.parse(entree).toUtc().toIso8601String(),
          revisionHoraire,
          revisionParametres,
        ),
      };
    }
    return {
      'ok': true,
      'systeme': 'versionne',
      'etat': etat,
      'trouvee': false,
      'jour': jour,
      'entree': DateTime.parse(entree).toUtc().toIso8601String(),
      'revision_horaire': revisionHoraire,
      'revision_parametres': revisionParametres,
      'revisions_presentes': true,
      'revisions_verifiees': false,
      'file_synchronisee': true,
      'session': 'entree_serveur',
      'cle_cache': _cleCache(
        enterpriseId,
        employeeId,
        jour,
        DateTime.parse(entree).toUtc().toIso8601String(),
        revisionHoraire,
        revisionParametres,
      ),
    };
  }

  bool _identiteReponseValide(
    Map<String, dynamic> reponse, {
    required String employeeId,
    required String? enterpriseId,
  }) {
    final employeeServeur = reponse['employee_id'];
    final enterpriseServeur = reponse['enterprise_id'];
    return employeeServeur is String &&
        enterpriseServeur is String &&
        employeeServeur.trim().isNotEmpty &&
        enterpriseServeur.trim().isNotEmpty &&
        employeeId.trim().isNotEmpty &&
        enterpriseId != null &&
        enterpriseId.trim().isNotEmpty &&
        employeeServeur.trim().toLowerCase() ==
            employeeId.trim().toLowerCase() &&
        enterpriseServeur.trim().toLowerCase() ==
            enterpriseId.trim().toLowerCase();
  }

  Map<String, dynamic>? _revisionValide(Object? brut) {
    if (brut is! Map) return null;
    final type = brut['type'];
    final id = brut['id'];
    if (!['semaine', 'modele', 'exception'].contains(type) ||
        id is! String ||
        !RegExp(r'^[1-9]\d*$').hasMatch(id)) {
      return null;
    }
    return {'type': type, 'id': id};
  }

  bool _heureValide(String valeur) =>
      RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(valeur);

  bool _jourValide(String jour) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(jour)) return false;
    final date = DateTime.tryParse('${jour}T00:00:00Z');
    return date != null && date.toIso8601String().substring(0, 10) == jour;
  }

  String? _cleCache(
    String? enterpriseId,
    String employeeId,
    String jour,
    String entree,
    Map<String, dynamic> horaire,
    Map<String, dynamic> parametres,
  ) {
    if (enterpriseId == null || enterpriseId.isEmpty) return null;
    return '\u001f$enterpriseId\u001f$employeeId\u001f$jour\u001f$entree\u001f'
        '${horaire['type']}:${horaire['id']}\u001f'
        '${parametres['type']}:${parametres['id']}';
  }

  /// Voie historique explicitement choisie quand le lecteur versionné est
  /// configuré à l'arrêt. Elle n'est jamais un secours après une réponse
  /// inconnue/erreur d'une lecture versionnée.
  Future<Map<String, dynamic>> lire({
    required String? jeton,
    required String employeeId,
    required String? enterpriseId,
    required String jour,
    required PauseLectureMode mode,
  }) async {
    if (actif) return _indisponible('inconnu');
    if (!_jourValide(jour) ||
        employeeId.trim().isEmpty ||
        enterpriseId == null ||
        enterpriseId.trim().isEmpty) {
      return _indisponible('inconnu');
    }
    if (mode == PauseLectureMode.salarie) {
      if (jeton == null ||
          jeton.trim().isEmpty ||
          !await _verifierTitulaire(
            jeton: jeton,
            employeeId: employeeId,
            enterpriseId: enterpriseId,
          )) {
        return _indisponible('session');
      }
    }
    return _lireAncien(
      employeeId: employeeId,
      enterpriseId: enterpriseId,
      jour: jour,
    );
  }

  Future<Map<String, dynamic>> _lireAncien({
    required String employeeId,
    required String? enterpriseId,
    required String jour,
  }) async {
    if (enterpriseId == null || enterpriseId.isEmpty) {
      return _indisponible('indisponible');
    }
    try {
      final brut = await appelRpc(rpcAncienne, {
        'p_employee': employeeId,
        'p_enterprise': enterpriseId,
        'p_jour': jour,
      });
      if (brut is! Map || brut['trouvee'] is! bool) {
        return _indisponible('inconnu');
      }
      final reponse = Map<String, dynamic>.from(brut);
      if (reponse['trouvee'] == true) {
        final debut = reponse['debut'];
        final fin = reponse['fin'];
        final minutes = reponse['minutes'];
        if (debut is! String ||
            !_heureValide(debut) ||
            fin is! String ||
            !_heureValide(fin) ||
            minutes is! num ||
            !minutes.isFinite ||
            minutes <= 0 ||
            minutes % 1 != 0) {
          return _indisponible('inconnu');
        }
        return {
          ...reponse,
          'ok': true,
          'etat': 'prevue',
          'systeme': 'ancien',
          'minutes': minutes.toInt(),
        };
      }
      // La RPC historique peut renvoyer trouvee:false après une erreur
      // interne; ce résultat ne prouve donc pas l'absence de pause.
      return {
        ...reponse,
        'ok': reponse['ok'] ?? true,
        'etat': 'inconnu',
        'systeme': 'ancien',
      };
    } catch (_) {
      return _indisponible('indisponible');
    }
  }

  Map<String, dynamic> _indisponible(String etat) => {
    'ok': false,
    'systeme': 'inconnu',
    'etat': etat,
    'trouvee': false,
  };
}
