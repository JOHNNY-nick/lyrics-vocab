// Implémentation web : rechargement de la PWA après une mise à jour (PWA-07), notifications
// web (Web Push), synthèse et reconnaissance vocales du navigateur.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'etat_push.dart';

void rechargerPage() => web.window.location.reload();

String originePage() => web.window.location.origin;

/// Code d'invitation et abonnement aux notifications transmis par la page de lancement
/// iPhone (#code=…&abo=…), puis retirés de l'adresse. Le fragment n'est jamais envoyé au
/// serveur, donc jamais journalisé.
({String? code, String? abonnement}) prendreParametresAdresse() {
  final fragment = web.window.location.hash;
  if (!fragment.startsWith('#code=')) return (code: null, abonnement: null);
  final valeurs = Uri.splitQueryString(fragment.substring(1));
  final code = valeurs['code'];
  String? abonnement;
  try {
    final brut = valeurs['abo'];
    if (brut != null && brut.length < 4000) {
      abonnement = utf8.decode(base64Url.decode(base64Url.normalize(brut)));
    }
  } on FormatException {
    abonnement = null;
  }
  final lieu = web.window.location;
  web.window.history.replaceState(null, '', '${lieu.pathname}${lieu.search}');
  try {
    web.window.localStorage.setItem(_clePageLancement, '1'); // ouverte par la page de lancement
  } catch (_) {}
  return (
    code: code != null && RegExp(r'^[A-Za-z0-9-]{1,20}$').hasMatch(code) ? code.toUpperCase() : null,
    abonnement: abonnement,
  );
}

const _clePageLancement = 'lyrics-vocab-par-lancement';

/// Vrai si la page a été ouverte par la page de lancement (iPhone : c'est elle, l'application
/// installée) ou par le tunnel Cloudflare : les notifications passent alors par la page de
/// lancement, à adresse fixe.
bool pageParTunnel() {
  if (web.window.location.hostname.endsWith('.trycloudflare.com')) return true;
  try {
    return web.window.localStorage.getItem(_clePageLancement) == '1';
  } catch (_) {
    return false;
  }
}

/// Ouvre la page de lancement, qui propose d'activer les notifications sur cet appareil.
void ouvrirPageLancement(String adresse) => web.window.location.href = '$adresse#notifications';

// --- Notifications web (Web Push) ------------------------------------------------------------

/// Service worker des notifications, dans son propre dossier : il ne remplace pas celui de
/// Flutter, enregistré à la racine.
const _portee = 'notifications/';

bool _pushPossible() =>
    web.window.isSecureContext &&
    web.window.navigator.hasProperty('serviceWorker'.toJS).toDart &&
    web.window.hasProperty('PushManager'.toJS).toDart &&
    web.window.hasProperty('Notification'.toJS).toDart;

Future<web.PushSubscription?> _abonnementActuel() async {
  final inscription = await web.window.navigator.serviceWorker.getRegistration(_portee).toDart;
  if (inscription == null) return null;
  return inscription.pushManager.getSubscription().toDart;
}

String _json(JSObject objet) =>
    (globalContext['JSON'] as JSObject).callMethod<JSString>('stringify'.toJS, objet).toDart;

Future<EtatPush> etatPushNavigateur() async {
  if (!_pushPossible()) return EtatPush.indisponible;
  if (web.Notification.permission == 'denied') return EtatPush.refuse;
  try {
    return await _abonnementActuel() == null ? EtatPush.inactif : EtatPush.actif;
  } catch (_) {
    return EtatPush.indisponible;
  }
}

/// Abonnement de ce navigateur (JSON de PushSubscription), ou null.
Future<String?> abonnementPushNavigateur() async {
  if (!_pushPossible()) return null;
  try {
    final abonnement = await _abonnementActuel();
    return abonnement == null ? null : _json(abonnement.toJSON());
  } catch (_) {
    return null;
  }
}

