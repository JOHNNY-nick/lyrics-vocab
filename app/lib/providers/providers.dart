// Fournisseurs Riverpod (22.2). Les écrans ne lisent que ces fournisseurs (FLU-01, CLI-06).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/divers.dart';
import '../models/mot.dart';
import '../models/revision.dart';
import '../services/api_client.dart';
import '../services/connectivite_service.dart';
import '../services/depot_donnees.dart';
import '../services/local_cache.dart';
import '../services/notifications_service.dart';
import '../services/dictee_service.dart';
import '../services/prononciation_service.dart';
import '../services/sync_service.dart';

/// Tout ce qui dépend de la plateforme, construit au démarrage (main.dart) ou par les tests.
class Environnement {
  Environnement({
    required this.mobile,
    required this.api,
    required this.depot,
    required this.connectivite,
    required this.notifications,
    this.cache,
    this.sync,
    this.adresseModifiable = false,
    ServicePrononciation? prononciation,
    ServiceDictee? dictee,
  }) : prononciation = prononciation ?? PrononciationNeutre(),
       dictee = dictee ?? DicteeNeutre(disponible: false);

  final bool mobile;
  final ApiClient api;
  final DepotDonnees depot;
  final ServiceConnectivite connectivite;
  final ServiceNotifications notifications;
  final LocalCache? cache;
  final SyncService? sync;
  final bool adresseModifiable;

  /// Prononciation vocale des mots (synthèse vocale de l'appareil).
  final ServicePrononciation prononciation;
  final ServiceDictee dictee;
}

final environnementProvider = Provider<Environnement>((ref) => throw UnimplementedError());

final depotProvider = Provider<DepotDonnees>((ref) => ref.watch(environnementProvider).depot);

/// Incrémenté après chaque écriture locale ou synchronisation : les listes se rafraîchissent.
final versionDonneesProvider = StateProvider<int>((ref) => 0);

// --- Connexion et synchronisation ---------------------------------------------------------

@immutable
class EtatConnexionUI {
  const EtatConnexionUI({
    this.etat = EtatConnexion.aVerifier,
    this.syncTerminee = false,
    this.erreurSync = false,
    this.clientTropAncien = false,
    this.versionServeur,
    this.apk,
    this.pause = false,
    this.arret = false,
  });
  final EtatConnexion etat;
  final bool syncTerminee;
  final bool erreurSync;
  final bool clientTropAncien;
  final String? versionServeur;
  final Map<String, dynamic>? apk;

  /// PC en mode pause : consultation seulement (pas d'ajout de mots ni d'exercices).
  final bool pause;

  /// Tout est coupé sur le PC : seul le veilleur répond (version web : écran « Tout lancer »).
  final bool arret;

  bool get joignable => etat == EtatConnexion.enLigne || etat == EtatConnexion.synchronisation;

  EtatConnexionUI copyWith({
    EtatConnexion? etat,
    bool? syncTerminee,
    bool? erreurSync,
    bool? clientTropAncien,
    String? versionServeur,
    Map<String, dynamic>? apk,
    bool? pause,
    bool? arret,
  }) => EtatConnexionUI(
    etat: etat ?? this.etat,
    syncTerminee: syncTerminee ?? this.syncTerminee,
    erreurSync: erreurSync ?? this.erreurSync,
    clientTropAncien: clientTropAncien ?? this.clientTropAncien,
    versionServeur: versionServeur ?? this.versionServeur,
    apk: apk ?? this.apk,
    pause: pause ?? this.pause,
    arret: arret ?? this.arret,
  );
}

class ConnexionNotifier extends StateNotifier<EtatConnexionUI> {
  ConnexionNotifier(this.ref) : super(const EtatConnexionUI());
  final Ref ref;
  Timer? _effacement;

  Environnement get _env => ref.read(environnementProvider);

  /// Appelé par SyncService à chaque changement d'état.
  void surEtat(EtatConnexion etat, ResultatSync? resultat) {
    if (!mounted) return;
    final sante = _env.sync?.derniereSante;
    state = state.copyWith(
      etat: etat,
      erreurSync: resultat == ResultatSync.erreur || _env.cache?.aExaminer().isNotEmpty == true,
      clientTropAncien: resultat == ResultatSync.clientTropAncien,
      versionServeur: sante?.version,
      apk: sante?.apk,
      pause: sante?.pause,
      arret: sante?.arret,
    );
    if (sante != null && sante.enPreparation) ref.read(relanceProvider.notifier).suivre();
    if (resultat == ResultatSync.termine) {
      state = state.copyWith(syncTerminee: true);
      _effacement?.cancel();
      _effacement = Timer(const Duration(seconds: 3), () {
        if (mounted) state = state.copyWith(syncTerminee: false); // SYN-26
      });
      ref.read(versionDonneesProvider.notifier).state++;
    }
    ref.read(fileActionsProvider.notifier).actualiser();
  }

