# Brief — Supervision des bornes : côté app admin (En-Check)

Destinataire : l'IA dev qui travaille sur **En-Check** (app admin/gérant).
Émetteur : l'équipe de l'app pointage (bornes). Toute la partie **serveur est
déjà faite et mesurée** ; il ne reste que **l'écran côté admin**.

## Le contexte en une phrase

Un parc de tablettes sans visibilité = des pannes découvertes par les
employés. Le gérant doit voir, depuis son app admin : **en ligne / dernière
synchro / version / batterie** par borne, plus les **alertes de bail**.

## Ce qui existe déjà (ne rien refaire)

### Côté serveur (déployé et testé sur le projet `en-check`)

| Fonction | Appelée par | Ce qu'elle fait |
|---|---|---|
| `encheck_bornes_etat(p_enterprise_id uuid)` | **l'app admin (VOUS)** | liste les bornes de l'entreprise : `device_id`, `cree_le`, `expire_le` (fin de bail), `revoque_le`, `dernier_heartbeat`, `version_app`, `derniere_synchro`, `batterie_pct`, `en_ligne` (bool dérivé = dernier rapport < 5 min). Garde : connecté + (`is_super_admin()` ou `admin_has_access_to_enterprise(entreprise)`). |
| `encheck_bornes_lister()` | superadmin (MFA `aal2`) | toutes les bornes, toutes entreprises (garde `encheck_borne_admin_guard`). |
| `encheck_bornes_compter(p_enterprise_id)` | superadmin | compteurs total/actives. |
| `encheck_borne_creer` / `encheck_borne_revoquer` / `encheck_borne_secret_renouveler` / `encheck_borne_supprimer` | superadmin (MFA) | gestion du parc (identifiants `bs1_` présentés une seule fois). |

La télémétrie est **remplie automatiquement** par chaque tablette (rapport
toutes les 5 minutes : version, dernière synchro, batterie) — vous n'avez
rien à collecter, seulement à **afficher**.

### Côté app pointage (déjà fait, ne pas dupliquer)

- l'écran « Supervision des bornes » **dans la tablette elle-même** (modale
  de gestion de la borne) : liste de l'entreprise avec les mêmes indicateurs ;
- l'**alerte d'expiration du bail** sur la borne (pastille d'accueil + modale
  + « Renouveler maintenant » avec guidage identifiant/secret) ;
- les textes de l'app pointage sont **figés** (contrat) : ne jamais les
  reprendre en les reformulant.

## Ce que vous avez à faire (app admin)

1. **Écran « Bornes »** (rubrique de l'entreprise, ou dans l'écran existant
   de gestion des appareils si vous en avez un) : appeler
   `encheck_bornes_etat(p_enterprise_id)` et afficher une ligne par borne ;
2. **Colonnes** : appareil (`device_id`), état (Révoquée / Bail expiré /
   Active — dérivé de `revoque_le` et `expire_le`), **En ligne** (`en_ligne` :
   vert si vrai, « Hors ligne depuis … » sinon avec `dernier_heartbeat`),
   **Version** (`version_app`, afficher « non rapportée » si vide),
   **Batterie** (`batterie_pct`, afficher « non vérifiée » si NULL — ne JAMAIS
   inventer une valeur), **Dernière synchro** (`derniere_synchro`),
   **Fin de bail** (`expire_le`) ;
3. **Alertes de bail** (priorité à la demande) : pastille orange
   « Bail expire dans moins de 24 h » et rouge « Bail expiré » (quand
   `expire_le` est passé) — remonter ces cas en tête de liste ;
4. **Actions superadmin** (si vous gérez déjà les appareils) : les fonctions
   `encheck_borne_creer` / `_revoquer` / `_secret_renouveler` / `_supprimer`
   existent, protégées MFA (`encheck_borne_admin_guard`). Le secret `bs1_`
   n'est **jamais** stocké côté client ni affiché une fois créé.

## Contrats et garde-fous (à respecter scrupuleusement)

- **Ne pas modifier la base** pour cet écran : tout est prêt. Si une donnée
  manque, demandez-la (une fonction dédiée sera ajoutée du côté app pointage).
- **Ne jamais afficher** `secret_hash`, `jeton_hash`, ni aucun secret.
- `batterie_pct` ou `version_app` NULL = « non vérifié / non rapportée » —
  **jamais supposés** (règle des mesures honnêtes de tout le projet).
- La lecture `en_ligne` vient déjà calculée ; ne pas refaire le calcul avec
  un autre seuil (5 minutes, côté serveur).
- Le rôle `anon` doit **garder** le droit de lecture sur `enterprises`
  (contrat de l'écran de connexion par code de la tablette — un commentaire
  le rappelle sur la table). Ne pas le révoquer.

## Une question ouverte pour vous

Si le gérant doit pouvoir **relancer ou retirer une borne** depuis l'app
admin, dites-le : les fonctions correspondantes existent côté serveur et
seront exposées selon le niveau de droit que vous voudrez (simple gérant vs
superadmin MFA).
