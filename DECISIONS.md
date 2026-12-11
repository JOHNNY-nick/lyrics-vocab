# Décisions et écarts au cahier des charges

Ce fichier liste les choix faits pendant le développement là où le cahier des charges laissait un doute, et chaque écart volontaire (AGT-02, AGT-15, DES-33, DES-38). Format : question, choix, raison.

## Organisation du dépôt

| Date | Question | Choix | Raison |
| --- | --- | --- | --- |
| 2026-10-12 | Emplacement du dépôt (ENV-04 : `C:/lyrics-vocab/depot`) | Le dépôt est développé dans le dossier courant ; il se clone ou se copie tel quel dans `C:/lyrics-vocab/depot`. Les scripts utilisent `C:/lyrics-vocab` par défaut (paramètre `-Racine`). | Ne pas imposer de déplacement pendant le développement. |
| 2026-10-12 | Dossier `docs` | Le dossier s'appelle `Docs` (il existait déjà ; Windows ne distingue pas la casse). Les planches sont copiées sans modification dans `Docs/design` (DES-31). | Conserver le dossier fourni. |
| 2026-10-12 | Tests du backend | Dans `backend/app/tests` (annexe 1). La base de test est un PostgreSQL éphémère lancé par `pgserver` (PostgreSQL 16 embarqué, installé par pip) ; `TEST_DATABASE_URL` permet d'utiliser une autre base (cas de l'intégration continue). | Les tests d'intégration exigent un vrai PostgreSQL (index partiels, déclencheurs, JSONB) ; aucun PostgreSQL n'était lancé sur le PC. |

## Dépendances ajoutées (AGT-12)

| Paquet | Où | Raison | Compatible web |
| --- | --- | --- | --- |
| `tzdata` | backend | `zoneinfo` n'a pas de base de fuseaux sur Windows. | — |
| `pgserver` | backend (tests) | PostgreSQL embarqué pour les tests d'intégration. | — |
| `black`, `ruff` | backend (qualité) | Formatage et analyse (34.2, QUAL-06). | — |
| `unorm_dart` | app | NFKC et NFD en Dart (normalisation identique au Python, ALG-01 ; recherche sans accents). | oui (Dart pur) |
| `flutter_timezone` | app | Nom IANA du fuseau pour l'en-tête `X-Fuseau` (ALG-15). | oui |
| `timezone` | app | Programmation des notifications à l'heure locale (dépendance de `flutter_local_notifications`). | oui |
| `uuid` | app | UUID créés par le client (BDD-04). | oui |
| `intl`, `flutter_localizations` | app | Dates en français (I18N-01). | oui |
| `web` | app | Rechargement de la PWA après mise à jour (PWA-07), isolé par import conditionnel. | oui |

## Données et API

