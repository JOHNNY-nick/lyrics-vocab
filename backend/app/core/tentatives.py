"""Essais de code d'invitation depuis Internet : blocage par IP et plafond global.

Un échec est une requête venue d'Internet qui présente un code invalide (en-tête X-Code-Acces
ou /api/acces/verifier) ; une requête sans code ne compte pas, pour que l'application ne se
bloque pas seule avant la saisie du code.
- Par IP : TENTATIVES_MAX_IP échecs en TENTATIVES_FENETRE_MIN bloquent l'IP pendant
  TENTATIVES_BLOCAGE_MIN, code valide ou non (sinon l'essai continuerait).
- Global : TENTATIVES_MAX_GLOBAL échecs en une heure, toutes IP confondues, bloquent la
  vérification des codes pendant TENTATIVES_BLOCAGE_GLOBAL_MIN, sauf pour les IP qui ont
  présenté un code valide depuis CONFIANCE_HEURES : un inconnu ne peut pas bloquer les amis.
  Au plus ~2 400 essais par jour pour 31⁸ ≈ 8,5·10¹¹ codes possibles.
- Un code valide remet à zéro le compteur de son IP.
Toutes les tables sont plafonnées (SUIVI_MAX_ENTREES) : les entrées expirées sont purgées,
puis les plus anciennes retirées. Le plafond global reste la vraie borne, même si un attaquant
aux milliers d'IP fait sortir ses propres compteurs.
"""

import threading
import time
from collections import OrderedDict, deque
from collections.abc import Callable
from dataclasses import dataclass

FENETRE_GLOBALE_S = 3600


@dataclass(frozen=True)
class Seuils:
    max_ip: int = 10
    fenetre_s: float = 15 * 60
    blocage_s: float = 15 * 60
    max_global: int = 100
    blocage_global_s: float = 15 * 60
    confiance_s: float = 24 * 3600
    max_entrees: int = 10_000

    @classmethod
    def depuis(cls, parametres) -> "Seuils":
        return cls(
            max_ip=parametres.tentatives_max_ip,
            fenetre_s=parametres.tentatives_fenetre_min * 60,
            blocage_s=parametres.tentatives_blocage_min * 60,
            max_global=parametres.tentatives_max_global,
            blocage_global_s=parametres.tentatives_blocage_global_min * 60,
            confiance_s=parametres.confiance_heures * 3600,
            max_entrees=parametres.suivi_max_entrees,
        )


def ajouter_plafonne(table: OrderedDict, cle, valeur, max_entrees: int, expiree) -> None:
    """Insère ou rafraîchit `cle` en fin de table ; au-delà du plafond, purge les entrées
    expirées (expiree(valeur) vrai), puis retire les plus anciennes."""
    if cle in table:
        table.move_to_end(cle)
    elif len(table) >= max_entrees:
        for vieille in [c for c, v in table.items() if expiree(v)]:
            del table[vieille]
        while len(table) >= max_entrees:
            table.popitem(last=False)
    table[cle] = valeur


class Tentatives:
    def __init__(self, seuils: Seuils | None = None, horloge: Callable[[], float] = time.monotonic):
        self.seuils = seuils or Seuils()
        self.horloge = horloge
        self._verrou = threading.Lock()
        self._echecs: OrderedDict[str, deque[float]] = OrderedDict()
        self._bloquees: OrderedDict[str, float] = OrderedDict()  # IP -> fin du blocage
        self._confiance: OrderedDict[str, float] = OrderedDict()  # IP -> fin de la confiance
        self._echecs_globaux: deque[float] = deque(maxlen=max(self.seuils.max_global, 1))
        self.blocage_global_jusqua = 0.0

    def bloquee(self, ip: str) -> bool:
        """Vrai si les codes de cette IP doivent être refusés sans être vérifiés."""
        maintenant = self.horloge()
        with self._verrou:
            fin = self._bloquees.get(ip)
            if fin is not None:
                if fin > maintenant:
                    return True
                del self._bloquees[ip]
            if self.blocage_global_jusqua > maintenant:
                return self._confiance.get(ip, 0.0) <= maintenant
            return False

    def echec(self, ip: str) -> str | None:
        """Enregistre un code invalide ; renvoie « ip » ou « global » si un blocage commence."""
        s = self.seuils
        maintenant = self.horloge()
        with self._verrou:
            fenetre = self._echecs.get(ip) or deque()
            while fenetre and maintenant - fenetre[0] >= s.fenetre_s:
                fenetre.popleft()
            fenetre.append(maintenant)
            ajouter_plafonne(
                self._echecs,
                ip,
                fenetre,
                s.max_entrees,
                lambda f: not f or maintenant - f[-1] >= s.fenetre_s,
            )
            debut = None
            if len(fenetre) >= s.max_ip:
                fenetre.clear()
                ajouter_plafonne(
                    self._bloquees,
                    ip,
                    maintenant + s.blocage_s,
                    s.max_entrees,
                    lambda fin: fin <= maintenant,
                )
                debut = "ip"
            globaux = self._echecs_globaux
            globaux.append(maintenant)
            if (
                len(globaux) >= s.max_global
                and maintenant - globaux[0] < FENETRE_GLOBALE_S
                and self.blocage_global_jusqua <= maintenant
            ):
                self.blocage_global_jusqua = maintenant + s.blocage_global_s
                globaux.clear()
                debut = "global"
            return debut

    def succes(self, ip: str) -> None:
        """Code valide : compteur de l'IP remis à zéro, IP de confiance pour CONFIANCE_HEURES."""
        s = self.seuils
        maintenant = self.horloge()
        with self._verrou:
            self._echecs.pop(ip, None)
            ajouter_plafonne(
                self._confiance,
                ip,
                maintenant + s.confiance_s,
                s.max_entrees,
                lambda fin: fin <= maintenant,
            )

    def tailles(self) -> dict[str, int]:
        return {
            "echecs": len(self._echecs),
            "bloquees": len(self._bloquees),
            "confiance": len(self._confiance),
        }
