"""Relance du PC : préparation de l'IA (barre de relance), ordre de la file d'enrichissement et
recherches LRCLIB limitées (rafale de 429 au redémarrage du 2026-11-04)."""

import asyncio
import json
import uuid

import httpx
import pytest
from fastapi.testclient import TestClient

from app.core.errors import ServiceIndisponible
from app.core.resilience import Disjoncteur
from app.services.enrichissement import GestionnaireEnrichissement
from app.services.lrclib_client import RECHERCHES_SIMULTANEES, LrclibClient
from app.services.ollama_client import OllamaClient
from app.services.preparation import Preparation, preparer
from app.tests.doubles import CompteurMemoire, FauxOllama
from app.veilleur import creer_veilleur


async def _sans_pause(_: float) -> None:
    return None


def _http(gestionnaire) -> httpx.AsyncClient:
    return httpx.AsyncClient(transport=httpx.MockTransport(gestionnaire))


class OllamaQuiDemarre(FauxOllama):
    """Ollama joignable seulement après [essais] vérifications (il démarre avec le backend)."""

    def __init__(self, essais: int, **kwargs) -> None:
        super().__init__(compteur=CompteurMemoire(), **kwargs)
        self.essais = essais
        self.verifications = 0

    async def disponible(self, forcer: bool = False) -> bool:
        assert forcer  # le cache de 60 s garderait l'état « indisponible » du démarrage
        self.verifications += 1
        return self.verifications > self.essais and not self.panne


def test_preparation_attend_l_ia_puis_charge_le_modele():
    ollama = OllamaQuiDemarre(essais=3)
    preparation = Preparation()
    assert preparation.etat() == {"ia": False, "modele": False, "en_cours": True}
    asyncio.run(preparer(preparation, ollama, dormir=_sans_pause))
    assert ollama.verifications == 4 and ollama.charge == 1
    assert preparation.etat() == {"ia": True, "modele": True, "en_cours": False}


def test_preparation_se_termine_sans_ia():
    instant = {"t": 0.0}

    async def avancer(secondes: float) -> None:
        instant["t"] += secondes

    ollama = OllamaQuiDemarre(essais=1000)
    preparation = Preparation()
    asyncio.run(
        preparer(
            preparation, ollama, dormir=avancer, horloge=lambda: instant["t"], attente_max_s=10
        )
    )
    # L'application ne reste pas bloquée : la préparation finit, IA non prête.
    assert preparation.etat() == {"ia": False, "modele": False, "en_cours": False}
    assert ollama.charge == 0


def test_preparation_en_pause_ne_lance_pas_l_ia():
    ollama = FauxOllama(compteur=CompteurMemoire(), en_pause=True)
    preparation = Preparation()
    asyncio.run(preparer(preparation, ollama, dormir=_sans_pause))
    assert preparation.etat() == {"ia": False, "modele": False, "en_cours": False}
    assert ollama.charge == 0


def test_chargement_du_modele_sans_prompt():
    corps = {}

    def repondre(requete: httpx.Request) -> httpx.Response:
        corps.update(json.loads(requete.content))
        return httpx.Response(200, json={"done": True})

    client = OllamaClient(
        _http(repondre), "http://127.0.0.1:11434", "llama3.1:8b", CompteurMemoire()
    )
    assert asyncio.run(client.charger()) is True
    assert corps == {"model": "llama3.1:8b", "keep_alive": "60m"}
    assert client.etat_en_cache() is True


def test_chargement_du_modele_en_panne():
    def repondre(_: httpx.Request) -> httpx.Response:
        raise httpx.ConnectError("refusé")

    client = OllamaClient(_http(repondre), "http://127.0.0.1:11434", "m", CompteurMemoire())
    assert asyncio.run(client.charger()) is False


def test_disponible_force_ignore_le_cache():
    etat = {"ok": False}

    def repondre(_: httpx.Request) -> httpx.Response:
        return httpx.Response(200 if etat["ok"] else 503)

    client = OllamaClient(_http(repondre), "http://127.0.0.1:11434", "m", CompteurMemoire())
    assert asyncio.run(client.disponible()) is False
    etat["ok"] = True
    assert asyncio.run(client.disponible()) is False  # cache de 60 s
    assert asyncio.run(client.disponible(forcer=True)) is True


def test_sante_publie_la_preparation(client):
    assert client.get("/api/health").json()["preparation"] == {
        "ia": False,
        "modele": False,
        "en_cours": False,
    }
    client.app.state.preparation = Preparation()
    assert client.get("/api/health").json()["preparation"]["en_cours"] is True


def test_veilleur_publie_une_preparation_vide(parametres):
    parametres.static_dir = None
    with TestClient(creer_veilleur(parametres, lambda _action: True)) as client:
        assert client.get("/api/health").json()["preparation"] == {
            "ia": False,
            "modele": False,
            "en_cours": False,
        }


def test_mot_de_l_utilisateur_passe_avant_les_reprises(services):
    async def scenario() -> list[uuid.UUID]:
        gestion = GestionnaireEnrichissement(services)
        reprises = [uuid.uuid4() for _ in range(3)]
        for mot_id in reprises:
            assert gestion.soumettre(mot_id, reprise=True)
        nouveau = uuid.uuid4()
        assert gestion.soumettre(nouveau)
        ordre = []
        while not gestion.file.empty():
            ordre.append((await gestion.file.get())[2])
        return [nouveau, *reprises], ordre

    attendu, ordre = asyncio.run(scenario())
    assert ordre == attendu


def _lrclib(gestionnaire, disjoncteur: Disjoncteur | None = None) -> LrclibClient:
    return LrclibClient(
        _http(gestionnaire),
        CompteurMemoire(),
        disjoncteur or Disjoncteur("lrclib", 5, 5),
        dormir=_sans_pause,
    )


def test_lrclib_limite_les_recherches_simultanees():
    etat = {"en_cours": 0, "max": 0}

    async def scenario() -> None:
        async def repondre(_: httpx.Request) -> httpx.Response:
            etat["en_cours"] += 1
            etat["max"] = max(etat["max"], etat["en_cours"])
            await asyncio.sleep(0.01)
            etat["en_cours"] -= 1
            return httpx.Response(200, json=[])

        client = _lrclib(repondre)
        await asyncio.gather(*(client.morceaux_artiste(f"A{i}", None, 5) for i in range(12)))

    asyncio.run(scenario())
    assert etat["max"] == RECHERCHES_SIMULTANEES


def test_lrclib_429_ne_coupe_pas_la_source():
    disjoncteur = Disjoncteur("lrclib", 5, 5)
    client = _lrclib(lambda _r: httpx.Response(429), disjoncteur)
    for _ in range(6):
        with pytest.raises(ServiceIndisponible):
            asyncio.run(client.morceaux_artiste("Adele", None, 5))
    # Le service a répondu « ralentis » : les mots suivants peuvent encore chercher.
    assert disjoncteur.autoriser() and disjoncteur.echecs == 0


def test_lrclib_panne_ouvre_toujours_le_disjoncteur():
    disjoncteur = Disjoncteur("lrclib", 5, 5)
    client = _lrclib(lambda _r: httpx.Response(503), disjoncteur)
    for _ in range(5):
        with pytest.raises(ServiceIndisponible):
            asyncio.run(client.morceaux_artiste("Adele", None, 5))
    assert not disjoncteur.autoriser()
