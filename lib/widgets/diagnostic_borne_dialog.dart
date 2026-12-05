// lib/widgets/diagnostic_borne_dialog.dart
// Self-diagnostic de la borne : un tap ouvre la liste des vérifications
// (réseau, version/cache, caméra, stockage, bail). Chaque ligne affiche une
// mesure réelle ou « non vérifié » — jamais de faux « OK ».

import 'package:flutter/material.dart';

import '../services/version_borne_service.dart';

Future<void> afficherDiagnosticBorne(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const DiagnosticBorneDialog(),
  );
}

class DiagnosticBorneDialog extends StatefulWidget {
  const DiagnosticBorneDialog({super.key});

  @override
  State<DiagnosticBorneDialog> createState() => _DiagnosticBorneDialogState();
}

class _DiagnosticBorneDialogState extends State<DiagnosticBorneDialog> {
  Map<String, dynamic>? _resultats;
  bool _enCours = true;

  static const List<Map<String, String>> _libelles = [
    {'cle': 'reseau', 'titre': 'Réseau / serveur'},
    {'cle': 'version', 'titre': 'Version et cache'},
    {'cle': 'cache', 'titre': 'Cache local'},
    {'cle': 'camera', 'titre': 'Caméra'},
    {'cle': 'stockage', 'titre': 'Stockage'},
    {'cle': 'bail', 'titre': 'Bail de borne'},
  ];

  @override
  void initState() {
    super.initState();
    _relancer();
  }

  Future<void> _relancer() async {
    setState(() => _enCours = true);
    final resultats = await VersionBorneService.diagnostiquer();
    if (!mounted) return;
    setState(() {
      _resultats = resultats;
      _enCours = false;
    });
  }

  Icon _iconePour(String etat) {
    switch (etat) {
      case 'ok':
        return const Icon(Icons.check_circle, color: Colors.green, size: 20);
      case 'attention':
        return const Icon(Icons.warning_amber_rounded,
            color: Colors.orange, size: 20);
      case 'echec':
        return const Icon(Icons.cancel, color: Colors.red, size: 20);
      default:
        return const Icon(Icons.help_outline, color: Colors.grey, size: 20);
    }
  }

  @override
  Widget build(BuildContext context) {
    final nouvelleVersion =
        (_resultats?['version']?['etat'] == 'attention') ?? false;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Row(
        children: [
          Icon(Icons.build_circle_outlined),
          SizedBox(width: 10),
          Text('Diagnostic de la borne', style: TextStyle(fontSize: 17)),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: _enCours
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final libelle in _libelles)
                      if (_resultats?[libelle['cle']] != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _iconePour(_resultats![libelle['cle']]['etat']
                                  as String),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(libelle['titre']!,
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700)),
                                    const SizedBox(height: 2),
                                    Text(
                                      _resultats![libelle['cle']]['detail']
                                          as String,
                                      style: const TextStyle(
                                          fontSize: 12, height: 1.35),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    const SizedBox(height: 8),
                    Text(
                      'Version compilée : ${VersionBorneService.versionBuild}',
                      style:
                          const TextStyle(fontSize: 11.5, color: Colors.grey),
                    ),
                    if (nouvelleVersion) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () =>
                              VersionBorneService.actualiserApplication(),
                          icon: const Icon(Icons.refresh, size: 18),
                          label: const Text('Actualiser l\'application'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.indigo,
                            foregroundColor: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: _enCours ? null : _relancer,
          child: const Text('Relancer'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}
