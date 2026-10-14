// Rappels locaux Android (partie J, 40.4) ; version neutre sur le web (NOT-10).
import 'dart:async';

import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../models/divers.dart';
import '../models/mot.dart';
import 'calendrier.dart';
import 'local_cache.dart';

const joursPlanifies = 3;
// Assez pour 3 jours toutes les 15 min (Android accepte 500 alarmes par application).
const notificationsMax = 300;
const canalId = 'mots';
const idEssai = 100000; // hors des identifiants programmés (1 à notificationsMax)
const iconeNotification = 'ic_notification'; // res/drawable/ic_notification.xml
const couleurNotification = Color(0xFF6C4DFF);
const canalNom = 'Un mot de ta bibliothèque';
const longueurTexteMax = 180;
const multiplicateurTirage = 2654435761;

/// Une notification à programmer : un mot, son explication, sa fiche au toucher.
class RappelPlanifie {
  const RappelPlanifie({required this.quand, required this.titre, required this.corps, required this.motId});
  final DateTime quand; // heure murale locale
  final String titre;
  final String corps;
  final String motId;
}

/// Créneaux d'un jour : début de la plage + k × intervalle ; une fin avant le début va
/// jusqu'à minuit (même règle que backend/app/services/notifications_mots.py).
List<DateTime> creneauxDuJour(DateTime jour, String debut, String fin, int intervalle) {
  if (intervalle <= 0) return const [];
  final (hd, md) = lireHeure(debut);
  final (hf, mf) = lireHeure(fin);
  final depart = DateTime(jour.year, jour.month, jour.day, hd, md);
  var limite = DateTime(jour.year, jour.month, jour.day, hf, mf);
  if (!limite.isAfter(depart)) limite = DateTime(jour.year, jour.month, jour.day + 1);
  return [for (var t = depart; t.isBefore(limite); t = t.add(Duration(minutes: intervalle))) t];
}

/// Minutes depuis le 1er janvier 2000 en heure locale (identique au PC).
int cleCreneau(DateTime t) =>
    DateTime.utc(t.year, t.month, t.day).difference(DateTime.utc(2000)).inDays * 1440 +
    t.hour * 60 +
    t.minute;

/// (c × multiplicateurTirage) mod 2³² en deux moitiés de 16 bits : sur le web, les entiers
/// sont des nombres à virgule et le produit direct dépasserait 2⁵³ (identique au PC).
int melange(int c) {
  const haut = multiplicateurTirage ~/ 0x10000, bas = multiplicateurTirage % 0x10000;
  return (((c * haut) % 0x10000) * 0x10000 + c * bas) % 0x100000000;
}

/// Mot du créneau, jamais le même que celui du créneau précédent (identique au PC). L'indice
/// vient des bits de poids fort : les bits faibles suivent la parité de la clé, et l'ancien
/// tirage ne sortait qu'une partie des mots.
int indiceMot(int cle, int intervalle, int nombre) {
  if (nombre <= 1) return 0;
  int brut(int c) => (melange(c) * nombre) ~/ 0x100000000;
  final i = brut(cle);
  return i == brut(cle - intervalle) ? (i + 1) % nombre : i;
}

/// Notifications des 3 prochains jours (300 au plus) : un mot traduit tiré au hasard à chaque
/// créneau, avec son explication ; le toucher ouvre sa fiche.
List<RappelPlanifie> planifierRappels({
  required DateTime maintenantLocal,
  required Reglages reglages,
  required List<Mot> mots,
}) {
  final intervalle = reglages.intervalleNotificationsMin;
  final candidats = mots.where((m) => m.deletedAt == null && m.traductionFr != null).toList()
    ..sort((a, b) => a.id.compareTo(b.id));
  if (intervalle <= 0 || candidats.isEmpty) return const [];
  final rappels = <RappelPlanifie>[];
  for (var j = 0; j < joursPlanifies && rappels.length < notificationsMax; j++) {
    final jour = DateTime(maintenantLocal.year, maintenantLocal.month, maintenantLocal.day + j);
    for (final quand in creneauxDuJour(
      jour,
      reglages.notificationsDebut,
      reglages.notificationsFin,
      intervalle,
    )) {
      if (!quand.isAfter(maintenantLocal) || rappels.length >= notificationsMax) continue;
      rappels.add(rappelDuMot(candidats[indiceMot(cleCreneau(quand), intervalle, candidats.length)], quand));
    }
  }
  return rappels;
}

/// Notification d'un mot : « terme — traduction » et son explication raccourcie.
RappelPlanifie rappelDuMot(Mot mot, DateTime quand) {
  var corps = (mot.explicationIA ? mot.explication! : '').replaceAll('\n', ' ');
  if (corps.length > longueurTexteMax) corps = '${corps.substring(0, longueurTexteMax - 1).trimRight()}…';
  return RappelPlanifie(
    quand: quand,
    titre: mot.traductionFr == null ? mot.terme : '${mot.terme} — ${mot.traductionFr}',
    corps: corps,
    motId: mot.id,
  );
}