  /// Vérifie le serveur (PWA : écran « Le serveur ne répond pas », PWA-04).
  Future<bool> verifier() async {
    final sante = await _env.api.sante();
    final codeRefuse = sante != null && await _env.api.codeRefuse();
    if (!mounted) return sante != null && !codeRefuse;
    state = state.copyWith(
      etat: sante == null
          ? EtatConnexion.pcInjoignable
          : (codeRefuse ? EtatConnexion.codeAccesRequis : EtatConnexion.enLigne),
      versionServeur: sante?.version,
      apk: sante?.apk,
      pause: sante?.pause,
      arret: sante?.arret ?? false,
    );
    if (sante != null && sante.enPreparation) ref.read(relanceProvider.notifier).suivre();
    return sante != null && !codeRefuse;
  }

  /// Lance un cycle (mobile) ; [manuel] pour le bouton « Synchroniser maintenant ».
  Future<ResultatSync?> synchroniser({bool manuel = false}) async {
    final sync = _env.sync;
    if (sync == null) {
      await verifier();
      ref.read(versionDonneesProvider.notifier).state++;
      return null;
    }
    return sync.synchroniser(manuel: manuel);
  }

  @override
  void dispose() {
    _effacement?.cancel();
    super.dispose();
  }
}

/// Mode pause du PC et droit de le changer (propriétaire), lus à l'ouverture des Réglages.
final systemeProvider = FutureProvider.autoDispose<Map<String, dynamic>>(
  (ref) => ref.watch(environnementProvider).api.etatSysteme(),
);

final connexionProvider = StateNotifierProvider<ConnexionNotifier, EtatConnexionUI>(
  (ref) => ConnexionNotifier(ref),
);

// --- Relance du PC (barre de relance) -----------------------------------------------------

/// Étapes d'une relance, dans l'ordre : demande reçue, serveur redémarré, base ouverte, IA
/// démarrée, modèle chargé. La barre n'est pleine qu'une fois toutes franchies : l'ajout d'un
/// mot fonctionne alors (backend/app/services/preparation.py).
const nombreEtapesRelance = 5;

/// Étapes de « Tout couper » : demande reçue, tout arrêté (seul le veilleur répond).
const nombreEtapesArret = 2;

/// Durée habituelle de chaque étape (s), pour que la barre avance aussi pendant une étape.
/// Modèle : 136 s mesurées le 2026-11-04 après un arrêt (lecture d'environ 5 Go sur le disque).
const _dureesEtapes = [2.0, 8.0, 2.0, 4.0, 120.0];
const _dureesEtapesArret = [2.0, 15.0];

@immutable
class EtatRelance {
  const EtatRelance({
    this.active = false,
    this.arret = false,
    this.franchies = 0,
    this.progression = 0,
    this.iaManquante = false,
    this.echec = false,
  });

  /// Barre affichée (version web : à la place de l'application).
  final bool active;

  /// « Tout couper » plutôt que « Tout lancer ».
  final bool arret;

  /// Étapes franchies, de 0 à [nombreEtapes].
  final int franchies;

  /// Remplissage de la barre (0 à 1), qui avance aussi entre deux étapes.
  final double progression;

  /// Tout est prêt sauf l'IA (Ollama absent ou modèle non chargé).
  final bool iaManquante;

  /// Le PC n'a pas fini dans le délai : un bouton permet de reprendre le suivi.
  final bool echec;

  int get nombreEtapes => arret ? nombreEtapesArret : nombreEtapesRelance;

  bool get terminee => franchies >= nombreEtapes;
}

/// Suit une relance jusqu'au bout, quel que soit l'écran affiché : pendant la bascule, le PC
/// ne répond pas quelques secondes, ce qui n'est pas une panne.
class RelanceNotifier extends StateNotifier<EtatRelance> {
  RelanceNotifier(this.ref) : super(const EtatRelance());
  final Ref ref;

  /// Interrogations du PC : chaque seconde et demie, 6 minutes au plus (le serveur attend
  /// Ollama 2 min puis le modèle 5 min au plus ; 136 s pour le modèle le 2026-11-04).
  static const intervalle = Duration(milliseconds: 1500);
  static const essaisMax = 240;

