"""Notifications Web Push (abonnement des navigateurs) et vérification d'un code d'invitation."""

import random

from fastapi import APIRouter, Depends, Request, Response, status
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.codes_acces import (
    TROP_DE_TENTATIVES,
    ip_reelle,
    requete_par_internet,
    verifier_avec_limite,
)
from app.core.database import obtenir_session
from app.core.errors import ErreurApi
from app.models import AbonnementPush
from app.services import notifications_mots as nm
from app.services import push_web
from app.services.calendrier import fuseau_valide

routeur = APIRouter(prefix="/api", tags=["notifications"])
LONGUEUR_CODE_MAX = 40


class PushIndisponible(ErreurApi):
    code, statut_http = "push_indisponible", 503
    message_defaut = "Les notifications web ne sont pas configurées sur le PC (VAPID_FICHIER)."


class Cles(BaseModel):
    p256dh: str = Field(min_length=20, max_length=200)
    auth: str = Field(min_length=8, max_length=100)


class Abonnement(BaseModel):
    """Abonnement d'un navigateur (PushSubscription.toJSON()) et fuseau de l'appareil."""

    model_config = ConfigDict(extra="ignore")
    endpoint: str = Field(pattern=r"^https://", max_length=1000)
    keys: Cles
    fuseau: str | None = Field(default=None, max_length=64)


class Desabonnement(BaseModel):
    endpoint: str = Field(max_length=1000)


def _push(request: Request) -> push_web.PushWeb:
    return request.app.state.push


@routeur.post("/acces/verifier", include_in_schema=False)
async def verifier_code(request: Request) -> JSONResponse:
    """Page de lancement iPhone (autre origine) : le code est-il valide ? Corps en texte brut,
    donc requête « simple » sans prévol CORS ; le code n'apparaît pas dans l'adresse."""
    code = (await request.body())[:LONGUEUR_CODE_MAX].decode("utf-8", errors="ignore").strip()
    etat = request.app.state
    cors = {"Access-Control-Allow-Origin": "*"}
    if code and requete_par_internet(request):
        # Mêmes limites d'essais que l'en-tête X-Code-Acces (app/core/tentatives.py).
        ip = ip_reelle(request.scope, etat.parametres.port_public)
        compte = verifier_avec_limite(etat.codes_acces, etat.tentatives, ip, code, request.url.path)
        if compte is False:
            return JSONResponse(TROP_DE_TENTATIVES, status_code=429, headers=cors)
        valide = compte is not None
    else:
        valide = bool(code) and etat.codes_acces.compte(code) is not None
    return JSONResponse(
        {"valide": valide, "cle_push": _push(request).cle_publique if valide else None},
        headers=cors,
    )


@routeur.get("/notifications/cle")
def cle(request: Request) -> dict:
    """Clé publique VAPID (null si les notifications web ne sont pas configurées)."""
    return {"cle": _push(request).cle_publique}


@routeur.post("/notifications/abonnements", status_code=status.HTTP_204_NO_CONTENT)
def abonner(
    entree: Abonnement, request: Request, session: Session = Depends(obtenir_session)
) -> Response:
    """Enregistre le navigateur ; ses notifications suivent l'heure de son fuseau."""
    if not _push(request).configure:
        raise PushIndisponible()
    fuseau = fuseau_valide(
        entree.fuseau or request.headers.get("x-fuseau"), request.app.state.parametres.fuseau_pc
    )
    cles = entree.keys
    push_web.enregistrer(session, entree.endpoint, cles.p256dh, cles.auth, str(fuseau))
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@routeur.post("/notifications/desabonnements", status_code=status.HTTP_204_NO_CONTENT)
def desabonner(entree: Desabonnement, session: Session = Depends(obtenir_session)) -> Response:
    push_web.retirer(session, entree.endpoint)
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@routeur.post("/notifications/essai")
async def essai(
    request: Request,
    cible: Desabonnement | None = None,
    session: Session = Depends(obtenir_session),
) -> dict:
    """Envoie tout de suite un mot au hasard à ce navigateur (ou à tous ceux du compte)."""
    push = _push(request)
    if not push.configure:
        raise PushIndisponible()
    requete = select(AbonnementPush)
    if cible is not None:
        requete = requete.where(AbonnementPush.endpoint == cible.endpoint)
    abonnements = session.scalars(requete).all()
    mots = nm.mots_notifiables(session)
    if not abonnements or not mots:
        return {"envoyees": 0, "abonnements": len(abonnements), "mots": len(mots)}
    mot = random.choice(mots)
    titre, texte = nm.texte_notification(mot)
    donnees = {"titre": titre, "texte": texte, "mot_id": str(mot.id)}
    session.expunge_all()
    envoyees = await push_web.envoyer_a_tous(push, _fabrique(request), abonnements, donnees)
    return {"envoyees": envoyees, "abonnements": len(abonnements), "mots": len(mots)}


def _fabrique(request: Request):
    locataires = getattr(request.app.state, "locataires", None)
    if locataires is None:
        return request.app.state.fabrique_sessions
    return locataires.depuis_requete(request).fabrique
