"""Essais de code d'invitation depuis Internet : IP réelle, blocages, plafonds, journal d'accès."""

import json
from datetime import date

from fastapi.testclient import TestClient

from app.core.codes_acces import IP_INCONNUE, empreinte, ip_reelle
from app.core.logging import (
    configurer_journal_acces,
    journaliser_acces,
    purger_journal_acces,
)
from app.core.middleware import LimiteDebitMiddleware
from app.core.tentatives import Seuils, Tentatives
from app.main import creer_app

CODE = "LV-AAAA-BBBB"
FAUX = "LV-ZZZZ-ZZZZ"


class Horloge:
    def __init__(self) -> None:
        self.t = 1000.0

    def __call__(self) -> float:
        return self.t


def _scope(port: int, *entetes: tuple[str, str], hote: str = "127.0.0.1") -> dict:
    return {
        "type": "http",
        "client": (hote, 50000),
        "server": ("127.0.0.1", port),
        "headers": [(k.lower().encode(), v.encode()) for k, v in entetes],
    }


FUNNEL = ("Tailscale-Funnel-Request", "?1")
CF = ("Cf-Ray", "8a1b")


# --- IP réelle : un en-tête n'est cru que s'il vient du tunnel ------------------------------


def test_ip_funnel_derniere_valeur_de_x_forwarded_for():
    assert (
        ip_reelle(_scope(8001, FUNNEL, ("X-Forwarded-For", "203.0.113.7")), 8001) == "203.0.113.7"
    )
    # Valeur ajoutée par le client devant celle de Tailscale : ignorée.
    falsifie = _scope(8001, FUNNEL, ("X-Forwarded-For", "1.1.1.1, 203.0.113.7"))
    assert ip_reelle(falsifie, 8001) == "203.0.113.7"


def test_ip_cloudflare_cf_connecting_ip():
    assert ip_reelle(_scope(8001, CF, ("Cf-Connecting-IP", "198.51.100.9")), 8001) == "198.51.100.9"


def test_ip_en_tetes_falsifies_ignores():
    # Visiteur Funnel qui envoie un faux Cf-Connecting-IP : seule la voie Funnel compte.
    melange = _scope(
        8001, FUNNEL, CF, ("Cf-Connecting-IP", "1.1.1.1"), ("X-Forwarded-For", "203.0.113.7")
    )
    assert ip_reelle(melange, 8001) == "203.0.113.7"
    # Port local (PC, tailnet) : en-têtes d'IP jamais crus.
    assert ip_reelle(_scope(8000, FUNNEL, ("X-Forwarded-For", "1.1.1.1")), 8001) == "127.0.0.1"
    assert ip_reelle(_scope(8000, CF, ("Cf-Connecting-IP", "1.1.1.1")), 8001) == "127.0.0.1"
    # Port public mais connexion qui ne vient pas du PC : son adresse, pas l'en-tête.
    distante = _scope(8001, FUNNEL, ("X-Forwarded-For", "1.1.1.1"), hote="100.64.0.5")
    assert ip_reelle(distante, 8001) == "100.64.0.5"
    # Port public sans marque de tunnel, ou marque sans en-tête : compteur commun.
    assert ip_reelle(_scope(8001, ("X-Forwarded-For", "1.1.1.1")), 8001) == IP_INCONNUE
    assert ip_reelle(_scope(8001, FUNNEL), 8001) == IP_INCONNUE
    # Second port désactivé.
    assert ip_reelle(_scope(8001, FUNNEL, ("X-Forwarded-For", "1.1.1.1")), 0) == "127.0.0.1"


# --- Compteur d'essais --------------------------------------------------------------------


def test_blocage_par_ip_puis_levee():
    h = Horloge()
    t = Tentatives(Seuils(), horloge=h)
    for _ in range(9):
        assert t.echec("a") is None
    assert not t.bloquee("a")
    assert t.echec("a") == "ip"  # 10e échec
    assert t.bloquee("a") and not t.bloquee("b")
    h.t += 15 * 60 - 1
    assert t.bloquee("a")
    h.t += 1
    assert not t.bloquee("a")


def test_echecs_anciens_oublies_et_succes_remet_a_zero():
    h = Horloge()
    t = Tentatives(Seuils(), horloge=h)
    for _ in range(9):
        t.echec("a")
    h.t += 15 * 60  # fenêtre écoulée
    for _ in range(9):
        assert t.echec("a") is None
    t.succes("a")
    for _ in range(9):
        assert t.echec("a") is None
    assert not t.bloquee("a")


