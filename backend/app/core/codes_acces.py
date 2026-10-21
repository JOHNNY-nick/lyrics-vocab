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


def requete_par_internet(request) -> bool:
    parametres = getattr(request.app.state, "parametres", None)
    return par_internet(request.scope, getattr(parametres, "port_public", 0))


class AccesTunnelMiddleware:
    """Refuse l'API aux requêtes venues d'Internet sans code d'invitation valide (401)."""

    def __init__(self, app: ASGIApp, codes: CodesAcces, port_public: int = 0) -> None:
        self.app = app
        self.codes = codes
        self.port_public = port_public

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return
        chemin = scope["path"]
        valeurs = entetes(scope)
        if (
            par_internet(scope, self.port_public)
            and chemin.startswith(PREFIXES_PROTEGES)
            and chemin not in CHEMINS_LIBRES
            and self.codes.compte(valeurs.get(EN_TETE_CODE)) is None
        ):
            corps = json.dumps(
                {
                    "code": "code_acces_requis",
                    "message": "Code d'invitation requis ou invalide.",
                    "details": {},
                }
            ).encode()
            await send(
                {
                    "type": "http.response.start",
                    "status": 401,
                    "headers": [
                        (b"content-type", b"application/json"),
                        (b"content-length", str(len(corps)).encode()),
                    ],
                }
            )
            await send({"type": "http.response.body", "body": corps})
            return
        await self.app(scope, receive, send)
