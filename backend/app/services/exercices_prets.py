"""Phrases d'exercice préparées à l'avance pour les révisions proches (voir DECISIONS.md).

L'IA du PC met 5 à 10 s pour écrire une phrase : la tâche de fond les prépare pour les mots
dus aujourd'hui et demain, et POST /api/exercices sert directement la phrase préparée.
"""

import asyncio
import time
import uuid
import weakref
from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta

from sqlalchemy import or_, select

from app.core.errors import ErreurApi
from app.core.logging import journaliser
from app.models import Mot, Revision
from app.services import ai_exercise, reglages
from app.services.enrichissement import Services

INTERVALLE_S = 600
HORIZON_JOURS = 1
MAXIMUM_PAR_PASSAGE = 30
ATTENTE_DEMARRAGE_S = 30
# Un mot dont l'exercice échoue (réponse du modèle inutilisable) à ECHECS_MAX passages est mis
# de côté MISE_DE_COTE_S : sinon il était repris toutes les 10 minutes sans fin, et en tête de
# liste il empêchait de préparer les autres mots (voir DECISIONS.md). La phrase reste générée à
# la demande pendant les révisions. Traduction ou niveau changés : nouvel essai immédiat.
ECHECS_MAX = 3
MISE_DE_COTE_S = 7 * 24 * 3600


@dataclass
class _Suivi:
    cle: tuple[str, str]  # (traduction, niveau) au moment des échecs
    echecs: int = 0
    jusqua: float = 0.0


@dataclass
class SuiviEchecs:
    """Échecs de préparation par mot, en mémoire, pour un utilisateur (une base)."""

    horloge: Callable[[], float] = time.monotonic
    mots: dict[uuid.UUID, _Suivi] = field(default_factory=dict)

    def mis_de_cote(self) -> dict[uuid.UUID, tuple[str, str]]:
        """Mots mis de côté et la (traduction, niveau) qui avait échoué."""
        maintenant = self.horloge()
        for mot_id in [m for m, s in self.mots.items() if s.jusqua and s.jusqua <= maintenant]:
            del self.mots[mot_id]  # délai écoulé : le mot est retenté
        return {m: s.cle for m, s in self.mots.items() if s.jusqua > maintenant}

    def echec(self, mot_id: uuid.UUID, cle: tuple[str, str]) -> bool:
        """Compte un passage en échec ; vrai si le mot vient d'être mis de côté."""
        suivi = self.mots.get(mot_id)
        if suivi is None or suivi.cle != cle:
            suivi = self.mots[mot_id] = _Suivi(cle)
        suivi.echecs += 1
        if suivi.echecs >= ECHECS_MAX and not suivi.jusqua:
            suivi.jusqua = self.horloge() + MISE_DE_COTE_S
            return True
        return False

    def reussite(self, mot_id: uuid.UUID) -> None:
        self.mots.pop(mot_id, None)

    def oublier_si_change(self, mot_id: uuid.UUID, cle: tuple[str, str]) -> None:
        suivi = self.mots.get(mot_id)
        if suivi is not None and suivi.cle != cle:
            del self.mots[mot_id]


# Un suivi par base (la fabrique de sessions d'un utilisateur) ; disparaît avec elle.
_suivis: "weakref.WeakKeyDictionary[object, SuiviEchecs]" = weakref.WeakKeyDictionary()


def suivi_pour(services: Services) -> SuiviEchecs:
    suivi = _suivis.get(services.fabrique)
    if suivi is None:
        suivi = _suivis[services.fabrique] = SuiviEchecs()
    return suivi


def phrase_prete(revision: Revision) -> bool:
    """Phrase générée et pas encore utilisée (aucune réponse évaluée)."""
    return bool(
        revision.phrase_source
        and revision.reference_en
        and revision.verdict is None
        and revision.reponse_utilisateur is None
    )


def a_preparer(session, maximum: int = MAXIMUM_PAR_PASSAGE) -> list[tuple[Revision, Mot]]:
    """Révisions planifiées d'ici demain, dont le mot est traduit, sans phrase prête."""
    limite = (datetime.now(UTC) + timedelta(days=HORIZON_JOURS)).date()
    lignes = session.execute(
        select(Revision, Mot)
        .join(Mot, Mot.id == Revision.mot_id)
        .where(
            Revision.statut == "planifiee",
            Revision.deleted_at.is_(None),
            Revision.date_prevue <= limite,
            Mot.deleted_at.is_(None),
            Mot.traduction_fr.is_not(None),
            or_(
                Revision.phrase_source.is_(None),
                Revision.verdict.is_not(None),
                Revision.reponse_utilisateur.is_not(None),
            ),
        )
        .order_by(Revision.date_prevue, Revision.created_at)
        .limit(maximum)
    ).all()
    return [(r, m) for r, m in lignes]


async def preparer(services: Services) -> int:
    """Un passage : prépare les phrases manquantes ; retourne le nombre préparé."""
    if not await services.ollama.disponible():
        return 0
    suivi = suivi_pour(services)
    mis_de_cote = suivi.mis_de_cote()
    with services.fabrique() as session:
        niveau = reglages.obtenir(session).niveau_phrases
        cibles = [
            (r.id, m.id, m.terme, m.traduction_fr, [e["en"] for e in (m.exemples or [])])
            for r, m in a_preparer(session, MAXIMUM_PAR_PASSAGE + len(mis_de_cote))
            # Mis de côté, sauf si sa traduction ou le niveau ont changé depuis les échecs.
            if mis_de_cote.get(m.id) != (m.traduction_fr, niveau)
        ][:MAXIMUM_PAR_PASSAGE]
    prets = 0
    for revision_id, mot_id, terme, traduction, deja_vues in cibles:
        cle = (traduction, niveau)
        suivi.oublier_si_change(mot_id, cle)
        try:
            phrase, reference = await ai_exercise.generer_exercice(
                services.ollama, terme, traduction, deja_vues, niveau
            )
        except ai_exercise.ExerciceInvalide:
            if suivi.echec(mot_id, cle):
                # Sans le mot lui-même (LOG-04) : son identifiant suffit à le retrouver.
                journaliser(
                    "exercice_mis_de_cote",
                    "avertissement",
                    mot_id=str(mot_id),
                    echecs=ECHECS_MAX,
                    jours=MISE_DE_COTE_S // 86400,
                )
            continue
        except ErreurApi:
            continue  # IA indisponible : le mot n'y est pour rien, rien n'est compté
        suivi.reussite(mot_id)
        with services.fabrique() as session:
            revision = session.get(Revision, revision_id)
            # La révision a pu être répondue ou servie pendant la génération.
            if revision is None or revision.statut != "planifiee" or phrase_prete(revision):
                continue
            # Niveau changé pendant la génération : la phrase n'est plus au bon niveau.
            if reglages.obtenir(session).niveau_phrases != niveau:
                continue
            revision.phrase_source = phrase
            revision.reference_en = reference
            revision.verdict = None
            revision.reponse_utilisateur = None
            session.commit()
            prets += 1
    if prets:
        journaliser("exercices_prepares", nombre=prets)
    return prets


async def boucle(liste_services: Callable[[], list[Services]]) -> None:
    """Passage au démarrage puis toutes les 10 minutes, pour chaque utilisateur ; une erreur
    ne l'arrête jamais."""
    await asyncio.sleep(ATTENTE_DEMARRAGE_S)
    while True:
        for services in await asyncio.to_thread(liste_services):
            try:
                await preparer(services)
            except Exception as exc:
                journaliser("exercices_prepares_echec", "avertissement", erreur=type(exc).__name__)
        await asyncio.sleep(INTERVALLE_S)
