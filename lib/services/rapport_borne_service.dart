// lib/services/rapport_borne_service.dart
// Point d'entrée unique : la vraie mesure dans le navigateur (PWA Chrome),
// le stub honnête partout ailleurs — même patron que version_borne_service
// (sans cela, `flutter build apk` tente de compiler le code web et casse).

export 'rapport_borne_service_stub.dart'
    if (dart.library.js_interop) 'rapport_borne_service_web.dart'
    if (dart.library.html) 'rapport_borne_service_web.dart';
