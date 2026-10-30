# Marche / arrêt de Lyrics & Vocab sur ce PC (raccourci du bureau « Lyrics & Vocab — marche/arrêt »,
# et Réglages → PC → Tout couper / Tout lancer dans l'application, qui lance ce script).
# Arrêt : IA (Ollama et son modèle, environ 6 Go), backend, base PostgreSQL et sauvegarde
# quotidienne ; etat/arret.json est écrit, et la tâche « Lyrics Vocab Backend » lance alors le
# veilleur (app/veilleur.py, quelques dizaines de Mo) au lieu du backend, même après un
# redémarrage du PC. Le tunnel reste en marche : depuis le téléphone, « Tout lancer » joint le
# veilleur, qui relance ce script. Tailscale reste actif : c'est un outil réseau général, léger,
# dont le redémarrage demande des droits d'administrateur.
# Usage : interrupteur.ps1 [-Action Basculer|Arreter|Demarrer|Etat] [-SansFenetre]
param(
    [ValidateSet("Basculer", "Arreter", "Demarrer", "Etat")]
    [string]$Action = "Basculer",
    [string]$Racine = "C:/lyrics-vocab",
    [switch]$SansFenetre
)

$Taches = "Lyrics Vocab Backend", "Lyrics Vocab Tunnel", "Lyrics Vocab Sauvegarde"
$Arret = "$Racine/etat/arret.json"
$Pg = "$Racine/postgresql/bin"
$Ollama = "$env:LOCALAPPDATA/Programs/Ollama"
$Demarrage = [Environment]::GetFolderPath("Startup")
$LienOllama = Join-Path $Demarrage "Ollama.lnk"
$LienOllamaPause = "$LienOllama.en-pause"

function Journal([string]$Message) {
    Add-Content -Path "$Racine/logs/demarrage.log" -Encoding utf8 `
        -Value ("{0} [interrupteur] {1}" -f (Get-Date).ToString("yyyy-MM-dd HH:mm:ss"), $Message)
}

function Fenetre([string]$Texte) {
    if ($SansFenetre) { Write-Output $Texte; return }
    (New-Object -ComObject WScript.Shell).Popup($Texte, 0, "Lyrics & Vocab", 64) | Out-Null
}

# Ce qui répond sur le port 8000 : "backend", "veilleur" ou $null.
function Repondant {
    try {
        $Sante = Invoke-RestMethod "http://127.0.0.1:8000/api/health" -TimeoutSec 5
        if ($Sante.arret -eq $true) { "veilleur" } else { "backend" }
    } catch { $null }
}

function BackendRepond { (Repondant) -eq "backend" }

# Tout est coupé : par l'application ou ce script (arret.json), ou par l'ancienne version de ce
# script, qui désactivait toutes les tâches.
function EstCoupe {
    (Test-Path $Arret) -or ((Get-ScheduledTask -TaskName "Lyrics Vocab Backend").State -eq "Disabled")
}

function Processus([string]$Motif) {
    # Virgule : un tableau d'un seul élément reste un tableau (sinon .Count ne compte rien).
    return ,@(Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match $Motif })
}

function Etat {
    $Pgok = $false
    if (Test-Path "$Pg/pg_isready.exe") { & "$Pg/pg_isready.exe" -h 127.0.0.1 -p 5432 -q; $Pgok = $LASTEXITCODE -eq 0 }
    [ordered]@{
        "IA (Ollama)"             = [bool](Get-Process ollama, "ollama app", llama-server -ErrorAction SilentlyContinue)
        "Modèle d'IA chargé"      = [bool](Get-Process llama-server -ErrorAction SilentlyContinue)
        "Base de données"         = $Pgok
        "Serveur (backend)"       = BackendRepond
        "Veilleur (relance à distance)" = (Repondant) -eq "veilleur"
        "Accès Internet (script)" = (Processus "tunnel\.ps1").Count -gt 0
    }
}

function Resume($E) {
    ($E.GetEnumerator() | ForEach-Object { "{0} : {1}" -f $_.Key, $(if ($_.Value) { "en marche" } else { "arrêté" }) }) -join "`n"
}

# Attend que le port 8000 réponde avec [Qui] ("backend" ou "veilleur").
function Attendre([string]$Qui, [int]$Secondes) {
    for ($i = 0; $i -lt $Secondes / 2 -and (Repondant) -ne $Qui; $i++) { Start-Sleep -Seconds 2 }
}

