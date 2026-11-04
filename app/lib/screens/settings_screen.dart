// Écran « Réglages » (US-07, H.3 écran 6, 27.6, 43.9).
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../app.dart';
import '../models/divers.dart';
import '../providers/providers.dart';
import '../services/api_client.dart';
import '../services/local_cache.dart';
import '../services/notifications_service.dart';
import '../services/plateforme.dart';
import '../services/sync_service.dart';
import '../strings.dart';
import '../theme/jetons.dart';
import '../widgets/composants.dart';
import '../widgets/icones.dart';
import 'onboarding_screen.dart';

/// Informations du serveur (version, Ollama, quotas, erreurs), lues seulement si joignable.
final infosServeurProvider = FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final api = ref.watch(environnementProvider).api;
  final sante = await api.sante();
  if (sante == null) return {};
  final infos = <String, dynamic>{'sante': sante};
  try {
    infos['quotas'] = await api.quotas();
    infos['erreurs'] = await api.erreursRecentes();
  } on Exception {
    // informations facultatives
  }
  return infos;
});

final permissionNotificationsProvider = FutureProvider.autoDispose<bool>((ref) async {
  return ref.watch(environnementProvider).notifications.permissionAccordee();
});

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.couleurs;
    final reglages = ref.watch(reglagesProvider);
    final env = ref.watch(environnementProvider);
    return Scaffold(
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          Espaces.margeEcran,
          context.estPc ? Espaces.e32 : margeHauteEcran(context),
          Espaces.margeEcran,
          Espaces.e32,
        ),
        child: ContenuCentre(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(S.reglages, style: Textes.titreEcran.copyWith(color: c.encre)),
              ),
              const SizedBox(height: Espaces.e16),
              ...reglages.when(
                loading: () => [const Squelette(hauteur: 200)],
                error: (_, _) => [
                  EtatErreur(
                    message: S.serveurMuet,
                    onReessayer: () => ref.read(reglagesProvider.notifier).charger(),
                  ),
                ],
                data: (r) => _sections(context, ref, r, env),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _sections(BuildContext context, WidgetRef ref, Reglages r, Environnement env) {
    Future<void> modifier(Reglages nouveaux) async {
      try {
        await ref.read(reglagesProvider.notifier).modifier(nouveaux);
      } on Exception {
        if (context.mounted) afficherMessage(context, S.serveurMuet);
      }
    }

    final sections = <Widget>[
      // En tête : le bouton de pause du PC (propriétaire seulement) ne se cherche pas.
      const _SectionPause(),
      const _SectionArtistes(),
      _SectionRevisions(reglages: r, modifier: modifier),
      _SectionRappels(reglages: r, modifier: modifier),
      if (env.mobile) _SectionSync(reglages: r, modifier: modifier),
      if (env.adresseModifiable) const _SectionServeur(),
      const _SectionInformations(),
      const _SectionApparence(),
      const _SectionDonnees(),
    ];
    return [
      for (var i = 0; i < sections.length; i++) ...[
        if (i > 0) const SizedBox(height: Espaces.e14),
        sections[i],
      ],
    ];
  }
}

/// Ligne de réglage : au moins 56 de haut, libellé à gauche, contrôle à droite (43.9).
class _Ligne extends StatelessWidget {
  const _Ligne({required this.libelle, required this.controle, this.sousTitre});
  final String libelle;
  final Widget controle;
  final String? sousTitre;

  @override
  Widget build(BuildContext context) {
    final c = context.couleurs;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: Tailles.boutonMin),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(libelle, style: Textes.reglage.copyWith(color: c.encre)),
                if (sousTitre != null)
                  Text(sousTitre!, style: Textes.legende.copyWith(color: c.texteSecondaire)),
              ],
            ),
          ),
          const SizedBox(width: Espaces.e12),
          Flexible(
            child: Align(alignment: Alignment.centerRight, child: controle),
          ),
        ],
      ),
    );
  }
}

class _Interrupteur extends StatelessWidget {
  const _Interrupteur({required this.valeur, required this.onChanged, required this.libelle});
  final bool valeur;
  final ValueChanged<bool> onChanged;
  final String libelle;

