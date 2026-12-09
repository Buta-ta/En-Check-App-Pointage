import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Action de succès facultative : ferme le résultat puis demande au parent
/// d'ouvrir à nouveau la page d'identification de pointage.
class BoutonPersonneSuivante extends StatelessWidget {
  const BoutonPersonneSuivante({
    super.key,
    required this.actif,
    required this.onRetourAuPointage,
  });

  final bool actif;
  final VoidCallback onRetourAuPointage;

  @override
  Widget build(BuildContext context) {
    if (!actif) return const SizedBox.shrink();

    return ElevatedButton(
      key: const Key('pointage-personne-suivante'),
      onPressed: () {
        Navigator.of(context, rootNavigator: true).pop();
        onRetourAuPointage();
      },
      style: ElevatedButton.styleFrom(
        backgroundColor: EnCheckColors.succes,
        foregroundColor: EnCheckColors.blanc,
      ),
      child: const Text('Personne suivante'),
    );
  }
}
