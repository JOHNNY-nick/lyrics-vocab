// Réponse dictée à voix haute dans les exercices : reconnaissance vocale de l'appareil
// (Web Speech API dans Chrome/Edge, service de reconnaissance d'Android sur le téléphone),
// en anglais. Le texte reconnu remplit le champ de réponse, puis la réponse est vérifiée.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'plateforme.dart';

const langueDictee = 'en-US';
const dureeEcouteMax = Duration(seconds: 30);
const silenceFin = Duration(milliseconds: 2500);

/// Android : erreurs passagères au démarrage d'une écoute (le service de reconnaissance n'a
/// pas encore libéré la précédente, fréquent sur Samsung) ; une seconde tentative suffit.
const erreursPassageres = {'error_client', 'error_busy', 'error_recognizer_busy'};
const delaiNouvelEssai = Duration(milliseconds: 400);

/// Pourquoi la dictée n'a rien donné (message adapté à l'utilisateur).
enum CauseDictee { rien, micro, reseau, langue, occupe, service }

CauseDictee causeDictee(String? erreur) => switch (erreur) {
  null || 'error_no_match' || 'error_speech_timeout' => CauseDictee.rien,
  'error_permission' || 'error_audio_error' => CauseDictee.micro,
  'error_network' ||
  'error_network_timeout' ||
  'error_server' ||
  'error_server_disconnected' ||
  'error_too_many_requests' => CauseDictee.reseau,
  'error_language_not_supported' || 'error_language_unavailable' => CauseDictee.langue,
  'error_busy' || 'error_client' || 'error_recognizer_busy' => CauseDictee.occupe,
  _ => CauseDictee.service,
};

/// Texte reconnu ; [fin] vaut vrai pour le résultat définitif.
typedef SurTexteDicte = void Function(String texte, bool fin);

abstract class ServiceDictee {
  /// Prépare la reconnaissance (demande l'accès au micro) ; faux si indisponible ou refusé.
  Future<bool> preparer();

  /// Écoute jusqu'à un silence de 3 s ou 30 s au plus ; [surFin] est appelé quand l'écoute
  /// s'arrête, même sans texte reconnu.
  /// [motAttendu] : parmi les transcriptions possibles, celle qui contient ce mot est préférée.
  Future<void> ecouter({
    required SurTexteDicte surTexte,
    required void Function() surFin,
    String? motAttendu,
  });
  Future<void> arreter();

  /// Cause du dernier échec (préparation ou écoute sans texte).
  CauseDictee get derniereCause;
}

class DicteeAppareil implements ServiceDictee {
  final SpeechToText _reconnaissance = SpeechToText();
  bool? _pret;
  void Function()? _surFin;
  String? _erreur;
  CauseDictee _cause = CauseDictee.rien;

  /// Langue de reconnaissance (« en_US », sinon une autre variante d'anglais installée).
  String? _langue;

  /// Écoute en cours : relancée une fois après une erreur passagère.
  SpeechListenOptions? _options;
  void Function(SpeechRecognitionResult)? _surResultat;
  bool _nouvelEssaiFait = false;

  /// Pendant la relance, le « done » de l'écoute ratée est ignoré.
  bool _relance = false;

  @override
  CauseDictee get derniereCause => _cause;

  void Function()? _arretWeb;

  @override
  Future<bool> preparer() async {
    if (kIsWeb) return true; // l'accès au micro est demandé par le navigateur au démarrage
    if (_pret == true) return true;
    try {
      _pret = await _reconnaissance.initialize(
        // « notListening » arrive avant le résultat définitif : seule la fin (« done ») compte.
        onStatus: (statut) {
          if (statut == SpeechToText.doneStatus && _erreur == null && !_relance) _terminer();
        },
        onError: _surErreur,
      );
    } catch (_) {
      _pret = false;
    }
    if (_pret!) {
      _langue = await _langueAnglaise();
    } else {
      // Micro refusé, ou aucun service de reconnaissance (application Google absente).
      final permission = await _reconnaissance.hasPermission.catchError((_) => false);
      _cause = permission ? CauseDictee.service : CauseDictee.micro;
    }
    return _pret!;
  }

