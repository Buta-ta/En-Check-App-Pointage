// lib/screens/pointage_screen.dart
// ═══════════════════════════════════════════════════════════
// 📱 PAGE POINTAGE
// ═══════════════════════════════════════════════════════════

import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'dart:async';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_theme.dart';
import '../widgets/logo_empreinte.dart';
import '../widgets/frise_motif.dart';
import '../widgets/accueil_maquette.dart';
import '../theme/accueil_palette.dart';
import 'identification_slide_page.dart';
import '../widgets/panneau_motif.dart';
import '../services/motif_service.dart';
import '../services/mode_pointage_policy.dart';
import '../services/souhaits_service.dart';
import '../widgets/qr_scanner_widget.dart';
import '../widgets/qr_photo_scanner_widget.dart';
import '../widgets/pin_photo_widget.dart';
import '../widgets/bandes_motifs.dart';
import '../widgets/ma_journee_dialog.dart';
import '../widgets/web_camera_widget_provider.dart';
import '../services/supabase_service.dart';
import '../services/annonces_accueil_service.dart';
import '../widgets/carrousel_annonces_accueil.dart';
import '../widgets/mes_pauses_lignes.dart';
import '../widgets/carte_annonces_accueil.dart';
import '../widgets/diagnostic_borne_dialog.dart';
import '../widgets/supervision_borne_dialog.dart';
import '../services/version_borne_service.dart';
import '../services/rapport_borne_service.dart';
import '../widgets/ecran_enrolement_borne.dart';
import '../widgets/bouton_personne_suivante.dart';
import '../widgets/selection_mode_pointage.dart';
import '../services/appareil_service.dart';
import '../services/borne_service.dart';
import '../services/local_database.dart';
import '../services/connectivity_service.dart';
import '../services/theme_service.dart';
import '../services/sync_service.dart';
import '../services/photo_service_interface.dart';
import '../services/geofencing_service.dart';
import '../services/heure_pointage.dart'; // ⭐ LIVRAISON 21
import '../services/pause_service.dart'; // ⏸ VISIBILITÉ DES PAUSES — le bouton du haut de l'écran
import '../services/semaine_pause_transition.dart';
import '../services/trusted_punch_service.dart'; // ⭐ LIVRAISON 22
import '../services/mesure_perf.dart'; // ⏱ LOT 1 VITESSE — mesure p50/p95 du retour à l'accueil
import '../services/annonce_vocale_service.dart';
import 'package:uuid/uuid.dart'; // ⭐ JETON D'INTENTION (conception pauses, 22/11)
import 'historique_screen.dart';
import 'tutoriel_screen.dart';
import '../services/checklist_service.dart';
import '../widgets/sans_etirement.dart';
import 'face_enrollment_screen.dart';
import 'face_pointage_screen.dart';
import '../services/face_recognition_service_provider.dart';
import 'package:geolocator/geolocator.dart'
    if (dart.library.html) '../stubs/geolocator_stub.dart';

class PointageScreen extends StatefulWidget {
  const PointageScreen({super.key});

  @override
  State<PointageScreen> createState() => _PointageScreenState();
}

// ═══════════════════════════════════════════════════════════
// ⭐ MAQUETTE FINALE (5 nov) : plaque 3D « logo client » près de
//    « Mboté ». Vrai logo de l'entreprise active (ratio et transparence
//    respectés), repli sur son NOM si aucun fichier n'est configuré —
//    « LOGO CLIENT » n'est qu'un repère de maquette, jamais en production.
//    Animation UNIQUE à l'arrivée (fondu + léger 97→100 %, 300 ms),
//    jamais rejouée, respect de « réduire les animations ».
// ═══════════════════════════════════════════════════════════

/// ⭐ MAQUETTE FINALE 5/11 (choisie par le fondateur) : l'animation UNIQUE
/// de l'accueil — fondu + léger agrandissement (97→100 %), 300 ms, jouée
/// UNE SEULE fois à l'arrivée sur l'accueil, jamais rejouée par l'horloge.
/// « Réduire les animations » du système est respecté.
class _BlocSalut extends StatefulWidget {
  const _BlocSalut({required this.child});

  final Widget child;

  @override
  State<_BlocSalut> createState() => _BlocSalutState();
}

class _BlocSalutState extends State<_BlocSalut>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  );
  late final Animation<double> _opacite = CurvedAnimation(
    parent: _ctrl,
    curve: Curves.easeOut,
  );
  late final Animation<double> _echelle = Tween<double>(
    begin: 0.97,
    end: 1.0,
  ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));

  @override
  void initState() {
    super.initState();
    // Une SEULE fois, à l'arrivée sur l'accueil — jamais à chaque
    // rafraîchissement d'état (l'horloge met à jour sans rejouer).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.disableAnimationsOf(context)) {
        _ctrl.value = 1;
      } else {
        _ctrl.forward();
      }
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacite,
      child: ScaleTransition(scale: _echelle, child: widget.child),
    );
  }
}

class _PointageScreenState extends State<PointageScreen> {
  String? _modeSelectionne;
  MethodePointage? _modeAccueilChoisi;
  MethodePointage? _dernierModeAccueil;
  bool _preparationModeAccueilTerminee = false;
  bool _annoncesModalOuverte = false;
  String _sensActionQR = 'arrivee';
  String _dernierSensActionPointage = 'arrivee';

  // ⏸ VISIBILITÉ DES PAUSES (17/10/2026)
  //    'pointage' → les gestes enregistrent un pointage (comme d'habitude).
  //    'pause'    → la prochaine identification sert à la PAUSE : le même
  //                 mode que le pointage (PIN / QR / visage), sans jamais
  //                 changer les habitudes de l'entreprise.
  String _intention = 'pointage';
  List<Map<String, dynamic>> _pausesOuvertes = [];

  /// ⭐ PTG-01.6 : dernier pointage RÉELLEMENT enregistré sur cette borne —
  /// un événement confirmé, jamais une simple identification. Non nominatif.
  String? _dernierPointageHeure;
  String? _dernierPointageType;
  bool _dernierPointageEnAttente = false;
  String? _dernierPointageJour;

  // ⭐ LOT 2 (§2.5) : option « Personne suivante » (Autres modes) — défaut
  //    ACTIVÉE = retour automatique à l'accueil après un pointage réussi.
  bool _personneSuivanteActive = true;
  Timer? _timerPersonneSuivante;

  /// ⭐ État d'autorisation de la borne (PTG-01.5 analyse 4 nov) :
  /// 'aActiver' | 'ok' | 'refusee' | 'inconnu' — on n'affirme un refus
  /// que s'il est prouvé ; sinon on dit que l'état est non vérifié.
  String _etatBorne = 'inconnu';
  Timer? _timerPauses;

  // ⏳ Alerte d'expiration du bail de borne : 'expirant' (< 2 h) | 'expire'.
  // Vérifiée à l'ouverture puis une fois par minute (comparaison de dates,
  // aucun setState tant que l'état ne change pas — exigence énergie).
  DateTime? _bailExpireLe;
  String? _bailAlerte;
  Timer? _timerBail;

  // 🔢 PIN
  String numeroMatricule = '';
  String codePin = '';
  bool afficherPin = false;

  // ⚙️ État général
  bool chargement = false;
  bool syncEnCours = false;
  bool chargementEntreprises = true;
  String heureActuelle = '';
  String dateActuelle = '';
  Timer? _timer;
  int pointagesEnAttente = 0;

  // 📷 Scanners
  bool _showScanner = false;
  bool _showPhotoScanner = false;
  bool _showPinPhoto = false;

  // 🌐 Web Camera
  bool _showWebCamera = false;
  String _webCameraRaison = 'pointage';
  Map<String, dynamic>? _pendingEmployeeWebCamera;

  // 🔐 Modules
  bool _moduleQRActif = false;
  bool _modulePhotoActif = false;
  bool _moduleGeofencingActif = false;
  bool _moduleRecoFacialeActif = false;

  List<MethodePointage> get _modesAccueilDisponibles =>
      ModePointagePolicy.modesDisponibles(
        qrActif: _moduleQRActif,
        reconnaissanceFacialeActive: _moduleRecoFacialeActif,
        modeFacial: _faceConfig['pointage_mode']?.toString(),
        repliFacialAutorise: _faceConfig['fallback_allowed'] as bool? ?? true,
      );

  // 🤖 Mode personnel
  bool _faceEnrolled = false;
  bool _faceApproved = false;
  String? _faceEmployeeId;
  String? _faceEmployeeName;

  // 🤖 Mode tablette
  bool _kioskMode = false;

  // 🖥️ Mode kiosque choisi à l'accueil (bouton « Mode kiosque ») :
  //    cet appareil est une borne, même sans bail `bk1_` ni config serveur.
  bool _modeKiosqueAppareil = false;

  // Nouvelle carte MATRICULE (maquette affiche vivante).
  final _matriculeNouveauCtrl = TextEditingController();
  String _sensSouhaite = 'arrivee';

  /// 🖥️ CONTRAT ÉTAPE 3 — la borne est-elle authentifiée (bail `bk1_`
  /// valide) ? Le personnel se synchronise alors par `encheck_borne_personnel`.
  bool _bornePrete = false;
  String _kioskPhase = 'pointage';
  bool _enrolementBorneEnCours = false;
  List<Map<String, dynamic>> _kioskEmployeesNonEnroles = [];
  int _kioskEnrolementIndex = 0;

  // 🤖 État écrans
  bool _showFacePointage = false;
  bool _showFaceEnrollment = false;

  Map<String, dynamic> _faceConfig = {
    'confidence_threshold': 0.80,
    'liveness_required': true,
    'admin_approval_required': true,
    'fallback_allowed': true,
    'max_attempts': 3,
    'kiosk_mode_enabled': false,
    'pointage_mode': null,
  };

  Map<String, dynamic>? _employeeEnAttente;

  // 🌍 Geofencing
  dynamic _currentPosition;
  Map<String, dynamic>? _verificationZone;

  /// ⏱ LATENCE (8/12) : le contrôle GPS lancé EN PARALLÈLE du clic — la
  /// page de pointage s'ouvre immédiatement, ce futur est attendu juste
  /// avant d'enregistrer (jamais avant la page).
  Future<bool>? _futureZone;
  bool _gpsVerifie = false;

  // 📊 Données
  Map<String, dynamic>? entrepriseSelectionnee;
  List<AnnonceAccueil> _annoncesAccueil = [];
  String? _annoncesEntrepriseId;
  int _generationAnnoncesAccueil = 0;
  Timer? _timerAnnoncesAccueil;
  final AnnoncesAccueilService _annoncesAccueilService =
      AnnoncesAccueilService();
  Map<String, dynamic>? _employeeSchedule;
  Map<String, dynamic>? _pendingEmployee;
  Map<String, dynamic>? _dernierEmployePointe;

  // 🔒 LIVRAISON 21 — VERROU ANTI-DOUBLE-GESTE.
  //    Retient l'employé dont le pointage est EN COURS d'enregistrement. Tant
  //    qu'il est là, aucun second pointage de CET employé n'est enregistré.
  //    Volontairement par employé : sur une tablette partagée, le pointage de
  //    l'employé suivant ne doit jamais être bloqué.
  String? _pointageEnCoursPour;

  @override
  void initState() {
    super.initState();
    _mettreAJourHeure();
    _compterPointagesEnAttente();
    // La file d'attente devient visible : au retour du réseau, on rafraîchit
    // juste le compteur (uniquement sur changement d'état — exigence énergie).
    ConnectivityService.etatEnLigne.addListener(_surChangementReseau);
    _chargerEtatBail();
    _timerBail = Timer.periodic(
      const Duration(minutes: 1),
      (_) => _chargerEtatBail(),
    );
    _timer = Timer.periodic(
      const Duration(seconds: 1),
      (timer) => _mettreAJourHeure(),
    );
    _initialiserApp();
    // Référence de version : la signature du bundle servi au démarrage sert
    // de base à la détection de « nouvelle version disponible ».
    VersionBorneService.capturerReference();
    // Rapport périodique de l'état de la borne (supervision côté gérant) :
    // un tout petit envoi toutes les 5 min, uniquement si la borne est
    // authentifiée.
    RapportBorneService.demarrer();
    WidgetsBinding.instance.addPostFrameCallback((_) => _verifierTutoriel());
  }