function Arreter {
    Journal "arrêt demandé"
    # 1. Le backend sera remplacé par le veilleur (start_backend.ps1 lit ce fichier).
    New-Item -ItemType Directory -Force (Split-Path $Arret) | Out-Null
    Set-Content -Path $Arret -Encoding utf8 -Value (@{ depuis = (Get-Date).ToUniversalTime().ToString("o") } | ConvertTo-Json -Compress)
    Disable-ScheduledTask -TaskName "Lyrics Vocab Sauvegarde" -ErrorAction SilentlyContinue | Out-Null
    # 2. Script de surveillance et backend (l'arrêt d'une tâche ne ferme pas ses enfants). Le
    #    tunnel reste : le téléphone joindra le veilleur.
    Stop-ScheduledTask -TaskName "Lyrics Vocab Backend" -ErrorAction SilentlyContinue
    foreach ($P in (Processus "start_backend\.ps1|-m app\.serveur|uvicorn app\.main")) {
        Stop-Process -Id $P.ProcessId -Force -ErrorAction SilentlyContinue
    }
    # 3. Base de données : arrêt propre.
    if (Test-Path "$Pg/pg_ctl.exe") { & "$Pg/pg_ctl.exe" -D "$Racine/pgdata" stop -m fast *> $null }
    # 4. IA : Ollama fermé (le modèle est déchargé avec lui) ; plus de lancement à l'ouverture de
    #    session. Pas de « ollama stop » : IA déjà arrêtée, cette commande relance Ollama, qui
    #    garde sa sortie ouverte, et le script attendait sans fin (le veilleur ne démarrait pas).
    Get-Process "ollama app", ollama, llama-server -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    if (Test-Path $LienOllama) { Move-Item $LienOllama $LienOllamaPause -Force }
    # 5. Veilleur et tunnel (tâches réactivées si l'ancienne version de ce script les avait
    #    désactivées) ; tunnel.ps1 garde l'adresse publiée.
    foreach ($T in "Lyrics Vocab Backend", "Lyrics Vocab Tunnel") { Enable-ScheduledTask -TaskName $T -ErrorAction SilentlyContinue | Out-Null }
    Start-ScheduledTask -TaskName "Lyrics Vocab Backend"
    if ((Processus "tunnel\.ps1").Count -eq 0) { Start-ScheduledTask -TaskName "Lyrics Vocab Tunnel" }
    Attendre "veilleur" 30
    Journal "arrêt terminé (veilleur : $((Repondant) -eq 'veilleur'))"
}

function Demarrer {
    Journal "démarrage demandé"
    # « Tout lancer » lève aussi le mode pause de l'IA (ancien bouton « Mettre en pause »).
    Remove-Item $Arret, "$Racine/etat/pause.json" -ErrorAction SilentlyContinue
    # Le veilleur libère les ports 8000 et 8001 pour le backend.
    Stop-ScheduledTask -TaskName "Lyrics Vocab Backend" -ErrorAction SilentlyContinue
    foreach ($P in (Processus "start_backend\.ps1|-m app\.veilleur")) {
        Stop-Process -Id $P.ProcessId -Force -ErrorAction SilentlyContinue
    }
    # L'application Ollama (icône et fenêtre) n'est plus lancée, ni ici ni avec Windows : elle
    # ouvrait sa fenêtre et un terminal. Le raccourci de démarrage reste donc renommé.
    if (Test-Path $LienOllama) { Move-Item $LienOllama $LienOllamaPause -Force }
    foreach ($T in $Taches) { Enable-ScheduledTask -TaskName $T -ErrorAction SilentlyContinue | Out-Null }
    # start_backend.ps1 démarre l'IA (ollama serve, sans fenêtre), PostgreSQL puis le backend ;
    # tunnel.ps1 publie l'adresse Funnel.
    Start-ScheduledTask -TaskName "Lyrics Vocab Backend"
    if ((Processus "tunnel\.ps1").Count -eq 0) { Start-ScheduledTask -TaskName "Lyrics Vocab Tunnel" }
    Attendre "backend" 90
    Journal "démarrage terminé (serveur : $(BackendRepond))"
}

switch ($Action) {
    "Etat" { Fenetre ("État de Lyrics & Vocab :`n`n" + (Resume (Etat))) }
    "Arreter" { Arreter; Fenetre ("Lyrics & Vocab est arrêté.`n`n" + (Resume (Etat))) }
    "Demarrer" { Demarrer; Fenetre ("Lyrics & Vocab est relancé.`n`n" + (Resume (Etat))) }
    "Basculer" {
        if (-not (EstCoupe)) {
            Arreter
            Fenetre ("Lyrics & Vocab est arrêté : l'IA, la base et le serveur ne consomment plus rien.`nSeul un petit veilleur reste, pour relancer depuis le téléphone (Réglages → PC → Tout lancer).`nDouble-clique de nouveau sur le raccourci pour tout relancer.`n`n" + (Resume (Etat)))
        } else {
            Demarrer
            Fenetre ("Lyrics & Vocab est relancé.`nL'IA charge son modèle à la première demande (une dizaine de secondes).`n`n" + (Resume (Etat)))
        }
    }
}
