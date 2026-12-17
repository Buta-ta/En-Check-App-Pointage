import 'dart:async';
import 'dart:convert';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';
import 'security_service.dart';
import 'connectivity_service.dart';
import 'trusted_punch_service.dart';
import 'supabase_service.dart';

class LocalDatabase {
  // ═══════════════════════════════════════════════════════════
  // 🔐 VÉRIFICATEURS LOCAUX
  // ═══════════════════════════════════════════════════════════
  static const String _boxAuth = 'encheck_auth_local';
  static const String _boxPointagesPendingMeta = 'pointages_pending_meta';
  static final String _pointagesPendingInstance = const Uuid().v4();
  static Future<void> _generationPointagesEnSerie = Future<void>.value();
  static bool _generationPointagesValide = true;
  static bool _etatSynchronisationValide = true;

  /// Incrémente avant chaque mutation de la file. En cas d'échec, l'état de
  /// synchronisation reste invalide; une lecture de session échouera fermée.
  static Future<bool> _incrementerGenerationPointages() {
    final resultat = Completer<bool>();
    _generationPointagesEnSerie = _generationPointagesEnSerie.then((_) async {
      try {
        final meta = await Hive.openBox(_boxPointagesPendingMeta);
        final valeur = meta.get('generation', defaultValue: 0);
        if (valeur is! int || valeur < 0 || valeur >= 9007199254740990) {
          _generationPointagesValide = false;
          await meta.put('sync_state', 'erreur');
          resultat.complete(false);
          return;
        }
        // Invalider d'abord toute capture de synchronisation avant d'avancer
        // la génération; un lecteur ne doit pas observer l'ancien état prêt.
        await meta.put('sync_state', 'inconnu');
        await meta.put('generation', valeur + 1);
        resultat.complete(true);
      } catch (_) {
        _generationPointagesValide = false;
        resultat.complete(false);
      }
    });
    return resultat.future;
  }

  /// État communiqué par le synchroniseur. `synchronise` n'est écrit qu'après
  /// une passe réussie et une vérification de la file encore vide.
  static Future<void> definirEtatSynchronisationPointages(String etat) async {
    const etats = {'inconnu', 'en_cours', 'synchronise', 'erreur'};
    try {
      final meta = await Hive.openBox(_boxPointagesPendingMeta);
      await meta.put('sync_state', etats.contains(etat) ? etat : 'erreur');
      _etatSynchronisationValide = true;
    } catch (_) {
      _etatSynchronisationValide = false;
      rethrow;
    }
  }

  /// Instantané local utilisé autour d'une lecture de session. L'instance
  /// change à chaque démarrage du processus; la génération persistante change
  /// avant chaque ajout/retrait, même si la file redevient vide.
  static Future<Map<String, dynamic>> instantaneFilePointages({
    required bool enLigne,
  }) async {
    final meta = await Hive.openBox(_boxPointagesPendingMeta);
    final generation = meta.get('generation', defaultValue: 0);
    final pending = await getPointagesPending();
    return {
      'enLigne': enLigne,
      'etat':
          _generationPointagesValide && _etatSynchronisationValide
              ? meta.get('sync_state', defaultValue: 'inconnu')
              : 'erreur',
      'enAttente': pending.length,
      'instance': _pointagesPendingInstance,
      'generation': generation,
    };
  }

  static Future<void> memoriserVerificateur(
    String employeeId,
    String secret, {
    bool parQr = false,
  }) async {
    try {
      final box = await Hive.openBox(_boxAuth);
      final v = SecurityService.creerVerificateur(secret);
      await box.put((parQr ? 'qr:' : 'pin:') + employeeId, {
        'sel': v['sel'],
        'empreinte': v['empreinte'],
        'quand': DateTime.now().toIso8601String(),
      });
      if (parQr) {
        await box.put('idx:' + SecurityService.indexer(secret), employeeId);
      }
    } catch (e) {
      print('⚠️ memoriserVerificateur : $e');
    }
  }

