// SM-2, normalisation, jour local, masquage, rappels : mêmes cas que le backend (REV-T01, ALG-01).
import 'package:flutter_test/flutter_test.dart';
import 'package:lyrics_vocab/models/divers.dart';
import 'package:lyrics_vocab/models/mot.dart';
import 'package:lyrics_vocab/services/api_client.dart';
import 'package:lyrics_vocab/services/calendrier.dart';
import 'package:lyrics_vocab/services/dictee_service.dart';
import 'package:lyrics_vocab/services/extraction.dart';
import 'package:lyrics_vocab/services/normalisation.dart';
import 'package:lyrics_vocab/services/notifications_service.dart';
import 'package:lyrics_vocab/services/sm2.dart';
import 'package:lyrics_vocab/services/sync_service.dart';

void main() {
  group('SM-2 (F.4)', () {
    const cas = [
      ([0, 2.5, 0], 4, [1, 2.5, 1]),
      ([1, 2.5, 1], 4, [2, 2.5, 3]),
      ([2, 2.5, 3], 4, [3, 2.5, 8]),
      ([3, 2.5, 8], 5, [4, 2.6, 20]),
      ([3, 2.5, 8], 3, [4, 2.36, 20]),
      ([3, 2.5, 8], 1, [0, 2.5, 1]),
      ([2, 1.3, 3], 3, [3, 1.3, 4]),
      ([0, 2.5, 0], 0, [0, 2.5, 1]),
    ];
    for (var i = 0; i < cas.length; i++) {
      final (depart, q, attendu) = cas[i];
      test('sm2_cas_${i + 1}', () {
        final r = appliquerSm2(
          EtatRevision(
            repetitions: depart[0].toInt(),
            facilite: depart[1].toDouble(),
            intervalleJours: depart[2].toInt(),
          ),
          q,
        );
        expect([r.repetitions, r.facilite, r.intervalleJours], attendu);
      });
    }
    test('sm2_plafond', () {
      expect(
        appliquerSm2(
          const EtatRevision(repetitions: 5, facilite: 2.5, intervalleJours: 200),
          4,
        ).intervalleJours,
        365,
      );
    });
    test('sm2_facilite_minimale', () {
      expect(
        appliquerSm2(const EtatRevision(repetitions: 3, facilite: 1.3, intervalleJours: 10), 3).facilite,
        1.3,
      );
    });
    test('niveaux', () {
      expect(niveauDepuisEtat(const EtatRevision(repetitions: 4, intervalleJours: 22), 4), 'acquis');
      expect(niveauDepuisEtat(const EtatRevision(intervalleJours: 1), 1, niveauActuel: 'acquis'), 'en_cours');
      expect(niveauDepuisEtat(const EtatRevision(intervalleJours: 1), 1), 'nouveau');
    });
  });

  group('Normalisation (B.5, ALG-01)', () {
    const exemples = {
      'Lowkey': 'lowkey',
      'Ain’t': "ain't",
      '"break up"': 'break up',
      'Well-known!': 'well-known',
      'GONNA': 'gonna',
      "Rock 'n' Roll": "rock 'n' roll",
      'Y’all': "y'all",
      '(Ride or die)': 'ride or die',
      'Ça va': 'ça va',
      'Ça va': 'ça va',
    };
    exemples.forEach((saisie, attendu) {
      test(saisie, () => expect(normaliser(saisie), attendu));
    });
    for (final refus in ['!!!', 'a' * 101, 'a b c d e f g', '2024', '   ']) {
      test('refus « $refus »', () {
        expect(validerTerme(refus, messageVide: 'v', messageTropLong: 'l').valide, isFalse);
      });
    }
    test('accepte', () {
      expect(validerTerme('  Break   UP ', messageVide: 'v', messageTropLong: 'l').normalise, 'break up');
    });
    test('recherche sans accents', () => expect(formeComparable('CAFÉ'), 'cafe'));
  });

  group('Jour local (20.6)', () {
    test('jour_local_nuit', () {
      expect(jourLocalDepuisHeureLocale(DateTime(2026, 10, 13, 1, 30), '04:00'), DateTime.utc(2026, 10, 12));
    });
    test('jour_local_ete', () {
      expect(jourLocalDepuisHeureLocale(DateTime(2026, 10, 25, 20, 0), '04:00'), DateTime.utc(2026, 10, 25));
      expect(datePrevue(DateTime.utc(2026, 10, 24), 1), DateTime.utc(2026, 10, 25));
      expect(datePrevue(DateTime.utc(2026, 12, 31), 1), DateTime.utc(2027, 1, 1));
    });
    test('formats', () {
      expect(formatDate(DateTime.utc(2026, 1, 5)), '2026-01-05');
      expect(lireDate('2026-10-12'), DateTime.utc(2026, 10, 12));
    });
  });

  group('Extraits', () {
    test('masquer', () => expect(masquerMot('I lowkey miss you', 2, 8), 'I ______ miss you'));
    test('points de code et UTF-16', () {
      const texte = '😀 lowkey';
      expect(bornesSurbrillance(texte, 2, 8), (3, 9));
      expect(masquerMot(texte, 2, 8), '😀 ______');
    });
  });

  group('Divers', () {
    test('versions', () {
      expect(comparerVersions('1.0.0', '1.0.1'), lessThan(0));
      expect(comparerVersions('1.2.0', '1.10.0'), lessThan(0));
      expect(comparerVersions('2.0.0+3', '2.0.0'), 0);
    });
    test('attente progressive plafonnée à 60 s ± 20 %', () {
      for (var i = 0; i < 12; i++) {
        final ms = attenteProgressive(i).inMilliseconds;
        final base = [1, 2, 4, 8, 16, 32, 60][i.clamp(0, 6)] * 1000;
        expect(ms, inInclusiveRange(base * 0.8, base * 1.2));
      }
    });
    test('initiales', () {
      expect(const Artiste(nom: 'Taylor Swift').initiales, 'TS');
      expect(const Artiste(nom: 'Adele').initiales, 'A');
    });
  });

  test('adresses publiques (code demandé) : tunnel et Tailscale Funnel, pas Tailscale', () {
    expect(adressePublique(Uri.parse('https://abc-def.trycloudflare.com/api')), isTrue);
    expect(adressePublique(Uri.parse('https://desktop-jd3qf3s.tail971f32.ts.net:8443/api')), isTrue);
    expect(adressePublique(Uri.parse('https://desktop-jd3qf3s.tail971f32.ts.net/api')), isFalse);
    expect(adressePublique(Uri.parse('http://127.0.0.1:8000/api')), isFalse);
  });

  test('dictée : chaque erreur Android a son message (plus « rien entendu » pour tout)', () {
    expect(causeDictee(null), CauseDictee.rien);
    expect(causeDictee('error_no_match'), CauseDictee.rien);
    expect(causeDictee('error_permission'), CauseDictee.micro);
    expect(causeDictee('error_network'), CauseDictee.reseau);
    expect(causeDictee('error_language_unavailable'), CauseDictee.langue);
    expect(causeDictee('error_busy'), CauseDictee.occupe);
    expect(causeDictee('error_inconnue'), CauseDictee.service);
    expect(erreursPassageres, contains('error_client'));
  });

  group("Notifications d'un mot au hasard", () {
    Mot mot(String id, String terme, {String? explication}) => Mot(
      id: id,
      terme: terme,
      termeNormalise: terme,
      traductionFr: 'traduction de $terme',
      explication: explication,
      sourceExplication: explication == null ? null : 'ia',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final mots = [for (var i = 0; i < 9; i++) mot('id-$i', 'mot$i', explication: 'Explication du mot $i.')];

    test('créneaux sur une grille fixe dans la plage horaire', () {
      final jour = DateTime(2026, 10, 13);
      expect(creneauxDuJour(jour, '09:00', '21:00', 120).map((t) => t.hour), [9, 11, 13, 15, 17, 19]);
      expect(creneauxDuJour(jour, '22:00', '01:00', 60).map((t) => t.hour), [22, 23]);
      expect(creneauxDuJour(jour, '09:00', '21:00', 0), isEmpty);
    });

    test('même tirage que le PC (notifications_mots.py)', () {
      expect(cleCreneau(DateTime(2026, 10, 13, 9)), 14086620);
      expect(indiceMot(14086620, 120, 9), 8);
      // Calcul exact en 32 bits, sans dépasser 2^53 (entiers du web).
      for (final c in [0, 1, 14086620, 16777215, 99999989]) {
        expect(
          melange(c),
          ((BigInt.from(c) * BigInt.from(multiplicateurTirage)) % BigInt.from(0x100000000)).toInt(),
        );
      }
      expect(indiceMot(123, 60, 1), 0);
    });

    test('mot, explication et fiche au toucher', () {
      final rappels = planifierRappels(
        maintenantLocal: DateTime(2026, 10, 13, 10, 30),
        reglages: const Reglages(),
        mots: mots,
      );
      expect(rappels.first.quand, DateTime(2026, 10, 13, 11));
      expect(rappels.length, 5 + 6 + 6); // 11 h à 19 h aujourd'hui, puis deux jours entiers
      final premier = rappels.first;
      final attendu = mots[indiceMot(cleCreneau(premier.quand), 120, 9)];
      expect(premier.motId, attendu.id);
      expect(premier.titre, '${attendu.terme} — traduction de ${attendu.terme}');
      expect(premier.corps, startsWith('Explication du mot'));
    });

    test('désactivées, ou aucun mot traduit', () {
      expect(
        planifierRappels(
          maintenantLocal: DateTime(2026, 10, 13, 10),
          reglages: const Reglages(intervalleNotificationsMin: 0),
          mots: mots,
        ),
        isEmpty,
      );
      expect(
        planifierRappels(
          maintenantLocal: DateTime(2026, 10, 13, 10),
          reglages: const Reglages(),
          mots: const [],
        ),
        isEmpty,
      );
    });

    test('toutes les 15 min, toute la journée : 3 jours programmés', () {
      final rappels = planifierRappels(
        maintenantLocal: DateTime(2026, 10, 13, 0, 0),
        reglages: const Reglages(
          intervalleNotificationsMin: 15,
          notificationsDebut: '00:00',
          notificationsFin: '00:00',
        ),
        mots: mots,
      );
      expect(rappels.length, 4 * 24 * 3 - 1); // minuit pile est déjà passé
      expect(rappels.length, lessThanOrEqualTo(notificationsMax));
    });

    test('intervalle libre : 45 min', () {
      final rappels = planifierRappels(
        maintenantLocal: DateTime(2026, 10, 13, 8),
        reglages: const Reglages(intervalleNotificationsMin: 45),
        mots: mots,
      );
      expect(rappels.take(3).map((r) => r.quand), [
        DateTime(2026, 10, 13, 9),
        DateTime(2026, 10, 13, 9, 45),
        DateTime(2026, 10, 13, 10, 30),
      ]);
    });

    test('tous les mots finissent par sortir (ancien tirage : la moitié au plus)', () {
      for (final nombre in [2, 8, 10, 12]) {
        for (final intervalle in [15, 30, 60, 120]) {
          final tires = <int>{};
          for (var j = 0; j < 30; j++) {
            for (final t in creneauxDuJour(DateTime(2026, 10, 1 + j), '09:00', '21:00', intervalle)) {
              tires.add(indiceMot(cleCreneau(t), intervalle, nombre));
            }
          }
          expect(tires.length, nombre, reason: '$nombre mots, toutes les $intervalle min');
        }
      }
    });

    test('réglages : niveau des phrases lu et écrit, moyen par défaut', () {
      expect(const Reglages().niveauPhrases, 'moyen');
      expect(Reglages.fromJson(const {}).niveauPhrases, 'moyen'); // serveur d'avant
      final facile = Reglages.fromJson(const {'niveau_phrases': 'facile'});
      expect(facile.niveauPhrases, 'facile');
      expect(facile.toJson()['niveau_phrases'], 'facile');
      expect(facile.copyWith(niveauPhrases: 'difficile').difference(facile), {'niveau_phrases': 'difficile'});
    });

    test('réglages : intervalle et plage lus et écrits', () {
      final r = Reglages.fromJson({
        'intervalle_notifications_min': 30,
        'notifications_debut': '08:30:00',
        'notifications_fin': '22:00:00',
      });
      expect(
        (r.intervalleNotificationsMin, r.notificationsDebut, r.notificationsFin),
        (30, '08:30', '22:00'),
      );
      expect(r.toJson()['intervalle_notifications_min'], 30);
      expect(r.copyWith(intervalleNotificationsMin: 60).difference(r), {'intervalle_notifications_min': 60});
    });
  });
}
