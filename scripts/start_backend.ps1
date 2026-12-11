# Démarrage de PostgreSQL puis du backend (A.5, ENV-02, ENV-03, ENV-11).
# Lancé par la tâche planifiée « Lyrics Vocab Backend ». Le backend écoute uniquement sur
# 127.0.0.1 (ENV-01) ; tailscale serve l'expose dans le tailnet.
# Tout coupé (etat/arret.json, Réglages → PC → Tout couper, ou raccourci marche/arrêt) : ni
# base ni backend, seulement le veilleur (app/veilleur.py), qui attend « Tout lancer ».
param([string]$Racine = "C:/lyrics-vocab")

$Pg = "$Racine/postgresql/bin"
$Donnees = "$Racine/pgdata"
$Journaux = "$Racine/logs"
$Arret = "$Racine/etat/arret.json"
$Pause = "$Racine/etat/pause.json"
$Python = "$Racine/depot/backend/.venv/Scripts/python.exe"
$Ollama = "$env:LOCALAPPDATA/Programs/Ollama/ollama.exe"
New-Item -ItemType Directory -Force $Journaux | Out-Null

function Journal([string]$Message) {
    Add-Content -Path "$Journaux/demarrage.log" -Encoding utf8 `
        -Value ("{0} {1}" -f (Get-Date).ToString("yyyy-MM-dd HH:mm:ss"), $Message)
}

# IA : seulement le moteur d'Ollama (ollama serve), sans fenêtre. L'application Ollama (icône
# et fenêtre) n'est plus lancée : elle ouvrait sa fenêtre et un terminal à chaque démarrage.
# Rien en mode pause (etat/pause.json) ni quand tout est coupé, ni quand OLLAMA_URL (.env du
# backend) désigne un autre PC du tailnet.
function OllamaLocal {
    $Env = "$Racine/depot/backend/.env"
    $Ligne = if (Test-Path $Env) { Get-Content $Env | Where-Object { $_ -match '^\s*OLLAMA_URL\s*=' } | Select-Object -Last 1 }
    if (-not $Ligne) { return $true }
    $Hote = ([uri](($Ligne -split '=', 2)[1].Trim().Trim('"'))).Host
    return $Hote -in @("127.0.0.1", "localhost", "[::1]", "::1")
}
function DemarrerOllama {
    if ((Test-Path $Pause) -or -not (Test-Path $Ollama) -or -not (OllamaLocal)) { return }
    if (Get-Process ollama -ErrorAction SilentlyContinue) { return }
    Journal "démarrage de l'IA (ollama serve)"
    Start-Process -FilePath "conhost.exe" -WindowStyle Hidden -ArgumentList @("--headless", "`"$Ollama`"", "serve")
}

# PostgreSQL embarqué (installation sans service Windows, voir DECISIONS.md).
function DemarrerPostgres {
    if (-not (Test-Path "$Pg/pg_ctl.exe")) { return }
    & "$Pg/pg_isready.exe" -h 127.0.0.1 -p 5432 -q
    if ($LASTEXITCODE -eq 0) { return }
    Journal "démarrage de PostgreSQL"
    # Console à part (PostgreSQL survit à ce script), sans fenêtre : avec Windows Terminal par
    # défaut, -WindowStyle Hidden en ouvrait une un instant.
    Start-Process -FilePath "conhost.exe" -WindowStyle Hidden `
        -ArgumentList @("--headless", "`"$Pg/pg_ctl.exe`"", "-D", "`"$Donnees`"", "-l", "`"$Journaux/pg_ctl.log`"", "start")
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Seconds 2
        & "$Pg/pg_isready.exe" -h 127.0.0.1 -p 5432 -q
        if ($LASTEXITCODE -eq 0) { break }
    }
}

# Une seule instance : arrêter de la tâche ne ferme ni l'ancien script ni son backend, qui
# garderait le port 8000 avec l'ancien code (scripts/instances.ps1).
. "$PSScriptRoot/instances.ps1"
Stop-AnciennesInstances -Journal { param($Message) Journal $Message } | Out-Null

# Le backend attend lui-même la base pendant 60 s ; il est relancé une minute après un arrêt.
Set-Location "$Racine/depot/backend"
while ($true) {
    # Un backend orphelin (son script parent arrêté par Stop-ScheduledTask, qui ne ferme pas
    # les processus enfants) garde le port 8000 : le nouveau ne pourrait pas démarrer.
    $Uvicorn = Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match 'uvicorn app\.main:app|-m app\.serveur|-m app\.veilleur' }
    foreach ($P in $Uvicorn) {
        if (-not (Get-Process -Id $P.ParentProcessId -ErrorAction SilentlyContinue)) {
            Journal "arrêt d'un ancien backend orphelin (processus $($P.ProcessId))"
            $Uvicorn | Where-Object { $_.ParentProcessId -eq $P.ProcessId } |
                ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
            Stop-Process -Id $P.ProcessId -Force -ErrorAction SilentlyContinue
        }
    }
    if (Test-Path $Arret) {
        Journal "tout est coupé : démarrage du veilleur"
        & $Python -m app.veilleur *>> "$Journaux/veilleur.log"
        Journal "arrêt du veilleur (code $LASTEXITCODE), nouvelle tentative dans 60 s"
    } else {
        DemarrerOllama
        DemarrerPostgres
        Journal "démarrage du backend"
        # Ports 8000 (le PC lui-même) et 8001 (Tailscale et Internet, code exigé) : app/serveur.py.
        & $Python -m app.serveur *>> "$Journaux/uvicorn.log"
        Journal "arrêt du backend (code $LASTEXITCODE), nouvelle tentative dans 60 s"
    }
    Start-Sleep -Seconds 60
}