  /// 🧭 Première ouverture : le tutoriel joue une seule fois par appareil.
  Future<void> _verifierTutoriel() async {
    if (await ChecklistService.tutorielDejaVu()) return;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const TutorielScreen(),
      ),
    );
  }

  @override
  void dispose() {
    ConnectivityService.etatEnLigne.removeListener(_surChangementReseau);
    RapportBorneService.arreter();
    _timerBail?.cancel();
    _timer?.cancel();
    _timerPauses?.cancel();
    _timerPersonneSuivante?.cancel();
    _timerAnnoncesAccueil?.cancel();
    _generationAnnoncesAccueil++;
    _matriculeNouveauCtrl.dispose();
    super.dispose();
  }

  // ═══════════════════════════════════════════════════════════
  // 🚀 INITIALISATION
  // ═══════════════════════════════════════════════════════════

  Future<void> _initialiserApp() async {
    await MotifService.charger();
    await ChecklistService.charger();
    try {
      // ⭐ §2.5 : option « Personne suivante » — défaut ACTIVÉE (retour
      //    automatique = comportement par défaut).
      final prefs = await SharedPreferences.getInstance();
      _personneSuivanteActive =
          prefs.getBool('personne_suivante_active') ?? true;
    } catch (_) {}
    await _chargerModulesLocaux();
    await _chargerEntrepriseLocale();

    // ⏸ Bandeau des pauses : premier chargement + rafraîchissement doux
    //    (toutes les minutes) pour afficher les rappels « toujours en pause ? ».
    _chargerPausesOuvertes();
    _timerPauses = Timer.periodic(const Duration(minutes: 1), (_) {
      _chargerPausesOuvertes();
    });

    // ⭐ LIVRAISON 22 — demander au serveur le fuseau officiel de CETTE
    //    entreprise (et son décalage actuel). Volontairement SANS `await` :
    //    l'écran s'affiche tout de suite, l'horloge se corrige dès la réponse.
    _rafraichirFuseauEntreprise();
    if (_moduleRecoFacialeActif && entrepriseSelectionnee != null) {
      await _chargerConfigRecoFacialeEnLigne();
    }

    // Le choix initial ne doit attendre ni le coffre sécurisé de la borne,
    // ni le chargement de son personnel.
    await _preparerChoixModeAccueil();

    // 🖥️ CONTRAT ÉTAPE 3 — une tablette DÉJÀ provisionnée est une borne,
    //    même si la config serveur est injoignable ou exige un jeton employé :
    //    le bail `bk1_` en coffre sécurisé est la preuve, pas le réglage distant.
    try {
      if (await BorneService.aUnBailValide()) {
        if (mounted) setState(() => _kioskMode = true);
      }
    } catch (_) {
      // Le choix de méthode ne doit pas rester bloqué par l'état de la borne.
    }
  }

  /// Préférence explicite par entreprise, distincte de l'ancienne clé qui
  /// pouvait mémoriser automatiquement un mode unique sans choix utilisateur.
  String _cleModePointageChoisi(String? entrepriseId) =>
      'mode_pointage_installe_v1_${entrepriseId ?? 'sans_entreprise'}';

  Future<void> _preparerChoixModeAccueil() async {
    final modes = _modesAccueilDisponibles;
    final entrepriseId = entrepriseSelectionnee?['id']?.toString();
    final modeUnique = ModePointagePolicy.modeAutoSelectionne(modes);
    MethodePointage? dernier;
    try {
      final preferences = await SharedPreferences.getInstance();
      final valeurMemorisee = preferences.getString(
        _cleModePointageChoisi(entrepriseId),
      );
      dernier = ModePointagePolicy.choixMemorise(
        modesDisponibles: modes,
        valeurMemorisee: valeurMemorisee,
      );
    } catch (_) {
      // Le choix reste utilisable même si le stockage local est indisponible.
    }
    if (!mounted) return;
    setState(() {
      _dernierModeAccueil = modes.contains(dernier) ? dernier : null;
      // Un mode explicite est restauré au rechargement. Sans préférence
      // explicite, on ne sélectionne automatiquement que l'unique mode
      // disponible; plusieurs modes imposent un premier choix.
      _modeAccueilChoisi = modeUnique ?? dernier;
      _preparationModeAccueilTerminee = true;
    });
  }

  Future<void> _choisirModeAccueil(MethodePointage mode) async {
    if (!_modesAccueilDisponibles.contains(mode)) return;
    setState(() {
      _dernierModeAccueil = mode;
      _modeAccueilChoisi = mode;
    });
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(
        _cleModePointageChoisi(entrepriseSelectionnee?['id']?.toString()),
        mode.name,
      );
    } catch (_) {
      // Le choix courant fonctionne même si le dernier mode ne peut être sauvé.
    }
  }

  Future<void> _chargerModulesLocaux() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _moduleQRActif = prefs.getBool('module_qr_scanner') ?? false;
      _modulePhotoActif = prefs.getBool('module_photo_pointage') ?? false;
      _moduleGeofencingActif = prefs.getBool('module_geolocalisation') ?? false;
      _moduleRecoFacialeActif =
          prefs.getBool('module_reconnaissance_faciale') ?? false;
      _faceEnrolled = prefs.getBool('face_enrolled') ?? false;
      _faceApproved = prefs.getBool('face_approved') ?? false;
      _faceEmployeeId = prefs.getString('face_employee_id');
      _faceEmployeeName = prefs.getString('face_employee_name');
    });

    // 🖥️ Mode kiosque choisi à l'accueil : cet appareil est une borne.
    if (prefs.getString('mode_appareil') == AppareilService.kiosque) {
      if (mounted) {
        setState(() {
          _modeKiosqueAppareil = true;
          _kioskMode = true;
        });
      }
    }

    if (_moduleRecoFacialeActif) {
      final configCache = await LocalDatabase.getConfigFaciale();
      if (configCache != null && mounted) {
        setState(() {
          _faceConfig = configCache;
          _kioskMode =
              (configCache['kiosk_mode_enabled'] as bool? ?? false) ||
              _modeKiosqueAppareil;
        });
      }
      FaceRecognitionService.initialiser();
    }
  }

  Future<void> _chargerConfigRecoFacialeEnLigne() async {
    if (!ConnectivityService.isOnline) return;
    if (entrepriseSelectionnee == null) return;

    try {
      final config = await SupabaseService.getConfigRecoFaciale(
        entrepriseSelectionnee!['id'],
      );
      await LocalDatabase.sauvegarderConfigFaciale(config);
      final kioskMode = config['kiosk_mode_enabled'] as bool? ?? false;
      // 🖥️ CONTRAT ÉTAPE 3 — un défaut de config ne rétrograde JAMAIS une
      //    tablette déjà provisionnée : le bail `bk1_` garde le mode kiosque.
      final bailBorne = await BorneService.aUnBailValide();

      if (mounted) {
        setState(() {
          _faceConfig = config;
          _kioskMode = kioskMode || bailBorne || _modeKiosqueAppareil;
        });
      }

      if (kioskMode || bailBorne) {
        await _chargerTousEmbeddingsEntreprise();
        await _detecterEmployesNonEnroles();
      } else {
        if (_faceEnrolled && !_faceApproved && _faceEmployeeId != null) {
          await _verifierApprobationEnLigne();
        }
      }
    } catch (e) {
      // Garder cache
    }
  }

  Future<void> _chargerTousEmbeddingsEntreprise() async {
    if (!ConnectivityService.isOnline) return;
    if (entrepriseSelectionnee == null) return;

    // 🖥️ CONTRAT ÉTAPE 3 (26/10/2026) : le cache borne est le SNAPSHOT
    // COMPLET de encheck_borne_personnel (jeton borne `bk1_`, remplacement
    // intégral, expiration cache_expire_le). Aucun repli sur la v1 ni sur
    // des lectures directes en cas d'erreur.
    if (!await BorneService.aUnBailValide() &&
        !await BorneService.aUnSecret()) {
      // Jamais provisionnée : bandeau « Borne à activer », pas de popup à
      // chaque ouverture.
      if (mounted)
        setState(() {
          _bornePrete = false;
          _etatBorne = 'aActiver';
        });
      return;
    }
    final resultat = await BorneService.synchroniserPersonnel();
    if (resultat['ok'] == true) {
      if (mounted) {
        setState(() {
          _bornePrete = true;
          _etatBorne = 'ok';
        });
      }
    } else {
      // ⭐ PTG-01.5 : un refus ne s'affirme que s'il est prouvé ; une erreur
      // réseau ou inconnue reste « non vérifié ».
      final err = (resultat['erreur'] ?? '').toLowerCase();
      final refuse =
          err.contains('autoris') ||
          err.contains('refus') ||
          err.contains('interdit') ||
          err.contains('reconnu');
      if (mounted) {
        setState(() {
          _bornePrete = false;
          _etatBorne = refuse ? 'refusee' : 'inconnu';
        });
        _afficherErreur(
          resultat['erreur'] ?? 'Synchronisation du personnel impossible.',
        );
      }
    }
  }

  /// 🔎 Balayage collectif « qui n'a pas encore donné son visage ? ».
  ///
  /// CONTRAT ÉTAPE 3 : calculé depuis le SNAPSHOT de borne (personnel
  /// complet + embeddings approuvés actifs). Cache absent/expiré ou
  /// hors-ligne : aucun balayage et un message honnête — jamais de faux
  /// « Tous les employés sont déjà enrôlés ».
  Future<void> _detecterEmployesNonEnroles() async {
    List<Map<String, dynamic>> nonEnroles = [];
    String phase = 'pointage';

    if (ConnectivityService.isOnline &&
        entrepriseSelectionnee != null &&
        await BorneService.cacheValide()) {
      final employes = await LocalDatabase.getEmployeesCache();
      final embeddings = await LocalDatabase.getTousEmbeddings(
        entrepriseSelectionnee!['id'],
      );
      final avecVisage =
          embeddings
              .map((e) => e['employee_id'] as String?)
              .whereType<String>()
              .toSet();
      nonEnroles =
          employes
              .where(
                (e) =>
                    e['is_active'] != false &&
                    (e['id'] is String) &&
                    !avecVisage.contains(e['id']),
              )
              .toList();
    }

    if (mounted) {
      setState(() {
        _kioskEmployeesNonEnroles = nonEnroles;
        _kioskPhase = phase;
        _kioskEnrolementIndex = 0;
      });
    }
  }

  /// ⭐ LIVRAISON 22 — l'heure officielle de l'entreprise.
  ///
  /// Le serveur est le seul à connaître les règles de changement d'heure de
  /// chaque pays : on lui demande donc le fuseau de l'entreprise choisie, et
  /// HeurePointage s'en sert partout (historique, horloge, journées).
  /// En cas d'échec (hors-ligne, serveur pas encore équipé) : on garde ce
  /// qu'on savait déjà, et l'application affiche l'heure de la tablette.
  Future<void> _rafraichirFuseauEntreprise() async {
    final id = entrepriseSelectionnee?['id'] as String?;
    if (id == null) return;
    try {
      await TrustedPunchService.contacterServeur(enterpriseId: id);
      if (mounted) setState(() {}); // l'horloge et l'avis se remettent à jour
    } catch (e) {
      print('⚠️ fuseau de l\'entreprise indisponible : $e');
    }
  }

  Future<void> _chargerEntrepriseLocale() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString('enterprise_id');
    final name = prefs.getString('enterprise_name');
    final logo = prefs.getString('enterprise_logo');
    final prefix = prefs.getString('matricule_prefix');
    final pays = prefs.getString('enterprise_pays');

    if (id != null) {
      setState(() {
        entrepriseSelectionnee = {
          'id': id,
          'name': name,
          'logo_url': logo,
          'matricule_prefix': prefix,
          'country_code': pays,
        };
        chargementEntreprises = false;
      });
      _activerAnnoncesAccueil(id);
      // Le souhait vient du pays : si la session est ancienne (pays pas
      // encore mémorisé), on le récupère automatiquement au premier
      // lancement en ligne.
      if (pays == null) _completerPaysEntreprise(id);
    } else {
      setState(() => chargementEntreprises = false);
      _arreterAnnoncesAccueil();
    }
  }

  void _arreterAnnoncesAccueil() {
    _timerAnnoncesAccueil?.cancel();
    _timerAnnoncesAccueil = null;
    _annoncesEntrepriseId = null;
    _generationAnnoncesAccueil++;
    if (mounted && _annoncesAccueil.isNotEmpty) {
      setState(() => _annoncesAccueil = []);
    }
  }

  void _activerAnnoncesAccueil(String entrepriseId) {
    final id = entrepriseId.trim();
    _timerAnnoncesAccueil?.cancel();
    if (id.isEmpty) {
      _arreterAnnoncesAccueil();
      return;
    }

    _annoncesEntrepriseId = id;
    final generation = ++_generationAnnoncesAccueil;
    if (mounted) setState(() => _annoncesAccueil = []);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_annoncesGenerationValide(id, generation)) {
        unawaited(_chargerAnnoncesAccueil(id, generation, chargerCache: true));
      }
    });
    _timerAnnoncesAccueil = Timer.periodic(const Duration(minutes: 30), (_) {
      if (_annoncesEntrepriseId != id) return;
      final prochaineGeneration = ++_generationAnnoncesAccueil;
      unawaited(_chargerAnnoncesAccueil(id, prochaineGeneration));
    });
  }

  bool _annoncesGenerationValide(String id, int generation) {
    final entrepriseCourante = entrepriseSelectionnee?['id']?.toString();
    return mounted &&
        generation == _generationAnnoncesAccueil &&
        id == _annoncesEntrepriseId &&
        id == entrepriseCourante;
  }

  Future<void> _chargerAnnoncesAccueil(
    String id,
    int generation, {
    bool chargerCache = false,
  }) async {
    if (chargerCache) {
      final cache = await _annoncesAccueilService.chargerCache(id);
      if (cache != null && _annoncesGenerationValide(id, generation)) {
        setState(() => _annoncesAccueil = cache);
      }
    }

    final annonces = await _annoncesAccueilService.charger(id);
    if (annonces == null || !_annoncesGenerationValide(id, generation)) return;

    setState(() => _annoncesAccueil = annonces);
    unawaited(_annoncesAccueilService.enregistrerCache(id, annonces));
  }

  Future<void> _ouvrirAnnonces(AccueilPalette palette) async {
    if (_annoncesAccueil.isEmpty || _annoncesModalOuverte) return;
    final entrepriseId = entrepriseSelectionnee?['id']?.toString() ?? '';
    final annonces = List<AnnonceAccueil>.unmodifiable(_annoncesAccueil);
    setState(() => _annoncesModalOuverte = true);
    try {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: Colors.transparent,
        isScrollControlled: true,
        builder: (sheetContext) {
          return SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 620,
                  maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.85,
                ),
                child: SingleChildScrollView(
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Annonces',
                                    style: TextStyle(
                                      color: palette.texteFort,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${annonces.length} ${annonces.length == 1 ? 'annonce active' : 'annonces actives'}',
                                    style: TextStyle(
                                      color: palette.texteSecondaire,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Fermer les annonces',
                              onPressed: () => Navigator.of(sheetContext).pop(),
                              icon: Icon(
                                Icons.close,
                                color: palette.texteSecondaire,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        AspectRatio(
                          aspectRatio: 16 / 9,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: CarrouselAnnoncesAccueil(
                              entrepriseId: entrepriseId,
                              annonces: annonces,
                              fondParDefaut: palette.primaire,
                            ),
                          ),
                        ),
                        if (annonces.length > 1) ...[
                          const SizedBox(height: 10),
                          Text(
                            'Les annonces défilent automatiquement',
                            style: TextStyle(
                              color: palette.texteSecondaire,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    } finally {
      if (mounted) setState(() => _annoncesModalOuverte = false);
    }
  }

  Future<void> _completerPaysEntreprise(String entrepriseId) async {
    if (!ConnectivityService.isOnline) return;
    try {
      final row =
          await SupabaseService.client
              .from('enterprises')
              .select('country_code')
              .eq('id', entrepriseId)
              .maybeSingle();
      final paysTrouve = row?['country_code']?.toString();
      if (paysTrouve == null || paysTrouve.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('enterprise_pays', paysTrouve);
      if (mounted) {
        setState(() {
          entrepriseSelectionnee?['country_code'] = paysTrouve;
        });
      }
    } catch (_) {}
  }

  Future<void> _verifierApprobationEnLigne() async {
    if (!ConnectivityService.isOnline || _faceEmployeeId == null) return;

    try {
      final statutSupabase = await SupabaseService.getStatutEnrolement(
        _faceEmployeeId!,
      );
      if (statutSupabase?['status'] == 'approved') {
        final enrollment = await SupabaseService.getEnrolementActif(
          _faceEmployeeId!,
        );
        if (enrollment != null && entrepriseSelectionnee != null) {
          final embedding = List<double>.from(
            enrollment['face_embedding'] as List,
          );
          await LocalDatabase.sauvegarderEmbedding(
            employeeId: _faceEmployeeId!,
            enterpriseId: entrepriseSelectionnee!['id'],
            embedding: embedding,
            enrollmentId: enrollment['id'],
          );
          await LocalDatabase.sauvegarderStatutEnrolement(
            employeeId: _faceEmployeeId!,
            status: 'approved',
            enrollmentId: enrollment['id'],
          );
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool('face_approved', true);
          if (mounted) setState(() => _faceApproved = true);
        }
      }
    } catch (e) {
      // Silencieux
    }
  }

  Future<void> _compterPointagesEnAttente() async {
    final count = await LocalDatabase.compterPointagesPending();
    setState(() => pointagesEnAttente = count);
  }

  void _mettreAJourHeure() {
    // ⭐ LIVRAISON 22 — l'horloge suit le fuseau de l'ENTREPRISE dès que le
    //    serveur l'a annoncé (HeurePointage), sinon celui de la tablette.
    final now = HeurePointage.maintenant();
    final jours = [
      'Dimanche',
      'Lundi',
      'Mardi',
      'Mercredi',
      'Jeudi',
      'Vendredi',
      'Samedi',
    ];
    final mois = [
      'Janvier',
      'Février',
      'Mars',
      'Avril',
      'Mai',
      'Juin',
      'Juillet',
      'Août',
      'Septembre',
      'Octobre',
      'Novembre',
      'Décembre',
    ];
    final nouvelleHeure =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final nouvelleDate =
        '${jours[now.weekday % 7]} ${now.day} ${mois[now.month - 1]}';
    final bool change =
        nouvelleHeure != heureActuelle || nouvelleDate != dateActuelle;
    heureActuelle = nouvelleHeure;
    dateActuelle = nouvelleDate;
    // ⚡ ÉNERGIE (5/11) : l'écran ne se reconstruit QUE quand le texte
    //    affiché change (à la minute). Avant : reconstruction COMPLÈTE de
    //    l'écran chaque seconde — chauffe processeur constante signalée.
    //    Les valeurs restent fraîches pour les pointages enregistrés.
    if (change && mounted) setState(() {});
  }

  String get matriculeComplet {
    final prefix = entrepriseSelectionnee?['matricule_prefix'] ?? '';
    if (numeroMatricule.isEmpty) return '$prefix-____';
    return '$prefix-$numeroMatricule';
  }

  // ═══════════════════════════════════════════════════════════
  // 🌍 GPS
  // ═══════════════════════════════════════════════════════════

  Future<bool> _verifierPositionGPS() async {
    if (!_moduleGeofencingActif || entrepriseSelectionnee == null) return true;
    // ⏱ MESURE — l'attente GPS, suspect n°1 de la latence avant la page.
    final chrono = Stopwatch()..start();
    try {
      return await _verifierPositionGPSInterne();
    } finally {
      await MesurePerf.enregistrer(
        'action_pointage_gps',
        chrono.elapsedMilliseconds,
      );
    }
  }

  Future<bool> _verifierPositionGPSInterne() async {
    setState(() => chargement = true);

    try {
      _currentPosition = await GeofencingService.obtenirPosition();
      if (_currentPosition == null) {
        final raison = GeofencingService.raisonDernierEchec;

        if (raison == 'permission') {
          // Refus RÉEL de la localisation : réglage à corriger, message clair.
          _afficherErreur(
            'Localisation refusée pour ce site.\n\n'
            'Sur iPad (Safari) : Réglages › Safari › Localisation,\n'
            'ou le bouton « aA » de la page › Paramètres du site › '
            'Localisation › Autoriser.\n\n'
            'Sur Android : Réglages › Applications › Navigateur › '
            'Autorisations › Position.',
          );
          setState(() => chargement = false);
          return false;
        }

        if (raison == 'service') {
          _afficherErreur(
            'Services de localisation désactivés sur la tablette.\n\n'
            'Réglages › Confidentialité et sécurité › '
            'Services de localisation › Activés.',
          );
          setState(() => chargement = false);
          return false;
        }

        // 'introuvable' — GPS temporairement perdu (intérieur, signal
        // faible…) : un ennui de GPS ne doit JAMAIS empêcher un pointage.
        // Même philosophie que le « catch » plus bas : on enregistre quand
        // même, avec un avertissement honnête.
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                '⚠️ Position introuvable (GPS faible ?) — pointage enregistré sans contrôle de zone.',
              ),
              backgroundColor: EnCheckColors.terreChaude,
            ),
          );
        }
        setState(() {
          chargement = false;
          _gpsVerifie = true;
        });
        return true;
      }

      _verificationZone = await GeofencingService.verifierZone(
        enterpriseId: entrepriseSelectionnee!['id'],
        position: _currentPosition!,
      );

      setState(() {
        _gpsVerifie = true;
        chargement = false;
      });

      if (_verificationZone!['autorise'] == false) {
        _afficherErreurGeofencing(_verificationZone!);
        return false;
      }

      return true;
    } catch (e) {
      setState(() {
        chargement = false;
        _gpsVerifie = true;
      });
      return true;
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 🔄 SYNC
  // ═══════════════════════════════════════════════════════════

  Future<void> _lancerSynchronisation() async {
    if (!ConnectivityService.isOnline) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Hors ligne — les pointages sont gardés sur l\'appareil et partiront au retour du réseau.',
          ),
        ),
      );
      return;
    }
    final avant = pointagesEnAttente;
    setState(() => syncEnCours = true);
    await SyncService.synchroniserAutomatique();
    await PhotoService.syncPhotosEnAttente();
    await _compterPointagesEnAttente();
    await _chargerPausesOuvertes(); // ⏸ le bandeau suit la synchro
    setState(() => syncEnCours = false);
    if (mounted) {
      // Confirmation honnête de la réception : ce qui est annoncé vient du
      // compteur réellement vidé, jamais d'un « c'est fait » supposé.
      final apres = pointagesEnAttente;
      final String message;
      final Color fond;
      if (avant > 0 && apres == 0) {
        message = 'Pointages reçus par le serveur ($avant).';
        fond = EnCheckColors.succes;
      } else if (apres > 0) {
        message =
            apres > 1
                ? '$apres pointages encore en attente — réessayez.'
                : '$apres pointage encore en attente — réessayez.';
        fond = EnCheckColors.erreur;
      } else {
        message = 'Tout est à jour.';
        fond = EnCheckColors.succes;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message), backgroundColor: fond));
    }
  }

  // ═══════════════════════════════════════════════════════════
  // ⏸ VISIBILITÉ DES PAUSES (17/10/2026)
  //    Le problème : la pause était cachée dans « Ma journée » que très peu
  //    d'employés consultent. Désormais : un bouton sur l'écran principal +
  //    un bandeau « qui est en pause depuis quand ».
  // ═══════════════════════════════════════════════════════════

  Future<void> _chargerPausesOuvertes() async {
    final entrepriseId = entrepriseSelectionnee?['id']?.toString();
    if (entrepriseId == null) return;
    try {
      final liste = await PauseService.pausesOuvertes(
        enterpriseId: entrepriseId,
      );
      // ⭐ LOT 2 (§3.3) : le rappel suit la GRILLE, pas un délai fixe.
      //    La prévue vient de la base (`encheck_pause_prevue`, cachée) et les
      //    seuils de `encheck_seuil` — jamais de chiffre inventé. Le texte
      //    « En pause depuis 1:51 · dépassement de 21 min » (§3.9) est prêt
      //    ici, la minute suivante le recalcule.
      final tolerance = await PauseService.tolerancePause(entrepriseId);
      final plafond = await PauseService.plafondPause(entrepriseId);
      final maintenant = PauseService.instantDeConfiance();
      for (final p in liste) {
        final debut = HeurePointage.instantDe(p['debut']);
        if (debut == null) {
          p['rappel'] = false;
          continue;
        }
        // (employee_id absent des lignes serveur réduites : la prévue reste
        // calculable pour les pauses ouvertes sur CETTE tablette.)
        final dureeMin = maintenant.difference(debut).inMinutes;
        final prevision = await _previsionPauseDe(p);
        final minutesBrutes = prevision['minutes'];
        final prevue =
            prevision['trouvee'] == true && minutesBrutes is num
                ? minutesBrutes.toInt()
                : null;
        p['prevue_minutes'] = prevue;
        p['prevue_etat'] = prevision['etat'];
        p['prevue_planning_actif'] = prevision['planning_actif'];
        p['prevue_verification'] = prevision['verification'];
        final ecart = prevue == null ? null : dureeMin - prevue;
        p['ecart_minutes'] = ecart;
        p['zone'] = PauseService.zonePause(
          dureeMinutes: dureeMin < 0 ? 0 : dureeMin,
          prevueMinutes: prevue,
          toleranceMinutes: tolerance,
          maxMinutes: plafond,
        );
        // Texte figé dès que le dépassement du créneau est avéré.
        p['texte_depassement'] =
            (ecart != null && ecart > tolerance)
                ? 'En pause depuis ${_dureeHM(Duration(minutes: dureeMin < 0 ? 0 : dureeMin))}'
                    ' · dépassement de $ecart min'
                : null;
        final planningActif = prevision['planning_actif'] as bool?;
        final seuilRappel = PauseService.seuilRappelPause(
          etat: prevision['etat'] as String?,
          trouvee: prevision['trouvee'] == true,
          prevueMinutes: prevue,
          toleranceMinutes: tolerance,
          planningActif: planningActif,
        );
        p['rappel'] = seuilRappel != null && dureeMin >= seuilRappel;
        p['rappel_generique'] =
            (prevision['etat'] == 'desactive' || planningActif == false) &&
            seuilRappel != null &&
            dureeMin >= seuilRappel;
      }
      if (mounted) {
        setState(() => _pausesOuvertes = liste);
      }
    } catch (e) {
      print('⚠️ bandeau pauses : $e');
    }
  }

  /// Le bouton « ⏸ PAUSE / REPRISE » de l'écran principal.
  ///
  /// Identique partout : l'employé s'identifie avec SON mode habituel
  /// (PIN / QR / visage — celui que l'entreprise a choisi pour le pointage).
  Future<void> _demarrerFluxPause() async {
    if (_intention == 'pause') return; // déjà en route (anti-double-tap)
    setState(() => _intention = 'pause');

    // Le QR est lancé directement lorsqu'il est activé, y compris pour
    // s'identifier avant une pause ou une reprise.
    if (_moduleQRActif) {
      _ouvrirLecteurQR();
      return;
    }

    // Mode visage exclusif / obligatoire : on lance tout de suite le scan
    // visage (reconnaissance SEULE — aucun pointage enregistré).
    if (_moduleRecoFacialeActif) {
      // Contrat Admin (25/10) : null = configuration indisponible — jamais
      // converti silencieusement en 'free'.
      final pointageMode = _faceConfig['pointage_mode'] as String?;
      final pret = _kioskMode || (_faceEnrolled && _faceApproved);
      if ((pointageMode == 'face_exclusive' ||
              pointageMode == 'face_required' ||
              _kioskMode) &&
          pret) {
        await _onBoutonFaceClique();
        return;
      }
    }
    // Sinon, le parcours PIN est la méthode de repli de cette borne.
  }

  void _annulerFluxPause() {
    setState(() => _intention = 'pointage');
  }

  /// L'identification a abouti (PIN, QR ou visage) → la feuille de pause.
  Future<void> _ouvrirFeuillePause(Map<String, dynamic> employe) async {
    final entrepriseId = entrepriseSelectionnee?['id']?.toString();
    final employeId = employe['id'] as String?;
    if (employeId == null || entrepriseId == null) {
      _annulerFluxPause();
      return;
    }

    final nom =
        '${employe['first_name'] ?? ''} ${employe['last_name'] ?? ''}'.trim();
    final matricule = employe['matricule']?.toString();

    // « 📍 Hors site » : informatif uniquement — ne bloque JAMAIS la pause.
    var horsSite = false;
    try {
      if (_moduleGeofencingActif) {
        final position = await GeofencingService.obtenirPosition(tentatives: 1);
        if (position != null) {
          final zone = await GeofencingService.verifierZone(
            enterpriseId: entrepriseId,
            position: position,
          );
          horsSite = zone['is_within_zone'] == false;
        }
      }
    } catch (_) {}

    // État actuel : local ∪ base (la fusion est dans PauseService).
    final liste = await PauseService.pausesOuvertes(enterpriseId: entrepriseId);
    Map<String, dynamic>? ouverte;
    for (final p in liste) {
      if (p['employee_id'] == employeId) ouverte = p;
    }
    // ⭐ Choix B : ouverte depuis un autre appareil ? La lecture scopée par
    //    jeton la retrouve (la personne vient de s'identifier).
    if (ouverte == null) {
      final viaJeton = await PauseService.pauseOuverteJeton();
      if (viaJeton != null && viaJeton['debut'] != null) {
        ouverte = {
          'employee_id': employeId,
          'debut': viaJeton['debut'].toString(),
          'motif': viaJeton['motif']?.toString(),
        };
      }
    }

    if (!mounted) return;

    String? motifChoisi = ouverte?['motif'] as String?;
    var actionEnCours = false;
    var rappelAffiche = false;

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder:
          (ctx) => _avecEchapFermeture(
            ctx,
            StatefulBuilder(
              builder: (ctx, setEtat) {
                final estOuverte = ouverte != null;
                DateTime? debut;
                if (estOuverte) {
                  debut = HeurePointage.instantDe(ouverte!['debut']);
                }
                final rappel =
                    debut != null && PauseService.rappelDepasse(debut);
                if (rappel) rappelAffiche = true;
                final heureDebut =
                    debut == null
                        ? ''
                        : (PauseService.heureCourteDe(
                          debut.toUtc().toIso8601String(),
                        ));

                return Container(
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).cardColor,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(24),
                    ),
                  ),
                  padding: EdgeInsets.only(
                    left: 20,
                    right: 20,
                    top: 16,
                    bottom: 20 + MediaQuery.of(ctx).viewInsets.bottom,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: EnCheckColors.gris.withOpacity(0.4),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Icon(
                            estOuverte
                                ? Icons.pause_circle
                                : Icons.timer_outlined,
                            color: EnCheckColors.terreChaude,
                            size: 28,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  nom,
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (matricule != null && matricule.isNotEmpty)
                                  Text(
                                    matricule,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: EnCheckColors.gris,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (horsSite)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: EnCheckColors.terreChaude.withOpacity(
                                  0.12,
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Text(
                                '📍 Hors site',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: EnCheckColors.terreChaude,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        estOuverte
                            ? 'En pause depuis $heureDebut'
                            : 'Prêt pour la pause ?',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (estOuverte && rappelAffiche) ...[
                        const SizedBox(height: 10),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: EnCheckColors.terreChaude.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.alarm,
                                size: 16,
                                color: EnCheckColors.terreChaude,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Toujours en pause ? Touche ▶ Je reprends si tu es de retour.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: EnCheckColors.terreChaude,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      const Text(
                        'Motif facultatif :',
                        style: TextStyle(
                          fontSize: 12,
                          color: EnCheckColors.gris,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final motif in PauseService.motifs)
                            ChoiceChip(
                              label: Text(motif),
                              selected: motifChoisi == motif,
                              selectedColor: EnCheckColors.terreChaude
                                  .withOpacity(0.2),
                              onSelected: (_) async {
                                final nouveau =
                                    (motifChoisi == motif) ? null : motif;
                                setEtat(() => motifChoisi = nouveau);
                                if (estOuverte) {
                                  // Modifiable tant que la pause est ouverte.
                                  await PauseService.changerMotif(
                                    employeeId: employeId,
                                    motif: nouveau,
                                  );
                                }
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      ElevatedButton.icon(
                        onPressed:
                            actionEnCours
                                ? null
                                : () async {
                                  setEtat(() => actionEnCours = true);
                                  try {
                                    if (estOuverte) {
                                      await PauseService.reprendre(
                                        employeeId: employeId,
                                        enterpriseId: entrepriseId,
                                      );
                                    } else {
                                      ouverte =
                                          await PauseService.partirEnPause(
                                            employeeId: employeId,
                                            enterpriseId: entrepriseId,
                                            nom: nom,
                                            matricule: matricule,
                                            motif: motifChoisi,
                                            depuisBorne: _kioskMode,
                                          );
                                    }
                                    if (!ctx.mounted) return;
                                    Navigator.of(ctx).pop();
                                    final horsLigne =
                                        !ConnectivityService.isOnline;
                                    // ⭐ Texte figé (conception 22/11) : « Pause
                                    //    commencée — reprise prévue à 17:12 » quand la
                                    //    grille donne la durée ; sinon les textes
                                    //    existants. Jamais de reprise prévue inventée.
                                    String? reprisePrevue;
                                    final previsionAverifier =
                                        !estOuverte &&
                                        [
                                          'desactive',
                                          'inconnu',
                                          'indisponible',
                                          'session',
                                          'synchronisation',
                                        ].contains(ouverte?['prevue_etat']);
                                    if (!estOuverte && ouverte != null) {
                                      final d = HeurePointage.instantDe(
                                        ouverte!['debut'],
                                      );
                                      final m =
                                          (ouverte!['prevue_minutes'] as num?)
                                              ?.toInt();
                                      if (d != null && m != null) {
                                        reprisePrevue =
                                            PauseService.heureCourteDe(
                                              d
                                                  .add(Duration(minutes: m))
                                                  .toIso8601String(),
                                            );
                                      }
                                    }
                                    if (mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            estOuverte
                                                ? (horsLigne
                                                    ? '▶ Reprise enregistrée hors-ligne : elle sera synchronisée.'
                                                    : '▶ Reprise enregistrée. Bon service !')
                                                : (horsLigne
                                                    ? '⏸ Pause enregistrée hors-ligne : elle sera synchronisée.'
                                                    : (reprisePrevue != null
                                                        ? 'Pause commencée — reprise prévue à $reprisePrevue'
                                                        : (previsionAverifier
                                                            ? (ouverte?['prevue_etat'] ==
                                                                    'desactive'
                                                                ? '⏸ Pause enregistrée. Planning désactivé.'
                                                                : '⏸ Pause enregistrée. Horaire à vérifier.')
                                                            : '⏸ Pause enregistrée. Bonne pause !'))),
                                          ),
                                          backgroundColor:
                                              estOuverte
                                                  ? EnCheckColors.succes
                                                  : EnCheckColors.terreChaude,
                                        ),
                                      );
                                      _chargerPausesOuvertes();
                                    }
                                  } catch (e) {
                                    setEtat(() => actionEnCours = false);
                                    if (ctx.mounted) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            "Impossible d'enregistrer : $e",
                                          ),
                                        ),
                                      );
                                    }
                                  }
                                },
                        icon: Icon(estOuverte ? Icons.play_arrow : Icons.pause),
                        label: Text(
                          estOuverte ? '▶ Je reprends' : '⏸ Je pars en pause',
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              estOuverte
                                  ? EnCheckColors.succes
                                  : EnCheckColors.terreChaude,
                          foregroundColor: EnCheckColors.blanc,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
    );

    _annulerFluxPause();
    if (mounted) _chargerPausesOuvertes();
  }

  /// La ligne « MODE PAUSE » pendant l'identification.
  Widget _construireLigneModePause() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: EnCheckColors.sableDore.withOpacity(0.18),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: EnCheckColors.sableDore.withOpacity(0.5)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.pause_circle_outline,
            size: 18,
            color: EnCheckColors.terreChaude,
          ),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              '⏸ MODE PAUSE — identifiez-vous comme pour pointer',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          TextButton(
            onPressed: _annulerFluxPause,
            child: const Text(
              'ANNULER',
              style: TextStyle(fontSize: 11, color: EnCheckColors.gris),
            ),
          ),
        ],
      ),
    );
  }

  // L'ancien bloc pause a ete remplace par la carte PAUSE (nouvelle page).
  // ═══════════════════════════════════════════════════════════
  // 🤖 LOGIQUE RECONNAISSANCE FACIALE
  // ═══════════════════════════════════════════════════════════

  Future<void> _onBoutonFaceClique() async {
    // ⏱ MESURE — la latence ressentie entre le clic et l'entrée dans la
    //    page de pointage (p50/p95 lus via le diagnostic caché « AUJOURD'HUI »).
    final chrono = Stopwatch()..start();
    try {
      // ⏱ LATENCE (8/12) : le contrôle GPS tourne EN PARALLÈLE de la
      //    reconnaissance — la page s'ouvre immédiatement. Le résultat
      //    (_verificationZone) se propage par rebuild ; la page attend ce
      //    futur juste avant d'enregistrer (verificationZoneFuture).
      _futureZone =
          (_moduleGeofencingActif && _intention != 'pause')
              ? _verifierPositionGPS()
              : null;

      if (_kioskMode) {
        await _lancerPointageFacialKiosk1vN();
      } else {
        if (_faceEnrolled && _faceApproved && _faceEmployeeId != null) {
          await _lancerPointageFacialDirect();
        } else if (_faceEnrolled && !_faceApproved) {
          await _verifierApprobationEnLigne();
          if (_faceApproved) {
            await _lancerPointageFacialDirect();
          } else {
            _afficherDialogEnAttente();
          }
        } else {
          _afficherDialogIdentificationPourEnrolement();
        }
      }
    } finally {
      await MesurePerf.enregistrer(
        'action_pointage_avant_page',
        chrono.elapsedMilliseconds,
      );
    }
  }

  Future<void> _lancerPointageFacialKiosk1vN() async {
    // ⏱ MESURE — le chargement des visages depuis la base locale.
    final chronoEmbeddings = Stopwatch()..start();
    final tousEmbeddings = await LocalDatabase.getTousEmbeddings(
      entrepriseSelectionnee!['id'],
    );
    await MesurePerf.enregistrer(
      'action_pointage_embeddings',
      chronoEmbeddings.elapsedMilliseconds,
    );

    if (tousEmbeddings.isEmpty) {
      _afficherErreur(
        'Aucun employé enrôlé. Veuillez d\'abord enrôler les employés.',
      );
      return;
    }

    setState(() {
      _employeeEnAttente = {
        'id': '',
        'first_name': '',
        'last_name': '',
        'enterprise_id': entrepriseSelectionnee!['id'],
      };
      _showFacePointage = true;
    });
  }

  Future<void> _retourAccueilDepuisEnrolementKiosk() async {
    if (_showFaceEnrollment) {
      final quitter = await showDialog<bool>(
        context: context,
        builder:
            (dialogContext) => AlertDialog(
              title: const Text('Quitter l’enrôlement ?'),
              content: const Text(
                'Les captures en cours ne seront pas conservées. '
                'Vous pourrez reprendre l’enrôlement depuis l’accueil.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('Continuer l’enrôlement'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Retour à l’accueil'),
                ),
              ],
            ),
      );
      if (quitter != true) return;
    }

    if (!mounted) return;
    setState(() {
      _kioskPhase = 'pointage';
      _showFaceEnrollment = false;
      _employeeEnAttente = null;
      _modeSelectionne = null;
      _intention = 'pointage';
    });
  }

  void _lancerEnrolementKioskSuivant() {
    if (!mounted) return;
    if (_kioskEnrolementIndex >= _kioskEmployeesNonEnroles.length) {
      setState(() {
        _kioskPhase = 'pointage';
        _showFaceEnrollment = false;
        _employeeEnAttente = null;
      });
      return;
    }

    final employee = _kioskEmployeesNonEnroles[_kioskEnrolementIndex];
    setState(() {
      _kioskPhase = 'enrolling';
      _showFacePointage = false;
      _employeeEnAttente = employee;
      _showFaceEnrollment = true;
    });
  }

  void _onEnrolementKioskComplete() {
    if (!mounted) return;

    final prochainIndex = _kioskEnrolementIndex + 1;
    final fileTerminee = prochainIndex >= _kioskEmployeesNonEnroles.length;
    setState(() {
      _showFaceEnrollment = false;
      _employeeEnAttente = null;
      _kioskEnrolementIndex = prochainIndex;
      if (fileTerminee) _kioskPhase = 'pointage';
    });

    // Le passage à la personne suivante ne dépend pas du réseau. Le profil et
    // l'embedding sont déjà enregistrés localement; on rafraîchit le snapshot
    // complet de la borne en arrière-plan seulement à la fin de la file.
    if (fileTerminee) {
      unawaited(_synchroniserPersonnelApresEnrolement());
    }
  }

  Future<void> _synchroniserPersonnelApresEnrolement() async {
    try {
      await _chargerTousEmbeddingsEntreprise();
    } catch (e) {
      // L'enrôlement est déjà confirmé localement; une erreur réseau ne doit
      // ni bloquer l'écran de pointage ni interrompre la file.
      debugPrint('Synchronisation post-enrôlement différée : $e');
    }
  }

  Future<void> _lancerPointageFacialDirect() async {
    if (_faceEmployeeId == null) return;

    final embeddingData = await LocalDatabase.getEmbedding(_faceEmployeeId!);

    if (embeddingData == null) {
      if (ConnectivityService.isOnline) {
        final enrollment = await SupabaseService.getEnrolementActif(
          _faceEmployeeId!,
        );
        if (enrollment != null && entrepriseSelectionnee != null) {
          final embedding = List<double>.from(
            enrollment['face_embedding'] as List,
          );
          await LocalDatabase.sauvegarderEmbedding(
            employeeId: _faceEmployeeId!,
            enterpriseId: entrepriseSelectionnee!['id'],
            embedding: embedding,
            enrollmentId: enrollment['id'],
          );
        } else {
          _afficherErreur(
            'Profil facial introuvable. Veuillez vous ré-enrôler.',
          );
          return;
        }
      } else {
        _afficherErreur('Profil facial non disponible hors ligne.');
        return;
      }
    }

    final nameParts = (_faceEmployeeName ?? '').split(' ');
    final employee = {
      'id': _faceEmployeeId,
      'first_name': nameParts.isNotEmpty ? nameParts.first : '',
      'last_name': nameParts.length > 1 ? nameParts.skip(1).join(' ') : '',
      'enterprise_id': entrepriseSelectionnee!['id'],
    };

    setState(() {
      _employeeEnAttente = employee;
      _showFacePointage = true;
    });
  }

  void _afficherDialogIdentificationPourEnrolement() {
    final matriculeController = TextEditingController();
    final pinController = TextEditingController();
    bool afficherPinLocal = false;
    String? aideSaisie;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder:
          (ctx) => StatefulBuilder(
            builder:
                (ctx, setModalState) => AlertDialog(
                  backgroundColor: Theme.of(context).cardColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  title: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: EnCheckColors.terreChaude.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.person_outline,
                          color: EnCheckColors.terreChaude,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Première connexion',
                              style: TextStyle(
                                color: EnCheckColors.terreChaude,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                            Text(
                              'Identifiez-vous pour l\'enrôlement',
                              style: TextStyle(
                                color: EnCheckColors.gris,
                                fontSize: 12,
                                fontWeight: FontWeight.normal,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        afficherPinLocal
                            ? 'Entrez votre code PIN'
                            : 'Entrez votre matricule',
                        style: TextStyle(
                          color: Theme.of(context).textTheme.bodyMedium?.color,
                          fontSize: 14,
                        ),
                      ),
                      // 🩺 (9/12) : toute attente du bouton est EXPLIQUÉE — un clic
                      //    qui « ne fait rien » est un défaut d'interface.
                      if (aideSaisie != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          aideSaisie!,
                          style: const TextStyle(
                            color: EnCheckColors.erreur,
                            fontSize: 13,
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      TextField(
                        key: ValueKey('champ-identification-$afficherPinLocal'),
                        controller:
                            afficherPinLocal
                                ? pinController
                                : matriculeController,
                        obscureText: afficherPinLocal,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 24,
                          letterSpacing: 8,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).textTheme.bodyLarge?.color,
                        ),
                        decoration: InputDecoration(
                          hintText: afficherPinLocal ? '● ● ● ●' : 'Matricule',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: EnCheckColors.terreChaude,
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text(
                        'Annuler',
                        style: TextStyle(color: EnCheckColors.gris),
                      ),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: EnCheckColors.terreChaude,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () async {
                        // 🩺 TRACE (9/12) : voir dans les journaux ce que le clic
                        //    reçoit réellement (diagnostic « le bouton ne fait rien »).
                        print(
                          '🩺 [identification] clic sur '
                          '${afficherPinLocal ? "Valider" : "Suivant"} — '
                          'matricule="${matriculeController.text}" '
                          'pin=${pinController.text.length} chiffre(s)',
                        );
                        if (!afficherPinLocal) {
                          if (matriculeController.text.trim().isEmpty) {
                            setModalState(
                              () =>
                                  aideSaisie =
                                      'Entrez d’abord votre matricule, '
                                      'puis touchez Suivant.',
                            );
                            return;
                          }
                          aideSaisie = null;
                          setModalState(() => afficherPinLocal = true);
                        } else {
                          if (pinController.text.length < 4) {
                            setModalState(
                              () =>
                                  aideSaisie =
                                      'Le code PIN comporte au moins '
                                      '4 chiffres.',
                            );
                            return;
                          }
                          aideSaisie = null;
                          Navigator.pop(ctx);
                          await _identifierEtEnroler(
                            matriculeController.text,
                            pinController.text,
                          );
                        }
                      },
                      child: Text(afficherPinLocal ? 'Valider' : 'Suivant'),
                    ),
                  ],
                ),
          ),
    );
  }

  Future<void> _identifierEtEnroler(String matricule, String pin) async {
    setState(() => chargement = true);

    try {
      final matriculeCompletSaisi =
          '${entrepriseSelectionnee!['matricule_prefix']}-$matricule';

      Map<String, dynamic>? employee;
      final estHorsLigne = !ConnectivityService.isOnline;

      if (estHorsLigne) {
        employee = await LocalDatabase.verifierEmployeeCache(
          entrepriseSelectionnee!['id'],
          matriculeCompletSaisi,
          pin,
        );
      } else {
        employee = await SupabaseService.verifierEmployee(
          entrepriseSelectionnee!['id'],
          matriculeCompletSaisi,
          pin,
        );
      }

      if (employee == null) {
        setState(() => chargement = false);
        _afficherErreur(
          _messageIdentifiants(estHorsLigne: estHorsLigne, type: 'pin'),
        );
        return;
      }

      String statut = 'none';
      if (ConnectivityService.isOnline) {
        final statutSupabase = await SupabaseService.getStatutEnrolement(
          employee['id'],
        );
        if (statutSupabase != null) {
          statut = statutSupabase['status'];

          if (statut == 'approved') {
            final enrollment = await SupabaseService.getEnrolementActif(
              employee['id'],
            );
            if (enrollment != null) {
              final embedding = List<double>.from(
                enrollment['face_embedding'] as List,
              );
              await LocalDatabase.sauvegarderEmbedding(
                employeeId: employee['id'],
                enterpriseId: entrepriseSelectionnee!['id'],
                embedding: embedding,
                enrollmentId: enrollment['id'],
              );
            }
            await _sauvegarderEmployeLocal(employee, approved: true);
            setState(() {
              chargement = false;
              _employeeEnAttente = employee;
              _showFacePointage = true;
            });
            return;
          } else if (statut == 'pending') {
            await _sauvegarderEmployeLocal(employee, approved: false);
            setState(() => chargement = false);
            _afficherDialogEnAttente();
            return;
          }
        }
      }

      setState(() {
        chargement = false;
        _employeeEnAttente = employee;
        _showFaceEnrollment = true;
      });
    } catch (e) {
      setState(() => chargement = false);
      _afficherErreur('Erreur: $e');
    }
  }

  Future<void> _sauvegarderEmployeLocal(
    Map<String, dynamic> employee, {
    required bool approved,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('face_employee_id', employee['id']);
    await prefs.setString(
      'face_employee_name',
      '${employee['first_name']} ${employee['last_name']}',
    );
    await prefs.setBool('face_enrolled', true);
    await prefs.setBool('face_approved', approved);

    if (mounted) {
      setState(() {
        _faceEmployeeId = employee['id'];
        _faceEmployeeName =
            '${employee['first_name']} ${employee['last_name']}';
        _faceEnrolled = true;
        _faceApproved = approved;
      });
    }
  }

  void _afficherDialogEnAttente() {
    showDialog(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Row(
              children: [
                Icon(Icons.hourglass_top, color: EnCheckColors.terreChaude),
                SizedBox(width: 10),
                Text('En attente de validation'),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Votre enrôlement facial est en attente de validation.',
                  style: TextStyle(fontSize: 15, height: 1.5),
                ),
                if (_faceConfig['fallback_allowed'] == true) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Vous pouvez utiliser un autre mode en attendant.',
                    style: TextStyle(
                      fontSize: 13,
                      color: EnCheckColors.gris,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: EnCheckColors.terreChaude,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Compris'),
              ),
            ],
          ),
    );
  }

  /// Ferme la modale de succès puis ouvre l'historique dans le Navigator
  /// propre à Pointage. showDialog utilise le Navigator racine par défaut;
  /// pousser depuis le contexte de la modale contournait le cadre/tablette.
  void _ouvrirHistoriqueDepuisModale(
    BuildContext dialogueContext,
    Map<String, dynamic> employee,
  ) {
    final navigateurPointage = Navigator.of(this.context);
    Navigator.of(dialogueContext).pop();
    navigateurPointage.push(
      MaterialPageRoute(builder: (_) => HistoriqueScreen(employee: employee)),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // ✅ SUCCÈS FACIAL
  // ═══════════════════════════════════════════════════════════

  void _afficherSuccesFacial(Map<String, dynamic> result) {
    // 🧭 Checklist : le premier pointage est fait.
    ChecklistService.marquerPremierPointage();
    _memoriserEtatPointage(result['check_type']?.toString() ?? 'in', false);
    final estEntree = result['check_type'] == 'in';
    final emp = result['employee'] as Map<String, dynamic>?;
    final nomAffiche =
        emp != null
            ? '${emp['first_name']} ${emp['last_name']}'
            : (_faceEmployeeName ?? '');
    final prenomAnnonce =
        emp?['first_name']?.toString() ??
        (_faceEmployeeName ?? '').trim().split(RegExp(r'\s+')).first;
    unawaited(
      AnnonceVocaleService.instance.annoncerSucces(
        prenom: prenomAnnonce,
        typePointage: estEntree ? 'in' : 'out',
      ),
    );

    showDialog(
      context: context,
      barrierDismissible: false,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Row(
              children: [
                Icon(
                  estEntree ? Icons.login : Icons.logout,
                  color: EnCheckColors.succes,
                  size: 30,
                ),
                const SizedBox(width: 10),
                Text(
                  estEntree ? 'Arrivée' : 'Départ',
                  style: const TextStyle(
                    color: EnCheckColors.succes,
                    fontWeight: FontWeight.w300,
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.person,
                    size: 60,
                    color: EnCheckColors.terreChaude,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    nomAffiche,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).textTheme.bodyLarge?.color,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Pointage enregistré à $heureActuelle',
                    style: TextStyle(
                      color: Theme.of(context).textTheme.bodyMedium?.color,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: EnCheckColors.succes.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.check_circle,
                          color: EnCheckColors.succes,
                          size: 18,
                        ),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Reconnu par reconnaissance faciale',
                            style: TextStyle(
                              color: EnCheckColors.succes,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (result['is_within_zone'] != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: (result['is_within_zone'] == true
                                ? EnCheckColors.succes
                                : EnCheckColors.erreur)
                            .withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color:
                              result['is_within_zone'] == true
                                  ? EnCheckColors.succes
                                  : EnCheckColors.erreur,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            result['is_within_zone'] == true
                                ? Icons.location_on
                                : Icons.location_off,
                            color:
                                result['is_within_zone'] == true
                                    ? EnCheckColors.succes
                                    : EnCheckColors.erreur,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            result['is_within_zone'] == true
                                ? 'Dans la zone autorisée'
                                : 'Hors zone',
                            style: TextStyle(
                              color:
                                  result['is_within_zone'] == true
                                      ? EnCheckColors.succes
                                      : EnCheckColors.erreur,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (result['offline'] == true) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: EnCheckColors.terreChaude.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Row(
                        children: [
                          Icon(
                            Icons.wifi_off,
                            color: EnCheckColors.terreChaude,
                            size: 16,
                          ),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Sauvegardé hors-ligne. Sera synchronisé.',
                              style: TextStyle(
                                color: EnCheckColors.terreChaude,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              BoutonPersonneSuivante(
                actif: _personneSuivanteActive,
                onRetourAuPointage: _ouvrirPointagePourPersonneSuivante,
              ),
              if (_dernierEmployePointe != null)
                TextButton(
                  onPressed:
                      () => _ouvrirHistoriqueDepuisModale(
                        ctx,
                        _dernierEmployePointe!,
                      ),
                  child: Text(
                    'HISTORIQUE',
                    style: TextStyle(
                      color: Theme.of(context).textTheme.bodyLarge?.color,
                      letterSpacing: 2,
                    ),
                  ),
                ),
              TextButton(
                onPressed: () => _revenirAuPointageApresSucces(ctx),
                child: const Text(
                  'FERMER',
                  style: TextStyle(
                    color: EnCheckColors.terreChaude,
                    letterSpacing: 2,
                  ),
                ),
              ),
            ],
          ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 🧠 DÉCISION ENTRÉE / SORTIE — LES DIALOGUES
  // ═══════════════════════════════════════════════════════════

  /// Demande à l'employé s'il arrive ou s'il part.
  ///
  /// On n'y vient que quand le système doute vraiment — typiquement une
  /// entrée vieille de plus du seuil d'oubli (12 h par défaut, réglable dans
  /// `encheck_reglages_pointage`), donc une sortie vraisemblablement
  /// oubliée. Le type proposé est mis en avant, mais l'employé tranche.
  ///
  /// Renvoie `null` si l'employé renonce : dans ce cas RIEN n'est enregistré.
  Future<String?> _demanderTypePointage(
    String typePropose,
    String? anomalie,
    double? seuilPresenceHeures,
  ) async {
    final estEntree = typePropose == 'in';
    // Affichage du seuil : « 12 » plutôt que « 12.0 », « 12,5 » en français.
    final String? seuilTexte =
        seuilPresenceHeures == null
            ? null
            : (seuilPresenceHeures == seuilPresenceHeures.roundToDouble()
                ? seuilPresenceHeures.toInt().toString()
                : seuilPresenceHeures.toString().replaceFirst('.', ','));

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Row(
              children: [
                Icon(Icons.help_outline, color: EnCheckColors.terreChaude),
                SizedBox(width: 10),
                Text(
                  'Vous arrivez ou\nvous partez ?',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w300),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "L'application n'arrive pas à le déterminer avec certitude.",
                  style: TextStyle(color: EnCheckColors.gris, fontSize: 13),
                ),
                if (anomalie == 'sortie_oubliee') ...[
                  const SizedBox(height: 12),
                  // Le seuil vient de la base (réglage « oubli_sortie_heures ») :
                  // aucun chiffre en dur dans l'interface (fiche 2/3, cohérence).
                  Text(
                    seuilTexte == null
                        ? "Votre dernière entrée est très ancienne : une "
                            "sortie a probablement été oubliée."
                        : "Votre dernière entrée remonte à plus de "
                            "$seuilTexte heures : une sortie a probablement "
                            "été oubliée.",
                    style: const TextStyle(
                      color: EnCheckColors.terreChaude,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  estEntree
                      ? "Ce pointage sera une ARRIVÉE."
                      : "Ce pointage sera un DÉPART.",
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).textTheme.bodyLarge?.color,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text(
                  'ANNULER',
                  style: TextStyle(color: EnCheckColors.gris),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: EnCheckColors.terreChaude,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => Navigator.pop(ctx, 'out'),
                child: const Text('JE PARS'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: EnCheckColors.succes,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => Navigator.pop(ctx, 'in'),
                child: const Text("J'ARRIVE"),
              ),
            ],
          ),
    );
  }

  /// Propose à l'employé de corriger le type de son dernier pointage.
  ///
  /// La base garde trois garde-fous : le pointage doit exister, appartenir à
  /// l'employé, et dater de moins de 30 minutes. Chaque correction est
  /// enregistrée dans `attendance_corrections` et lève le drapeau
  /// `modifie_par_employe` : l'administrateur la voit dans la page Pointages.
  Future<void> _demanderCorrectionType(
    String attendanceId,
    Map<String, dynamic> employee,
    String typeActuel,
  ) async {
    final nouveauType = await showDialog<String>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Text(
              'Corriger le type',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w300),
            ),
            content: Text(
              "Enregistré en ${typeActuel == 'in' ? 'ARRIVÉE' : 'DÉPART'}. "
              "Que fallait-il enregistrer ?\n\n"
              "Votre administrateur sera prévenu de la modification.",
              style: TextStyle(color: EnCheckColors.gris, fontSize: 13),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text(
                  'ANNULER',
                  style: TextStyle(color: EnCheckColors.gris),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: EnCheckColors.terreChaude,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.pop(ctx, 'out'),
                child: const Text('DÉPART'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: EnCheckColors.succes,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.pop(ctx, 'in'),
                child: const Text('ARRIVÉE'),
              ),
            ],
          ),
    );

    if (nouveauType == null || nouveauType == typeActuel) return;

    final resultat = await SupabaseService.corrigerType(
      attendanceId: attendanceId,
      employeeId: employee['id'],
      nouveauType: nouveauType,
    );

    if (!mounted) return;

    final ok = resultat?['ok'] == true;
    showDialog(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Row(
              children: [
                Icon(
                  ok ? Icons.check_circle : Icons.error_outline,
                  color: ok ? EnCheckColors.succes : EnCheckColors.erreur,
                ),
                const SizedBox(width: 10),
                Text(
                  ok ? 'Corrigé' : 'Impossible',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w300,
                  ),
                ),
              ],
            ),
            content: Text(
              ok
                  ? "Enregistré en ${nouveauType == 'in' ? 'ARRIVÉE' : 'DÉPART'}."
                  : (resultat?['message'] as String?) ??
                      "La correction n'a pas pu être appliquée. Passez par un "
                          "administrateur.",
              style: TextStyle(color: EnCheckColors.gris, fontSize: 14),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text(
                  'OK',
                  style: TextStyle(color: EnCheckColors.terreChaude),
                ),
              ),
            ],
          ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 🖥️ BUILD
  // ═══════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    // ── Mode tablette : phase enrôlement ──
    if (_kioskMode &&
        _kioskPhase == 'enrolling' &&
        _kioskEmployeesNonEnroles.isNotEmpty &&
        !_showFaceEnrollment &&
        !_showFacePointage) {
      return _buildKioskEnrolementScreen();
    }

    // Les parcours déjà démarrés priment sur le sélecteur de mode et le
    // chargement afin que leur navigation ne soit pas masquée.
    // ── Écran reco faciale ──
    if (_showFacePointage && _employeeEnAttente != null) {
      return FacePointageScreen(
        employee: _employeeEnAttente!,
        enterpriseId: entrepriseSelectionnee!['id'],
        config: _faceConfig,
        moduleGeofencingActif: _moduleGeofencingActif,
        positionGPS: _currentPosition,
        verificationZone: _verificationZone,
        // ⏱ LATENCE (8/12) : le GPS tourne en parallèle du clic — la page
        //    attend ce futur juste avant d'enregistrer, jamais avant.
        verificationZoneFuture: _futureZone,
        kioskMode: _kioskMode,
        // ⏸ En MODE PAUSE : le visage identifie SANS enregistrer de pointage.
        identificationSeule: _intention == 'pause',
        onPointageComplete: (result) async {
          // CONTRAT D'ACCÈS (25/10/2026) : la fiche vient du profil renvoyé
          // par le scan — plus de rechargement anonyme par ID
          // (`employees_public` est fermé).
          Map<String, dynamic>? employeeComplet =
              result['employee'] as Map<String, dynamic>?;
          // 🔄 CONTRAT ÉTAPE 2 (25/10/2026) : rafraîchissement par JETON —
          // uniquement quand la session appartient bien à l'employé identifié
          // (en mode borne, le jeton peut décrire quelqu'un d'autre : on
          // n'écrase alors rien et la fiche du scan reste la référence).
          final empId = result['employee_id'] as String?;
          if (ConnectivityService.isOnline &&
              empId != null &&
              empId.isNotEmpty) {
            final rafraichi = await SupabaseService.rafraichirProfilDeSession(
              employeeIdAttendu: empId,
            );
            if (rafraichi != null) employeeComplet = rafraichi;
          }
          employeeComplet ??= _employeeEnAttente;

          setState(() {
            _showFacePointage = false;
            _dernierEmployePointe = employeeComplet;
            _modeSelectionne = null;
            _gpsVerifie = false;
            _currentPosition = null;
            _verificationZone = null;
          });

          // ⏸ MODE PAUSE : reconnu → feuille de pause (aucun pointage écrit).
          if (result['identification_seule'] == true) {
            if (employeeComplet != null) {
              await _ouvrirFeuillePause(employeeComplet);
            } else {
              _annulerFluxPause();
            }
            return;
          }

          await _compterPointagesEnAttente();
          if (mounted) _afficherSuccesFacial(result);
        },
        onCancel: () {
          setState(() {
            _showFacePointage = false;
            _employeeEnAttente = null;
            _modeSelectionne = null;
            _gpsVerifie = false;
            _currentPosition = null;
            _verificationZone = null;
          });
        },
        onFallback:
            _faceConfig['fallback_allowed'] == true &&
                    _faceConfig['pointage_mode'] != 'face_exclusive'
                ? () {
                  setState(() {
                    _showFacePointage = false;
                    _employeeEnAttente = null;
                    _modeSelectionne = 'pin';
                  });
                }
                : null,
      );
    }

    // ── Écran enrôlement ──
    if (_showFaceEnrollment && _employeeEnAttente != null) {
      return FaceEnrollmentScreen(
        employee: _employeeEnAttente!,
        enterpriseId: entrepriseSelectionnee!['id'],
        adminApprovalRequired:
            _faceConfig['admin_approval_required'] as bool? ?? true,
        onEnrollmentComplete: () async {
          if (_kioskMode) {
            _onEnrolementKioskComplete();
          } else {
            await _sauvegarderEmployeLocal(
              _employeeEnAttente!,
              approved:
                  !(_faceConfig['admin_approval_required'] as bool? ?? true),
            );
            setState(() {
              _showFaceEnrollment = false;
              _employeeEnAttente = null;
              _modeSelectionne = null;
            });
          }
        },
        onCancel: () {
          setState(() {
            _showFaceEnrollment = false;
            _employeeEnAttente = null;
            _modeSelectionne = null;
          });
        },
        onReturnHome:
            _kioskMode
                ? () {
                  _retourAccueilDepuisEnrolementKiosk();
                }
                : null,
      );
    }

    if (!_preparationModeAccueilTerminee || chargementEntreprises) {
      final themeService = Provider.of<ThemeService>(context);
      final palette = AccueilPalette.pour(
        MotifService.actif.value,
        themeService.isDarkMode,
      );
      return Scaffold(
        backgroundColor: palette.fond,
        body: Center(child: CircularProgressIndicator(color: palette.primaire)),
      );
    }

    if (_modeAccueilChoisi == null && _modesAccueilDisponibles.length > 1) {
      final themeService = Provider.of<ThemeService>(context);
      final palette = AccueilPalette.pour(
        MotifService.actif.value,
        themeService.isDarkMode,
      );
      return SelectionModePointage(
        modes: _modesAccueilDisponibles,
        dernierMode: _dernierModeAccueil,
        palette: palette,
        onSelection: _choisirModeAccueil,
        onAccueil: _confirmerRetourIdentificationEntreprise,
        personneSuivanteActive: _personneSuivanteActive,
        onTogglePersonneSuivante: (v) async {
          setState(() => _personneSuivanteActive = v);
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setBool('personne_suivante_active', v);
          } catch (_) {}
        },
      );
    }

    // ── Scanner QR simple ──
    if (_showScanner) {
      return QRScannerWidget(
        onScanned: _onQRScanned,
        onClose:
            () => setState(() {
              _showScanner = false;
              _modeSelectionne = null;
              if (_intention == 'pause') _intention = 'pointage';
            }),
        onPinFallback: _intention == 'pause' ? null : _ouvrirPinDepuisQR,
      );
    }

    // ── Scanner QR + Photo ──
    if (_showPhotoScanner) {
      return QRPhotoScannerWidget(
        onCompleted: _onQRPhotoCompleted,
        onClose:
            () => setState(() {
              _showPhotoScanner = false;
              _modeSelectionne = null;
              if (_intention == 'pause') _intention = 'pointage';
            }),
        onPinFallback: _intention == 'pause' ? null : _ouvrirPinDepuisQR,
      );
    }

    // ── PIN + Photo (Mobile) ──
    if (_showPinPhoto && _pendingEmployee != null) {
      return PinPhotoWidget(
        employeeName: _pendingEmployee!['first_name'] ?? '',
        onPhotoTaken: (photoBytes) => _onPinPhotoTaken(photoBytes),
        onCancel: () {
          setState(() {
            _showPinPhoto = false;
            _pendingEmployee = null;
            _modeSelectionne = null;
          });
        },
      );
    }

    // ── Web Camera (Web uniquement) ──
    if (_showWebCamera && _pendingEmployeeWebCamera != null && kIsWeb) {
      return WebCameraWidget(
        employeeName:
            '${_pendingEmployeeWebCamera!['first_name']} ${_pendingEmployeeWebCamera!['last_name']}',
        raison: _webCameraRaison,
        onPhotoTaken: (photoBytes) async {
          final employee = _pendingEmployeeWebCamera!;
          final estHorsLigne = !ConnectivityService.isOnline;

          setState(() {
            _showWebCamera = false;
            _pendingEmployeeWebCamera = null;
          });

          // Déterminer la méthode selon la raison
          String method;
          switch (_webCameraRaison) {
            case 'qr':
              method = 'qr_photo';
              break;
            case 'pin':
            default:
              method = 'pin_photo';
              break;
          }

          await _traiterPointage(employee, method, estHorsLigne, photoBytes);

          setState(() {
            numeroMatricule = '';
            codePin = '';
            afficherPin = false;
            _modeSelectionne = null;
            _gpsVerifie = false;
            _currentPosition = null;
            _verificationZone = null;
          });
        },
        onCancel: () {
          setState(() {
            _showWebCamera = false;
            _pendingEmployeeWebCamera = null;
            _modeSelectionne = null;
          });
        },
      );
    }

    final themeService = Provider.of<ThemeService>(context);

    return ValueListenableBuilder<MotifCulturel>(
      valueListenable: MotifService.actif,
      builder: (context, motif, _) {
        final palette = AccueilPalette.pour(motif, themeService.isDarkMode);
        // L'icône tablette reste TOUJOURS visible en mode borne : elle
        // devient verte quand tout est bon (état 'ok'), et change de
        // couleur selon l'état (alerte de bail, à activer, refusée…).
        final borneVisible = _moduleRecoFacialeActif || _kioskMode;
        final afficherActionEnrolement =
            ModePointagePolicy.afficherActionEnrolement(
              borneActive: _kioskMode,
              modeChoisi: _modeAccueilChoisi,
            );

        return Scaffold(
          backgroundColor: palette.fond,
          // Clavier physique (PWA) : chiffres, retour, entrée et Échap.
          body: Focus(
            autofocus: true,
            onKeyEvent: _gererClavierPhysique,
            child: SafeArea(
              top: true,
              bottom: false,
              child:
                  chargementEntreprises
                      ? Center(
                        child: CircularProgressIndicator(
                          color: palette.primaire,
                        ),
                      )
                      : SansEtirement(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            AccueilMaquette(
                              entete: _buildScenePointage(
                                themeService,
                                palette,
                              ),
                              salutation: _buildSalutation(palette),
                              cartesAction: _buildCartesAction(palette),
                              aujourdhui: _buildBarreAujourdhui(palette),
                              // Le bandeau d'état de la borne a été remplacé par
                              // l'icône de notification de la borne (voir plus bas) :
                              // même information, un seul point d'entrée.
                              alerteBorne: null,
                              actionBorne:
                                  afficherActionEnrolement
                                      ? _buildBoutonEnrolerNouvelEmploye()
                                      : null,
                              navigation: _buildBarreNavigation(palette),
                            ),
                            if (_annoncesAccueil.isNotEmpty)
                              Positioned(
                                top: 20,
                                right: 16,
                                child: BoutonAnnoncesAccueil(
                                  nombre: _annoncesAccueil.length,
                                  palette: palette,
                                  onPressed: () => _ouvrirAnnonces(palette),
                                ),
                              ),
                            if (borneVisible)
                              Positioned(
                                top: 76,
                                right: 16,
                                child: BoutonBorneAccueil(
                                  // L'alerte de bail passe avant l'état de la
                                  // borne : une expiration proche doit se voir.
                                  etat:
                                      _bailAlerte == 'expire'
                                          ? 'bailExpire'
                                          : _bailAlerte == 'expirant'
                                          ? 'bailBientot'
                                          : (_bornePrete ? 'ok' : _etatBorne),
                                  message:
                                      _bailAlerte == 'expire'
                                          ? _messageEtatBorne('bailExpire')
                                          : _bailAlerte == 'expirant'
                                          ? _messageEtatBorne('bailBientot')
                                          : _messageEtatBorne(
                                            _bornePrete ? 'ok' : _etatBorne,
                                          ),
                                  palette: palette,
                                  onPressed: () => _afficherDialogBorne(),
                                ),
                              ),
                            Positioned(
                              top: 27,
                              right: 72,
                              child: _boutonLune(themeService),
                            ),
                          ],
                        ),
                      ),
            ),
          ),
        );
      },
    );
  }

  /// ⭐ PTG-01.6 : mémorise l'ÉVÉNEMENT réellement enregistré (heure, type,
  /// en attente d'envoi si hors-ligne) — jamais un nom sur la borne partagée.
  void _memoriserEtatPointage(String type, bool enAttente) {
    final jour = HeurePointage.jourDePointage({
      'check_time': DateTime.now().toIso8601String(),
    });
    if (!mounted) return;
    setState(() {
      _dernierPointageHeure = heureActuelle;
      _dernierPointageType = type;
      _dernierPointageEnAttente = enAttente;
      _dernierPointageJour = jour;
    });
  }

  /// Texte d'état de la journée — carte « Aujourd'hui » ET bandeau téléphone.
  /// Mêmes données réelles des deux côtés : aucune donnée inventée, jamais
  /// « aucun pointage » quand la vérité est « on ne sait pas ».
  String _texteStatutJour() {
    if (_pausesOuvertes.isNotEmpty) {
      final p = _pausesOuvertes.first;
      final nom = (p['nom'] ?? 'Employe').toString();
      final depuis =
          p['debut'] == null
              ? ''
              : PauseService.heureCourteDe(p['debut'] as String);
      return '$nom - en pause depuis $depuis';
    }
    final jourNow = HeurePointage.jourDePointage({
      'check_time': DateTime.now().toIso8601String(),
    });
    if (_dernierPointageHeure != null && _dernierPointageJour == jourNow) {
      if (_dernierPointageEnAttente) return 'Pointage en attente d\'envoi';
      final mot = _dernierPointageType == 'in' ? 'Arrivée' : 'Départ';
      return 'Dernier pointage : $_dernierPointageHeure — $mot';
    }
    return 'Prêt pour les pointages';
  }

  Color _couleurStatutJour() {
    if (_pausesOuvertes.isNotEmpty) return EnCheckColors.alerte;
    if (_dernierPointageHeure != null && _dernierPointageEnAttente) {
      return EnCheckColors.terreChaude;
    }
    // « Prêt pour les pointages » et le dernier pointage : point vert
    // (maquette validée).
    return EnCheckColors.succes;
  }

  /// Bandeau compact « Aujourd'hui » : le détail complet s'ouvre derrière
  /// le bouton nommé « Voir ma journée » (mêmes données réelles).
  /// ⭐ MAQUETTE FINALE 5/11 : carte « AUJOURD'HUI » plate (filet fin,
  /// sans ombre), statut neutre, lien souligné « Voir ma journée ».
  Widget _buildBarreAujourdhui(AccueilPalette palette) {
    final statut = _texteStatutJour();
    return Semantics(
      button: true,
      label: 'Voir ma journée',
      child: GestureDetector(
        onTap: _ouvrirFeuilleJournee,
        // ⏱ Diagnostic caché (lot 1 vitesse) : appui long = les mesures
        //    p50/p95 réelles du retour à l'accueil. Aucun changement
        //    visuel : le geste est invisible, son contenu est technique.
        onLongPress: _afficherDiagnosticPerf,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 19),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.filet, width: 1),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      "AUJOURD'HUI",
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 12,
                        height: 15 / 12,
                        fontWeight: FontWeight.w400,
                        color: palette.texteTertiaire,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 9,
                          color: _couleurStatutJour(),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              statut,
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 18,
                                height: 22 / 18,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -0.15,
                                color: palette.texteFort,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(
                          'Voir ma journée',
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 15,
                            height: 19 / 15,
                            fontWeight: FontWeight.w400,
                            decoration: TextDecoration.underline,
                            decorationColor: palette.lien,
                            decorationThickness: 1,
                            color: palette.lien,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right,
                          size: 17,
                          color: palette.lien,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              MotifUiIcon(
                key: const Key('accueil-motif-ui-jour'),
                motif: MotifService.actif.value,
                fond: palette.surface,
                bordure: palette.filet,
                taille: 34,
              ),
            ],
          ),
        ),
      ),
    );
  }
  // ═══════════════════════════════════════════════════════════════════════
  //  ⭐ LOT 2 — « MES PAUSES » ET « À VÉRIFIER » (§2.6/§7.1, texte §3.9)
  // ═══════════════════════════════════════════════════════════════════════

  /// Charge les pauses de la personne identifiée (jeton de session — jamais
  /// un identifiant passé par l'écran) pour la feuille « Ma journée » :
  ///  • `pauses` = celles d'AUJOURD'HUI (la feuille parle de la journée) ;
  ///  • `a_verifier` = les anomalies de la période (30 jours), en textes
  ///    FIGÉS : « Pause longue (2:05) le 5/11 — à vérifier » et
  ///    « Journée du 4/11 non terminée — à vérifier ».
  /// `etat` : 'ok' | 'vide' | 'sans_session' | 'session_expiree' |
  /// 'indisponible' — jamais d'erreur brute à l'écran, jamais d'affirmation
  /// quand on ne sait pas.
  Future<Map<String, dynamic>> _chargerMesPausesAffichees() async {
    final sortie = <String, dynamic>{
      'etat': 'vide',
      'pauses': <Map<String, dynamic>>[],
      'a_verifier': <String>[],
    };
    final jeton = TrustedPunchService.jeton;
    if (jeton == null || jeton.isEmpty) {
      sortie['etat'] = 'sans_session';
      return sortie;
    }
    final res = await PauseService.mesPauses(jeton: jeton);
    if (res['ok'] != true) {
      sortie['etat'] =
          res['erreur'] == 'session' ? 'session_expiree' : 'indisponible';
      return sortie;
    }
    final rows =
        (res['pauses'] as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
    rows.sort(
      (a, b) => (a['debut']?.toString() ?? '').compareTo(
        b['debut']?.toString() ?? '',
      ),
    );
    final jourNow = _jourCourant();
    // ⭐ Règle partagée « mes pauses » (adoptée côté web le 23/11) : une
    //    pause ÉCARTÉE par l'administration n'existe plus pour l'employé —
    //    elle n'apparaît dans aucune de ses listes. Aligné des deux côtés.
    final visibles = rows.where((r) => r['statut'] != 'ecartee').toList();
    sortie['pauses'] = visibles.where((r) => _jourDe(r) == jourNow).toList();
    sortie['a_verifier'] = _lignesAVerifier(visibles, jourNow);
    sortie['etat'] = visibles.isEmpty ? 'vide' : 'ok';
    return sortie;
  }

  String _jourCourant() => HeurePointage.jourDePointage({
    'check_time': PauseService.instantDeConfiance().toIso8601String(),
  });

  String? _jourDe(Map<String, dynamic> row) {
    final j = row['jour']?.toString();
    return j == null || j.isEmpty ? null : j.substring(0, 10);
  }

  /// Les lignes « à vérifier » (§2.6) — textes FIGÉS §3.9 produits par
  /// `PauseService.lignesAVerifier` (source unique), affichage NON
  /// BLOQUANT : l'app signale, elle ne répare rien.
  List<String> _lignesAVerifier(
    List<Map<String, dynamic>> rows,
    String jourNow,
  ) {
    return PauseService.lignesAVerifier(rows, jourNow);
  }

  /// Les sections « MES PAUSES » et « À VÉRIFIER » de la feuille « Ma
  /// journée » — lecture seule (§7.1).
  List<Widget> _construireMesPausesEtAVerifier(Map<String, dynamic> mesPauses) {
    final etat = mesPauses['etat'] as String;
    final pauses = (mesPauses['pauses'] as List).cast<Map<String, dynamic>>();
    final aVerifier = (mesPauses['a_verifier'] as List).cast<String>();
    final themeService = Provider.of<ThemeService>(context, listen: false);
    final palette = AccueilPalette.pour(
      MotifService.actif.value,
      themeService.isDarkMode,
    );

    final lignesPauses = <Widget>[];
    String? message;
    String? resume;
    if (etat == 'sans_session') {
      message = 'Identifiez-vous pour voir vos pauses.';
    } else if (etat == 'session_expiree') {
      message = 'Session expirée — réidentifiez-vous pour voir vos pauses.';
    } else if (etat == 'indisponible') {
      message = 'Vos pauses sont indisponibles pour le moment.';
    } else if (pauses.isEmpty) {
      message = 'Aucune pause enregistrée aujourd\'hui.';
    } else {
      // Résumé réel : nombre de lignes et somme des durées connues.
      var totalMinutes = 0;
      for (final r in pauses) {
        final d = (r['duree_minutes'] as num?)?.toInt();
        if (d != null) totalMinutes += d;
      }
      final pluriel = pauses.length > 1 ? 's' : '';
      final total = PauseService.dureeHM(totalMinutes);
      resume = '${pauses.length} pause$pluriel · $total';

      for (final r in pauses) {
        final debut =
            r['debut'] == null
                ? '—'
                : PauseService.heureCourteDe(r['debut'].toString());
        final ouverte = r['ouverte'] == true;
        final fin =
            ouverte
                ? '… en cours'
                : (r['fin'] == null
                    ? '—'
                    : PauseService.heureCourteDe(r['fin'].toString()));
        final duree = (r['duree_minutes'] as num?)?.toInt();
        final dureeTxt = duree == null ? '' : PauseService.dureeHM(duree);
        lignesPauses.add(
          MesPausesLigne(
            palette: palette,
            debut: debut,
            fin: fin,
            enCours: ouverte,
            dureeTxt: dureeTxt,
            avecDate: false,
            avecFilet: lignesPauses.isNotEmpty,
          ),
        );
      }
    }

    return [
      MesPausesListe(
        lignes: lignesPauses,
        resume: resume,
        message: message,
        avecDate: false,
      ),
      if (aVerifier.isNotEmpty) ...[
        const SizedBox(height: 12),
        const MesPausesAlertesEnTete(),
        const SizedBox(height: 6),
        for (final ligne in aVerifier) MesPausesAlerte(texte: ligne),
      ],
    ];
  }

  /// « Voir ma journée » : la carte complète (statut, noms, pause,
  /// synchronisation) — les mêmes informations qu'avant, en entier.
  Future<void> _ouvrirFeuilleJournee() async {
    // ⭐ LOT 2 : « mes pauses » (lecture scopée par le jeton, §7.1) et la
    //    liste « à vérifier » (§2.6) — lecture seule, jamais bloquante.
    final mesPauses = await _chargerMesPausesAffichees();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        return Container(
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: const EdgeInsets.fromLTRB(22, 12, 22, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Ma journée',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color:
                            Theme.of(context).textTheme.titleLarge?.color ??
                            EnCheckColors.brunProfond,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    icon: const Icon(Icons.close, color: EnCheckColors.gris),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _buildCarteStatutJour(),
              const SizedBox(height: 12),
              ..._construireMesPausesEtAVerifier(mesPauses),
              const SizedBox(height: 10),
              // ⭐ PTG-01.6 : on n'affirme jamais « aucun pointage » à la
              // place d'une vérité : la journée personnelle se consulte
              // dans l'Historique, après identification.
              Text(
                'Votre journée personnelle se consulte dans l\'Historique, '
                'après identification.',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).textTheme.bodyMedium?.color,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // 📱 ÉCRAN ENRÔLEMENT TABLETTE
  // ═══════════════════════════════════════════════════════════

  Widget _buildKioskEnrolementScreen() {
    final total = _kioskEmployeesNonEnroles.length;
    final employee =
        _kioskEnrolementIndex < total
            ? _kioskEmployeesNonEnroles[_kioskEnrolementIndex]
            : null;

    return EcranEnrolementBorne(
      nomEmploye:
          employee == null
              ? ''
              : '${employee['first_name']} ${employee['last_name']}'.trim(),
      matricule: employee?['matricule']?.toString() ?? '',
      index: _kioskEnrolementIndex,
      total: total,
      onRetourAccueil: () {
        _retourAccueilDepuisEnrolementKiosk();
      },
      onCommencer: _lancerEnrolementKioskSuivant,
      onPasser:
          _kioskEnrolementIndex > 0
              ? () => setState(() => _kioskPhase = 'pointage')
              : null,
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 🎯 ZONE DE POINTAGE
  // ═══════════════════════════════════════════════════════════

  Widget _buildZonePointage() {
    if (!_moduleRecoFacialeActif) return _buildModeClassique();

    if (_modeSelectionne == 'pin') return _buildModePIN();
    if (_modeSelectionne == 'qr') return _buildModeQR();

    // Contrat Admin (25/10) : null = configuration indisponible — jamais
    // converti silencieusement en 'free'.
    final pointageMode = _faceConfig['pointage_mode'] as String?;

    if (pointageMode == 'face_exclusive') {
      return _buildBoutonFaceScan(onTap: _onBoutonFaceClique);
    }

    if (pointageMode == 'face_required') {
      return Column(
        children: [_buildBoutonFaceScan(onTap: _onBoutonFaceClique)],
      );
    }

    return _buildEcranSelectionMode();
  }

  Widget _buildEcranSelectionMode() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'CHOISISSEZ VOTRE MODE DE POINTAGE',
          textAlign: TextAlign.center,
          style: EnCheckTextStyles.titreSecondaire.copyWith(
            letterSpacing: 1.5,
            fontSize: 11,
          ),
        ),
        const SizedBox(height: 20),
        _buildBoutonFaceScan(onTap: _onBoutonFaceClique),
        if (_faceConfig['fallback_allowed'] == true) ...[
          const SizedBox(height: 16),
          _buildBoutonModeSecondaire(
            label: 'CODE PIN',
            icon: Icons.pin_outlined,
            onTap: () => setState(() => _modeSelectionne = 'pin'),
          ),
        ],
        if (_moduleQRActif && _faceConfig['fallback_allowed'] == true) ...[
          const SizedBox(height: 12),
          _buildBoutonModeSecondaire(
            label: 'SCANNER QR',
            icon: Icons.qr_code_scanner,
            onTap: () => setState(() => _modeSelectionne = 'qr'),
          ),
        ],
        if (ModePointagePolicy.afficherActionEnrolement(
          borneActive: _kioskMode,
          modeChoisi: _modeAccueilChoisi,
        )) ...[
          const SizedBox(height: 20),
          _buildBoutonEnrolerNouvelEmploye(),
        ],
      ],
    );
  }

  Widget _buildModeClassique() {
    if (_moduleQRActif && _modulePhotoActif) return _buildModeQRPhoto();
    if (_moduleQRActif) return _buildModeQRSimple();
    if (_modulePhotoActif) return _buildModePINPhoto();
    return _buildModePINSimple();
  }

  Future<void> _ouvrirFileEnrolementBorne() async {
    if (_enrolementBorneEnCours) return;
    setState(() => _enrolementBorneEnCours = true);
    try {
      await _detecterEmployesNonEnroles();
      if (!mounted) return;
      if (_kioskEmployeesNonEnroles.isEmpty) {
        // CONTRAT ÉTAPE 3 : message honnête selon l'état du cache borne.
        if (!await BorneService.cacheValide()) {
          _afficherErreur(
            'Personnel de la borne non disponible sur cette tablette.\n'
            'Synchronisez la borne (bouton « 🖥 Borne ») — une autorisation '
            'de borne est fournie par le superadmin.\n'
            'En attendant : un employé peut s\'enrôler en s\'identifiant '
            'avec son matricule et son PIN.',
          );
        } else {
          _afficherErreur(
            'Tous les employés actifs de cette borne sont déjà enrôlés.',
          );
        }
        return;
      }
      setState(() {
        _kioskPhase = 'enrolling';
        _kioskEnrolementIndex = 0;
      });
    } catch (error) {
      if (mounted) {
        _afficherErreur('Impossible de charger la liste des employés : $error');
      }
    } finally {
      if (mounted) setState(() => _enrolementBorneEnCours = false);
    }
  }

  Widget _buildBoutonEnrolerNouvelEmploye() {
    final themeService = Provider.of<ThemeService>(context, listen: false);
    final palette = AccueilPalette.pour(
      MotifService.actif.value,
      themeService.isDarkMode,
    );

    return SizedBox(
      width: double.infinity,
      height: 58,
      child: ElevatedButton.icon(
        key: const Key('bouton-enroler-nouvel-employe'),
        onPressed: _enrolementBorneEnCours ? null : _ouvrirFileEnrolementBorne,
        icon:
            _enrolementBorneEnCours
                ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
                : const Icon(Icons.person_add_alt_1_outlined),
        label: const Text(
          'Enrôler un nouvel employé',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: palette.primaire,
          foregroundColor: palette.surPrimaire,
          disabledBackgroundColor: palette.primaire.withOpacity(.65),
          disabledForegroundColor: palette.surPrimaire,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // ⏳ ALERTE D'EXPIRATION DU BAIL DE BORNE
  // ═══════════════════════════════════════════════════════════

  /// Heure courte HH:MM en heure locale (les dates serveur sont en UTC).
  static String _heureCourte(DateTime date) {
    final l = date.toLocal();
    final h = l.hour.toString().padLeft(2, '0');
    final m = l.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// État d'alerte du bail : null (pas d'alerte), 'expirant' (< 2 h),
  /// 'expire'. Un bail absent n'alerte pas : c'est l'état 'aActiver' qui parle.
  static String? _calculerAlerteBail(DateTime? expire) {
    if (expire == null) return null;
    final reste = expire.difference(DateTime.now().toUtc());
    if (reste.isNegative) return 'expire';
    if (reste < const Duration(hours: 2)) return 'expirant';
    return null;
  }

  /// Rafraîchit l'alerte de bail (au démarrage, une fois par minute, et après
  /// chaque action de renouvellement). Ne redessine que si l'état change.
  Future<void> _chargerEtatBail() async {
    final expire = await BorneService.getBailExpireLe();
    if (!mounted) return;
    final alerte = _calculerAlerteBail(expire);
    if (alerte != _bailAlerte || expire != _bailExpireLe) {
      setState(() {
        _bailExpireLe = expire;
        _bailAlerte = alerte;
      });
    }
  }

  /// Renouvellement assisté du bail : le secret du coffre sécurisé est
  /// réutilisé ; si le serveur refuse ou si le secret manque, on guide vers
  /// la saisie de l'identifiant et du secret fournis par le superadmin
  /// (`ouvrirFormulaire`).
  Future<void> _renouvelerBailAssiste(
    BuildContext ctx,
    void Function(VoidCallback) setDialogState, {
    required VoidCallback ouvrirFormulaire,
  }) async {
    final resultat = await BorneService.renouvelerBail();
    await _chargerEtatBail();
    if (resultat['ok'] == true) {
      final expire =
          resultat['expire_le'] == null
              ? null
              : DateTime.tryParse(resultat['expire_le'].toString());
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(
            content: Text(
              expire == null
                  ? 'Bail renouvelé.'
                  : 'Bail renouvelé jusqu\'à ${_heureCourte(expire)}.',
            ),
            backgroundColor: EnCheckColors.succes,
          ),
        );
      }
      setDialogState(() {});
      return;
    }
    if (ctx.mounted) {
      ScaffoldMessenger.of(ctx).showSnackBar(
        SnackBar(
          content: Text(
            resultat['erreur'] ??
                'Renouvellement impossible — réessayez ou contactez le superadmin.',
          ),
          backgroundColor: EnCheckColors.erreur,
        ),
      );
    }
    // Renouvellement assisté : le formulaire de saisie (identifiant + secret
    // fournis par le superadmin) s'ouvre pour guider la suite.
    setDialogState(ouvrirFormulaire);
  }

  /// Le texte de notification de la borne pour un état donné. Ce sont les
  /// textes de l'ancien bandeau, inchangés (textes figés) : l'icône de
  /// notification de l'accueil et le dialogue de gestion les affichent tous
  /// les deux pour que l'utilisateur comprenne l'état de la borne.
  static String _messageEtatBorne(String etat) {
    switch (etat) {
      case 'ok':
        return "Borne autorisée — personnel synchronisé. Touchez pour gérer.";
      case 'refusee':
        return "Borne non autorisée (le serveur a refusé l'accès) — touchez pour gérer.";
      case 'aActiver':
        return "Borne à activer — touchez pour saisir l'identifiant "
            "et le secret fournis par le superadmin.";
      case 'bailBientot':
        return "Bail de la borne à renouveler bientôt — touchez pour gérer.";
      case 'bailExpire':
        return "Bail de la borne expiré — touchez pour renouveler.";
      default:
        return "État de la borne non vérifié (vérification impossible "
            "pour l'instant) — touchez pour gérer.";
    }
  }

  /// L'état courant de la borne, dans la même table que l'ancien bandeau.
  String get _etatBorneCourant => _bornePrete ? 'ok' : _etatBorne;

  /// 🖥️ Dialogue de provisionnement de la borne (contrat étape 3).
  /// Le secret `bs1_` est présenté une seule fois par le superadmin :
  /// il est conservé dans le coffre sécurisé de l'OS, jamais dans les
  /// préférences ordinaires ni les logs.
  Future<void> _afficherDialogBorne() async {
    final deviceCtrl = TextEditingController();
    final secretCtrl = TextEditingController();
    final dejaPrete = await BorneService.aUnBailValide();
    // Mesures de version : la version compilée, la version publiée et
    // l'éventuelle nouvelle publication (bundle servi différent de celui
    // que fait tourner cette tablette = cache PWA périmé).
    final nouvelleVersion =
        await VersionBorneService.nouvelleVersionDisponible();
    final versionServie = await VersionBorneService.lireVersionServie();
    // État du bail, frais pour cette ouverture : l'alerte d'expiration et le
    // renouvellement assisté s'appuient dessus.
    await _chargerEtatBail();
    // Renouvellement assisté : si le renouvellement automatique échoue,
    // le formulaire de saisie (identifiant + secret du superadmin) s'ouvre.
    var activationForcee = false;

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder:
          (ctx) => StatefulBuilder(
            builder: (ctx, setDialogState) {
              final sombre = Theme.of(ctx).brightness == Brightness.dark;
              final etat = _etatBorneCourant;
              Color couleurEtat;
              Color couleurFond;
              if (etat == 'ok') {
                couleurEtat =
                    sombre ? Colors.green.shade300 : Colors.green.shade700;
                couleurFond = Colors.green.withOpacity(sombre ? 0.18 : 0.08);
              } else if (etat == 'refusee') {
                couleurEtat =
                    sombre ? const Color(0xFFE57373) : EnCheckColors.erreur;
                couleurFond = EnCheckColors.erreur.withOpacity(
                  sombre ? 0.22 : 0.08,
                );
              } else if (etat == 'aActiver') {
                couleurEtat =
                    sombre ? Colors.indigo.shade200 : Colors.indigo.shade400;
                couleurFond = Colors.indigo.withOpacity(sombre ? 0.25 : 0.08);
              } else {
                couleurEtat = EnCheckColors.terreChaude;
                couleurFond = EnCheckColors.terreChaude.withOpacity(
                  sombre ? 0.22 : 0.1,
                );
              }
              return AlertDialog(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
                title: Row(
                  children: [
                    Icon(
                      etat == 'ok' ? Icons.laptop_mac : Icons.laptop,
                      color: couleurEtat,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      dejaPrete ? "Borne autorisée" : "Autoriser cette borne",
                      style: const TextStyle(fontSize: 17),
                    ),
                  ],
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // La notification de la borne, en tête du dialogue : l'état
                    // est lu d'un coup d'œil avant d'agir (mêmes textes figés que
                    // l'ancien bandeau).
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 12,
                      ),
                      decoration: BoxDecoration(
                        color: couleurFond,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: couleurEtat.withOpacity(0.4)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            etat == 'ok' ? Icons.laptop_mac : Icons.laptop,
                            size: 18,
                            color: couleurEtat,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _messageEtatBorne(etat),
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.35,
                                color: couleurEtat,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    // ⏳ Alerte d'expiration du bail : le renouvellement assisté
                    //    est proposé avant toute interruption.
                    if (_bailAlerte != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          vertical: 10,
                          horizontal: 12,
                        ),
                        decoration: BoxDecoration(
                          color: (_bailAlerte == 'expire'
                                  ? EnCheckColors.erreur
                                  : EnCheckColors.terreChaude)
                              .withOpacity(sombre ? 0.22 : 0.1),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: (_bailAlerte == 'expire'
                                    ? EnCheckColors.erreur
                                    : EnCheckColors.terreChaude)
                                .withOpacity(0.4),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _bailAlerte == 'expire'
                                  ? 'Le bail de cette borne est expiré. '
                                      'Renouvelez-le pour rétablir la '
                                      'synchronisation du personnel.'
                                  : 'Le bail de cette borne expire à '
                                      '${_heureCourte(_bailExpireLe!)}. '
                                      'Renouvelez-le pour éviter '
                                      'l\'interruption.',
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.35,
                                fontWeight: FontWeight.w600,
                                color:
                                    _bailAlerte == 'expire'
                                        ? EnCheckColors.erreur
                                        : EnCheckColors.terreChaude,
                              ),
                            ),
                            const SizedBox(height: 8),
                            ElevatedButton.icon(
                              onPressed:
                                  () => _renouvelerBailAssiste(
                                    ctx,
                                    setDialogState,
                                    ouvrirFormulaire:
                                        () => activationForcee = true,
                                  ),
                              icon: const Icon(Icons.autorenew, size: 16),
                              label: const Text('Renouveler maintenant'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: EnCheckColors.terreChaude,
                                foregroundColor: EnCheckColors.blanc,
                                visualDensity: VisualDensity.compact,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (dejaPrete && !activationForcee) ...[
                      const Text(
                        "Un bail de borne est actif sur cette tablette. "
                        "Le personnel se synchronise depuis le serveur.",
                        style: TextStyle(fontSize: 13, height: 1.5),
                      ),
                      const SizedBox(height: 10),
                      // 👀 Supervision : l'état des bornes de l'entreprise, lu
                      //    depuis le serveur (jamais de secret ni de jeton).
                      OutlinedButton.icon(
                        onPressed: () => afficherSupervisionBornes(ctx),
                        icon: const Icon(Icons.router_outlined, size: 16),
                        label: const Text('Supervision des bornes'),
                      ),
                    ] else ...[
                      const Text(
                        "Saisissez l'identifiant de l'appareil et le secret "
                        "communiqués par le superadmin (présenté une seule fois).",
                        style: TextStyle(fontSize: 13, height: 1.5),
                      ),
                      const SizedBox(height: 14),
                      TextField(
                        controller: deviceCtrl,
                        decoration: const InputDecoration(
                          labelText: "Identifiant de l'appareil",
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: secretCtrl,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: "Secret de la borne (bs1_...)",
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    // Version de l'application : visible dans la modale. Si une
                    // nouvelle publication est détectée, un rappel propose
                    // d'actualiser (le vidage du cache PWA est automatique).
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        vertical: 10,
                        horizontal: 12,
                      ),
                      decoration: BoxDecoration(
                        color: (nouvelleVersion ? Colors.indigo : Colors.grey)
                            .withOpacity(sombre ? 0.18 : 0.06),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: (nouvelleVersion ? Colors.indigo : Colors.grey)
                              .withOpacity(0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            versionServie['version'] != null
                                ? 'Version publiée : ${versionServie['version']}'
                                    '${versionServie['maj'] != null ? ' — ${versionServie['maj']}' : ''}'
                                : 'Version en cours : ${VersionBorneService.versionBuild}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              height: 1.35,
                            ),
                          ),
                          if (nouvelleVersion) ...[
                            const SizedBox(height: 8),
                            InkWell(
                              onTap:
                                  () =>
                                      VersionBorneService.actualiserApplication(),
                              child: const Row(
                                children: [
                                  Icon(
                                    Icons.refresh,
                                    size: 16,
                                    color: Colors.indigo,
                                  ),
                                  SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      'Nouvelle version disponible — touchez pour actualiser.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        height: 1.35,
                                        color: Colors.indigo,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => afficherDiagnosticBorne(ctx),
                    child: const Text('Diagnostic'),
                  ),
                  if (dejaPrete && !activationForcee) ...[
                    TextButton(
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        await BorneService.seDeconnecter();
                        await _chargerEtatBail();
                        if (mounted) {
                          setState(() => _bornePrete = false);
                          _afficherErreur(
                            "Borne retirée de cette tablette. Le cache local a été purgé.",
                          );
                        }
                      },
                      child: const Text("Retirer la borne"),
                    ),
                    TextButton(
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        await _chargerTousEmbeddingsEntreprise();
                        await _detecterEmployesNonEnroles();
                      },
                      child: const Text("Synchroniser"),
                    ),
                  ] else ...[
                    TextButton(
                      onPressed: () {
                        // Renouvellement assisté : si un bail existe encore,
                        // « Annuler » revient à la vue de gestion au lieu de
                        // fermer la modale.
                        if (dejaPrete) {
                          setDialogState(() => activationForcee = false);
                        } else {
                          Navigator.of(ctx).pop();
                        }
                      },
                      child: const Text("Annuler"),
                    ),
                    ElevatedButton(
                      onPressed: () async {
                        final resultat = await BorneService.authentifier(
                          deviceId: deviceCtrl.text,
                          secret: secretCtrl.text,
                        );
                        if (resultat['ok'] == true) {
                          if (ctx.mounted) Navigator.of(ctx).pop();
                          // 🖥️ La tablette devient une borne : bascule immédiate en
                          //    mode kiosque, sans attendre un rechargement de config.
                          if (mounted) {
                            setState(() {
                              _kioskMode = true;
                              _bornePrete = true;
                            });
                          }
                          await _chargerEtatBail();
                          // La borne est activée : premier rapport d'état immédiat
                          // (la supervision la voit tout de suite).
                          RapportBorneService.envoyerMaintenant();
                          await _chargerTousEmbeddingsEntreprise();
                          await _detecterEmployesNonEnroles();
                        } else {
                          setDialogState(() {});
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  resultat['erreur'] ??
                                      "Borne refusée — identifiants invalides.",
                                ),
                                backgroundColor: Colors.red.shade700,
                              ),
                            );
                          }
                        }
                      },
                      child: const Text("Activer la borne"),
                    ),
                  ],
                ],
              );
            },
          ),
    );
    deviceCtrl.dispose();
    secretCtrl.dispose();
  }

  // ═══════════════════════════════════════════════════════════
  // 🤖 BOUTON FACE SCAN
  // ═══════════════════════════════════════════════════════════

  Widget _buildBoutonFaceScan({required VoidCallback onTap}) {
    String subtitle;
    if (_kioskMode) {
      subtitle = 'Approchez-vous pour être reconnu';
    } else if (_faceEnrolled && _faceApproved) {
      subtitle =
          _faceEmployeeName != null
              ? 'Bonjour $_faceEmployeeName'
              : 'Pointage par reconnaissance faciale';
    } else if (_faceEnrolled && !_faceApproved) {
      subtitle = 'Enrôlement en attente de validation';
    } else {
      subtitle = 'Première utilisation : identification requise';
    }

    return GestureDetector(
      onTap: chargement ? null : onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 24),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [EnCheckColors.brunProfond, Color(0xFF2D1F0E)],
          ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: EnCheckColors.terreChaude.withOpacity(0.5),
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: EnCheckColors.terreChaude.withOpacity(0.2),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Column(
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: EnCheckColors.terreChaude.withOpacity(0.08),
                border: Border.all(
                  color: EnCheckColors.terreChaude.withOpacity(0.3),
                  width: 1.5,
                ),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  ..._buildScanCorners(),
                  Icon(
                    _kioskMode
                        ? Icons.people
                        : (_faceEnrolled && _faceApproved
                            ? Icons.person
                            : Icons.person_add_outlined),
                    color: EnCheckColors.terreChaude,
                    size: 42,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            const Text(
              'RECONNAISSANCE FACIALE',
              style: TextStyle(
                color: EnCheckColors.terreChaude,
                fontSize: 15,
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: EnCheckColors.sableDore.withOpacity(0.7),
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              height: 1,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.transparent,
                    EnCheckColors.orDoux.withOpacity(0.6),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: EnCheckColors.terreChaude.withOpacity(0.12),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: EnCheckColors.terreChaude.withOpacity(0.25),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _kioskMode
                        ? Icons.people_outline
                        : (_faceEnrolled && _faceApproved
                            ? Icons.shield_outlined
                            : _faceEnrolled
                            ? Icons.hourglass_top
                            : Icons.info_outline),
                    color: EnCheckColors.terreChaude,
                    size: 13,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _kioskMode
                        ? 'Mode tablette — identification auto'
                        : (_faceEnrolled && _faceApproved
                            ? 'Biométrie sécurisée'
                            : _faceEnrolled
                            ? 'En attente de validation'
                            : 'Enrôlement requis'),
                    style: const TextStyle(
                      color: EnCheckColors.terreChaude,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildScanCorners() {
    return [
      Positioned(top: 10, left: 10, child: _buildCoin(topLeft: true)),
      Positioned(top: 10, right: 10, child: _buildCoin(topRight: true)),
      Positioned(bottom: 10, left: 10, child: _buildCoin(bottomLeft: true)),
      Positioned(bottom: 10, right: 10, child: _buildCoin(bottomRight: true)),
    ];
  }

  Widget _buildCoin({
    bool topLeft = false,
    bool topRight = false,
    bool bottomLeft = false,
    bool bottomRight = false,
  }) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        border: Border(
          top:
              (topLeft || topRight)
                  ? BorderSide(
                    color: EnCheckColors.orDoux.withOpacity(0.8),
                    width: 2,
                  )
                  : BorderSide.none,
          bottom:
              (bottomLeft || bottomRight)
                  ? BorderSide(
                    color: EnCheckColors.orDoux.withOpacity(0.8),
                    width: 2,
                  )
                  : BorderSide.none,
          left:
              (topLeft || bottomLeft)
                  ? BorderSide(
                    color: EnCheckColors.orDoux.withOpacity(0.8),
                    width: 2,
                  )
                  : BorderSide.none,
          right:
              (topRight || bottomRight)
                  ? BorderSide(
                    color: EnCheckColors.orDoux.withOpacity(0.8),
                    width: 2,
                  )
                  : BorderSide.none,
        ),
      ),
    );
  }

  Widget _buildBoutonModeSecondaire({
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    String? subtitle,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: EnCheckColors.terreChaude.withOpacity(0.2)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.07),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: EnCheckColors.terreChaude.withOpacity(0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: EnCheckColors.terreChaude, size: 22),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: Theme.of(context).textTheme.bodyLarge?.color,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: EnCheckColors.gris,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
            Icon(
              Icons.arrow_forward_ios,
              color: EnCheckColors.terreChaude.withOpacity(0.5),
              size: 16,
            ),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 📱 MODES PIN / QR
  // ═══════════════════════════════════════════════════════════

  Widget _buildModePIN() {
    return Column(
      children: [
        if (_moduleRecoFacialeActif) ...[
          _buildBoutonRetour(() {
            setState(() {
              _modeSelectionne = null;
              numeroMatricule = '';
              codePin = '';
              afficherPin = false;
            });
          }),
          const SizedBox(height: 16),
        ],
        _buildInputCard(),
        const SizedBox(height: 20),
        if (chargement)
          const Padding(
            padding: EdgeInsets.all(20),
            child: CircularProgressIndicator(color: EnCheckColors.terreChaude),
          )
        else
          _buildClavier(),
      ],
    );
  }

  Widget _buildModeQR() {
    return Column(
      children: [
        if (_moduleRecoFacialeActif) ...[
          _buildBoutonRetour(() => setState(() => _modeSelectionne = null)),
          const SizedBox(height: 16),
        ],
        _buildQRIcon(),
        const SizedBox(height: 30),
        Text(
          'Présentez votre badge',
          style: TextStyle(
            color: Theme.of(context).textTheme.bodyLarge?.color,
            fontSize: 22,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 40),
        if (chargement)
          const CircularProgressIndicator(color: EnCheckColors.terreChaude)
        else
          _buildBoutonScanner(
            _modulePhotoActif ? 'SCANNER (avec photo)' : 'SCANNER MON BADGE',
            () {
              if (_modulePhotoActif) {
                setState(() => _showPhotoScanner = true);
              } else {
                setState(() => _showScanner = true);
              }
            },
          ),
      ],
    );
  }

  Widget _buildModePINSimple() {
    return Column(
      children: [
        _buildInputCard(),
        const SizedBox(height: 20),
        if (chargement)
          const Padding(
            padding: EdgeInsets.all(20),
            child: CircularProgressIndicator(color: EnCheckColors.terreChaude),
          )
        else
          _buildClavier(),
      ],
    );
  }

  Widget _buildModePINPhoto() {
    return Column(
      children: [
        _buildPhotoIndicator(),
        const SizedBox(height: 20),
        _buildInputCard(),
        const SizedBox(height: 20),
        if (chargement)
          const Padding(
            padding: EdgeInsets.all(20),
            child: CircularProgressIndicator(color: EnCheckColors.terreChaude),
          )
        else
          _buildClavier(),
      ],
    );
  }

  Widget _buildModeQRSimple() {
    return Column(
      children: [
        _buildQRIcon(),
        const SizedBox(height: 30),
        Text(
          'Présentez votre badge',
          style: TextStyle(
            color: Theme.of(context).textTheme.bodyLarge?.color,
            fontSize: 22,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 40),
        if (chargement)
          const CircularProgressIndicator(color: EnCheckColors.terreChaude)
        else
          _buildBoutonScanner('SCANNER MON BADGE', () {
            setState(() => _showScanner = true);
          }),
      ],
    );
  }

  Widget _buildModeQRPhoto() {
    return Column(
      children: [
        _buildPhotoIndicator(),
        const SizedBox(height: 20),
        _buildQRIcon(),
        const SizedBox(height: 30),
        Text(
          'Présentez votre badge',
          style: TextStyle(
            color: Theme.of(context).textTheme.bodyLarge?.color,
            fontSize: 22,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 40),
        if (chargement)
          const CircularProgressIndicator(color: EnCheckColors.terreChaude)
        else
          _buildBoutonScanner('SCANNER MON BADGE', () {
            setState(() => _showPhotoScanner = true);
          }),
      ],
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 🧩 WIDGETS COMMUNS
  // ═══════════════════════════════════════════════════════════

  Widget _buildIndicateursModules() {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 10,
      runSpacing: 8,
      children: [
        if (_moduleGeofencingActif)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: EnCheckColors.terreChaude.withOpacity(0.1),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: EnCheckColors.terreChaude.withOpacity(0.35),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _gpsVerifie
                      ? (_verificationZone?['is_within_zone'] == true
                          ? Icons.location_on
                          : _verificationZone?['is_within_zone'] == false
                          ? Icons.location_off
                          : Icons.my_location)
                      : Icons.gps_not_fixed,
                  color:
                      _gpsVerifie
                          ? (_verificationZone?['is_within_zone'] == true
                              ? EnCheckColors.succes
                              : _verificationZone?['is_within_zone'] == false
                              ? EnCheckColors.erreur
                              : EnCheckColors.terreChaude)
                          : EnCheckColors.terreChaude,
                  size: 16,
                ),
                const SizedBox(width: 6),
                Text(
                  _gpsVerifie
                      ? (_verificationZone?['is_within_zone'] == true
                          ? 'Dans la zone ✓'
                          : _verificationZone?['is_within_zone'] == false
                          ? 'Hors zone ⚠'
                          : 'GPS vérifié')
                      : 'Géolocalisation active',
                  style: TextStyle(
                    color:
                        _gpsVerifie
                            ? (_verificationZone?['is_within_zone'] == true
                                ? EnCheckColors.succes
                                : _verificationZone?['is_within_zone'] == false
                                ? EnCheckColors.erreur
                                : EnCheckColors.terreChaude)
                            : EnCheckColors.terreChaude,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        if (_kioskMode)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.indigo.withOpacity(0.1),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.indigo.withOpacity(0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.tablet_android,
                  color: Colors.indigo.shade300,
                  size: 16,
                ),
                const SizedBox(width: 6),
                Text(
                  'Mode tablette',
                  style: TextStyle(
                    color: Colors.indigo.shade300,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildBoutonRetour(VoidCallback onTap) {
    return Align(
      alignment: Alignment.centerLeft,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: EnCheckColors.terreChaude.withOpacity(0.3),
            ),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.arrow_back_ios,
                color: EnCheckColors.terreChaude,
                size: 14,
              ),
              SizedBox(width: 4),
              Text(
                'Retour',
                style: TextStyle(
                  color: EnCheckColors.terreChaude,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPhotoIndicator() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: EnCheckColors.terreChaude.withOpacity(0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: EnCheckColors.terreChaude.withOpacity(0.3)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.camera_alt, color: EnCheckColors.terreChaude, size: 18),
          SizedBox(width: 8),
          Text(
            'Photo de pointage activée',
            style: TextStyle(
              color: EnCheckColors.terreChaude,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQRIcon() {
    return Container(
      width: 150,
      height: 150,
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(30),
        boxShadow: [
          BoxShadow(
            color: EnCheckColors.terreChaude.withOpacity(0.2),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: const Icon(
        Icons.qr_code_2,
        size: 100,
        color: EnCheckColors.terreChaude,
      ),
    );
  }

  Widget _buildBoutonScanner(String text, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 20),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [EnCheckColors.terreChaude, EnCheckColors.orDoux],
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: EnCheckColors.terreChaude.withOpacity(0.4),
              blurRadius: 15,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.qr_code_scanner,
              color: EnCheckColors.blanc,
              size: 32,
            ),
            const SizedBox(width: 15),
            Text(
              text,
              style: const TextStyle(
                color: EnCheckColors.blanc,
                fontSize: 18,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// SCENE DU HAUT : la photo de la jeune femme en train de pointer
  /// (l'image actuelle de l'app), l'identite et l'heure par-dessus.
  // ⭐ COMPLÉMENT 5 nov (revue V1) : couleurs d'accent HARMONISÉES avec le
  //    motif sélectionné dans Paramètres — correspondance DÉTERMINISTE à
  //    partir de la palette existante de MotifCulturel :
  //      • surfaces profondes (barre 3D, cercles pleins) : couleurBouton
  //      • accents décoratifs (bordures, aplats doux) : couleurAccent / tint
  //      • texte et icônes essentielles : couleurBouton en clair (contraste
  //        accessible), couleurAccent en sombre.
  //    Neutres, rendu mat et clair/sombre conservés ; la photo et les logos
  //    ne sont JAMAIS recolorés. Aucune analyse de pixels, aucune dépendance.
  // ⭐ FINITION : neutres fixes et accents déterministes du motif actif.
  //    Le média et les logos ne sont jamais recolorés ; aucun pixel n'est analysé.

  Widget _buildScenePointage(
    ThemeService themeService,
    AccueilPalette palette,
  ) {
    return LayoutBuilder(
      builder: (context, contraintes) {
        final largeur = contraintes.maxWidth;
        final hauteur = contraintes.maxHeight;
        final largeurEcran = MediaQuery.sizeOf(context).width;
        final texte = MediaQuery.textScalerOf(context).scale(1.0);
        final dateTop = 16.0 + 29.8 * texte + 5.0;
        final margeDroiteHeure =
            largeurEcran <= 620
                ? math.max(largeur * 0.29, 110.0)
                : largeur * 0.29;
        final margeDroiteDate = largeurEcran <= 620 ? 110.0 : 70.0;
        final voileHauteur =
            math
                .min(hauteur - 40.0, math.max(146.0, 105.0 * texte + 45.0))
                .toDouble();
        final entrepriseId = entrepriseSelectionnee?['id']?.toString() ?? '';

        return DecoratedBox(
          decoration: BoxDecoration(
            color: palette.carteDouce,
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [
              BoxShadow(
                color: Color(0x29282214),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Column(
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Média 16:9, immédiatement remplacé par la campagne
                      // lorsque la RPC répond. Le widget garde la photo locale
                      // visible pendant le chargement et en cas d'échec.
                      RepaintBoundary(
                        child: CarrouselAnnoncesAccueil(
                          entrepriseId: entrepriseId,
                          annonces:
                              _annoncesModalOuverte
                                  ? const <AnnonceAccueil>[]
                                  : _annoncesAccueil,
                          fondParDefaut: palette.primaire,
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        height: voileHauteur,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors:
                                    themeService.isDarkMode
                                        ? const [
                                          Color(0xD1060808),
                                          Color(0xC2060808),
                                          Color(0x75060808),
                                          Color(0x00060808),
                                        ]
                                        : const [
                                          Color(0xC70A0E0E),
                                          Color(0xB80A0E0E),
                                          Color(0x6B0A0E0E),
                                          Color(0x000A0E0E),
                                        ],
                                stops: const [0.0, 0.45, 0.75, 1.0],
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 19,
                        top: 22,
                        width: largeur * 0.31,
                        height: 28 * texte,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Image.asset(
                                'assets/logo_encheck.png',
                                key: const Key('accueil-symbole-encheck'),
                                width: 23,
                                height: 23,
                                fit: BoxFit.contain,
                                cacheWidth: 96,
                                cacheHeight: 96,
                                filterQuality: FilterQuality.medium,
                                semanticLabel: 'Symbole En-Check',
                              ),
                              const SizedBox(width: 6),
                              const Text(
                                'En-Check',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 17,
                                  height: 1.24,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -1.1,
                                  color: Colors.white,
                                  shadows: [
                                    Shadow(
                                      color: Color(0x59000000),
                                      blurRadius: 2,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        left: largeur * 0.29,
                        right: margeDroiteHeure,
                        top: 16,
                        height: 32 * texte,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            heureActuelle,
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 24,
                              height: 1.24,
                              fontWeight: FontWeight.w500,
                              letterSpacing: 0.36,
                              color: Colors.white,
                              shadows: [
                                Shadow(color: Color(0x59000000), blurRadius: 2),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 70,
                        right: margeDroiteDate,
                        top: dateTop,
                        height: 15 * texte,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            dateActuelle.toUpperCase(),
                            maxLines: 1,
                            style: const TextStyle(
                              fontSize: 10.5,
                              height: 1.24,
                              fontWeight: FontWeight.w400,
                              letterSpacing: 0.5,
                              color: Color(0xEBFFFFFF),
                              shadows: [
                                Shadow(color: Color(0x59000000), blurRadius: 2),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  height: 40,
                  width: double.infinity,
                  child: RepaintBoundary(
                    child: FriseMotif(
                      key: const Key('accueil-bandeau-motif'),
                      motif: MotifService.actif.value,
                      hauteur: 40,
                      tuilee: true,
                      opacite: 0.92,
                      fond: palette.carteDouce,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// ⭐ MAQUETTE FINALE 5/11 : commande unique de thème — UN SEUL
  /// pictogramme (lune en clair, soleil en sombre), pastille ronde blanche
  /// sur la photo, choix mémorisé. Comportement inchangé.
  Widget _boutonLune(ThemeService themeService) {
    final sombre = themeService.isDarkMode;
    return Semantics(
      button: true,
      label: sombre ? 'Activer le mode clair' : 'Activer le mode sombre',
      child: GestureDetector(
        onTap: () => themeService.setDarkMode(!sombre),
        child: Container(
          width: 53,
          height: 33,
          decoration: BoxDecoration(
            color: sombre ? const Color(0xFF2A2A27) : Colors.white,
            borderRadius: BorderRadius.circular(999),
            boxShadow: const [
              BoxShadow(
                color: Color(0x2E000000),
                blurRadius: 6,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Icon(
            sombre ? Icons.light_mode : Icons.dark_mode,
            size: 20,
            color: sombre ? const Color(0xFFF5F1EA) : const Color(0xFF252525),
          ),
        ),
      ),
    );
  }

  Widget _rondScene({
    required IconData icon,
    required VoidCallback onTap,
    bool actif = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: actif ? EnCheckColors.orDoux : Colors.white.withOpacity(0.85),
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 17, color: EnCheckColors.brunProfond),
      ),
    );
  }

  /// Le souhait de bienvenue, dans la langue du pays de l'entreprise.
  /// Mboté reste à gauche ; CHEZ + le nom de l'entreprise sont juste
  /// dessous, sur le même axe. Le vrai logo client garde son ratio, sans crop.
  Widget _buildSalutation(AccueilPalette palette) {
    final nomEntreprise =
        entrepriseSelectionnee?['name']?.toString().trim() ?? '';
    final nomVisible =
        nomEntreprise.isEmpty ? 'votre entreprise' : nomEntreprise;
    final logo = entrepriseSelectionnee?['logo_url']?.toString().trim() ?? '';
    final pays = entrepriseSelectionnee?['country_code']?.toString();
    final souhait = SouhaitsService.souhait(pays);

    Widget plaqueContenu() {
      if (logo.isNotEmpty) {
        return Image.network(
          logo,
          fit: BoxFit.contain,
          alignment: Alignment.center,
          gaplessPlayback: true,
          cacheWidth: 384,
          filterQuality: FilterQuality.medium,
          semanticLabel: 'Logo de $nomVisible',
          errorBuilder: (_, __, ___) => _nomPlaque(nomVisible, palette),
        );
      }
      return _nomPlaque(nomVisible, palette);
    }

    return _BlocSalut(
      child: LayoutBuilder(
        builder: (context, contraintes) {
          final texte = MediaQuery.textScalerOf(context).scale(1.0);
          final hauteurChez = math.min(
            contraintes.maxHeight * 0.60,
            math.max(34.0, 18.0 + 22.0 * texte),
          );
          final hauteurPlaque = contraintes.maxHeight - hauteurChez;
          return Column(
            children: [
              SizedBox(
                height: hauteurPlaque,
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  souhait,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: -1.0,
                                    height: 1.1,
                                    color: palette.texte,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      width: 119,
                      height: math.min(37.0, hauteurPlaque),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: palette.plaque,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: palette.filet),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x1C282214),
                            blurRadius: 6,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: plaqueContenu(),
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: hauteurChez,
                child: Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: 'CHEZ ',
                                  style: TextStyle(
                                    fontSize: 10,
                                    height: 1.3,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: 1.1,
                                    color: palette.texteSecondaire,
                                  ),
                                ),
                                TextSpan(
                                  text: nomVisible.toUpperCase(),
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    height: 1.2,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.2,
                                    color: palette.lien,
                                  ),
                                ),
                              ],
                            ),
                            key: const Key('accueil-chez-entreprise'),
                            maxLines: 1,
                            softWrap: false,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _nomPlaque(String nom, AccueilPalette palette) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        nom.toUpperCase(),
        maxLines: 1,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          letterSpacing: 0.4,
          color: palette.plaqueTexte,
        ),
      ),
    );
  }

  /// ⭐ MAQUETTE FINALE 5/11 : les deux gestes, même importance visuelle.
  /// Les libellés affichés sont ceux de la maquette ; le type (arrivée/départ)
  /// reste décidé automatiquement après l'identification. QR actif = scan direct,
  /// sinon le parcours PIN reste le défaut.
  /// Couleurs FIXES échantillonnées sur la maquette choisie.
  Widget _buildCartesAction(AccueilPalette palette) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _carteAction(
            palette: palette,
            titre: 'Je commence\nmon service',
            semantique: 'Arrivée — Je commence mon service',
            depart: false,
            onTap: () => _ouvrirActionPointage('arrivee'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _carteAction(
            palette: palette,
            titre: 'Je quitte\nmon poste',
            semantique: 'Départ — Je quitte mon poste',
            depart: true,
            onTap: () => _ouvrirActionPointage('depart'),
          ),
        ),
      ],
    );
  }

  Widget _carteAction({
    required AccueilPalette palette,
    required String titre,
    required String semantique,
    required bool depart,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      label: semantique,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: LayoutBuilder(
          builder: (context, contraintes) {
            final texte = MediaQuery.textScalerOf(context).scale(1.0);
            final facteur =
                ((contraintes.maxHeight - 48.0 * texte) / 83.0)
                    .clamp(0.82, 1.0)
                    .toDouble();
            final diametre = 44.0 * facteur;
            return Container(
              decoration: BoxDecoration(
                color: depart ? palette.primaire : palette.carteDouce,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color:
                        depart
                            ? const Color(0x29142828)
                            : const Color(0x21282214),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  Positioned(
                    left: 18,
                    top: 16 * facteur,
                    width: diametre,
                    height: diametre,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color:
                            depart
                                ? palette.cerclePrimaire
                                : palette.cercleDoux,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.login,
                        size: 24 * facteur,
                        color:
                            depart ? palette.iconePrimaire : palette.iconeDouce,
                      ),
                    ),
                  ),
                  Positioned(
                    left: 18,
                    right: 12,
                    bottom: 13 * facteur,
                    child: Text(
                      titre,
                      maxLines: 2,
                      style: TextStyle(
                        fontSize: 18,
                        height: 24 / 18,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.18,
                        color: depart ? palette.surPrimaire : palette.texte,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// La carte « Aujourd'hui » : qui est en pause, qui vient de pointer
  /// (contrat UX : le bandeau avec noms), et l'état de la synchronisation.
  Widget _buildCarteStatutJour() {
    final couleurTexte =
        Theme.of(context).textTheme.bodyLarge?.color ??
        EnCheckColors.brunProfond;
    final chips = <Widget>[];
    for (final pause in _pausesOuvertes) {
      chips.add(
        _pastilleNom(
          (pause['nom'] ?? 'Employe').toString(),
          EnCheckColors.alerte,
        ),
      );
    }
    // ⭐ PTG-01.6 : pas de nom de salarié pour un pointage (borne partagée) ;
    // seules les pauses conservent leur visibilité existante.

    final statut = _texteStatutJour();
    final statutCouleur = _couleurStatutJour();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Theme.of(context).dividerColor.withOpacity(0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                "AUJOURD'HUI",
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                  color: EnCheckColors.gris,
                ),
              ),
              const Spacer(),
              _pillSync(),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.circle, size: 9, color: statutCouleur),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statut,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: couleurTexte,
                  ),
                ),
              ),
            ],
          ),
          // ⭐ §3.3/§3.9 (validés 22/11 — postérieurs à la maquette image-4,
          //    même évolution que la ligne de totaux) : le rappel
          //    « Toujours en pause ? » sensé à la grille et le texte figé
          //    « En pause depuis 1:51 · dépassement de 21 min » — ici, dans
          //    la carte qui porte le « qui est en pause » (contrat UX).
          for (final pause in _pausesOuvertes) ...[
            if (pause['rappel'] == true) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: EnCheckColors.erreur.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  pause['rappel_generique'] == true
                      ? '🕒 Rappel indicatif après 75 min — planning désactivé'
                      : '🕒 Toujours en pause ?',
                  style: const TextStyle(
                    fontSize: 10,
                    color: EnCheckColors.erreur,
                  ),
                ),
              ),
            ],
            if (pause['texte_depassement'] != null) ...[
              const SizedBox(height: 4),
              Text(
                pause['texte_depassement'] as String,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: EnCheckColors.erreur,
                ),
              ),
            ] else if (pause['prevue_minutes'] == null &&
                ['sans_pause', 'repos'].contains(pause['prevue_etat'])) ...[
              const SizedBox(height: 4),
              Text(
                pause['prevue_etat'] == 'repos'
                    ? 'Jour de repos.'
                    : 'Aucune pause prévue.',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontStyle: FontStyle.italic,
                  color: EnCheckColors.texteSecondaire,
                ),
              ),
            ] else if (pause['prevue_minutes'] == null &&
                (pause['prevue_etat'] == 'desactive' ||
                    pause['prevue_planning_actif'] == false)) ...[
              const SizedBox(height: 4),
              const Text(
                'Planning désactivé.',
                style: TextStyle(
                  fontSize: 11.5,
                  fontStyle: FontStyle.italic,
                  color: EnCheckColors.texteSecondaire,
                ),
              ),
            ] else if (pause['prevue_minutes'] == null &&
                [
                  'inconnu',
                  'indisponible',
                  'session',
                  'synchronisation',
                ].contains(pause['prevue_etat'])) ...[
              const SizedBox(height: 4),
              Text(
                pause['prevue_etat'] == 'synchronisation'
                    ? 'Pointages à synchroniser — horaire à vérifier.'
                    : pause['prevue_etat'] == 'indisponible'
                    ? 'Réseau indisponible — horaire à vérifier.'
                    : pause['prevue_etat'] == 'session'
                    ? 'Session invalide — horaire à vérifier.'
                    : 'Horaire à vérifier.',
                style: const TextStyle(
                  fontSize: 11.5,
                  fontStyle: FontStyle.italic,
                  color: EnCheckColors.texteSecondaire,
                ),
              ),
            ],
          ],
          if (chips.length > 1) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: chips),
          ],
        ],
      ),
    );
  }

  Widget _pastilleNom(String nom, Color couleur) {
    final couleurTexte =
        Theme.of(context).textTheme.bodyLarge?.color ??
        EnCheckColors.brunProfond;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: couleur.withOpacity(0.10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 7, color: couleur),
          const SizedBox(width: 6),
          Text(
            nom,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: couleurTexte,
            ),
          ),
        ],
      ),
    );
  }

  /// Le réseau change : la file d'attente doit refléter la réalité.
  void _surChangementReseau() {
    _compterPointagesEnAttente();
  }

  // Pastille « état de la file d'attente » — états EXPLICITES :
  //   · « Hors ligne · X en attente d'envoi » (ou « Hors ligne »)
  //   · « Envoi en cours… »
  //   · « X pointages en attente »
  //   · « À jour »
  // Elle suit le réseau en direct (ConnectivityService.etatEnLigne).
  Widget _pillSync() {
    final couleurTexte =
        Theme.of(context).textTheme.bodyLarge?.color ??
        EnCheckColors.brunProfond;
    return ValueListenableBuilder<bool>(
      valueListenable: ConnectivityService.etatEnLigne,
      builder: (context, enLigne, _) {
        final String texte;
        final Color couleurIcone;
        if (syncEnCours) {
          texte = 'Envoi en cours…';
          couleurIcone = EnCheckColors.terreChaude;
        } else if (!enLigne) {
          texte =
              pointagesEnAttente > 0
                  ? 'Hors ligne · $pointagesEnAttente en attente d\'envoi'
                  : 'Hors ligne';
          couleurIcone = EnCheckColors.erreur;
        } else if (pointagesEnAttente > 0) {
          texte =
              pointagesEnAttente > 1
                  ? '$pointagesEnAttente pointages en attente'
                  : '$pointagesEnAttente pointage en attente';
          couleurIcone = EnCheckColors.terreChaude;
        } else {
          texte = 'À jour';
          couleurIcone = EnCheckColors.succes;
        }
        return GestureDetector(
          onTap: syncEnCours ? null : _lancerSynchronisation,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Theme.of(context).dividerColor.withOpacity(0.12),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  enLigne ? Icons.wifi : Icons.wifi_off,
                  size: 13,
                  color: couleurIcone,
                ),
                const SizedBox(width: 5),
                if (syncEnCours)
                  const SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: EnCheckColors.terreChaude,
                    ),
                  )
                else
                  Text(
                    texte,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: couleurTexte,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _boutonScene({
    required String label,
    required IconData icon,
    required bool rempli,
    required VoidCallback onTap,
  }) {
    if (rempli) {
      return SizedBox(
        height: 46,
        child: ElevatedButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 17),
          label: Text(
            label,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: EnCheckColors.brunProfond,
            foregroundColor: EnCheckColors.blanc,
            elevation: 0,
            side: const BorderSide(color: EnCheckColors.orDoux, width: 1.2),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: 46,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 17),
        label: Text(
          label,
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: EnCheckColors.terreChaude,
          side: BorderSide(
            color: EnCheckColors.terreChaude.withOpacity(0.55),
            width: 1.3,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
    );
  }

  /// La barre de navigation : une page par action.
  /// ⭐ MAQUETTE FINALE : navigation basse — entièrement visible, jamais
  /// recouverte ni rognée. [pleineLargeur] = barre blanche bord à bord sur
  /// téléphone (comme la maquette) ; la version encadrée reste pour la PWA.
  /// Onglet actif harmonisé au motif sélectionné (complément 5 nov).
  /// ⭐ MAQUETTE FINALE 5/11 : barre de navigation plate (fond ivoire,
  /// filet supérieur), 4 onglets — l'onglet actif est vert profond, les
  /// autres gris. Comportements (Pause, Historique, Paramètres) inchangés.
  Widget _buildBarreNavigation(AccueilPalette palette) {
    return Container(
      decoration: BoxDecoration(
        color: palette.navFond,
        border: Border(top: BorderSide(color: palette.filet)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _itemNav(
              palette: palette,
              icon: Icons.home_filled,
              label: 'Accueil',
              actif: true,
              onTap: _gererActionAccueilPointage,
            ),
          ),
          Expanded(
            child: _itemNav(
              palette: palette,
              icon: Icons.restaurant,
              label: 'Pause',
              actif: false,
              onTap: _ouvrirPagePause,
            ),
          ),
          Expanded(
            child: _itemNav(
              palette: palette,
              icon: Icons.history,
              label: 'Historique',
              actif: false,
              onTap: _ouvrirHistoriqueJournee,
            ),
          ),
          Expanded(
            child: _itemNav(
              palette: palette,
              icon: Icons.settings_outlined,
              label: 'Paramètres',
              actif: false,
              badgeDemarrage: true,
              onTap: () => ouvrirPanneauMotif(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _itemNav({
    required AccueilPalette palette,
    required IconData icon,
    required String label,
    required bool actif,
    required VoidCallback onTap,
    bool badgeDemarrage = false,
  }) {
    final couleur = actif ? palette.navActif : palette.navInactif;
    final icone = Icon(icon, size: 24, color: couleur);
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (badgeDemarrage)
              ListenableBuilder(
                listenable: Listenable.merge([
                  ChecklistService.motifChoisi,
                  ChecklistService.premierPointage,
                ]),
                builder: (context, _) {
                  final faites =
                      1 +
                      (ChecklistService.motifChoisi.value ? 1 : 0) +
                      (ChecklistService.premierPointage.value ? 1 : 0);
                  if (faites == 3) return icone;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      icone,
                      Positioned(
                        right: -17,
                        top: -7,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: palette.navFond,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: palette.navActif),
                          ),
                          child: Text(
                            '$faites/3',
                            style: TextStyle(
                              fontSize: 9,
                              height: 1.1,
                              fontWeight: FontWeight.w600,
                              color: palette.navActif,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              )
            else
              icone,
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: 11,
                fontWeight: actif ? FontWeight.w500 : FontWeight.w400,
                color: couleur,
              ),
            ),
          ],
        ),
      ),
    );
  }
  // NAVIGATION VERS LES PAGES (une page = une action)

  /// Depuis l'accueil, permet de changer de mode sans quitter l'entreprise.
  /// La confirmation évite une sortie accidentelle de l'écran de pointage.
  /// S'il n'y a qu'un mode autorisé, le bouton Accueil revient à l'identification.
  Future<void> _gererActionAccueilPointage() async {
    if (_modesAccueilDisponibles.length <= 1) {
      await _confirmerRetourIdentificationEntreprise();
      return;
    }

    final confirmer = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Changer de mode de pointage ?'),
            content: const Text(
              'Vous allez revenir au choix du mode. Les pointages déjà enregistrés ne seront pas supprimés.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                key: const Key('pointage-confirmer-changement-mode'),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('CONTINUER'),
              ),
            ],
          ),
    );
    if (confirmer != true || !mounted) return;

    setState(() {
      _modeAccueilChoisi = null;
      _modeSelectionne = null;
      numeroMatricule = '';
      codePin = '';
      afficherPin = false;
      _intention = 'pointage';
      _gpsVerifie = false;
      _currentPosition = null;
      _verificationZone = null;
    });
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// Le retour vers la configuration est volontaire et confirmé : le code
  /// entreprise existant sera redemandé par l'écran Welcome.
  Future<void> _confirmerRetourIdentificationEntreprise() async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder:
          (dialogContext) => AlertDialog(
            title: const Text('Retour à l’identification de l’entreprise ?'),
            content: const Text(
              'Vous allez quitter l’écran de pointage. Les pointages déjà enregistrés ne seront pas supprimés. Pour continuer, vous devrez saisir le code entreprise.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                key: const Key('pointage-confirmer-retour-entreprise'),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('CONTINUER'),
              ),
            ],
          ),
    );
    if (confirmer != true || !mounted) return;

    await Navigator.of(context).pushReplacementNamed<void, void>('/welcome');
  }

  /// Annule une identification et revient à l'écran d'accueil du pointage.
  /// Le parcours est détruit ; aucune validation métier n'est appelée.
  void _retourAccueilPublic() {
    numeroMatricule = '';
    codePin = '';
    afficherPin = false;
    _modeSelectionne = null;
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _ouvrirPagePause() async {
    final entrepriseId = entrepriseSelectionnee?['id']?.toString() ?? '';
    final employe = await Navigator.push<Map<String, dynamic>?>(
      context,
      MaterialPageRoute(
        builder:
            (context) => IdentificationSlidePage(
              titre: 'Pause',
              sceneAsset: 'assets/scenes/scene_pause.jpg',
              aide: 'Pour démarrer ou reprendre une pause',
              entrepriseId: entrepriseId,
              matriculePrefix:
                  entrepriseSelectionnee?['matricule_prefix']?.toString() ?? '',
              maquettePause: true,
              onAccueil: _retourAccueilPublic,
            ),
      ),
    );
    if (employe == null || !mounted) return;

    final employeId = employe['id'] as String?;
    if (employeId == null) return;
    final nom =
        '${employe['first_name'] ?? ''} ${employe['last_name'] ?? ''}'.trim();
    final liste = await PauseService.pausesOuvertes(enterpriseId: entrepriseId);
    Map<String, dynamic>? ouverte;
    for (final p in liste) {
      if (p['employee_id'] == employeId) ouverte = p;
    }
    // ⭐ Choix B : ouverte depuis un autre appareil ? Lecture scopée jeton.
    if (ouverte == null) {
      final viaJeton = await PauseService.pauseOuverteJeton();
      if (viaJeton != null && viaJeton['debut'] != null) {
        ouverte = {
          'employee_id': employeId,
          'debut': viaJeton['debut'].toString(),
          'motif': viaJeton['motif']?.toString(),
        };
      }
    }
    if (ouverte != null) {
      await PauseService.reprendre(
        employeeId: employeId,
        enterpriseId: entrepriseId,
      );
    } else {
      await PauseService.partirEnPause(
        employeeId: employeId,
        enterpriseId: entrepriseId,
        nom: nom,
        matricule: employe['matricule']?.toString(),
        depuisBorne: _kioskMode,
      );
    }
    if (!mounted) return;
    await _chargerPausesOuvertes();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ouverte != null
              ? 'Reprise enregistree. Bon service !'
              : 'Pause demarree pour $nom.',
        ),
      ),
    );
  }

  /// Ferme proprement le scanner avant d'ouvrir l'identification PIN de repli.
  void _ouvrirPinDepuisQR() {
    if (!mounted) return;
    setState(() {
      _showScanner = false;
      _showPhotoScanner = false;
      _modeSelectionne = null;
      if (_intention == 'pause') _intention = 'pointage';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ouvrirValidationPointage(_sensActionQR);
    });
  }

  /// Le QR devient le geste principal dès qu'il est activé pour l'entreprise.
  /// Sans QR, le code PIN reste le parcours par défaut.
  Future<void> _ouvrirActionPointage(String sens) async {
    _dernierSensActionPointage = sens;
    final mode =
        _modeAccueilChoisi ??
        ModePointagePolicy.principal(qrActif: _moduleQRActif);
    if (mode == MethodePointage.qr) {
      _sensActionQR = sens;
      _ouvrirLecteurQR();
      return;
    }
    if (mode == MethodePointage.reconnaissanceFaciale) {
      await _onBoutonFaceClique();
      return;
    }
    await _ouvrirValidationPointage(sens);
  }

  void _ouvrirLecteurQR() {
    if (!mounted) return;
    setState(() {
      if (_modulePhotoActif) {
        _showPhotoScanner = true;
      } else {
        _showScanner = true;
      }
    });
  }

  Future<void> _ouvrirValidationPointage(String sens) async {
    // ⏱ MESURE — la latence ressentie entre le clic et l'entrée dans la
    //    page (p50/p95 lus via le diagnostic caché « AUJOURD'HUI »).
    final chrono = Stopwatch()..start();
    final entrepriseId = entrepriseSelectionnee?['id']?.toString() ?? '';
    if (entrepriseId.isEmpty) {
      _afficherErreur('Aucune entreprise selectionnee.');
      return;
    }
    // ⏱ LATENCE (8/12) : le GPS tourne PENDANT l'identification — la page
    //    s'ouvre immédiatement. Le contrôle est attendu au retour, juste
    //    avant d'enregistrer : l'identification prend de toute façon du
    //    temps, le GPS a eu tout le loisir de se résoudre.
    final futureZone = _moduleGeofencingActif ? _verifierPositionGPS() : null;
    await MesurePerf.enregistrer(
      'action_pointage_avant_page',
      chrono.elapsedMilliseconds,
    );
    final employe = await Navigator.push<Map<String, dynamic>?>(
      context,
      MaterialPageRoute(
        builder:
            (context) => IdentificationSlidePage(
              // ⭐ PTG-01.5 : texte neutre validé — le type réel (Arrivée ou
              // Départ) s'affiche APRÈS la validation, selon ce qui est
              // enregistré. La logique de décision ne change pas.
              titre: 'POINTAGE',
              sceneAsset: 'assets/scenes/scene_pointage.jpg',
              aide: 'Identifiez-vous pour pointer.',
              entrepriseId: entrepriseId,
              matriculePrefix:
                  entrepriseSelectionnee?['matricule_prefix']?.toString() ?? '',
              maquettePointage: true,
            ),
      ),
    );
    if (employe == null || !mounted) return;

    // ⏱ LATENCE (8/12) : le contrôle GPS (lancé en parallèle du clic) est
    //    attendu ICI, juste avant d'enregistrer — l'identification a pris
    //    du temps, il est presque toujours déjà résolu. Blocage réel
    //    (permission, services, zone interdite) : pas de pointage, les
    //    messages du contrôle sont déjà affichés.
    if (futureZone != null) {
      final zoneOk = await futureZone;
      if (!zoneOk || !mounted) return;
    }

    // Retour automatique deja fait : on enregistre le pointage ici, sur la
    // page principale (le succes s'affiche donc en page principale).
    _extraireSchedule(employe);
    final estHorsLigne = !ConnectivityService.isOnline;
    if (_modulePhotoActif && !_moduleQRActif) {
      if (kIsWeb) {
        setState(() {
          _pendingEmployeeWebCamera = employe;
          _webCameraRaison = 'pin';
          _showWebCamera = true;
        });
      } else {
        setState(() {
          _pendingEmployee = employe;
          _showPinPhoto = true;
        });
      }
    } else {
      await _traiterPointage(employe, 'pin', estHorsLigne, null);
      setState(() {
        numeroMatricule = '';
        codePin = '';
        afficherPin = false;
        _modeSelectionne = null;
        _gpsVerifie = false;
        _currentPosition = null;
        _verificationZone = null;
      });
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 📅 « MA JOURNÉE » — CONSULTER SANS POINTER
  // ═══════════════════════════════════════════════════════════

  /// Bouton d'accès à l'historique de la journée.
  ///
  /// LE PROBLÈME QU'IL RÈSOUT : avant, le bouton HISTORIQUE n'existait que
  /// dans la fenêtre de confirmation affichée APRÈS un pointage réussi. Un
  /// employé qui voulait simplement vérifier sa journée devait donc d'abord
  /// pointer — et ce pointage, justement, venait fausser la journée qu'il
  /// voulait consulter.
  ///
  /// Ce bouton demande le matricule et le PIN, puis ouvre l'historique sans
  /// rien enregistrer.
  Widget _buildBoutonMaJournee() {
    return _chipAction(
      icon: Icons.today_outlined,
      label: 'Historique',
      onTap: _ouvrirHistoriqueJournee,
    );
  }

  Widget _buildBoutonParametres() {
    return _chipAction(
      icon: Icons.settings,
      label: 'Paramètres',
      onTap: () => ouvrirPanneauMotif(context),
    );
  }

  Widget _chipAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final couleurTexte =
        Theme.of(context).textTheme.bodyLarge?.color ??
        EnCheckColors.brunProfond;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: couleurTexte.withOpacity(0.35), width: 1.3),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: couleurTexte),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: couleurTexte,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Demande matricule + PIN, vérifie l'employé, puis ouvre l'historique.
  ///
  /// Aucun pointage n'est créé : c'est toute la différence avec
  /// _identifierEtEnroler, qui enchaîne l'identification et le pointage.
  Future<void> _ouvrirHistoriqueJournee() async {
    final entreprise = entrepriseSelectionnee;
    if (entreprise == null) {
      _afficherErreur('Aucune entreprise sélectionnée.');
      return;
    }

    final employee = await showDialog<Map<String, dynamic>>(
      context: context,
      builder:
          (_) => MaJourneeDialog(
            prefixeEntreprise:
                (entreprise['matricule_prefix'] ?? '').toString(),
            verifier: (matriculeComplet, pin) async {
              // Même vérification d'identité et même repli hors-ligne qu'avant.
              // La modale ne reçoit que le résultat ; le PIN n'est ni mémorisé
              // ni affiché en clair et aucun pointage n'est créé ici.
              final resultat =
                  ConnectivityService.isOnline
                      ? await SupabaseService.verifierEmployee(
                        entreprise['id'],
                        matriculeComplet,
                        pin,
                      )
                      : await LocalDatabase.verifierEmployeeCache(
                        entreprise['id'],
                        matriculeComplet,
                        pin,
                      );
              if (resultat == null) {
                return ResultatVerificationJournee.echec(
                  _messageIdentifiants(
                    estHorsLigne: !ConnectivityService.isOnline,
                    type: 'pin',
                  ),
                );
              }
              return ResultatVerificationJournee.reussite(resultat);
            },
          ),
    );

    if (employee == null || !mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => HistoriqueScreen(employee: employee)),
    );
  }

  Widget _buildCarteEntreprise() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(15),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.1),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (entrepriseSelectionnee?['logo_url'] != null &&
              entrepriseSelectionnee!['logo_url'].toString().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(
                  entrepriseSelectionnee!['logo_url'],
                  height: 30,
                  width: 30,
                  fit: BoxFit.cover,
                  errorBuilder:
                      (_, __, ___) => const Icon(
                        Icons.business,
                        color: EnCheckColors.terreChaude,
                      ),
                ),
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.only(right: 10),
              child: Icon(Icons.business, color: EnCheckColors.terreChaude),
            ),
          Flexible(
            child: Text(
              entrepriseSelectionnee?['name'] ?? 'Entreprise non chargée',
              style: TextStyle(
                color: Theme.of(context).textTheme.bodyLarge?.color,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInputCard() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.1),
                blurRadius: 15,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    afficherPin ? 'CODE PIN' : 'MATRICULE',
                    style: EnCheckTextStyles.titreSecondaire,
                  ),
                  if (afficherPin)
                    GestureDetector(
                      onTap:
                          () => setState(() {
                            afficherPin = false;
                            codePin = '';
                          }),
                      child: const Text(
                        '← Retour',
                        style: TextStyle(
                          color: EnCheckColors.terreChaude,
                          fontSize: 14,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color:
                      Theme.of(context).brightness == Brightness.dark
                          ? Colors.white.withOpacity(0.07)
                          : const Color(0xFFF7F2EA),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Center(
                  child: Text(
                    afficherPin
                        ? (codePin.isEmpty ? '● ● ● ●' : '● ' * codePin.length)
                        : matriculeComplet,
                    style: EnCheckTextStyles.chiffresMono.copyWith(
                      color: Theme.of(context).textTheme.bodyLarge?.color,
                      letterSpacing: afficherPin ? 8 : 4,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // CLAVIER PHYSIQUE (PWA sur ordinateur)

  /// Les champs texte captent la frappe ; Echap annule ou ferme.
  KeyEventResult _gererClavierPhysique(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (_intention == 'pause') {
        _annulerFluxPause();
      } else if (afficherPin) {
        setState(() {
          afficherPin = false;
          codePin = '';
        });
      } else {
        FocusManager.instance.primaryFocus?.unfocus();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Enveloppe une feuille : la touche Echap la ferme.
  Widget _avecEchapFermeture(BuildContext ctx, Widget child) {
    return Focus(
      autofocus: true,
      onKeyEvent: (noeud, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.pop(ctx);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }

  Widget _buildClavier() {
    return Column(
      children: [
        _construireLigneClavier(['1', '2', '3']),
        const SizedBox(height: 8),
        _construireLigneClavier(['4', '5', '6']),
        const SizedBox(height: 8),
        _construireLigneClavier(['7', '8', '9']),
        const SizedBox(height: 8),
        _construireLigneClavier(['⌫', '0', '✓']),
      ],
    );
  }

  Widget _construireLigneClavier(List<String> touches) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: touches.map((t) => _construireTouche(t)).toList(),
    );
  }

  Widget _construireTouche(String touche) {
    Color couleurFond;
    Color couleurTexte;

    if (touche == '✓') {
      couleurFond = EnCheckColors.terreChaude;
      couleurTexte = EnCheckColors.blanc;
    } else if (touche == '⌫') {
      couleurFond =
          Theme.of(context).cardColor == EnCheckColors.blanc
              ? EnCheckColors.brunProfond
              : EnCheckColors.gris;
      couleurTexte = EnCheckColors.blanc;
    } else {
      couleurFond = Theme.of(context).cardColor;
      couleurTexte =
          Theme.of(context).textTheme.bodyLarge?.color ??
          EnCheckColors.brunProfond;
    }

    return GestureDetector(
      onTap: () => _onToucheAppuyee(touche),
      child: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: couleurFond,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.1),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Center(
          child: Text(
            touche,
            style: TextStyle(
              color: couleurTexte,
              fontSize: 21,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  /// ⭐ LIVRAISON 22 — l'écart chiffré, quand la tablette n'est pas sur le
  /// fuseau de l'entreprise. Discret, jamais bloquant : il n'apparaît que si
  /// les deux fuseaux diffèrent vraiment (au moins une minute).
  Widget _buildAvisFuseau() {
    final avis = HeurePointage.avisEcartTablette();
    if (avis == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 24, right: 24),
      child: Text(
        avis,
        textAlign: TextAlign.center,
        style: EnCheckTextStyles.titreSecondaire.copyWith(
          fontSize: 12,
          color: EnCheckColors.terreChaude,
        ),
      ),
    );
  }

  Widget _buildSeparateur() {
    return Container(
      height: 3,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Theme.of(context).scaffoldBackgroundColor,
            EnCheckColors.sableDore,
            EnCheckColors.terreChaude,
            EnCheckColors.sableDore,
            Theme.of(context).scaffoldBackgroundColor,
          ],
        ),
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // 🎯 CLAVIER
  // ═══════════════════════════════════════════════════════════

  void _onToucheAppuyee(String touche) {
    if (chargement) return;
    setState(() {
      if (touche == '⌫') {
        if (afficherPin && codePin.isNotEmpty) {
          codePin = codePin.substring(0, codePin.length - 1);
        } else if (!afficherPin && numeroMatricule.isNotEmpty) {
          numeroMatricule = numeroMatricule.substring(
            0,
            numeroMatricule.length - 1,
          );
        }
      } else if (touche == '✓') {
        if (!afficherPin) {
          if (numeroMatricule.isNotEmpty) afficherPin = true;
        } else {
          if (codePin.length >= 4) _validerPointagePIN();
        }
      } else {
        if (afficherPin && codePin.length < 4) {
          codePin += touche;
        } else if (!afficherPin && numeroMatricule.length < 6) {
          numeroMatricule += touche;
        }
      }
    });
  }

  // ═══════════════════════════════════════════════════════════
  // 📱 VALIDATION PIN
  // ═══════════════════════════════════════════════════════════

  Future<void> _validerPointagePIN() async {
    if (entrepriseSelectionnee == null) return;

    // ⏸ En MODE PAUSE, le GPS ne bloque jamais (fiche LOT D) : « Hors site »
    //    reste informatif. Le contrôle n'est fait que pour un vrai pointage.
    if (_moduleGeofencingActif && _intention != 'pause') {
      final gpsOk = await _verifierPositionGPS();
      if (!gpsOk) return;
    }

    setState(() => chargement = true);

    try {
      Map<String, dynamic>? employee;
      final estHorsLigne = !ConnectivityService.isOnline;

      if (estHorsLigne) {
        employee = await LocalDatabase.verifierEmployeeCache(
          entrepriseSelectionnee!['id'],
          matriculeComplet,
          codePin,
        );
      } else {
        employee = await SupabaseService.verifierEmployee(
          entrepriseSelectionnee!['id'],
          matriculeComplet,
          codePin,
        );
      }

      if (employee != null) {
        _extraireSchedule(employee);

        // ⏸ MODE PAUSE : identifié → la feuille de pause, et RIEN d'autre.
        if (_intention == 'pause') {
          setState(() {
            chargement = false;
            numeroMatricule = '';
            codePin = '';
            afficherPin = false;
            _modeSelectionne = null;
            _gpsVerifie = false;
            _currentPosition = null;
            _verificationZone = null;
          });
          await _ouvrirFeuillePause(employee);
          return;
        }

        if (_modulePhotoActif && !_moduleQRActif) {
          if (kIsWeb) {
            // ── Web → WebCameraWidget ──
            setState(() {
              _pendingEmployeeWebCamera = employee;
              _webCameraRaison = 'pin';
              _showWebCamera = true;
              chargement = false;
            });
          } else {
            // ── Mobile → PinPhotoWidget natif ──
            setState(() {
              _pendingEmployee = employee;
              _showPinPhoto = true;
              chargement = false;
            });
          }
        } else {
          await _traiterPointage(employee, 'pin', estHorsLigne, null);
          setState(() {
            chargement = false;
            numeroMatricule = '';
            codePin = '';
            afficherPin = false;
            _modeSelectionne = null;
            _gpsVerifie = false;
            _currentPosition = null;
            _verificationZone = null;
          });
        }
      } else {
        _afficherErreur(
          _messageIdentifiants(estHorsLigne: estHorsLigne, type: 'pin'),
        );
        setState(() => chargement = false);
      }
    } catch (e) {
      _afficherErreur('Erreur: $e');
      setState(() => chargement = false);
    }
  }

  // ═══════════════════════════════════════════════════════════
  // 📷 CALLBACKS
  // ═══════════════════════════════════════════════════════════

  Future<void> _onPinPhotoTaken(Uint8List? photoBytes) async {
    setState(() => _showPinPhoto = false);
    if (_pendingEmployee != null) {
      final estHorsLigne = !ConnectivityService.isOnline;
      await _traiterPointage(
        _pendingEmployee!,
        'pin_photo',
        estHorsLigne,
        photoBytes,
      );
    }
    setState(() {
      _pendingEmployee = null;
      numeroMatricule = '';
      codePin = '';
      afficherPin = false;
      _modeSelectionne = null;
      _gpsVerifie = false;
      _currentPosition = null;
      _verificationZone = null;
    });
  }

  void _onQRScanned(String code) {
    setState(() => _showScanner = false);
    _validerPointageQR(code, null);
  }

  void _onQRPhotoCompleted(String qrCode, Uint8List? photoBytes) {
    setState(() => _showPhotoScanner = false);

    if (kIsWeb && _modulePhotoActif) {
      // ── Web : QR validé → WebCameraWidget pour la photo ──
      _validerPointageQRPuisPhoto(qrCode);
    } else {
      // ── Mobile : photo déjà dans photoBytes ──
      _validerPointageQR(qrCode, photoBytes);
    }
  }

  // ── QR validé sur Web → chercher l'employé puis ouvrir WebCameraWidget ──
  Future<void> _validerPointageQRPuisPhoto(String qrCode) async {
    if (entrepriseSelectionnee == null) return;

    // ⏸ En MODE PAUSE, le GPS ne bloque jamais (fiche LOT D).
    if (_moduleGeofencingActif && _intention != 'pause') {
      final gpsOk = await _verifierPositionGPS();
      if (!gpsOk) return;
    }

    setState(() => chargement = true);

    try {
      final estHorsLigne = !ConnectivityService.isOnline;
      Map<String, dynamic>? employee;

      if (estHorsLigne) {
        employee = await LocalDatabase.verifierEmployeeParQR(
          entrepriseSelectionnee!['id'],
          qrCode,
        );
      } else {
        employee = await SupabaseService.verifierEmployeeParQR(
          entrepriseSelectionnee!['id'],
          qrCode,
        );
      }

      if (employee == null) {
        _afficherErreur(
          _messageIdentifiants(estHorsLigne: estHorsLigne, type: 'qr'),
        );
        setState(() => chargement = false);
        return;
      }

      _extraireSchedule(employee);

      // ⏸ MODE PAUSE : pas de photo, pas de pointage — la feuille de pause.
      if (_intention == 'pause') {
        setState(() {
          chargement = false;
          _modeSelectionne = null;
          _gpsVerifie = false;
          _currentPosition = null;
          _verificationZone = null;
        });
        await _ouvrirFeuillePause(employee);
        return;
      }

      // QR validé → ouvrir WebCameraWidget
      setState(() {
        chargement = false;
        _pendingEmployeeWebCamera = employee;
        _webCameraRaison = 'qr';
        _showWebCamera = true;
      });
    } catch (e) {
      _afficherErreur('Erreur: $e');
      setState(() => chargement = false);
    }
  }

  Future<void> _validerPointageQR(String qrCode, Uint8List? photoBytes) async {
    if (entrepriseSelectionnee == null) return;

    // ⏸ En MODE PAUSE, le GPS ne bloque jamais (fiche LOT D).
    if (_moduleGeofencingActif && _intention != 'pause') {
      final gpsOk = await _verifierPositionGPS();
      if (!gpsOk) return;
    }

    setState(() => chargement = true);

    try {
      final estHorsLigne = !ConnectivityService.isOnline;
      Map<String, dynamic>? employee;

      if (estHorsLigne) {
        employee = await LocalDatabase.verifierEmployeeParQR(
          entrepriseSelectionnee!['id'],
          qrCode,
        );
      } else {
        employee = await SupabaseService.verifierEmployeeParQR(
          entrepriseSelectionnee!['id'],
          qrCode,
        );
      }

      if (employee != null) {
        _extraireSchedule(employee);

        // ⏸ MODE PAUSE : identifié → la feuille de pause, sans pointage.
        if (_intention == 'pause') {
          setState(() {
            chargement = false;
            _modeSelectionne = null;
            _gpsVerifie = false;
            _currentPosition = null;
            _verificationZone = null;
          });
          await _ouvrirFeuillePause(employee);
          return;
        }

        final method = photoBytes != null ? 'qr_photo' : 'qr_code';
        await _traiterPointage(employee, method, estHorsLigne, photoBytes);
      } else {
        _afficherErreur(
          _messageIdentifiants(estHorsLigne: estHorsLigne, type: 'qr'),
        );
      }
    } catch (e) {
      _afficherErreur('Erreur: $e');
    }

    setState(() {
      chargement = false;
      _modeSelectionne = null;
      _gpsVerifie = false;
      _currentPosition = null;
      _verificationZone = null;
    });
  }

  /// 💬 CONTRAT D'ACCÈS (25/10/2026) — message honnête selon la cause réelle
  /// d'un échec d'identification : plus de vide silencieux ni de « incorrect »
  /// mensonger quand c'est le réseau ou le cache de la tablette.
  String _messageIdentifiants({
    required bool estHorsLigne,
    required String type,
  }) {
    if (estHorsLigne) {
      return type == 'qr'
          ? 'Badge incorrect — ou jamais utilisé sur cette tablette (hors-ligne).'
          : 'Matricule ou PIN incorrect — ou employé jamais identifié sur '
              'cette tablette (hors-ligne).';
    }
    final panne = SupabaseService.derniereErreur;
    if (panne != null) {
      return 'Connexion au serveur impossible : $panne';
    }
    return type == 'qr' ? 'Badge non reconnu' : 'Matricule ou PIN incorrect';
  }

  void _extraireSchedule(Map<String, dynamic> employee) {
    final rawSchedules = employee['employee_schedules'];
    if (rawSchedules is List && rawSchedules.isNotEmpty) {
      _employeeSchedule = rawSchedules.first;
    } else if (rawSchedules is Map) {
      _employeeSchedule = rawSchedules as Map<String, dynamic>;
    } else {
      _employeeSchedule = null;
    }
  }

  // ═══════════════════════════════════════════════════════════
  // ✅ TRAITER POINTAGE PIN/QR
  // ═══════════════════════════════════════════════════════════

  Future<void> _traiterPointage(
    Map<String, dynamic> employee,
    String method,
    bool estHorsLigne,
    Uint8List? photoBytes,
  ) async {
    // ⭐ LIVRAISON 21 — LE VERROU, POSÉ AVANT LE PREMIER await.
    //    Un second geste parti pendant que le premier est encore en vol pour le
    //    MÊME employé n'enregistre rien.
    if (_pointageEnCoursPour == employee['id']) return;
    _pointageEnCoursPour = employee['id'];

    // ⏱ LOT 1 VITESSE — le chronomètre du « retour à l'accueil » : t0 = la
    //    validation est enclenchée. Les dialogues où l'employé RÉFLÉCHIT sont
    //    chronométrés à part : la réflexion humaine n'est pas la lenteur de
    //    l'application.
    final chrono = Stopwatch()..start();
    var attenteEmployeMs = 0;

    try {
      String typePointage = 'in';
      // ⏱ LATENCE (8/12) : la suggestion serveur tourne EN PARALLÈLE des
      //    vérifications locales — les durées ne s'ajoutent pas.
      final futureSuggestion =
          ConnectivityService.isOnline
              ? SupabaseService.typeSuggere(employee['id'])
              : Future<Map<String, dynamic>?>.value(null);
      try {
        final dernierPointage = await LocalDatabase.dernierPointageCombine(
          employee['id'],
        );

        // ⭐ LIVRAISON 21 — LE GESTE DOUBLE N'ÉCRIT PLUS RIEN.
        //    Le type du pointage est déduit du DERNIER pointage connu (local ou
        //    serveur) : une seconde validation à quelques secondes d'intervalle
        //    prenait donc le type OPPOSÉ et fabriquait une session fantôme.
        //    C'est exactement le défaut trouvé en production : 29 paires en
        //    30 jours, les 6 employés, dont l'entrée 20:01:06 suivie d'une
        //    sortie 20:01:15 (9 secondes).
        //    Même seuil que la base : 60 secondes (livraison 20, §1).
        final instantPrecedent =
            dernierPointage == null
                ? null
                : HeurePointage.instant(dernierPointage);
        if (dernierPointage != null && instantPrecedent != null) {
          final ecartSecondes =
              DateTime.now().toUtc().difference(instantPrecedent).inSeconds;
          if (ecartSecondes >= 0 && ecartSecondes < 60) {
            if (mounted) {
              _afficherDejaPointe(employee, dernierPointage, ecartSecondes);
            }
            return; // ← RIEN n'est enregistré, ni en local ni au serveur
          }
        }

        if (dernierPointage?['check_type'] == 'in') typePointage = 'out';
      } catch (_) {}

      // ── LE CERVEAU : la base affine la décision ─────────────────────
      // La bascule locale ne regarde que le DERNIER pointage. La base, elle,
      // en connaît l'ancienneté : elle peut donc repérer une sortie oubliée
      // et remettre la séquence d'aplomb, au lieu de l'inverser pour de bon.
      String confiance = 'haute';
      String origineDecision = 'bascule_locale';
      String? anomalie;
      double? seuilPresenceHeures;

      if (ConnectivityService.isOnline) {
        final suggestion = await futureSuggestion;
        if (suggestion != null && suggestion['ok'] == true) {
          typePointage = (suggestion['type'] as String?) ?? typePointage;
          confiance = (suggestion['confiance'] as String?) ?? 'haute';
          origineDecision = (suggestion['raison'] as String?) ?? 'serveur';
          anomalie = suggestion['anomalie'] as String?;
          // Le seuil d'oubli vient de la base (encheck_reglages_pointage) :
          // jamais de chiffre en dur dans l'interface (fiche 2/3, cohérence).
          seuilPresenceHeures =
              (suggestion['seuil_presence_heures'] as num?)?.toDouble();
        }
      }

      // Le système doute vraiment (par exemple une entrée vieille de plus du
      // seuil d'oubli) : plutôt que de deviner, on laisse l'employé trancher.
      if (confiance == 'basse') {
        final tAvantChoix = chrono.elapsedMilliseconds;
        final choix = await _demanderTypePointage(
          typePointage,
          anomalie,
          seuilPresenceHeures,
        );
        attenteEmployeMs += chrono.elapsedMilliseconds - tAvantChoix;
        if (choix == null) return; // annulé : RIEN n'est enregistré
        typePointage = choix;
        origineDecision = 'manuel_employe';
        // ⭐ FICHE ARBITRAGE 2/3, P1 — un doute TRANCHÉ PAR L'HUMAIN n'est
        //    plus une anomalie. On remplace l'anomalie du doute (typiquement
        //    'sortie_oubliee') par le code neutre 'resolution_employe' :
        //    la base ne marquera donc JAMAIS suspect un « Départ » choisi en
        //    toute connaissance de cause par l'employé (cas Hippo, 16/10).
        anomalie = 'resolution_employe';
      }

      // ── ⭐ CONCEPTION PAUSES VALIDÉE 22/11 : PAUSE OUVERTE = DIALOGUE ──
      // Avant TOUTE écriture, on vérifie si l'employé est en pause. Les
      // textes et les boutons sont FIGÉS (contrats du fondateur) :
      //
      //   SORTIE (type 'out')  « Vous êtes en pause depuis 2:05 (prévue 1:30).
      //                          Terminer votre journée ? Pause clôturée à
      //                          18:20 — Travaillé 3:16. »
      //                          [Rester travailler] [Terminer ma journée]
      //   ARRIVÉE (type 'in')  « Vous êtes en pause depuis 16:42. Reprendre
      //                          le service ? »
      //                          [Rester en pause] [Reprendre le service]
      //
      // Chaque bouton dit l'état qu'il produit — rien n'est jamais écrit à la
      // place de l'employé, rien n'est jamais bloqué :
      //   [Rester travailler]   → la journée continue EN TRAVAIL : la pause est
      //                           refermée ('reprise'), aucun départ n'est écrit.
      //   [Terminer ma journée] → double écriture confirmée (décision ①) :
      //                           fermeture ('sortie') + pointage de départ,
      //                           portant le MÊME jeton d'intention.
      //   [Rester en pause]     → rien n'est écrit, la pause continue.
      //   [Reprendre le service]→ fermeture ('reprise') + l'arrivée demandée
      //                           est enregistrée (le pointage n'est jamais
      //                           bloqué), même jeton d'intention.
      String? intentionPartagee;
      final pauseOuverte = await _pauseDeLEmploye(employee['id'] as String);
      if (pauseOuverte != null) {
        final tAvantDialogue = chrono.elapsedMilliseconds;
        if (typePointage == 'out') {
          var choix = await _dialogueSortiePendantPause(pauseOuverte);
          attenteEmployeMs += chrono.elapsedMilliseconds - tAvantDialogue;
          if (!mounted) return;
          // ⭐ §3.7 : « Ma pause a duré moins longtemps » — la fin réelle est
          //    choisie AVANT toute écriture, bornée [début, maintenant], puis
          //    la journée se termine normalement avec cette fin tracée.
          DateTime? finCorrigee;
          if (choix == 'moins_longue') {
            finCorrigee = await _dialogueCorrectionPause(pauseOuverte);
            if (!mounted) return;
            if (finCorrigee == null) return; // annulé : aucune écriture
            choix = 'terminer';
          }
          if (choix != 'terminer') {
            // « Rester travailler » — ou fermeture du dialogue sans choix :
            // dans les deux cas, aucun départ n'est écrit. Seul le bouton qui
            // le DIT explicitement ferme la journée.
            if (choix == 'rester_travailler') {
              await PauseService.reprendre(
                employeeId: employee['id'] as String,
                enterpriseId: entrepriseSelectionnee?['id']?.toString(),
                motifFermeture: 'reprise',
              );
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text('▶ Reprise enregistrée. Bon service !'),
                  backgroundColor: EnCheckColors.succes,
                ),
              );
              _chargerPausesOuvertes();
            }
            return;
          }
          intentionPartagee = const Uuid().v4();
          await PauseService.reprendre(
            employeeId: employee['id'] as String,
            enterpriseId: entrepriseSelectionnee?['id']?.toString(),
            motifFermeture: 'sortie',
            intention: intentionPartagee,
            finCorrigee: finCorrigee,
          );
          if (mounted) _chargerPausesOuvertes();
        } else {
          final choix = await _dialogueArriveePendantPause(pauseOuverte);
          attenteEmployeMs += chrono.elapsedMilliseconds - tAvantDialogue;
          if (!mounted) return;
          if (choix != 'reprendre') {
            return; // « Rester en pause » : rien n'est écrit.
          }
          intentionPartagee = const Uuid().v4();
          await PauseService.reprendre(
            employeeId: employee['id'] as String,
            enterpriseId: entrepriseSelectionnee?['id']?.toString(),
            motifFermeture: 'reprise',
            intention: intentionPartagee,
          );
          if (mounted) _chargerPausesOuvertes();
        }
      }

      bool success;
      String? pointageId;

      if (estHorsLigne) {
        await LocalDatabase.sauvegarderPointagePending(
          employeeId: employee['id'],
          enterpriseId: entrepriseSelectionnee!['id'],
          checkType: typePointage,
          method: method,
          // ⭐ Jeton d'intention : présent quand le pointage accompagne une
          //    fermeture de pause. La référence unique EST le jeton — le
          //    rejeu de la file ne créera jamais de doublon.
          clientRef: intentionPartagee,
          intention: intentionPartagee,
        );
        if (photoBytes != null) {
          await PhotoService.sauvegarderLocalement(
            photoBytes: photoBytes,
            enterpriseId: entrepriseSelectionnee!['id'],
            employeeId: employee['id'],
          );
        }
        success = true;
      } else {
        // ⏱ RETOUR OPTIMISTE (8/12) : la confirmation ne doit JAMAIS
        //    attendre le réseau. L'enregistrement tourne dans la chaîne
        //    arrière-plan ci-dessous (repli en file locale si la réponse
        //    tarde ou échoue — jamais perdu, zéro doublon possible).
        success = true;
      }

      if (success) {
        await _compterPointagesEnAttente();
        if (typePointage == 'in') {
          // Le début de service du jour est mémorisé dès qu'on le connaît :
          // les dialogues afficheront « Travaillé » même plus tard hors-ligne.
          await PauseService.memoriserDebutService(
            employee['id'] as String,
            PauseService.instantDeConfiance().toIso8601String(),
          );
        }
        if (mounted) {
          // Pas d'identifiant serveur encore : le modal se comporte comme le
          // cas hors-ligne (pas de correction proposée depuis le modal).
          _afficherSucces(
            employee['first_name'],
            employee['last_name'],
            typePointage,
            estHorsLigne,
            employee,
            photoBytes,
            attendanceId: null,
          );
        }
        // ⏱ RETOUR À L'ACCUEIL — mesuré sur la frame où la confirmation
        //    apparaît. Budget de la conception validée : moins de 500 ms.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final ecoule = chrono.elapsedMilliseconds;
          MesurePerf.enregistrer('retour_accueil', ecoule);
          MesurePerf.enregistrer(
            'retour_accueil_hors_attente',
            ecoule - attenteEmployeMs,
          );
        });

        // ⏱ RETOUR OPTIMISTE — la chaîne lourde (ENREGISTREMENT, photo,
        //    traçabilité, synchronisation) tourne APRÈS la confirmation :
        //    c'est elle qui rendait la confirmation lente. Rien n'est
        //    perdu — chaque écriture reste idempotente (référence unique)
        //    et un échec est signalé dans les journaux, jamais masqué.
        unawaited(() async {
          try {
            String? pointageIdFinal = pointageId;
            if (!estHorsLigne) {
              try {
                pointageIdFinal =
                    await GeofencingService.enregistrerPointageAvecGeo(
                      employeeId: employee['id'],
                      enterpriseId: employee['enterprise_id'],
                      checkType: typePointage,
                      method: method,
                      position: _currentPosition,
                      verificationZone: _verificationZone,
                      clientRef: intentionPartagee,
                    );
              } catch (e) {
                print('⚠️ Enregistrement différé échoué : $e');
                pointageIdFinal = null;
              }
              if (pointageIdFinal == null) {
                // Repli : la file + la synchro automatique porteront le
                // geste. La référence unique garantit zéro doublon.
                await LocalDatabase.sauvegarderPointagePending(
                  employeeId: employee['id'],
                  enterpriseId: entrepriseSelectionnee!['id'],
                  checkType: typePointage,
                  method: method,
                  clientRef: intentionPartagee,
                  intention: intentionPartagee,
                );
                print(
                  '⚠️ Enregistrement direct impossible — pointage mis en file.',
                );
              }
            }
            if (photoBytes != null && pointageIdFinal != null) {
              await PhotoService.uploadEtEnregistrer(
                photoBytes: photoBytes,
                enterpriseId: entrepriseSelectionnee!['id'],
                employeeId: employee['id'],
                pointageId: pointageIdFinal,
              );
            }
            if (!estHorsLigne && pointageIdFinal != null) {
              // Traçabilité : comment le type a été décidé (le pointage, lui,
              // est déjà enregistré — sans conséquence si la base refuse).
              await SupabaseService.marquerPointage(
                attendanceId: pointageIdFinal,
                origine:
                    origineDecision == 'manuel_employe' ? 'manuel' : 'auto',
                raison: origineDecision,
                anomalie: anomalie,
              );
            }
            if (!estHorsLigne) {
              await SyncService.synchroniserPointages();
            }
            await _compterPointagesEnAttente();
          } catch (e) {
            print('⚠️ suite du pointage (arrière-plan) : $e');
          } finally {
            MesurePerf.enregistrer(
              'pointage_complet',
              chrono.elapsedMilliseconds,
            );
          }
        }());
      } else {
        if (mounted) _afficherErreur('Erreur lors de l\'enregistrement');
      }
    } catch (e) {
      if (mounted) _afficherErreur('Erreur inattendue : $e');
    } finally {
      // Quoi qu'il arrive — succès, erreur ou sortie anticipée — le verrou est
      // retiré : aucune tablette ne reste bloquée sur un pointage en cours.
      if (_pointageEnCoursPour == employee['id']) _pointageEnCoursPour = null;
    }
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  ⏸ CONCEPTION PAUSES VALIDÉE 22/11 — LES DIALOGUES FIGÉS
  // ═══════════════════════════════════════════════════════════════════════

  /// La pause ouverte de l'employé : l'état local (cette tablette) d'abord,
  /// le bandeau (pauses ouvertes ailleurs) ensuite. `null` = pas en pause.
  Future<Map<String, dynamic>?> _pauseDeLEmploye(String employeId) async {
    try {
      final etat = await PauseService.etatPause(employeId);
      if (etat != null && etat['debut'] != null) {
        return {
          'employee_id': employeId,
          'enterprise_id': etat['enterprise_id']?.toString(),
          'debut': etat['debut'] as String,
          'prevue_minutes': etat['prevue_minutes'],
          'prevue_etat': etat['prevue_etat'],
          'prevue_systeme': etat['prevue_systeme'],
          'prevue_jour': etat['prevue_jour'],
          'prevue_entree': etat['prevue_entree'],
          'prevue_revision_horaire': etat['prevue_revision_horaire'],
          'prevue_revision_parametres': etat['prevue_revision_parametres'],
          'prevue_cle_cache': etat['prevue_cle_cache'],
          'prevue_cache_verifiee': etat['prevue_cache_verifiee'],
        };
      }
      for (final p in _pausesOuvertes) {
        if (p['employee_id'] == employeId && p['debut'] != null) {
          return {
            'employee_id': employeId,
            'enterprise_id': entrepriseSelectionnee?['id']?.toString(),
            'debut': p['debut'] as String,
            'prevue_minutes': null,
          };
        }
      }
      // ⭐ Choix B (24/11) : pause ouverte depuis un AUTRE appareil — la
      //    lecture scopée par jeton la retrouve (la fonction réduite du
      //    bandeau n'expose plus d'identité). La personne vient de
      //    s'identifier : le jeton la désigne.
      final viaJeton = await PauseService.pauseOuverteJeton();
      if (viaJeton != null && viaJeton['debut'] != null) {
        return {
          'employee_id': employeId,
          'enterprise_id': entrepriseSelectionnee?['id']?.toString(),
          'debut': viaJeton['debut'].toString(),
          'prevue_minutes': viaJeton['prevue_minutes'],
          'motif': viaJeton['motif']?.toString(),
        };
      }
    } catch (e) {
      print('⚠️ _pauseDeLEmploye : $e');
    }
    return null;
  }

  /// « 2:05 » — une durée en heures:minutes, exactement comme dans les
  /// textes figés du fondateur (« depuis 2:05 », « prévue 1:30 »).
  String _dureeHM(Duration d) =>
      PauseService.dureeHM(d.inMinutes); // source unique (§3.9, testée)

  /// « Travaillé 3:16 » = présence − pauses de la journée, CALCULÉ sur les
  /// seules données connues de la tablette. `null` si le début de service est
  /// inconnu : le texte affiché OMET alors le décompte — jamais de valeur
  /// inventée. Le décompte complet arrivera avec `encheck_pauses_mes_pauses`
  /// (lot 2).
  Future<String?> _travailleDuJour(
    String employeId,
    DateTime maintenantUtc,
  ) async {
    try {
      final debut = await _chercherDebutService(employeId, maintenantUtc);
      if (debut == null) return null;
      final presence = maintenantUtc.difference(debut);
      if (presence.isNegative) return null;
      var pauses = Duration.zero;
      for (final p in await PauseService.pausesDuJour(employeId)) {
        final d = HeurePointage.instantDe(p['debut']);
        if (d == null) continue;
        final f = HeurePointage.instantDe(p['fin']) ?? maintenantUtc;
        final duree = f.difference(d);
        if (duree.isNegative) continue;
        pauses += duree;
      }
      final travaille = presence - pauses;
      if (travaille.isNegative) return null;
      return _dureeHM(travaille);
    } catch (e) {
      print('⚠️ _travailleDuJour : $e');
      return null;
    }
  }

  /// Le premier pointage « in » de la journée : la mémoire locale, puis les
  /// pointages en attente, puis l'historique serveur. `null` = inconnu.
  Future<DateTime?> _chercherDebutService(
    String employeId,
    DateTime maintenantUtc,
  ) async {
    try {
      final memorise = await PauseService.lireDebutService(employeId);
      if (memorise != null) return memorise;

      final jourNow = HeurePointage.jourDePointage({
        'check_time': maintenantUtc.toIso8601String(),
      });
      DateTime? debut;

      final pending = await LocalDatabase.getPointagesPendingParEmploye(
        employeId,
      );
      for (final p in pending) {
        if (p['check_type'] != 'in') continue;
        final t = HeurePointage.instant(p);
        if (t == null) continue;
        final jour = HeurePointage.jourDePointage({
          'check_time': t.toIso8601String(),
        });
        if (jour == jourNow && (debut == null || t.isBefore(debut))) debut = t;
      }

      if (debut == null && ConnectivityService.isOnline) {
        final histo = await SupabaseService.getHistoriquePointages(
          employeId,
          limite: 100,
        );
        for (final p in histo) {
          if (p['check_type'] != 'in') continue;
          final t = HeurePointage.instant(p);
          if (t == null) continue;
          final jour = HeurePointage.jourDePointage({
            'check_time': t.toIso8601String(),
          });
          if (jour == jourNow && (debut == null || t.isBefore(debut))) {
            debut = t;
          }
        }
      }

      if (debut != null) {
        await PauseService.memoriserDebutService(
          employeId,
          debut.toUtc().toIso8601String(),
        );
        return debut;
      }
    } catch (e) {
      print('⚠️ _chercherDebutService : $e');
    }
    return null;
  }

  /// Lit l'état complet de la prévision. Hors ligne, même un aperçu porteur
  /// des révisions et de l'entrée serveur est considéré périmé : il ne fournit
  /// jamais une durée sans lecture courante et contrôles de file.
  Future<Map<String, dynamic>> _previsionPauseDe(
    Map<String, dynamic> pause,
  ) async {
    final directBrut = pause['prevue_minutes'];
    final direct = directBrut is num ? directBrut.toInt() : null;
    final cle = pause['prevue_cle_cache'];
    final revisionHoraire = pause['prevue_revision_horaire'];
    final revisionParametres = pause['prevue_revision_parametres'];
    final jour = pause['prevue_jour'];
    final entree = pause['prevue_entree'];
    final employeId = pause['employee_id'];
    final entrepriseId = pause['enterprise_id'];
    final segments = cle is String ? cle.split('\u001f') : const <String>[];
    final cacheCoherent =
        pause['prevue_cache_verifiee'] == true &&
        pause['prevue_systeme'] == 'versionne' &&
        direct != null &&
        employeId is String &&
        entrepriseId is String &&
        jour is String &&
        entree is String &&
        revisionHoraire is Map &&
        revisionParametres is Map &&
        segments.length == 7 &&
        segments[1] == entrepriseId &&
        segments[2] == employeId &&
        segments[3] == jour &&
        segments[4] == entree &&
        segments[5] == '${revisionHoraire['type']}:${revisionHoraire['id']}' &&
        segments[6] ==
            '${revisionParametres['type']}:${revisionParametres['id']}';
    if (!ConnectivityService.isOnline) {
      return {
        'ok': false,
        'systeme': 'inconnu',
        'etat': 'indisponible',
        'trouvee': false,
        'verification':
            cacheCoherent
                ? 'cache_versionne_perime_possible'
                : (direct == null ? 'absente' : 'cache_perime'),
        if (cacheCoherent) 'cache_minutes': direct,
        if (cacheCoherent) 'cache_jour': jour,
        if (cacheCoherent) 'cache_revision_horaire': revisionHoraire,
        if (cacheCoherent) 'cache_revision_parametres': revisionParametres,
      };
    }
    // Les lignes du bandeau provenant d'un autre appareil n'exposent pas
    // toujours l'identité salarié : dans ce cas, aucune recherche élargie.
    if (employeId is! String ||
        employeId.isEmpty ||
        entrepriseId is! String ||
        entrepriseId.isEmpty) {
      return {
        'ok': false,
        'systeme': 'inconnu',
        'etat': 'inconnu',
        'trouvee': false,
        'verification': 'perimetre_absent',
      };
    }
    try {
      final res = await PauseService.pausePrevue(
        employeeId: employeId,
        enterpriseId: entrepriseId,
        mode: _kioskMode ? PauseLectureMode.borne : PauseLectureMode.salarie,
      );
      return {
        ...res,
        'verification':
            res['revisions_verifiees'] == true
                ? 'revisions_et_file_verifiees'
                : (res['systeme'] == 'ancien'
                    ? 'ancienne_lecture_non_versionnee'
                    : 'non_verifiee'),
      };
    } catch (_) {
      return {
        'ok': false,
        'systeme': 'inconnu',
        'etat': 'indisponible',
        'trouvee': false,
        'verification': 'erreur',
      };
    }
  }

  /// SORTIE pendant pause — texte FIGÉ (contrat) :
  /// « Vous êtes en pause depuis 2:05 (prévue 1:30). Terminer votre journée ?
  ///   Pause clôturée à 18:20 — Travaillé 3:16. »
  ///   [Rester travailler] [Terminer ma journée]
  /// ⭐ §3.7 : en zone SUSPECTE (durée > plafond), un 3e bouton
  ///   « Ma pause a duré moins longtemps » ouvre la correction bornée.
  /// Renvoie 'rester_travailler', 'terminer' ou 'moins_longue'. Une
  /// fermeture sans choix n'écrit rien (dialogue non disqualifiable).
  Future<String?> _dialogueSortiePendantPause(
    Map<String, dynamic> pause,
  ) async {
    final debut = HeurePointage.instantDe(pause['debut']);
    final maintenant = PauseService.instantDeConfiance();
    final depuis =
        debut == null ? '0:00' : _dureeHM(maintenant.difference(debut));
    final prevision = await _previsionPauseDe(pause);
    final minutesBrutes = prevision['minutes'];
    final prevue =
        prevision['trouvee'] == true && minutesBrutes is num
            ? minutesBrutes.toInt()
            : null;
    final cloture = PauseService.heureCourteDe(maintenant.toIso8601String());
    final travaille = await _travailleDuJour(
      pause['employee_id'] as String,
      maintenant,
    );

    final dureePrevue =
        prevue != null
            ? ' (prévue ${_dureeHM(Duration(minutes: prevue))})'
            : (prevision['etat'] == 'desactive' ||
                    prevision['planning_actif'] == false)
            ? ' (planning désactivé)'
            : prevision['etat'] == 'sans_pause'
            ? ' (aucune pause prévue)'
            : prevision['etat'] == 'repos'
            ? ' (jour de repos)'
            : prevision['etat'] == 'synchronisation'
            ? ' (pointages à synchroniser — horaire à vérifier)'
            : prevision['etat'] == 'indisponible'
            ? ' (réseau indisponible — horaire à vérifier)'
            : prevision['etat'] == 'session'
            ? ' (session invalide — horaire à vérifier)'
            : prevision['etat'] == 'inconnu'
            ? ' (horaire à vérifier)'
            : '';
    final bilan = travaille == null ? '' : ' — Travaillé $travaille';
    final texte =
        'Vous êtes en pause depuis $depuis$dureePrevue. '
        'Terminer votre journée ? '
        'Pause clôturée à $cloture$bilan.';

    // ⭐ Zone suspecte (§3.2/§3.7) : durée > plafond absolu (`encheck_seuil`).
    //    Seul ce cas ajoute le 3e bouton — jamais ailleurs.
    final entrepriseId = pause['enterprise_id'] as String?;
    final plafond = await PauseService.plafondPause(entrepriseId ?? '');
    final dureeMin = debut == null ? 0 : maintenant.difference(debut).inMinutes;
    final suspecte = dureeMin > plafond;

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: Theme.of(ctx).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            content: Text(
              texte,
              style: TextStyle(
                fontSize: 16,
                color: Theme.of(ctx).textTheme.bodyLarge?.color,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'rester_travailler'),
                child: const Text('Rester travailler'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, 'terminer'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: EnCheckColors.terreChaude,
                  foregroundColor: EnCheckColors.blanc,
                ),
                child: const Text('Terminer ma journée'),
              ),
              if (suspecte)
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'moins_longue'),
                  child: const Text(
                    'Ma pause a duré moins longtemps',
                    style: TextStyle(color: EnCheckColors.terreChaude),
                  ),
                ),
            ],
          ),
    );
  }

  /// « Ma pause a duré moins longtemps » (§3.7, zone suspecte UNIQUEMENT) :
  /// l'employé choisit la fin RÉELLE de sa pause, bornée entre le début de
  /// la pause et maintenant. La correction est TRACÉE (journal
  /// `correction: true` + fin différente du tap) et jamais bloquante.
  /// Renvoie la fin choisie, ou `null` = annulé (aucune écriture).
  Future<DateTime?> _dialogueCorrectionPause(Map<String, dynamic> pause) async {
    final debut = HeurePointage.instantDe(pause['debut']);
    final maintenant = PauseService.instantDeConfiance();
    if (debut == null || !maintenant.isAfter(debut)) return null;
    final totalMin = maintenant.difference(debut).inMinutes;
    if (totalMin < 1) return null;
    final entrepriseId = pause['enterprise_id'] as String?;
    final plafond = await PauseService.plafondPause(entrepriseId ?? '');
    // Proposition par défaut : la fin qui reste dans le plafond connu —
    // l'employé glisse ensuite jusqu'à sa fin réelle.
    var minutesChoisies = totalMin < plafond ? totalMin : plafond;
    if (minutesChoisies < 1) minutesChoisies = 1;

    return showDialog<DateTime>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            final finChoisie = debut.add(
              Duration(minutes: minutesChoisies.round()),
            );
            return AlertDialog(
              backgroundColor: Theme.of(ctx).cardColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: const Text('Fin réelle de la pause'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Pause commencée à '
                    '${PauseService.heureCourteDe(debut.toIso8601String())}. '
                    'Glissez la fin réelle — entre le début et maintenant.',
                    style: TextStyle(
                      fontSize: 14,
                      color: Theme.of(ctx).textTheme.bodyMedium?.color,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Fin choisie : '
                    '${PauseService.heureCourteDe(finChoisie.toIso8601String())} '
                    '(durée ${_dureeHM(finChoisie.difference(debut))})',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: EnCheckColors.terreChaude,
                    ),
                  ),
                  Slider(
                    value: minutesChoisies.toDouble(),
                    min: 1,
                    max: totalMin.toDouble(),
                    divisions: totalMin > 1 ? totalMin - 1 : 1,
                    onChanged:
                        (v) => setLocal(() => minutesChoisies = v.round()),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Annuler'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, finChoisie),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: EnCheckColors.terreChaude,
                    foregroundColor: EnCheckColors.blanc,
                  ),
                  child: const Text("C'est la bonne heure"),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// ARRIVÉE pendant pause (pause oubliée) — texte FIGÉ (contrat) :
  /// « Vous êtes en pause depuis 16:42. Reprendre le service ? »
  ///   [Rester en pause] [Reprendre le service]
  /// Renvoie 'rester_en_pause' ou 'reprendre'.
  Future<String?> _dialogueArriveePendantPause(
    Map<String, dynamic> pause,
  ) async {
    final debut = HeurePointage.instantDe(pause['debut']);
    final maintenant = PauseService.instantDeConfiance();
    final depuis =
        debut == null ? '0:00' : _dureeHM(maintenant.difference(debut));

    final texte = 'Vous êtes en pause depuis $depuis. Reprendre le service ?';

    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: Theme.of(ctx).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            content: Text(
              texte,
              style: TextStyle(
                fontSize: 16,
                color: Theme.of(ctx).textTheme.bodyLarge?.color,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'rester_en_pause'),
                child: const Text('Rester en pause'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, 'reprendre'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: EnCheckColors.succes,
                  foregroundColor: EnCheckColors.blanc,
                ),
                child: const Text('Reprendre le service'),
              ),
            ],
          ),
    );
  }

  // ═══════════════════════════════════════════════════════════════════════
  //  ⏱ DIAGNOSTIC DE VITESSE — appui long sur la carte « AUJOURD'HUI »
  // ═══════════════════════════════════════════════════════════════════════

  Future<void> _afficherDiagnosticPerf() async {
    final resumes = await MesurePerf.tousLesResumes();
    if (!mounted) return;
    showDialog(
      context: context,
      builder:
          (ctx) => AlertDialog(
            backgroundColor: Theme.of(ctx).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Text('Diagnostic de vitesse'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Mesures locales réelles de cette tablette '
                    '(les 100 dernières par ligne). Objectif du retour à '
                    'l\'accueil : moins de ${MesurePerf.budgetRetourAccueilMs} ms.',
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  if (resumes.isEmpty)
                    const Text(
                      'Pas encore de mesure : faites un pointage.',
                      style: TextStyle(fontSize: 13),
                    )
                  else
                    for (final r in resumes) ...[
                      Text(
                        '${r['nom']} (n=${r['n']})',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'p50 ${r['p50']} ms · p95 ${r['p95']} ms · max ${r['max']} ms',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                    ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await MesurePerf.reinitialiser();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('RÉINITIALISER'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('FERMER'),
              ),
            ],
          ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // ✅ DIALOG SUCCÈS PIN/QR
  // ═══════════════════════════════════════════════════════════

  String? _getEmployeeScheduleInfo() {
    if (_employeeSchedule == null) return null;
    if (_employeeSchedule!['use_custom_hours'] == true) {
      final start =
          _employeeSchedule!['custom_start_time']?.toString().substring(0, 5) ??
          '--:--';
      final end =
          _employeeSchedule!['custom_end_time']?.toString().substring(0, 5) ??
          '--:--';
      return '$start - $end';
    }
    if (_employeeSchedule!['work_schedules'] != null) {
      final schedule = _employeeSchedule!['work_schedules'];
      final start =
          schedule['start_time']?.toString().substring(0, 5) ?? '--:--';
      final end = schedule['end_time']?.toString().substring(0, 5) ?? '--:--';
      return '${schedule['name'] ?? 'Planning'} ($start - $end)';
    }
    return null;
  }

  // ═══════════════════════════════════════════════════════════
  // ⛔ LIVRAISON 21 — « DÉJÀ POINTÉ » : le second geste n'écrit rien
  // ═══════════════════════════════════════════════════════════

  /// Montre à l'employé le pointage qui vient d'être fait, et n'enregistre RIEN.
  ///
  /// C'est le pendant exact, côté application, du déclencheur posé en base
  /// (livraison 20) : au lieu de laisser la base signaler après coup une paire
  /// à 9 secondes d'intervalle, l'application empêche la seconde ligne
  /// d'exister. L'employé comprend ce qui s'est passé, rien n'est perdu.
  void _afficherDejaPointe(
    Map<String, dynamic> employee,
    Map<String, dynamic> dernierPointage,
    int ecartSecondes,
  ) {
    final estEntree = dernierPointage['check_type'] == 'in';
    final heure = HeurePointage.heureDePointage(dernierPointage);
    final secondes =
        ecartSecondes <= 1 ? '1 seconde' : '$ecartSecondes secondes';

    showDialog(
      context: context,
      barrierDismissible: true,
      builder:
          (context) => AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: Row(
              children: [
                const Icon(
                  Icons.timer_outlined,
                  color: EnCheckColors.terreChaude,
                  size: 30,
                ),
                const SizedBox(width: 10),
                const Text(
                  'DÉJÀ POINTÉ',
                  style: TextStyle(
                    color: EnCheckColors.terreChaude,
                    fontWeight: FontWeight.w300,
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Bonjour ${employee['first_name']} ${employee['last_name']}',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                    color: Theme.of(context).textTheme.bodyLarge?.color,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Votre ${estEntree ? 'arrivée' : 'départ'} de $heure a bien été '
                  'enregistrée, il y a $secondes.',
                  style: TextStyle(
                    color: Theme.of(context).textTheme.bodyMedium?.color,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Rien n\'a été ajouté : un second pointage à moins d\'une minute '
                  'n\'est jamais pris en compte.',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).textTheme.bodySmall?.color,
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('FERMER'),
              ),
            ],
          ),
    );
  }

  void _afficherSucces(
    String prenom,
    String nom,
    String type,
    bool horsLigne,
    Map<String, dynamic> employee,
    Uint8List? photoBytes, {

    /// Identifiant du pointage côté serveur. Sans lui, aucune correction
    /// n'est proposée (cas du hors-ligne : le pointage n'existe pas encore
    /// sur le serveur, il attend dans la file d'attente locale).
    String? attendanceId,
  }) {
    // 🧭 Checklist : le premier pointage est fait.
    ChecklistService.marquerPremierPointage();
    _memoriserEtatPointage(type, horsLigne);
    unawaited(
      AnnonceVocaleService.instance.annoncerSucces(
        prenom: prenom,
        typePointage: type,
      ),
    );
    final estEntree = type == 'in';
    final horaires = _getEmployeeScheduleInfo();

    // ⭐ §2.5 : retour automatique à l'accueil après 8 s quand l'option est
    // active. Le timer ne touche jamais un autre dialogue.
    BuildContext? dialogueContext;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        dialogueContext = context;
        return AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Row(
            children: [
              Icon(
                estEntree ? Icons.login : Icons.logout,
                color: EnCheckColors.succes,
                size: 30,
              ),
              const SizedBox(width: 10),
              Text(
                estEntree ? 'Arrivée' : 'Départ',
                style: const TextStyle(
                  color: EnCheckColors.succes,
                  fontWeight: FontWeight.w300,
                  letterSpacing: 2,
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (photoBytes != null) ...[
                  Center(
                    child: Container(
                      width: 100,
                      height: 130,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: EnCheckColors.succes,
                          width: 3,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: Image.memory(photoBytes, fit: BoxFit.cover),
                      ),
                    ),
                  ),
                  const SizedBox(height: 15),
                ],
                Text(
                  'Bonjour $prenom $nom',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w500,
                    color: Theme.of(context).textTheme.bodyLarge?.color,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Pointage enregistré à $heureActuelle',
                  style: TextStyle(
                    color: Theme.of(context).textTheme.bodyMedium?.color,
                  ),
                ),
                if (_verificationZone != null &&
                    _verificationZone!['is_within_zone'] != null) ...[
                  const SizedBox(height: 15),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: (_verificationZone!['is_within_zone'] == true
                              ? EnCheckColors.succes
                              : EnCheckColors.erreur)
                          .withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color:
                            _verificationZone!['is_within_zone'] == true
                                ? EnCheckColors.succes
                                : EnCheckColors.erreur,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _verificationZone!['is_within_zone'] == true
                              ? Icons.location_on
                              : Icons.location_off,
                          color:
                              _verificationZone!['is_within_zone'] == true
                                  ? EnCheckColors.succes
                                  : EnCheckColors.erreur,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _verificationZone!['is_within_zone'] == true
                              ? 'Dans la zone autorisée'
                              : 'Hors zone',
                          style: TextStyle(
                            color:
                                _verificationZone!['is_within_zone'] == true
                                    ? EnCheckColors.succes
                                    : EnCheckColors.erreur,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (horaires != null) ...[
                  const SizedBox(height: 15),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: EnCheckColors.terreChaude.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.schedule,
                          color: EnCheckColors.terreChaude,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Vos horaires',
                                style: TextStyle(
                                  color: EnCheckColors.terreChaude,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                horaires,
                                style: const TextStyle(
                                  color: EnCheckColors.terreChaude,
                                  fontSize: 14,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (horsLigne) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: EnCheckColors.terreChaude.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.wifi_off,
                          color: EnCheckColors.terreChaude,
                          size: 20,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Sauvegardé hors-ligne.\nSera synchronisé automatiquement.',
                            style: TextStyle(
                              color: EnCheckColors.terreChaude,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            BoutonPersonneSuivante(
              actif: _personneSuivanteActive,
              onRetourAuPointage: _ouvrirPointagePourPersonneSuivante,
            ),
            // L'employé peut corriger son propre type. La base limite la
            // fenêtre à 30 minutes et garde la trace : l'admin verra dans la
            // page Pointages que ce pointage a été modifié.
            if (attendanceId != null)
              TextButton(
                onPressed: () {
                  _timerPersonneSuivante?.cancel();
                  _demanderCorrectionType(attendanceId, employee, type);
                },
                child: const Text(
                  'CORRIGER',
                  style: TextStyle(
                    color: EnCheckColors.terreChaude,
                    letterSpacing: 2,
                  ),
                ),
              ),
            TextButton(
              onPressed: () {
                _timerPersonneSuivante?.cancel();
                _ouvrirHistoriqueDepuisModale(context, employee);
              },
              child: Text(
                'HISTORIQUE',
                style: TextStyle(
                  color: Theme.of(context).textTheme.bodyLarge?.color,
                  letterSpacing: 2,
                ),
              ),
            ),
            TextButton(
              onPressed: () => _revenirAuPointageApresSucces(context),
              child: const Text(
                'FERMER',
                style: TextStyle(
                  color: EnCheckColors.terreChaude,
                  letterSpacing: 2,
                ),
              ),
            ),
          ],
        );
      },
    );
    if (_personneSuivanteActive) {
      _timerPersonneSuivante?.cancel();
      _timerPersonneSuivante = Timer(const Duration(seconds: 8), () {
        if (!mounted || !_personneSuivanteActive) return;
        final ctx = dialogueContext;
        if (ctx == null) return;
        final route = ModalRoute.of(ctx);
        if (route != null && route.isCurrent) {
          Navigator.of(ctx).pop();
          _reinitialiserApresPointage();
        }
      });
    }
  }

  /// Ouvre directement le même parcours d'identification que celui choisi
  /// (PIN, QR ou visage), au lieu de revenir seulement au tableau d'accueil.
  void _ouvrirPointagePourPersonneSuivante() {
    _timerPersonneSuivante?.cancel();
    if (!mounted) return;
    _reinitialiserApresPointage();

    // Le bouton ferme d'abord la fenêtre de succès. Attendre la prochaine
    // frame garantit que sa route est retirée avant d'empiler l'identification.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      debugPrint(
        '➡️ Personne suivante : ouverture du parcours '
        '$_dernierSensActionPointage ($_modeAccueilChoisi)',
      );
      unawaited(_ouvrirActionPointage(_dernierSensActionPointage));
    });
  }

  /// Ferme le dialogue de résultat et affiche de nouveau l'accueil du
  /// pointage, prêt à identifier la personne suivante.
  void _revenirAuPointageApresSucces(BuildContext dialogueContext) {
    _timerPersonneSuivante?.cancel();
    if (!mounted) return;
    Navigator.of(dialogueContext, rootNavigator: true).pop();
    _reinitialiserApresPointage();
  }

  /// Retour à l'accueil après un pointage : champs nettoyés, aucun changement
  /// de logique métier (partagé par [FERMER] et le retour automatique).
  void _reinitialiserApresPointage() {
    _timerPersonneSuivante?.cancel();
    if (!mounted) return;
    setState(() {
      numeroMatricule = '';
      codePin = '';
      afficherPin = false;
      _showFacePointage = false;
      _showFaceEnrollment = false;
      _showScanner = false;
      _showPhotoScanner = false;
      _employeeEnAttente = null;
      _modeSelectionne = null;
      _intention = 'pointage';
      _kioskPhase = 'pointage';
      _gpsVerifie = false;
      _currentPosition = null;
      _verificationZone = null;
    });
  }

  // ═══════════════════════════════════════════════════════════
  // ❌ ERREURS
  // ═══════════════════════════════════════════════════════════

  void _afficherErreurGeofencing(Map<String, dynamic> verification) {
    showDialog(
      context: context,
      builder:
          (context) => AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Row(
              children: [
                Icon(Icons.location_off, color: EnCheckColors.erreur, size: 30),
                SizedBox(width: 10),
                Text(
                  'HORS ZONE',
                  style: TextStyle(
                    color: EnCheckColors.erreur,
                    fontWeight: FontWeight.w300,
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
            content: Text(
              verification['message'] ?? 'Vous êtes hors de la zone autorisée',
              style: TextStyle(
                color: Theme.of(context).textTheme.bodyLarge?.color,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text(
                  'COMPRIS',
                  style: TextStyle(
                    color: EnCheckColors.terreChaude,
                    letterSpacing: 2,
                  ),
                ),
              ),
            ],
          ),
    );
  }

  void _afficherErreur(String message) {
    showDialog(
      context: context,
      builder:
          (context) => AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Row(
              children: [
                Icon(
                  Icons.error_outline,
                  color: EnCheckColors.erreur,
                  size: 30,
                ),
                SizedBox(width: 10),
                Text(
                  'ERREUR',
                  style: TextStyle(
                    color: EnCheckColors.erreur,
                    fontWeight: FontWeight.w300,
                    letterSpacing: 2,
                  ),
                ),
              ],
            ),
            content: Text(
              message,
              style: TextStyle(
                color: Theme.of(context).textTheme.bodyLarge?.color,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  setState(() => codePin = '');
                },
                child: const Text(
                  'RÉESSAYER',
                  style: TextStyle(
                    color: EnCheckColors.terreChaude,
                    letterSpacing: 2,
                  ),
                ),
              ),
            ],
          ),
    );
  }
}