/// Demande l'autorisation puis abonne ce navigateur ; renvoie l'abonnement (JSON) ou null.
/// À appeler directement dans le geste de l'utilisateur : Safari refuse la demande
/// d'autorisation après une attente.
Future<String?> abonnerPushNavigateur(String clePublique) async {
  if (!_pushPossible()) return null;
  final demande = web.Notification.requestPermission(); // avant toute attente
  if ((await demande.toDart).toDart != 'granted') return null;
  final inscription = await web.window.navigator.serviceWorker
      .register('${_portee}sw.js'.toJS, web.RegistrationOptions(scope: _portee))
      .toDart;
  for (var i = 0; inscription.active == null && i < 50; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  if (inscription.active == null) return null;
  final cle = Uint8List.fromList(base64Url.decode(base64Url.normalize(clePublique)));
  final abonnement = await inscription.pushManager
      .subscribe(web.PushSubscriptionOptionsInit(userVisibleOnly: true, applicationServerKey: cle.toJS))
      .toDart;
  return _json(abonnement.toJSON());
}

/// Désabonne ce navigateur ; renvoie l'adresse de l'abonnement retiré, ou null.
Future<String?> desabonnerPushNavigateur() async {
  final abonnement = await _abonnementActuel();
  if (abonnement == null) return null;
  final endpoint = abonnement.endpoint;
  await abonnement.unsubscribe().toDart;
  return endpoint;
}

/// Ouvre un lien dans un nouvel onglet, directement dans le geste de l'utilisateur.
Future<bool> ouvrirLien(String url) async {
  web.window.open(url, '_blank');
  return true;
}

/// Prononce [texte] avec la meilleure voix anglaise du navigateur ; faux s'il n'en a aucune
/// (une voix française lirait le mot avec un accent français, voir DECISIONS.md).
Future<bool> prononcerNavigateur(String texte, {required double vitesse}) async {
  final synthese = web.window.speechSynthesis;
  final voix = await _voixAnglaise(synthese);
  if (voix == null) return false;
  if (synthese.speaking || synthese.pending) {
    synthese.cancel();
    // Chrome ignore parfois une lecture demandée juste après « cancel ».
    await Future<void>.delayed(const Duration(milliseconds: 80));
  }
  synthese.speak(
    web.SpeechSynthesisUtterance(texte)
      ..voice = voix
      ..lang = voix.lang
      ..rate = vitesse,
  );
  return true;
}

/// Voix anglaise préférée : naturelle (Edge), Google, puis toute voix en-US, en-GB, en-*.
/// La liste des voix arrive après le chargement de la page : on l'attend au besoin.
Future<web.SpeechSynthesisVoice?> _voixAnglaise(web.SpeechSynthesis synthese) async {
  var voix = synthese.getVoices().toDart;
  for (var i = 0; voix.isEmpty && i < 15; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    voix = synthese.getVoices().toDart;
  }
  int note(web.SpeechSynthesisVoice v) {
    final nom = v.name.toLowerCase();
    final langue = v.lang.toLowerCase().replaceAll('_', '-');
    return (nom.contains('natural') ? 8 : 0) +
        (nom.contains('google') ? 4 : 0) +
        (langue == 'en-us' ? 2 : (langue == 'en-gb' ? 1 : 0));
  }

  final anglaises = voix.where((v) => v.lang.toLowerCase().startsWith('en')).toList()
    ..sort((a, b) => note(b) - note(a));
  return anglaises.isEmpty ? null : anglaises.first;
}

/// Reconnaissance vocale de Chrome/Edge (préfixe webkit, appelée directement : l'extension du
/// paquet speech_to_text échoue en compilation release).
@JS('webkitSpeechRecognition')
extension type _Reconnaissance._(JSObject _) implements JSObject {
  external factory _Reconnaissance();
  external set lang(String valeur);
  external set continuous(bool valeur);
  external set interimResults(bool valeur);
  external set maxAlternatives(int valeur);
  external set onresult(JSFunction rappel);
  external set onerror(JSFunction rappel);
  external set onend(JSFunction rappel);
  external void start();
  external void stop();
}

const _silenceFinDictee = Duration(milliseconds: 2500);
const _attenteParoleMax = Duration(seconds: 8);
const _dicteeMax = Duration(seconds: 30);

/// Dicte en [langue] jusqu'à 2,5 s de silence (8 s sans parole, 30 s au plus) ; [surTexte]
/// reçoit tout le texte reconnu, [surFin] est appelé à l'arrêt. Parmi les transcriptions
/// possibles, celle qui contient [motAttendu] est préférée (mot souvent mal reconnu avec un
/// accent). Retourne la fonction d'arrêt, ou null si la reconnaissance est absente.
void Function()? dicterNavigateur({
  required String langue,
  String? motAttendu,
  required void Function(String texte, bool fin) surTexte,
  required void Function() surFin,
}) {
  if (!web.window.hasProperty('webkitSpeechRecognition'.toJS).toDart) return null;
  final reconnaissance = _Reconnaissance()
    ..lang = langue
    ..continuous =
        true // pas d'arrêt à la première pause : le silence est mesuré ici
    ..interimResults = true
    ..maxAlternatives = 5;
  Timer? silence;
  void arreter() {
    silence?.cancel();
    reconnaissance.stop();
  }

  silence = Timer(_attenteParoleMax, arreter);
  final maximum = Timer(_dicteeMax, arreter);
  final cible = motAttendu?.toLowerCase();

  String choisir(web.SpeechRecognitionResult resultat) {
    if (cible != null) {
      for (var j = 0; j < resultat.length; j++) {
        final t = resultat.item(j).transcript;
        if (t.toLowerCase().contains(cible)) return t;
      }
    }
    return resultat.item(0).transcript;
  }

  reconnaissance.onresult = ((web.SpeechRecognitionEvent evenement) {
    final resultats = evenement.results;
    final morceaux = <String>[];
    var fin = true;
    for (var i = 0; i < resultats.length; i++) {
      final resultat = resultats.item(i);
      morceaux.add(choisir(resultat).trim());
      fin = fin && resultat.isFinal;
    }
    surTexte(morceaux.where((m) => m.isNotEmpty).join(' '), fin);
    silence?.cancel();
    silence = Timer(_silenceFinDictee, arreter);
  }).toJS;
  reconnaissance.onerror = ((JSObject _) {}).toJS; // « onend » suit toujours une erreur
  reconnaissance.onend = ((JSObject _) {
    silence?.cancel();
    maximum.cancel();
    surFin();
  }).toJS;
  reconnaissance.start();
  return arreter;
}
