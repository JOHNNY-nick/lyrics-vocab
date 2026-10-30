// Tests d'interface (41.6, PWA-T08, QUAL-02).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:lyrics_vocab/app.dart';
import 'package:lyrics_vocab/models/divers.dart';
import 'package:lyrics_vocab/models/extrait.dart';
import 'package:lyrics_vocab/models/mot.dart';
import 'package:lyrics_vocab/models/revision.dart';
import 'package:lyrics_vocab/providers/providers.dart';
import 'package:lyrics_vocab/providers/session.dart';
import 'package:lyrics_vocab/services/connectivite_service.dart';
import 'package:lyrics_vocab/services/depot_api.dart';
import 'package:lyrics_vocab/services/depot_local.dart';
import 'package:lyrics_vocab/services/dictee_service.dart';
import 'package:lyrics_vocab/services/local_cache.dart';
import 'package:lyrics_vocab/services/notifications_service.dart';
import 'package:lyrics_vocab/services/prononciation_service.dart';
import 'package:lyrics_vocab/services/sm2.dart';
import 'package:lyrics_vocab/strings.dart';
import 'package:lyrics_vocab/theme/jetons.dart';
import 'package:lyrics_vocab/theme/theme.dart';
import 'package:lyrics_vocab/widgets/composants.dart';

import 'outils.dart';

class Banc {
  Banc(this.cache, this.depot, this.env, this.prefs);
  final LocalCache cache;
  final DepotLocal depot;
  final Environnement env;
  final Magasin prefs;
}

Future<Banc> preparerBanc({bool onboardingFait = true, Gestionnaire? serveur, ServiceDictee? dictee}) async {
  final cache = LocalCache(ouvrirMagasinMemoire);
  await cache.ouvrir();
  final api = apiDeTest(FauxServeur(serveur ?? (r, c) => (200, santeOk())));
  final depot = DepotLocal(cache: cache, api: api, declencherSync: () {}, serveurJoignable: () => false);
  final env = Environnement(
    mobile: true,
    api: api,
    depot: depot,
    cache: cache,
    connectivite: ConnectiviteNeutre(),
    notifications: NotificationsNeutres(),
    dictee: dictee,
  );
  final prefs = MagasinMemoire();
  if (onboardingFait) await prefs.ecrire(Meta.onboardingFait, {'v': true});
  return Banc(cache, depot, env, prefs);
}

