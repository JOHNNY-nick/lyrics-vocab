"""Mode pause du PC (Réglages → Mode pause, voir DECISIONS.md).

En pause, l'IA est arrêtée (modèle déchargé, Ollama fermé : environ 6 Go libérés) ; le
backend, la base et l'accès Internet restent en marche : l'application s'affiche, la
bibliothèque se consulte, la révision rapide fonctionne. Tout ce qui demande l'IA attend la
reprise : ajout de mots (refusé), exercices, préparation des phrases, enrichissements en file.
L'état est gardé dans PAUSE_FICHIER : il tient après un redémarrage du PC (Ollama, lancé avec
Windows, est alors refermé au démarrage du backend).
"""

import asyncio
import json
import os
import subprocess
import sys
from datetime import UTC, datetime
from pathlib import Path

from app.core.logging import journaliser

PROCESSUS_OLLAMA = ("ollama app.exe", "ollama.exe", "llama-server.exe")
ATTENTE_DEMARRAGE_OLLAMA_S = 20


def _sans_fenetre() -> dict:
    return {"creationflags": getattr(subprocess, "CREATE_NO_WINDOW", 0)}


def arreter_ollama() -> None:
    """Ferme Ollama et son modèle (Windows)."""
    if sys.platform != "win32":
        return
    arguments = ["taskkill", "/F"]
    for nom in PROCESSUS_OLLAMA:
        arguments += ["/IM", nom]
    subprocess.run(arguments, capture_output=True, check=False, timeout=30, **_sans_fenetre())


def lancer_ollama(chemin: str) -> bool:
    """Lance le moteur d'Ollama (`ollama serve`) sans fenêtre, dans le dossier de [chemin]
    (l'application Ollama ouvrait sa fenêtre et un terminal)."""
    if sys.platform != "win32":
        return False
    dossier = Path(chemin).parent if chemin else None
    if dossier is None or not (dossier / "ollama.exe").exists():
        dossier = Path(os.environ.get("LOCALAPPDATA", "")) / "Programs" / "Ollama"
    exe = dossier / "ollama.exe"
    if not exe.exists():
        journaliser("pause_ollama_introuvable", "avertissement", chemin=str(exe))
        return False
    subprocess.Popen(  # noqa: S603 - chemin de l'installation d'Ollama
        [str(exe), "serve"],
        close_fds=True,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0)
        | getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0),
    )
    return True


class Pause:
    """État du mode pause, partagé par tous les utilisateurs (l'IA est commune)."""

    def __init__(self, fichier: str | None, ollama, gerer_processus: bool, chemin_ollama: str = ""):
        self.fichier = Path(fichier) if fichier else None
        self.ollama = ollama
        self.gerer_processus = gerer_processus
        self.chemin_ollama = chemin_ollama
        self.depuis: str | None = None
        if self.fichier and self.fichier.exists():
            try:
                self.depuis = json.loads(self.fichier.read_text(encoding="utf-8")).get("depuis")
            except (OSError, ValueError):
                self.depuis = None
            self.depuis = self.depuis or datetime.now(UTC).isoformat(timespec="seconds")
        self.ollama.en_pause = self.active

    @property
    def active(self) -> bool:
        return self.depuis is not None

    async def appliquer_au_demarrage(self) -> None:
        """En pause au démarrage : Ollama, relancé avec Windows, est refermé."""
        if self.active and self.gerer_processus:
            await asyncio.to_thread(arreter_ollama)

    async def activer(self) -> None:
        if self.active:
            return
        self.depuis = datetime.now(UTC).isoformat(timespec="seconds")
        self.ollama.en_pause = True
        if self.fichier:
            self.fichier.parent.mkdir(parents=True, exist_ok=True)
            self.fichier.write_text(json.dumps({"depuis": self.depuis}), encoding="utf-8")
        await self.ollama.decharger()
        if self.gerer_processus:
            await asyncio.to_thread(arreter_ollama)
        journaliser("pause_activee")

    async def desactiver(self, reprendre=None) -> None:
        """Reprise : Ollama relancé, puis les enrichissements en attente repartent."""
        if not self.active:
            return
        self.depuis = None
        if self.fichier:
            self.fichier.unlink(missing_ok=True)
        if self.gerer_processus:
            await asyncio.to_thread(lancer_ollama, self.chemin_ollama)
        self.ollama.en_pause = False
        self.ollama.oublier_etat()
        if reprendre is not None:
            await asyncio.to_thread(reprendre)
        journaliser("pause_terminee")
