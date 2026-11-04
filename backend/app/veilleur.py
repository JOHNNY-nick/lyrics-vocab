"""Veilleur : remplace le backend quand tout est coupé (Réglages → PC → Tout couper).

Très léger (pas de base, pas d'IA, pas de tâche de fond) ; écoute sur les mêmes ports que le
backend (8000 et PORT_PUBLIC), avec le même filtre des codes d'invitation. Il répond :
- /api/health : `arret: true` (et `pause: true` : l'application passe en consultation) ;
- /api/systeme : état, et `PUT {"arret": false}` (propriétaire) qui lance « Tout lancer » ;
- tout le reste de l'API : 503 `application_arretee` ;
- la PWA (STATIC_DIR), pour que l'iPhone affiche aussi le bouton.
Lancé par scripts/start_backend.ps1 quand etat/arret.json existe.

Usage (depuis backend/) : python -m app.veilleur
"""

import json
from collections.abc import Callable
from datetime import UTC, datetime
from pathlib import Path

import uvicorn
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse
from starlette.routing import Mount, Route
from starlette.staticfiles import StaticFiles

from app.core.codes_acces import (
    EN_TETE_CODE,
    EN_TETE_IDENTITE,
    AccesTunnelMiddleware,
    CodesAcces,
    par_internet,
)
from app.core.config import Parametres, obtenir_parametres
from app.services import alimentation
from app.version import VERSION

ARRETEE = {
    "code": "application_arretee",
    "message": "Le PC est arrêté : relance-le depuis Réglages → PC → Tout lancer.",
    "details": {},
}


def _apk(parametres: Parametres) -> dict | None:
    if not parametres.apk_dir:
        return None
    try:
        return json.loads((Path(parametres.apk_dir) / "version.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def est_proprietaire(request: Request) -> bool:
    """Même règle que routers/systeme.py, sans base : le PC, le compte Tailscale du
    propriétaire, ou son code d'invitation."""
    parametres: Parametres = request.app.state.parametres
    if par_internet(request.scope, parametres.port_public):
        login = request.app.state.codes.compte(request.headers.get(EN_TETE_CODE))
        if login is None:
            return False
    else:
        login = request.headers.get(EN_TETE_IDENTITE) or None
    proprietaire = parametres.proprietaire_login.strip().lower()
    return login is None or not proprietaire or login.strip().lower() == proprietaire


def _etat(request: Request) -> dict:
    return {
        "pause": True,
        "depuis": None,
        "arret": True,
        "demarrage": request.app.state.demarrage,
        "proprietaire": est_proprietaire(request),
    }


async def sante(request: Request) -> JSONResponse:
    parametres: Parametres = request.app.state.parametres
    return JSONResponse(
        {
            "status": "arrete",
            "version": VERSION,
            "version_client_min": parametres.version_client_min,
            "base": "indisponible",
            "ollama": "indisponible",
            "curseur": None,
            "heure_serveur": datetime.now(UTC).isoformat(timespec="seconds").replace("+00:00", "Z"),
            "alerte_disque": False,
            "apk": _apk(parametres),
            "pause": True,
            "arret": True,
            "demarrage": request.app.state.demarrage,
            # Rien n'est préparé : le backend n'est pas lancé (barre de relance de l'application).
            "preparation": {"ia": False, "modele": False, "en_cours": False},
            "derniere_sauvegarde": None,
            "alerte_sauvegarde": False,
        }
    )


async def systeme(request: Request) -> JSONResponse:
    if request.method == "GET":
        return JSONResponse(_etat(request))
    if not est_proprietaire(request):
        return JSONResponse(
            status_code=403,
            content={
                "code": "reserve_au_proprietaire",
                "message": "Seul le propriétaire du PC peut tout relancer.",
                "details": {},
            },
        )
    try:
        corps = await request.json()
    except ValueError:
        corps = None
    if not isinstance(corps, dict) or corps.get("arret") is not False:
        return JSONResponse(
            status_code=422,
            content={
                "code": "requete_invalide",
                "message": "Seule la relance est possible.",
                "details": {},
            },
        )
    if not request.app.state.demarrage:
        request.app.state.demarrage = bool(request.app.state.interrupteur("Demarrer"))
    return JSONResponse(status_code=202, content=_etat(request))


async def arretee(_request: Request) -> JSONResponse:
    return JSONResponse(status_code=503, content=ARRETEE)


def creer_veilleur(
    parametres: Parametres | None = None,
    interrupteur: Callable[[str], bool] | None = None,
) -> Starlette:
    parametres = parametres or obtenir_parametres()
    routes = [
        Route("/api/health", sante),
        Route("/api/systeme", systeme, methods=["GET", "PUT"]),
        Route(
            "/api/{chemin:path}",
            arretee,
            methods=["GET", "POST", "PUT", "PATCH", "DELETE"],
        ),
    ]
    if parametres.static_dir and Path(parametres.static_dir).is_dir():
        routes.append(Mount("/", StaticFiles(directory=parametres.static_dir, html=True)))
    app = Starlette(routes=routes)
    codes = CodesAcces(parametres.codes_acces_fichier)
    app.add_middleware(AccesTunnelMiddleware, codes=codes, port_public=parametres.port_public)
    app.state.parametres = parametres
    app.state.codes = codes
    app.state.demarrage = False
    app.state.interrupteur = interrupteur or alimentation.interrupteur(parametres)
    return app


def main() -> None:
    from app.serveur import HOTE, PORT_PRINCIPAL, ouvrir

    parametres = obtenir_parametres()
    sockets = [ouvrir(PORT_PRINCIPAL)]
    if parametres.port_public:
        sockets.append(ouvrir(parametres.port_public))
    config = uvicorn.Config(creer_veilleur(parametres), host=HOTE, port=PORT_PRINCIPAL)
    uvicorn.Server(config).run(sockets=sockets)


if __name__ == "__main__":
    main()