Future<void> lancer(WidgetTester tester, Banc banc, {Size taille = const Size(390, 844)}) async {
  tester.view.physicalSize = taille;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        environnementProvider.overrideWithValue(banc.env),
        prefsProvider.overrideWithValue(banc.prefs),
      ],
      child: const Application(),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> arreter(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

Future<void> ajouterExtrait(Banc banc, String motId, {bool horsListe = false}) async {
  await banc.cache.ecrireExtrait(
    Extrait(
      id: 'e-$motId',
      motId: motId,
      texte: "I lowkey miss you\nBut I'm never saying that",
      surbrillanceDebut: 2,
      surbrillanceFin: 8,
      horsListe: horsListe,
      titre: 'Titre',
      artiste: 'Artiste',
    ),
  );
  final mot = banc.cache.motBrut(motId)!;
  await banc.cache.ecrireMot(
    mot.copyWith(
      traductionFr: 'discrètement',
      explication: 'Argot : veut dire un peu.',
      sourceExplication: 'ia',
      statutEnrichissement: 'ok',
      exemples: const [Exemple(en: 'I lowkey love this song.', fr: "J'aime un peu cette chanson.")],
    ),
  );
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('fr_FR');
    Intl.defaultLocale = 'fr_FR';
  });

  testWidgets('ajout_vide puis ajout_valide : bouton désactivé, navigation vers la fiche', (tester) async {
    final banc = await preparerBanc();
    await lancer(tester, banc);
    await tester.tap(find.text(S.navAjouter).last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(S.ajouterUnMot), findsWidgets);
    final bouton = find.widgetWithText(BoutonPrincipal, S.ajouter);
    expect(tester.widget<BoutonPrincipal>(bouton).onPressed, isNull);
    await tester.enterText(find.byType(TextField).first, 'lowkey');
    await tester.pump();
    expect(tester.widget<BoutonPrincipal>(bouton).onPressed, isNotNull);
    await tester.tap(bouton);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(S.ficheDuMot), findsOneWidget);
    expect(find.text(S.enrichissementEnCours), findsOneWidget);
    expect(find.byType(Squelette), findsWidgets);
    await arreter(tester);
  });

  testWidgets('ajout_doublon : message « déjà dans ta bibliothèque »', (tester) async {
    final banc = await preparerBanc();
    await banc.depot.creerMot('vibe');
    await lancer(tester, banc);
    await tester.tap(find.text(S.navAjouter).last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField).first, 'Vibe');
    await tester.pump();
    await tester.tap(find.widgetWithText(BoutonPrincipal, S.ajouter));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(S.motDejaPresent), findsOneWidget);
    expect(find.text(S.voirLaFiche), findsOneWidget);
    await arreter(tester);
  });

  testWidgets('fiche_etats et fiche_hors_liste : étiquette IA et mention hors liste', (tester) async {
    final banc = await preparerBanc();
    final mot = (await banc.depot.creerMot('lowkey')).mot;
    await ajouterExtrait(banc, mot.id, horsListe: true);
    await lancer(tester, banc);
    await tester.tap(find.text(S.navMots).last);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('lowkey').first);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(S.ficheDuMot), findsOneWidget);
    expect(find.text(S.etiquetteIA), findsNWidgets(2)); // explication et phrases d'exemple
    expect(find.text(S.exemples), findsOneWidget);
    expect(find.text(S.horsListe), findsOneWidget);
    expect(find.text(S.argot), findsOneWidget);
    expect(find.text('Titre — Artiste'), findsOneWidget);
    expect(find.text(S.ecouterChanson), findsOneWidget);
    expect(find.text(S.sEntrainer), findsOneWidget);
    // Prononciation : appui (vitesse normale) et appui long (lente).
    final haut = find.bySemanticsLabel(S.prononcer('lowkey'));
    await tester.tap(haut);
    await tester.longPress(haut);
    await tester.pump();
    expect((banc.env.prononciation as PrononciationNeutre).demandes, [('lowkey', false), ('lowkey', true)]);
    await arreter(tester);
  });

  testWidgets('revision_deroule : révéler, répondre, annuler, récapitulatif', (tester) async {
    final banc = await preparerBanc();
    final mot = (await banc.depot.creerMot('lowkey')).mot;
    await ajouterExtrait(banc, mot.id);
    await lancer(tester, banc);
    expect(find.text(S.motsAReviser(1)), findsOneWidget);
    await tester.tap(find.text(S.commencer));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(S.devineLeMot), findsOneWidget);
    expect(find.text(S.aideBoutons), findsOneWidget);
    final savais = find.widgetWithText(BoutonPrincipal, S.savais);
    expect(tester.widget<BoutonPrincipal>(savais).onPressed, isNull); // MAQ-06
    await tester.ensureVisible(find.text(S.reveler));
    await tester.tap(find.text(S.reveler));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('discrètement'), findsOneWidget);
    // Phrases pour employer le mot ; seul le mot se prononce, pas les phrases.
    expect(find.text(S.exemples), findsOneWidget);
    expect(find.text("J'aime un peu cette chanson."), findsOneWidget);
    expect(find.bySemanticsLabel(S.prononcer('lowkey')), findsOneWidget);
    expect(find.byType(BoutonPrononciation), findsOneWidget);
    expect(tester.widget<BoutonPrincipal>(savais).onPressed, isNotNull);
    await tester.ensureVisible(savais);
    await tester.tap(savais);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(S.annuler), findsOneWidget);
    await tester.tap(find.text(S.annuler));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('discrètement'), findsOneWidget); // retour sur la carte
    expect(banc.cache.file().where((o) => o.type == 'revision.repondre'), isEmpty);
    await tester.ensureVisible(find.widgetWithText(BoutonPrincipal, S.savais));
    await tester.tap(find.widgetWithText(BoutonPrincipal, S.savais));
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(S.bienJoue), findsOneWidget);
    expect(banc.cache.file().where((o) => o.type == 'revision.repondre').length, 1);
    await arreter(tester);
  });

  testWidgets('revision_exercice : phrase sans le mot, mot révélé après le verdict', (tester) async {
    final banc = await preparerBanc(
      serveur: (r, c) => switch (r.path) {
        final p when p.endsWith('/exercices') => (
          200,
          {'id': 'ex-1', 'phrase_fr': "J'adore discrètement ce restaurant.", 'generee': true},
        ),
        final p when p.endsWith('/evaluer') => (
          200,
          {
            'verdict': 'correct',
            'explication': 'Bonne traduction.',
            'verdict_repli': false,
            'reference_en': 'I lowkey love this restaurant.',
          },
        ),
        _ => (200, santeOk()),
      },
    );
    final mot = (await banc.depot.creerMot('lowkey')).mot;
    await ajouterExtrait(banc, mot.id);
    await lancer(tester, banc);
    expect(find.text('lowkey'), findsNothing); // l'accueil ne donne pas la réponse
    await tester.tap(find.text(S.commencer));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("J'adore discrètement ce restaurant."), findsOneWidget);
    expect(find.text(S.consigneMotCache), findsOneWidget);
    expect(find.text('lowkey'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'I lowkey love this restaurant.');
    await tester.pump();
    await tester.ensureVisible(find.text(S.valider));
    await tester.tap(find.text(S.valider));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(S.motAEmployer), findsOneWidget);
    expect(find.text('lowkey'), findsOneWidget);
    expect(find.text('I lowkey love this restaurant.'), findsWidgets);
    await arreter(tester);
  });

  testWidgets('revision_dictee : la réponse dite à voix haute est transcrite puis vérifiée', (tester) async {
    final evaluees = <String>{}; // Set.add renvoie un booléen : utilisable dans le motif
    final banc = await preparerBanc(
      dictee: DicteeNeutre(phrase: 'I lowkey love this restaurant'),
      serveur: (r, c) => switch (r.path) {
        final p when p.endsWith('/exercices') => (
          200,
          {'id': 'ex-1', 'phrase_fr': "J'adore discrètement ce restaurant.", 'generee': true},
        ),
        final p when p.endsWith('/evaluer') && evaluees.add('${c?['reponse']}') => (
          200,
          {
            'verdict': 'correct',
            'explication': 'Bonne traduction.',
            'verdict_repli': false,
            'reference_en': 'I lowkey love this restaurant.',
          },
        ),
        _ => (200, santeOk()),
      },
    );
    final mot = (await banc.depot.creerMot('lowkey')).mot;
    await ajouterExtrait(banc, mot.id);
    await lancer(tester, banc);
    expect(find.text('lowkey'), findsNothing); // l'accueil ne donne pas la réponse
    await tester.tap(find.text(S.commencer));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text("J'adore discrètement ce restaurant."), findsOneWidget);
    expect(find.text(S.consigneMotCache), findsOneWidget);
    expect(find.text('lowkey'), findsNothing);
    final micro = find.text(S.repondreAVoixHaute);
    await tester.ensureVisible(micro);
    await tester.tap(micro);
    await tester.pump(const Duration(milliseconds: 300));
    expect(evaluees, {'I lowkey love this restaurant'});
    expect((banc.env.dictee as DicteeNeutre).motAttendu, 'lowkey'); // aide à la transcription
    expect(find.text(S.taReponseLabel), findsOneWidget);
    expect(find.text('I lowkey love this restaurant'), findsOneWidget);
    expect(find.text(S.motAEmployer), findsOneWidget);
    expect(find.text('lowkey'), findsOneWidget);
    expect(find.text('I lowkey love this restaurant.'), findsWidgets);
    await arreter(tester);
  });

  testWidgets('revision_vide : « Rien à réviser aujourd\'hui »', (tester) async {
    final banc = await preparerBanc();
    await lancer(tester, banc);
    await tester.tap(find.text(S.navRevisions).last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Rien à réviser aujourd\'hui'), findsOneWidget);
    await arreter(tester);
  });

  testWidgets('bandeaux : hors ligne et PC injoignable', (tester) async {
    final banc = await preparerBanc();
    await lancer(tester, banc);
    final element = tester.element(find.byType(MaterialApp));
    final conteneur = ProviderScope.containerOf(element);
    conteneur.read(connexionProvider.notifier).surEtat(EtatConnexion.horsLigne, null);
    await tester.pump();
    expect(find.text(S.horsLigne), findsOneWidget);
    conteneur.read(connexionProvider.notifier).surEtat(EtatConnexion.pcInjoignable, null);
    await tester.pump();
    expect(find.text(S.pcInjoignable), findsOneWidget);
    await arreter(tester);
  });

  testWidgets('onboarding : compteur, bouton désactivé puis activé', (tester) async {
    final banc = await preparerBanc(onboardingFait: false);
    await lancer(tester, banc);
    expect(find.text(S.choisisArtistes), findsOneWidget);
    expect(find.text(S.choisis(0)), findsOneWidget);
    expect(find.text(S.choisisAuMoinsUn), findsOneWidget);
    await tester.tap(find.text('Drake'));
    await tester.pump();
    expect(find.text(S.continuerAvec(1)), findsOneWidget);
    await tester.tap(find.text(S.continuerAvec(1)));
    await tester.pump(const Duration(milliseconds: 500));
    expect(banc.cache.artistesPreferes().single.nom, 'Drake');
    expect(banc.cache.file().single.type, 'artistes.modifier');
    await arreter(tester);
  });

  for (final largeur in [360.0, 768.0, 1280.0]) {
    testWidgets('responsive à $largeur px : aucun débordement sur les quatre onglets', (tester) async {
      final banc = await preparerBanc();
      for (final terme in ['lowkey', 'break up', 'a very long expression here ok']) {
        final mot = (await banc.depot.creerMot(terme)).mot;
        await ajouterExtrait(banc, mot.id);
      }
      await lancer(tester, banc, taille: Size(largeur, 800));
      for (final onglet in [S.navMots, S.navAjouter, S.navReglages, S.navRevisions]) {
        await tester.tap(find.text(onglet).last);
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull, reason: onglet);
      }
      await arreter(tester);
    });
  }

  testWidgets('accessibilité : zones tactiles d\'au moins 48 dp sur la navigation', (tester) async {
    final banc = await preparerBanc();
    await lancer(tester, banc);
    final handle = tester.ensureSemantics();
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    handle.dispose();
    await arreter(tester);
  });

  testWidgets('saisie : Espace n\'est pas avalé par un raccourci de l\'écran (révisions du jour)', (
    tester,
  ) async {
    var raccourci = 0;
    final controleur = TextEditingController();
    addTearDown(controleur.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: construireTheme(Couleurs.clair, Brightness.light),
        home: Shortcuts(
          shortcuts: {const SingleActivator(LogicalKeyboardKey.space): VoidCallbackIntent(() => raccourci++)},
          child: Scaffold(
            body: ChampMot(controleur: controleur, aide: S.taReponse, multiligne: true, autofocus: true),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(raccourci, 0); // la touche va au champ, pas à « Révéler »
  });

  testWidgets('notifications : « Configurer » ouvre la fenêtre, intervalle au choix enregistré', (
    tester,
  ) async {
    final banc = await preparerBanc();
    await lancer(tester, banc);
    await tester.tap(find.text(S.navReglages).last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(S.resumeNotifications(120, '09:00', '21:00')), findsOneWidget);
    await tester.ensureVisible(find.text(S.configurer));
    await tester.tap(find.text(S.configurer));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(S.uneNotificationToutesLes), findsOneWidget);
    await tester.tap(find.text(S.duree(30)).last);
    await tester.pump();
    final plus = find.byWidgetPredicate((w) => w is BoutonIcone && w.libelle == S.plus);
    await tester.tap(plus);
    await tester.tap(plus);
    await tester.tap(plus);
    await tester.pump();
    expect(find.text('45 min'), findsOneWidget);
    await tester.ensureVisible(find.text(S.enregistrer));
    await tester.tap(find.text(S.enregistrer));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(banc.cache.reglages().intervalleNotificationsMin, 45);
    expect(find.text(S.resumeNotifications(45, '09:00', '21:00')), findsOneWidget);
    await arreter(tester);
  });

  testWidgets('révisions du jour : niveau des phrases choisi avant de commencer', (tester) async {
    final banc = await preparerBanc();
    final mot = (await banc.depot.creerMot('lowkey')).mot;
    await ajouterExtrait(banc, mot.id);
    await lancer(tester, banc);
    expect(find.text(S.commencer), findsOneWidget);
    expect(find.text(S.niveauPhrases), findsOneWidget);
    expect(find.text(S.niveauMoyen), findsOneWidget);
    await tester.tap(find.text(S.niveauFacile));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(banc.cache.reglages().niveauPhrases, 'facile');
    final actif = tester.widget<PastilleFiltre>(find.widgetWithText(PastilleFiltre, S.niveauFacile));
    expect(actif.actif, isTrue);
    await arreter(tester);
  });

  testWidgets('tout couper puis tout lancer : le propriétaire, dans les Réglages', (tester) async {
    var arret = false;
    final demandes = <bool>[];
    final banc = await preparerBanc(
      serveur: (r, c) {
        if (r.path.endsWith('/systeme') && r.method == 'PUT') {
          arret = c!['arret'] as bool;
          demandes.add(arret);
          return (202, {'pause': arret, 'depuis': null, 'arret': arret, 'proprietaire': true});
        }
        if (r.path.endsWith('/systeme')) {
          return (200, {'pause': arret, 'depuis': null, 'arret': arret, 'proprietaire': true});
        }
        return (200, {...santeOk(), 'pause': arret, 'arret': arret});
      },
    );
    await lancer(tester, banc);
    await tester.tap(find.text(S.navReglages).last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(S.sousTitreCouper), findsOneWidget);
    await tester.tap(find.text(S.toutCouper));
    await tester.pump(const Duration(milliseconds: 400));
    // Confirmation obligatoire : le bouton de la feuille porte le même libellé.
    expect(find.text(S.confirmerCouper), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.descendant(of: find.byType(PanneauBas), matching: find.text(S.toutCouper)));
    // Demande, attente de l'état (une interrogation toutes les 3 s), puis relecture.
    Future<void> attendreBascule() async {
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(seconds: 4));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
    }

    await attendreBascule();
    expect(demandes, [true]);
    expect(find.text(S.toutLancer), findsOneWidget);
    expect(find.text(S.texteCoupe), findsOneWidget);
    await tester.tap(find.text(S.toutLancer));
    await attendreBascule();
    expect(demandes, [true, false]);
    expect(find.text(S.toutCouper), findsOneWidget);
    await arreter(tester);
  });

  testWidgets('mode pause : ajout de mots bloqué, consultation possible', (tester) async {
    final banc = await preparerBanc(serveur: (r, c) => (200, {...santeOk(), 'pause': true}));
    await lancer(tester, banc);
    await tester.tap(find.text(S.navAjouter).last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(S.ajoutEnPause), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'lowkey');
    await tester.pump();
    expect(tester.widget<BoutonPrincipal>(find.widgetWithText(BoutonPrincipal, S.ajouter)).onPressed, isNull);
    await arreter(tester);
  });

  testWidgets('réglages : niveau des phrases au choix, envoyé au PC', (tester) async {
    final banc = await preparerBanc();
    await lancer(tester, banc);
    await tester.tap(find.text(S.navReglages).last);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(S.niveauPhrases), findsOneWidget);
    await tester.ensureVisible(find.text(S.niveauFacile));
    await tester.tap(find.text(S.niveauFacile));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(banc.cache.reglages().niveauPhrases, 'facile');
    final envoi = banc.cache.file().where((o) => o.type == 'reglage.modifier').last;
    expect(envoi.donnees['niveau_phrases'], 'facile');
    await arreter(tester);
  });

  testWidgets('révisions (PWA) : une réponse non reçue par le PC est renvoyée, comptée une fois', (
    tester,
  ) async {
    final opIds = <String>[];
    final serveur = FauxServeur((r, c) {
      if (r.path.endsWith('/reponse')) {
        opIds.add(c!['op_id'] as String);
        return (
          200,
          {
            'statut': 'applique',
            'prochaine_date': '2026-10-20',
            'intervalle_jours': 1,
            'facilite': 2.5,
            'repetitions': 1,
            'niveau': 'en_cours',
          },
        );
      }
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
    final conteneur = ProviderContainer(overrides: [environnementProvider.overrideWithValue(env)]);
    addTearDown(conteneur.dispose);
    final session = conteneur.read(sessionRevisionProvider.notifier);
    Future<void> attendre() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
    }

    final carte = RevisionDue(
      id: 'r1',
      motId: 'm1',
      mode: 'rappel',
      datePrevue: DateTime(2026, 10, 14),
      terme: 'vibe',
    );
    await session.demarrer([carte]);
    session
      ..reveler()
      ..repondre(Notes.savais);
    serveur.coupe = true; // PC injoignable au moment de l'envoi
    session.envoyerMaintenant(); // page masquée : envoi sans attendre les 5 s
    await attendre();
    expect(conteneur.read(sessionRevisionProvider).nonEnvoyees, 1);
    serveur.coupe = false;
    await tester.pump(delaiNouvelEnvoi);
    await attendre();
    expect(conteneur.read(sessionRevisionProvider).nonEnvoyees, 0);
    expect(opIds, hasLength(1));
    final essais = serveur.requetes.where((r) => r.path.endsWith('/reponse')).toList();
    expect(essais, hasLength(2)); // un échec, un succès
    expect(essais.map((r) => (r.data as Map)['op_id']).toSet(), hasLength(1)); // même identifiant
  });

  test('réglages par défaut', () => expect(const Reglages().motsParSession, 20));
}