| Question | Choix | Raison |
| --- | --- | --- |
| Révisions faites hors-ligne enchaînées (répondre à A crée B sur le téléphone, puis répondre à B) | `revision.repondre` accepte en plus `mot_id` et `nouvelle_revision_id` ; `mot.creer` accepte `revision_id`. Le serveur crée la révision suivante avec l'identifiant fourni par l'appareil. `POST /api/revisions/{id}/reponse` accepte aussi `nouvelle_revision_id`. | Sans cela, la deuxième réponse hors-ligne vise une révision inconnue du serveur et serait rejetée (REV-T05, SYN-T01). |
| Réponse visant un mot fusionné (SYN-22, CLI-03) | Si `revision_id` est inconnu, le serveur utilise `mot_id`, résolu au besoin via le résultat de `mot.creer` stocké dans `sync_op` (`id_local` → `mot_id`), puis la révision planifiée du mot conservé. | ETA-03 : les réponses sont rattachées au mot conservé, même si elles arrivent dans le même lot que la fusion. |
| Identifiant de l'exercice (18.5) | L'identifiant renvoyé par `POST /api/exercices` est celui de la révision planifiée ; la phrase et la référence sont stockées dans `phrase_source` et `reference_en`, le verdict de `/evaluer` dans `verdict`, `verdict_repli`, `explication_verdict`. | Le schéma (17.4) n'a pas de table d'exercice ; le client envoie ensuite la réponse sur ce même identifiant. |
| Contenu de `GET /api/revisions/dues` | Ajout de `jour`, `prochaine_date`, `serie` et, par item, `explication`, `source_explication`, `extrait`. | L'écran a besoin de l'état vide (« Prochaine révision »), de la pastille « Série de N jours » et du contenu révélé sans requête supplémentaire. |
| Liste des artistes suggérés (H.3) | Nouvelle route `GET /api/artistes/suggestions` : les 15 artistes du design, avec photo Genius quand elle est disponible ; liste de secours embarquée dans l'application. | La liste doit être « fournie par le serveur » mais aucune route n'était au catalogue. |
| Codes d'erreur supplémentaires | `revision_introuvable` (404), `identifiant_deja_utilise` (409), `requete_trop_grande` (413), `limite_requetes` (429), `parametre_invalide` et `reponse_invalide` (422). | Cas prévus par le texte (API-38, API-06, SEC-12, 18.3, 18.4) sans code au tableau C.4. |
| `/api/health` | Champs ajoutés : `version_client_min` (CL-32), `alerte_disque` (CL-28), `apk` (AND-18, lu dans `APK_DIR/version.json`), `derniere_sauvegarde` et `alerte_sauvegarde` (SAV-05, lu dans `BACKUP_DIR/derniere_reussie.txt`). | Exigences qui demandent ces informations sans préciser leur transport. |
| Bornage de la date de réponse (G.6, SYN-31) | Vers le futur : au plus 24 h après l'heure du serveur. Vers le passé : la date proposée est gardée, mais jamais avant la création de la révision. Tout bornage est journalisé. | Un bornage strict à −24 h décalerait les échéances des révisions faites pendant plusieurs jours sans PC (E2E-03, SYN-T05). La protection contre une horloge en retard reste assurée par la date de création. |
| Réponse sur une révision déjà faite par un autre appareil | Rejet `revision_deja_repondue` (API-38), l'opération va dans « À examiner » ; le pull suivant remplace l'état local. | API-38 est explicite ; G.6 (« toutes les réponses sont conservées ») reste vrai pour les réponses enchaînées du même appareil. |
| Révision planifiée d'un mot supprimé | `deleted_at` renseigné et statut `ignoree`. | BDD-08 (deleted_at) et 19.2 (ignoree). |
| Idempotence de `POST /api/revisions/{id}/reponse` | Le résultat est aussi stocké dans `sync_op` : le rejeu renvoie exactement le même résultat avec `statut = deja_applique`. | API-26 « même résultat ». |
| Curseur de synchronisation | Le curseur serveur est le plus grand `server_seq` des cinq tables. Limite connue : une transaction longue validée après une plus récente pourrait être sautée ; sans conséquence en usage mono-utilisateur (transactions de quelques millisecondes). | 17.5 ; usage personnel. |
| Série de jours | Calculée en Python (fuseau `zoneinfo`) à partir des heures de réponse, pas en SQL. | Ne dépend pas de la base de fuseaux de PostgreSQL. |
| Pastille « Argot » (43.6) | Affichée si l'explication ou la traduction contient « argot » (sans négation). Aucune colonne ajoutée. | Le schéma n'a pas de champ argot ; le prompt demande d'indiquer l'argot. |
| Mot recréé après suppression (CAC-02) | Traduction, explication et extraits de l'ancien mot sont recopiés sur le nouveau. | Aucun appel externe pour un terme déjà enrichi. |
| Reprise des enrichissements (ENR-03) | Au démarrage : tous les mots `en_attente`/`en_cours` (aucun n'est réellement en cours après un redémarrage). À chaque synchronisation : ceux bloqués depuis plus de 10 minutes, plus jusqu'à 20 fiches incomplètes (échec, partiel hors « aucun extrait », « aucun extrait » de plus de 7 jours). | 19.1 et IA-22. |
| Fuseau du PC (ALG-15) | Paramètre `FUSEAU_PC` (défaut `Europe/Paris`) plutôt qu'une détection automatique du fuseau Windows. | La conversion Windows → IANA demanderait une dépendance de plus ; à régler une fois dans le `.env`. |
| Limitation de débit (SEC-12) | Par en-tête `X-Appareil-Id`, sinon par adresse ; `/api/health` et `/api/sync/*` sont exclus. | « hors synchronisation » ; la santé est interrogée souvent par les clients. |

## Services externes et IA

| Question | Choix | Raison |
| --- | --- | --- |
| Musixmatch (à confirmer, phase 03) | `artist.search` pour obtenir `musixmatch_id` (mémorisé), `track.search` (par artiste ou `q_lyrics`), `track.lyrics.get`. 402/429 = quota ; 401/403 = indisponible. | Points de départ de 38.1. Le texte partiel du plan gratuit et sa mention de licence sont nettoyés (MAT-15). |
| DeepL | Adresse gratuite si la clé finit par `:fx`, sinon l'adresse Pro ; cible `EN-US` pour la phrase de référence (FR → EN). | DeepL refuse `EN` comme langue cible. |
| Détection du français (IA-11) | Heuristique par mots outils français/anglais et accents. | « détection simple ». |
| Injection de consigne (IA-20, IA-T05) | En plus de la délimitation `<reponse>…</reponse>`, une réponse contenant des mots de consigne (« ignore », « instructions », « réponds correct », « verdict »…) est évaluée par le repli par mots-clés, sans appel à l'IA. | Un modèle de 8 milliards de paramètres peut suivre une consigne malgré la délimitation ; le repli garantit que le verdict n'est pas forcé. |
| Modèle Ollama | `llama3.1:8b` reste la valeur par défaut (IA-01). Ce modèle n'est pas encore téléchargé sur le PC (seuls `llama3.2:3b`, `qwen3-coder:30b`, `qwen3.8:27b` le sont) : `ollama pull llama3.1:8b` fait partie des tâches humaines. | IA-01. |

## Application Flutter

| Question | Choix | Raison |
| --- | --- | --- |
| Préférences locales sur le web | Une boîte Hive `prefs` (IndexedDB sur le web) garde `appareil_id` et l'indicateur de premier lancement sur les deux plateformes. | L'onboarding ne doit s'afficher qu'une fois (US-01), aussi sur PC. |
| Bouton « Annuler » d'une réponse (REV-15, 27.2 point 6) | La carte suivante s'affiche tout de suite ; un bandeau « Réponse enregistrée — Annuler » reste 5 s ; la réponse n'est envoyée qu'à la fin du délai. Annuler revient sur la carte. | REV-15 est respecté sans imposer 5 s d'attente entre chaque carte (sessions de 2 à 5 minutes, 1.4). |
| Bouton fermer de la session, retour et menu « … » de la fiche | Posés en surimpression dans le coin haut droit de l'en-tête coloré, sans décaler les éléments du design. Pendant une session, la pastille « Série de N jours » n'est pas affichée (elle l'est sur l'accueil des révisions et sur le récapitulatif de la planche) pour laisser la place au bouton fermer. | Le design ne montre pas ces boutons (exigés par 27.2 et 43.6 point 8) ; DES-38 : approcher au plus près sans simplifier l'écran. |
| Menu de tri de la bibliothèque (27.5) | Icône de tri à droite, dans le champ de recherche. | Placée dans la rangée des filtres, elle masquait la pastille « Acquis » à 390 px. |
| Interlignes des titres | `titreEcran` et `titreMot` utilisent l'interligne naturel de la police ; le titre de l'écran des artistes garde 1,1. | DES-33 : les fichiers HTML (pas de `line-height` sur ces titres) priment sur le tableau 43.3. |
| Champ de recherche | 52 px + 2 × 2 px de bordure. | Modèle de boîte CSS par défaut des planches (`content-box`). |
| Graisse 600 de Plus Jakarta Sans | Non embarquée (DES-07 ne liste que 500 et 700) : la légende des tuiles (12/600) est rendue avec la graisse embarquée la plus proche. | DES-07. |
| Zones tactiles des champs (ACC-01) | La ligne de saisie est entourée d'une zone sémantique de 48 px de haut. | Le test d'accessibilité `androidTapTargetGuideline` mesurait 22 px. |
| Lignes avec une étiquette IA | En-têtes « EXPLICATION » et verdict en `Wrap` (retour à la ligne si la place manque). | Évite un débordement avec une grande taille de texte système (ACC-02). |
| Thème sombre (43.11) | `violetFonce` devient `#B8A9FF` en sombre (liens et libellés sur fond sombre). | « Toute couleur non listée est dérivée en conservant les contrastes » ; `#4B2FD6` sur `#1F1B45` est illisible. |
| Exporter mes données (S) | Copie du JSON complet dans le presse-papiers. | Évite une dépendance de sélection de fichier ; fonctionne sur le web et Android. |
| Rappels pendant l'usage (NOT-08) | Pendant que l'application est au premier plan, le rappel du jour n'est pas programmé ; il l'est quand l'application passe en arrière-plan. | « Pas de notification pendant que l'application est ouverte ». |
| Fiche sur mobile pendant l'enrichissement | L'interrogation toutes les 3 s lance un cycle de synchronisation (90 s au plus). | Sur mobile la fiche vient du cache ; seul le pull apporte la fiche enrichie. |
| Signature de l'APK | Sans `android/key.properties`, le build `release` est signé avec la clé de débogage (pour vérifier la compilation seulement). L'APK à installer doit être signé avec la clé créée par l'utilisateur (AND-14, README). | La clé et son mot de passe sont des secrets que seul l'utilisateur crée. |
| Version minimale d'Android | `minSdk = 26` (Android 8.0). | AND-01 (à confirmer). |

## Mise en service sans compte ni droits administrateur (2026-10-12)

Demande de l'utilisateur : une version complètement fonctionnelle, en s'autorisant à sortir du cahier des charges pour le backend.

| Question | Choix | Raison |
| --- | --- | --- |
| Aucune clé Musixmatch, Genius ni DeepL | Sources gratuites sans clé : **LRCLIB** pour les paroles (recherche par artiste, paroles renvoyées avec la recherche, une seule requête par artiste), **Deezer** pour la recherche d'artistes et leurs photos, **Ollama** pour la traduction (prompt `traduction-v1`). Si une clé est renseignée dans `.env`, le service payant correspondant reprend la priorité. Seul l'extrait de 240 caractères est conservé (C1, MAT-16 inchangés). | Les comptes ne peuvent être créés que par l'utilisateur ; le système doit fonctionner sans. |
| Identifiants LRCLIB | Stockés dans `morceau.musixmatch_track_id` (identifiant du morceau chez la source). | Évite une migration ; une seule source est active à la fois. |
| Recherche « hors liste » avec LRCLIB | Recherche sur le titre, l'artiste et l'album (LRCLIB ne cherche pas dans les paroles), puis détection du mot dans les paroles reçues. | Limite de l'API gratuite. |
| Quotas | Migration `0002` : `lrclib` et `deezer` ajoutés au suivi `quota_api` (sans limite journalière). | QUO-01. |
| PostgreSQL | Binaires PostgreSQL 16.2 autonomes (ceux de `pgserver`) copiés dans `C:/lyrics-vocab/postgresql`, base dans `C:/lyrics-vocab/pgdata`, démarrés par `start_backend.ps1` avant le backend. Pas de base de fuseaux dans ce build : le serveur reste en `GMT`, tous les calculs de jour local sont faits en Python. | L'installateur officiel demande les droits administrateur ; ces binaires suffisent et incluent `pg_dump`, `pg_restore` et `psql`. |
| Démarrage automatique (ENV-02) | Tâches planifiées à l'ouverture de session de l'utilisateur, sans droits administrateur. Option `-AuDemarrage` (administrateur) pour démarrer avec Windows sans session. `start_backend.ps1` relance le backend une minute après tout arrêt. | La création de tâches « au démarrage du PC » exige un compte administrateur et le mot de passe Windows. |
| Copie des sauvegardes (SAV-02) | Dossier OneDrive de l'utilisateur (seul disque : C:). | Copie hors du PC sans matériel supplémentaire. |
| Clé de signature de l'APK | Générée avec un mot de passe aléatoire, stockée dans `C:/lyrics-vocab/secrets` (hors dépôt, droits limités au compte). | AND-14 ; à sauvegarder hors du PC par l'utilisateur. |
| `IA_TIMEOUT_S` | 60 s en production. | Le premier appel charge le modèle en mémoire ; 30 s se sont révélées justes sur ce PC. |
| Fuseau du PC | `Africa/Casablanca` (fuseau Windows « Morocco Standard Time »). | ALG-15. |
| Titres renvoyés par LRCLIB | Préfixe « Artiste - » et mentions « [Official Audio] », « (Official Video) »… retirés. | Affichage propre de la ligne « Titre — Artiste ». |

## Retours de l'utilisateur (2026-10-13)

| Demande | Choix | Raison |
| --- | --- | --- |
| Lien vers chaque chanson | Pendant l'enrichissement, le lien Deezer de la chanson (Genius si un jeton est configuré) est cherché et stocké dans `morceau.url_genius` ; l'application affiche « Écouter la chanson », avec une recherche YouTube si aucun lien n'a été trouvé. | Demande explicite ; le champ existait déjà dans le contrat (18.2). |
| Exercice d'utilisation visible | Écran d'exercice dédié ouvert depuis la fiche (« S'entraîner avec ce mot », entraînement libre sans effet sur SM-2) et « Session d'exercices » sur l'accueil des révisions (chaque mot traduit devient un exercice, le verdict alimente SM-2). Le mode Mélange (REV-12) reste disponible. | L'exercice n'apparaissait qu'en mode Mélange, désactivé par défaut. |
| Thème trop sombre | Thème clair par défaut, choix Clair, Sombre ou Système dans Réglages → Apparence (enregistré par appareil). | UI-06 suivait le système, réglé en sombre sur ce PC ; le design est clair. |
| « PC injoignable » sur le téléphone | Le téléphone n'était pas connecté à Tailscale (aucune requête reçue). Côté application : délai du test de joignabilité porté de 3 s à 10 s (SYN-06), et les fonctions qui exigent le PC tentent toujours l'appel au lieu de se fier à l'état de connexion. | Relais Tailscale sur réseau mobile ; état de connexion pas encore connu au premier écran. |
| Pas de photos d'artistes sur le téléphone | Les suggestions sont toujours demandées au serveur (photos Deezer) ; la liste sans photo ne sert qu'en cas d'échec. | Conséquence du point précédent. |
| APK « incompatible » | APK universel (arm64-v8a, armeabi-v7a, x86_64, 52 Mo) au lieu de l'APK arm64 seul. | Certains Galaxy A13 ont un Android 32 bits. |

## Prononciation vocale (2026-10-13)

| Question | Choix | Raison |
| --- | --- | --- |
| Prononciation des mots (hors périmètre v1 au cahier, demandée par l'utilisateur) | Synthèse vocale de l'appareil via `flutter_tts` : Web Speech API dans la PWA, moteur de synthèse d'Android sur le téléphone ; voix `en-US`, vitesse 0,45 (appui) et 0,25 (appui long). Bouton sur la fiche, sur la carte de révision après révélation, et sur l'écran d'exercice. | Aucun serveur, aucune clé, fonctionne hors ligne si la voix est installée ; le mot n'est jamais prononcé avant la révélation pour ne pas donner la réponse. |

## Phrases pour employer le mot (2026-10-13)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Phrases d'exemple (demande de l'utilisateur) | Colonne `mot.exemples` (JSONB, migration 0003) : 2 phrases anglaises courtes et leur traduction, écrites par l'IA locale (prompt `exemples-v1`) pendant l'enrichissement, à partir du sens traduit et du premier extrait. Une phrase n'est gardée que si elle contient le mot ou une de ses formes (≤ 160 caractères). Affichées sur la carte de révision après « Révéler » et sur la fiche, chacune avec son bouton de prononciation. `scripts/completer_exemples.py` complète les mots existants. | Montrer le mot dans des phrases du quotidien, différentes des paroles, pour apprendre à l'employer ; étape facultative qui ne change pas le statut de la fiche ; la colonne part dans la synchronisation, donc les phrases sont aussi disponibles hors ligne sur le téléphone. |
| Prononciation dans la PWA | Web Speech API appelée directement (`speechSynthesis`), voix anglaise choisie en priorité `en-US`, vitesse 0,9 et 0,55 ; `flutter_tts` reste utilisé sur Android. | `flutter_tts` levait une erreur interne dans Chrome. |

## Révisions du jour : employer ses mots (2026-10-13)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Session par défaut | « Commencer » lance une session d'exercices : phrase française contenant le sens d'un mot de l'utilisateur, à traduire en l'employant. La carte « mot masqué » devient la « révision rapide ». L'accueil n'affiche plus les mots dus. | Demande de l'utilisateur : utiliser ses mots plutôt que traduire des phrases quelconques, sans que le mot soit donné. |
| Génération (prompt `exercice-v1`) | L'IA écrit d'abord la phrase anglaise avec le mot, puis sa traduction française contenant le sens choisi (3 essais). Une paire est rejetée si la phrase anglaise ne contient pas le mot (ou une de ses formes) ou si la française le contient. À défaut de paire parfaite, une traduction française avec un synonyme est acceptée. Les phrases d'exemple et la phrase précédente sont à éviter. | L'ancien procédé (phrase française, puis traduction) donnait souvent une référence sans le mot de l'utilisateur. |
| Évaluation (`evaluation-v3`) | Le mot attendu est donné à l'IA ; le garde-fou ramène « correct » à « proche » si la réponse n'emploie pas le mot. | L'objectif est d'employer le mot, pas seulement de traduire le sens. |
| Hors ligne | Si le PC est injoignable, le reste de la session passe en révision rapide (fonctionne hors ligne). | Pas un message d'erreur par carte. |
| Temps de réponse | Phrases préparées à l'avance par une tâche de fond (toutes les 10 min, mots dus aujourd'hui et demain) et servies immédiatement ; « Nouvelle phrase » en demande une autre (`nouvelle: true`). Verdict immédiat sans IA pour une réponse identique à la traduction attendue ou sans rapport. Explication du verdict plus courte (90 jetons). Modèle gardé chargé 60 min. | Le modèle 8B ne tient qu'à moitié dans les 4 Go de la carte graphique (environ 8 jetons/s) ; `llama3.2:3b`, 4 fois plus rapide, a été essayé et écarté : phrases invalides et verdicts faux sur des réponses justes. |

## Rappels configurables (2026-10-13)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Fréquence | Ajout de « tous les 3 jours » et « une fois par semaine » (migration 0004, contrainte élargie). | Demande de l'utilisateur. |
| Plusieurs rappels par jour | Colonne `reglage.heures_rappel_sup` (JSONB, 2 heures « HH:MM » au plus) en plus de l'heure principale, soit 3 rappels par jour au plus. Avec plusieurs rappels, ceux restant dans la journée sont gardés après une révision, toujours seulement s'il reste des mots dus. | Rester discret (pas plus de 3 notifications par jour) tout en laissant choisir les heures. |
| Page web | L'application web n'est plus mise en cache un an : tout est revalidé, et un en-tête `Clear-Site-Data` vide le cache du navigateur à la première visite d'une nouvelle version. | Flutter ne met pas d'empreinte dans le nom de `main.dart.js` : l'application installée gardait l'ancienne version. |

## Réponse à voix haute (2026-10-13)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Dictée dans les exercices | `speech_to_text` : Web Speech API (`webkitSpeechRecognition`) dans Chrome/Edge, service de reconnaissance d'Android sur le téléphone ; anglais `en-US`, résultats partiels affichés dans le champ, arrêt après 3 s de silence (30 s au plus), puis vérification automatique. La réponse transcrite est rappelée avec le verdict. | Demande de l'utilisateur ; gratuit, sans clé ; la transcription est faite par le service de l'appareil (Google), le texte seul part vers le PC. Whisper sur le PC a été écarté : la carte graphique (4 Go) est déjà occupée par le modèle d'IA. |
| Prononciation | Seul le mot se prononce ; les boutons qui lisaient les phrases d'exemple et la traduction attendue sont retirés. | Précision de l'utilisateur. |
| Choix de la voix | Web : voix anglaise la mieux notée (naturelle, Google, en-US, en-GB), liste des voix attendue au chargement ; aucune voix anglaise : message plutôt qu'une voix française. Android : moteur Google s'il est installé, langue vérifiée avant de parler. Voix anglaise de Windows installée sur le PC. | Le PC n'avait que des voix françaises : Chrome lisait les mots anglais avec « Hortense » (accent français). |
| Prononciation sur Android | Plus de changement de moteur (celui choisi dans Android est utilisé) ; chaque appel à flutter_tts limité à 4 s ; « Tester la voix » dans Réglages → Informations affiche le moteur et l'état de la voix anglaise. | flutter_tts garde une demande en attente indéfiniment si le moteur ne répond pas (ni son ni message) ; le changement de moteur pouvait le laisser hors service. |
| Lien vers la chanson | YouTube d'abord (« Écouter sur YouTube », recherche artiste + titre), Deezer en second (« ou sur Deezer ») quand le morceau y a été trouvé. | Préférence de l'utilisateur ; un lien direct vers la vidéo demanderait une clé de l'API YouTube. |
| Fin de la dictée | Écoute continue, arrêt après 2,5 s de silence (8 s sans parole, 30 s au plus) ; sur Android, fin sur l'état « done » ou le résultat définitif. Parmi 5 transcriptions possibles, celle qui contient le mot de l'exercice est choisie. | La reconnaissance s'arrêtait à la première pause et envoyait une phrase coupée ; un mot anglais prononcé avec un accent est souvent mal transcrit. |
| Ajout d'un mot (33 à 45 s → environ 8 s) | Plus de pause de 0,2 s par morceau quand la source (LRCLIB) a déjà renvoyé les paroles avec sa recherche ; recherches des artistes préférés lancées 4 par 4 ; phrases d'exemple écrites après que la fiche est marquée terminée. | La pause, prévue pour l'API Musixmatch (une requête par morceau), faisait 25 × 0,2 s d'attente par artiste et atteignait la limite de 30 s. |
| Correction plus exigeante | Au moins 60 % des mots porteurs de sens (au lieu de 50 %) pour « correct » ; consigne `evaluation-v5` : un mot remplacé par un mot de sens différent, une faute de grammaire ou d'orthographe empêchent « correct ». | Cas signalé : « lamps » au lieu de « candles » jugé correct. |

## Notifications d'un mot au hasard (2026-10-13)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Principe | Remplace le rappel « N mots à réviser » à heure fixe : toutes les N minutes (30 min à 6 h, ou désactivé) dans une plage horaire (9 h–21 h par défaut), un mot traduit tiré au hasard, avec sa traduction et son explication ; le toucher ouvre la fiche. Réglages partagés (`reglage.intervalle_notifications_min`, `notifications_debut`, `notifications_fin`, migration 0005). | Demande de l'utilisateur. |
| Même mot partout | Créneaux sur une grille fixe (début + k × intervalle) ; mot choisi par un tirage déterministe sur la clé du créneau (minutes depuis 2000, × 2654435761 mod 2³² mod n, mots triés par identifiant), jamais deux fois de suite le même. Même calcul en Python et en Dart, vérifié par les deux suites de tests. | Le PC et le téléphone notifient au même moment : sans cela, deux mots différents arriveraient en même temps. |
| PC | Le backend (toujours lancé dans la session de l'utilisateur) affiche une notification Windows (`scripts/notifier.ps1`, identité « Lyrics & Vocab » enregistrée dans le registre de l'utilisateur) ; le clic ouvre `lyricsvocab://mot/<id>`, protocole qui lance `scripts/ouvrir_mot.vbs` puis `chrome --app=<adresse>?mot=<id>` ; la PWA ouvre la fiche demandée. Activé par `NOTIFICATIONS_PC=true` et `URL_APPLICATION`. | Une notification web exigerait que la page reste ouverte (ou un service de push) ; le backend tourne déjà en permanence sur ce PC. |
| Téléphone | Notifications locales programmées pour 3 jours (60 au plus, 300 depuis le 2026-10-14), reprogrammées à chaque ouverture ou synchronisation ; texte long affiché en entier. | Fonctionne sans réseau, comme les rappels précédents. |

## Notifications : intervalle libre, tirage corrigé, notifications web (2026-10-14)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Réglage | Réglages → Notifications → **Configurer** ouvre une fenêtre : interrupteur, intervalle libre de 15 min à 24 h (boutons − et +, raccourcis 15 min, 30 min, 1 h, 2 h, 4 h), plage horaire, notification d'essai. Contrainte `0 OR BETWEEN 15 AND 1440` (migration 0006). | Demande de l'utilisateur : fixer lui-même l'intervalle (par exemple 30 min). 15 min au plus court : 3 jours de notifications tiennent dans les 300 alarmes programmées sur Android. |
| Tirage | Indice = bits de poids fort de (clé × 2654435761 mod 2³²) : ⌊h × n / 2³²⌋. Produit calculé en deux moitiés de 16 bits (identique en Python et en Dart, exact sur le web). | L'ancien `h mod n` suivait la parité de la clé (multiple de l'intervalle) : avec un nombre pair de mots, la moitié n'était jamais tirée (1 mot sur 8 toutes les 2 h). |
| Téléphone | 300 notifications programmées au plus (3 jours) ; reprogrammation sautée si le programme est identique ; reprogrammation immédiate après un changement de réglage. | Le changement de réglage ne reprogrammait rien avant la synchronisation suivante (`ref` utilisé après la reconstruction du fournisseur). |
| Web | Web Push (RFC 8030, 8291, 8292) : clé VAPID créée au premier démarrage dans `VAPID_FICHIER` ; table `abonnement_push` (par utilisateur, fuseau de l'appareil) ; le backend envoie le mot du créneau à chaque navigateur abonné (`app/services/push_web.py`), un abonnement expiré (404/410) est oublié. Chiffrement par `http-ece`, signature par `cryptography` (pas `pywebpush`, qui ajoute une vingtaine de paquets). | Seule façon de notifier un navigateur fermé, iPhone compris (iOS 16.4+, application ajoutée à l'écran d'accueil). |
| Web : PC et Tailscale | Service worker à part (`/notifications/sw.js`, portée `/notifications/`) pour ne pas remplacer celui de Flutter ; « Recevoir les notifications ici » dans la fenêtre. | Adresse stable : l'abonnement reste valable. |
| Web : iPhone | L'abonnement est pris par la page de lancement (GitHub Pages, adresse fixe, `iphone/sw.js`, `manifest.json`), qui le transmet à l'application dans le fragment (`#code=…&abo=…`) ; l'application le renvoie au PC à chaque ouverture. Le toucher rouvre la page de lancement avec `?mot=ID`, qui ouvre la fiche. | Par le tunnel, l'origine change à chaque démarrage du PC : un abonnement pris par l'application deviendrait inutilisable. |
| Page de lancement | Vérifie le code auprès du PC (`POST /api/acces/verifier`, corps en texte brut : pas de prévol CORS ; réponse `Access-Control-Allow-Origin: *`, avec la clé VAPID si le code est bon) avant d'ouvrir l'application ; code refusé → saisie de nouveau. | Un code mal tapé était renvoyé à chaque ouverture sans moyen de le corriger (« Changer de code » n'apparaissait qu'en cas d'échec réseau). |

## Mode pause du PC (2026-10-22)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Principe | Réglages → PC → **Mode pause** (propriétaire seulement : le PC, son compte Tailscale ou son code) : modèle déchargé (`keep_alive: 0`) puis Ollama fermé (environ 6 Go de mémoire et la carte graphique libérés). Le backend, PostgreSQL et l'accès Internet restent en marche : l'application s'affiche. | Demande de l'utilisateur : l'IA consomme beaucoup et ne sert pas en permanence ; il veut « figer » l'application sans la rendre inaccessible. |
| Pendant la pause | Consultation de la bibliothèque et des fiches, révision rapide : oui. Ajout de mots : refusé (`application_en_pause`, 503) ; exercices : indisponibles ; les enrichissements en file attendent la reprise sans être marqués en échec ; la préparation des phrases s'arrête. Toutes les applications lisent `pause` dans `/api/health`. | Sans clé DeepL, même la traduction d'un mot passe par l'IA. |
| Persistance | État dans `PAUSE_FICHIER` ; au démarrage du backend en pause, Ollama (lancé avec Windows) est refermé. Reprise : Ollama relancé, enrichissements en attente repris. Le raccourci « marche-arrêt » du bureau lève aussi la pause quand il relance tout. | La pause tient après un redémarrage du PC. |

## Tout couper / tout lancer depuis l'application (2026-10-30)

Remplace le bouton « Mettre en pause / Relancer l'IA » de Réglages → PC.

| Sujet | Décision | Raison |
| --- | --- | --- |
| Principe | **Tout couper** (propriétaire, avec confirmation) : `PUT /api/systeme {"arret": true}` lance `scripts/interrupteur.ps1 -Action Arreter -SansFenetre` en arrière-plan (réponse 202 avant l'arrêt). IA et modèle, backend, PostgreSQL et sauvegarde quotidienne s'arrêtent. **Tout lancer** : `PUT /api/systeme {"arret": false}`, reçu par le veilleur, lance `-Action Demarrer`. | Demande de l'utilisateur : un seul bouton qui coupe et relance tout ce qui concerne l'application, à la demande. |
| Veilleur | Tout couper ne coupe pas le tunnel ni la tâche « Lyrics Vocab Backend » : `etat/arret.json` est écrit et `start_backend.ps1` lance alors `app/veilleur.py` (Starlette, sans base ni IA ni tâche de fond) sur les ports 8000 et 8001, avec le même filtre des codes d'invitation. Il répond `arret: true` (et `pause: true`) à `/api/health`, l'état et la relance à `/api/systeme`, 503 `application_arretee` au reste de l'API, et sert la PWA. | Choix de l'utilisateur entre trois options : sans veilleur, le téléphone ne pourrait plus joindre le PC pour tout relancer. Le veilleur ne consomme presque rien. |
| Application | Le téléphone ne synchronise pas tant que `arret` est vrai (les modifications locales attendent) ; ajout de mots et exercices bloqués comme pour l'ancienne pause. Après « Tout couper », l'application interroge `/api/systeme` toutes les 3 s pendant 2 min au plus ; après « Tout lancer », voir « Barre de relance » ci-dessous. | La bascule prend de quelques secondes (arrêt) à environ une minute (relance du backend). |
| Raccourci du bureau | Même comportement que le bouton : il ne désactive plus les tâches Backend et Tunnel. L'ancien état « tâches désactivées » est encore reconnu comme « coupé ». | Une seule façon de couper ; la relance à distance reste possible après un arrêt depuis le PC, même après un redémarrage. |
| Mode pause de l'IA | Plus de bouton dans l'application ; l'API `{"pause": …}` reste. « Tout lancer » efface aussi `pause.json`. | Le nouveau bouton couvre ce besoin. |
| Aucune fenêtre | Tâches planifiées lancées par `conhost.exe --headless` ; PostgreSQL aussi. L'IA démarre par `ollama serve` sans fenêtre (`start_backend.ps1`, sauf pause ou tout coupé) ; l'application Ollama (icône et fenêtre) n'est plus lancée, ni par « Tout lancer » ni avec Windows (raccourci de démarrage renommé `Ollama.lnk.en-pause`). | Windows Terminal (terminal par défaut) ignore `-WindowStyle Hidden` ; l'application Ollama ouvrait sa fenêtre et un terminal à chaque relance. Fermer ces fenêtres arrêtait le serveur. |
| Tests | `conftest.py` ne lit plus `PAUSE_FICHIER`, `PAUSE_PROCESSUS`, `PROPRIETAIRE_LOGIN` ni `CODES_ACCES_FICHIER` du `.env` du PC. | Avec la pause active sur le PC, 4 tests échouaient, et un test de pause pouvait fermer ou lancer le vrai Ollama. |

## Barre de relance (2026-11-04)

Constat lors de la relance du 2026-11-04 (journaux) : la version web affichait « Le serveur ne répond pas » pendant la bascule, et l'attente s'arrêtait avec elle. Les deux mots ajoutés une minute après la relance avaient échoué en moins de 30 ms : les 22 fiches reprises au démarrage avaient envoyé plus de 10 recherches LRCLIB à la fois, LRCLIB avait répondu 429 et le disjoncteur avait coupé la source 5 minutes. `/api/health` affichait aussi « IA indisponible » alors qu'Ollama répondait (état mis en cache avant son démarrage).

| Sujet | Décision | Raison |
| --- | --- | --- |
| Préparation | Au démarrage, le backend attend qu'Ollama réponde (vérification sans cache, toutes les 2 s, 2 min au plus), puis charge le modèle (`/api/generate` sans prompt). `/api/health` publie `preparation: {ia, modele, en_cours}` (`services/preparation.py`) ; le veilleur répond `en_cours: false`. La préparation se termine toujours, même sans IA. | Demande de l'utilisateur : savoir quand tout est vraiment opérationnel. Le serveur répond environ 10 s après « Tout lancer », mais le modèle n'était chargé qu'à la première demande. |
| Barre | Cinq étapes : demande reçue, serveur redémarré, base ouverte, IA démarrée, modèle chargé. La barre n'est pleine (« Tout est prêt ») qu'une fois toutes franchies ; elle avance aussi pendant une étape et ne recule jamais. `relanceProvider` interroge `/api/health` toutes les 1,5 s, 6 min au plus, puis propose « Réessayer » (modèle chargé en 136 s le 2026-11-04 après un arrêt ; le backend l'attend 5 min). « Tout couper » a la même barre en deux étapes (demande reçue, seul le veilleur répond), puis l'écran « Tout est coupé ». Affichage : écran dédié sur le web (l'application reste masquée), bandeau en haut de l'écran sur mobile, carte Réglages → PC. | Le suivi ne dépend plus de l'écran affiché : un silence du PC pendant la bascule n'est plus pris pour une panne. |
| Ouverture pendant un démarrage | Si `/api/health` indique une préparation en cours (ou `demarrage` côté veilleur), la barre s'affiche aussi, sans rien demander au PC. | Cas du redémarrage de Windows, ou d'une relance lancée depuis un autre appareil. |
| Fiches en attente | Reprises au démarrage seulement après la préparation, et servies après les mots de l'utilisateur (file à priorité : un mot ajouté ou ouvert passe avant les reprises). | Elles gênaient le chargement du modèle et faisaient attendre le nouveau mot. |
| LRCLIB | Au plus 3 recherches simultanées, tous utilisateurs confondus (le client est partagé). Un 429 (« trop de requêtes ») n'est plus compté par le disjoncteur ; les vraies pannes (réseau, 5xx) l'ouvrent toujours. | 429 signifie que le service répond mais demande de ralentir : le couper 5 minutes faisait échouer les mots suivants. Avec 3 recherches à la fois, une dizaine d'artistes prend environ 4 s, loin de la limite de 30 s. |
| Compatibilité | Une application qui ne connaît pas `preparation` l'ignore ; la nouvelle application considère prêt un serveur qui ne l'envoie pas. | Le téléphone et le PC ne sont pas mis à jour en même temps. |

## Accès depuis Internet par Tailscale Funnel (2026-10-21)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Voie principale | `tailscale funnel --bg --https=443 http://127.0.0.1:8001` : une seule adresse fixe, https://<pc>.<tailnet>.ts.net, pour le tailnet et pour Internet, sur le port 443. Le tunnel Cloudflare ne sert plus qu'en secours (`scripts/tunnel.ps1` publie l'adresse Funnel quand elle répond). | Le réseau du PC bloquait le port 7844 du tunnel Cloudflare (puis 8443) : seuls 443 et 80 passaient. Plus d'adresse qui change. |
| Deux ports | Le backend écoute sur 8000 (le PC lui-même) et 8001 (Tailscale et Internet), dans un seul processus (`python -m app.serveur`). | Le PC garde son accès direct ; tout ce qui vient de l'extérieur passe par le port 8001. |
| Contrôle | Port 8001 : code d'invitation exigé, sauf requête portant une identité Tailscale sans `Tailscale-Funnel-Request` ni `Cf-Ray` (appareil du tailnet). Vérifié le 2026-10-21 avec un serveur d'écho : Tailscale efface les en-têtes Tailscale-* envoyés par le client, marque les visiteurs Funnel et ajoute la vraie identité aux appareils du tailnet. | En cas de doute, un code est demandé, jamais l'accès donné. |
| Applications | Le code peut être demandé sur l'adresse Tailscale (téléphone sans Tailscale) ; la page de lancement iPhone accepte l'adresse Funnel ; la PWA ouverte par elle garde les notifications par la page de lancement. | Une même adresse sert aux deux cas. |

## Essais de code d'invitation limités (2026-12-01)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Constat | Audit de sécurité : aucune limite aux essais de code. `/api/sync/` échappait à la limite de débit, et ailleurs la limite suivait `X-Appareil-Id`, choisi par le client. | L'adresse Funnel est publique (`adresse.json`, registres de certificats) : la protection repose sur le code. |
| IP réelle | Un en-tête d'IP n'est cru que pour une requête reçue sur le port public (8001) depuis le PC lui-même (tailscaled, cloudflared). Funnel (marque `Tailscale-Funnel-Request`) : dernière valeur de `X-Forwarded-For`. Cloudflare (`Cf-Ray` sans marque Funnel) : `Cf-Connecting-IP`. Sinon : compteur commun « inconnue ». (`ip_reelle`, `app/core/codes_acces.py`) | Vérifié le 2026-12-01 par un serveur d'écho derrière Funnel (port 8443 ouvert le temps de l'essai) avec de faux en-têtes : Tailscale **remplace** `X-Forwarded-For` (6.6.6.6 envoyé, vraie IP reçue seule), efface `Tailscale-User-Login`, ajoute sa marque, mais **laisse passer** `Cf-Connecting-IP` (7.7.7.7 reçu) : il ne doit jamais être lu pour une requête Funnel. |
| Seuils | Un échec = code invalide présenté (`X-Code-Acces` ou `/api/acces/verifier`) ; sans code, rien n'est compté. 10 échecs en 15 min par IP : IP bloquée 15 min (429 `trop_de_tentatives`, code non vérifié). 100 échecs en une heure toutes IP confondues : codes refusés 15 min, sauf aux IP ayant présenté un code valide depuis 24 h. Un code valide remet le compteur de l'IP à zéro. Paramètres `TENTATIVES_*`, `CONFIANCE_HEURES`. | Au plus ~2 400 essais par jour pour 31⁸ ≈ 8,5·10¹¹ codes. Les amis déjà connus ne peuvent pas être bloqués par un inconnu. |
| Limite de débit | Requêtes venues d'Internet : limite par IP réelle (plus par `X-Appareil-Id`) ; PC et tailnet inchangés. | Changer d'identifiant d'appareil ne contourne plus la limite. |
| Mémoire | Tables par IP ou appareil plafonnées à `SUIVI_MAX_ENTREES` (10 000) : entrées expirées purgées, puis les plus anciennes retirées. | Un en-tête changé à chaque requête faisait grossir la table sans fin ; le plafond global reste la borne même si des compteurs sortent. |
| Journal d'accès | Refus et blocages dans `LOG_DIR/acces-AAAA-MM-JJ.jsonl`, avec l'IP, jamais le code ; un fichier par jour UTC, effacé quand il a 30 jours (`JOURNAL_ACCES_JOURS`), au démarrage puis chaque minute. Le journal principal ne reçoit que `blocage_codes_acces` (sans IP). | Décision de l'utilisateur : IP utiles pour comprendre une attaque, conservées 30 jours au plus. Le journal principal tourne par taille et peut garder des lignes plusieurs mois. |
| Page de lancement iPhone | Inchangée : un 429 y est traité comme un PC sans vérification, l'application s'ouvre puis affiche le message du serveur. | La branche `adresse` n'est pas modifiée. |

## Exercices qui échouaient en boucle (2026-12-01)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Constat | Journaux du 12/10 au 01/12 : environ 7 840 des 8 809 appels à l'IA (≈ 89 %) étaient des exercices rejetés, jusqu'à 1 100 par jour : la tâche de fond reprenait toutes les 10 min les mêmes mots, toujours en tête de liste, au risque d'empêcher la préparation des autres. | Aucun plafond par mot. |
| Causes systématiques | Reproduites avec le modèle du service : (1) mot employé tel quel en français (« cool », « fan ») : la phrase française le contient forcément et la règle « pas de mot anglais dans la phrase française » rejetait tout ; (2) expression à compléter (« break someone's heart ») : le modèle écrit « broke my heart », que la recherche du terme littéral ne reconnaissait pas. Le reste (mots grossiers au niveau difficile, « gonna », « ain't ») est aléatoire ou passe en secours. | Les règles de validation ne prévoyaient pas ces cas. |
| Correctif | (1) Si la traduction contient le mot anglais, il est accepté dans la phrase française. (2) « someone's », « somebody's », « one's » valent un possessif, « someone », « somebody », « sb » un pronom, « something », « sth » it/this/that (deux au plus) ; profite aussi à l'évaluation des réponses (`garde_fou`). | Ces paires sont justes. |
| Plafond | Un mot dont l'exercice reste inutilisable à 3 passages est mis de côté 7 jours (`exercice_mis_de_cote`, avec l'identifiant du mot, jamais le mot) ; traduction ou niveau changés : nouvel essai aussitôt. Une IA indisponible ne compte pas. Suivi en mémoire : un redémarrage remet les compteurs à zéro (au plus 3 passages de plus). La phrase reste générée à la demande pendant les révisions. | Au plus 6 appels par mot et par semaine au lieu d'environ 140 par jour. |
| Diagnostic | Chaque rejet est journalisé avec sa cause (`json_invalide`, `terme_absent_phrase_en`, `terme_anglais_dans_phrase_fr`, `sens_absent_phrase_fr`), sans texte. | Les mots en cause n'ont pas pu être listés : accès à la base refusé pendant l'analyse. |

## Niveau des phrases d'exercice (2026-10-20)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Réglage | Réglages → Révisions → **Niveau des phrases** : facile, moyen (défaut, niveau d'origine), difficile (`reglage.niveau_phrases`, migration 0007). Facultatif dans `PUT /api/reglages` : un client qui ne le connaît pas ne le remet pas à « moyen ». | Demande de l'utilisateur : phrases parfois trop difficiles. |
| Consigne | `[exercice.niveaux]` dans `prompts.toml` (`exercice-v2`) : facile = 8 mots au plus, une proposition, présent, vocabulaire A1-A2 ; moyen = 15 mots, vie courante ; difficile = 20 mots, temps variés, tournure idiomatique possible (B2-C1). Longueur maximale acceptée portée à 160 caractères. | La longueur et la grammaire font l'essentiel de la difficulté ; le mot à employer reste imposé. |
| Phrases préparées | Un changement de niveau efface les phrases préparées à l'avance et pas encore répondues ; la tâche de fond les réécrit au nouveau niveau. L'application oublie aussi celles qu'elle avait demandées pour les cartes suivantes. | Sinon l'ancien niveau resterait jusqu'au lendemain. |

## Plusieurs utilisateurs pour les tests entre amis (2026-10-13)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Accès | Le PC est partagé avec chaque ami par le partage d'appareil de Tailscale (gratuit) ; l'APK leur est envoyé directement. Pas d'adresse publique. | Choix de l'utilisateur ; aucune exposition du serveur sur Internet. |
| Identification | En-tête `Tailscale-User-Login` ajouté par `tailscale serve` (vérifié : une valeur envoyée par le client est remplacée par le vrai compte) ; le backend n'écoute que 127.0.0.1. Pas de mot de passe. | Fiable sans écran de connexion : le compte Tailscale de l'ami sert d'identité. |
| Séparation des données | Une base PostgreSQL par compte (`lyrics_vocab_u_<empreinte du compte>`), créée et migrée à la première requête ; le propriétaire (`PROPRIETAIRE_LOGIN`) et les requêtes locales sans en-tête gardent la base d'origine. Sans `PROPRIETAIRE_LOGIN`, une seule base (fonctionnement d'origine). | Isolation complète et aucun changement des requêtes, de la synchronisation ni des tâches de fond : seule la base change (`app/core/locataires.py`). |
| Tâches de fond | Enrichissement, phrases préparées : par utilisateur ; notifications Windows : propriétaire seulement ; quotas des API : communs. Les bases des amis suivent les migrations au démarrage. | Le PC n'affiche que les notifications de son propriétaire. |
| Sauvegarde | Le script quotidien sauvegarde aussi chaque base d'ami. | Leurs données sont sur ce PC. |
| Limites | Android seulement ; PC allumé ; une carte graphique de 4 Go pour tous (demandes en file d'attente au-delà de 2 ou 3 personnes simultanées). | Voir `Docs/GUIDE_AMIS.md`. |

## Accès sans Tailscale : tunnel Cloudflare (2026-10-13)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Tunnel | `cloudflared tunnel --url` (trycloudflare, gratuit, sans compte) lancé par `scripts/tunnel.ps1` (tâche « Lyrics Vocab Tunnel ») ; l'adresse, qui change à chaque démarrage, est publiée dans `adresse.json` sur la branche `adresse` (API GitHub) ; l'application la lit quand le PC ne répond plus (au plus une fois par minute) et l'enregistre après avoir vérifié qu'elle répond. | Choix de l'utilisateur : les amis n'avaient pas réussi à joindre le PC par Tailscale (réglage DNS de leur téléphone). |
| Code d'invitation | Toute requête du tunnel (en-tête `Cf-Ray`, ajouté par Cloudflare) doit porter `X-Code-Acces` ; sans code valide : 401 `code_acces_requis`, sauf `/api/health`. Le code désigne le compte (`invite:<prénom>`, ou le propriétaire), donc la base. Codes aléatoires `LV-XXXX-XXXX` (31⁸ possibilités) stockés hachés (SHA-256), créés par `scripts/inviter.py`. | Vérifié : l'en-tête Tailscale-User-Login traverse le tunnel sans contrôle ; il y est donc ignoré. Sans code, un inconnu connaissant l'adresse (publique sur GitHub) atteindrait sinon la base du propriétaire. |
| Application | Écran « Code d'invitation » avant le choix des artistes quand le tunnel demande un code ; vérification du code limitée aux adresses `*.trycloudflare.com`. | Les appareils joints par Tailscale (propriétaire) ne voient rien de changé. |
| Limites | trycloudflare n'offre aucune garantie de disponibilité ; l'adresse change à chaque redémarrage du PC (quelques secondes de recherche côté application). | Gratuit, sans nom de domaine. |

## Amis sur iPhone : PWA par le tunnel (2026-10-13)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Application | Pas d'application iOS native : la PWA, déjà servie par le backend, est ouverte par le tunnel dans Safari et ajoutée à l'écran d'accueil. | Une application iOS demande un Mac, Xcode et un compte Apple ; aucun n'est disponible. |
| Code d'invitation | La PWA envoie `X-Code-Acces` (gardé dans ses préférences) et affiche l'écran « Code d'invitation » quand le tunnel le demande, comme l'APK. | Sans code, toute l'API répondait 401 sur iPhone. |
| Adresse | Page de lancement fixe (`iphone/index.html`, GitHub Pages sur la branche `adresse`) : lit `adresse.json`, garde le code dans son `localStorage`, ouvre `<tunnel>/#code=…` ; la PWA lit le code puis l'efface de l'adresse. | L'adresse du tunnel change à chaque démarrage, et avec elle l'origine : le stockage de la PWA repart de zéro. Le fragment `#` n'est pas envoyé au serveur, donc absent des journaux d'uvicorn. |
| Accueil | La PWA saute le choix des artistes si le serveur en a déjà pour ce compte. | Sinon l'ami le referait à chaque nouvelle adresse du tunnel. |
| Limites | Pas de mode hors ligne (PWA) ; notifications par Web Push depuis le 2026-10-14 (voir plus haut) ; dictée selon Safari. | Voir `Docs/GUIDE_IPHONE.md`. |

## Refonte en application autonome (2026-12-01)

| Sujet | Décision | Raison |
| --- | --- | --- |
| Principe | Décision du porteur : préparer une nouvelle forme, application autonome (Android d'abord, puis Windows) téléchargeable depuis le site de Legacy Corporation, sans PC, sans code d'invitation, sans tunnel ; base sans IA, IA en option. | Ne plus dépendre du PC du porteur. |
| Conception | `Docs/refonte-autonome.md` : architecture hors ligne, IA en option, paroles, dictionnaire, confidentialité, modèle économique, distribution, transition, étapes, risques, et les décisions D1 à D15 en attente. | Étude de faisabilité du 1er décembre (tailles, moteurs, essai de 5 modèles). |
| Modèles d'IA | Décision du porteur (1er décembre) : mobile **gemma3:1b** (IA légère, 0,81 Go), desktop **llama3.1:8b** (modèle moyen, 4,9 Go, 16 Go de RAM) ; PC de 8 à 16 Go (D16) : **gemma3:4b**, décision du porteur du 2 décembre (remplace phi4-mini, recommandé la veille). | Essai du 1er décembre : seul le 8B traduit correctement ; gemma3:1b, le plus léger, explique correctement et fonctionne avec les requêtes actuelles. Essai du 2 décembre (tableau ci-dessous) : gemma3:4b devant le 8B. La traduction reste celle du dictionnaire (5 mots seulement). |
| Essai D16 (2 décembre) | llama3.1:8b (référence) : 5,6 Go de RAM, ≈ 8 jetons/s, traduction 3,2, explication 4,0, exercices 15/15. **gemma3:4b** : 3,35 Go, 3,5 Go de RAM, ≈ 15 jetons/s, traduction **4,3**, explication **4,7**, exercices 15/15, conditions Gemma. qwen3.5:4b (`think: false`) : 3,32 Go, 3,7 Go de RAM, ≈ 16 jetons/s, 3,4 / 3,8 / 15/15, Apache 2.0. phi4-mini : 2,49 Go, 3,65 Go de RAM, ≈ 30 jetons/s, 2,0 / 4,0 / 9/15, MIT. Notes sur 5 (5 extraits inventés, requêtes et validations réelles) ; détail dans `Docs/refonte-autonome.md`, section 2. | Même protocole pour les quatre, dans la même session ; modèles d'essai supprimés après leur passage. |
| Décisions | D1 à D16 prises le 1er décembre (liste dans `Docs/refonte-autonome.md`, section 15) : paroles collées pour la V0, Wiktionnaire en priorité (CC BY-SA), 10 000 mots, 8B + 3B pour la préparation, seuils 6 Go (téléphone) / 8 et 16 Go (PC), MIT, open core, nouveau dépôt privé, mises à jour à la demande, nouvel identifiant et nouvelle clé, export par l'ami, nom à l'immatriculation, une consultation juridique, Windows après l'APK alpha. | Décisions du porteur. |
| État | Plan de la V0 validé par le porteur le 2 décembre ; développement dans le dépôt privé `lyrics-vocab-autonome`. L'application actuelle continue pour les amis. | — |
| Utilisateurs iPhone | Décision reportée (2 décembre) : la V0 est pour Android seulement et les amis sur iPhone n'ont pas d'autre accès que la PWA servie par le PC. **Aucun arrêt du service tant que cette décision n'est pas prise.** | Décision du porteur. |
| APK sur le site | L'APK actuel (1.0.0+10) n'est pas publié sur le site de Legacy Corporation : il dépend du PC et du code d'invitation. L'endroit des releases de la V0 (dépôt public dédié, dépôt public actuel ou site) sera choisi à l'alpha. | Décision du porteur (2 décembre). |

## IA sur un deuxième PC (2026-12-11)

| Sujet | Décision | Raison |
|---|---|---|
| Emplacement | Ollama tourne sur un deuxième PC du même tailnet ; le backend, PostgreSQL et Tailscale Serve restent sur le PC principal. `OLLAMA_URL` = adresse Tailscale du deuxième PC. | Libérer la mémoire et la carte graphique du PC principal. |
| Modèle | `gemma3-texte:4b` : gemma3:4b sans la partie vision, contexte de 2048 jetons (2,57 Go chargé). `llama3.1:8b` (5,6 Go) et gemma3:4b complet ont été tués par manque de mémoire sur le deuxième PC (7,1 Go, Intel HD 5500 inutilisée, 2 cœurs). gemma3:4b est le meilleur de l'essai D16 (traduction 4,3, explication 4,7). | Mesuré le 11 décembre : explication réelle en 15 à 26 s, environ 4 jetons/s. |
| Délais | `IA_TIMEOUT_S=120` et `ENRICHISSEMENT_PARALLELE=1` dans le `.env`. | Exemples jusqu'à 220 jetons, soit environ 55 s de génération plus la lecture de la requête ; avec 2 cœurs, deux demandes simultanées s'attendraient l'une l'autre et dépasseraient le délai. |
| Sécurité | Le deuxième PC est sous Ubuntu. Ollama (service systemd) n'écoute que sur l'adresse Tailscale de ce PC (`OLLAMA_HOST=<ip>:11434`, surcharge `ollama.service.d/lyrics-vocab.conf`) : rien sur le réseau local ni sur Internet. Si ufw est actif, le port 11434 n'est ouvert qu'à l'adresse Tailscale du PC du backend ; sinon, il reste joignable par les appareils du tailnet. Exception assumée à SEC-01 pour ce seul port. | Le service redémarre toutes les 5 s tant que Tailscale n'a pas son adresse au démarrage. ufw n'est pas activé par le script, pour ne pas couper SSH. |
| Installation | `sudo bash scripts/installer_ia_distante.sh <ip-tailscale-du-backend> --sans-veille` sur le deuxième PC. | Une seule commande, reproductible. |
| Mode pause | Si `OLLAMA_URL` n'est pas local, la pause décharge le modèle à distance (`keep_alive: 0`) sans fermer ni relancer de programme ; `start_backend.ps1` ne lance plus Ollama ; `controle.ps1` interroge `OLLAMA_URL`. « Tout couper » ne touche pas au deuxième PC. | Le backend ne pilote pas les programmes d'une autre machine. |

## Backend sur le PC Ubuntu (2026-12-11)

| Sujet | Décision | Raison |
|---|---|---|
| Emplacement | Tout le service quitte le PC Windows pour le PC Ubuntu : backend, PostgreSQL 18, Ollama (local, `127.0.0.1`), tunnel, sauvegarde, préparation nocturne de la version autonome. Racine `/srv/lyrics-vocab`. | Libérer le PC Windows. |
| Adresse | Le PC Ubuntu prend dans Tailscale le nom de l'ancien PC (`tailscale set --hostname`), l'adresse ne change pas ; le PC Windows est renommé. Les amis passant par Tailscale doivent accepter un nouveau partage (le partage porte sur une machine). | Aucune adresse à changer dans les téléphones ni dans `adresse.json`. |
| Démarrage | Services systemd de l'utilisateur (`scripts/linux/*.service`, `*.timer`), lancés au démarrage (`loginctl enable-linger`) ; seul `installer_root.sh` demande sudo. | Gestion sans mot de passe administrateur. |
| Base | Connexion par socket Unix avec le compte Linux (`DATABASE_URL=postgresql+psycopg://<compte>@/lyrics_vocab?host=/var/run/postgresql`), rôle avec CREATEDB pour les bases des amis. | Aucun mot de passe de base à garder. |
| Fonctions Windows | `PAUSE_PROCESSUS=false` (la pause décharge seulement le modèle ; « Tout couper » indisponible), `NOTIFICATIONS_PC=false`. | Elles pilotent des programmes Windows. |
| Préparation | `LV_MODELE_SERVICE=gemma3-texte:4b` remplace le 8B (trop gros pour 7 Go) ; `LV_MODELE_3B=llama3.2:3b` ; `OLLAMA_MAX_LOADED_MODELS=1`. | Mémoire du PC. |
| Tunnel | État de Funnel lu par `tailscale funnel status --json` (`AllowFunnel`). | Le texte de la commande diffère entre versions de Tailscale. |
| Retour en arrière | Tâches Windows désactivées (non supprimées), `C:\lyrics-vocab` conservé, sauvegardes finales `*_bascule.dump`. | Retour possible en quelques minutes. |

## Points connus à reprendre

- **Test chronométré instable** (noté le 2026-12-01) : `backend/app/tests/test_base.py::test_volumetrie_revisions_du_jour` exige que chaque mesure reste sous 0,05 s. Dans la suite complète, la première mesure (à froid) a atteint 0,10 s une fois ; le test passe relancé seul. Pistes : mesure d'échauffement écartée, ou médiane au lieu du maximum. Non modifié pour l'instant.
- **Redémarrage par la tâche planifiée** (constaté et corrigé le 2026-12-02) : `Stop-ScheduledTask "Lyrics Vocab Backend"` (étape 5 de la mise à jour du README) fermait la console `conhost` de la tâche, pas le script `start_backend.ps1` ni son backend ; le nouveau script ne les prenait pas pour des orphelins (leur parent vivait encore) et l'ancien code continuait de servir. Correction : au démarrage, `start_backend.ps1` arrête toute autre instance de lui-même et ses descendants (`scripts/instances.ps1`, sans toucher à sa propre console ni à ses enfants) ; étape 5 bis du README : vérifier l'heure de démarrage du processus du port 8000. Tests : `backend/app/tests/test_demarrage.py` (sélection sur des processus fictifs, et vrais processus au nom unique, jamais le vrai script). « Tout couper / Tout lancer » n'était pas touché.
- **Gradle** : une extension de VS Code a voulu passer le wrapper de 8.12 à 9.7.1 (2026-12-01) ; changement annulé. Une montée de version sera une tâche séparée, testée avec le build de l'APK.

## Exigences [S] non réalisées (reportées en v2, REC-03)

- NOT-09 : relance 3 heures après la notification.
- DES-08 : tests « golden » des quatre écrans (les écrans ont été comparés aux planches par captures à 390 px, voir ci-dessous).
- FLU-10 : synchronisation périodique en arrière-plan (hors v1 par défaut).
- SAV-07 : chiffrement des sauvegardes copiées dans un cloud (dépend du service choisi).
- MAT-10 et MAT-11 sont réalisés ; TRA-05 (traduction de l'extrait entier à la demande) ne l'est pas.

## Comparaison aux planches (DES-36)

Captures de la PWA à 390 × 844 comparées aux fichiers de `Docs/design` le 2026-10-12 :

- Choix des artistes : identique (en-tête, grille 3 colonnes, anneau et coche, panneau du bas).
- Révisions du jour : identique (en-tête 330, carte à 200, réponses à 540, aide à 620) ; écart justifié : bouton fermer en surimpression et série masquée pendant la session.
- Fiche d'un mot : identique (en-tête 250, cartes à 220, étiquette IA à droite, tuiles) ; écart justifié : boutons retour et « … » en surimpression.
- Bibliothèque : identique (titre, recherche, filtres, cartes, bouton « + » à 104 du bas) ; écart justifié : icône de tri dans le champ de recherche.
