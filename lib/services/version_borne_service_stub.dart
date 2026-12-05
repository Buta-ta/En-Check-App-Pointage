// lib/services/version_borne_service_stub.dart
// Hors navigateur (APK, tests) : aucune mesure n'est possible, on le dit.
// Jamais de faux « OK » — même contrat que l'implémentation web.

import 'borne_service.dart';

class VersionBorneService {
  static const String versionBuild =
      String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0+1');

  static Future<void> capturerReference() async {}

  static Future<bool> nouvelleVersionDisponible() async => false;

  static Future<Map<String, String?>> lireVersionServie() async =>
      {'version': null, 'maj': null};

  /// Sans navigateur, aucun cache PWA à vider : rien à faire.
  static Future<void> actualiserApplication() async {}

  static Future<Map<String, dynamic>> diagnostiquer() async {
    final resultats = <String, dynamic>{
      'reseau': {
        'etat': 'inconnu',
        'detail': 'Vérification réservée à la PWA (Chrome) sur la tablette',
      },
      'version': {
        'etat': 'inconnu',
        'detail': 'Version en cours : $versionBuild — publication non vérifiable',
      },
      'cache': {
        'etat': 'inconnu',
        'detail': 'Cache non vérifiable hors navigateur',
      },
      'camera': {
        'etat': 'inconnu',
        'detail': 'Caméra non vérifiable hors navigateur',
      },
      'stockage': {
        'etat': 'inconnu',
        'detail': 'Stockage non vérifiable hors navigateur',
      },
    };
    try {
      final bail = await BorneService.aUnBailValide();
      resultats['bail'] = {
        'etat': bail ? 'ok' : 'attention',
        'detail': bail
            ? 'Bail de borne actif sur cette tablette'
            : 'Aucun bail de borne actif — la borne est à activer',
      };
    } catch (_) {
      resultats['bail'] = {
        'etat': 'inconnu',
        'detail': 'État du bail non vérifiable',
      };
    }
    return resultats;
  }
}