  Future<String> _langueAnglaise() async {
    const voulue = 'en_US';
    try {
      final langues = (await _reconnaissance.locales()).map((l) => l.localeId).toList();
      if (langues.isEmpty || langues.contains(voulue)) return voulue;
      return langues.firstWhere((l) => l.toLowerCase().startsWith('en'), orElse: () => voulue);
    } catch (_) {
      return voulue;
    }
  }

  void _surErreur(SpeechRecognitionError erreur) {
    final options = _options, surResultat = _surResultat;
    if (erreursPassageres.contains(erreur.errorMsg) &&
        !_nouvelEssaiFait &&
        options != null &&
        surResultat != null &&
        _surFin != null) {
      _nouvelEssaiFait = true;
      _relance = true;
      Future<void>.delayed(delaiNouvelEssai, () async {
        if (_surFin == null) {
          _relance = false;
          return;
        }
        try {
          await _reconnaissance.cancel();
          await _reconnaissance.listen(onResult: surResultat, listenOptions: options);
          _relance = false;
        } catch (_) {
          _relance = false;
          _erreur = erreur.errorMsg;
          _terminer();
        }
      });
      return;
    }
    _erreur = erreur.errorMsg;
    _terminer();
  }

  void _terminer() {
    _cause = causeDictee(_erreur);
    _options = null;
    _surResultat = null;
    final surFin = _surFin;
    _surFin = null;
    surFin?.call();
  }

  @override
  Future<void> ecouter({
    required SurTexteDicte surTexte,
    required void Function() surFin,
    String? motAttendu,
  }) async {
    _surFin = surFin;
    _erreur = null;
    _nouvelEssaiFait = false;
    _relance = false;
    if (kIsWeb) {
      try {
        _arretWeb = dicterNavigateur(
          langue: langueDictee,
          motAttendu: motAttendu,
          surTexte: surTexte,
          surFin: _terminer,
        );
      } catch (_) {
        _arretWeb = null;
      }
      if (_arretWeb == null) _terminer();
      return;
    }
    void surResultat(SpeechRecognitionResult r) {
      surTexte(_meilleure(r, motAttendu), r.finalResult);
      if (r.finalResult) _terminer();
    }

    final options = SpeechListenOptions(
      // Android attend « en_US » (ou la variante d'anglais installée).
      localeId: _langue ?? langueDictee.replaceAll('-', '_'),
      listenFor: dureeEcouteMax,
      pauseFor: silenceFin,
      partialResults: true,
      listenMode: ListenMode.dictation,
      cancelOnError: true,
    );
    _options = options;
    _surResultat = surResultat;
    try {
      await _reconnaissance.listen(onResult: surResultat, listenOptions: options);
    } catch (_) {
      _erreur = 'error_client';
      _terminer();
    }
  }

  static String _meilleure(SpeechRecognitionResult r, String? mot) {
    final cible = mot?.toLowerCase();
    if (cible != null) {
      for (final alternative in r.alternates) {
        if (alternative.recognizedWords.toLowerCase().contains(cible)) return alternative.recognizedWords;
      }
    }
    return r.recognizedWords;
  }

  @override
  Future<void> arreter() async {
    if (kIsWeb) {
      // L'arrêt déclenche « onend », qui transmet le dernier texte reconnu.
      final arret = _arretWeb;
      _arretWeb = null;
      if (arret != null) return arret();
      return _terminer();
    }
    try {
      await _reconnaissance.stop();
    } catch (_) {}
    _terminer();
  }
}

/// Tests : renvoie le texte programmé dans [phrase] sans micro.
class DicteeNeutre implements ServiceDictee {
  DicteeNeutre({this.phrase, this.disponible = true});
  String? phrase;
  bool disponible;

  @override
  Future<bool> preparer() async => disponible;

  CauseDictee cause = CauseDictee.rien;

  @override
  CauseDictee get derniereCause => cause;

  String? motAttendu;

  @override
  Future<void> ecouter({
    required SurTexteDicte surTexte,
    required void Function() surFin,
    String? motAttendu,
  }) async {
    this.motAttendu = motAttendu;
    final texte = phrase;
    if (texte != null) surTexte(texte, true);
    surFin();
  }

  @override
  Future<void> arreter() async {}
}
