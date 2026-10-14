// État des notifications web (Web Push) du navigateur, commun aux implémentations.

enum EtatPush {
  /// Navigateur sans Web Push (ou page non sécurisée, ou application Android).
  indisponible,

  /// Notifications refusées dans les réglages du navigateur.
  refuse,

  /// Possible, mais ce navigateur n'est pas abonné.
  inactif,

  /// Ce navigateur reçoit les notifications.
  actif,
}
