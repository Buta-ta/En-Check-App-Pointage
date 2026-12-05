// lib/services/version_borne_service.dart
// Point d'entrée unique : la vraie mesure dans le navigateur (PWA Chrome),
// le stub honnête partout ailleurs — même patron que web_camera_widget_provider
// (sans cela, `flutter build apk` tente de compiler le code web et casse).

export 'version_borne_service_stub.dart'
    if (dart.library.js_interop) 'version_borne_service_web.dart'
    if (dart.library.html) 'version_borne_service_web.dart';
