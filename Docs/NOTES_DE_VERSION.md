# Notes de version

## 1.0.0+10 (mise à jour du 2026-11-04)

- **Barre de relance** après « Tout lancer » : elle avance étape par étape (serveur, base, IA, modèle d'IA) et n'affiche « Tout est prêt » que lorsque l'ajout d'un mot fonctionne vraiment. Elle apparaît aussi si l'application est ouverte pendant que le PC démarre.
- Version web : plus d'écran « Le serveur ne répond pas » pendant la relance (il fallait tout relancer).
- Mots ajoutés juste après une relance : ils ne sont plus bloqués 5 minutes par les fiches reprises en même temps (recherches de paroles limitées, nouveaux mots servis en premier).
- APK : `lyrics-vocab.apk` (arm64, 18,6 Mo), SHA-256 `ce324b83146577c08f98ed800175af9e94b5084aad98cdd7974689c30a930097`.

## 1.0.0 (mise à jour du 2026-10-30)

- Réglages → PC : **Tout couper / Tout lancer** remplace « Mettre en pause / Relancer l'IA ». Tout couper arrête l'IA, la base et le serveur ; un petit veilleur reste pour pouvoir tout relancer depuis le téléphone, même à distance. Le raccourci du bureau fait de même.
- Pendant l'arrêt : consultation des mots déjà sur le téléphone ; la synchronisation reprend à la relance.

## 1.0.0 (mise à jour du 2026-10-22)

- **Mode pause** (Réglages → PC, propriétaire) : l'IA du PC s'arrête (environ 6 Go libérés), l'application reste consultable ; ajout de mots et exercices à la reprise.
- Raccourci du bureau « Lyrics & Vocab — marche-arrêt » : arrête ou relance tout.
- Accès depuis Internet par Tailscale Funnel (adresse fixe) ; niveau des phrases aussi sur l'écran des révisions.

## 1.0.0 (mise à jour du 2026-10-20)

- Réglages → Révisions → **Niveau des phrases** : facile, moyen, difficile (migration `0007`, consigne `exercice-v2`). Les phrases préparées à l'avance sont réécrites au nouveau niveau.
- Dictée Android : cause de l'échec affichée, nouvel essai automatique, variante d'anglais installée.
- Backend et tunnel relancés automatiquement (toutes les 5 min) s'ils s'arrêtent.

## 1.0.0 (mise à jour du 2026-10-14)

**Notifications**
- Réglages → Notifications → **Configurer** : intervalle au choix (15 min à 24 h), plage horaire, notification d'essai.
- Tirage du mot corrigé : tous les mots de la bibliothèque sortent (avant : la moitié au plus quand leur nombre était pair).
- Téléphone : reprogrammation immédiate après un changement de réglage ; jusqu'à 300 notifications programmées (3 jours).
- Web et iPhone : notifications Web Push (`VAPID_FICHIER`, migration `0006`, dépendances `cryptography` et `http-ece`).

**Corrections**
- Export (web) : par la synchronisation, plus de refus au-delà de 60 mots ; copie confirmée par un bouton « Copier ».
- Révisions (web) : une réponse non reçue par le PC est renvoyée automatiquement (même identifiant, comptée une fois) ; la réponse en attente part dès que la page est masquée.
- Page de lancement iPhone : le code est vérifié ; un code refusé est redemandé.
- Fiche du mot : une coupure passagère n'interrompt plus le suivi du remplissage.
- Révisions du jour : la barre d'espace écrit dans la réponse au lieu de déclencher un raccourci.

## 1.0.0 — 2026-10-12

Première version complète du MVP.

**Backend**
- API REST sous `/api` : mots, extraits, révisions, exercices, artistes, réglages, synchronisation, santé, quotas, erreurs récentes.
- Enrichissement en tâche de fond : extraits Musixmatch (artistes préférés puis repli), traduction DeepL, explication Ollama ; cache, quotas, disjoncteur, réessais.
- SM-2 adapté (intervalles 1 et 3 jours), jour local avec heure de changement de jour.
- Synchronisation : push idempotent par `op_id`, pull par curseur `server_seq`, fusion des doublons.
- Sert la PWA avec les en-têtes de cache (`no-cache` pour l'amorce), compression gzip, limite de débit, journaux JSON avec rotation.

**Migrations**
- `0001` : schéma initial (tables, index partiels, séquence `seq_sync`, déclencheurs, ligne de réglages). Réversible.

**Application**
- PWA et APK Flutter : choix des artistes, révisions du jour (rappel et exercice), fiche, bibliothèque, ajout, réglages.
- Android : hors-ligne d'abord (Hive), file d'actions, liste « À examiner », notifications locales.

**Empreinte de l'APK publié** : à renseigner (`Get-FileHash`) à chaque publication.
