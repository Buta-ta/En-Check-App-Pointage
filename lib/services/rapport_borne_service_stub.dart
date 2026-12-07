// lib/services/rapport_borne_service_stub.dart
// Rapport périodique de l'état de la borne — version NON WEB (APK, tests).
// La batterie n'est pas mesurée sans dépendance native : on envoie NULL
// (« non vérifié »), jamais un chiffre inventé. Version et dernière synchro
// restent rapportées.

import 'dart:async';

import 'borne_service.dart';
import 'supabase_service.dart';
import 'version_borne_service.dart';

class RapportBorneService {
  static Timer? _timer;
  static bool _envoiEnCours = false;

  static const Duration _periode = Duration(minutes: 5);

  static void demarrer() {
    _timer ??= Timer.periodic(_periode, (_) => envoyerMaintenant());
  }

  static void arreter() {
    _timer?.cancel();
    _timer = null;
  }

  static Future<void> envoyerMaintenant() async {
    if (_envoiEnCours) return;
    final jeton = BorneService.jetonBorne;
    if (jeton == null || jeton.isEmpty) return;
    _envoiEnCours = true;
    try {
      final derniereSynchro = await BorneService.getDerniereSynchro();
      await SupabaseService.client.rpc(
        'encheck_borne_rapport',
        params: {
          'p_jeton_borne': jeton,
          'p_version_app': VersionBorneService.versionBuild,
          'p_derniere_synchro': derniereSynchro?.toUtc().toIso8601String(),
          'p_batterie_pct': null,
        },
      );
    } catch (_) {
      // Un rapport perdu n'est jamais critique : le prochain partira.
    } finally {
      _envoiEnCours = false;
    }
  }
}
