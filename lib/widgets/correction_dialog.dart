// lib/widgets/correction_dialog.dart
// « Signaler une erreur de pointage » : la demande est traçable (écrite par
// RPC scopée session, journalisée) et suivie (statut + réponse affichés).
// Sans session, on le dit honnêtement — jamais de saisie qui partirait nulle part.

import 'package:flutter/material.dart';

import '../services/correction_service.dart';
import '../theme/app_theme.dart';

Future<void> afficherCorrectionDialog(BuildContext context,
    {DateTime? jourInitial}) {
  return showDialog<void>(
    context: context,
    builder: (_) => CorrectionDialog(jourInitial: jourInitial),
  );
}

class CorrectionDialog extends StatefulWidget {
  const CorrectionDialog({super.key, this.jourInitial});

  final DateTime? jourInitial;

  @override
  State<CorrectionDialog> createState() => _CorrectionDialogState();
}

class _CorrectionDialogState extends State<CorrectionDialog> {
  late DateTime _jour;
  String _type = 'entree_manquante';
  final _heureCtrl = TextEditingController();
  final _detailCtrl = TextEditingController();
  bool _envoiEnCours = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    final maintenant = DateTime.now();
    final propose = widget.jourInitial ?? maintenant;
    // Jamais de demande pour le futur (la même règle que le serveur).
    _jour = propose.isAfter(maintenant)
        ? DateTime(maintenant.year, maintenant.month, maintenant.day)
        : DateTime(propose.year, propose.month, propose.day);
  }

  @override
  void dispose() {
    _heureCtrl.dispose();
    _detailCtrl.dispose();
    super.dispose();
  }

  String _formatJour(DateTime j) {
    const jours = [
      'Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'
    ];
    const mois = [
      'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
      'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'
    ];
    return '${jours[j.weekday - 1]} ${j.day} ${mois[j.month - 1]} ${j.year}';
  }

  Future<void> _choisirJour() async {
    final maintenant = DateTime.now();
    final choisi = await showDatePicker(
      context: context,
      initialDate: _jour,
      firstDate: DateTime(maintenant.year, maintenant.month - 3),
      lastDate: DateTime(maintenant.year, maintenant.month, maintenant.day),
    );
    if (choisi != null) {
      setState(() => _jour =
          DateTime(choisi.year, choisi.month, choisi.day));
    }
  }

  Future<void> _envoyer() async {
    final heure = _heureCtrl.text.trim();
    if (heure.isNotEmpty && !RegExp(r'^\d{1,2}[:h]\d{2}$').hasMatch(heure)) {
      setState(() => _message =
          'Heure proposée : format attendu HH:MM (facultatif).');
      return;
    }
    final detail = _detailCtrl.text.trim();
    if (detail.isEmpty) {
      setState(() => _message = 'Décrivez le problème en une phrase.');
      return;
    }
    setState(() {
      _envoiEnCours = true;
      _message = null;
    });
    String? heureNormalisee;
    if (heure.isNotEmpty) {
      heureNormalisee = heure.replaceFirst('h', ':');
      if (heureNormalisee.length == 4) {
        heureNormalisee = '0$heureNormalisee';
      }
    }
    final res = await CorrectionService.demander(
      jour: _jour,
      type: _type,
      heureProposee: heureNormalisee,
      detail: detail,
    );
    if (!mounted) return;
    setState(() => _envoiEnCours = false);
    if (res['ok'] == true) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Demande envoyée — elle sera examinée.'),
          backgroundColor: EnCheckColors.succes,
        ),
      );
      return;
    }
    final erreur = res['erreur'];
    setState(() {
      _message = erreur == 'session'
          ? 'Session requise : identifiez-vous d\'abord (QR ou matricule).'
          : erreur == 'champs'
              ? 'Demande incomplète : vérifiez les champs.'
              : 'Envoi impossible pour l\'instant (réseau ?) — réessayez.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Row(
        children: [
          Icon(Icons.flag_outlined, color: EnCheckColors.terreChaude),
          SizedBox(width: 10),
          Text('Signaler une erreur de pointage',
              style: TextStyle(fontSize: 16)),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Jour concerné ───────────────────────────────────────
              const Text('Jour concerné',
                  style:
                      TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                onPressed: _choisirJour,
                icon: const Icon(Icons.event, size: 16),
                label: Text(_formatJour(_jour),
                    style: const TextStyle(fontSize: 13)),
              ),
              const SizedBox(height: 12),

              // ── Type de problème ────────────────────────────────────
              const Text('Type de problème',
                  style:
                      TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              DropdownButtonFormField<String>(
                value: _type,
                items: [
                  for (final t in CorrectionService.typesDemande)
                    DropdownMenuItem(
                      value: t,
                      child: Text(CorrectionService.libelleType(t),
                          style: const TextStyle(fontSize: 13)),
                    ),
                ],
                onChanged: _envoiEnCours
                    ? null
                    : (v) => setState(() => _type = v ?? _type),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),

              // ── Heure proposée (facultatif) ─────────────────────────
              TextField(
                controller: _heureCtrl,
                enabled: !_envoiEnCours,
                decoration: const InputDecoration(
                  labelText: 'Heure proposée (facultatif, HH:MM)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),

              // ── Détail ──────────────────────────────────────────────
              TextField(
                controller: _detailCtrl,
                enabled: !_envoiEnCours,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Ce qui s\'est passé',
                  hintText: 'Ex. : je suis parti à 17:00 mais la sortie '
                      'n\'a pas été enregistrée.',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (_message != null) ...[
                const SizedBox(height: 10),
                Text(_message!,
                    style: const TextStyle(
                        fontSize: 12, color: EnCheckColors.erreur)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed:
              _envoiEnCours ? null : () => Navigator.of(context).pop(),
          child: const Text('ANNULER'),
        ),
        ElevatedButton(
          onPressed: _envoiEnCours ? null : _envoyer,
          style: ElevatedButton.styleFrom(
            backgroundColor: EnCheckColors.terreChaude,
            foregroundColor: EnCheckColors.blanc,
          ),
          child: _envoiEnCours
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: EnCheckColors.blanc),
                )
              : const Text('ENVOYER'),
        ),
      ],
    );
  }
}
