"""Lecture et mise à jour de la ligne unique de réglages (US-07)."""

import uuid

from sqlalchemy import update
from sqlalchemy.orm import Session

from app.models import ID_REGLAGE, Reglage, Revision

CHAMPS = (
    "frequence_rappels",
    "heure_rappel",
    "heures_rappel_sup",
    "intervalle_notifications_min",
    "notifications_debut",
    "notifications_fin",
    "mots_par_session",
    "mode_revision",
    "niveau_phrases",
    "heure_changement_jour",
    "sync_wifi_seulement",
)


def obtenir(session: Session) -> Reglage:
    """Ligne unique des réglages ; la recrée avec les valeurs par défaut si elle manque."""
    reglage = session.get(Reglage, uuid.UUID(ID_REGLAGE))
    if reglage is None:
        reglage = Reglage(id=uuid.UUID(ID_REGLAGE))
        session.add(reglage)
        session.flush()
        session.refresh(reglage)
    return reglage


def mettre_a_jour(session: Session, champs: dict) -> Reglage:
    """Met à jour les champs reçus ; la dernière écriture reçue gagne (G.6)."""
    reglage = obtenir(session)
    niveau_avant = reglage.niveau_phrases
    for nom, valeur in champs.items():
        if nom in CHAMPS and valeur is not None:
            setattr(reglage, nom, valeur)
    if reglage.niveau_phrases != niveau_avant:
        oublier_phrases_preparees(session)
    session.flush()
    return reglage


def oublier_phrases_preparees(session: Session) -> int:
    """Niveau changé : les phrases préparées à l'avance (pas encore répondues) sont effacées,
    puis réécrites au nouveau niveau (tâche de fond, ou à la demande)."""
    resultat = session.execute(
        update(Revision)
        .where(
            Revision.statut == "planifiee",
            Revision.deleted_at.is_(None),
            Revision.phrase_source.is_not(None),
            Revision.verdict.is_(None),
            Revision.reponse_utilisateur.is_(None),
        )
        .values(phrase_source=None, reference_en=None)
        .execution_options(synchronize_session=False)
    )
    return resultat.rowcount


def en_dict(reglage: Reglage) -> dict:
    """Réglages sous forme de dictionnaire."""
    return {nom: getattr(reglage, nom) for nom in CHAMPS}
