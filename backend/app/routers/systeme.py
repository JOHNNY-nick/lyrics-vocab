"""État du PC (tous) ; mode pause et « Tout couper » (propriétaire seulement)."""

from fastapi import APIRouter, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict

from app.core.errors import ErreurApi
from app.core.locataires import COMPTE_ANONYME, compte

routeur = APIRouter(prefix="/api", tags=["système"])


class AccesRefuse(ErreurApi):
    code, statut_http = "reserve_au_proprietaire", 403
    message_defaut = "Seul le propriétaire du PC peut mettre l'application en pause."


class Bascule(BaseModel):
    """`pause` : mode pause (IA seule) ; `arret: true` : tout couper (voir alimentation.py)."""

    model_config = ConfigDict(extra="forbid")
    pause: bool | None = None
    arret: bool | None = None


def est_proprietaire(request: Request) -> bool:
    """Le PC lui-même, ou le compte du propriétaire (Tailscale, ou son code d'invitation)."""
    login = compte(request)
    if login == COMPTE_ANONYME:
        return False
    proprietaire = request.app.state.parametres.proprietaire_login.strip().lower()
    return login is None or not proprietaire or login == proprietaire


def _etat(request: Request) -> dict:
    pause = request.app.state.pause
    return {
        "pause": pause.active,
        "depuis": pause.depuis,
        "arret": False,
        "proprietaire": est_proprietaire(request),
    }


@routeur.get("/systeme")
def etat(request: Request) -> dict:
    return _etat(request)


@routeur.put("/systeme")
async def basculer(entree: Bascule, request: Request):
    """Pause : l'IA s'arrête ; reprise : elle repart et les enrichissements en attente aussi.
    Tout couper : le script d'arrêt est lancé et la réponse part avant l'arrêt (202)."""
    if not est_proprietaire(request):
        raise AccesRefuse()
    if entree.arret:
        request.app.state.interrupteur("Arreter")
        return JSONResponse(status_code=202, content={**_etat(request), "arret": True})
    pause = request.app.state.pause
    if entree.pause:
        await pause.activer()
    elif entree.pause is False:
        locataires = getattr(request.app.state, "locataires", None)

        def reprendre() -> None:
            for locataire in locataires.tous() if locataires else []:
                locataire.gestionnaire.reprendre()

        await pause.desactiver(reprendre)
    return _etat(request)
