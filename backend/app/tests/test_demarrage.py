"""Démarrage du backend : une seule instance de start_backend.ps1 (scripts/instances.ps1).

Bug du 2026-12-02 : Stop-ScheduledTask fermait la console de la tâche, pas le script ni son
backend ; l'ancien code continuait de servir. Les tests n'utilisent jamais le motif réel
start_backend.ps1 sur des processus réels : le service tourne peut-être sur ce PC.
"""

import json
import shutil
import subprocess
import sys
import time
import uuid
from pathlib import Path

import pytest

INSTANCES = Path(__file__).resolve().parents[3] / "scripts" / "instances.ps1"
POWERSHELL = shutil.which("powershell") or shutil.which("pwsh")

pytestmark = pytest.mark.skipif(POWERSHELL is None, reason="PowerShell absent")


def powershell(commande: str) -> str:
    sortie = subprocess.run(
        [POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", commande],
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert sortie.returncode == 0, sortie.stderr
    return sortie.stdout.strip()


def selection(processus: list[dict], mon_pid: int) -> list[int]:
    donnees = json.dumps(processus).replace("'", "''")
    sortie = powershell(
        f". '{INSTANCES}'; $p = '{donnees}' | ConvertFrom-Json; "
        f"(Select-AnciennesInstances -Processus $p -MonPid {mon_pid}) -join ','"
    )
    return [int(x) for x in sortie.split(",") if x]


TACHE = '"conhost.exe" --headless powershell.exe -NoProfile -File "C:/lv/scripts/start_backend.ps1"'
SCRIPT = "powershell.exe -NoProfile -File C:/lv/scripts/start_backend.ps1"
PROCESSUS = [
    {"ProcessId": 10, "ParentProcessId": 1, "CommandLine": TACHE},  # ancienne console
    {"ProcessId": 20, "ParentProcessId": 10, "CommandLine": SCRIPT},  # ancien script
    {"ProcessId": 21, "ParentProcessId": 20, "CommandLine": ".venv/python.exe -m app.serveur"},
    {"ProcessId": 22, "ParentProcessId": 21, "CommandLine": "python.exe -m app.serveur"},
    {"ProcessId": 40, "ParentProcessId": 2, "CommandLine": TACHE},  # console de la tâche
    {"ProcessId": 50, "ParentProcessId": 40, "CommandLine": SCRIPT},  # ce script
    {"ProcessId": 51, "ParentProcessId": 50, "CommandLine": ".venv/python.exe -m app.serveur"},
    {"ProcessId": 60, "ParentProcessId": 3, "CommandLine": "notepad.exe start_backend.ps1"},
    {"ProcessId": 70, "ParentProcessId": 3, "CommandLine": "grep start_backend scripts"},
]


def test_ancienne_chaine_arretee_mais_pas_ce_script_ni_ses_parents_ni_ses_enfants():
    cibles = selection(PROCESSUS, mon_pid=50)
    assert sorted(cibles) == [10, 20, 21, 22]
    assert cibles.index(20) < cibles.index(21) < cibles.index(22)  # scripts avant leurs enfants


def test_rien_a_arreter_quand_seule_cette_instance_tourne():
    seule = [p for p in PROCESSUS if p["ProcessId"] in (40, 50, 51, 60, 70)]
    assert selection(seule, mon_pid=50) == []


def test_ancien_script_orphelin_de_sa_console():
    # cas observé : console de l'ancienne tâche fermée, le script et son backend restent
    orphelins = [p for p in PROCESSUS if p["ProcessId"] not in (10,)]
    assert sorted(selection(orphelins, mon_pid=50)) == [20, 21, 22]


def test_motif_de_la_vraie_tache():
    motif = powershell(f". '{INSTANCES}'; $MotifDemarrage")
    assert motif
    sortie = powershell(
        f". '{INSTANCES}'; "
        f"@(('{TACHE}' -match $MotifDemarrage), ('{SCRIPT}' -match $MotifDemarrage), "
        "('notepad.exe start_backend.ps1' -match $MotifDemarrage)) -join ','"
    )
    assert sortie == "True,True,False"


@pytest.mark.skipif(sys.platform != "win32", reason="processus Windows réels")
def test_vrais_processus_arretes(tmp_path):
    """Faux script de démarrage au nom unique (jamais start_backend.ps1) avec un enfant Python."""
    nom = f"faux_demarrage_{uuid.uuid4().hex}.ps1"
    faux = tmp_path / nom
    dormir = tmp_path / "dormir.py"  # pas d'argument à espaces : Start-Process les coupe
    dormir.write_text("import time\ntime.sleep(120)\n", encoding="utf-8")
    faux.write_text(
        f"Start-Process -NoNewWindow -FilePath '{sys.executable}' -ArgumentList '{dormir}'\n"
        "while ($true) { Start-Sleep -Seconds 1 }\n",
        encoding="utf-8-sig",
    )
    ancien = subprocess.Popen(
        [POWERSHELL, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(faux)]
    )
    try:
        enfant = ""
        for _ in range(40):
            enfant = powershell(
                "(Get-CimInstance Win32_Process | Where-Object "
                f"{{ $_.ParentProcessId -eq {ancien.pid} -and $_.Name -like 'python*' }}).ProcessId"
            )
            if enfant:
                break
            time.sleep(0.5)
        assert enfant, "le faux backend n'a pas démarré"
        motif = f"-File\\s+[^\\s]*{nom.replace('.', '[.]')}"
        nombre = powershell(f". '{INSTANCES}'; Stop-AnciennesInstances -Motif '{motif}'")
        assert int(nombre) >= 2
        ancien.wait(timeout=20)
        reste = powershell(f"@(Get-Process -Id {enfant} -ErrorAction SilentlyContinue).Count")
        assert reste == "0"  # le faux backend (enfant) est arrêté aussi
    finally:
        if ancien.poll() is None:
            ancien.kill()