  /// Délai avant de rendre la main une fois tout prêt (le message « Tout est prêt » se lit).
  static const delaiFin = Duration(seconds: 2);

  bool _enCours = false;

  /// « Tout lancer » : envoie la demande au veilleur puis suit la relance. Faux si le PC n'a
  /// pas reçu la demande.
  Future<bool> lancer() => _demander(arret: false);

  /// « Tout couper » : même suivi, jusqu'à ce que seul le veilleur réponde.
  Future<bool> couper() => _demander(arret: true);

  Future<bool> _demander({required bool arret}) async {
    if (_enCours) return true;
    _demarrer(arret: arret);
    try {
      await ref.read(environnementProvider).api.alimenter(arret: arret);
    } on Exception {
      _enCours = false;
      if (mounted) state = const EtatRelance();
      return false;
    }
    unawaited(_suivre());
    return true;
  }

  /// Relance déjà en cours sur le PC (lancée ailleurs, ou application ouverte pendant un
  /// démarrage) : suit sans rien demander.
  void suivre() {
    if (_enCours) return;
    _demarrer(arret: state.echec && state.arret);
    unawaited(_suivre());
  }

  void _demarrer({required bool arret}) {
    _enCours = true;
    final total = arret ? nombreEtapesArret : nombreEtapesRelance;
    state = EtatRelance(active: true, arret: arret, franchies: 1, progression: 1 / total);
  }

  /// Étapes de « Tout couper » franchies : tout est arrêté quand seul le veilleur répond.
  static int franchiesArretDepuis(Sante? sante) => sante != null && sante.arret ? nombreEtapesArret : 1;

  /// Étapes franchies d'après la santé du PC ; null : le PC ne répond pas (bascule).
  static int franchiesDepuis(Sante? sante) {
    if (sante == null || sante.arret) return 1;
    if (!sante.baseOk) return 2;
    // Mode pause : l'IA reste arrêtée exprès, rien d'autre à attendre.
    if (sante.pause || !sante.preparationEnCours) return nombreEtapesRelance;
    return sante.iaPrete ? 4 : 3;
  }

  Future<void> _suivre() async {
    final api = ref.read(environnementProvider).api;
    final arret = state.arret;
    final total = state.nombreEtapes;
    final durees = arret ? _dureesEtapesArret : _dureesEtapes;
    var franchies = state.franchies;
    var essaisEtape = 0;
    Sante? sante;
    for (var i = 0; i < essaisMax && mounted; i++) {
      await Future<void>.delayed(intervalle);
      if (!mounted) return;
      sante = await api.sante();
      final atteintes = arret ? franchiesArretDepuis(sante) : franchiesDepuis(sante);
      // La barre ne recule jamais, même si une réponse arrive dans le désordre.
      if (atteintes > franchies) {
        franchies = atteintes;
        essaisEtape = 0;
      } else {
        essaisEtape++;
      }
      if (franchies >= total) break;
      final duree = durees[franchies];
      final avance = 0.9 * (1 - math.exp(-essaisEtape * intervalle.inMilliseconds / 1000 / duree));
      state = EtatRelance(
        active: true,
        arret: arret,
        franchies: franchies,
        progression: (franchies + avance) / total,
      );
    }
    if (!mounted) return;
    if (franchies < total) {
      _enCours = false;
      state = EtatRelance(
        active: true,
        arret: arret,
        franchies: franchies,
        progression: state.progression,
        echec: true,
      );
      return;
    }
    state = EtatRelance(
      active: true,
      arret: arret,
      franchies: total,
      progression: 1,
      iaManquante: !arret && sante != null && !sante.pause && !sante.modeleCharge,
    );
    ref.invalidate(systemeProvider);
    await ref.read(connexionProvider.notifier).synchroniser(manuel: true);
    await Future<void>.delayed(delaiFin);
    if (!mounted) return;
    _enCours = false;
    state = const EtatRelance();
  }
}

final relanceProvider = StateNotifierProvider<RelanceNotifier, EtatRelance>((ref) => RelanceNotifier(ref));

@immutable
class EtatFile {
  const EtatFile({this.enAttente = 0, this.aExaminer = const []});
  final int enAttente;
  final List<OperationSync> aExaminer;
}

class FileActionsNotifier extends StateNotifier<EtatFile> {
  FileActionsNotifier(this.ref) : super(const EtatFile()) {
    actualiser();
  }
  final Ref ref;

  LocalCache? get _cache => ref.read(environnementProvider).cache;

