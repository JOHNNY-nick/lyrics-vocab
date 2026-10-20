"""Niveau des phrases d'exercice choisi dans les Réglages : facile, moyen, difficile."""

import asyncio
import uuid
from datetime import date

from app.models import Revision
from app.services import ai_exercise, exercices_prets, mots

PAIRE = '{"en": "I lowkey love it.", "fr": "Je l\'aime discrètement."}'


def _mot_du_jour(fabrique, terme="lowkey"):
    with fabrique() as session:
        mot, _ = mots.creer_mot(session, uuid.uuid4(), terme, date.today(), None)
        mot.traduction_fr = "discrètement"
        session.commit()
        return mot.id


def test_consigne_selon_le_niveau(services):
    for niveau, attendu in (
        ("facile", "8 mots maximum"),
        ("moyen", "15 mots maximum"),
        ("difficile", "20 mots maximum"),
        ("inconnu", "15 mots maximum"),  # valeur inattendue : niveau moyen
    ):
        services.ollama.reponses = [PAIRE]
        asyncio.run(
            ai_exercise.generer_exercice(services.ollama, "lowkey", "discrètement", niveau=niveau)
        )
        assert attendu in services.ollama.prompts[-1], niveau
    assert "au présent" in ai_exercise.charger_prompts()["exercice"]["niveaux"]["facile"]


def test_reglage_lu_et_ecrit_sans_effacer_le_choix(client):
    reglages = client.get("/api/reglages").json()
    assert reglages["niveau_phrases"] == "moyen"
    reponse = client.put("/api/reglages", json={**reglages, "niveau_phrases": "facile"})
    assert reponse.status_code == 204
    assert client.get("/api/reglages").json()["niveau_phrases"] == "facile"
    # Un client qui ne connaît pas encore le champ ne remet pas le choix à « moyen ».
    sans_niveau = {k: v for k, v in reglages.items() if k != "niveau_phrases"}
    assert client.put("/api/reglages", json=sans_niveau).status_code == 204
    assert client.get("/api/reglages").json()["niveau_phrases"] == "facile"
    mauvais = {**reglages, "niveau_phrases": "expert"}
    assert client.put("/api/reglages", json=mauvais).status_code == 422


def test_niveau_applique_aux_phrases_preparees_et_a_la_demande(client, fabrique, services):
    mot_id = _mot_du_jour(fabrique)
    reglages = client.get("/api/reglages").json()
    client.put("/api/reglages", json={**reglages, "niveau_phrases": "facile"})
    services.ollama.reponses = [PAIRE, PAIRE]
    assert asyncio.run(exercices_prets.preparer(services)) == 1
    assert "8 mots maximum" in services.ollama.prompts[-1]
    client.post("/api/exercices", json={"mot_id": str(mot_id), "nouvelle": True})
    assert "8 mots maximum" in services.ollama.prompts[-1]


def test_changer_de_niveau_efface_les_phrases_preparees(client, fabrique, services):
    mot_id = _mot_du_jour(fabrique)
    services.ollama.reponses = [PAIRE]
    asyncio.run(exercices_prets.preparer(services))
    reglages = client.get("/api/reglages").json()
    # Réécrire le même niveau ne touche à rien.
    client.put("/api/reglages", json=reglages)
    with fabrique() as session:
        revision = session.query(Revision).filter(Revision.mot_id == mot_id).one()
        assert exercices_prets.phrase_prete(revision)
    client.put("/api/reglages", json={**reglages, "niveau_phrases": "difficile"})
    with fabrique() as session:
        revision = session.query(Revision).filter(Revision.mot_id == mot_id).one()
        assert revision.phrase_source is None and revision.reference_en is None
        assert [m.id for _, m in exercices_prets.a_preparer(session)] == [mot_id]
    # La tâche de fond la réécrit au nouveau niveau.
    services.ollama.reponses = [PAIRE]
    assert asyncio.run(exercices_prets.preparer(services)) == 1
    assert "20 mots maximum" in services.ollama.prompts[-1]


def test_niveau_par_la_synchronisation(client):
    """Le téléphone envoie le niveau par une opération reglage.modifier."""
    operation = {
        "op_id": str(uuid.uuid4()),
        "type": "reglage.modifier",
        "cree_le": "2026-10-20T10:00:00Z",
        "donnees": {"niveau_phrases": "difficile"},
    }
    reponse = client.post(
        "/api/sync/push", json={"appareil_id": "android-test", "operations": [operation]}
    )
    assert reponse.status_code == 200, reponse.text
    assert reponse.json()["resultats"][0]["statut"] == "applique"
    assert client.get("/api/reglages").json()["niveau_phrases"] == "difficile"
