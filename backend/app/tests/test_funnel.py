"""Accès par Tailscale Funnel : tout ce qui arrive sur le port public exige un code."""

import json
import uuid

from fastapi.testclient import TestClient

from app.core.codes_acces import empreinte, par_internet
from app.main import creer_app

PROPRIETAIRE = "moi@example.com"


def test_port_public_ou_tunnel_reconnus():
    assert par_internet({"server": ("127.0.0.1", 8001), "headers": []}, 8001)
    assert not par_internet({"server": ("127.0.0.1", 8000), "headers": []}, 8001)
    assert par_internet({"server": ("127.0.0.1", 8000), "headers": [(b"Cf-Ray", b"x")]}, 8001)
    assert not par_internet({"server": ("127.0.0.1", 8001), "headers": []}, 0)  # désactivé


def test_funnel_code_obligatoire_et_identite_tailscale_ignoree(
    parametres, services, base_vide, tmp_path
):
    fichier = tmp_path / "codes.json"
    fichier.write_text(json.dumps({empreinte("LV-AAAA-BBBB"): "invite:mangala"}), encoding="utf-8")
    parametres.proprietaire_login = PROPRIETAIRE
    parametres.codes_acces_fichier = str(fichier)
    parametres.port_public = 8001
    app = creer_app(parametres, services, demarrer_taches=False)
    with TestClient(app, raise_server_exceptions=False) as local:
        public = TestClient(app, base_url="http://testserver:8001", raise_server_exceptions=False)
        try:
            # Bibliothèque du propriétaire, par le port local.
            cree = local.post("/api/mots", json={"id": str(uuid.uuid4()), "terme": "lowkey"})
            assert cree.status_code in (200, 201)
            assert public.get("/api/health").status_code == 200
            refuse = public.get("/api/mots")
            assert refuse.status_code == 401 and refuse.json()["code"] == "code_acces_requis"
            # Un visiteur qui se fait passer pour le propriétaire n'obtient rien.
            usurpe = public.get("/api/mots", headers={"Tailscale-User-Login": PROPRIETAIRE})
            assert usurpe.status_code == 401
            assert public.get("/admin").status_code == 403
            ami = {"X-Code-Acces": "LV-AAAA-BBBB"}
            assert public.get("/api/mots", headers=ami).json()["total"] == 0  # sa propre base
            verif = public.post("/api/acces/verifier", content="LV-AAAA-BBBB")
            assert verif.json()["valide"] is True
            assert local.get("/api/mots").json()["total"] == 1  # le propriétaire, inchangé
        finally:
            app.state.locataires.fermer_bases_de_test()
