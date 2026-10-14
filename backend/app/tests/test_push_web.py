"""Notifications web (Web Push) : chiffrement, signature VAPID, abonnements, envoi par créneau."""

import asyncio
import base64
import json
import uuid
from datetime import UTC, date, datetime

import http_ece
import httpx
import pytest
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature
from fastapi.testclient import TestClient

from app.core.codes_acces import empreinte
from app.main import creer_app
from app.models import AbonnementPush
from app.services import mots, push_web


def _b64(octets: bytes) -> str:
    return base64.urlsafe_b64encode(octets).rstrip(b"=").decode()


class Navigateur:
    """Clés d'un navigateur abonné : il déchiffre les messages comme le ferait Safari."""

    def __init__(self, endpoint: str = "https://web.push.apple.com/abc"):
        self.cle = ec.generate_private_key(ec.SECP256R1())
        self.auth = b"0123456789abcdef"
        self.endpoint = endpoint

    def abonnement(self) -> dict:
        publique = self.cle.public_key().public_bytes(
            serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint
        )
        return {
            "endpoint": self.endpoint,
            "keys": {"p256dh": _b64(publique), "auth": _b64(self.auth)},
            "fuseau": "Europe/Paris",
        }

    def lire(self, corps: bytes) -> dict:
        clair = http_ece.decrypt(
            corps, private_key=self.cle, auth_secret=self.auth, version="aes128gcm"
        )
        return json.loads(clair)


def _verifier_jeton(jeton: str, cle_publique: str) -> dict:
    entete, charge, signature = jeton.split(".")
    brut = push_web.depuis_b64url(signature)
    der = encode_dss_signature(int.from_bytes(brut[:32], "big"), int.from_bytes(brut[32:], "big"))
    publique = ec.EllipticCurvePublicKey.from_encoded_point(
        ec.SECP256R1(), push_web.depuis_b64url(cle_publique)
    )
    publique.verify(der, f"{entete}.{charge}".encode(), ec.ECDSA(hashes.SHA256()))
    return json.loads(push_web.depuis_b64url(charge))


def _service(tmp_path, gestionnaire) -> push_web.PushWeb:
    http = httpx.AsyncClient(transport=httpx.MockTransport(gestionnaire))
    return push_web.PushWeb(str(tmp_path / "vapid.pem"), "https://exemple.org/", http)


def test_cle_creee_puis_relue(tmp_path):
    premier = push_web.PushWeb(str(tmp_path / "vapid.pem"), "https://exemple.org/", None)
    assert (tmp_path / "vapid.pem").exists()
    relu = push_web.PushWeb(str(tmp_path / "vapid.pem"), "https://exemple.org/", None)
    assert premier.cle_publique == relu.cle_publique
    assert len(push_web.depuis_b64url(premier.cle_publique)) == 65  # point non compressé
    assert push_web.PushWeb(None, "x", None).cle_publique is None


def test_message_chiffre_et_signe(tmp_path):
    navigateur = Navigateur()
    recus = []

    def recevoir(requete: httpx.Request) -> httpx.Response:
        recus.append(requete)
        return httpx.Response(201)

    push = _service(tmp_path, recevoir)
    abonnement = AbonnementPush(
        **{**navigateur.abonnement()["keys"], "endpoint": navigateur.endpoint}
    )
    donnees = {"titre": "lowkey — discrètement", "texte": "Argot", "mot_id": "x"}
    assert asyncio.run(push.envoyer(abonnement, donnees)) is True
    requete = recus[0]
    assert navigateur.lire(requete.content) == donnees
    assert requete.headers["content-encoding"] == "aes128gcm"
    assert int(requete.headers["ttl"]) > 0
    vapid = requete.headers["authorization"]
    jeton = vapid.split("t=")[1].split(",")[0]
    assert vapid.endswith(f"k={push.cle_publique}")
    charge = _verifier_jeton(jeton, push.cle_publique)
    assert charge["aud"] == "https://web.push.apple.com"
    assert charge["sub"] == "https://exemple.org/"


def test_abonnement_expire_ou_erreur(tmp_path):
    abonnement = AbonnementPush(**{**Navigateur().abonnement()["keys"], "endpoint": "https://p/x"})
    expire = _service(tmp_path, lambda r: httpx.Response(410))
    assert asyncio.run(expire.envoyer(abonnement, {"titre": "t"})) is False
    erreur = _service(tmp_path, lambda r: httpx.Response(500))
    assert asyncio.run(erreur.envoyer(abonnement, {"titre": "t"})) is None


