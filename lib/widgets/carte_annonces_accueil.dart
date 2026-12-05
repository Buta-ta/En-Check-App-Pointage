import 'package:flutter/material.dart';

import '../theme/accueil_palette.dart';
import '../theme/app_theme.dart';

/// Icône d'accès aux annonces publiques actives de l'entreprise.
/// Elle n'est montée que lorsqu'il existe au moins une annonce.
class BoutonAnnoncesAccueil extends StatelessWidget {
  const BoutonAnnoncesAccueil({
    super.key,
    required this.nombre,
    required this.palette,
    required this.onPressed,
  });

  final int nombre;
  final AccueilPalette palette;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final compteur = nombre > 9 ? '9+' : '$nombre';
    final libelle =
        'Annonces, $nombre ${nombre == 1 ? 'annonce active' : 'annonces actives'}';
    return Semantics(
      button: true,
      label: libelle,
      onTap: onPressed,
      child: ExcludeSemantics(
        child: Tooltip(
          message: 'Annonces',
          child: SizedBox(
            width: 48,
            height: 48,
            child: Material(
              color: palette.surface.withOpacity(0.94),
              shape: const CircleBorder(),
              elevation: 2,
              child: InkWell(
                onTap: onPressed,
                customBorder: const CircleBorder(),
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Icon(Icons.campaign_rounded,
                        color: palette.primaire, size: 23),
                    Positioned(
                      top: -2,
                      right: -3,
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 17,
                          minHeight: 17,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: palette.primaire,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: palette.surface, width: 1.5),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          compteur,
                          style: TextStyle(
                            color: palette.surPrimaire,
                            fontSize: 9,
                            height: 1,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Icône « borne » de l'accueil — elle n'est montée QUE quand la borne a une
/// notification à porter (à activer, refusée, état non vérifié). Sa couleur
/// suit l'état de la borne et une pastille signale la notification. Le tap
/// ouvre le dialogue de gestion unique (notification + réglage de la borne).
class BoutonBorneAccueil extends StatelessWidget {
  const BoutonBorneAccueil({
    super.key,
    required this.etat,
    required this.message,
    required this.palette,
    required this.onPressed,
  });

  /// 'aActiver' | 'refusee' | 'inconnu' | 'ok' | 'bailBientot' | 'bailExpire'
  /// — la même table d'états que l'ancien bandeau, dont les textes font foi
  /// (textes figés), plus les deux états d'alerte de bail.
  final String etat;
  final String message;
  final AccueilPalette palette;
  final VoidCallback onPressed;

  Color get _couleurEtat {
    switch (etat) {
      case 'ok':
        return Colors.green;
      case 'refusee':
        return EnCheckColors.erreur;
      case 'aActiver':
        return Colors.indigo;
      case 'bailExpire':
        return EnCheckColors.erreur;
      case 'bailBientot':
        return EnCheckColors.terreChaude;
      default:
        return EnCheckColors.terreChaude;
    }
  }

  @override
  Widget build(BuildContext context) {
    final couleur = _couleurEtat;
    return Semantics(
      button: true,
      label: message,
      onTap: onPressed,
      child: ExcludeSemantics(
        child: Tooltip(
          message: message,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Material(
              color: palette.surface.withOpacity(0.94),
              shape: const CircleBorder(),
              elevation: 2,
              child: InkWell(
                onTap: onPressed,
                customBorder: const CircleBorder(),
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    Icon(etat == 'ok' ? Icons.laptop_mac : Icons.laptop,
                        color: couleur, size: 23),
                    Positioned(
                      top: 2,
                      right: 2,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: couleur,
                          shape: BoxShape.circle,
                          border: Border.all(color: palette.surface, width: 1.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
