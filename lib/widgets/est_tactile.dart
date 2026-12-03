/// Détection « appareil tactile » — version native (non web).
///
/// Sur mobile/tablette native, l'app utilise déjà tout l'écran : la coque
/// décorative n'est jamais construite (le test `bureauWeb` est faux).
bool get estAppareilTactile => false;
