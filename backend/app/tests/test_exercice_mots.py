"""Révisions du jour : phrases construites autour des mots de l'utilisateur."""

import asyncio
import uuid
from datetime import date

from app.models import Mot, Revision
from app.services import ai_exercise, exercices_prets, mots


def test_paire_avec_le_mot(services):
    services.ollama.reponses = [
        '{"en": "She lowkey loves jazz.", "fr": "Elle aime discrètement le jazz."}'
    ]
    fr, en = asyncio.run(
        ai_exercise.generer_exercice(services.ollama, "lowkey", "discrètement ; plutôt")
    )
    assert (fr, en) == ("Elle aime discrètement le jazz.", "She lowkey loves jazz.")


def test_paire_rejetee_si_le_mot_anglais_manque_ou_est_dans_la_phrase_francaise(services):
    services.ollama.reponses = [
        '{"en": "She quietly loves jazz.", "fr": "Elle aime discrètement le jazz."}',
        '{"en": "She lowkey loves jazz.", "fr": "Elle aime lowkey le jazz."}',
    ]
    try:
        asyncio.run(ai_exercise.generer_exercice(services.ollama, "lowkey", "discrètement"))
        raise AssertionError("aucune paire valide")
    except ai_exercise.IaIndisponible:
        pass


def test_synonyme_francais_accepte_en_secours(services):
    services.ollama.reponses = [
        '{"en": "I gave up smoking.", "fr": "J\'ai arrêté de fumer."}',
        '{"en": "I gave up smoking.", "fr": "J\'ai arrêté de fumer."}',
    ]
    fr, en = asyncio.run(ai_exercise.generer_exercice(services.ollama, "give up", "abandonner"))
    # « gave up » est une forme de « give up » ; le synonyme français est accepté en secours.
    assert (fr, en) == ("J'ai arrêté de fumer.", "I gave up smoking.")


def test_phrases_deja_vues_evitees(services):
    services.ollama.reponses = ['{"en": "Hello there!", "fr": "Bonjour à toi !"}']
    asyncio.run(
        ai_exercise.generer_exercice(services.ollama, "hello", "bonjour", ["Hello, how are you?"])
    )
    assert "Hello, how are you?" in services.ollama.prompts[-1]


def test_sens_present_conjugue_ou_derive():
    assert ai_exercise.sens_present("Elle a tendance à être en retard.", "avoir tendance à")
    assert ai_exercise.sens_present(
        "J'ai surpris ma sœur en train d'écouter clandestinement.", "écoute clandestine"
    )
    assert ai_exercise.sens_present("Le gouvernement contraindra la société.", "contraindre")
    assert not ai_exercise.sens_present("J'adore ma famille.", "amour")


def test_reponse_sans_le_mot_au_mieux_proche():
    evaluation = ai_exercise.Evaluation("correct", "Bien.", False)
    resultat = ai_exercise.garde_fou(
        evaluation, "I gave up smoking.", "I quit smoking.", terme="give up"
    )
    assert resultat.verdict == "incorrect" or resultat.verdict == "proche"
    juste = ai_exercise.garde_fou(
        evaluation, "I gave up smoking.", "I gave up smoking.", terme="give up"
    )
    assert juste.verdict == "correct"


def test_verdicts_immediats_sans_ia(services):
    services.ollama.panne = True  # l'IA n'est pas appelée
    identique = asyncio.run(
        ai_exercise.evaluer(
            services.ollama, "x", "She tends to be late.", "she tends to be late", terme="tend"
        )
    )
    assert identique.verdict == "correct" and not identique.verdict_repli
    sans_rapport = asyncio.run(
        ai_exercise.evaluer(
            services.ollama, "x", "She tends to be late.", "The cat sleeps.", terme="tend"
        )
    )
    assert sans_rapport.verdict == "incorrect" and not sans_rapport.verdict_repli
    assert services.ollama.prompts == []


def _mot_du_jour(fabrique, terme="lowkey"):
    with fabrique() as session:
        mot, _ = mots.creer_mot(session, uuid.uuid4(), terme, date.today(), None)
        mot.traduction_fr = "discrètement"
        session.commit()
        return mot.id


