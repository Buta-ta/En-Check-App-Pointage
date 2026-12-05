// lib/services/correction_service.dart
// Demandes de correction de pointage (§ parcours employé) — lecture et
// écriture SCOPÉES SESSION : jamais un identifiant d'employé en paramètre,
// le jeton de session (secret 256 bits, haché, expirable) prouve seul
// l'identité. Les écritures passent par les RPC serveur (jamais d'écriture
// directe sur `attendances` ni `encheck_pauses`).
//
// Contrat de retour (même grammaire que PauseService.mesPauses) :
//   demander()  → {ok: true, id: '…'} | {ok: false, erreur: 'session' | 'champs' | '…'}
//   mesDemandes() → {ok: true, demandes: [...]} | {ok: false, erreur: 'session' | …}

import 'supabase_service.dart';
import 'trusted_punch_service.dart';

class CorrectionService {
  static const List<String> typesDemande = [
    'entree_manquante',
    'sortie_manquante',
    'heure_incorrecte',
    'pointage_en_double',
    'autre',
  ];

  /// Libellés affichés (jamais de saisie libre pour le type : c'est un
  /// vocabulaire fermé, le champ « détail » porte la précision).
  static String libelleType(String type) {
    switch (type) {
      case 'entree_manquante':
        return 'Entrée manquante';
      case 'sortie_manquante':
        return 'Sortie manquante';
      case 'heure_incorrecte':
        return 'Heure incorrecte';
      case 'pointage_en_double':
        return 'Pointage en double';
      default:
        return 'Autre';
    }
  }

  static String libelleStatut(String statut) {
    switch (statut) {
      case 'en_attente':
        return 'En attente';
      case 'acceptee':
        return 'Acceptée';
      case 'refusee':
        return 'Refusée';
      default:
        return statut;
    }
  }

  /// Envoyer une demande de correction pour un jour donné.
  static Future<Map<String, dynamic>> demander({
    required DateTime jour,
    required String type,
    String? heureProposee,
    String? detail,
  }) async {
    final jeton = TrustedPunchService.jeton;
    if (jeton == null || jeton.isEmpty) {
      return {'ok': false, 'erreur': 'sans_session'};
    }
    if (!typesDemande.contains(type)) {
      return {'ok': false, 'erreur': 'champs'};
    }
    try {
      final res = await SupabaseService.client.rpc(
        'encheck_correction_demander',
        params: {
          'p_jeton': jeton,
          'p_jour': jour.toIso8601String().substring(0, 10),
          'p_type': type,
          'p_detail': detail ?? '',
          'p_heure_proposee': heureProposee,
        },
      ) as Map<String, dynamic>;
      if (res['ok'] == true) {
        return {'ok': true, 'id': res['id']};
      }
      return {'ok': false, 'erreur': 'indisponible'};
    } catch (e) {
      final texte = e.toString();
      if (texte.contains('42501') || texte.toLowerCase().contains('session')) {
        return {'ok': false, 'erreur': 'session'};
      }
      return {'ok': false, 'erreur': 'indisponible'};
    }
  }

  /// Les demandes de la personne identifiée (30 derniers jours).
  static Future<Map<String, dynamic>> mesDemandes({int jours = 30}) async {
    final jeton = TrustedPunchService.jeton;
    if (jeton == null || jeton.isEmpty) {
      return {'ok': false, 'erreur': 'sans_session'};
    }
    try {
      final res = await SupabaseService.client.rpc(
        'encheck_correction_mes_demandes',
        params: {'p_jeton': jeton, 'p_jours': jours},
      ) as List<dynamic>;
      final demandes = res
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      return {'ok': true, 'demandes': demandes};
    } catch (e) {
      final texte = e.toString();
      if (texte.contains('42501') || texte.toLowerCase().contains('session')) {
        return {'ok': false, 'erreur': 'session'};
      }
      return {'ok': false, 'erreur': 'indisponible'};
    }
  }
}
