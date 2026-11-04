"""Préparation du PC après un démarrage du backend (barre de relance de l'application).

Ollama démarre en même temps que le backend (scripts/start_backend.ps1) et charge son modèle
(environ 5 Go) à la première demande : sans préparation, le serveur répond alors que le premier
mot ajouté échoue ou attend. Ici, le backend attend qu'Ollama réponde, puis charge le modèle ;
/api/health publie l'étape atteinte, et l'application n'annonce « Tout est prêt » qu'à la fin.
Les fiches en attente ne reprennent qu'ensuite (main.py), pour ne pas gêner ce chargement.
"""

import asyncio
import time
from collections.abc import Awaitable, Callable

from app.core.logging import journaliser

ATTENTE_IA_MAX_S = 120
INTERVALLE_S = 2


class Preparation:
    """Étapes franchies depuis le démarrage : IA joignable, modèle chargé, préparation finie."""

    def __init__(self, en_cours: bool = True) -> None:
        self.ia = False
        self.modele = False
        self.en_cours = en_cours

    def etat(self) -> dict:
        return {"ia": self.ia, "modele": self.modele, "en_cours": self.en_cours}


async def preparer(
    preparation: Preparation,
    ollama,
    dormir: Callable[[float], Awaitable[None]] = asyncio.sleep,
    horloge: Callable[[], float] = time.monotonic,
    attente_max_s: float = ATTENTE_IA_MAX_S,
) -> None:
    """Attend Ollama (au plus [attente_max_s]) puis charge le modèle ; rien en mode pause.
    Quoi qu'il arrive, la préparation se termine : l'application ne reste pas bloquée."""
    debut = horloge()
    try:
        while not ollama.en_pause and not await ollama.disponible(forcer=True):
            if horloge() - debut >= attente_max_s:
                return
            await dormir(INTERVALLE_S)
        if ollama.en_pause:
            return
        preparation.ia = True
        preparation.modele = await ollama.charger()
    finally:
        preparation.en_cours = False
        journaliser(
            "preparation_terminee",
            "info" if preparation.modele or ollama.en_pause else "avertissement",
            ia=preparation.ia,
            modele=preparation.modele,
            duree_ms=round((horloge() - debut) * 1000),
        )