  void actualiser() {
    final cache = _cache;
    if (cache == null || !mounted) return;
    state = EtatFile(enAttente: cache.file().length, aExaminer: cache.aExaminer());
  }

  Future<void> reessayer(String opId) async {
    await _cache?.reessayer(opId);
    actualiser();
    unawaited(ref.read(connexionProvider.notifier).synchroniser());
  }

  Future<void> abandonner(String opId) async {
    await _cache?.abandonner(opId);
    actualiser();
  }
}

final fileActionsProvider = StateNotifierProvider<FileActionsNotifier, EtatFile>(
  (ref) => FileActionsNotifier(ref),
);

/// Signale une écriture : rafraîchit les listes et le compteur d'actions en attente.
void signalerEcriture(Ref ref) {
  // Les deux lectures d'abord : le changement de version invalide les fournisseurs qui la
  // suivent (mots, réglages), dont souvent l'appelant, et son « ref » ne lit plus rien ensuite.
  final version = ref.read(versionDonneesProvider.notifier);
  final file = ref.read(fileActionsProvider.notifier);
  version.state++;
  file.actualiser();
}

/// Même chose depuis un widget.
void signalerEcritureWidget(WidgetRef ref) {
  ref.read(versionDonneesProvider.notifier).state++;
  ref.read(fileActionsProvider.notifier).actualiser();
}

// --- Mots ---------------------------------------------------------------------------------

@immutable
class FiltresMots {
  const FiltresMots({this.niveau, this.q = '', this.tri = 'created_desc'});
  final String? niveau;
  final String q;
  final String tri;

  FiltresMots copyWith({Object? niveau = _absent, String? q, String? tri}) => FiltresMots(
    niveau: identical(niveau, _absent) ? this.niveau : niveau as String?,
    q: q ?? this.q,
    tri: tri ?? this.tri,
  );
}

const _absent = Object();

@immutable
class EtatMots {
  const EtatMots({
    this.items = const [],
    this.total = 0,
    this.page = 0,
    this.chargement = true,
    this.erreur,
    this.aSuite = false,
  });
  final List<Mot> items;
  final int total;
  final int page;
  final bool chargement;
  final Object? erreur;
  final bool aSuite;
}

final filtresMotsProvider = StateProvider<FiltresMots>((ref) => const FiltresMots());

/// Liste paginée filtrée (cache sur mobile, API sur PC) ; défilement continu par 50.
class MotsNotifier extends StateNotifier<EtatMots> {
  MotsNotifier(this.ref) : super(const EtatMots()) {
    charger();
  }
  final Ref ref;
  static const taille = 50;
  int _generation = 0;

  Future<void> charger() async {
    final generation = ++_generation;
    state = EtatMots(items: state.items, total: state.total, chargement: true);
    try {
      final f = ref.read(filtresMotsProvider);
      final page = await ref
          .read(depotProvider)
          .listerMots(niveau: f.niveau, q: f.q, tri: f.tri, page: 1, taille: taille);
      if (!mounted || generation != _generation) return;
      state = EtatMots(items: page.items, total: page.total, page: 1, chargement: false, aSuite: page.aSuite);
    } catch (e) {
      if (!mounted || generation != _generation) return;
      state = EtatMots(items: state.items, total: state.total, chargement: false, erreur: e);
    }
  }

  Future<void> chargerSuite() async {
    if (state.chargement || !state.aSuite) return;
    final generation = _generation;
    state = EtatMots(
      items: state.items,
      total: state.total,
      page: state.page,
      chargement: true,
      aSuite: true,
    );
    try {
      final f = ref.read(filtresMotsProvider);
      final page = await ref
          .read(depotProvider)
          .listerMots(niveau: f.niveau, q: f.q, tri: f.tri, page: state.page + 1, taille: taille);
      if (!mounted || generation != _generation) return;
      state = EtatMots(
        items: [...state.items, ...page.items],
        total: page.total,
        page: page.page,
        chargement: false,
        aSuite: page.aSuite,
      );
    } catch (e) {
      if (!mounted) return;
      state = EtatMots(
        items: state.items,
        total: state.total,
        page: state.page,
        chargement: false,
        erreur: e,
      );
    }
  }

  Future<void> supprimer(String id) async {
    await ref.read(depotProvider).supprimerMot(id);
    signalerEcriture(ref);
  }
}

final motsProvider = StateNotifierProvider<MotsNotifier, EtatMots>((ref) {
  ref.watch(filtresMotsProvider);
  ref.watch(versionDonneesProvider);
  return MotsNotifier(ref);
});

