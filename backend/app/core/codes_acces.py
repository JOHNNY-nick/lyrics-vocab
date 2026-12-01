"""Accès depuis Internet : un code d'invitation par ami.

Deux voies publiques, qui arrivent toutes deux sur le port public du backend (PORT_PUBLIC,
8001 ; le PC lui-même reste sur le port 8000) :
- Tailscale Funnel sur le port 443 (`tailscale funnel --bg --https=443 http://127.0.0.1:8001`) :
  une seule adresse, https://<pc>.<tailnet>.ts.net, pour Internet et pour le tailnet ;
- le tunnel Cloudflare (trycloudflare), en secours ; ses requêtes portent l'en-tête Cf-Ray.

Sur le port public, un code d'invitation (en-tête X-Code-Acces) est exigé, sauf pour une requête
qui porte une identité Tailscale (Tailscale-User-Login) sans marque Funnel ni Cf-Ray : un
appareil du tailnet. Vérifié le 2026-10-21 : `tailscale serve`/`funnel` efface les en-têtes
Tailscale-* envoyés par le client, ajoute Tailscale-Funnel-Request: ?1 aux visiteurs d'Internet
et la vraie identité aux appareils du tailnet. Toute requête sans identité certaine est
traitée comme venue d'Internet : en cas de doute, un code est demandé, jamais l'accès donné.
Le code désigne le compte, donc la base, de l'ami ; les codes sont créés par
scripts/utilisateurs.py et stockés hachés (SHA-256) hors du dépôt.
"""

import hashlib
import json
import os
import secrets
from pathlib import Path

from starlette.types import ASGIApp, Receive, Scope, Send

from app.core.logging import journaliser, journaliser_acces
from app.core.tentatives import Tentatives

EN_TETE_TUNNEL = "cf-ray"
EN_TETE_FUNNEL = "tailscale-funnel-request"
EN_TETE_IDENTITE = "tailscale-user-login"
EN_TETE_CODE = "x-code-acces"
# Sans code : savoir que le serveur répond, vérifier un code (page de lancement iPhone).
CHEMINS_LIBRES = ("/api/health", "/api/acces/verifier")
PREFIXES_PROTEGES = ("/api/", "/docs", "/openapi.json")


def empreinte(code: str) -> str:
    return hashlib.sha256(code.strip().upper().encode()).hexdigest()


ALPHABET_CODES = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"  # sans 0/O, 1/I/L


def nouveau_code() -> str:
    corps = "".join(secrets.choice(ALPHABET_CODES) for _ in range(8))
    return f"LV-{corps[:4]}-{corps[4:]}"


def lire_codes(fichier: str) -> dict[str, str]:
    chemin = Path(fichier)
    return json.loads(chemin.read_text(encoding="utf-8")) if chemin.exists() else {}


def ecrire_codes(fichier: str, codes: dict[str, str]) -> None:
    chemin = Path(fichier)
    chemin.parent.mkdir(parents=True, exist_ok=True)
    chemin.write_text(json.dumps(codes, indent=2), encoding="utf-8")


def compte_invite(prenom: str) -> str:
    return f"invite:{prenom.strip().lower()}"


