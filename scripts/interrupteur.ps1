# Marche / arrêt de Lyrics & Vocab sur ce PC (raccourci du bureau « Lyrics & Vocab — marche/arrêt »).
# Arrêt : IA (Ollama et son modèle, environ 6 Go), backend, base PostgreSQL, accès Internet
# (tunnel), et leurs tâches planifiées, désactivées pour que rien ne reparte tout seul (même
# après un redémarrage du PC). Tailscale reste actif : c'est un outil réseau général, léger,
# dont le redémarrage demande des droits d'administrateur.
# Usage : interrupteur.ps1 [-Action Basculer|Arreter|Demarrer|Etat] [-SansFenetre]
param(
    [ValidateSet("Basculer", "Arreter", "Demarrer", "Etat")]
    [string]$Action = "Basculer",
    [string]$Racine = "C:/lyrics-vocab",
    [switch]$SansFenetre
)

$Taches = "Lyrics Vocab Backend", "Lyrics Vocab Tunnel", "Lyrics Vocab Sauvegarde"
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

function BackendRepond {
    try { Invoke-WebRequest "http://127.0.0.1:8000/api/health" -UseBasicParsing -TimeoutSec 5 | Out-Null; $true } catch { $false }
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
        "Accès Internet (script)" = (Processus "tunnel\.ps1").Count -gt 0
        "Tâches automatiques"     = ((Get-ScheduledTask -TaskName "Lyrics Vocab Backend").State -ne "Disabled")
    }
}

function Resume($E) {
    ($E.GetEnumerator() | ForEach-Object { "{0} : {1}" -f $_.Key, $(if ($_.Value) { "en marche" } else { "arrêté" }) }) -join "`n"
}

function Arreter {
    Journal "arrêt demandé"
    # 1. Plus de relance automatique (toutes les 5 min, ouverture de session, sauvegarde).
    foreach ($T in $Taches) { Disable-ScheduledTask -TaskName $T -ErrorAction SilentlyContinue | Out-Null }
    foreach ($T in $Taches) { Stop-ScheduledTask -TaskName $T -ErrorAction SilentlyContinue }
    # 2. Scripts de surveillance, backend, tunnel (l'arrêt d'une tâche ne ferme pas ses enfants).
    foreach ($P in (Processus "start_backend\.ps1|tunnel\.ps1|-m app\.serveur|uvicorn app\.main")) {
        Stop-Process -Id $P.ProcessId -Force -ErrorAction SilentlyContinue
    }
    Get-Process cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    # 3. Base de données : arrêt propre.
    if (Test-Path "$Pg/pg_ctl.exe") { & "$Pg/pg_ctl.exe" -D "$Racine/pgdata" stop -m fast *> $null }
    # 4. IA : modèle déchargé, puis Ollama fermé ; plus de lancement à l'ouverture de session.
    if (Get-Command ollama -ErrorAction SilentlyContinue) { & ollama stop llama3.1:8b *> $null }
    Get-Process "ollama app", ollama, llama-server -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    if (Test-Path $LienOllama) { Move-Item $LienOllama $LienOllamaPause -Force }
    Start-Sleep -Seconds 2
    Journal "arrêt terminé"
}

function Demarrer {
    Journal "démarrage demandé"
    # « Tout relancer » lève aussi le mode pause de l'application (Réglages → Mode pause).
    Remove-Item "$Racine/etat/pause.json" -ErrorAction SilentlyContinue
    if (Test-Path $LienOllamaPause) { Move-Item $LienOllamaPause $LienOllama -Force }
    if (-not (Get-Process ollama -ErrorAction SilentlyContinue) -and (Test-Path "$Ollama/ollama app.exe")) {
        Start-Process "$Ollama/ollama app.exe"
    }
    foreach ($T in $Taches) { Enable-ScheduledTask -TaskName $T -ErrorAction SilentlyContinue | Out-Null }
    # start_backend.ps1 démarre PostgreSQL puis le backend ; tunnel.ps1 publie l'adresse Funnel.
    Start-ScheduledTask -TaskName "Lyrics Vocab Backend"
    Start-ScheduledTask -TaskName "Lyrics Vocab Tunnel"
    for ($i = 0; $i -lt 45 -and -not (BackendRepond); $i++) { Start-Sleep -Seconds 2 }
    Journal "démarrage terminé (serveur : $(BackendRepond))"
}

switch ($Action) {
    "Etat" { Fenetre ("État de Lyrics & Vocab :`n`n" + (Resume (Etat))) }
    "Arreter" { Arreter; Fenetre ("Lyrics & Vocab est arrêté.`n`n" + (Resume (Etat))) }
    "Demarrer" { Demarrer; Fenetre ("Lyrics & Vocab est relancé.`n`n" + (Resume (Etat))) }
    "Basculer" {
        $EnMarche = (BackendRepond) -or ((Get-ScheduledTask -TaskName "Lyrics Vocab Backend").State -ne "Disabled")
        if ($EnMarche) {
            Arreter
            Fenetre ("Lyrics & Vocab est arrêté : l'IA et le serveur ne consomment plus rien.`nDouble-clique de nouveau sur le raccourci pour tout relancer.`n`n" + (Resume (Etat)))
        } else {
            Demarrer
            Fenetre ("Lyrics & Vocab est relancé.`nL'IA charge son modèle à la première demande (une dizaine de secondes).`n`n" + (Resume (Etat)))
        }
    }
}
