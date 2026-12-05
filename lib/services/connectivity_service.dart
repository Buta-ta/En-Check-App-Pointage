import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

class ConnectivityService {
  static final Connectivity _connectivity = Connectivity();
  static bool _isOnline = true;

  // ═══════════════════════════════════════════════════════════
  // 🌐 VÉRIFIER SI ON EST EN LIGNE
  // ═══════════════════════════════════════════════════════════
  static bool get isOnline => _isOnline;

  /// État pour l'UI : la pastille « Hors ligne » s'abonne ici et ne se
  /// redessine que quand l'état réseau change vraiment (jamais de
  /// rafraîchissement inutile — exigence énergie).
  static final ValueNotifier<bool> etatEnLigne = ValueNotifier<bool>(true);

  /// Permet aux tests widget de forcer le mode hors-ligne sans lancer le plugin.
  static void setOnlineForTest(bool value) {
    _isOnline = value;
    etatEnLigne.value = value;
  }

  // ═══════════════════════════════════════════════════════════
  // 🚀 INITIALISER LE SERVICE
  // ═══════════════════════════════════════════════════════════
  static Future<void> initialize() async {
    await _verifierConnexion();

    _connectivity.onConnectivityChanged.listen((results) {
      _isOnline = results.any((result) => result != ConnectivityResult.none);
      etatEnLigne.value = _isOnline;
    });
  }

  // ═══════════════════════════════════════════════════════════
  // 🔍 VÉRIFIER LA CONNEXION ACTUELLE
  // ═══════════════════════════════════════════════════════════
  static Future<bool> _verifierConnexion() async {
    final results = await _connectivity.checkConnectivity();
    _isOnline = results.any((result) => result != ConnectivityResult.none);
    etatEnLigne.value = _isOnline;
    return _isOnline;
  }

  // ═══════════════════════════════════════════════════════════
  // 🔄 RAFRAÎCHIR LE STATUT
  // ═══════════════════════════════════════════════════════════
  static Future<bool> rafraichirStatut() async {
    return await _verifierConnexion();
  }
}
