import 'dart:html' as html;

/// Détection « appareil tactile » — version web.
///
/// `navigator.maxTouchPoints > 0` distingue une tablette (Chrome, ChromeOS,
/// écran tactile) d'un ordinateur à pointeur souris, même quand la plateforme
/// annoncée est « linux » ou « windows ». C'est le garde-fou de la décision
/// du 6/11 : la coque décorative ne doit jamais rétrécir l'interface sur un
/// appareil tactile.
bool get estAppareilTactile =>
    (html.window.navigator.maxTouchPoints ?? 0) > 0;
