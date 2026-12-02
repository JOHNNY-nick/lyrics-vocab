# Lyrics & Vocab autonome — document de conception

> Statut : **décisions D1 à D16 prises le 1er décembre 2026** (section 15). Le développement
> commence après l'accord du porteur sur le plan de la V0. Les points juridiques (sections 5.2, 6, 7 et 9.1) sont à faire valider par un
> juriste : ce document décrit les risques, il ne tranche pas.

## 1. Objet et périmètre

Aujourd'hui, Lyrics & Vocab est un service personnel : un backend FastAPI, PostgreSQL et Ollama
tournent sur le PC du porteur, et les applications (APK Android, PWA) le joignent par Tailscale
ou par Internet (Funnel, code d'invitation). Sans ce PC allumé, rien ne fonctionne.

La refonte vise une **application autonome**, téléchargeable par n'importe qui depuis le site
de Legacy Corporation :

- tout tourne sur l'appareil de l'utilisateur ; pas de PC, pas de code d'invitation, pas de
  tunnel, pas de compte ;
- **Android d'abord**, y compris les téléphones d'entrée de gamme (le Galaxy A13 de 4 Go de RAM
  est la référence basse), **puis Windows** ;
- une **base sans IA obligatoire** et une **IA en option**, téléchargée en Wi-Fi.

Hors périmètre de la première version : iOS (il faut un Mac et un compte Apple), la
synchronisation entre appareils, les comptes en ligne.

## 2. Ce que l'étude du 1er décembre a établi

Mesures sur le PC actuel (i7-11850H, 32 Go, NVIDIA T1200 4 Go) et essai sur 5 extraits
inventés, avec les vraies requêtes (`backend/app/prompts.toml`) et les vraies validations du code.
Notes sur 5, appréciation de l'auteur de l'essai.

| Modèle (Ollama) | Téléchargement | Mémoire | Vitesse sur ce PC | Traduction | Explication | Exercices (traduction fournie) |
| --- | --- | --- | --- | --- | --- | --- |
| llama3.1:8b (actuel) | 4,9 Go | 5,6 Go | ≈ 11 jetons/s (processeur + carte graphique) | 3,6 | 4,0 | bons |
| llama3.2:3b | 2,0 Go | 2,9 Go | ≈ 47 jetons/s (carte graphique) | 1,6 (« rompre l'ice ») | 3,6 | bons |
| gemma3:1b | 0,81 Go | 0,9 Go | ≈ 107 jetons/s | 2,4 (« ghosted » → « éteint ») | 3,4 | bons |
| qwen3:1.7b | 1,36 Go | 1,7 Go | ≈ 85 jetons/s | **vide** avec la requête actuelle ; 1,2 sans « réflexion » | 3,0 | souvent faux (phrase anglaise en français) |
| qwen3.5:2b | 2,68 Go | 3,0 Go | ≈ 40 jetons/s | **vide** avec la requête actuelle ; 1,6 sans « réflexion » | 3,8 | bons |
| phi4-mini (3,8B) | 2,49 Go | 3,65 Go | ≈ 31 jetons/s | 2,4 (« ghosted » → « ignoré ; murmuré sur mon téléphone ») | **4,2** | bons, quelques fautes de français |

**Essai complémentaire du 2 décembre (modèle intermédiaire, D16).** Une fois de l'espace libéré
sur le disque, gemma3:4b et qwen3.5:4b ont été essayés avec le même protocole ; le 8B et
phi4-mini ont été refaits dans la même session pour une comparaison homogène (les notes du 8B
diffèrent un peu du premier essai : même protocole, réponses du modèle différentes). Chaque
modèle d'essai a été supprimé après son passage.

| Modèle | Téléchargement | Mémoire | Vitesse sur ce PC | Un exercice | Traduction | Explication | Exercices valides | Fautes de français relevées | Licence |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| llama3.1:8b (référence) | 4,9 Go | 5,6 Go | ≈ 8 jetons/s | ≈ 7,7 s | 3,2 (« lowkey » → « fatigué(e) en cachette ») | 4,0 | 15/15 | « j'ai dû débrouiller » | Llama |
| **gemma3:4b** — retenu | 3,35 Go | 3,5 Go | ≈ 15 jetons/s | ≈ 5,9 s | **4,3** (« lowkey » → « un peu ; discrètement ») | **4,7** | **15/15** | « il débrouille » | Conditions Gemma |
| qwen3.5:4b (`think: false`) | 3,32 Go | 3,7 Go | ≈ 16 jetons/s | ≈ 3,1 s | 3,4 | 3,8 (« salty » expliqué par « jaloux ») | 15/15 | « lâchons un toast » | Apache 2.0 |
| phi4-mini (3,8B) | 2,49 Go | 3,65 Go (1er essai) | ≈ 30 jetons/s | ≈ 1,8 s | 2,0 (une réponse vide ; « salty » → « salé ») | 4,0 | 9/15 | nombreuses (« faisons fondre la glace ») | MIT |

Sur ces 5 mots, gemma3:4b traduit mieux que le 8B ; l'échantillon est trop petit pour confier
la traduction à l'IA : elle reste celle du dictionnaire, gemma3:4b pouvant servir de secours
pour un mot absent du dictionnaire.

Conclusions qui guident la conception :

1. **Aucun petit modèle ne traduit correctement un mot d'argot.** La traduction doit venir d'un
   dictionnaire, jamais d'un petit modèle.
2. **Quand la traduction est fournie, même un modèle de 1 milliard de paramètres produit des
   exercices corrects.** L'IA embarquée peut donc se limiter à l'explication des mots inconnus
   et au renouvellement des exercices.
3. Les modèles Qwen3/Qwen3.5 consacrent leurs jetons à une « réflexion » et renvoient une réponse
   vide avec les requêtes actuelles : il faudrait désactiver ce mode (`think: false`).
4. Le 8B reste le meilleur pour produire les contenus à l'avance, sur le PC du porteur.
5. Vitesse attendue sur un téléphone de milieu de gamme (sources tierces, non mesurée) :
   15 à 25 jetons/s pour 1 milliard de paramètres, 7 à 13 pour 3 milliards. Sur un Galaxy A13,
   un modèle de 1 milliard de paramètres serait probablement trop lent (20 à 40 s par
   explication).

Sources de l'étude : liste en fin de document.

## 3. Architecture hors ligne

```
┌──────────────────────── Application (Flutter, Android puis Windows) ────────────────────────┐
│ Écrans actuels (ajout, fiche, bibliothèque, révisions, réglages)                             │
│        │                                                                                     │
│ Services locaux : mots · révisions SM-2 · exercices · évaluation par mots-clés · export     │
│        │                    │                          │                                     │
│ Base locale SQLite     Dictionnaire EN→FR       Contenus préparés       IA en option         │
│ (mots, révisions,      (fichier SQLite en       (explications,          (moteur llama.cpp,   │
│  extraits, réglages)    lecture seule, embarqué) exemples, exercices)    modèle téléchargé)  │
└──────────────────────────────────────────────────────────────────────────────────────────────┘
        Rien ne sort de l'appareil par défaut (section 8).
```

### 3.1 Base locale

- SQLite (paquet `drift` ou `sqflite`) à la place de Hive : requêtes sur les révisions dues,
  index, migrations versionnées. Mêmes tables qu'aujourd'hui, sans `utilisateur` ni curseurs de
  synchronisation.
- Les identifiants restent des UUID : c'est ce qui permet l'import depuis l'application actuelle
  (section 11).

### 3.2 Ajouter un mot

1. Normalisation du terme (`normalisation.dart`, déjà en Dart).
2. **Traduction** : recherche dans le dictionnaire embarqué (forme exacte, puis lemme, puis
   expression). Introuvable : saisie par l'utilisateur, ou IA en option (marquée « traduction
   proposée par l'IA, à vérifier »).
3. **Explication, exemples, exercices** : contenus préparés à l'avance si le mot figure dans la
   liste ; sinon IA en option ; sinon la fiche reste sans explication.
4. **Extrait de chanson** : selon l'option retenue en section 6 (paroles collées par
   l'utilisateur, recherche en ligne, ou les deux).

### 3.3 Contenus préparés en lot sur le PC du porteur

- Liste de mots : vocabulaire courant des chansons (argot, expressions, verbes à particule),
  **10 000 à 20 000 entrées** (décision D3). Il faut une liste de fréquences sous licence
  compatible ; à défaut, les entrées du dictionnaire marquées familier, argot ou expression.
- Pour chaque mot : explication (8B, requête `explication.sans_extrait`), 2 phrases d'exemple,
  et un exercice par niveau (facile, moyen, difficile).
- Validation automatique par les mêmes fonctions qu'aujourd'hui (`nettoyer_explication`,
  `est_francais`, `est_refus`, `analyser_paire`, `emploie_terme`), puis **relecture d'un
  échantillon** : l'essai a montré une étymologie inventée par le 8B (« salty »).
- **Durée de calcul, mesurée sur ce PC** : environ 40 s par mot tout en 8B, soit environ
  9 jours en continu pour 20 000 mots (environ 4,5 jours pour 10 000). Avec le 3B pour les
  exercices, environ 18 s par mot, soit environ 4 jours pour 20 000. Le PC sert aussi les amis :
  calcul de nuit, ou avec le service en pause.
- Résultat : un fichier SQLite compressé, versionné, avec la version des requêtes et du modèle
  qui l'ont produit.

### 3.4 Révisions et évaluation

- SM-2 : `app/lib/services/sm2.dart` existe déjà, testé avec les mêmes cas que Python.
- Évaluation sans IA : portage de `verdict_immediat` (réponse identique ou sans rapport),
  `evaluation_repli` / `verdict_par_mots_cles` et `garde_fou`. Le verdict reste « correct »,
  « proche » ou « incorrect ».
- IA en option : évaluation plus fine avec la requête `evaluation` actuelle, en gardant le garde-fou.

### 3.5 Réutilisé, porté, supprimé

| Élément actuel | Sort |
| --- | --- |
| Écrans, thème (`jetons.dart`), composants, `strings.dart`, polices, icônes | **Réutilisés** (adaptés : plus d'état « PC injoignable », plus de code d'invitation) |
| `sm2.dart`, `normalisation.dart`, modèles `Mot` / `Revision` / `Extrait` | **Réutilisés** |
| Notifications locales (`flutter_local_notifications`), tirage du mot au hasard | **Réutilisés** |
| `prompts.toml` | **Réutilisé** comme fichier embarqué (même versionnement) |
| `extraction.py` (293 lignes : repérage du terme, formes, découpe de l'extrait) | **Porté** en Dart |
| `ai_explainer.py`, `ai_traduction.py`, `ai_exemples.py`, `ai_exercise.py` (fonctions de nettoyage et de validation) | **Portés** en Dart (environ 650 lignes utiles) |
| `evaluation_repli.py`, `grossieretes.py` | **Portés** |
| `revisions.py`, `exercices_prets.py` (logique de planification et de préparation) | **Portés**, simplifiés (un seul utilisateur) |
| `lrclib_client.py`, `deezer_client.py`, `artistes.py` | **Portés seulement si** l'option (b) ou (c) est retenue (section 6) |
| Backend FastAPI, PostgreSQL, Alembic, `sync_service` (Python et Dart), `api_client.dart` | **Supprimés** |
| Comptes multiples, codes d'invitation, limite d'essais, Funnel, tunnel Cloudflare, page `/admin`, Web Push, mode pause, scripts PowerShell, page de lancement iPhone | **Supprimés** |

Au total, environ 2 000 à 2 700 lignes de Python à porter. Les 11 300 lignes de Dart actuelles
sont en grande partie conservées.

## 4. IA en option

### 4.1 Rôle

L'IA ne sert jamais à traduire (section 2). Elle explique un mot absent des contenus préparés,
renouvelle les exercices et affine l'évaluation. L'application fonctionne entièrement sans elle.

### 4.2 Moteur

- **Recommandé : `llamadart`** : llama.cpp, et LiteRT-LM en second moteur, derrière une seule
  interface Dart, pour Android et Windows. Il lit les fichiers GGUF, les mêmes qu'Ollama, ce qui
  permet de tester un modèle sur le PC avant de le livrer.
- **Solution de repli : `flutter_edge_ai`** (anciennement `flutter_gemma`) : llama.cpp,
  LiteRT-LM, MediaPipe, ONNX Runtime.
- Les deux paquets sont jeunes : il faut une couche d'abstraction dans l'application
  (`MoteurIa`) pour pouvoir changer de moteur.
- Sur certains téléphones haut de gamme, Gemini Nano (ML Kit, API Prompt) est déjà installé.
  C'est un bonus possible plus tard, car il n'existe ni sur l'entrée de gamme ni sur Windows.

### 4.3 Modèles retenus (décision du porteur, 1er décembre 2026)

Mobile : **IA légère**. Desktop : **modèle moyen**.

| Cible | Modèle | Pourquoi | À surveiller |
| --- | --- | --- | --- |
| Téléphone (6 Go de RAM et plus) — **retenu** | **gemma3:1b** (Q4, 0,81 Go) | Fonctionne avec les requêtes actuelles sans les modifier ; explications correctes (3,4/5) ; exercices bons ; le plus petit et le plus rapide | Licence « conditions Gemma » (pas Apache) : redistribution avec le texte des conditions et la politique d'usages interdits |
| Téléphone, remplaçant éventuel | Gemma 4 E2B (format LiteRT-LM, Apache 2.0) ; Qwen3.5 0.8B (Apache 2.0, `think: false`) | Licence plus simple | Taille LiteRT de Gemma 4 E2B inconnue (4,6 Go en GGUF Ollama, trop lourd) ; non testés |
| PC Windows — **retenu** | **llama3.1:8b** (Q4_K_M, 4,9 Go) | Le meilleur de l'essai (traduction 3,6/5, explication 4,0/5) ; c'est le modèle du service actuel, dont les requêtes sont déjà réglées | Licence Llama : mention « Built with Llama ». Demande 16 Go de RAM (5,6 Go mesurés en fonctionnement) ; sur ce PC, environ 11 jetons/s, soit une explication en 10 à 14 s ; sans carte graphique, nettement plus lent (non mesuré) |
| PC de 8 à 16 Go (D16) — **retenu** (2 décembre) | **gemma3:4b** (Q4, 3,35 Go, 3,5 Go de RAM mesurés) | Le meilleur de l'essai du 2 décembre, devant le 8B : traduction 4,3/5, explication 4,7/5, exercices 15/15 ; ≈ 15 jetons/s sur ce PC ; même famille de licence que gemma3:1b (téléphone) | Licence « conditions Gemma » (texte des conditions et politique d'usages interdits à joindre). **Traduction par le dictionnaire** malgré tout (5 mots seulement). Sur un PC de 8 Go, la marge est faible : IA proposée, pas imposée. Remplaçants : qwen3.5:4b (Apache 2.0, plus rapide, explications moins justes) ; phi4-mini écarté (9/15 exercices valides, traduction 2,0/5) |

### 4.4 Budget

| Élément | Budget |
| --- | --- |
| Application de base (APK arm64) | 30 à 50 Mo, dictionnaire et contenus préparés compris (APK actuel : 19,5 Mo) |
| Paquet de modèle téléphone | ≤ 1 Go (gemma3:1b : 0,81 Go) |
| Paquet de modèle PC | 4,9 Go (llama3.1:8b), téléchargement Wi-Fi ou filaire avec reprise et SHA-256 |
| Mémoire vive avec l'IA | ≤ 1,2 Go en plus de l'application (environ 200 Mo) |
| Seuil d'activation de l'IA | RAM totale ≥ 6 Go (mesurée sur l'appareil) ; en dessous, l'option est masquée et expliquée |
| Temps de réponse visé (milieu de gamme) | explication ≤ 8 s, exercice ≤ 5 s, avec affichage progressif |

### 4.5 Téléchargement du modèle

- Proposé, jamais imposé : écran « IA en option » avec la taille exacte, l'espace libre et la
  mémoire de l'appareil.
- **Wi-Fi uniquement** par défaut (`background_downloader`, `requiresWiFi`) ; données mobiles
  seulement si l'utilisateur le choisit explicitement.
- **Reprise** après coupure (`allowPause`, requêtes HTTP `Range`) ; téléchargement en
  arrière-plan avec notification. Android peut l'interrompre si l'application est fermée depuis
  les applications récentes : reprise au prochain lancement.
- **Vérification SHA-256** après téléchargement, avant le premier chargement ; empreinte et
  taille attendues livrées **dans l'application** (pas dans le même fichier que le modèle). En
  cas d'écart : fichier supprimé, message, nouvel essai.
- Hébergement : le site de Legacy Corporation, ou une version de dépôt (*release*) dédiée. Pour
  un modèle Gemma, le texte des conditions Gemma accompagne le fichier.
- Suppression du modèle depuis les réglages (espace récupéré affiché).
- Plus tard, sur le Play Store : « Play for On-device AI » (paquets de modèle ≤ 1,5 Go, ciblage
  par RAM), encore en bêta.

## 5. Dictionnaire anglais → français

### 5.1 Source

| Source | Contenu | Licence |
| --- | --- | --- |
| **Wiktionnaire** (fr.wiktionary.org), extrait par wiktextract (prise en charge de l'édition française à vérifier à l'étape 1) | Entrées anglaises **définies en français**, avec registre (familier, argot) et exemples | CC BY-SA 4.0 et GFDL (double licence) |
| Wiktionary anglais (en.wiktionary.org), extrait par wiktextract | Entrées anglaises définies en anglais, avec des **tables de traduction** vers le français | CC BY-SA 4.0 et GFDL |
| FreeDict eng-fra | Dictionnaire bilingue | Licence à vérifier (souvent GPL : **incompatible** avec CC BY-SA, d'après le Wiktionary) |

Recommandation : partir du **Wiktionnaire français**, qui donne directement des sens en
français, et compléter par les tables de traduction du Wiktionary anglais. Les deux sont à
comparer sur la liste de mots de l'étape 1, et aucune source sous GPL ou WordNet ne doit être
mélangée (compatibilité incertaine).

### 5.2 Obligations (CC BY-SA 4.0), à confirmer par le juriste

- **Attribution** : nommer la source (« Wiktionnaire, contributeurs »), lien vers la licence,
  indication des modifications (extraction, filtrage). Dans l'écran « À propos » et dans un
  fichier `LICENCES-DONNEES` livré avec l'application.
- **Partage à l'identique** : le fichier du dictionnaire dérivé est diffusé sous CC BY-SA 4.0.
  Le livrer comme **fichier de données séparé** (et le publier aussi en téléchargement) limite
  le risque que l'application entière soit considérée comme une adaptation ; à confirmer pour
  une version Pro propriétaire.
- Les contenus générés par le 8B à partir des mots (explications, exercices) ne reprennent pas
  le texte du Wiktionnaire. Leur statut (sortie d'un modèle sous licence Llama 3.1) est à faire
  confirmer. Par prudence, mention « Built with Llama ».

### 5.3 Taille

Non mesurée. Estimation : 5 à 25 Mo compressés pour le dictionnaire filtré, plus environ 8 Mo
pour 20 000 contenus préparés (environ 1,2 Ko par mot avant compression). **Mesure prévue à
l'étape 1** ; si le total dépasse 50 Mo, le dictionnaire complet devient un second
téléchargement et l'APK garde un noyau.

## 6. Paroles de chansons

L'application actuelle trouve un extrait (deux lignes) contenant le mot chez les artistes
préférés de l'utilisateur, grâce à LRCLIB (paroles) et Deezer (recherche d'artistes et de
morceaux). Trois options :

| | (a) L'utilisateur colle les paroles | (b) LRCLIB et Deezer, comme aujourd'hui | (c) Combinaison |
| --- | --- | --- | --- |
| Fonctionnement | Il colle les paroles d'une chanson ; l'application repère les mots et découpe l'extrait sur l'appareil | L'application interroge LRCLIB et Deezer depuis le téléphone | (a) par défaut ; (b) en option activée par l'utilisateur, après information |
| Réseau | Aucun | Requêtes vers lrclib.net et api.deezer.com (IP, artistes, titres, mots recherchés) | Seulement si l'option est activée |
| Expérience | Moins magique : le parcours s'inverse (« paroles → mots » au lieu de « mot → extrait ») | Identique à aujourd'hui | Les deux |
| Conditions d'utilisation | Sans objet | **LRCLIB** : aucune condition d'utilisation officielle trouvée ; base participative ; demande un User-Agent identifiant l'application. **Deezer** : conditions développeurs lues par des tiers comme **non commerciales**, avec un accord commercial nécessaire, modifiables et révocables sans préavis ; texte officiel ancien, à relire | Mêmes conditions pour la partie (b) |

**Risques de droits d'auteur, pour le juriste** :

- Les paroles sont des œuvres protégées : la base LRCLIB n'accorde aucun droit sur le texte.
  Afficher un extrait relève au mieux de l'exception de **courte citation** (CPI, art.
  L.122-5 3° a) : extrait court, but pédagogique ou critique, intégré à une œuvre seconde,
  auteur et source indiqués. La jurisprudence sur les paroles est **divergente** (affaires des
  extraits de Jean Ferrat : Versailles 2019 sévère, Paris 12 janvier 2021 favorable à la courte
  citation). Une application distribuée publiquement, et payante en Pro, accroît l'exposition.
- **(a)** : l'éditeur de l'application ne fournit ni n'héberge aucune parole ; l'utilisateur
  traite sur son appareil un texte qu'il s'est procuré. Risque le plus faible, mais les extraits
  ne doivent pas sortir de l'appareil (export, partage).
- **(b)** : l'application organise l'accès aux paroles et les affiche ; risque à la fois sur
  les droits des éditeurs et sur les conditions de Deezer pour une version payante.
- **(c)** : le risque de (b), limité aux utilisateurs qui activent l'option.
- Alternatives à étudier : fournisseurs de paroles sous licence (Musixmatch, LyricFind),
  payants ; demande d'accord à Deezer ; recherche d'artistes sans Deezer (saisie libre, sans
  photos).

## 7. Licences des composants

| Composant | Licence | Conséquence |
| --- | --- | --- |
| Code de l'application (Community) | À choisir (D7) ; le dépôt actuel n'a **aucun fichier LICENSE** (tous droits réservés par défaut) | Clean Slate Community est sous MIT |
| Dictionnaire (Wiktionnaire) | CC BY-SA 4.0 / GFDL | Section 5.2 |
| gemma3:1b | Conditions Gemma | Usage commercial possible ; texte des conditions et politique d'usages interdits transmis avec le modèle |
| Llama 3.1 / 3.2 | Licence Llama | « Built with Llama » ; seuil de 700 M d'utilisateurs mensuels sans objet |
| Qwen3, Qwen3.5, Gemma 4 | Apache 2.0 | Mention de la licence |
| llama.cpp | MIT | Mention |
| Paquets Flutter | Variables (MIT, BSD, Apache) | Écran des licences généré par Flutter (`LicenseRegistry`) |

## 8. Confidentialité

Principe : **aucune donnée n'est envoyée par défaut**, aucune télémétrie ni aucun rapport de
plantage, comme Clean Slate.

| Situation | Ce qui passe par Internet |
| --- | --- |
| Base, IA non installée, option paroles désactivée | **Rien** |
| Téléchargement du modèle (action de l'utilisateur) | Requête vers le site d'hébergement : adresse IP, fichier demandé |
| Option (b) ou (c) activée | Vers LRCLIB et Deezer : IP, User-Agent, noms d'artistes et de titres ; pour Deezer, recherches d'artistes |
| Recherche de mise à jour | Si activée : lecture d'un fichier de version sur le site (IP) ; **désactivée par défaut**, recherche manuelle (D10) |
| Version Pro | Activation et renouvellement de la licence, à la demande de l'utilisateur (comme Clean Slate, ENF-11) |

Une page « Confidentialité » sur le site et dans l'application décrit exactement ce tableau.
L'export contient les extraits de paroles : il est enregistré là où l'utilisateur le choisit,
jamais envoyé.

## 9. Modèle économique (options, sans décision)

| Option | Gratuit | Payant | Remarques |
| --- | --- | --- | --- |
| **A. Tout gratuit** | Tout | Dons éventuels | Le plus simple ; compatible avec une lecture stricte des conditions de Deezer |
| **B. Open core, comme Clean Slate** | Community, sous licence libre : base complète (dictionnaire, contenus préparés, révisions, paroles collées, export) | Pro : IA embarquée, packs de contenus étendus, version Windows, et plus tard le transfert téléphone ↔ PC | Aucune fonction Community ne passe en Pro (règle de Clean Slate). Contraintes en section 9.1 |
| **C. Gratuit limité** | Base, avec un nombre de mots ou d'exercices limité | Déblocage | Simple à construire, mais frustrant ; mal adapté à l'open core |

### 9.1 Contraintes de l'open core avec Flutter

- Clean Slate charge un module Pro séparé (`{app}\pro\`). En Flutter, le code Dart est compilé
  en **un seul binaire** : pas de module chargé à part sur Android. Il faudrait **deux builds**
  : Community, depuis le dépôt public ; Pro, depuis un dépôt privé qui dépend du noyau public
  comme paquet et ajoute ses fonctions.
- Les contenus préparés, le dictionnaire et les modèles sont des **données**. Un pack Pro
  peut être un téléchargement réservé aux licences, plus simple qu'un second build.
- **Hors Play Store**, la vente par clé de licence sur le site, comme Clean Slate (jeton
  signé, spécification « Licences » de la session du site), est possible. **Sur le Play
  Store**, la vente de fonctions numériques doit passer par la facturation Google Play :
  deux circuits à prévoir.
- L'option (b) des paroles et Deezer pose problème dans une version payante (section 6).
- Publication au nom de Legacy Corporation : la société n'est pas encore immatriculée (comme
  pour la signature de Clean Slate).

## 10. Distribution et mises à jour

- **Android, site de Legacy Corporation** : APK signé, page de téléchargement avec le **SHA-256**
  de l'APK et l'**empreinte du certificat de signature**, comme pour l'installeur de Clean Slate.
  Avertissement « installer depuis une source inconnue » expliqué pas à pas.
- **Nouvel identifiant d'application** (par exemple `com.legacycorporation.lyricsvocab`) et
  **nouvelle clé de signature**, distincte de la clé actuelle : les deux applications coexistent
  sur un même téléphone (section 11). Clé conservée hors ligne, avec une copie séparée. Sa
  perte empêcherait toute mise à jour.
- **Mises à jour** : par défaut, « Rechercher une mise à jour » dans les réglages (une requête
  au site, à la demande) ; recherche automatique en option. Téléchargement de l'APK, SHA-256
  vérifié, puis installateur Android. Les données locales sont conservées.
- **Windows** : installeur (Inno Setup ou MSIX), SHA-256 publié ; signature de code au nom de
  Legacy Corporation plus tard (même question que pour Clean Slate : SmartScreen).
- **Play Store, plus tard** : bundle AAB, signature d'application Play, formulaire « sécurité
  des données » (simple si rien n'est envoyé), facturation Google Play pour la version Pro,
  modèle par « Play for On-device AI ».

## 11. Transition depuis l'application actuelle

- L'application actuelle **continue de fonctionner** pour les amis pendant toute la refonte :
  même dépôt, même branche `main`, même clone de service, même APK (`1.0.0+N`). La refonte ne
  touche ni au backend ni à la CI actuels (section 12).
- **Export** : l'application actuelle exporte déjà ses mots et extraits en JSON
  (Réglages → « Exporter mes données », presse-papiers). Il manque les **révisions** (historique
  SM-2) et les réglages, et le presse-papiers ne convient pas à un gros volume. Évolution prévue
  : format `lyrics-vocab-export` version 2 (mots, extraits, révisions, réglages, version du
  format), enregistré dans un fichier ou partagé. Cela demande un nouvel APK pour les amis.
- **Import** dans la nouvelle application : lecture du fichier, contrôle de la version du
  format, fusion par UUID (pas de doublon si on importe deux fois), rapport « N mots, N
  révisions importés ».
- **Pour les amis qui ne font rien** : le porteur peut exporter la base de chacun depuis le PC
  (page `/admin`), **avec l'accord de l'ami**, puis lui envoyer son fichier.
- Fin de l'ancienne application : décidée plus tard, après l'import réussi chez chaque ami ;
  les bases du PC restent sauvegardées.

## 12. Organisation du code

| Option | Avantages | Inconvénients |
| --- | --- | --- |
| Branche `refonte` dans ce dépôt | Historique commun | La CI actuelle se déclenche sur chaque push ; risque d'erreur de branche sur le clone de service ; dépôt public et données volumineuses (dictionnaire) dans l'historique |
| `git worktree` de ce dépôt | Deux dossiers de travail sans changer de branche | Mêmes inconvénients que la branche, plus la confusion entre dossiers |
| **Nouveau dépôt privé** (recommandé), par exemple `lyrics-vocab-autonome` | Aucune interaction avec `main`, la CI ni le clone de service ; licence et CI propres ; rendu public au moment choisi (Community) | Code repris par copie : l'historique de l'ancienne application reste dans l'ancien dépôt |

Dans le nouveau dépôt :

- `app/` : l'application Flutter, partie d'une copie des écrans, du thème, de `sm2.dart` et de
  `normalisation.dart` (commit d'origine noté) ;
- `outils/` : les scripts Python de préparation (dictionnaire, contenus en lot avec Ollama),
  qui réutilisent les fonctions de validation actuelles ;
- `donnees/` : **pas** dans Git, mais en versions publiées (*releases*) ou en Git LFS, avec
  leur SHA-256 ;
- `docs/` : ce document, les décisions, la feuille de route, comme pour Clean Slate.

Dans le dépôt actuel, seuls s'ajoutent ce document et, plus tard, l'export v2 (étape 3).

## 13. Étapes livrables

Durées en jours de développement assisté, hors calcul sur le PC et hors délais de réponse du
juriste.

| Étape | Contenu | Livrable | Durée |
| --- | --- | --- | --- |
| **0. Décisions** | Réponses à la section 15 ; consultation du juriste (paroles, Deezer, CC BY-SA, conditions Gemma, sorties de Llama) | Décisions notées | porteur |
| **1. Données** | Extraction du Wiktionnaire (et comparaison avec le Wiktionary anglais), filtrage, SQLite, mesure de taille ; liste de mots ; scripts de génération en lot, validation, échantillon relu | Dictionnaire et contenus v1, avec licences | 5–8 j, plus 4 à 9 jours de calcul |
| **2. Version minimale (V0)** | Nouveau dépôt ; application Android hors ligne : ajouter un mot (dictionnaire et contenus), fiche, bibliothèque, révisions SM-2 avec exercices préparés et évaluation par mots-clés, notifications, **paroles collées** (option a), export et import | **APK alpha** testé par le porteur, puis par quelques amis | 8–12 j |
| 3. Passerelle | Export v2 dans l'application actuelle (nouvel APK pour les amis) ; import dans la nouvelle | Données des amis transférables | 2–3 j |
| 4. Paroles en ligne | Option (b) ou (c) si le juriste et le porteur la retiennent | Option désactivée par défaut | 3–5 j |
| 5. IA en option | Couche `MoteurIa`, `llamadart`, détection de la RAM, téléchargement Wi-Fi avec reprise et SHA-256, portage des validations et des requêtes | IA sur les téléphones de 6 Go et plus | 6–9 j |
| 6. Windows | Build Windows, notifications, installeur ; IA 3B ou 8B | Version PC | 3–5 j |
| 7. Distribution | Clé de signature, page du site (SHA-256, empreinte du certificat), mise à jour à la demande, pages Confidentialité et Licences | **Version 1.0 publique** | 2–4 j |
| 8. Pro (si option B) | Dépôt privé, build Pro, licence selon la spécification du site | Version Pro | 5–8 j |
| 9. Play Store (plus tard) | Bundle AAB, fiche, sécurité des données, facturation, paquets de modèle | Publication Play | 3–5 j |

**Première version utilisable au plus tôt : étapes 1 et 2, environ 13 à 20 jours de
développement**, plus le calcul des contenus, qui peut commencer pendant l'étape 2. Total
jusqu'à la version 1.0 publique (étapes 1 à 7) : environ 29 à 46 jours.

## 14. Risques et incertitudes

| Risque | Effet | Parade |
| --- | --- | --- |
| Paroles : avis juridique défavorable | Option (b) impossible ; parcours « paroles collées » seul | V0 conçue sur l'option (a) |
| Deezer : usage commercial refusé | Pas de recherche d'artistes dans la version payante | Recherche d'artistes sans Deezer, ou accord commercial |
| Qualité des contenus préparés (inventions du 8B) | Explications fausses diffusées à grande échelle | Validations, échantillon relu, signalement d'erreur dans l'application, version des contenus |
| Taille du dictionnaire au-delà du budget | APK trop lourd pour l'entrée de gamme | Noyau embarqué et dictionnaire complet téléchargeable |
| Vitesse réelle de l'IA sur téléphone (chiffres de tiers) | Attente trop longue | IA réservée aux appareils de 6 Go et plus, mesure à l'étape 5 sur de vrais appareils |
| Paquets `llamadart` / `flutter_edge_ai` jeunes | Pannes, changements d'API | Couche `MoteurIa` interchangeable |
| Licence Gemma (redistribution) | Obligations de diffusion | Texte des conditions livré ; alternative Apache (Gemma 4 E2B LiteRT, Qwen3.5 0.8B) à évaluer |
| Calcul en lot sur le PC du service | PC occupé 4 à 9 jours, service plus lent pour les amis | Calcul de nuit, ou service en pause |
| Clé de signature perdue | Plus de mise à jour possible | Copie hors ligne séparée dès sa création |
| Distribution hors Play Store | Méfiance (« source inconnue »), Play Protect | SHA-256, empreinte du certificat, page explicative ; Play Store ensuite |
| Société non immatriculée | Publication et vente au nom de Legacy Corporation impossibles | Calendrier commun avec Clean Slate |
| Charge du porteur | Deux projets en parallèle (Clean Slate, Lyrics & Vocab) | Étapes courtes, livrables indépendants |

Incertitudes non levées par l'étude : taille réelle du dictionnaire filtré ; qualité de Gemma 4
E2B (LiteRT) et de Qwen3.5 0.8B ; liste officielle des appareils compatibles avec Gemini Nano ;
texte actuel des conditions de Deezer et existence de conditions LRCLIB ; statut des sorties
de Llama 3.1 dans un produit commercial.

## 15. Décisions prises (1er décembre 2026)

| # | Décision |
| --- | --- |
| D1 | Paroles **collées par l'utilisateur** pour la V0 ; LRCLIB et Deezer seulement si le juriste l'accepte |
| D2 | **Wiktionnaire français en priorité**, complété par le Wiktionary anglais ; CC BY-SA accepté (attribution, partage à l'identique des données du dictionnaire) |
| D3 | **10 000 mots** préparés pour la V0 |
| D4 | Préparation en lot : **8B pour les explications, 3B pour les exercices** |
| D5 | IA embarquée : **gemma3:1b** sur mobile, **llama3.1:8b** sur desktop |
| D6 | Seuils : IA à partir de **6 Go** de RAM sur téléphone ; sur PC, modèle intermédiaire à partir de **8 Go**, 8B à partir de **16 Go** |
| D7 | Code gratuit sous **licence MIT** |
| D8 | **Open core**, comme Clean Slate |
| D9 | **Nouveau dépôt privé** pendant le développement ; la partie gratuite (MIT) devient publique au lancement |
| D10 | Mises à jour **vérifiées à la demande** par défaut |
| D11 | **Nouvel identifiant d'application et nouvelle clé de signature** |
| D12 | **Export des données par l'ami lui-même** |
| D13 | Nom et éditeur décidés à l'**immatriculation de Legacy Corporation** (voir 15.1) |
| D14 | **Une seule consultation juridique** pour tous les points (paroles, Deezer, LRCLIB, CC BY-SA, conditions Gemma, sorties de Llama, vente hors Play Store) |
| D15 | Version **Windows après l'APK alpha** |
| D16 | PC de 8 à 16 Go : IA avec un modèle intermédiaire ; **retenu le 2 décembre : gemma3:4b** (remplace phi4-mini, recommandé le 1er décembre ; tableau en section 2, choix en 4.3), traduction par le dictionnaire |

### 15.1 Le nom « Lyrics & Vocab » est-il déjà utilisé ? (constat, pas un avis juridique)

Recherche web du 1er décembre 2026 :

- aucune application nommée exactement « Lyrics & Vocab » trouvée sur Google Play ni sur l'App
  Store ;
- un projet personnel sur GitHub s'appelle « Lyrics & Vocab Companion » (extension Chrome et
  application, espagnol) ;
- noms proches dans la même catégorie : LyricLingo, Songlyo, LingoClip, LyricFluent, Lyrics
  Hunt, Lirica, LyriGo ;
- aucune marque « Lyrics & Vocab » trouvée par recherche web. **Ce n'est pas une recherche dans
  les registres** : à faire dans les bases de l'INPI, de l'EUIPO (TMview) et de l'USPTO, avec et
  sans « & », avant l'immatriculation.

Sources : [Lyrics & Vocab Companion](https://github.com/Nephistoz/lyrics-companion) ·
[LyricLingo](https://apps.apple.com/us/app/lyriclingo-learn-with-music/id6756243933) ·
[Songlyo](https://play.google.com/store/apps/details?id=com.everest.songlyo) ·
[LingoClip](https://apps.apple.com/us/app/lingoclip/id1192698323) ·
[Lyrics Hunt](https://play.google.com/store/apps/details?id=com.vova.songhunter&hl=en_US).

## Sources

Moteurs et modèles : [llamadart](https://github.com/strouksdev/llamadart) ·
[flutter_edge_ai](https://github.com/DenisovAV/flutter_edge_ai) ·
[LiteRT-LM](https://github.com/google-ai-edge/LiteRT-LM) ·
[Gemma 4 E2B](https://huggingface.co/google/gemma-4-E2B) ·
[Gemma 4 sur LiteRT-LM](https://developers.google.com/edge/litert-lm/models/gemma-4) ·
[conditions Gemma](https://ai.google.dev/gemma/terms?hl=fr) ·
[licence Llama 3.2](https://developer.meta.com/ai/llama3_2/license/) ·
[petits modèles 2026](https://www.bentoml.com/blog/the-best-open-source-small-language-models) ·
[Qwen 3.8 et 3.5](https://www.systemdesign.academy/explained/qwen-3-8) ·
[ML Kit, API Prompt](https://developer.android.com/blog/posts/ml-kit-s-prompt-api-unlock-custom-on-device-gemini-nano-experiences) ·
[vitesses sur téléphone (DEV)](https://dev.to/ssshanaka/i-ran-ai-models-on-a-budget-android-phone-heres-what-happened-43mm) ·
[Llama.cpp-termux](https://github.com/sanatani-hackers/Llama.cpp-termux).

Téléchargement et distribution : [background_downloader](https://pub.dev/packages/background_downloader) ·
[Play for On-device AI](https://developer.android.com/google/play/on-device-ai).

Paroles et API : [conditions Deezer pour les développeurs](https://developers.deezer.com/termsofuse) ·
[lecture tierce des conditions Deezer](https://github.com/asuteau/sillon/issues/43) ·
[LRCLIB, résumé tiers](https://bytetools.bytevancer.com/public-apis/music/lrclib-api) ·
[courte citation et paroles (Livres Hebdo)](https://www.livreshebdo.fr/article/la-reproduction-dextraits-de-paroles-de-chansons-12) ·
[droit de citation (Village de la Justice)](https://www.village-justice.com/articles/les-contraintes-droit-citation-litteraire,52891.html) ·
[courte citation et analyse (M. Cahen)](https://www.murielle-cahen.com/a/la-courte-citation-dune-oeuvre-est-licite-des-lors-quelle-est-justifiee-par-un-caractere-danalyse/).

Dictionnaire : [licence du Wiktionary](https://en.wiktionary.com/wiki/Wiktionary:COPY) ·
[wiktextract](https://www.github.com/tatuylonen/wiktextract).
