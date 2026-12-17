// lib/services/pause_service.dart
// ═══════════════════════════════════════════════════════════════════════════
//  ⏸  LES PAUSES — FICHE « LOT D » (16/10/2026)
// ═══════════════════════════════════════════════════════════════════════════
//
//  Le problème : quand un employé fait une pause, personne ne la voit
//  nulle part. Ce service parle aux DEUX fonctions fournies par la base
//  (migration admin 20261016000004_pauses_intelligentes.sql) :
//
//      encheck_pause_ouvrir(p_employee, p_debut, p_motif)
//      encheck_pause_fermer(p_employee, p_fin [, p_motif])
//
//  ⭐ LIVRAISON ADMIN VALIDÉE LE 22/11/2026 (décision du fondateur) :
//     `encheck_pause_fermer` porte un paramètre OPTIONNEL
//     `p_motif` (défaut 'reprise') — l'app envoie 'sortie' quand c'est la
//     fin de journée qui ferme la pause (jamais `sans_reprise` si dépointage :
//     décision ① de la conception pauses). Le nom `p_motif` a été VÉRIFIÉ
//     sur la signature de production (pg_get_functiondef, 22/11) : l'app
//     envoyait `p_motif_fermeture`, que PostgREST ne connaît pas — le
//     motif partait au repli et n'était jamais écrit. Corrigé ici. Si un
//     ancien serveur ne connaît pas le paramètre (PGRST202), on retente
//     SANS (ancien comportement) — une pause n'est jamais bloquée.
//
//  ⚠️ RÈGLE D'OR (leçon MADEDE) : l'app n'écrit JAMAIS dans `attendances`
//     ni dans `encheck_pauses`. Elle passe UNIQUEMENT par ces 2 RPC.
//
//  MODE HORS-LIGNE (très important)
//  ───────────────────────────────
//  Les taps fonctionnent sans réseau : chaque geste est rangé dans une FILE
//  d'attente locale (Hive) avec son INSTANT, puis renvoyé dès que le réseau
//  revient, dans l'ordre. La base est protégée contre les doublons :
//  même (employé, même instant de début) envoyé 2 fois = UNE seule pause
//  (`deja: true`). C'est pourquoi la file renvoie TOUJOURS le même instant
//  qu'au moment du tap — jamais « maintenant ».
//
//  L'INSTANT DE CONFIANCE
//  ──────────────────────
//  Comme pour les pointages (LIVRAISON 09), l'heure envoyée vient de
//  l'ancre SERVEUR + le chronomètre monotone, jamais l'heure brute du
//  téléphone. La base refuse de toute façon les heures dans le futur.
// ═══════════════════════════════════════════════════════════════════════════

import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'borne_service.dart';
import 'connectivity_service.dart';
import 'heure_pointage.dart';
import 'local_database.dart';
import 'semaine_pause_transition.dart';
import 'supabase_service.dart';
import 'sync_service.dart';
import 'trusted_punch_service.dart';

class PauseService {
  PauseService._(); // classe utilitaire : pas d'instance

  /// Rappel de reprise : après cette durée, l'app rappelle gentiment à
  /// l'employé de toucher « ▶ Je reprends » (fiche LOT D : 75 minutes).
  /// Un rappel LOCAL et GRATUIT — jamais une alarme, jamais un SMS.
  static const int rappelMinutes = 75;

  /// Les motifs proposés (facultatifs) — libellés tels qu'affichés.
  static const List<String> motifs = ['Repas', 'Personnelle', 'Urgence'];

  static SupabaseClient get _sb => Supabase.instance.client;

  // Option de transition volontairement coupée jusqu'à la livraison des RPC,
  // à la revue des droits et à la recette conjointe avec l'équipe base.
  static const bool semaineVersionneePauseActive = false;

  static final SemainePauseTransition _lecteurPausePrevue =
      SemainePauseTransition(
        actif: semaineVersionneePauseActive,
        appelRpc: (fonction, params) => _sb.rpc(fonction, params: params),
        synchroniserFilePointages: () async {
          if (!ConnectivityService.isOnline) return false;
          await SyncService.synchroniserPointages();
          final instantane = await LocalDatabase.instantaneFilePointages(
            enLigne: ConnectivityService.isOnline,
          );
          return instantane['enLigne'] == true &&
              instantane['etat'] == 'synchronise' &&
              instantane['enAttente'] == 0;
        },
        capturerFilePointages:
            () => LocalDatabase.instantaneFilePointages(
              enLigne: ConnectivityService.isOnline,
            ),
        etatReseauPointages: () => ConnectivityService.isOnline,
        resoudreSalarieJeton: (jeton) async {
          final profil = await SupabaseService.getProfilJeton(
            jetonImpose: jeton,
          );
          if (profil['ok'] != true || profil['employee'] is! Map) return null;
          final employee = Map<String, dynamic>.from(profil['employee'] as Map);
          final id = employee['id']?.toString();
          if (id == null || id.isEmpty) return null;
          return IdentiteSalarie(
            employeeId: id,
            enterpriseId: employee['enterprise_id']?.toString(),
          );
        },
      );

  // ── Stockage local (Hive) ────────────────────────────────────────────────
  //   Boîte « état » : 'etat:<employeeId>' → la pause ouverte (ou rien).
  //   Boîte « file »  : clés auto-incrémentées = l'ordre d'arrivée. Cet
  //   ordre EST l'ordre de rejeu (FIFO) : « reprendre » ne doit jamais
  //   partir avant « partir en pause ».
  static const String _boxEtat = 'encheck_pauses_etat';
  static const String _boxFile = 'encheck_pauses_file';

  static Future<Box> _boiteEtat() async => Hive.openBox(_boxEtat);
  static Future<Box> _boiteFile() async => Hive.openBox(_boxFile);

  // ═══════════════════════════════════════════════════════════════════════
  //  L'INSTANT DE CONFIANCE
  // ═══════════════════════════════════════════════════════════════════════

