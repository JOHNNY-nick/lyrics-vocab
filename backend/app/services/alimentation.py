"""Tout couper / tout lancer depuis l'application (Réglages → PC, propriétaire ; DECISIONS.md).

Le backend ne s'arrête pas lui-même : il lance scripts/interrupteur.ps1 en arrière-plan (sans
fenêtre), qui fait le travail comme le raccourci du bureau.
- Tout couper : IA, base, backend et sauvegarde arrêtés ; ARRET_FICHIER est écrit, et la tâche
  « Lyrics Vocab Backend » lance alors le veilleur (app/veilleur.py) au lieu du backend. Le
  tunnel reste en marche : le téléphone joint toujours le veilleur.
- Tout lancer : demandé au veilleur, qui lance le même script ; ARRET_FICHIER est effacé et
  tout repart.
"""

import subprocess
import sys
from pathlib import Path

from app.core.config import DOSSIER_BACKEND, Parametres
from app.core.logging import journaliser

SCRIPT = DOSSIER_BACKEND.parent / "scripts" / "interrupteur.ps1"
NOM_FICHIER_ARRET = "arret.json"


def fichier_arret(parametres: Parametres) -> Path | None:
    """etat/arret.json, à côté du fichier du mode pause (None : fonction désactivée)."""
    if not parametres.pause_fichier:
        return None
    return Path(parametres.pause_fichier).with_name(NOM_FICHIER_ARRET)


def interrupteur(parametres: Parametres):
    """Le vrai script sur le PC (PAUSE_PROCESSUS), rien ailleurs (tests, développement)."""
    return lancer_interrupteur if parametres.pause_processus else lambda _action: False


def lancer_interrupteur(action: str) -> bool:
    """Lance `interrupteur.ps1 -Action <action> -SansFenetre`, détaché du serveur (il arrête
    le serveur qui l'a lancé). Windows seulement."""
    if sys.platform != "win32" or not SCRIPT.exists():
        journaliser("interrupteur_introuvable", "avertissement", script=str(SCRIPT))
        return False
    subprocess.Popen(  # noqa: S603 - script du dépôt, arguments fixes
        [
            "powershell.exe",
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            str(SCRIPT),
            "-Action",
            action,
            "-SansFenetre",
        ],
        close_fds=True,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0)
        | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0),
    )
    journaliser("interrupteur_lance", action=action)
    return True