/// Trois derniers mots ajoutés (écran d'ajout, 27.3).
final derniersMotsProvider = FutureProvider.autoDispose<List<Mot>>((ref) async {
  ref.watch(versionDonneesProvider);
  return ref.watch(depotProvider).derniersMots(3);
});

const delaiPollingWeb = Duration(seconds: 2);
const delaiPollingMobile = Duration(seconds: 3);
const dureeMaxPolling = Duration(seconds: 90);

/// État de la fiche : le mot et le dépassement éventuel du délai d'attente (19.4, étape 6).
@immutable
class EtatFiche {
  const EtatFiche(this.mot, {this.delaiDepasse = false});
  final Mot? mot;
  final bool delaiDepasse;
}

/// Fiche d'un mot, avec interrogation de l'enrichissement jusqu'à un statut final (ENR-05).
final motDetailProvider = StreamProvider.autoDispose.family<EtatFiche, String>((ref, id) async* {
  final env = ref.watch(environnementProvider);
  final depot = env.depot;
  final debut = DateTime.now();
  var mot = await depot.obtenirMot(id);
  yield EtatFiche(mot);
  while (mot != null && !mot.enrichissementTermine) {
    if (DateTime.now().difference(debut) > dureeMaxPolling) {
      yield EtatFiche(mot, delaiDepasse: true);
      return;
    }
    await Future<void>.delayed(env.mobile ? delaiPollingMobile : delaiPollingWeb);
    try {
      if (env.mobile) await env.sync?.synchroniser();
      mot = await depot.obtenirMot(id);
    } on Exception {
      // Coupure passagère (réseau, PC) : la fiche déjà affichée reste, nouvel essai au tour
      // suivant ; le délai de 90 s borne l'attente.
      continue;
    }
    yield EtatFiche(mot);
  }
});

// --- Révisions ----------------------------------------------------------------------------

final revisionsDuesProvider = FutureProvider<RevisionsDues>((ref) async {
  ref.watch(versionDonneesProvider);
  return ref.watch(depotProvider).revisionsDues();
});

// --- Réglages et artistes -----------------------------------------------------------------

class ReglagesNotifier extends StateNotifier<AsyncValue<Reglages>> {
  ReglagesNotifier(this.ref) : super(const AsyncValue.loading()) {
    charger();
  }
  final Ref ref;

  Future<void> charger() async {
    state = await AsyncValue.guard(() => ref.read(depotProvider).reglages());
  }

  /// Aperçu pendant le glissement du curseur, sans enregistrement.
  void apercu(Reglages reglages) => state = AsyncValue.data(reglages);

  /// Enregistrement immédiat (US-07) ; le web écrit par l'API, le mobile en local puis file.
  Future<void> modifier(Reglages nouveaux) async {
    final precedents = state.valueOrNull;
    final env = ref.read(environnementProvider);
    state = AsyncValue.data(nouveaux);
    try {
      await env.depot.enregistrerReglages(nouveaux);
      // Avant signalerEcriture : elle reconstruit ce fournisseur (versionDonneesProvider), et
      // « ref » n'est plus utilisable ensuite ; la reprogrammation des notifications était
      // alors perdue.
      if (env.cache != null) await env.notifications.reprogrammer(env.cache!);
    } catch (e) {
      if (mounted && precedents != null) state = AsyncValue.data(precedents);
      rethrow;
    }
    if (mounted) signalerEcriture(ref);
  }
}

final reglagesProvider = StateNotifierProvider<ReglagesNotifier, AsyncValue<Reglages>>((ref) {
  ref.watch(versionDonneesProvider);
  return ReglagesNotifier(ref);
});

final artistesPreferesProvider = FutureProvider<List<Artiste>>((ref) async {
  ref.watch(versionDonneesProvider);
  return ref.watch(depotProvider).artistesPreferes();
});

final suggestionsProvider = FutureProvider<List<Artiste>>((ref) async {
  return ref.watch(depotProvider).suggestions();
});

/// Enregistre la liste ordonnée des artistes préférés.
Future<void> enregistrerArtistes(WidgetRef ref, List<Artiste> artistes) async {
  await ref.read(depotProvider).enregistrerArtistes(artistes);
  ref.read(versionDonneesProvider.notifier).state++;
  ref.read(fileActionsProvider.notifier).actualiser();
}

/// Onboarding déjà fait : sur mobile, dans la méta ; sur le web, si des artistes existent.
final onboardingFaitProvider = StateProvider<bool?>((ref) => null);