  @override
  Widget build(BuildContext context) {
    final c = context.couleurs;
    return Semantics(
      label: libelle,
      child: Switch(
        value: valeur,
        onChanged: onChanged,
        thumbColor: WidgetStatePropertyAll(c.surface),
        trackColor: WidgetStateProperty.resolveWith(
          (etats) => etats.contains(WidgetState.selected)
              ? c.violet
              : c.encre.withValues(alpha: Opacites.interrupteurInactif),
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
    );
  }
}

class _Choix extends StatelessWidget {
  const _Choix({required this.options, required this.valeur, required this.onChanged});
  final Map<String, String> options;
  final String valeur;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.couleurs;
    return Wrap(
      spacing: Espaces.e8,
      runSpacing: Espaces.e8,
      alignment: WrapAlignment.end,
      children: [
        for (final e in options.entries)
          PastilleFiltre(
            libelle: e.value,
            fond: c.lavande,
            actif: e.key == valeur,
            onTap: () => onChanged(e.key),
          ),
      ],
    );
  }
}

Future<String?> _choisirHeure(BuildContext context, String actuelle) async {
  final morceaux = actuelle.split(':');
  final choix = await showTimePicker(
    context: context,
    initialTime: TimeOfDay(hour: int.parse(morceaux[0]), minute: int.parse(morceaux[1])),
    builder: (context, enfant) =>
        MediaQuery(data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true), child: enfant!),
  );
  if (choix == null) return null;
  return '${choix.hour.toString().padLeft(2, '0')}:${choix.minute.toString().padLeft(2, '0')}';
}

class _BoutonHeure extends StatelessWidget {
  const _BoutonHeure({required this.heure, required this.onChanged, required this.libelle});
  final String heure;
  final ValueChanged<String> onChanged;
  final String libelle;

  @override
  Widget build(BuildContext context) {
    final c = context.couleurs;
    return PastilleFiltre(
      libelle: heure,
      fond: c.lavande,
      actif: false,
      onTap: () async {
        final choix = await _choisirHeure(context, heure);
        if (choix != null) onChanged(choix);
      },
    );
  }
}