def test_phrases_preparees_puis_servies_sans_attendre(client, fabrique, services):
    mot_id = _mot_du_jour(fabrique)
    services.ollama.reponses = [
        '{"en": "I lowkey love it.", "fr": "Je l\'aime discrètement."}',
        '{"en": "She lowkey left.", "fr": "Elle est partie discrètement."}',
    ]
    assert asyncio.run(exercices_prets.preparer(services)) == 1
    assert asyncio.run(exercices_prets.preparer(services)) == 0  # déjà prête
    appels = len(services.ollama.prompts)
    servie = client.post("/api/exercices", json={"mot_id": str(mot_id)}).json()
    assert servie["phrase_fr"] == "Je l'aime discrètement."
    assert len(services.ollama.prompts) == appels  # aucune génération à la demande
    # « Nouvelle phrase » : une autre phrase est générée.
    autre = client.post("/api/exercices", json={"mot_id": str(mot_id), "nouvelle": True}).json()
    assert autre["phrase_fr"] == "Elle est partie discrètement."


def test_phrase_utilisee_regeneree(client, fabrique, services):
    mot_id = _mot_du_jour(fabrique)
    services.ollama.reponses = ['{"en": "I lowkey love it.", "fr": "Je l\'aime discrètement."}']
    asyncio.run(exercices_prets.preparer(services))
    with fabrique() as session:
        revision = session.query(Revision).filter(Revision.mot_id == mot_id).one()
        revision.verdict = "proche"
        session.commit()
        assert not exercices_prets.phrase_prete(revision)
        assert [m.id for _, m in exercices_prets.a_preparer(session)] == [mot_id]
        assert session.get(Mot, mot_id) is not None


def test_objet_remplace_au_mieux_proche():
    """Cas signalé : « lamps » au lieu de « candles », « gets talent » : pas « correct »."""
    evaluation = ai_exercise.Evaluation("correct", "Bien.", False)
    resultat = ai_exercise.garde_fou(
        evaluation,
        "She has a craft for making beautiful handmade candles in her spare time.",
        "She gets talent for making beautifull crafted lamps in her free time",
        terme="craft",
    )
    assert resultat.verdict == "proche"
    # Une paraphrase fidèle reste « correct ».
    paraphrase = ai_exercise.garde_fou(
        evaluation,
        "I love playing the guitar because it helps me to express my emotions.",
        "I love to play guitar because it lets me express my feelings.",
        terme="love",
    )
    assert paraphrase.verdict == "correct"


# --- Mots qui échouaient toujours (voir DECISIONS.md, 2026-12-01) ----------------------------


def test_expressions_a_completer_reconnues():
    terme = "break someone's heart"
    assert ai_exercise.emploie_terme("She broke my heart last spring.", terme)
    assert ai_exercise.emploie_terme("Don't break her heart.", terme)
    assert ai_exercise.emploie_terme("He gave it up.", "give something up")
    assert not ai_exercise.emploie_terme("She broke the glass.", terme)
    # Sans mot à compléter : inchangé.
    assert ai_exercise.formes_terme("lowkey") == ["lowkey"]
    # Trop de mots à compléter : cherché tel quel.
    assert ai_exercise.formes_terme("tell someone something someone") == [
        "tell someone something someone"
    ]


def test_expression_a_completer_donne_un_exercice(services):
    services.ollama.reponses = [
        '{"en": "She broke my heart.", "fr": "Elle a brisé mon cœur."}',
    ]
    fr, en = asyncio.run(
        ai_exercise.generer_exercice(
            services.ollama, "break someone's heart", "briser le cœur de quelqu'un"
        )
    )
    assert en == "She broke my heart."


def test_mot_emprunte_par_le_francais_accepte(services):
    services.ollama.reponses = [
        '{"en": "This game is really cool.", "fr": "Ce jeu est vraiment cool."}',
    ]
    fr, en = asyncio.run(ai_exercise.generer_exercice(services.ollama, "cool", "cool ; génial"))
    assert fr == "Ce jeu est vraiment cool."


