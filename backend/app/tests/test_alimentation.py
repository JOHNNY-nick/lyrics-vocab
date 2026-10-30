"""Tout couper (backend) et tout lancer (veilleur) : Réglages → PC, propriétaire seulement."""

import json

from fastapi.testclient import TestClient

from app.core.codes_acces import empreinte
from app.main import creer_app
from app.services import alimentation
from app.veilleur import creer_veilleur

AMI = {"Cf-Ray": "x", "X-Code-Acces": "LV-AAAA-BBBB"}
MOI = {"Cf-Ray": "x", "X-Code-Acces": "LV-MOI1-MOI2"}


def _codes(parametres, tmp_path) -> None:
    fichier = tmp_path / "codes.json"
    fichier.write_text(
        json.dumps(
            {empreinte("LV-AAAA-BBBB"): "invite:mangala", empreinte("LV-MOI1-MOI2"): "moi@x"}
        ),
        encoding="utf-8",
    )
    parametres.proprietaire_login = "moi@x"
    parametres.codes_acces_fichier = str(fichier)


def test_tout_couper_lance_le_script_d_arret(parametres, services, base_vide, tmp_path):
    _codes(parametres, tmp_path)
    app = creer_app(parametres, services, demarrer_taches=False)
    actions = []
    with TestClient(app, raise_server_exceptions=False) as client:
        try:
            app.state.interrupteur = lambda action: actions.append(action) or True
            assert client.get("/api/health").json()["arret"] is False
            assert client.get("/api/systeme").json()["arret"] is False
            # Un ami ne coupe rien.
            assert client.put("/api/systeme", json={"arret": True}, headers=AMI).status_code == 403
            assert actions == []
            reponse = client.put("/api/systeme", json={"arret": True}, headers=MOI)
            assert reponse.status_code == 202 and reponse.json()["arret"] is True
            assert actions == ["Arreter"]
            # Champ inconnu : refusé, comme avant.
            assert client.put("/api/systeme", json={"tout": True}).status_code == 422
        finally:
            app.state.locataires.fermer_bases_de_test()


def test_veilleur_repond_arrete_et_relance_une_fois(parametres, tmp_path):
    _codes(parametres, tmp_path)
    parametres.static_dir = None
    actions = []
    app = creer_veilleur(parametres, lambda action: actions.append(action) or True)
    with TestClient(app) as client:
        sante = client.get("/api/health").json()
        assert sante["arret"] is True and sante["pause"] is True and sante["status"] == "arrete"
        # Le tunnel sans code : la santé seulement.
        assert client.get("/api/health", headers={"Cf-Ray": "x"}).status_code == 200
        assert client.get("/api/systeme", headers={"Cf-Ray": "x"}).status_code == 401
        # Le reste de l'API : indisponible tant que tout est coupé.
        refus = client.get("/api/mots", headers=MOI)
        assert refus.status_code == 503 and refus.json()["code"] == "application_arretee"
        assert client.get("/api/systeme", headers=AMI).json()["proprietaire"] is False
        assert client.put("/api/systeme", json={"arret": False}, headers=AMI).status_code == 403
        assert client.put("/api/systeme", json={"arret": True}, headers=MOI).status_code == 422
        assert actions == []
        premiere = client.put("/api/systeme", json={"arret": False}, headers=MOI)
        assert premiere.status_code == 202 and premiere.json()["demarrage"] is True
        client.put("/api/systeme", json={"arret": False})
        assert actions == ["Demarrer"]  # un seul lancement
        assert client.get("/api/health").json()["demarrage"] is True


def test_fichier_arret_a_cote_du_fichier_de_pause(parametres):
    parametres.pause_fichier = "C:/lyrics-vocab/etat/pause.json"
    assert str(alimentation.fichier_arret(parametres)).replace("\\", "/") == (
        "C:/lyrics-vocab/etat/arret.json"
    )
    parametres.pause_fichier = None
    assert alimentation.fichier_arret(parametres) is None
