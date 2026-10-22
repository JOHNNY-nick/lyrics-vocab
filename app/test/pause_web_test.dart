// Reproduction : bouton « Mode pause » dans les Réglages de la version web (PC).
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

import 'outils.dart';

void main() {
  setUpAll(() => initializeDateFormatting('fr_FR'));

  testWidgets('version web : bouton « Mettre en pause » en haut des Réglages', (tester) async {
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
    final bouton = find.text(S.mettreEnPause);
    expect(bouton, findsOneWidget);
    expect(tester.getRect(bouton).bottom, lessThan(900));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
