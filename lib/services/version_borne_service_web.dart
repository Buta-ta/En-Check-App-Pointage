// lib/services/version_borne_service_web.dart
// Version de l'application + détection de nouvelle publication + diagnostic
// de la borne — implémentation WEB (PWA Chrome sur tablette, comme la chaîne
// de pointage réelle).
//
// Deux mécanismes honnêtes, sans rien affirmer d'inconnu :
//  1. « Nouvelle version disponible » : au démarrage, la signature du bundle
//     (main.dart.js : ETag / Last-Modified / Content-Length) est mémorisée ;
//     à chaque vérification, une requête fraîche (anti-cache) compare. Si le
//     bundle servi a changé, une publication a eu lieu — le cache PWA de la
//     tablette sert alors du vieux code, exactement le cas constaté le 5/12.
//  2. Diagnostic : chaque test renvoie une mesure réelle ou « non vérifié ».

import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;

import 'borne_service.dart';

class VersionBorneService {
  /// Version compilée dans le bundle. Les builds CI injectent
  /// `--dart-define=APP_VERSION=1.0.0+<sha>` ; sinon on affiche la version de
  /// secours du dépôt. Jamais d'affirmation : la version servie est mesurée
  /// à part (version.json).
  static const String versionBuild =
      String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0+1');

  static String? _referenceBundle;
  static String? _derniereSignature;

  static String _url(String chemin) {
    final antiCache = DateTime.now().millisecondsSinceEpoch;
    return '$chemin?v=$antiCache';
  }

