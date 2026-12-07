// lib/services/rapport_borne_service_web.dart
// Rapport périodique de l'état de la borne vers le serveur (« heartbeat ») :
// version de l'app, dernière synchro, niveau de batterie. C'est ce rapport
// qui alimente la supervision des bornes côté gérant (« en ligne » = dernier
// rapport reçu dans les 5 minutes — jamais déclaré, toujours déduit).
//
// WEB (PWA Chrome sur tablette) : la batterie est mesurée avec l'API du
// navigateur ; si elle n'est pas disponible, on envoie NULL — « non vérifié »,
// jamais un chiffre inventé.

import 'dart:async';
import 'dart:html' as html;

import 'borne_service.dart';
import 'supabase_service.dart';
import 'version_borne_service.dart';

class RapportBorneService {
  static Timer? _timer;
  static bool _envoiEnCours = false;

  /// Période du rapport : 5 minutes — un tout petit envoi, aucune mesure
  /// faite quand la borne n'est pas authentifiée (exigence énergie).
  static const Duration _periode = Duration(minutes: 5);

  /// Démarre les rapports périodiques (appelé une fois par l'écran).
  static void demarrer() {
    _timer ??= Timer.periodic(_periode, (_) => envoyerMaintenant());
  }

  static void arreter() {
    _timer?.cancel();
    _timer = null;
  }

  /// Envoie un rapport maintenant (tous les 5 min, à l'activation de la
  /// borne, et après une synchro). Ne fait rien sans jeton de borne.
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
          'p_batterie_pct': await _batteriePct(),
        },
      );
    } catch (_) {
      // Un rapport perdu n'est jamais critique : le prochain partira.
    } finally {
      _envoiEnCours = false;
    }
  }

  /// Niveau de batterie en pourcentage, ou null si non mesurable
  /// (« non vérifié » — jamais supposé).
  static Future<int?> _batteriePct() async {
    try {
      final futur = (html.window.navigator as dynamic).getBattery();
      if (futur is! Future) return null;
      final batterie = await futur.timeout(const Duration(seconds: 2));
      final level = (batterie as dynamic).level;
      if (level is num) {
        return (level * 100).round().clamp(0, 100);
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