def test_plafond_global_epargne_les_ip_de_confiance():
    h = Horloge()
    t = Tentatives(Seuils(), horloge=h)
    t.succes("ami")
    debuts = [t.echec(f"10.0.{i // 250}.{i % 250}") for i in range(100)]
    assert debuts[-1] == "global" and "global" not in debuts[:-1]
    assert t.bloquee("inconnu") and t.bloquee("10.9.9.9")
    assert not t.bloquee("ami")
    h.t += 15 * 60
    assert not t.bloquee("inconnu")


def test_plafond_global_par_heure_seulement():
    h = Horloge()
    t = Tentatives(Seuils(), horloge=h)
    for i in range(99):
        t.echec(f"ip{i}")
    h.t += 3600  # le plus ancien sort de l'heure
    assert t.echec("ip-suivante") is None
    assert not t.bloquee("autre")


def test_confiance_expire():
    h = Horloge()
    t = Tentatives(Seuils(), horloge=h)
    t.succes("ami")
    h.t += 24 * 3600
    for i in range(100):
        t.echec(f"x{i}")
    assert t.bloquee("ami")


def test_tables_plafonnees():
    h = Horloge()
    t = Tentatives(Seuils(max_entrees=50, max_ip=2, max_global=10**9), horloge=h)
    for i in range(1000):
        t.echec(f"e{i}")
        t.echec(f"e{i}")  # bloquée
        t.succes(f"s{i}")
    assert all(n <= 50 for n in t.tailles().values())
    assert t.bloquee("e999")  # les plus récentes restent


# --- Limite de débit ---------------------------------------------------------------------


async def _ok(scope, receive, send):
    await send({"type": "http.response.start", "status": 200, "headers": []})
    await send({"type": "http.response.body", "body": b""})


def _statut(limite, scope) -> int:
    import asyncio

    statuts = []

    async def envoyer(message):
        if message["type"] == "http.response.start":
            statuts.append(message["status"])

    asyncio.run(limite(scope | {"path": "/api/reglages", "method": "GET"}, None, envoyer))
    return statuts[0]


def test_limite_debit_par_ip_reelle_depuis_internet():
    limite = LimiteDebitMiddleware(_ok, limite_par_minute=3, port_public=8001)
    statuts = [
        _statut(
            limite,
            _scope(
                8001, FUNNEL, ("X-Forwarded-For", "203.0.113.7"), ("X-Appareil-Id", f"faux-{i}")
            ),
        )
        for i in range(5)
    ]
    assert statuts == [200, 200, 200, 429, 429]  # changer d'appareil ne contourne pas
    autre = _scope(8001, FUNNEL, ("X-Forwarded-For", "203.0.113.8"))
    assert _statut(limite, autre) == 200


def test_limite_debit_table_plafonnee():
    h = Horloge()
    limite = LimiteDebitMiddleware(_ok, limite_par_minute=60, horloge=h, max_entrees=100)
    for i in range(2000):
        _statut(limite, _scope(8000, ("X-Appareil-Id", f"app-{i}")))
    assert len(limite.historique) <= 100


# --- Bout en bout : port public, voie Funnel ------------------------------------------------


def _app(parametres, services, tmp_path):
    fichier = tmp_path / "codes.json"
    fichier.write_text(json.dumps({empreinte(CODE): "invite:ami"}), encoding="utf-8")
    parametres.codes_acces_fichier = str(fichier)
    parametres.port_public = 8001
    return creer_app(parametres, services, demarrer_taches=False)


def _visiteur(ip: str, code: str | None = None) -> dict:
    entetes = {"Tailscale-Funnel-Request": "?1", "X-Forwarded-For": ip}
    if code:
        entetes["X-Code-Acces"] = code
    return entetes


