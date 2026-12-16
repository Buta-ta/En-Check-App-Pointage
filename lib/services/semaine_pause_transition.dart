/// Client préparatoire au contrat de lecture de pause par système de planning.
///
/// Le raccordement reste désactivé en production tant que les RPC privées ne
/// sont pas déployées et validées par l'équipe base. Cette classe est séparée
/// de Supabase pour tester le routage avec des réponses simulées.
typedef PauseRpc = Future<dynamic> Function(
  String function,
  Map<String, dynamic> params,
);

enum PauseLectureMode { salarie, borne }

class SemainePauseTransition {
  const SemainePauseTransition({
    required this.appelRpc,
    required this.actif,
  });

  static const String rpcSalarie = 'encheck_semaine_transition_pause_salarie';
  static const String rpcBorne = 'encheck_semaine_transition_pause_borne';
  static const String rpcAncienne = 'encheck_pause_prevue';

  /// Faux par défaut et ne doit être activé qu'après validation de la recette.
  final bool actif;
  final PauseRpc appelRpc;

  Future<Map<String, dynamic>> lire({
    required String? jeton,
    required String employeeId,
    required String? enterpriseId,
    required String jour,
    required PauseLectureMode mode,
  }) async {
    if (!_jourValide(jour)) return _indisponible('inconnu');

    // Mode provisoire : aucun appel aux RPC prototypes tant que l'option est
    // désactivée. On conserve le lecteur historique actuel.
    if (!actif) {
      return _lireAncien(
        employeeId: employeeId,
        enterpriseId: enterpriseId,
        jour: jour,
      );
    }

    if (jeton == null || jeton.isEmpty) {
      return _indisponible('session');
    }

    final nomRpc = mode == PauseLectureMode.borne ? rpcBorne : rpcSalarie;
    final params = <String, dynamic>{
      'p_jeton': jeton,
      'p_jour': jour,
      if (mode == PauseLectureMode.borne) 'p_employee': employeeId,
    };

    dynamic brut;
    try {
      brut = await appelRpc(nomRpc, params);
    } catch (_) {
      // Pas de repli ancien après erreur : la bascule et la session sont
      // inconnues. Ne jamais journaliser l'exception qui pourrait contenir
      // des détails de requête ou de réponse.
      return _indisponible('indisponible');
    }

    if (brut is! Map || brut['ok'] != true) {
      return _indisponible('inconnu');
    }

    switch (brut['systeme']) {
      case 'ancien':
        return _lireAncien(
          employeeId: employeeId,
          enterpriseId: enterpriseId,
          jour: jour,
        );
      case 'versionne':
        return _lireVersionne(brut);
      default:
        // Une réponse mal formée ou issue d'un système inconnu n'autorise
        // jamais à interroger l'ancien planning.
        return _indisponible('inconnu');
    }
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
      return {
        ...reponse,
        'ok': reponse['ok'] ?? true,
        'etat': reponse['etat'] is String
            ? reponse['etat']
            : (reponse['trouvee'] == true ? 'prevue' : 'sans_pause'),
        'systeme': 'ancien',
      };
    } catch (_) {
      return _indisponible('indisponible');
    }
  }

  Map<String, dynamic> _lireVersionne(Map brut) {
    switch (brut['etat']) {
      case 'prevue':
        final debut = brut['debut'];
        final fin = brut['fin'];
        final minutes = brut['minutes'];
        if (debut is! String ||
            fin is! String ||
            minutes is! num ||
            minutes <= 0) {
          return _indisponible('inconnu');
        }
        return {
          'ok': true,
          'systeme': 'versionne',
          'etat': 'prevue',
          'trouvee': true,
          'debut': debut,
          'fin': fin,
          'minutes': minutes.toInt(),
        };
      case 'sans_pause':
      case 'repos':
      case 'inconnu':
        return {
          'ok': true,
          'systeme': 'versionne',
          'etat': brut['etat'],
          'trouvee': false,
        };
      default:
        return _indisponible('inconnu');
    }
  }

  Map<String, dynamic> _indisponible(String etat) => {
        'ok': false,
        'systeme': 'inconnu',
        'etat': etat,
        'trouvee': false,
      };

  bool _jourValide(String jour) =>
      RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(jour);
}
