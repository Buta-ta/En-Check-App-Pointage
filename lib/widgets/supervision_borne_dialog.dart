// lib/widgets/supervision_borne_dialog.dart
// « Supervision des bornes » : la liste de l'entreprise vue depuis une
// borne authentifiée (scopée jeton de borne côté serveur) — appareil, état,
// en ligne / dernière synchro / version / batterie, fin de bail. Jamais de
// secret ni de jeton affiché. Les états sont dérivés de dates et de mesures
// reçues : « en ligne » = dernier rapport dans les 5 minutes (côté serveur).

import 'package:flutter/material.dart';

import '../services/borne_service.dart';
import '../theme/app_theme.dart';

Future<void> afficherSupervisionBornes(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (_) => const SupervisionBornesDialog(),
  );
}

class SupervisionBornesDialog extends StatefulWidget {
  const SupervisionBornesDialog({super.key});

  @override
  State<SupervisionBornesDialog> createState() =>
      _SupervisionBornesDialogState();
}

class _SupervisionBornesDialogState extends State<SupervisionBornesDialog> {
  bool _chargement = true;
  String? _erreur;
  List<Map<String, dynamic>> _bornes = [];

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    final res = await BorneService.supervision();
    if (!mounted) return;
    if (res['ok'] == true) {
      final bornes = (res['bornes'] as List).cast<Map<String, dynamic>>();
      bornes.sort((a, b) {
        final u = _urgence(b).compareTo(_urgence(a));
        return u != 0 ? u : '${a['cree_le']}'.compareTo('${b['cree_le']}');
      });
      setState(() {
        _chargement = false;
        _bornes = bornes;
      });
    } else {
      setState(() {
        _chargement = false;
        _erreur = res['erreur']?.toString() ?? 'Supervision indisponible.';
      });
    }
  }

  static String _dateCourte(String? iso) {
    if (iso == null || iso.isEmpty) return '—';
    final d = DateTime.tryParse(iso);
    if (d == null) return '—';
    final l = d.toLocal();
    final jj = l.day.toString().padLeft(2, '0');
    final mm = l.month.toString().padLeft(2, '0');
    final h = l.hour.toString().padLeft(2, '0');
    final min = l.minute.toString().padLeft(2, '0');
    return '$jj/$mm $h:$min';
  }

  /// État dérivé, jamais supposé : révoquée prouvée, bail expiré prouvé,
  /// sinon « Active » (les dates sont celles du serveur).
  static (String, Color) _etatBorne(Map<String, dynamic> b) {
    if (b['revoque_le'] != null) return ('Révoquée', const Color(0xFFB3261E));
    final expire = DateTime.tryParse('${b['expire_le'] ?? ''}');
    if (expire != null && !DateTime.now().toUtc().isBefore(expire)) {
      return ('Bail expiré', const Color(0xFF8A6D1F));
    }
    return ('Active', const Color(0xFF2E7D32));
  }

  /// Niveau d'urgence pour le tri : les cas à traiter remontent en tête.
  static int _urgence(Map<String, dynamic> b) {
    var score = 0;
    final expire = DateTime.tryParse('${b['expire_le'] ?? ''}');
    if (expire != null) {
      final reste = expire.difference(DateTime.now().toUtc());
      if (reste.isNegative) {
        score += 3;
      } else if (reste < const Duration(hours: 24)) {
        score += 2;
      }
    }
    final batterie = (b['batterie_pct'] as num?)?.toInt();
    if (batterie != null && batterie < 20) score += 2;
    if (b['en_ligne'] != true) score += 1;
    return score;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Row(
        children: [
          Icon(Icons.router_outlined, color: EnCheckColors.terreChaude),
          SizedBox(width: 10),
          Text('Supervision des bornes', style: TextStyle(fontSize: 16)),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: _chargement
            ? const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: CircularProgressIndicator(
                      color: EnCheckColors.terreChaude),
                ),
              )
            : _erreur != null
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_erreur!,
                          style: const TextStyle(
                              fontSize: 13, color: EnCheckColors.erreur)),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _charger,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Réessayer'),
                      ),
                    ],
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _bornes.isEmpty
                              ? 'Aucune borne enregistrée pour cette entreprise.'
                              : '${_bornes.length} borne${_bornes.length > 1 ? 's' : ''} '
                                  'enregistrée${_bornes.length > 1 ? 's' : ''}.',
                          style: const TextStyle(
                              fontSize: 12,
                              color: EnCheckColors.texteSecondaire),
                        ),
                        const SizedBox(height: 10),
                        for (final b in _bornes)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _LigneBorne(b: b),
                          ),
                      ],
                    ),
                  ),
      ),
      actions: [
        TextButton(
          onPressed: _chargement ? null : _charger,
          child: const Text('Actualiser'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fermer'),
        ),
      ],
    );
  }
}

class _LigneBorne extends StatelessWidget {
  const _LigneBorne({required this.b});

  final Map<String, dynamic> b;

  @override
  Widget build(BuildContext context) {
    final (etat, couleur) = _SupervisionBornesDialogState._etatBorne(b);
    final device = (b['device_id'] ?? '—').toString();
    final enLigne = b['en_ligne'] == true;
    final version = (b['version_app'] ?? '').toString();
    final batterie = (b['batterie_pct'] as num?)?.toInt();
    final expire = DateTime.tryParse('${b['expire_le'] ?? ''}');
    String alerteBail = '';
    Color alerteCouleur = couleur;
    if (expire != null) {
      final reste = expire.difference(DateTime.now().toUtc());
      if (reste.isNegative) {
        alerteBail = 'Bail expiré — renouvellement à faire.';
        alerteCouleur = const Color(0xFFB3261E);
      } else if (reste < const Duration(hours: 24)) {
        alerteBail =
            'Bail expire dans moins de 24 h (${_SupervisionBornesDialogState._dateCourte(b['expire_le']?.toString())}).';
        alerteCouleur = const Color(0xFF8A6D1F);
      }
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: couleur.withOpacity(0.35)),
        color: couleur.withOpacity(0.06),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.laptop, size: 15),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  device,
                  style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'JetBrainsMono'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: couleur.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: couleur.withOpacity(0.35)),
                ),
                child: Text(etat,
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: couleur)),
              ),
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: (enLigne ? const Color(0xFF2E7D32) : Colors.grey)
                      .withOpacity(0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                      color: (enLigne ? const Color(0xFF2E7D32) : Colors.grey)
                          .withOpacity(0.35)),
                ),
                child: Text(enLigne ? 'En ligne' : 'Hors ligne',
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: enLigne
                            ? const Color(0xFF2E7D32)
                            : const Color(0xFF787570))),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Version : ${version.isEmpty ? 'non rapportée' : version}'
            '  ·  Batterie : ${batterie == null ? 'non vérifiée' : '$batterie %'}',
            style: const TextStyle(
                fontSize: 11, color: EnCheckColors.texteSecondaire),
          ),
          const SizedBox(height: 2),
          Text(
            'Dernière synchro : ${_SupervisionBornesDialogState._dateCourte(b['derniere_synchro']?.toString())}'
            '  ·  Fin de bail : ${_SupervisionBornesDialogState._dateCourte(b['expire_le']?.toString())}',
            style: const TextStyle(
                fontSize: 11, color: EnCheckColors.texteSecondaire),
          ),
          if (alerteBail.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              '⚠ $alerteBail',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: alerteCouleur),
            ),
          ],
        ],
      ),
    );
  }
}