  static Future<bool> verifierLocal(
    String employeeId,
    String secret, {
    bool parQr = false,
  }) async {
    try {
      final box = await Hive.openBox(_boxAuth);
      final brut = box.get((parQr ? 'qr:' : 'pin:') + employeeId);
      if (brut == null) return false;
      final v = Map<String, dynamic>.from(brut);
      return SecurityService.verifierVerificateur(
        secret,
        v['sel'] as String?,
        v['empreinte'] as String?,
      );
    } catch (e) {
      return false;
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 💾 SAUVEGARDER UN POINTAGE EN ATTENTE
  // ═══════════════════════════════════════════════════════════
  static Future<int> sauvegarderPointagePending({
    required String employeeId,
    required String enterpriseId,
    required String checkType,
    String method = 'pin',
    String? clientRef,
    String? intention,
  }) async {
    var box = Hive.box('pointages_pending');
    final maintenant = DateTime.now();
    final checkTime = maintenant.toIso8601String();
    final int? delai = TrustedPunchService.ecouleSecondes();
    // ⭐ JETON D'INTENTION (conception pauses, 22/11) : quand un pointage
    //    accompagne la fermeture d'une pause (fin de journée pendant pause),
    //    les deux écritures portent LE MÊME jeton — la référence unique du
    //    pointage EST ce jeton : renvoyer la même décision ne crée jamais de
    //    doublon (la base l'accepte une seule fois).
    final String reference =
        clientRef ?? TrustedPunchService.nouvelleReference();
    final DateTime? ancre = TrustedPunchService.ancreUtc;
    final DateTime? instantUtc =
        (ancre != null && delai != null)
            ? ancre.add(Duration(seconds: delai)).toUtc()
            : null;

    final data = {
      'employee_id': employeeId,
      'enterprise_id': enterpriseId,
      'check_type': checkType,
      'check_time': checkTime,
      'method': method,
      'created_at': checkTime,
      'delai_secondes': delai,
      'ancre_utc': (ancre == null ? null : ancre.toIso8601String()),
      'instant_utc': (instantUtc == null ? null : instantUtc.toIso8601String()),
      'client_ref': reference,
      'jeton': TrustedPunchService.jeton,
      'intention': intention,
    };

    await _incrementerGenerationPointages();
    int id = await box.add(data);
    print(
      '💾 Pointage en attente : $checkTime (délai: ${delai ?? "inconnu"}s, réf: $reference)',
    );
    return id;
  }

  // ═══════════════════════════════════════════════════════════
  // 📋 RÉCUPÉRER TOUS LES POINTAGES PENDING
  // ═══
  static Future<List<Map<String, dynamic>>> getPointagesPending() async {
    var box = Hive.box('pointages_pending');
    List<Map<String, dynamic>> results = [];
    for (var i = 0; i < box.length; i++) {
      var key = box.keyAt(i);
      var value = Map<String, dynamic>.from(box.getAt(i));
      value['id'] = key;
      results.add(value);
    }
    results.sort(
      (a, b) =>
          (a['check_time'] as String).compareTo(b['check_time'] as String),
    );
    return results;
  }

  static Future<List<Map<String, dynamic>>> getPointagesPendingParEmploye(
    String employeeId,
  ) async {
    var box = Hive.box('pointages_pending');
    List<Map<String, dynamic>> results = [];
    for (var i = 0; i < box.length; i++) {
      var val = Map<String, dynamic>.from(box.getAt(i));
      if (val['employee_id'] == employeeId) {
        val['id'] = box.keyAt(i);
        results.add(val);
      }
    }
    results.sort(
      (a, b) =>
          (b['check_time'] as String).compareTo(a['check_time'] as String),
    );
    return results;
  }

  static Future<void> supprimerPointagePending(int id) async {
    var box = Hive.box('pointages_pending');
    if (!box.containsKey(id)) return;
    await _incrementerGenerationPointages();
    await box.delete(id);
  }

  static Future<Map<String, dynamic>?> dernierPointageLocal(
    String employeeId,
  ) async {
    var list = await getPointagesPendingParEmploye(employeeId);
    return list.isNotEmpty ? list.first : null;
  }

  // ═════════════════════════════════════════════════════════
  // 🔍 OBTENIR LE VRAI DERNIER POINTAGE (FUSION)
  // ══
  static Future<Map<String, dynamic>?> dernierPointageCombine(
    String employeeId,
  ) async {
    Map<String, dynamic>? localPointage;
    Map<String, dynamic>? supabasePointage;
    try {
      localPointage = await dernierPointageLocal(employeeId);
    } catch (e) {}
    if (ConnectivityService.isOnline) {
      try {
        supabasePointage = await SupabaseService.dernierPointage(employeeId);
      } catch (e) {}
    }
    if (localPointage == null && supabasePointage == null) return null;
    if (localPointage != null && supabasePointage == null) return localPointage;
    if (localPointage == null && supabasePointage != null)
      return supabasePointage;
    try {
      final dateLocal = DateTime.parse(localPointage!['check_time'] as String);
      final dateSupabase = DateTime.parse(
        supabasePointage!['check_time'] as String,
      );
      return dateLocal.isAfter(dateSupabase) ? localPointage : supabasePointage;
    } catch (e) {
      return localPointage;
    }
  }

  // ══════════════════════════════════════════════════════
  // 🏢 CACHER LES ENTREPRISES
  // ══
  static Future<void> cacherEntreprises(
    List<Map<String, dynamic>> entreprises,
  ) async {
    var box = Hive.box('enterprises_cache');
    await box.clear();
    for (var entreprise in entreprises) {
      await box.put(entreprise['id'], entreprise);
    }
  }

  static Future<List<Map<String, dynamic>>> getEntreprisesCache() async {
    var box = Hive.box('enterprises_cache');
    return box.values.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  // ═══════════════════════════════════════════════
  // 👥 CACHER LES EMPLOYÉS
  // ══
  static Future<void> cacherEmployees(
    List<Map<String, dynamic>> employees,
  ) async {
    var box = Hive.box('employees_cache');
    for (var employee in employees) {
      await box.put(employee['id'], employee);
    }
  }

  static Future<List<Map<String, dynamic>>> getEmployeesCache() async {
    var box = Hive.box('employees_cache');
    return box.values.map((e) => Map<String, dynamic>.from(e)).toList();
  }

  /// 🪪 CONTRAT D'ACCÈS (25/10/2026) — compléter une fiche légère depuis une
  /// ligne d'enrôlement facial (si elle porte des champs d'identité).
  /// Ajout UNIQUEMENT : une clé déjà présente n'est jamais remplacée — une
  /// fiche mémorisée à la connexion prime toujours.
  static Future<void> completerIdentiteCache(Map<String, dynamic> ligne) async {
    try {
      final id = ligne['employee_id'];
      if (id is! String || id.isEmpty) return;
      var box = Hive.box('employees_cache');
      final brut = box.get(id);
      final fiche =
          brut != null ? Map<String, dynamic>.from(brut) : <String, dynamic>{};
      fiche.putIfAbsent('id', () => id);
      for (final cle in [
        'enterprise_id',
        'first_name',
        'last_name',
        'matricule',
        'photo_url',
        'is_active',
      ]) {
        if (ligne[cle] != null) fiche.putIfAbsent(cle, () => ligne[cle]);
      }
      await box.put(id, fiche);
    } catch (e) {
      print('⚠️ completerIdentiteCache : $e');
    }
  }

  /// 🔁 CONTRAT ÉTAPE 3 (26/10/2026) — REMPLACEMENT INTÉGRAL du cache
  /// personnel (snapshot borne). Jamais de fusion : les sorties d'effectif,
  /// révocations et suppressions ne doivent pas rester en mémoire.
  /// Les pointages en attente de rejeu ne sont JAMAIS touchés.
  static Future<void> remplacerCachePersonnel(
    List<Map<String, dynamic>> employes,
    List<Map<String, dynamic>> embeddings,
  ) async {
    var boxEmployes = Hive.box('employees_cache');
    var boxEmbeddings = Hive.box('face_embeddings');
    await boxEmployes.clear();
    await boxEmbeddings.clear();
    for (var employe in employes) {
      if (employe['id'] is String) {
        await boxEmployes.put(employe['id'], employe);
      }
    }
    for (var enr in embeddings) {
      final employeeId = enr['employee_id'];
      if (employeeId is! String || employeeId.isEmpty) continue;
      await boxEmbeddings.put(employeeId, {
        'employee_id': employeeId,
        'enterprise_id': enr['enterprise_id'],
        'embedding': enr['face_embedding'],
        'enrollment_id': enr['id'],
        'cached_at': DateTime.now().toIso8601String(),
      });
    }
  }

  /// 🧹 CONTRAT ÉTAPE 3 — purge du cache borne (identités du snapshot +
  /// embeddings). Expiré, recul d'horloge, changement d'appareil/d'entreprise,
  /// sortie du mode borne ou refus explicite du serveur.
  static Future<void> purgerCacheBorne() async {
    var boxEmployes = Hive.box('employees_cache');
    var boxEmbeddings = Hive.box('face_embeddings');
    await boxEmployes.clear();
    await boxEmbeddings.clear();
  }

  // ═══════════════════════════════════════════════
  // 🔐 VÉRIFIER UN EMPLOYÉ EN CACHE (AVEC PIN)
  // ══
  static Future<Map<String, dynamic>?> verifierEmployeeCache(
    String enterpriseId,
    String matricule,
    String pin,
  ) async {
    var box = Hive.box('employees_cache');
    try {
      var found = box.values.firstWhere((e) {
        var emp = Map<String, dynamic>.from(e);
        return emp['enterprise_id'] == enterpriseId &&
            emp['matricule'] == matricule;
      });
      final emp = Map<String, dynamic>.from(found);
      if (!await verifierLocal(emp['id'] as String, pin)) {
        return null;
      }
      return emp;
    } catch (e) {
      return null;
    }
  }

  // ═══════════════════════════════════════════
  // 🔐 VÉRIFIER UN EMPLOYÉ PAR QR CODE EN CACHE
  // ══
  static Future<Map<String, dynamic>?> verifierEmployeeParQR(
    String enterpriseId,
    String qrCode,
  ) async {
    try {
      final box = await Hive.openBox(_boxAuth);
      final employeeId = box.get('idx:' + SecurityService.indexer(qrCode));
      if (employeeId is! String) return null;
      if (!await verifierLocal(employeeId, qrCode, parQr: true)) return null;
      var cache = Hive.box('employees_cache');
      var found = cache.values.firstWhere((e) {
        var emp = Map<String, dynamic>.from(e);
        return emp['id'] == employeeId && emp['enterprise_id'] == enterpriseId;
      });
      return Map<String, dynamic>.from(found);
    } catch (e) {
      return null;
    }
  }

  // ═══════════════════════════════════════
  // 💾 CACHER LES HORAIRES
  // ══
  static Future<void> cacherHoraires(
    List<Map<String, dynamic>> schedules,
  ) async {
    var box = Hive.box('employee_schedules_cache');
    for (var schedule in schedules) {
      await box.put(schedule['employee_id'], schedule);
    }
  }

  static Future<Map<String, dynamic>?> getHorairesCache(
    String employeeId,
  ) async {
    var box = Hive.box('employee_schedules_cache');
    var data = box.get(employeeId);
    return data != null ? Map<String, dynamic>.from(data) : null;
  }

  // ═══════════════════════════════════════
  // 📊 COMPTER LES POINTAGES PENDING
  // ══
  static Future<int> compterPointagesPending() async {
    var box = Hive.box('pointages_pending');
    return box.length;
  }

  // ══════════════════════════════════════
  // 👤 CHERCHER EMPLOYÉ PAR MATRICULE
  // ══
  static Future<Map<String, dynamic>?> getEmployeeParMatricule(
    String enterpriseId,
    String matricule,
  ) async {
    var box = Hive.box('employees_cache');
    try {
      var found = box.values.firstWhere((e) {
        var emp = Map<String, dynamic>.from(e);
        return emp['enterprise_id'] == enterpriseId &&
            emp['matricule'] == matricule;
      });
      return Map<String, dynamic>.from(found);
    } catch (e) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> getEmployeeParId(
    String employeeId,
  ) async {
    var box = Hive.box('employees_cache');
    var data = box.get(employeeId);
    return data != null ? Map<String, dynamic>.from(data) : null;
  }

  // ═════════════════════════════════════
  // 🤖 CACHE VECTEUR FACIAL (EMBEDDING)
  // ═
  static Future<void> sauvegarderEmbedding({
    required String employeeId,
    required String enterpriseId,
    required List<double> embedding,
    required String enrollmentId,
  }) async {
    var box = Hive.box('face_embeddings');
    await box.put(employeeId, {
      'employee_id': employeeId,
      'enterprise_id': enterpriseId,
      'embedding': embedding,
      'enrollment_id': enrollmentId,
      'cached_at': DateTime.now().toIso8601String(),
    });
  }

  static Future<Map<String, dynamic>?> getEmbedding(String employeeId) async {
    var box = Hive.box('face_embeddings');
    var data = box.get(employeeId);
    return data != null ? Map<String, dynamic>.from(data) : null;
  }

  static Future<void> supprimerEmbedding(String employeeId) async {
    var box = Hive.box('face_embeddings');
    await box.delete(employeeId);
  }

  static Future<List<Map<String, dynamic>>> getTousEmbeddings(
    String enterpriseId,
  ) async {
    var box = Hive.box('face_embeddings');
    return box.values
        .map((e) => Map<String, dynamic>.from(e))
        .where((e) => e['enterprise_id'] == enterpriseId)
        .toList();
  }

  // ═══════════════════════════════
  // ⚙️ CACHE CONFIG RECONNAISSANCE FACIALE
  // ═
  static Future<void> sauvegarderConfigFaciale(
    Map<String, dynamic> config,
  ) async {
    var box = Hive.box('face_config');
    await box.put('config', config);
  }

  static Future<Map<String, dynamic>?> getConfigFaciale() async {
    var box = Hive.box('face_config');
    var data = box.get('config');
    if (data != null) {
      return Map<String, dynamic>.from(data);
    }
    return {
      'confidence_threshold': 0.80,
      'liveness_required': true,
      'admin_approval_required': true,
      'fallback_allowed': true,
      'max_attempts': 3,
      'kiosk_mode_enabled': false,
      'pointage_mode': null,
    };
  }

  // ══════════════════════════════
  // 📋 CACHE STATUT ENRÔLEMENT
  // ═
  static Future<void> sauvegarderStatutEnrolement({
    required String employeeId,
    required String status,
    String? enrollmentId,
  }) async {
    var box = Hive.box('face_enrollment_status');
    await box.put(employeeId, {
      'employee_id': employeeId,
      'status': status,
      'enrollment_id': enrollmentId,
      'updated_at': DateTime.now().toIso8601String(),
    });
  }

  static Future<Map<String, dynamic>?> getStatutEnrolement(
    String employeeId,
  ) async {
    var box = Hive.box('face_enrollment_status');
    var data = box.get(employeeId);
    return data != null ? Map<String, dynamic>.from(data) : null;
  }
}
