// Reproduction : bouton « Tout couper » dans les Réglages de la version web (PC).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lyrics_vocab/app.dart';
import 'package:lyrics_vocab/models/divers.dart';
import 'package:lyrics_vocab/providers/providers.dart';
import 'package:lyrics_vocab/services/connectivite_service.dart';
import 'package:lyrics_vocab/services/depot_api.dart';
import 'package:lyrics_vocab/services/local_cache.dart';
import 'package:lyrics_vocab/services/notifications_service.dart';
import 'package:lyrics_vocab/strings.dart';
import 'package:lyrics_vocab/theme/jetons.dart';
import 'package:lyrics_vocab/theme/theme.dart';
import 'package:lyrics_vocab/widgets/composants.dart';

import 'outils.dart';

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('version web : bouton « Tout couper » en haut des Réglages', (tester) async {
    final serveur = FauxServeur((r, c) {
      if (r.path.endsWith('/systeme')) return (200, {'pause': false, 'depuis': null, 'proprietaire': true});
      if (r.path.endsWith('/reglages')) return (200, const Reglages().toJson());
      if (r.path.endsWith('/artistes-preferes')) {
        return (
          200,
          [
            {'nom': 'Drake'},
          ],
        );
      }
      if (r.path.endsWith('/revisions/dues')) {
        return (200, {'items': [], 'total_dus': 0, 'jour': '2026-10-22', 'serie': 0});
      }
      if (r.path.endsWith('/mots')) return (200, {'items': [], 'total': 0, 'page': 1, 'taille': 50});
      return (200, santeOk());
    });
    final api = apiDeTest(serveur);
    final env = Environnement(
      mobile: false,
      api: api,
      depot: DepotApi(api),
      connectivite: ConnectiviteNeutre(),
      notifications: NotificationsNeutres(),
    );
    final prefs = MagasinMemoire();
    await prefs.ecrire(Meta.onboardingFait, {'v': true});
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [environnementProvider.overrideWithValue(env), prefsProvider.overrideWithValue(prefs)],
        child: const Application(),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    await tester.tap(find.text(S.navReglages).last);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
    // En haut des Réglages, visible sans faire défiler.
    final bouton = find.text(S.toutCouper);
    expect(bouton, findsOneWidget);
    expect(tester.getRect(bouton).bottom, lessThan(900));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('version web, tout coupé : « Tout lancer », barre de relance, puis l\'application', (
    tester,
  ) async {
    // Étapes vues par l'application : veilleur, bascule (PC muet), serveur sans IA, IA prête,
    // modèle chargé.
    var phase = 'arret';
    final demandes = <bool>[];
    Map<String, dynamic> preparation(bool ia, bool modele, bool enCours) => {
      ...santeOk(),
      'preparation': {'ia': ia, 'modele': modele, 'en_cours': enCours},
    };
    final serveur = FauxServeur((r, c) {
      final veilleur = phase == 'arret' || phase == 'relance';
      if (r.path.endsWith('/systeme') && r.method == 'PUT') {
        demandes.add(c!['arret'] as bool);
        phase = 'relance';
        return (202, {'pause': true, 'arret': true, 'demarrage': true, 'proprietaire': true});
      }
      if (r.path.endsWith('/systeme')) {
        return (200, {'pause': veilleur, 'arret': veilleur, 'proprietaire': true});
      }
      if (r.path.endsWith('/health')) {
        return (
          200,
          switch (phase) {
            'arret' => {...santeOk(), 'pause': true, 'arret': true},
            'relance' => {...santeOk(), 'pause': true, 'arret': true, 'demarrage': true},
            'base' => preparation(false, false, true),
            'ia' => preparation(true, false, true),
            _ => preparation(true, true, false),
          },
        );
      }
      if (veilleur) return (503, {'code': 'application_arretee', 'message': 'arrêté', 'details': {}});
      if (r.path.endsWith('/reglages')) return (200, const Reglages().toJson());
      if (r.path.endsWith('/artistes-preferes')) {
        return (
          200,
          [
            {'nom': 'Drake'},
          ],
        );
      }
      if (r.path.endsWith('/revisions/dues')) {
        return (200, {'items': [], 'total_dus': 0, 'jour': '2026-10-22', 'serie': 0});
      }
      if (r.path.endsWith('/mots')) return (200, {'items': [], 'total': 0, 'page': 1, 'taille': 50});
      return (200, santeOk());
    });
    final api = apiDeTest(serveur);
    final env = Environnement(
      mobile: false,
      api: api,
      depot: DepotApi(api),
      connectivite: ConnectiviteNeutre(),
      notifications: NotificationsNeutres(),
    );
    final prefs = MagasinMemoire();
    await prefs.ecrire(Meta.onboardingFait, {'v': true});
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [environnementProvider.overrideWithValue(env), prefsProvider.overrideWithValue(prefs)],
        child: const Application(),
      ),
    );
    Future<void> attendre(int secondes) async {
      for (var i = 0; i < secondes * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    await attendre(2);
    // Pas l'erreur « Le serveur ne répond pas » : l'état réel et le bouton de relance.
    expect(find.text(S.serveurMuet), findsNothing);
    expect(find.text(S.etatCoupe), findsOneWidget);
    await tester.tap(find.text(S.toutLancer));
    await attendre(2);
    expect(demandes, [false]);
    expect(find.text(S.etatRelance), findsOneWidget);
    expect(find.text(S.etapesRelance[1]), findsOneWidget);
    // Bascule : le veilleur s'arrête, le serveur n'est pas encore là. Ni erreur, ni retour en
    // arrière (c'était l'écran « Le serveur ne répond pas », et il fallait tout relancer).
    serveur.coupe = true;
    phase = 'base';
    await attendre(5);
    expect(find.text(S.serveurMuet), findsNothing);
    expect(find.text(S.etapesRelance[1]), findsOneWidget);
    serveur.coupe = false;
    await attendre(2);
    expect(find.text(S.etapesRelance[3]), findsOneWidget);
    // Serveur et base prêts, mais pas l'IA : l'application reste masquée.
    expect(find.text(S.navReglages), findsNothing);
    phase = 'ia';
    await attendre(2);
    expect(find.text(S.etapesRelance[4]), findsOneWidget);
    phase = 'pret';
    await attendre(2);
    expect(find.text(S.toutEstPret), findsWidgets);
    expect(find.text('100 %'), findsOneWidget);
    await attendre(3);
    expect(find.text(S.etatCoupe), findsNothing);
    expect(find.text(S.navReglages), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('version web : « Tout couper », barre d\'arrêt, puis « Tout est coupé »', (tester) async {
    var phase = 'marche';
    final demandes = <bool>[];
    final serveur = FauxServeur((r, c) {
      final veilleur = phase == 'coupe';
      if (r.path.endsWith('/systeme') && r.method == 'PUT') {
        demandes.add(c!['arret'] as bool);
        return (202, {'pause': false, 'arret': true, 'proprietaire': true});
      }
      if (r.path.endsWith('/systeme')) {
        return (200, {'pause': veilleur, 'arret': veilleur, 'proprietaire': true});
      }
      if (r.path.endsWith('/health')) {
        return (200, {...santeOk(), 'pause': veilleur, 'arret': veilleur});
      }
      if (veilleur) return (503, {'code': 'application_arretee', 'message': 'arrêté', 'details': {}});
      if (r.path.endsWith('/reglages')) return (200, const Reglages().toJson());
      if (r.path.endsWith('/artistes-preferes')) {
        return (
          200,
          [
            {'nom': 'Drake'},
          ],
        );
      }
      if (r.path.endsWith('/revisions/dues')) {
        return (200, {'items': [], 'total_dus': 0, 'jour': '2026-10-22', 'serie': 0});
      }
      if (r.path.endsWith('/mots')) return (200, {'items': [], 'total': 0, 'page': 1, 'taille': 50});
      return (200, santeOk());
    });
    final api = apiDeTest(serveur);
    final env = Environnement(
      mobile: false,
      api: api,
      depot: DepotApi(api),
      connectivite: ConnectiviteNeutre(),
      notifications: NotificationsNeutres(),
    );
    final prefs = MagasinMemoire();
    await prefs.ecrire(Meta.onboardingFait, {'v': true});
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [environnementProvider.overrideWithValue(env), prefsProvider.overrideWithValue(prefs)],
        child: const Application(),
      ),
    );
    Future<void> attendre(int secondes) async {
      for (var i = 0; i < secondes * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    await attendre(2);
    await tester.tap(find.text(S.navReglages).last);
    await attendre(2);
    await tester.tap(find.text(S.toutCouper));
    await attendre(1);
    await tester.tap(find.text(S.toutCouper).last); // confirmation
    await attendre(1);
    expect(demandes, [true]);
    expect(find.text(S.etatArret), findsOneWidget);
    expect(find.text(S.etapesArret[1]), findsOneWidget);
    // Bascule : le PC ne répond pas, la barre reste.
    serveur.coupe = true;
    await attendre(4);
    expect(find.text(S.serveurMuet), findsNothing);
    expect(find.text(S.etatArret), findsOneWidget);
    serveur.coupe = false;
    phase = 'coupe';
    await attendre(2);
    expect(find.text(S.etatCoupe), findsWidgets);
    expect(find.text('100 %'), findsOneWidget);
    await attendre(3);
    // Écran « Tout est coupé » avec le bouton de relance.
    expect(find.text(S.toutLancer), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('version web ouverte pendant un démarrage du PC : barre, puis l\'application', (tester) async {
    var pret = false;
    final serveur = FauxServeur((r, c) {
      if (r.path.endsWith('/health')) {
        return (
          200,
          {
            ...santeOk(),
            'preparation': {'ia': pret, 'modele': pret, 'en_cours': !pret},
          },
        );
      }
      if (r.path.endsWith('/systeme')) return (200, {'pause': false, 'arret': false, 'proprietaire': true});
      if (r.path.endsWith('/reglages')) return (200, const Reglages().toJson());
      if (r.path.endsWith('/artistes-preferes')) {
        return (
          200,
          [
            {'nom': 'Drake'},
          ],
        );
      }
      if (r.path.endsWith('/revisions/dues')) {
        return (200, {'items': [], 'total_dus': 0, 'jour': '2026-10-22', 'serie': 0});
      }
      if (r.path.endsWith('/mots')) return (200, {'items': [], 'total': 0, 'page': 1, 'taille': 50});
      return (200, santeOk());
    });
    final api = apiDeTest(serveur);
    final env = Environnement(
      mobile: false,
      api: api,
      depot: DepotApi(api),
      connectivite: ConnectiviteNeutre(),
      notifications: NotificationsNeutres(),
    );
    final prefs = MagasinMemoire();
    await prefs.ecrire(Meta.onboardingFait, {'v': true});
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [environnementProvider.overrideWithValue(env), prefsProvider.overrideWithValue(prefs)],
        child: const Application(),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text(S.etatRelance), findsOneWidget);
    expect(find.text(S.etapesRelance[3]), findsOneWidget);
    pret = true;
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(find.text(S.etatRelance), findsNothing);
    expect(find.text(S.navReglages), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('barre de relance : délai dépassé, puis prête sans IA', (tester) async {
    var reessais = 0;
    Future<void> afficher(EtatRelance etat) => tester.pumpWidget(
      MaterialApp(
        theme: construireTheme(Couleurs.clair, Brightness.light),
        home: Scaffold(
          body: SuiviRelance(etat: etat, onReessayer: () => reessais++),
        ),
      ),
    );
    await afficher(const EtatRelance(active: true, franchies: 4, progression: 0.85, echec: true));
    await tester.pumpAndSettle();
    expect(find.text(S.relanceTropLongue), findsOneWidget);
    await tester.tap(find.text(S.reessayer));
    expect(reessais, 1);
    await afficher(
      const EtatRelance(active: true, franchies: nombreEtapesRelance, progression: 1, iaManquante: true),
    );
    await tester.pumpAndSettle();
    expect(find.text(S.toutEstPretSansIa), findsOneWidget);
    expect(find.text('100 %'), findsOneWidget);
    expect(find.text(S.reessayer), findsNothing);
  });

  test('étapes de la relance d\'après la santé du PC', () {
    Sante sante(Map<String, dynamic> champs) => Sante.fromJson({...santeOk(), ...champs});
    expect(RelanceNotifier.franchiesDepuis(null), 1);
    expect(RelanceNotifier.franchiesDepuis(sante({'arret': true, 'demarrage': true})), 1);
    expect(RelanceNotifier.franchiesDepuis(sante({'base': 'indisponible'})), 2);
    final sansIa = sante({
      'preparation': {'ia': false, 'modele': false, 'en_cours': true},
    });
    expect(RelanceNotifier.franchiesDepuis(sansIa), 3);
    expect(sansIa.enPreparation, isTrue);
    expect(
      RelanceNotifier.franchiesDepuis(
        sante({
          'preparation': {'ia': true, 'modele': false, 'en_cours': true},
        }),
      ),
      4,
    );
    // Préparation finie (même sans IA), mode pause, ou serveur d'avant la barre : tout est prêt.
    expect(
      RelanceNotifier.franchiesDepuis(
        sante({
          'preparation': {'ia': false, 'modele': false, 'en_cours': false},
        }),
      ),
      nombreEtapesRelance,
    );
    expect(
      RelanceNotifier.franchiesDepuis(
        sante({
          'pause': true,
          'preparation': {'ia': false, 'modele': false, 'en_cours': true},
        }),
      ),
      nombreEtapesRelance,
    );
    expect(RelanceNotifier.franchiesDepuis(sante({})), nombreEtapesRelance);
    expect(sante({}).enPreparation, isFalse);
    expect(sante({'arret': true}).enPreparation, isFalse);
  });
}