def test_bout_en_bout_blocage_et_journal(parametres, services, base_vide, tmp_path):
    app = _app(parametres, services, tmp_path)
    with TestClient(
        app, base_url="http://testserver:8001", raise_server_exceptions=False
    ) as public:
        # Sans code : refusé, jamais compté.
        for _ in range(20):
            assert public.get("/api/reglages", headers=_visiteur("203.0.113.7")).status_code == 401
        statuts = [
            public.get("/api/reglages", headers=_visiteur("203.0.113.7", FAUX)).status_code
            for _ in range(10)
        ]
        assert statuts == [401] * 10
        # Bloquée : même le bon code est refusé sans être vérifié.
        bloque = public.get("/api/reglages", headers=_visiteur("203.0.113.7", CODE))
        assert bloque.status_code == 429 and bloque.json()["code"] == "trop_de_tentatives"
        # Une fausse IP placée devant celle de Tailscale ne débloque pas.
        ruse = _visiteur("1.2.3.4, 203.0.113.7", CODE)
        assert public.get("/api/reglages", headers=ruse).status_code == 429
        # Un autre visiteur n'est pas touché.
        assert (
            public.get("/api/reglages", headers=_visiteur("198.51.100.1", CODE)).status_code == 200
        )
        # Page de lancement : même compteur, réponse lisible par une autre origine.
        verif = public.post("/api/acces/verifier", content=CODE, headers=_visiteur("203.0.113.7"))
        assert verif.status_code == 429
        assert verif.headers["access-control-allow-origin"] == "*"
    lignes = [
        json.loads(ligne)
        for f in (tmp_path / "logs").glob("acces-*.jsonl")
        for ligne in f.read_text(encoding="utf-8").splitlines()
    ]
    evenements = [ligne["evenement"] for ligne in lignes]
    assert evenements.count("code_refuse") == 10
    assert "blocage_ip" in evenements and "code_bloque" in evenements
    assert {ligne.get("ip") for ligne in lignes} >= {"203.0.113.7"}
    tout = "".join(f.read_text(encoding="utf-8") for f in (tmp_path / "logs").glob("*"))
    assert CODE not in tout and FAUX not in tout  # jamais le code
    principal = (tmp_path / "logs" / "backend.jsonl").read_text(encoding="utf-8")
    assert "203.0.113.7" not in principal and "blocage_codes_acces" in principal


def test_verifier_compte_les_echecs(parametres, services, base_vide, tmp_path):
    app = _app(parametres, services, tmp_path)
    with TestClient(
        app, base_url="http://testserver:8001", raise_server_exceptions=False
    ) as public:
        visiteur = _visiteur("203.0.113.50")
        for _ in range(10):
            r = public.post("/api/acces/verifier", content=FAUX, headers=visiteur)
            assert r.status_code == 200 and r.json()["valide"] is False
        assert public.post("/api/acces/verifier", content=CODE, headers=visiteur).status_code == 429
        bon = public.post("/api/acces/verifier", content=CODE, headers=_visiteur("203.0.113.51"))
        assert bon.json()["valide"] is True
    # Depuis le PC (port local), la vérification n'est pas limitée.
    with TestClient(app, raise_server_exceptions=False) as local:
        for _ in range(15):
            assert local.post("/api/acces/verifier", content=FAUX).json()["valide"] is False
        assert local.post("/api/acces/verifier", content=CODE).json()["valide"] is True


# --- Journal d'accès : 30 jours au plus ----------------------------------------------------


def test_purge_du_journal_acces(tmp_path):
    aujourd_hui = date(2026, 12, 1)
    for jour in ("2026-11-01", "2026-11-02", "2026-12-01"):
        (tmp_path / f"acces-{jour}.jsonl").write_text("{}\n", encoding="utf-8")
    (tmp_path / "backend.jsonl").write_text("{}\n", encoding="utf-8")
    (tmp_path / "acces-notes.txt").write_text("x", encoding="utf-8")
    assert purger_journal_acces(tmp_path, 30, aujourd_hui) == 1
    restants = sorted(f.name for f in tmp_path.iterdir())
    # 2026-11-01 (30 jours) effacé ; 2026-11-02 (29 jours) gardé ; le reste intact.
    assert restants == [
        "acces-2026-11-02.jsonl",
        "acces-2026-12-01.jsonl",
        "acces-notes.txt",
        "backend.jsonl",
    ]
    assert purger_journal_acces(None, 30) == 0


def test_journal_acces_sans_dossier_et_sans_secret(tmp_path):
    configurer_journal_acces(None)
    journaliser_acces("code_refuse", ip="1.2.3.4")  # sans dossier : rien, sans erreur
    configurer_journal_acces(tmp_path)
    journaliser_acces("code_refuse", ip="1.2.3.4", code="LV-SECR-ET00")
    (fichier,) = tmp_path.glob("acces-*.jsonl")
    texte = fichier.read_text(encoding="utf-8")
    ligne = json.loads(texte)
    assert ligne["ip"] == "1.2.3.4" and "code" not in ligne and "LV-SECR-ET00" not in texte
    configurer_journal_acces(None)
