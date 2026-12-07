import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Splash Flutter léger : un seul mouvement, sans dépendance ni attente imposée.
/// Le visuel est la scène choisie le 7/12 : à gauche les mauvaises pratiques
/// (cahier papier, messagerie) épinglées en rouge, à droite la borne En-Check
/// épinglée en verte.
class EcranDemarrage extends StatefulWidget {
  const EcranDemarrage({
    super.key,
    this.chargementLong = false,
    this.superpose = false,
    this.statique = false,
    this.maintien = const Duration(milliseconds: 2000),
    this.onAnimationComplete,
  });

  final bool chargementLong;

  /// Quand l'app est prête, le splash devient une surimpression non bloquante.
  final bool superpose;

  /// Écran d'attente avec le visuel seul, utilisé après l'animation de démarrage.
  final bool statique;

  /// Temps de maintien après l'animation : le temps de voir et lire le visuel
  /// avant de passer à l'app (demande du 7/12 : « retarde le un peu »).
  final Duration maintien;

  final VoidCallback? onAnimationComplete;

  @override
  State<EcranDemarrage> createState() => _EcranDemarrageState();
}

class _EcranDemarrageState extends State<EcranDemarrage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Timer? _timerMaintien;
  Timer? _timerSortie;
  bool _maintienFini = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1050),
    );
    if (widget.statique) {
      _controller.value = 1;
    } else {
      _controller
        ..addStatusListener(_onAnimationStatus)
        ..forward();
    }
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    if (widget.maintien <= Duration.zero) {
      widget.onAnimationComplete?.call();
      return;
    }
    // Le visuel reste affiché le temps de le lire, puis sort en fondu.
    _timerMaintien = Timer(widget.maintien, () {
      if (!mounted) return;
      setState(() => _maintienFini = true);
      _timerSortie = Timer(const Duration(milliseconds: 260), () {
        if (mounted) widget.onAnimationComplete?.call();
      });
    });
  }

  @override
  void dispose() {
    _timerMaintien?.cancel();
    _timerSortie?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? const Color(0xFF121312) : const Color(0xFFF5F2E9);
    final ink = dark ? const Color(0xFFEEEBE4) : const Color(0xFF1D1C1B);
    final accent = const Color(0xFF3A686D);

    return IgnorePointer(
      ignoring: widget.superpose,
      child: Scaffold(
        backgroundColor: widget.superpose ? Colors.transparent : background,
        body: SafeArea(
          child: Center(
          child: LayoutBuilder(builder: (context, constraints) {
            final compact = constraints.maxWidth < 360 || constraints.maxHeight < 560;
            // Le visuel reste entier : on borne sa largeur ET sa hauteur pour
            // ne jamais déborder, même sur les petits écrans.
            final imageW = math
                .min(
                  math.min(420.0, constraints.maxWidth - 32),
                  (constraints.maxHeight - (compact ? 150 : 190)).clamp(180.0, 420.0),
                )
                .toDouble();
            return AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = reduceMotion || widget.statique ? 1.0 : _controller.value;
                final reveal = reduceMotion
                    ? 1.0
                    : Curves.easeOutCubic.transform(((t - .10) / .55).clamp(0.0, 1.0).toDouble());
                final contact = reduceMotion ? 0.0 : ((t - .30) / .14).clamp(0.0, 1.0).toDouble();
                // Sortie : en surimpression, le fondu ne se joue qu'à la fin
                // du maintien — le visuel reste lisible tout le temps voulu.
                final opaciteSortie = widget.superpose && _maintienFini ? 0.0 : 1.0;
                return AnimatedOpacity(
                  opacity: opaciteSortie,
                  duration: const Duration(milliseconds: 250),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                  children: [
                    // La scène choisie : mauvaises pratiques (rouge) à gauche,
                    // borne En-Check (verte) à droite.
                    SizedBox(
                      width: imageW,
                      height: imageW,
                      child: Stack(alignment: Alignment.center, children: [
                        if (contact > 0 && contact < 1)
                          Container(
                            width: imageW + 26 * (1 - contact),
                            height: imageW + 26 * (1 - contact),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(26),
                              border: Border.all(
                                  color: accent.withOpacity((1 - contact) * .40), width: 2),
                            ),
                          ),
                        Opacity(
                          opacity: reveal,
                          child: Transform.translate(
                            offset: Offset(0, 10 * (1 - reveal)),
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: [BoxShadow(
                                  color: accent.withOpacity(dark ? .22 : .13),
                                  blurRadius: 26,
                                  spreadRadius: 1,
                                )],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(18),
                                child: Image.asset(
                                  'assets/images/loading_comparatif.jpg',
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ]),
                    ),
                    const SizedBox(height: 14),
                    Opacity(
                      opacity: reveal,
                      child: Transform.translate(
                        offset: Offset(0, 7 * (1 - reveal)),
                        child: Text('En-Check', style: TextStyle(
                          color: ink, fontSize: compact ? 26 : 30,
                          fontWeight: FontWeight.w700, letterSpacing: -.7,
                        )),
                      ),
                    ),
                    SizedBox(height: compact ? 11 : 16),
                    AnimatedOpacity(
                      opacity: widget.chargementLong ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      child: Text('Chargement…', style: TextStyle(
                        color: ink.withOpacity(.62), fontSize: 14,
                      )),
                    ),
                  ],
                  ),
                );
              },
            );
          }),
          ),
        ),
      ),
    );
  }
}