class _SectionArtistes extends ConsumerWidget {
  const _SectionArtistes();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.couleurs;
    final artistes = ref.watch(artistesPreferesProvider);
    return CarteFiche(
      libelle: S.sectionArtistes,
      child: Padding(
        padding: const EdgeInsets.only(top: Espaces.e12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            artistes.when(
              loading: () => const Squelette(hauteur: Tailles.avatarReglages),
              error: (_, _) => Text(S.serveurMuet, style: Textes.corps.copyWith(color: c.texteSecondaire)),
              data: (liste) => liste.isEmpty
                  ? Text(S.aucunArtisteChoisi, style: Textes.corps.copyWith(color: c.texteSecondaire))
                  : Wrap(
                      spacing: Espaces.e8,
                      runSpacing: Espaces.e8,
                      children: [
                        for (var i = 0; i < liste.length; i++)
                          Tooltip(
                            message: liste[i].nom,
                            child: ArtisteAvatar(
                              nom: liste[i].nom,
                              initiales: liste[i].initiales,
                              indexCouleur: i,
                              imageUrl: liste[i].imageUrl,
                              selectionne: false,
                              onTap: null,
                              diametre: Tailles.avatarReglages,
                              avecNom: false,
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: Espaces.e8),
            Align(
              alignment: Alignment.centerLeft,
              child: BoutonLien(
                libelle: S.modifierArtistes,
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) =>
                        OnboardingScreen(depuisReglages: true, onTermine: () => Navigator.of(context).pop()),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionRevisions extends ConsumerWidget {
  const _SectionRevisions({required this.reglages, required this.modifier});
  final Reglages reglages;
  final Future<void> Function(Reglages) modifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.couleurs;
    final env = ref.watch(environnementProvider);
    final facile = env.cache?.meta(Meta.optionFacile) == true;
    return CarteFiche(
      libelle: S.sectionRevisions,
      child: Column(
        children: [
          _Ligne(
            libelle: S.motsParSession,
            controle: Text('${reglages.motsParSession}', style: Textes.valeur.copyWith(color: c.violet)),
          ),
          SliderTheme(
            data: SliderThemeData(
              activeTrackColor: c.violet,
              inactiveTrackColor: c.bordure,
              thumbColor: c.violet,
              overlayColor: c.violet.withValues(alpha: Opacites.appui),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: Tailles.pouceCurseur / 2),
            ),
            child: Slider(
              value: reglages.motsParSession.toDouble(),
              min: 5,
              max: 100,
              divisions: 19,
              label: '${reglages.motsParSession}',
              semanticFormatterCallback: (v) => '${v.round()} ${S.motsParSession.toLowerCase()}',
              onChanged: (v) =>
                  ref.read(reglagesProvider.notifier).apercu(reglages.copyWith(motsParSession: v.round())),
              onChangeEnd: (v) => modifier(reglages.copyWith(motsParSession: v.round())),
            ),
          ),
          _Ligne(
            libelle: S.modeRevision,
            controle: _Choix(
              options: const {'rappel': S.modeRappel, 'melange': S.modeMelange},
              valeur: reglages.modeRevision,
              onChanged: (v) => modifier(reglages.copyWith(modeRevision: v)),
            ),
          ),
          _Ligne(
            libelle: S.niveauPhrases,
            sousTitre: S.sousTitreNiveauPhrases,
            controle: _Choix(
              options: const {
                'facile': S.niveauFacile,
                'moyen': S.niveauMoyen,
                'difficile': S.niveauDifficile,
              },
              valeur: reglages.niveauPhrases,
              onChanged: (v) => modifier(reglages.copyWith(niveauPhrases: v)),
            ),
          ),
          _Ligne(
            libelle: S.heureChangementJour,
            controle: _BoutonHeure(
              libelle: S.heureChangementJour,
              heure: reglages.heureChangementJour,
              onChanged: (v) => modifier(reglages.copyWith(heureChangementJour: v)),
            ),
          ),
          if (env.cache != null)
            _Ligne(
              libelle: S.optionFacile,
              controle: _Interrupteur(
                libelle: S.optionFacile,
                valeur: facile,
                onChanged: (v) async {
                  await env.cache!.fixerMeta(Meta.optionFacile, v ? true : null);
                  ref.invalidate(reglagesProvider);
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Intervalles proposés en un geste (minutes) ; les boutons − et + règlent le reste.
const intervallesRapides = [15, 30, 60, 120, 240];
const intervalleMin = 15;
const intervalleMax = 1440;
const intervalleParDefaut = 30;

/// Pas des boutons − et + : 5 min jusqu'à 1 h, 15 min jusqu'à 4 h, 1 h au-delà.
int intervalleVoisin(int minutes, {required bool plus}) {
  final pas = plus
      ? (minutes < 60 ? 5 : (minutes < 240 ? 15 : 60))
      : (minutes <= 60 ? 5 : (minutes <= 240 ? 15 : 60));
  return (plus ? minutes + pas : minutes - pas).clamp(intervalleMin, intervalleMax);
}

class _SectionRappels extends ConsumerWidget {
  const _SectionRappels({required this.reglages, required this.modifier});
  final Reglages reglages;
  final Future<void> Function(Reglages) modifier;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.couleurs;
    final permission = ref.watch(permissionNotificationsProvider);
    final env = ref.watch(environnementProvider);
    final accordee = permission.valueOrNull ?? false;
    return CarteFiche(
      libelle: S.sectionRappels,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Ligne(
            libelle: S.intervalleNotifications,
            sousTitre: S.resumeNotifications(
              reglages.intervalleNotificationsMin,
              reglages.notificationsDebut,
              reglages.notificationsFin,
            ),
            controle: BoutonLien(
              libelle: S.configurer,
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => FenetreNotifications(reglages: reglages, modifier: modifier),
              ),
            ),
          ),
          if (env.mobile)
            _Ligne(
              libelle: S.permissionNotifications,
              sousTitre: accordee ? S.autorisees : S.refusees,
              controle: accordee
                  ? const SizedBox.shrink()
                  : BoutonLien(
                      libelle: S.autoriser,
                      onPressed: () async {
                        await env.notifications.demanderPermission();
                        ref.invalidate(permissionNotificationsProvider);
                        if (env.cache != null) await env.notifications.reprogrammer(env.cache!);
                      },
                    ),
            ),
          if (env.mobile && !accordee && permission.hasValue)
            Container(
              padding: const EdgeInsets.all(Espaces.e12),
              decoration: BoxDecoration(
                color: c.nouveauFond,
                borderRadius: BorderRadius.circular(Rayons.etiquetteIA),
              ),
              child: Text(S.notificationRefusee, style: Textes.legende.copyWith(color: c.surAccent)),
            ),
          if (env.mobile) ...[
            const SizedBox(height: Espaces.e8),
            Text(S.batterieTexte, style: Textes.legende.copyWith(color: c.texteSecondaire)),
          ],
        ],
      ),
    );
  }
}

/// Fenêtre « Configurer » : intervalle libre (15 min à 24 h), plage horaire, et sur le web
/// l'abonnement de ce navigateur aux notifications.
class FenetreNotifications extends ConsumerStatefulWidget {
  const FenetreNotifications({super.key, required this.reglages, required this.modifier});
  final Reglages reglages;
  final Future<void> Function(Reglages) modifier;

  @override
  ConsumerState<FenetreNotifications> createState() => _FenetreNotificationsState();
}

class _FenetreNotificationsState extends ConsumerState<FenetreNotifications> {
  late bool _actives = widget.reglages.intervalleNotificationsMin > 0;
  late int _minutes = _actives ? widget.reglages.intervalleNotificationsMin : intervalleParDefaut;
  late String _debut = widget.reglages.notificationsDebut;
  late String _fin = widget.reglages.notificationsFin;

  // Web : état de ce navigateur et clé du PC, lus à l'ouverture (la demande d'autorisation
  // doit partir directement du geste, sans attente).
  EtatPush? _push;
  String? _cle;
  bool _occupe = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    if (!ref.read(environnementProvider).mobile) unawaited(_lirePush());
  }

  Future<void> _lirePush() async {
    final etat = await etatPushNavigateur();
    String? cle;
    try {
      cle = await ref.read(environnementProvider).api.cleNotifications();
    } catch (_) {
      cle = null;
    }
    if (mounted) {
      setState(() {
        _push = etat;
        _cle = cle;
      });
    }
  }

  int get _parJour => creneauxDuJour(DateTime(2026, 1, 15), _debut, _fin, _minutes).length;

  void _terminer(String? message) {
    if (!mounted) return;
    setState(() {
      _occupe = false;
      _message = message;
    });
  }

  Future<void> _activerIci() async {
    final cle = _cle;
    if (cle == null) return;
    final demande = abonnerPushNavigateur(cle); // tout de suite : dans le geste
    setState(() => _occupe = true);
    String? message;
    try {
      final abonnement = await demande;
      if (abonnement == null) {
        message = S.pushRefuse;
      } else {
        await ref.read(environnementProvider).api.abonnerNotifications(abonnement);
      }
    } catch (_) {
      message = S.serveurMuet;
    }
    await _lirePush();
    _terminer(message);
  }

  Future<void> _desactiverIci() async {
    setState(() => _occupe = true);
    String? message;
    try {
      final endpoint = await desabonnerPushNavigateur();
      if (endpoint != null) await ref.read(environnementProvider).api.desabonnerNotifications(endpoint);
    } catch (_) {
      message = S.serveurMuet;
    }
    await _lirePush();
    _terminer(message);
  }

  Future<void> _essai() async {
    final env = ref.read(environnementProvider);
    setState(() => _occupe = true);
    String message;
    try {
      bool envoye;
      if (env.cache != null) {
        envoye = await env.notifications.essai(env.cache!);
      } else {
        final abonnement = await abonnementPushNavigateur();
        final endpoint = abonnement == null ? null : (jsonDecode(abonnement) as Map)['endpoint'] as String?;
        envoye = await env.api.essaiNotification(endpoint) > 0;
      }
      message = envoye ? S.essaiEnvoye : S.essaiSansMot;
    } catch (_) {
      message = S.serveurMuet;
    }
    _terminer(message);
  }

  Future<void> _enregistrer() async {
    final env = ref.read(environnementProvider);
    if (_actives && env.mobile && !await env.notifications.permissionAccordee()) {
      await env.notifications.demanderPermission();
      ref.invalidate(permissionNotificationsProvider);
    }
    if (mounted) Navigator.of(context).pop();
    await widget.modifier(
      widget.reglages.copyWith(
        intervalleNotificationsMin: _actives ? _minutes : 0,
        notificationsDebut: _debut,
        notificationsFin: _fin,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.couleurs;
    final env = ref.watch(environnementProvider);
    final legende = Textes.legende.copyWith(color: c.texteSecondaire);
    return Dialog(
      backgroundColor: c.surface,
      insetPadding: const EdgeInsets.all(Espaces.e16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rayons.carteLarge)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Tailles.fenetreMax),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Espaces.e20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                child: Text(S.configurerNotifications, style: Textes.titreCarte.copyWith(color: c.encre)),
              ),
              const SizedBox(height: Espaces.e8),
              Text(S.texteNotifications, style: Textes.corps.copyWith(color: c.texteSecondaire)),
              const SizedBox(height: Espaces.e12),
              _Ligne(
                libelle: S.recevoirNotifications,
                controle: _Interrupteur(
                  libelle: S.recevoirNotifications,
                  valeur: _actives,
                  onChanged: (v) => setState(() => _actives = v),
                ),
              ),
              if (_actives) ...[
                const SizedBox(height: Espaces.e8),
                Text(S.uneNotificationToutesLes, style: Textes.reglage.copyWith(color: c.encre)),
                const SizedBox(height: Espaces.e8),
                Row(
                  children: [
                    BoutonIcone(
                      forme: Icones.moins,
                      libelle: S.moins,
                      onPressed: _minutes > intervalleMin
                          ? () => setState(() => _minutes = intervalleVoisin(_minutes, plus: false))
                          : null,
                    ),
                    Expanded(
                      child: Text(
                        S.duree(_minutes),
                        key: const ValueKey('intervalle'),
                        textAlign: TextAlign.center,
                        style: Textes.valeur.copyWith(color: c.violet),
                      ),
                    ),
                    BoutonIcone(
                      forme: Icones.plus,
                      libelle: S.plus,
                      onPressed: _minutes < intervalleMax
                          ? () => setState(() => _minutes = intervalleVoisin(_minutes, plus: true))
                          : null,
                    ),
                  ],
                ),
                const SizedBox(height: Espaces.e8),
                Wrap(
                  spacing: Espaces.e8,
                  runSpacing: Espaces.e8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final m in intervallesRapides)
                      PastilleFiltre(
                        libelle: S.duree(m),
                        fond: c.lavande,
                        actif: m == _minutes,
                        onTap: () => setState(() => _minutes = m),
                      ),
                  ],
                ),
                const SizedBox(height: Espaces.e12),
                _Ligne(
                  libelle: S.plageNotifications,
                  controle: Wrap(
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _BoutonHeure(
                        libelle: S.plageNotifications,
                        heure: _debut,
                        onChanged: (v) => setState(() => _debut = v),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Espaces.e8),
                        child: Text(S.etJusqua, style: Textes.corps.copyWith(color: c.texteSecondaire)),
                      ),
                      _BoutonHeure(
                        libelle: S.etJusqua,
                        heure: _fin,
                        onChanged: (v) => setState(() => _fin = v),
                      ),
                    ],
                  ),
                ),
                Text('${S.notificationsParJour(_parJour)}. ${S.plageToutLeJour}', style: legende),
              ],
              if (!env.mobile) ...[
                const SizedBox(height: Espaces.e16),
                Text(S.surCeNavigateur, style: Textes.libelleCarte.copyWith(color: c.texteSecondaire)),
                const SizedBox(height: Espaces.e6),
                ..._blocNavigateur(legende),
              ],
              if (_message != null) ...[
                const SizedBox(height: Espaces.e8),
                Text(_message!, style: Textes.legende.copyWith(color: c.violet)),
              ],
              const SizedBox(height: Espaces.e8),
              BoutonLien(libelle: S.envoyerEssai, onPressed: _occupe ? null : _essai),
              const SizedBox(height: Espaces.e16),
              BoutonPrincipal(libelle: S.enregistrer, onPressed: _enregistrer),
              const SizedBox(height: Espaces.e6),
              BoutonLien(libelle: S.annuler, onPressed: () => Navigator.of(context).pop()),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _blocNavigateur(TextStyle legende) {
    if (pageParTunnel()) {
      // L'adresse du tunnel change à chaque démarrage du PC : les notifications passent par
      // la page de lancement, à adresse fixe.
      return [
        Text(S.notificationsParLancement, style: legende),
        BoutonLien(libelle: S.activerSurCetAppareil, onPressed: () => ouvrirPageLancement(adresseLanceur)),
      ];
    }
    final etat = _push;
    if (etat == null) return [const Squelette(hauteur: Espaces.e24)];
    if (_cle == null) return [Text(S.pushNonConfigure, style: legende)];
    return switch (etat) {
      EtatPush.indisponible => [Text(S.navigateurIndisponible, style: legende)],
      EtatPush.refuse => [Text(S.navigateurRefuse, style: legende)],
      EtatPush.inactif => [
        Text(S.navigateurInactif, style: legende),
        BoutonLien(libelle: S.activerIci, onPressed: _occupe ? null : _activerIci),
      ],
      EtatPush.actif => [
        Text(S.navigateurActif, style: legende),
        BoutonLien(libelle: S.desactiverIci, onPressed: _occupe ? null : _desactiverIci),
      ],
    };
  }
}

class _SectionSync extends ConsumerWidget {
  const _SectionSync({required this.reglages, required this.modifier});
  final Reglages reglages;
  final Future<void> Function(Reglages) modifier;

  Future<void> _synchroniser(BuildContext context, WidgetRef ref) async {
    final env = ref.read(environnementProvider);
    if (await env.connectivite.type() == TypeReseau.mobile && reglages.syncWifiSeulement) {
      if (!context.mounted) return;
      final ok = await confirmer(context, titre: S.syncMobileConfirmation, action: S.confirmer); // SYN-09
      if (!ok) return;
    }
    final resultat = await ref.read(connexionProvider.notifier).synchroniser(manuel: true);
    if (!context.mounted) return;
    final message = switch (resultat) {
      ResultatSync.termine => S.syncTerminee,
      ResultatSync.horsLigne => S.horsLigne,
      ResultatSync.pcInjoignable => '${S.pcInjoignable} ${S.verifierTailscale}',
      ResultatSync.clientTropAncien => S.misAJourRequise,
      _ => null,
    };
    if (message != null) afficherMessage(context, message);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.couleurs;
    final env = ref.watch(environnementProvider);
    final file = ref.watch(fileActionsProvider);
    ref.watch(connexionProvider);
    final derniere = env.cache?.meta(Meta.derniereSync) as String?;
    final derniereTexte = derniere == null
        ? S.jamais
        : DateFormat('d MMM, HH:mm', 'fr_FR').format(DateTime.parse(derniere).toLocal());
    return CarteFiche(
      libelle: S.sectionSync,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Ligne(
            libelle: S.wifiSeulement,
            controle: _Interrupteur(
              libelle: S.wifiSeulement,
              valeur: reglages.syncWifiSeulement,
              onChanged: (v) => modifier(reglages.copyWith(syncWifiSeulement: v)),
            ),
          ),
          _Ligne(
            libelle: S.derniereSync,
            controle: Text(derniereTexte, style: Textes.corps.copyWith(color: c.texteSecondaire)),
          ),
          _Ligne(
            libelle: S.actionsAttente,
            controle: Text('${file.enAttente}', style: Textes.valeur.copyWith(color: c.violet)),
          ),
          const SizedBox(height: Espaces.e8),
          BoutonPrincipal(libelle: S.synchroniserMaintenant, onPressed: () => _synchroniser(context, ref)),
          const SizedBox(height: Espaces.e14),
          Text(S.aExaminer, style: Textes.libelleCarte.copyWith(color: c.texteSecondaire)),
          const SizedBox(height: Espaces.e6),
          if (file.aExaminer.isEmpty)
            Text(S.rienAExaminer, style: Textes.corps.copyWith(color: c.texteSecondaire))
          else
            for (final op in file.aExaminer)
              Container(
                margin: const EdgeInsets.only(bottom: Espaces.e8),
                padding: const EdgeInsets.all(Espaces.e12),
                decoration: BoxDecoration(
                  color: c.enCoursFond,
                  borderRadius: BorderRadius.circular(Rayons.etiquetteIA),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${op.type} — ${op.message ?? op.code ?? ''}',
                      style: Textes.etiquette.copyWith(color: c.erreurTexte),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        BoutonLien(
                          libelle: S.reessayer,
                          onPressed: () => ref.read(fileActionsProvider.notifier).reessayer(op.opId),
                        ),
                        BoutonLien(
                          libelle: S.abandonner,
                          couleur: c.erreurTexte,
                          onPressed: () => ref.read(fileActionsProvider.notifier).abandonner(op.opId),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }
}

class _SectionServeur extends ConsumerStatefulWidget {
  const _SectionServeur();

  @override
  ConsumerState<_SectionServeur> createState() => _SectionServeurState();
}

class _SectionServeurState extends ConsumerState<_SectionServeur> {
  late final TextEditingController _adresse = TextEditingController(
    text: (ref.read(environnementProvider).cache?.meta(Meta.adresseServeur) as String?) ?? adresseCompilee,
  );
  String? _message;
  bool _test = false;

  /// AND-05 : https et nom de machine, puis test de /api/health avant d'enregistrer.
  Future<void> _tester() async {
    final valeur = _adresse.text.trim();
    final uri = Uri.tryParse(valeur);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || !uri.host.contains('.')) {
      setState(() => _message = S.adresseInvalide);
      return;
    }
    setState(() => _test = true);
    final env = ref.read(environnementProvider);
    final sante = await env.api.sante(adresseTest: valeur);
    if (!mounted) return;
    if (sante != null) {
      await env.cache?.fixerMeta(Meta.adresseServeur, valeur);
      unawaited(ref.read(connexionProvider.notifier).synchroniser());
    }
    setState(() {
      _test = false;
      _message = sante != null ? S.adresseOk : '${S.adresseKo} ${S.verifierTailscale}';
    });
  }

  @override
  void dispose() {
    _adresse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.couleurs;
    return CarteFiche(
      libelle: S.sectionServeur,
      child: Padding(
        padding: const EdgeInsets.only(top: Espaces.e12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(S.adresseServeur, style: Textes.reglage.copyWith(color: c.encre)),
            const SizedBox(height: Espaces.e8),
            ChampMot(controleur: _adresse, aide: 'https://mon-pc.tailXXXX.ts.net', max: 200),
            const SizedBox(height: Espaces.e8),
            BoutonPrincipal(libelle: S.tester, onPressed: _test ? null : _tester),
            if (_message != null) ...[
              const SizedBox(height: Espaces.e8),
              Text(_message!, style: Textes.legende.copyWith(color: c.texteSecondaire)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Tout couper / tout lancer sur le PC (propriétaire seulement) : IA, base et serveur ; un
/// veilleur reste pour la relance, même à distance (backend/app/veilleur.py).
class _SectionPause extends ConsumerStatefulWidget {
  const _SectionPause();

  @override
  ConsumerState<_SectionPause> createState() => _SectionPauseState();
}

class _SectionPauseState extends ConsumerState<_SectionPause> {
  /// Interrogations du PC après « Tout couper » : toutes les 3 s, 2 min au plus.
  static const _intervalle = Duration(seconds: 3);
  static const _essais = 40;

  bool _envoi = false;

  Future<void> _toutCouper() async {
    final ok = await confirmer(
      context,
      titre: S.confirmerCouperTitre,
      action: S.toutCouper,
      texte: S.confirmerCouper,
    );
    if (ok && mounted) await _couper();
  }

  /// Tout lancer : suivi par relanceProvider (barre de relance), même si l'écran change.
  Future<void> _toutLancer() async {
    if (!await ref.read(relanceProvider.notifier).lancer() && mounted) {
      afficherMessage(context, S.serveurMuet);
    }
  }

  Future<void> _couper() async {
    setState(() => _envoi = true);
    try {
      await ref.read(environnementProvider).api.alimenter(arret: true);
      final atteint = await _attendreArret();
      if (!mounted) return;
      ref.invalidate(systemeProvider);
      await ref.read(connexionProvider.notifier).synchroniser(manuel: true);
      if (atteint && mounted) afficherMessage(context, S.toutCoupe);
    } on Exception {
      if (mounted) afficherMessage(context, S.serveurMuet);
    } finally {
      if (mounted) setState(() => _envoi = false);
    }
  }

  /// Attend que seul le veilleur réponde (le serveur ne répond pas pendant la bascule).
  Future<bool> _attendreArret() async {
    final api = ref.read(environnementProvider).api;
    for (var i = 0; i < _essais; i++) {
      await Future<void>.delayed(_intervalle);
      if (!mounted) return false;
      try {
        if ((await api.etatSysteme())['arret'] == true) return true;
      } on Exception {
        // Bascule en cours.
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.couleurs;
    final systeme = ref.watch(systemeProvider).valueOrNull;
    final relance = ref.watch(relanceProvider);
    if (systeme == null || systeme['proprietaire'] != true) return const SizedBox.shrink();
    final coupe = systeme['arret'] == true && !relance.active;
    return CarteFiche(
      libelle: S.sectionPc,
      child: Padding(
        padding: const EdgeInsets.only(top: Espaces.e8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              relance.active
                  ? (relance.terminee ? S.toutEstPret : S.etatRelance)
                  : (coupe ? S.etatCoupe : S.etatEnMarche),
              style: Textes.reglage.copyWith(color: coupe ? c.violet : c.encre),
            ),
            const SizedBox(height: Espaces.e4),
            if (relance.active)
              SuiviRelance(etat: relance, onReessayer: ref.read(relanceProvider.notifier).suivre)
            else ...[
              Text(
                coupe ? S.texteCoupe : S.sousTitreCouper,
                style: Textes.legende.copyWith(color: c.texteSecondaire),
              ),
              const SizedBox(height: Espaces.e12),
              BoutonPrincipal(
                libelle: coupe ? S.toutLancer : S.toutCouper,
                onPressed: _envoi ? null : (coupe ? _toutLancer : _toutCouper),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionInformations extends ConsumerWidget {
  const _SectionInformations();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.couleurs;
    final infos = ref.watch(infosServeurProvider);
    final env = ref.watch(environnementProvider);
    final donnees = infos.valueOrNull ?? const {};
    final sante = donnees['sante'] as Sante?;
    final quotas = (donnees['quotas'] as Map<String, dynamic>?)?['apis'] as List<dynamic>?;
    final erreurs = donnees['erreurs'] as List<Map<String, dynamic>>?;
    final style = Textes.corps.copyWith(color: c.texteSecondaire);
    String ollama() => switch (sante?.ollama) {
      'ok' => S.disponible,
      'indisponible' => S.indisponible,
      _ => S.inconnu,
    };
    return CarteFiche(
      libelle: S.sectionInformations,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Ligne(
            libelle: S.version,
            controle: Text(versionApplication, style: style),
          ),
          // Dépannage de la prononciation : lit « Hello » et affiche l'état du moteur.
          _Ligne(
            libelle: S.voixAnglaise,
            controle: BoutonLien(
              libelle: S.testerVoix,
              onPressed: () async {
                final ok = await env.prononciation.prononcer('Hello');
                final etat = await env.prononciation.diagnostic();
                if (context.mounted) {
                  afficherMessage(context, ok ? etat : '${S.prononciationImpossible} ($etat)');
                }
              },
            ),
          ),
          if (sante != null) ...[
            _Ligne(
              libelle: '${S.version} (PC)',
              controle: Text(sante.version, style: style),
            ),
            if (env.cache != null)
              _Ligne(
                libelle: S.curseur,
                controle: Text('${env.cache!.curseur}', style: style),
              ),
            _Ligne(
              libelle: S.ollama,
              controle: Text(ollama(), style: style),
            ),
            _Ligne(
              libelle: S.sauvegarde,
              controle: Text(sante.derniereSauvegarde ?? S.jamais, style: style),
            ),
            if (sante.alerteSauvegarde) // SAV-05
              Container(
                padding: const EdgeInsets.all(Espaces.e12),
                decoration: BoxDecoration(
                  color: c.enCoursFond,
                  borderRadius: BorderRadius.circular(Rayons.etiquetteIA),
                ),
                child: Text(S.sauvegardeEchec, style: Textes.legende.copyWith(color: c.erreurTexte)),
              ),
          ] else if (!infos.isLoading)
            Text(
              env.mobile ? S.pcInjoignable : S.serveurMuet,
              style: Textes.legende.copyWith(color: c.texteSecondaire),
            ),
          if (sante?.apk != null && comparerVersions(versionApplication, '${sante!.apk!['version']}') < 0)
            Padding(
              padding: const EdgeInsets.only(top: Espaces.e8),
              child: PastilleSimple(
                libelle: S.nouvelleVersion,
                fond: c.nouveauFond,
                texte: c.surAccent,
              ), // AND-18
            ),
          if (quotas != null) ...[
            const SizedBox(height: Espaces.e8),
            Text(S.quotas, style: Textes.libelleCarte.copyWith(color: c.texteSecondaire)),
            for (final q in quotas.cast<Map<String, dynamic>>())
              _Ligne(
                libelle: q['api'] as String,
                controle: Text(
                  q['api'] == 'deepl'
                      ? '${q['caracteres_mois']} / ${q['limite_mois']}'
                      : '${q['nb']}${q['limite'] == null ? '' : ' / ${q['limite']}'}',
                  style: Textes.corps.copyWith(
                    color: q['alerte'] == true ? c.erreurTexte : c.texteSecondaire,
                  ),
                ),
              ),
          ],
          if (erreurs != null && !env.mobile) ...[
            const SizedBox(height: Espaces.e8),
            Text(S.erreursRecentes, style: Textes.libelleCarte.copyWith(color: c.texteSecondaire)),
            const SizedBox(height: Espaces.e4),
            if (erreurs.isEmpty)
              Text(S.aucuneErreur, style: style)
            else
              for (final e in erreurs.take(5))
                Text(
                  '${e['horodatage'] ?? ''} · ${e['evenement'] ?? ''} ${e['code'] ?? e['type_exception'] ?? ''}',
                  style: Textes.legende.copyWith(color: c.texteSecondaire),
                ),
          ],
        ],
      ),
    );
  }
}

class _SectionApparence extends ConsumerWidget {
  const _SectionApparence();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeProvider);
    final valeur = switch (mode) {
      ThemeMode.dark => 'sombre',
      ThemeMode.system => 'systeme',
      ThemeMode.light => 'clair',
    };
    return CarteFiche(
      libelle: S.sectionApparence,
      child: _Ligne(
        libelle: S.theme,
        controle: _Choix(
          options: const {'clair': S.themeClair, 'sombre': S.themeSombre, 'systeme': S.themeSysteme},
          valeur: valeur,
          onChanged: (v) => choisirTheme(ref, switch (v) {
            'sombre' => ThemeMode.dark,
            'systeme' => ThemeMode.system,
            _ => ThemeMode.light,
          }),
        ),
      ),
    );
  }
}

class _SectionDonnees extends ConsumerWidget {
  const _SectionDonnees();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CarteFiche(
      libelle: S.sectionDonnees,
      child: Padding(
        padding: const EdgeInsets.only(top: Espaces.e8),
        child: BoutonLien(
          libelle: S.exporter,
          onPressed: () async {
            final Map<String, dynamic> donnees;
            try {
              donnees = await ref.read(depotProvider).exporter();
            } on Exception {
              if (context.mounted) afficherMessage(context, S.exportEchec);
              return;
            }
            if (!context.mounted) return;
            // La copie part du bouton « Copier » : les navigateurs (Safari surtout) refusent
            // d'écrire dans le presse-papiers longtemps après le clic d'origine.
            final texte = const JsonEncoder.withIndent('  ').convert(donnees);
            final copie = await confirmer(
              context,
              titre: S.exportPrepare((donnees['mots'] as List).length),
              action: S.copier,
            );
            if (!copie) return;
            try {
              await Clipboard.setData(ClipboardData(text: texte));
              if (context.mounted) afficherMessage(context, S.exportPret);
            } on Exception {
              if (context.mounted) afficherMessage(context, S.exportEchec);
            }
          },
        ),
      ),
    );
  }
}