class CodesAcces:
    """Fichier {empreinte du code: compte}, relu quand il change."""

    def __init__(self, fichier: str | None):
        self.fichier = Path(fichier) if fichier else None
        self._date: float | None = None
        self._codes: dict[str, str] = {}

    def compte(self, code: str | None) -> str | None:
        if not code or self.fichier is None:
            return None
        try:
            date = os.path.getmtime(self.fichier)
        except OSError:
            return None
        if date != self._date:
            try:
                self._codes = json.loads(self.fichier.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                self._codes = {}
            self._date = date
        return self._codes.get(empreinte(code))


def entetes(scope: Scope) -> dict[str, str]:
    return {k.decode("latin-1").lower(): v.decode("latin-1") for k, v in scope["headers"]}


def par_internet(scope: Scope, port_public: int = 0) -> bool:
    """Requête venue d'Internet (un code est exigé) : tunnel Cloudflare, visiteur Funnel, ou
    toute requête du port public sans identité Tailscale."""
    noms = {cle.decode("latin-1").lower() for cle, _ in scope["headers"]}
    if EN_TETE_TUNNEL in noms or EN_TETE_FUNNEL in noms:
        return True
    serveur = scope.get("server")
    if port_public and serveur and serveur[1] == port_public:
        return EN_TETE_IDENTITE not in noms
    return False


# Hôtes de la connexion TCP quand la requête vient d'un processus du PC (tailscaled, cloudflared) ;
# « testclient » : client des tests automatiques (jamais vu en production).
HOTES_BOUCLE = {"127.0.0.1", "::1", "testclient"}
EN_TETE_IP_FUNNEL = "x-forwarded-for"
EN_TETE_IP_CLOUDFLARE = "cf-connecting-ip"
IP_INCONNUE = "inconnue"


def ip_reelle(scope: Scope, port_public: int = 0) -> str:
    """Adresse IP du visiteur, pour compter ses essais de code.

    Un en-tête d'IP n'est cru que s'il a été posé par un tunnel : la requête doit arriver sur
    le port public depuis le PC lui-même (seuls tailscaled et cloudflared y écoutent).
    - Funnel (marque Tailscale-Funnel-Request, que Tailscale efface chez le client puis pose
      lui-même) : dernière valeur de X-Forwarded-For, celle qu'ajoute Tailscale ; les valeurs
      précédentes éventuelles viennent du client et sont ignorées.
    - Cloudflare (Cf-Ray sans marque Funnel) : Cf-Connecting-IP, réécrit par Cloudflare.
    Un visiteur Funnel qui enverrait un faux Cf-Connecting-IP porte la marque Funnel : son en-tête
    est ignoré. Sans en-tête attendu : « inconnue » (compteur commun, plafond global).
    Hors port public : l'adresse de la connexion elle-même."""
    client = scope.get("client")
    hote = client[0] if client else None
    serveur = scope.get("server")
    par_tunnel = bool(
        port_public and serveur and serveur[1] == port_public and hote in HOTES_BOUCLE
    )
    if not par_tunnel:
        return hote or IP_INCONNUE
    valeurs = entetes(scope)
    if EN_TETE_FUNNEL in valeurs:
        transmise = valeurs.get(EN_TETE_IP_FUNNEL, "").split(",")[-1].strip()
    elif EN_TETE_TUNNEL in valeurs:
        transmise = valeurs.get(EN_TETE_IP_CLOUDFLARE, "").strip()
    else:
        transmise = ""
    return transmise[:64] or IP_INCONNUE


def requete_par_internet(request) -> bool:
    parametres = getattr(request.app.state, "parametres", None)
    return par_internet(request.scope, getattr(parametres, "port_public", 0))


TROP_DE_TENTATIVES = {
    "code": "trop_de_tentatives",
    "message": "Trop d'essais de code. Réessaie dans un quart d'heure.",
    "details": {},
}


def verifier_avec_limite(
    codes: CodesAcces, tentatives: Tentatives, ip: str, code: str | None, chemin: str
) -> str | None | bool:
    """Code présenté depuis Internet : False si l'IP est bloquée (code non vérifié), le compte
    si le code est valide, None sinon (échec compté et journalisé, sans le code)."""
    if tentatives.bloquee(ip):
        journaliser_acces("code_bloque", ip=ip, chemin=chemin)
        return False
    compte = codes.compte(code)
    if compte is not None:
        tentatives.succes(ip)
        return compte
    blocage = tentatives.echec(ip)
    journaliser_acces("code_refuse", ip=ip, chemin=chemin)
    if blocage:
        journaliser_acces("blocage_" + blocage, ip=ip)
        # Journal principal (sans IP) : visible dans les contrôles habituels.
        journaliser("blocage_codes_acces", "avertissement", portee=blocage)
    return None


async def _repondre(send: Send, statut: int, donnees: dict) -> None:
    corps = json.dumps(donnees, ensure_ascii=False).encode()
    await send(
        {
            "type": "http.response.start",
            "status": statut,
            "headers": [
                (b"content-type", b"application/json; charset=utf-8"),
                (b"content-length", str(len(corps)).encode()),
            ],
        }
    )
    await send({"type": "http.response.body", "body": corps})


class AccesTunnelMiddleware:
    """Refuse l'API aux requêtes venues d'Internet sans code d'invitation valide (401), et
    refuse sans vérifier les codes d'une IP qui en a trop essayé (429, voir tentatives.py)."""

    def __init__(
        self,
        app: ASGIApp,
        codes: CodesAcces,
        port_public: int = 0,
        tentatives: Tentatives | None = None,
    ) -> None:
        self.app = app
        self.codes = codes
        self.port_public = port_public
        self.tentatives = tentatives or Tentatives()

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        chemin = scope["path"]
        if (
            par_internet(scope, self.port_public)
            and chemin.startswith(PREFIXES_PROTEGES)
            and chemin not in CHEMINS_LIBRES
        ):
            code = entetes(scope).get(EN_TETE_CODE)
            if not code:  # sans code : refusé, mais pas compté comme un essai
                resultat = None
            else:
                ip = ip_reelle(scope, self.port_public)
                resultat = verifier_avec_limite(self.codes, self.tentatives, ip, code, chemin)
            if resultat is False:
                await _repondre(send, 429, TROP_DE_TENTATIVES)
                return
            if resultat is None:
                await _repondre(
                    send,
                    401,
                    {
                        "code": "code_acces_requis",
                        "message": "Code d'invitation requis ou invalide.",
                        "details": {},
                    },
                )
                return
        await self.app(scope, receive, send)