  /// « Maintenant » mesuré avec le même chronomètre que les pointages :
  /// l'ancre serveur + le temps écoulé (chronomètre MONOTONE, qui ne
  /// recule jamais même si quelqu'un change l'heure du téléphone).
  static DateTime instantDeConfiance() {
    final ancre = TrustedPunchService.ancreUtc;
    final ecoule = TrustedPunchService.ecouleSecondes();
    if (ancre != null && ecoule != null) {
      return ancre.add(Duration(seconds: ecoule)).toUtc();
    }
    return DateTime.now().toUtc();
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  ÉTAT LOCAL — « suis-je en pause ? depuis quand ? »
  // ═══════════════════════════════════════════════════════════════════════

  /// La pause ouverte de l'employé, ou `null` s'il n'est pas en pause.
  /// Forme : { debut: ISO, motif: String?, pause_id: String?, rappel_le: ISO? }
  static Future<Map<String, dynamic>?> etatPause(String employeeId) async {
    try {
      final box = await _boiteEtat();
      final brut = box.get('etat:$employeeId');
      if (brut == null) return null;
      final etat = Map<String, dynamic>.from(brut as Map);
      if (etat['debut'] == null) return null;
      return etat;
    } catch (e) {
      print('⚠️ etatPause : $e');
      return null;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  LES 2 GESTES — partir en pause / reprendre
  // ═══════════════════════════════════════════════════════════════════════

  /// « ⏸ Je pars en pause » — fonctionne avec ET sans réseau.
  ///
  /// En ligne : le geste part tout de suite. Hors-ligne : il est mis en file
  /// et renvoyé plus tard, AVEC LE MÊME instant (la base ne créera qu'une
  /// seule pause, même envoyée deux fois).
  static Future<Map<String, dynamic>> partirEnPause({
    required String employeeId,
    required String? enterpriseId,
    String? nom,
    String? matricule,
    String? motif,
    bool depuisBorne = false,
  }) async {
    final file = await _boiteFile();
    final etats = await _boiteEtat();
    final debut = instantDeConfiance();

    // ⭐ La durée prévue (grille) est lue À L'OUVERTURE et mémorisée avec la
    //    pause : les dialogues afficheront « (prévue 1:30) » et « reprise
    //    prévue à 17:12 » même après une coupure réseau. En ligne seulement
    //    (la grille est calculée par la base) ; jamais de valeur inventée.
    int? prevueMinutes;
    final prevue = await pausePrevue(
      employeeId: employeeId,
      enterpriseId: enterpriseId,
      mode: depuisBorne ? PauseLectureMode.borne : PauseLectureMode.salarie,
    );
    if (prevue['trouvee'] == true) {
      prevueMinutes = (prevue['minutes'] as num?)?.toInt();
    }
    final prevueCacheVerifiee =
        prevue['systeme'] == 'versionne' &&
        prevue['etat'] == 'prevue' &&
        prevue['revisions_verifiees'] == true &&
        prevue['file_synchronisee'] == true &&
        prevue['session'] == 'entree_serveur' &&
        prevue['cle_cache'] is String;

    final etat = {
      'employee_id': employeeId,
      'enterprise_id': enterpriseId,
      'nom': nom,
      'matricule': matricule,
      'debut': debut.toIso8601String(),
      'motif': motif,
      'pause_id': null,
      'rappel_le': null,
      // L'aperçu lié à la pause ouverte garde son périmètre et ses versions.
      // Les anciens caches sans ces champs sont considérés comme périmés.
      'prevue_minutes': prevueMinutes,
      'prevue_etat': prevue['etat'] ?? 'indisponible',
      'prevue_systeme': prevue['systeme'] ?? 'inconnu',
      'prevue_jour': prevue['jour'],
      'prevue_entree': prevue['entree'],
      'prevue_revision_horaire': prevue['revision_horaire'],
      'prevue_revision_parametres': prevue['revision_parametres'],
      'prevue_cle_cache': prevue['cle_cache'],
      'prevue_cache_verifiee': prevueCacheVerifiee,
    };

    // 1. La file d'attente d'abord (c'est elle la vérité à renvoyer)…
    await _enfiler(file, {
      'type': 'ouvrir',
      'employee_id': employeeId,
      'enterprise_id': enterpriseId,
      'instant': debut.toIso8601String(),
      'motif': motif,
    });
    // 2. …puis l'état local pour l'écran.
    await etats.put('etat:$employeeId', etat);

    if (ConnectivityService.isOnline) {
      await synchroniser();
    }
    return (await etatPause(employeeId)) ?? etat;
  }

  /// « ▶ Je reprends » — fonctionne avec ET sans réseau.
  ///
  /// ⭐ CONCEPTION PAUSES VALIDÉE 22/11 : la fermeture porte un MOTIF.
  ///   • [motifFermeture] 'reprise' (défaut) = l'employé reprend le service ;
  ///   • [motifFermeture] 'sortie'  = c'est la fin de journée qui ferme la
  ///     pause (double écriture confirmée avec le pointage de départ).
  ///   • [intention] = jeton d'intention (UUID, décision validée) : le MÊME
  ///     jeton est porté par le pointage qui accompagne cette fermeture et
  ///     par le geste de fermeture — les deux écritures d'une même décision
  ///     restent liées et rejouables sans doublon (la base déduplique déjà
  ///     sur « même employé, même instant » et sur `client_ref`).
  ///   • [finCorrigee] = « Ma pause a duré moins longtemps » (§3.7, cas
  ///     suspect UNIQUEMENT) : la fin réelle choisie par l'employé, bornée
  ///     entre le début de la pause et maintenant — tracée dans le journal
  ///     (`correction: true`) et acceptée par la base dans les mêmes bornes.
  static Future<Map<String, dynamic>> reprendre({
    required String employeeId,
    required String? enterpriseId,
    String motifFermeture = 'reprise',
    String? intention,
    DateTime? finCorrigee,
  }) async {
    final file = await _boiteFile();
    final etats = await _boiteEtat();
    final fin = finCorrigee ?? instantDeConfiance();

    await _enfiler(file, {
      'type': 'fermer',
      'employee_id': employeeId,
      'enterprise_id': enterpriseId,
      'instant': fin.toIso8601String(),
      'motif': null,
      'motif_fermeture': motifFermeture,
      'intention': intention,
    });

    // La pause locale est refermée : l'écran retourne à « Service en cours ».
    final brut = etats.get('etat:$employeeId');
    if (brut != null) {
      final etat = Map<String, dynamic>.from(brut as Map);
      final debutIso = etat['debut'] as String?;
      etat['debut'] = null;
      etat['fin'] = fin.toIso8601String();
      await etats.put('etat:$employeeId', etat);
      await _journaliserFermeture(
        employeeId: employeeId,
        debutIso: debutIso,
        finIso: fin.toIso8601String(),
        motifFermeture: motifFermeture,
        intention: intention,
        correction: finCorrigee != null,
      );
    }

    if (ConnectivityService.isOnline) {
      await synchroniser();
    }
    return {'ok': true, 'horsLigne': !ConnectivityService.isOnline};
  }

  /// Le motif est FACULTATIF et modifiable tant que la pause est ouverte.
  ///
  /// Le changement est enregistré localement tout de suite (l'affichage suit),
  /// puis renvoyé : la base reconnaît le même (employé, même instant de
  /// début) et ne crée AUCUN doublon (`deja: true`).
  static Future<void> changerMotif({
    required String employeeId,
    String? motif,
  }) async {
    final file = await _boiteFile();
    final etats = await _boiteEtat();
    final brut = etats.get('etat:$employeeId');
    if (brut == null) return;
    final etat = Map<String, dynamic>.from(brut as Map);
    final debut = etat['debut'];
    if (debut == null) return; // plus en pause : rien à modifier

    etat['motif'] = motif;
    await etats.put('etat:$employeeId', etat);

    // Met à jour le geste déjà en file (même instant), ou l'ajoute.
    await _enfiler(file, {
      'type': 'ouvrir',
      'employee_id': employeeId,
      'enterprise_id': etat['enterprise_id'],
      'instant': debut,
      'motif': motif,
    });

    if (ConnectivityService.isOnline) {
      await synchroniser();
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  LA FILE D'ATTENTE — rejeu dans l'ordre, sans doublon
  // ═══════════════════════════════════════════════════════════════════════

  /// Ajoute un geste à la file. Si un geste de même type porte déjà le MÊME
  /// instant pour le même employé (changement de motif), on le met à jour au
  /// lieu de l'empiler — la base ne créerait de toute façon aucun doublon.
  static Future<void> _enfiler(Box file, Map<String, dynamic> geste) async {
    for (final key in file.keys.toList()) {
      final existant = Map<String, dynamic>.from(file.get(key) as Map);
      if (existant['type'] == geste['type'] &&
          existant['instant'] == geste['instant'] &&
          existant['employee_id'] == geste['employee_id']) {
        await file.put(key, geste); // même geste : mise à jour, pas de doublon
        return;
      }
    }
    await file.add(geste); // clé auto-incrémentée = ordre d'arrivée (FIFO)
  }

  /// Vide la file d'attente dès que le réseau le permet, DANS L'ORDRE.
  ///
  /// En cas de coupure en cours de route, on s'arrête NET et on garde
  /// l'ordre : aucun geste ne doit dépasser celui qui a échoué.
  static Future<void> synchroniser() async {
    if (!ConnectivityService.isOnline) return;
    try {
      final file = await _boiteFile();
      final etats = await _boiteEtat();
      final cles =
          file.keys.toList()..sort(
            (a, b) =>
                (a is int && b is int)
                    ? a.compareTo(b)
                    : a.toString().compareTo(b.toString()),
          );

      for (final key in cles) {
        final geste = Map<String, dynamic>.from(file.get(key) as Map);
        final type = geste['type'] as String?;

        if (type == 'ouvrir') {
          final res = await _rpcOuvrir(
            employeeId: geste['employee_id'] as String,
            debut: geste['instant'] as String,
            motif: geste['motif'] as String?,
          );

          if (res['ok'] == true) {
            await file.delete(key);
            // Si c'est la pause affichée à l'écran, on garde son identifiant.
            final etatBrut = etats.get('etat:${geste['employee_id']}');
            if (etatBrut != null) {
              final etat = Map<String, dynamic>.from(etatBrut as Map);
              if (etat['debut'] == geste['instant']) {
                etat['pause_id'] = res['pause_id'];
                await etats.put('etat:${geste['employee_id']}', etat);
              }
            }
          } else if (res['reseau'] == true) {
            return; // coupure : on garde la file, dans l'ordre
          } else {
            // Refus définitif de la base (employé inactif, heure invalide…) :
            // inutile de réessayer indéfiniment.
            print(
              '⛔ Pause « ouvrir » refusée définitivement : ${res['erreur']}',
            );
            await file.delete(key);
          }
        } else if (type == 'fermer') {
          final res = await _rpcFermer(
            employeeId: geste['employee_id'] as String,
            fin: geste['instant'] as String,
            motifFermeture: geste['motif_fermeture'] as String?,
          );

          // « aucune pause ouverte » = le geste a déjà été fait (rejeu) :
          // rien d'alarmant, on vide simplement la file (fiche LOT D).
          final doux =
              res['ok'] == true ||
              res['erreur'] == 'aucune pause ouverte' ||
              res['fermee'] == false;
          if (doux) {
            await file.delete(key);
          } else if (res['reseau'] == true) {
            return;
          } else {
            print(
              '⛔ Pause « fermer » refusée définitivement : ${res['erreur']}',
            );
            await file.delete(key);
          }
        } else {
          await file.delete(key); // geste inconnu : on l'oublie
        }
      }
    } catch (e) {
      print('⚠️ synchronisation des pauses : $e');
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  LES 2 RPC — les seuls chemins d'écriture (jamais dans les tables)
  // ═══════════════════════════════════════════════════════════════════════

  static Future<Map<String, dynamic>> _rpcOuvrir({
    required String employeeId,
    required String debut,
    String? motif,
  }) async {
    // ⭐ BASCULE SÉCURITÉ (23-24/11/2026) : le chemin sûr
    //    `encheck_ma_pause_ouvrir(p_jeton, p_debut, p_motif)` — le jeton de
    //    session désigne l'employé, qui n'est plus un paramètre. Même
    //    politique que `_rpcFermer` : session expirée → le geste reste en
    //    file ; fonction absente → repli de transition sur l'ancien chemin
    //    (`anon`, révocation planifiée après vérification de l'APK).
    final jeton = TrustedPunchService.jeton;
    if (jeton != null && jeton.isNotEmpty) {
      try {
        final res = await _sb.rpc(
          'encheck_ma_pause_ouvrir',
          params: {'p_jeton': jeton, 'p_debut': debut, 'p_motif': motif},
        );
        return res is Map
            ? Map<String, dynamic>.from(res)
            : {'ok': false, 'erreur': 'reponse_inattendue'};
      } on PostgrestException catch (e) {
        if (e.code == '42501' || e.message.contains('Session employ')) {
          print(
            'ℹ️ encheck_ma_pause_ouvrir : session expirée — geste gardé '
            'en file, rejoué à la prochaine identification.',
          );
          return {
            'ok': false,
            'reseau': true,
            'session': true,
            'erreur': e.toString(),
          };
        }
        if (e.code == 'PGRST202' ||
            e.message.contains('encheck_ma_pause_ouvrir')) {
          print(
            'ℹ️ encheck_ma_pause_ouvrir absente du serveur — repli sur '
            'le chemin de transition.',
          );
        } else {
          print('❌ encheck_ma_pause_ouvrir : ${e.message} (code ${e.code})');
          return {'ok': false, 'reseau': true, 'erreur': e.toString()};
        }
      } catch (e) {
        print('❌ encheck_ma_pause_ouvrir (réseau/serveur) : $e');
        return {'ok': false, 'reseau': true, 'erreur': e.toString()};
      }
    }
    return _rpcOuvrirLegacy(employeeId: employeeId, debut: debut, motif: motif);
  }

  /// Repli de TRANSITION — `encheck_pause_ouvrir(p_employee, p_debut,
  /// p_motif)`, exécutable par `anon` : sa révocation est écrite côté
  /// serveur et n'aura lieu qu'APRÈS la vérification de l'APK.
  static Future<Map<String, dynamic>> _rpcOuvrirLegacy({
    required String employeeId,
    required String debut,
    String? motif,
  }) async {
    try {
      final res = await _sb.rpc(
        'encheck_pause_ouvrir',
        params: {'p_employee': employeeId, 'p_debut': debut, 'p_motif': motif},
      );
      return res is Map
          ? Map<String, dynamic>.from(res)
          : {'ok': false, 'erreur': 'reponse_inattendue'};
    } catch (e) {
      print('❌ encheck_pause_ouvrir (réseau/serveur) : $e');
      return {'ok': false, 'reseau': true, 'erreur': e.toString()};
    }
  }

  static Future<Map<String, dynamic>> _rpcFermer({
    required String employeeId,
    required String fin,
    String? motifFermeture,
  }) async {
    // ⭐ BASCULE SÉCURITÉ (23/11/2026) — séquence
    //    `docs/SECURITE-ECRITURES-ANONYMES.md` (dépôt admin) :
    //    le chemin sûr `encheck_ma_pause_fermer(p_jeton, p_fin, p_motif)`
    //    est essayé EN PREMIER : le jeton de session désigne l'employé,
    //    l'employé n'est plus un paramètre. Vérifié en production le 23/11
    //    (jeton invalide → 42501).
    //    L'ancien chemin `encheck_pause_fermer(p_employee, …)`, exécutable
    //    par `anon`, reste un repli de TRANSITION : la révocation serveur
    //    n'aura lieu qu'APRÈS la vérification de l'APK sur tablette réelle.
    final jeton = TrustedPunchService.jeton;
    if (jeton != null && jeton.isNotEmpty) {
      try {
        final res = await _sb.rpc(
          'encheck_ma_pause_fermer',
          params: {
            'p_jeton': jeton,
            'p_fin': fin,
            if (motifFermeture != null) 'p_motif': motifFermeture,
          },
        );
        return res is Map
            ? Map<String, dynamic>.from(res)
            : {'ok': false, 'erreur': 'reponse_inattendue'};
      } on PostgrestException catch (e) {
        if (e.code == '42501' || e.message.contains('Session employ')) {
          // Session expirée ou révoquée (cas du rejeu hors-ligne tardif) :
          // le geste reste en file et sera rejoué à la prochaine
          // identification — jamais bloqué, jamais écrit par le chemin
          // ouvert en attendant la révocation.
          print(
            'ℹ️ encheck_ma_pause_fermer : session expirée — geste '
            'gardé en file, rejoué à la prochaine identification.',
          );
          return {
            'ok': false,
            'reseau': true,
            'session': true,
            'erreur': e.toString(),
          };
        }
        if (e.code == 'PGRST202' ||
            e.message.contains('encheck_ma_pause_fermer')) {
          // Fonction absente (ancien serveur) : on continue au repli de
          // transition ci-dessous.
          print(
            'ℹ️ encheck_ma_pause_fermer absente du serveur — repli sur '
            'le chemin de transition.',
          );
        } else {
          print('❌ encheck_ma_pause_fermer : ${e.message} (code ${e.code})');
          return {'ok': false, 'reseau': true, 'erreur': e.toString()};
        }
      } catch (e) {
        print('❌ encheck_ma_pause_fermer (réseau/serveur) : $e');
        return {'ok': false, 'reseau': true, 'erreur': e.toString()};
      }
    }
    return _rpcFermerLegacy(
      employeeId: employeeId,
      fin: fin,
      motifFermeture: motifFermeture,
    );
  }

  /// Repli de TRANSITION — `encheck_pause_fermer(p_employee, p_fin,
  /// p_motif)`. Le paramètre s'appelle `p_motif` ('reprise' par défaut côté
  /// serveur, 'sortie' quand la fin de journée ferme la pause) — nom VÉRIFIÉ
  /// sur la production. Un serveur qui ne le connaîtrait pas répond
  /// PGRST202 : on retente SANS le paramètre (ancien comportement), jamais
  /// de pause bloquée.
  /// ⚠️ Ce chemin est exécutable par `anon` : sa révocation est écrite côté
  /// serveur (`docs/SECURITE-ECRITURES-ANONYMES.md`) et sera appliquée après
  /// la vérification de l'APK sur tablette réelle. Le garder ici n'ajoute
  /// aucune exposition (la fonction est ouverte de toute façon) et rend
  /// l'app compatible des deux mondes pendant la bascule.
  static Future<Map<String, dynamic>> _rpcFermerLegacy({
    required String employeeId,
    required String fin,
    String? motifFermeture,
  }) async {
    final avecMotif = motifFermeture != null && await _motifFermetureSupporte();
    try {
      final res = await _sb.rpc(
        'encheck_pause_fermer',
        params: {
          'p_employee': employeeId,
          'p_fin': fin,
          if (avecMotif) 'p_motif': motifFermeture,
        },
      );
      if (avecMotif) await _memoriserCapMotifFermeture(true);
      return res is Map
          ? Map<String, dynamic>.from(res)
          : {'ok': false, 'erreur': 'reponse_inattendue'};
    } on PostgrestException catch (e) {
      // PGRST202 : aucune fonction ne correspond à cette signature — le
      // serveur ne connaît pas encore `p_motif`. On rejoue exactement comme
      // avant (sans le paramètre) : jamais de pause bloquée.
      if (avecMotif &&
          (e.code == 'PGRST202' ||
              e.message.contains('encheck_pause_fermer'))) {
        await _memoriserCapMotifFermeture(false);
        print(
          'ℹ️ encheck_pause_fermer sans p_motif — ancien serveur, la '
          'fermeture passe sans le motif.',
        );
        return _rpcFermerLegacy(employeeId: employeeId, fin: fin);
      }
      print('❌ encheck_pause_fermer : ${e.message} (code ${e.code})');
      return {'ok': false, 'reseau': true, 'erreur': e.toString()};
    } catch (e) {
      print('❌ encheck_pause_fermer (réseau/serveur) : $e');
      return {'ok': false, 'reseau': true, 'erreur': e.toString()};
    }
  }

  /// Le serveur accepte-t-il `p_motif_fermeture` ? `null` = pas encore essayé.
  static bool? _capMotifFermeture;

  static Future<bool> _motifFermetureSupporte() async {
    if (_capMotifFermeture != null) return _capMotifFermeture!;
    try {
      final box = await _boiteEtat();
      final lu = box.get('cap:motif_fermeture') as bool?;
      _capMotifFermeture = lu ?? true; // on tente tant qu'on ne sait pas
    } catch (_) {
      _capMotifFermeture = true;
    }
    return _capMotifFermeture!;
  }

  static Future<void> _memoriserCapMotifFermeture(bool supporte) async {
    _capMotifFermeture = supporte;
    try {
      final box = await _boiteEtat();
      await box.put('cap:motif_fermeture', supporte);
    } catch (_) {}
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  « PAUSE PRÉVUE 12:00–13:00 » — la base calcule, l'app affiche
  // ═══════════════════════════════════════════════════════════════════════

  /// Le créneau de pause prévu ce jour-là, calculé PAR LA BASE
  /// (`encheck_pause_prevue` : affectation individuelle → grille liée →
  /// défaut de l'entreprise). L'app ne lit JAMAIS les plannings elle-même.
  ///
  /// Pas de cache local pour cette lecture : une correction du planning le
  /// même jour doit être visible au prochain rafraîchissement. En cas
  /// d'absence de réseau ou d'erreur, `etat: indisponible` distingue
  /// l'impossibilité de lire d'une réponse connue sans pause. Aucune durée
  /// périmée n'est inventée.
  static Future<Map<String, dynamic>> pausePrevue({
    required String employeeId,
    required String? enterpriseId,
    PauseLectureMode mode = PauseLectureMode.salarie,
  }) async {
    if (!ConnectivityService.isOnline) {
      return {
        'ok': false,
        'systeme': 'inconnu',
        'etat': 'indisponible',
        'trouvee': false,
      };
    }
    final jeton =
        mode == PauseLectureMode.borne
            ? BorneService.jetonBorne
            : TrustedPunchService.jeton;
    if (!semaineVersionneePauseActive) {
      // Compatibilité explicite, pas un repli de la voie session : l'option
      // étant coupée, conserver la lecture historique déjà utilisée par les
      // parcours salarié et borne. Cette date n'est jamais envoyée à lireSession.
      final jour = HeurePointage.jourDePointage({
        'check_time': instantDeConfiance().toIso8601String(),
      });
      return _lecteurPausePrevue.lire(
        jeton: jeton,
        employeeId: employeeId,
        enterpriseId: enterpriseId,
        jour: jour,
        mode: mode,
      );
    }
    // La RPC session choisit le pointage d'entrée côté serveur. Aucun jour
    // civil ni instant de la tablette n'est transmis pour cette voie.
    return _lecteurPausePrevue.lireSession(
      jeton: jeton,
      employeeId: employeeId,
      enterpriseId: enterpriseId,
      mode: mode,
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  LA LISTE DES PAUSES EN COURS — pour le bandeau de l'écran principal
  // ═══════════════════════════════════════════════════════════════════════

  /// Toutes les pauses ouvertes de l'entreprise, pour LE BANDEAU VISIBLE de
  /// l'écran de pointage (fiche de visibilité, 17/10/2026).
  ///
  /// Deux sources mêlées :
  ///  • la BASE (RPC `encheck_pauses_en_cours`) quand on est en ligne — la
  ///    vérité, avec les noms ;
  ///  • l'ÉTAT LOCAL (Hive) toujours — pour voir la pause qui vient d'être
  ///    ouverte, même hors-ligne ou avant le rejeu.
  ///
  /// Règle de fusion (par employé) :
  ///  • fermée ICI (reprise déjà tapée) → ne plus l'afficher, même si la base
  ///    ne l'a pas encore reçue ;
  ///  • ouverte ICI → afficher ;
  ///  • rien ici → suivre la base.
  static Future<List<Map<String, dynamic>>> pausesOuvertes({
    required String enterpriseId,
  }) async {
    // 1. État local — indexé par INSTANT DE DÉBUT. La fonction réduite du
    //    bandeau (`encheck_pauses_bandeau`, choix B du fondateur) n'expose
    //    PLUS d'identité : la fusion se fait sur les horodatages, jamais sur
    //    les noms.
    //    • pauses ouvertes ICI : instant de début → fiche locale ;
    //    • pauses fermées ICI aujourd'hui (journal) : instants à masquer
    //      tant que le rejeu ne les a pas supprimées de la base.
    final ouvertsIci = <String, Map<String, dynamic>>{};
    final fermesIci = <int>{};
    try {
      final box = await _boiteEtat();
      final jour = HeurePointage.jourDePointage({
        'check_time': instantDeConfiance().toIso8601String(),
      });
      for (final key in box.keys.toList()) {
        final k = key.toString();
        if (k.startsWith('etat:')) {
          final etat = Map<String, dynamic>.from(box.get(key) as Map);
          final debutIso = etat['debut'] as String?;
          if (debutIso != null) ouvertsIci[debutIso] = etat;
        } else if (k.startsWith('jour:') && k.endsWith(':$jour')) {
          final brut = box.get(key);
          if (brut is List) {
            for (final e in brut.whereType<Map>()) {
              final m = Map<String, dynamic>.from(e);
              final d = HeurePointage.instantDe(m['debut']);
              if (d != null) fermesIci.add(d.millisecondsSinceEpoch);
            }
          }
        }
      }
    } catch (e) {
      print('⚠️ pausesOuvertes (local) : $e');
    }

    // 2. La base — `encheck_pauses_bandeau` (réduite : `affichage`, `debut`,
    //    `motif`, `duree_minutes` — aucun identifiant, aucun matricule) avec
    //    repli de TRANSITION sur l'ancienne `encheck_pauses_en_cours`
    //    (ouverte à `anon`, révocation planifiée après vérification APK).
    final lignes = <Map<String, dynamic>>[];
    final vues = <int>{};
    if (ConnectivityService.isOnline) {
      List<dynamic>? rows;
      var formeReduite = true;
      try {
        final res = await _sb.rpc(
          'encheck_pauses_bandeau',
          params: {'p_enterprise': enterpriseId},
        );
        rows = res is List ? res : null;
      } on PostgrestException catch (e) {
        if (!(e.code == 'PGRST202' ||
            e.message.contains('encheck_pauses_bandeau'))) {
          print('⚠️ encheck_pauses_bandeau : ${e.message}');
        }
      } catch (e) {
        print('⚠️ encheck_pauses_bandeau : $e');
      }
      if (rows == null) {
        formeReduite = false;
        try {
          final res = await _sb.rpc(
            'encheck_pauses_en_cours',
            params: {'p_enterprise': enterpriseId},
          );
          rows = res is List ? res : null;
        } catch (e) {
          // Fonction absente ou moment sans réseau : le bandeau restera sur
          // l'état local — jamais d'erreur à l'écran.
          print('⚠️ pausesOuvertes (base) : $e');
        }
      }
      for (final row in rows ?? const <dynamic>[]) {
        final r = Map<String, dynamic>.from(row as Map);
        final debutIso = r['debut']?.toString();
        final cle = _cleInstant(debutIso);
        if (cle == null) continue;
        // Reprise déjà tapée sur cette tablette (pas encore rejouée) :
        // on la considère fermée tout de suite.
        if (fermesIci.contains(cle)) continue;
        final affichage =
            formeReduite
                ? (r['affichage']?.toString() ?? '')
                : ('${r['prenom'] ?? ''} ${r['nom'] ?? ''}').trim();
        lignes.add({
          // `employee_id` n'est plus exposé par la fonction réduite : il
          // reste présent pour les lignes locales et l'ancienne forme.
          'employee_id': r['employe_id']?.toString(),
          'nom': affichage.isEmpty ? 'Employé' : affichage,
          'matricule': r['matricule']?.toString(),
          'debut': debutIso,
          'motif': r['motif']?.toString(),
          'duree_minutes': r['duree_minutes'],
          'source': 'base',
        });
        vues.add(cle);
      }
    }

    // 3. Compléter avec les pauses ouvertes ICI que la base ne liste pas.
    for (final entry in ouvertsIci.entries) {
      final cle = _cleInstant(entry.key);
      if (cle == null || vues.contains(cle)) continue;
      final etat = entry.value;
      lignes.add({
        'employee_id': etat['employee_id']?.toString(),
        'nom': _affichageLocal(etat['nom']?.toString()),
        'matricule': etat['matricule']?.toString(),
        'debut': entry.key,
        'motif': etat['motif']?.toString(),
        'duree_minutes': null,
        'source': 'local',
      });
    }

    // 4. Du plus ancien au plus récent (les oublis de reprise d'abord).
    lignes.sort((a, b) {
      final da = HeurePointage.instantDe(a['debut']) ?? DateTime.now().toUtc();
      final db = HeurePointage.instantDe(b['debut']) ?? DateTime.now().toUtc();
      return da.compareTo(db);
    });
    return lignes;
  }

  /// La clé de fusion d'un instant ISO (millisecondes) — la base et la
  /// tablette disent la même chose en `Z` ou en `+00:00`.
  static int? _cleInstant(String? iso) =>
      iso == null ? null : HeurePointage.instantDe(iso)?.millisecondsSinceEpoch;

  /// « Hippo Biyokila » → « Hippo B. » : la même forme que le serveur
  /// (`encheck_pauses_bandeau`), pour la ligne locale en attendant la base.
  static String _affichageLocal(String? nomComplet) {
    final n = (nomComplet ?? '').trim();
    if (n.isEmpty) return 'Employé';
    final mots = n.split(RegExp(r'\s+'));
    if (mots.length == 1) return mots.first;
    final dernier = mots.last;
    final initiale = dernier.isEmpty ? '' : dernier[0];
    return '${mots.first} $initiale.';
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  LE JOURNAL DU JOUR — les pauses fermées aujourd'hui (dialogues)
  // ═══════════════════════════════════════════════════════════════════════
  //
  //  Les dialogues validés le 22/11 affichent « Travaillé 3:16 » =
  //  présence − pauses. Les pauses ouvertes puis fermées SUR CETTE tablette
  //  sont donc journalisées localement (boîte d'état, clé
  //  « jour:<employé>:<date> »). Ce journal est LOCAL et honnête : une pause
  //  prise sur un autre appareil n'y est pas — le décompte complet arrivera
  //  avec la lecture scopée `encheck_pauses_mes_pauses` (lot 2). Tant qu'il
  //  manque une donnée, les dialogues OMETTENT le décompte : aucune valeur
  //  inventée, jamais.

  static Future<void> _journaliserFermeture({
    required String employeeId,
    required String? debutIso,
    required String finIso,
    required String motifFermeture,
    String? intention,
    bool correction = false,
  }) async {
    try {
      final box = await _boiteEtat();
      final jour = HeurePointage.jourDePointage({'check_time': finIso});
      final cle = 'jour:$employeeId:$jour';
      final brut = box.get(cle);
      final liste = <Map<String, dynamic>>[
        if (brut is List)
          ...brut.whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
      ];
      liste.add({
        'debut': debutIso,
        'fin': finIso,
        'motif_fermeture': motifFermeture,
        'intention': intention,
        if (correction) 'correction': true,
      });
      await box.put(cle, liste);
    } catch (e) {
      print('⚠️ journal des pauses : $e');
    }
  }

  /// Les pauses de l'employé pour LA JOURNÉE COURANTE : le journal local
  /// (fermées sur cette tablette) plus la pause éventuellement encore ouverte.
  /// Forme : `{debut: ISO, fin: ISO?}` — du début le plus ancien au plus
  /// récent.
  static Future<List<Map<String, dynamic>>> pausesDuJour(
    String employeeId,
  ) async {
    final sortie = <Map<String, dynamic>>[];
    try {
      final box = await _boiteEtat();
      final jour = HeurePointage.jourDePointage({
        'check_time': instantDeConfiance().toIso8601String(),
      });
      final brut = box.get('jour:$employeeId:$jour');
      if (brut is List) {
        for (final e in brut.whereType<Map>()) {
          final m = Map<String, dynamic>.from(e);
          if (m['debut'] != null) {
            sortie.add({'debut': m['debut'], 'fin': m['fin']});
          }
        }
      }
      final ouverte = await etatPause(employeeId);
      if (ouverte != null && ouverte['debut'] != null) {
        final debutOuverte = ouverte['debut'] as String?;
        final dejaLa = sortie.any((p) => p['debut'] == debutOuverte);
        if (!dejaLa) {
          sortie.add({'debut': debutOuverte, 'fin': null});
        }
      }
    } catch (e) {
      print('⚠️ pausesDuJour : $e');
    }
    sortie.sort(
      (a, b) => (a['debut'] as String).compareTo(b['debut'] as String),
    );
    return sortie;
  }

  // ── Le début de service du jour (pour « Travaillé ») ───────────────────
  //   Mémorisé dès qu'on l'observe (le premier pointage « in » connu du
  //   jour), pour rester disponible hors-ligne. Clé « debut:<employé>:<jour> ».

  static Future<void> memoriserDebutService(
    String employeeId,
    String isoUtc,
  ) async {
    try {
      final box = await _boiteEtat();
      final jour = HeurePointage.jourDePointage({'check_time': isoUtc});
      final cle = 'debut:$employeeId:$jour';
      final existant = box.get(cle) as String?;
      // On garde toujours le PLUS ANCIEN début connu de la journée.
      if (existant == null || isoUtc.compareTo(existant) < 0) {
        await box.put(cle, isoUtc);
      }
    } catch (e) {
      print('⚠️ memoriserDebutService : $e');
    }
  }

  static Future<DateTime?> lireDebutService(String employeeId) async {
    try {
      final box = await _boiteEtat();
      final jour = HeurePointage.jourDePointage({
        'check_time': instantDeConfiance().toIso8601String(),
      });
      return HeurePointage.instantDe(box.get('debut:$employeeId:$jour'));
    } catch (_) {
      return null;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  LE RAPPEL DE REPRISE (75 min) — local, gratuit, pas une alarme
  // ═══════════════════════════════════════════════════════════════════════

  /// La pause dure-t-elle déjà depuis plus de [rappelMinutes] ?
  static bool rappelDepasse(DateTime debutUtc) =>
      DateTime.now().toUtc().difference(debutUtc) >=
      const Duration(minutes: rappelMinutes);

  /// « 12:05 » (heure de l'entreprise) pour l'affichage.
  static String heureCourteDe(String isoUtc) {
    final d = HeurePointage.instantDe(isoUtc);
    final h = HeurePointage.heureDe(d);
    return h.length >= 5 ? h.substring(0, 5) : h;
  }

  /// Rappel « sensé à la grille » (§3.3 du rapport validé) : avec un créneau
  /// connu, le rappel devient le dépassement (durée − créneau STRICTEMENT >
  /// tolérance) plutôt qu'un délai fixe ; sans créneau, l'ancien délai de
  /// 75 min (LOT D) reste la seule règle honnête.
  /// Seuil de rappel pour les écrans historiques. Un planning désactivé
  /// conserve le rappel générique existant, clairement distinct d'une
  /// prévision; toute réponse incertaine ou absence confirmée ne déclenche rien.
  static int? seuilRappelPause({
    required String? etat,
    required bool trouvee,
    required int? prevueMinutes,
    required int toleranceMinutes,
  }) {
    if (etat == 'desactive') return rappelMinutes;
    if (etat != 'prevue' ||
        !trouvee ||
        prevueMinutes == null ||
        prevueMinutes <= 0) {
      return null;
    }
    return prevueMinutes + toleranceMinutes;
  }

  static bool rappelSensGrille({
    required DateTime debutUtc,
    int? prevueMinutes,
    required int toleranceMinutes,
  }) {
    final duree = DateTime.now().toUtc().difference(debutUtc).inMinutes;
    final prevue = prevueMinutes;
    if (prevue != null && prevue > 0) {
      return (duree - prevue) > toleranceMinutes;
    }
    return duree >= rappelMinutes;
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  LES ZONES DE PAUSE (§3.2) — fonction PURE, le serveur reste le juge
  // ═══════════════════════════════════════════════════════════════════════

  /// Zone d'une pause D'APRÈS LES RÈGLES PUBLIÉES (décisions validées 22/11,
  /// identiques à celles du juge serveur `encheck_pause_juger`) :
  ///  • `trop_longue` (suspecte) : durée > plafond ABSOLU (`pause_duree_max_
  ///    minutes`, 120 par défaut) — prioritaire, même sans grille ;
  ///  • `depassement` (longue) : durée − créneau STRICTEMENT > tolérance
  ///    (`pause_tolerance_minutes`, 15 par défaut) ;
  ///  • sans créneau (ou créneau nul) : rien à comparer → `normale` ;
  ///  • `sans_reprise` (orpheline) ne se calcule PAS ici : une pause fermée
  ///    par un dépointage n'est jamais orpheline (décision ①) — seule une
  ///    pause restée ouverte « un jour de travail écoulé » l'est (§2.3).
  ///
  /// Testée dans `test/pauses_zones_test.dart`.
  static String zonePause({
    required int dureeMinutes,
    int? prevueMinutes,
    required int toleranceMinutes,
    required int maxMinutes,
  }) {
    if (dureeMinutes > maxMinutes) return 'trop_longue';
    final prevue = prevueMinutes;
    if (prevue == null || prevue <= 0) return 'normale';
    return (dureeMinutes - prevue) > toleranceMinutes
        ? 'depassement'
        : 'normale';
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  LES SEUILS DE L'ENTREPRISE — la base décide, l'app n'invente rien
  // ═══════════════════════════════════════════════════════════════════════

  /// Lit un réglage numérique (`encheck_seuil`, table
  /// `encheck_reglages_pointage`) : réglage de l'entreprise d'abord, puis
  /// réglage global, puis le défaut fourni. Jamais d'exception : hors-ligne
  /// ou erreur → le défaut, qui est DOCUMENTÉ (mêmes valeurs que celles du
  /// serveur : tolérance 15 min, plafond 120 min, pause déduite = oui).
  static final Map<String, num> _cacheSeuils = {};

  static Future<num> seuil(String entrepriseId, String cle, num defaut) async {
    final k = '$entrepriseId|$cle';
    final cache = _cacheSeuils[k];
    if (cache != null) return cache;
    if (!ConnectivityService.isOnline) return defaut;
    try {
      final res = await _sb.rpc(
        'encheck_seuil',
        params: {
          'p_enterprise': entrepriseId,
          'p_cle': cle,
          'p_defaut': defaut,
        },
      );
      final v = res is num ? res : num.tryParse('$res');
      if (v != null) {
        _cacheSeuils[k] = v;
        return v;
      }
    } catch (e) {
      print('⚠️ encheck_seuil($cle) : $e');
    }
    return defaut;
  }

  /// Tolérance du dépassement (§3.5) — défaut serveur : 15 min.
  static Future<int> tolerancePause(String entrepriseId) async =>
      (await seuil(entrepriseId, 'pause_tolerance_minutes', 15)).toInt();

  /// Plafond de la durée d'une pause (§3.5) — défaut serveur : 120 min.
  static Future<int> plafondPause(String entrepriseId) async =>
      (await seuil(entrepriseId, 'pause_duree_max_minutes', 120)).toInt();

  /// Réglage « pause déduite du temps travaillé » (§3.5, défaut OUI) : quand
  /// il est « non », la carte affiche « Présence 4:54 (pause incluse) ».
  /// La clé `pause_deduite` n'existe pas encore dans
  /// `encheck_reglages_pointage` (§3.8 : « nouveau réglage ») : tant que
  /// l'admin ne l'a pas posée, on applique le défaut validé (oui = déduite).
  /// Valeur : 1 = déduite, 0 = non déduite.
  static const String clePauseDeduite = 'pause_deduite';

  static Future<bool> pauseDeduite(String entrepriseId) async =>
      (await seuil(entrepriseId, clePauseDeduite, 1)) != 0;

  // ═══════════════════════════════════════════════════════════════════════
  //  « MES PAUSES » — lecture scopée par le jeton de session (lot 2)
  // ═══════════════════════════════════════════════════════════════════════

  /// Les pauses de LA PERSONNE IDENTIFIÉE, lues PAR LA BASE avec son jeton
  /// de session (`encheck_pauses_mes_pauses`, §7.1) — jamais un identifiant
  /// passé par l'écran, jamais `encheck_pauses_lire` (réservé admin). Le
  /// jeton vient de `encheck_employee_login` / `_qr` (TrustedPunchService).
  ///
  /// Renvoie `{'ok': true, 'pauses': [...]}` — chaque ligne porte `id, jour,
  /// debut, fin, duree_minutes, statut, source, motif, anomalie, prevue_
  /// minutes, ecart_minutes, tolerance_minutes, prevue_debut, prevue_fin,
  /// ouverte`. Ou `{'ok': false, 'erreur': ...}` — 'session' quand le jeton
  /// est invalide ou expiré (il faut se réidentifier), 'hors_ligne' sans
  /// réseau. Jamais d'exception à l'écran.
  static Future<Map<String, dynamic>> mesPauses({
    required String jeton,
    DateTime? du,
    DateTime? au,
  }) async {
    if (!ConnectivityService.isOnline) {
      return {'ok': false, 'erreur': 'hors_ligne'};
    }
    try {
      final res = await _sb.rpc(
        'encheck_pauses_mes_pauses',
        params: {
          'p_jeton': jeton,
          if (du != null) 'p_du': _isoDate(du),
          if (au != null) 'p_au': _isoDate(au),
        },
      );
      final pauses = <Map<String, dynamic>>[];
      if (res is List) {
        for (final row in res) {
          pauses.add(Map<String, dynamic>.from(row as Map));
        }
      }
      return {'ok': true, 'pauses': pauses};
    } on PostgrestException catch (e) {
      if (e.code == '42501' || e.message.contains('Session employ')) {
        return {'ok': false, 'erreur': 'session'};
      }
      print('⚠️ encheck_pauses_mes_pauses : ${e.message}');
      return {'ok': false, 'erreur': e.message};
    } catch (e) {
      print('⚠️ encheck_pauses_mes_pauses : $e');
      return {'ok': false, 'erreur': e.toString()};
    }
  }

  /// La pause OUVERTE de la personne désignée par le jeton de session, lue
  /// par la base (`encheck_pauses_mes_pauses`, scopée) — même ouverte depuis
  /// un AUTRE appareil (la fonction réduite du bandeau n'expose plus
  /// d'identité). `null` = pas de pause ouverte, pas de session, ou pas de
  /// réseau — jamais d'exception.
  static Future<Map<String, dynamic>?> pauseOuverteJeton() async {
    final jeton = TrustedPunchService.jeton;
    if (jeton == null || jeton.isEmpty) return null;
    final res = await mesPauses(jeton: jeton);
    if (res['ok'] != true) return null;
    Map<String, dynamic>? trouvee;
    for (final row in (res['pauses'] as List)) {
      final r = Map<String, dynamic>.from(row as Map);
      // Règle partagée (23/11) : une pause ÉCARTÉE n'existe plus pour
      // l'employé — elle ne déclenche ni liste ni dialogue.
      if (r['statut'] == 'ecartee') continue;
      if (r['ouverte'] != true) continue;
      // La plus récente si le cas se présentait deux fois.
      if (trouvee == null ||
          ('${r['debut'] ?? ''}'.compareTo('${trouvee['debut'] ?? ''}') > 0)) {
        trouvee = r;
      }
    }
    return trouvee;
  }

  /// « 2026-11-05 » pour les paramètres `date` de la base.
  static String _isoDate(DateTime d) {
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    return '${d.year}-$mm-$dd';
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  « À VÉRIFIER » (§2.6) — textes FIGÉS §3.9, source unique
  // ═══════════════════════════════════════════════════════════════════════

  /// « 5/11 » — jour/mois, sans année.
  static String dateCourte(String? jourIso) {
    final d = jourIso == null ? null : DateTime.tryParse(jourIso);
    if (d == null) return '—';
    return '${d.day}/${d.month}';
  }

  /// « 2:05 » — durée lisible en h:mm (jamais négative).
  static String dureeHM(int minutes) {
    final m = minutes < 0 ? 0 : minutes;
    return '${m ~/ 60}:${HeurePointage.deux(m % 60)}';
  }

  /// Les lignes « à vérifier » (§2.6) — AFFICHAGE NON BLOQUANT, jamais de
  /// correction automatique : l'app signale, elle ne répare rien. Textes
  /// FIGÉS (§3.9) :
  ///   « Pause longue (2:05) le 5/11 — à vérifier »
  ///   « Journée du 4/11 non terminée — à vérifier »
  /// [rows] = lignes de `encheck_pauses_mes_pauses` ; [jourNow] = la journée
  /// de pointage courante ('yyyy-MM-dd'). Durée inconnue → la ligne n'est
  /// pas produite (aucun texte figé n'existe sans le chiffre).
  static List<String> lignesAVerifier(
    List<Map<String, dynamic>> rows,
    String jourNow,
  ) {
    final lignes = <String>[];
    for (final r in rows) {
      final anomalie = r['anomalie']?.toString();
      final ouverte = r['ouverte'] == true;
      final jour = r['jour']?.toString();
      final jourNorm =
          jour == null || jour.isEmpty ? null : jour.substring(0, 10);
      final jourCourt = dateCourte(jourNorm);
      if (anomalie == 'depassement' || anomalie == 'trop_longue') {
        final duree = (r['duree_minutes'] as num?)?.toInt();
        if (duree == null) continue;
        lignes.add(
          'Pause longue (${dureeHM(duree)}) '
          'le $jourCourt — à vérifier',
        );
      } else if (anomalie == 'sans_reprise' ||
          (ouverte && jourNorm != null && jourNorm.compareTo(jourNow) < 0)) {
        lignes.add('Journée du $jourCourt non terminée — à vérifier');
      }
    }
    return lignes;
  }
}