abstract class ServiceNotifications {
  Future<void> initialiser();
  Future<bool> permissionAccordee();
  Future<bool> demanderPermission();
  Future<void> reprogrammer(LocalCache cache, {bool inclureAujourdhui = true});

  /// Notification d'essai tout de suite (un mot au hasard) ; faux s'il n'y a aucun mot traduit
  /// ou pas d'autorisation.
  Future<bool> essai(LocalCache cache);

  /// Charges des notifications touchées (« revisions » ou « mot:ID », NOT-05, NOT-12).
  Stream<String> get appuis;
  Future<String?> chargeAuLancement();
}

class NotificationsNeutres implements ServiceNotifications {
  NotificationsNeutres({this.chargeInitiale});

  /// PWA ouverte depuis une notification Windows : « mot:ID » lu dans l'adresse.
  final String? chargeInitiale;
  final _appuis = StreamController<String>.broadcast();
  @override
  Future<void> initialiser() async {}
  @override
  Future<bool> permissionAccordee() async => false;
  @override
  Future<bool> demanderPermission() async => false;
  @override
  Future<void> reprogrammer(LocalCache cache, {bool inclureAujourdhui = true}) async {}
  @override
  Future<bool> essai(LocalCache cache) async => false;
  @override
  Stream<String> get appuis => _appuis.stream;
  @override
  Future<String?> chargeAuLancement() async => chargeInitiale;
}

class NotificationsAndroid implements ServiceNotifications {
  NotificationsAndroid(this.nomFuseau);
  final String nomFuseau;
  final _plugin = FlutterLocalNotificationsPlugin();
  final _appuis = StreamController<String>.broadcast();

  /// Dernier programme envoyé à Android : inutile de tout reprogrammer s'il n'a pas changé
  /// (la reprogrammation suit chaque synchronisation et chaque passage en arrière-plan).
  String? _programme;

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  @override
  Future<void> initialiser() async {
    tzdata.initializeTimeZones();
    try {
      tz.setLocalLocation(tz.getLocation(nomFuseau));
    } catch (_) {
      tz.setLocalLocation(tz.UTC);
    }
    await _plugin.initialize(
      const InitializationSettings(android: AndroidInitializationSettings(iconeNotification)),
      onDidReceiveNotificationResponse: (reponse) {
        if (reponse.payload != null) _appuis.add(reponse.payload!);
      },
    );
  }

  @override
  Future<bool> permissionAccordee() async => await _android?.areNotificationsEnabled() ?? false;

  @override
  Future<bool> demanderPermission() async => await _android?.requestNotificationsPermission() ?? false;

  @override
  Future<String?> chargeAuLancement() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp ?? false) return details!.notificationResponse?.payload;
    return null;
  }

  @override
  Future<void> reprogrammer(LocalCache cache, {bool inclureAujourdhui = true}) async {
    if (!await permissionAccordee()) {
      await _plugin.cancelAll();
      _programme = null;
      return;
    }
    final rappels = planifierRappels(
      maintenantLocal: DateTime.now(),
      reglages: cache.reglages(),
      mots: cache.tousMots(),
    );
    final programme = rappels.map((r) => '${r.quand}|${r.motId}|${r.titre}|${r.corps}').join('\n');
    if (programme == _programme) return;
    await _plugin.cancelAll();
    _programme = programme;

    for (var i = 0; i < rappels.length; i++) {
      final r = rappels[i];
      final quand = tz.TZDateTime(
        tz.local,
        r.quand.year,
        r.quand.month,
        r.quand.day,
        r.quand.hour,
        r.quand.minute,
      );
      final details = _details(r);
      try {
        await _plugin.zonedSchedule(
          i + 1,
          r.titre,
          r.corps,
          quand,
          details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: 'mot:${r.motId}',
        );
      } catch (e) {
        debugPrint('Rappel non programmé : $e');
      }
    }
  }

  NotificationDetails _details(RappelPlanifie r) => NotificationDetails(
    android: AndroidNotificationDetails(
      canalId,
      canalNom,
      channelDescription: 'Un mot de ta bibliothèque et son explication',
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      styleInformation: BigTextStyleInformation(r.corps, contentTitle: r.titre),
      icon: iconeNotification,
      color: couleurNotification, // violet du logo, appliqué à la petite icône
    ),
  );

  @override
  Future<bool> essai(LocalCache cache) async {
    if (!await permissionAccordee()) return false;
    final mots = cache.tousMots().where((m) => m.deletedAt == null && m.traductionFr != null).toList();
    if (mots.isEmpty) return false;
    final maintenant = DateTime.now();
    final rappel = rappelDuMot(mots[maintenant.millisecondsSinceEpoch % mots.length], maintenant);
    await _plugin.show(idEssai, rappel.titre, rappel.corps, _details(rappel), payload: 'mot:${rappel.motId}');
    return true;
  }

  @override
  Stream<String> get appuis => _appuis.stream;
}