def test_cause_du_rejet_journalisee_sans_texte(services, monkeypatch):
    evenements = []
    monkeypatch.setattr(ai_exercise, "journaliser", lambda *a, **k: evenements.append((a, k)))
    services.ollama.reponses = [
        "Désolé, je ne peux pas.",
        '{"en": "She quietly loves jazz.", "fr": "Elle aime discrètement le jazz."}',
    ]
    try:
        asyncio.run(ai_exercise.generer_exercice(services.ollama, "lowkey", "discrètement"))
        raise AssertionError("aucune paire valide")
    except ai_exercise.ExerciceInvalide:
        pass
    causes = [k["cause"] for _, k in evenements]
    assert causes == ["json_invalide", "terme_absent_phrase_en"]
    assert all("lowkey" not in str(k) for _, k in evenements)


class Horloge:
    def __init__(self) -> None:
        self.t = 1000.0

    def __call__(self) -> float:
        return self.t


def _mot(fabrique, terme, traduction):
    with fabrique() as session:
        mot, _ = mots.creer_mot(session, uuid.uuid4(), terme, date.today(), None)
        mot.traduction_fr = traduction
        session.commit()
        return mot.id


def test_mot_qui_echoue_mis_de_cote_apres_trois_passages(fabrique, services, monkeypatch):
    evenements = []
    monkeypatch.setattr(
        exercices_prets, "journaliser", lambda e, *a, **k: evenements.append((e, k))
    )
    mot_id = _mot(fabrique, "lowkey", "discrètement")
    horloge = Horloge()
    exercices_prets.suivi_pour(services).horloge = horloge
    # Réponse par défaut du double : pas du JSON, donc toujours invalide.
    for _ in range(3):
        assert asyncio.run(exercices_prets.preparer(services)) == 0
    appels = len(services.ollama.prompts)
    assert appels == 3 * ai_exercise.ESSAIS_EXERCICE
    assert [e for e, _ in evenements] == ["exercice_mis_de_cote"]
    assert evenements[0][1]["mot_id"] == str(mot_id) and "terme" not in evenements[0][1]
    # Mis de côté : plus aucun appel au modèle pendant 7 jours.
    for _ in range(5):
        asyncio.run(exercices_prets.preparer(services))
    assert len(services.ollama.prompts) == appels
    # Délai écoulé : le mot est retenté.
    horloge.t += exercices_prets.MISE_DE_COTE_S
    services.ollama.reponses = ['{"en": "I lowkey love it.", "fr": "Je l\'aime discrètement."}']
    assert asyncio.run(exercices_prets.preparer(services)) == 1


def test_traduction_corrigee_retentee_tout_de_suite(fabrique, services):
    mot_id = _mot(fabrique, "lowkey", "discrètement")
    for _ in range(3):
        asyncio.run(exercices_prets.preparer(services))
    assert mot_id in exercices_prets.suivi_pour(services).mis_de_cote()
    with fabrique() as session:
        session.get(Mot, mot_id).traduction_fr = "un peu"
        session.commit()
    services.ollama.reponses = ['{"en": "I lowkey love it.", "fr": "Je l\'aime un peu."}']
    assert asyncio.run(exercices_prets.preparer(services)) == 1


def test_ia_indisponible_ne_compte_pas_comme_un_echec(fabrique, services, monkeypatch):
    _mot(fabrique, "lowkey", "discrètement")

    async def panne(*_a, **_k):
        raise ai_exercise.IaIndisponible()

    monkeypatch.setattr(services.ollama, "generer", panne)
    for _ in range(5):
        asyncio.run(exercices_prets.preparer(services))
    assert exercices_prets.suivi_pour(services).mots == {}


def test_mot_mis_de_cote_ne_bloque_plus_les_autres(fabrique, services, monkeypatch):
    monkeypatch.setattr(exercices_prets, "MAXIMUM_PAR_PASSAGE", 1)
    _mot(fabrique, "lowkey", "discrètement")  # le plus ancien : traité en premier
    _mot(fabrique, "vibe", "ambiance")
    for _ in range(3):
        assert asyncio.run(exercices_prets.preparer(services)) == 0
    services.ollama.reponses = ['{"en": "Nice vibe here.", "fr": "Bonne ambiance ici."}']
    assert asyncio.run(exercices_prets.preparer(services)) == 1
