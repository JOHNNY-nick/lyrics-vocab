"""Mode pause du PC : l'IA s'arrête, l'application reste consultable."""

import asyncio
import json
import uuid
from datetime import date

from fastapi.testclient import TestClient

from app.core.codes_acces import empreinte
from app.main import creer_app
from app.models import Mot
from app.services import enrichissement, mots, pause
from app.tests.doubles import FauxOllama


def _ajouter(client, terme: str, **entetes):
    return client.post("/api/mots", json={"id": str(uuid.uuid4()), "terme": terme}, headers=entetes)


def test_pause_puis_reprise(parametres, services, base_vide, tmp_path):
    parametres.pause_fichier = str(tmp_path / "etat" / "pause.json")
    app = creer_app(parametres, services, demarrer_taches=False)
    with TestClient(app, raise_server_exceptions=False) as client:
        assert client.get("/api/systeme").json() == {
            "pause": False,
            "depuis": None,
            "arret": False,
            "proprietaire": True,
        }
        mot = _ajouter(client, "lowkey").json()
        en_pause = client.put("/api/systeme", json={"pause": True}).json()
        assert en_pause["pause"] is True and en_pause["depuis"]
        assert services.ollama.en_pause and services.ollama.decharge == 1
        assert (tmp_path / "etat" / "pause.json").exists()
        assert client.get("/api/health").json()["pause"] is True
        # Consultation : oui. Ajout et exercices : non.
        assert client.get("/api/mots").json()["total"] == 1
        assert client.get(f"/api/mots/{mot['id']}").status_code == 200
        refus = _ajouter(client, "vibe")
        assert refus.status_code == 503 and refus.json()["code"] == "application_en_pause"
        exercice = client.post("/api/exercices", json={"mot_id": mot["id"]})
        assert exercice.status_code == 503
        # Reprise.
        assert client.put("/api/systeme", json={"pause": False}).json()["pause"] is False
        assert not services.ollama.en_pause
        assert not (tmp_path / "etat" / "pause.json").exists()
        assert _ajouter(client, "vibe").status_code == 201
        assert client.get("/api/health").json()["pause"] is False


def test_pause_gardee_apres_redemarrage(tmp_path):
    fichier = tmp_path / "pause.json"
    ollama = FauxOllama(compteur=None)
    asyncio.run(pause.Pause(str(fichier), ollama, gerer_processus=False).activer())
    relue = pause.Pause(str(fichier), FauxOllama(compteur=None), gerer_processus=False)
    assert relue.active and relue.ollama.en_pause


def test_seul_le_proprietaire_bascule(parametres, services, base_vide, tmp_path):
    fichier = tmp_path / "codes.json"
    fichier.write_text(
        json.dumps(
            {empreinte("LV-AAAA-BBBB"): "invite:mangala", empreinte("LV-MOI1-MOI2"): "moi@x"}
        ),
        encoding="utf-8",
    )
    parametres.proprietaire_login = "moi@x"
    parametres.codes_acces_fichier = str(fichier)
    app = creer_app(parametres, services, demarrer_taches=False)
    ami = {"Cf-Ray": "x", "X-Code-Acces": "LV-AAAA-BBBB"}
    moi = {"Cf-Ray": "x", "X-Code-Acces": "LV-MOI1-MOI2"}
    with TestClient(app, raise_server_exceptions=False) as client:
        try:
            assert client.get("/api/systeme", headers=ami).json()["proprietaire"] is False
            refuse = client.put("/api/systeme", json={"pause": True}, headers=ami)
            assert refuse.status_code == 403
            assert client.get("/api/systeme", headers=moi).json()["proprietaire"] is True
            assert client.put("/api/systeme", json={"pause": True}, headers=moi).status_code == 200
            # L'ami voit la pause (bandeau) et ne peut plus ajouter de mots.
            assert client.get("/api/health", headers={"Cf-Ray": "x"}).json()["pause"] is True
            assert _ajouter(client, "vibe", **ami).status_code == 503
        finally:
            app.state.locataires.fermer_bases_de_test()


def test_enrichissement_attend_la_reprise(services, fabrique, monkeypatch):
    monkeypatch.setattr(enrichissement, "ATTENTE_PAUSE_S", 0.01)
    with fabrique() as session:
        mot, _ = mots.creer_mot(session, uuid.uuid4(), "lowkey", date.today(), None)
        session.commit()
        mot_id = mot.id
    services.ollama.en_pause = True

    async def scenario():
        gestion = enrichissement.GestionnaireEnrichissement(services)
        gestion.demarrer()
        gestion.soumettre(mot_id)
        await asyncio.sleep(0.1)
        with fabrique() as session:
            assert session.get(Mot, mot_id).statut_enrichissement == "en_attente"  # rien n'a bougé
        services.ollama.en_pause = False
        await asyncio.wait_for(gestion.file.join(), 10)
        await gestion.arreter()

    asyncio.run(scenario())
    with fabrique() as session:
        assert session.get(Mot, mot_id).statut_enrichissement != "en_attente"