@pytest.fixture
def app_push(parametres, services, base_vide, tmp_path):
    fichier = tmp_path / "codes.json"
    fichier.write_text(json.dumps({empreinte("LV-AAAA-BBBB"): "invite:mangala"}), encoding="utf-8")
    parametres.codes_acces_fichier = str(fichier)
    parametres.vapid_fichier = str(tmp_path / "vapid.pem")
    app = creer_app(parametres, services, demarrer_taches=False)
    recus: list[httpx.Request] = []

    def recevoir(requete: httpx.Request) -> httpx.Response:
        recus.append(requete)
        return httpx.Response(201)

    with TestClient(app, raise_server_exceptions=False) as client:
        app.state.push.http = httpx.AsyncClient(transport=httpx.MockTransport(recevoir))
        yield app, client, recus


def test_verification_du_code_pour_la_page_de_lancement(app_push):
    _, client, _ = app_push
    tunnel = {"Cf-Ray": "abc-CDG", "Content-Type": "text/plain"}
    bon = client.post("/api/acces/verifier", content="lv-aaaa-bbbb", headers=tunnel)
    assert bon.status_code == 200
    assert bon.headers["access-control-allow-origin"] == "*"
    assert bon.json()["valide"] is True and len(bon.json()["cle_push"]) > 80
    faux = client.post("/api/acces/verifier", content="LV-ZZZZ-ZZZZ", headers=tunnel)
    assert faux.json() == {"valide": False, "cle_push": None}
    # Les autres routes restent fermées au tunnel sans code.
    assert client.get("/api/notifications/cle", headers=tunnel).status_code == 401


def test_abonnement_essai_et_desabonnement(app_push):
    app, client, recus = app_push
    navigateur = Navigateur()
    assert client.get("/api/notifications/cle").json()["cle"] == app.state.push.cle_publique
    assert client.post("/api/notifications/essai").json()["envoyees"] == 0  # aucun abonné
    assert (
        client.post("/api/notifications/abonnements", json=navigateur.abonnement()).status_code
        == 204
    )
    # Le même navigateur qui se réabonne n'est compté qu'une fois.
    assert (
        client.post("/api/notifications/abonnements", json=navigateur.abonnement()).status_code
        == 204
    )
    with app.state.fabrique_sessions() as session:
        mot, _ = mots.creer_mot(session, uuid.uuid4(), "lowkey", date.today(), None)
        mot.traduction_fr = "discrètement"
        session.commit()
        mot_id = str(mot.id)
    essai = client.post("/api/notifications/essai").json()
    assert essai == {"envoyees": 1, "abonnements": 1, "mots": 1}
    assert navigateur.lire(recus[-1].content)["mot_id"] == mot_id
    retrait = {"endpoint": navigateur.endpoint}
    assert client.post("/api/notifications/desabonnements", json=retrait).status_code == 204
    assert client.post("/api/notifications/essai").json()["abonnements"] == 0
    mauvais = {**navigateur.abonnement(), "endpoint": "http://pas-https"}
    assert client.post("/api/notifications/abonnements", json=mauvais).status_code == 422


def test_un_envoi_par_creneau_a_l_heure_de_l_appareil(app_push):
    app, client, recus = app_push
    navigateur = Navigateur()
    client.post("/api/notifications/abonnements", json=navigateur.abonnement())
    client.put(
        "/api/reglages",
        json={**client.get("/api/reglages").json(), "intervalle_notifications_min": 45},
    )
    with app.state.fabrique_sessions() as session:
        mot, _ = mots.creer_mot(session, uuid.uuid4(), "vibe", date.today(), None)
        mot.traduction_fr = "ambiance"
        session.commit()
    deja: set = set()
    locataires, push = app.state.locataires, app.state.push
    # 9 h 45 à Paris (UTC+2 en octobre) : deuxième créneau de la plage 9 h – 21 h.
    a_l_heure = datetime(2026, 10, 14, 7, 45, 30, tzinfo=UTC)
    assert asyncio.run(push_web.notifier_abonnes(push, locataires, deja, a_l_heure, "UTC")) == 1
    assert asyncio.run(push_web.notifier_abonnes(push, locataires, deja, a_l_heure, "UTC")) == 0
    assert navigateur.lire(recus[-1].content)["titre"] == "vibe — ambiance"
    entre_deux = datetime(2026, 10, 14, 8, 0, 0, tzinfo=UTC)  # 10 h : pas un créneau
    assert asyncio.run(push_web.notifier_abonnes(push, locataires, deja, entre_deux, "UTC")) == 0