  /// Signature du bundle servi (main.dart.js). Renvoie null si le serveur ne
  /// livre aucune métadonnée exploitable : alors « non vérifié », jamais faux.
  static Future<String?> _signatureBundle() async {
    try {
      final reponse = await html.HttpRequest.request(
        _url('main.dart.js'),
        method: 'HEAD',
        requestHeaders: {'Cache-Control': 'no-store'},
      ).timeout(const Duration(seconds: 8));
      final etag = reponse.responseHeaders?['etag'];
      final maj = reponse.responseHeaders?['last-modified'];
      final taille = reponse.responseHeaders?['content-length'];
      if (etag != null && etag.isNotEmpty) return 'e:$etag';
      if (maj != null && maj.isNotEmpty) return 'm:$maj';
      if (taille != null && taille.isNotEmpty) return 't:$taille';
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Mémorise la signature du bundle AU DÉMARRAGE : c'est la référence « la
  /// version que fait tourner cette tablette ».
  static Future<void> capturerReference() async {
    _referenceBundle = await _signatureBundle();
    _derniereSignature = _referenceBundle;
  }

  /// Vrai si le bundle servi a changé depuis le démarrage de l'application.
  /// Inconnu (false) si la mesure est impossible — on n'affirme rien.
  static Future<bool> nouvelleVersionDisponible() async {
    final signature = await _signatureBundle();
    _derniereSignature = signature;
    if (signature == null || _referenceBundle == null) return false;
    return signature != _referenceBundle;
  }

  /// Le fichier de version publié avec le build (version + date de publication).
  /// Renvoie des nulls si le fichier est absent ou illisible.
  static Future<Map<String, String?>> lireVersionServie() async {
    try {
      final brut = await html.HttpRequest.getString(_url('version.json'))
          .timeout(const Duration(seconds: 8));
      final donnees = jsonDecode(brut) as Map<String, dynamic>;
      return {
        'version': donnees['version']?.toString(),
        'maj': donnees['maj']?.toString(),
      };
    } catch (_) {
      return {'version': null, 'maj': null};
    }
  }

  /// Vide le cache PWA (service worker + caches) puis recharge : c'est la
  /// « remise à jour » sans passer par les réglages du navigateur.
  static Future<void> actualiserApplication() async {
    try {
      final conteneur = html.window.navigator.serviceWorker;
      if (conteneur != null) {
        final inscriptions = await conteneur.getRegistrations();
        for (final inscription in inscriptions) {
          await inscription.unregister();
        }
      }
    } catch (_) {}
    try {
      final caches = html.window.caches;
      if (caches != null) {
        final noms = await caches.keys();
        for (final nom in noms) {
          await caches.delete(nom);
        }
      }
    } catch (_) {}
    html.window.location.reload();
  }

  /// Diagnostic de la borne : chaque ligne = une mesure réelle ou
  /// « non vérifié ». Jamais de faux « OK ».
  static Future<Map<String, dynamic>> diagnostiquer() async {
    final resultats = <String, dynamic>{};

    // ── 1. Réseau / serveur : latence de la lecture de version.json ──────
    final debut = DateTime.now();
    final versionServie = await lireVersionServie();
    final fin = DateTime.now();
    final servie = versionServie['version'];
    if (servie != null) {
      resultats['reseau'] = {
        'etat': 'ok',
        'detail':
            'Serveur joignable (${fin.difference(debut).inMilliseconds} ms) — version publiée : $servie'
                '${versionServie['maj'] != null ? ' du ${versionServie['maj']}' : ''}',
      };
    } else {
      resultats['reseau'] = {
        'etat': 'inconnu',
        'detail':
            'Version publiée illisible (${fin.difference(debut).inMilliseconds} ms) — réseau ou fichier absent',
      };
    }

    // ── 2. Version : la version compilée vs le bundle servi ─────────────
    final nouvelle = await nouvelleVersionDisponible();
    resultats['version'] = {
      'etat': nouvelle ? 'attention' : 'ok',
      'detail': nouvelle
          ? 'Nouvelle version disponible : cette tablette fait tourner l\'ancien bundle (cache). Actualisez l\'application.'
          : 'Version en cours : $versionBuild'
              '${_derniereSignature == null ? ' (bundle non vérifiable)' : ' — bundle à jour'}',
    };

    // ── 3. Cache / service worker ───────────────────────────────────────
    try {
      final caches = html.window.caches;
      final noms = caches != null ? await caches.keys() : <String>[];
      final sw = html.window.navigator.serviceWorker;
      final controle = sw?.controller != null;
      resultats['cache'] = {
        'etat': 'ok',
        'detail': '${noms.length} cache(s) local(aux) — service worker '
            '${controle ? 'actif' : 'non actif'}',
      };
    } catch (_) {
      resultats['cache'] = {
        'etat': 'inconnu',
        'detail': 'État du cache non vérifiable sur cet appareil',
      };
    }

    // ── 4. Caméra : permission + ouverture/fermeture immédiate ─────────
    try {
      final flux = await html.window.navigator.mediaDevices
          ?.getUserMedia({'video': true})
          .timeout(const Duration(seconds: 10));
      if (flux == null) {
        resultats['camera'] = {
          'etat': 'inconnu',
          'detail': 'Caméra non vérifiable sur cet appareil',
        };
      } else {
        for (final piste in flux.getTracks()) {
          piste.stop();
        }
        resultats['camera'] = {
          'etat': 'ok',
          'detail': 'Caméra accessible (flux ouvert puis fermé)',
        };
      }
    } catch (e) {
      resultats['camera'] = {
        'etat': 'echec',
        'detail': 'Caméra inaccessible : ${e.runtimeType}',
      };
    }

    // ── 5. Stockage ─────────────────────────────────────────────────────
    try {
      final estimation = await html.window.navigator.storage
          ?.estimate()
          .timeout(const Duration(seconds: 8));
      if (estimation == null) {
        resultats['stockage'] = {
          'etat': 'inconnu',
          'detail': 'Stockage non vérifiable sur cet appareil',
        };
      } else {
        final usage = (estimation['usage'] as num?)?.toInt() ?? 0;
        final quota = (estimation['quota'] as num?)?.toInt() ?? 0;
        final mo = (int valeur) => (valeur / (1024 * 1024)).toStringAsFixed(1);
        resultats['stockage'] = {
          'etat': 'ok',
          'detail': '${mo(usage)} Mo utilisés sur ${mo(quota)} Mo disponibles',
        };
      }
    } catch (_) {
      resultats['stockage'] = {
        'etat': 'inconnu',
        'detail': 'Stockage non vérifiable sur cet appareil',
      };
    }

    // ── 6. Bail de borne ────────────────────────────────────────────────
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
