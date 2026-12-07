import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/version_borne_service.dart';

/// Page de chargement plein écran : une vraie page (opaque, qui couvre tout),
/// dans un style brutalisme adouci — double trait de feutre (bordure +
/// contour décalé), ombres dures, couleurs douces — avec le visuel choisi
/// le 7/12 (toute l'équipe, sereine et diverse, avec la borne En-Check) et
/// le message « Merci d'avoir choisir En-Check ».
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

  /// Quand l'app est prête derrière, la page reste opaque et sort en fondu
  /// (une page, jamais une surimpression transparente).
  final bool superpose;

  /// Page d'attente sans animation d'entrée, utilisé pendant le chargement.
  final bool statique;

  /// Temps de maintien après l'animation : le temps de voir et lire la page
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
    // La page reste affichée le temps de la lire, puis sort en fondu.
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
    // Brutalisme adouci : crème et encre, ombres dures, traits de feutre doubles.
    final background = dark ? const Color(0xFF1B1A17) : const Color(0xFFF5F2E9);
    final encre = dark ? const Color(0xFFF1EDE4) : const Color(0xFF1D1C1B);
    final carte = dark ? const Color(0xFF262420) : const Color(0xFFFFFDF6);
    final ombre = dark ? const Color(0xFF000000) : encre;

    return IgnorePointer(
      ignoring: widget.superpose,
      child: Scaffold(
        // Une VRAIE page : opaque dans tous les cas (la sortie se fait en
        // fondu, jamais en découvrant l'app derrière pendant le chargement).
        backgroundColor: background,
        body: SafeArea(
          child: Center(
          child: LayoutBuilder(builder: (context, constraints) {
            final compact = constraints.maxWidth < 360 || constraints.maxHeight < 560;
            // Le visuel reste entier : on borne sa largeur ET sa hauteur pour
            // ne jamais déborder, même sur les petits écrans. L'image choisie
            // est en format paysage (1120×625).
            const ratioImage = 1120 / 625;
            final imageW = math
                .min(
                  math.min(520.0, constraints.maxWidth - 56),
                  (constraints.maxHeight - (compact ? 215 : 255)) * ratioImage,
                )
                .clamp(210.0, 520.0)
                .toDouble();
            final imageH = imageW / ratioImage;
            return AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = reduceMotion || widget.statique ? 1.0 : _controller.value;
                final reveal = reduceMotion
                    ? 1.0
                    : Curves.easeOutCubic.transform(((t - .10) / .55).clamp(0.0, 1.0).toDouble());
                // Sortie : en fin de maintien, la page sort en fondu.
                final opaciteSortie = widget.superpose && _maintienFini ? 0.0 : 1.0;
                return AnimatedOpacity(
                  opacity: opaciteSortie,
                  duration: const Duration(milliseconds: 250),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                  children: [
                    // Le visuel dans son cadre : trait de feutre épais, second
                    // trait décalé, ombre dure (signature brutaliste adoucie).
                    Opacity(
                      opacity: reveal,
                      child: Transform.translate(
                        offset: Offset(0, 10 * (1 - reveal)),
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: carte,
                            borderRadius: BorderRadius.circular(26),
                            border: Border.all(color: encre, width: 2),
                            boxShadow: [
                              BoxShadow(
                                color: ombre.withOpacity(dark ? .55 : 1),
                                offset: const Offset(7, 7),
                                blurRadius: 0,
                              ),
                            ],
                          ),
                          child: Container(
                            padding: const EdgeInsets.all(3),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: encre, width: 3),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: SizedBox(
                                width: imageW,
                                height: imageH,
                                child: Image.asset(
                                  'assets/images/loading_equipe.jpg',
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    // Le message, dans sa pastille (double trait + ombre dure).
                    Opacity(
                      opacity: reveal,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 10),
                        decoration: BoxDecoration(
                          color: carte,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: encre, width: 2.5),
                          boxShadow: [
                            BoxShadow(
                              color: ombre.withOpacity(dark ? .55 : 1),
                              offset: const Offset(4, 4),
                              blurRadius: 0,
                            ),
                          ],
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 5),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: encre, width: 1.5),
                          ),
                          child: Text(
                            'Merci d\'avoir choisir En-Check',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: compact ? 13.5 : 15,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              color: encre,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Opacity(
                      opacity: reveal,
                      child: Transform.translate(
                        offset: Offset(0, 7 * (1 - reveal)),
                        child: Text('En-Check', style: TextStyle(
                          color: encre, fontSize: compact ? 30 : 35,
                          fontWeight: FontWeight.w800, letterSpacing: -.7,
                        )),
                      ),
                    ),
                    SizedBox(height: compact ? 11 : 15),
                    AnimatedOpacity(
                      opacity: widget.chargementLong ? 1 : 0,
                      duration: const Duration(milliseconds: 220),
                      child: Text('Chargement…', style: TextStyle(
                        color: encre.withOpacity(.62), fontSize: 14,
                        fontWeight: FontWeight.w700,
                      )),
                    ),
                    const SizedBox(height: 4),
                    // État honnête : la version réellement compilée dans l'app.
                    Opacity(
                      opacity: reveal * .55,
                      child: Text(
                        'Version ${VersionBorneService.versionBuild}',
                        style: TextStyle(
                          color: encre.withOpacity(.5), fontSize: 10.5,
                        ),
                      ),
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
