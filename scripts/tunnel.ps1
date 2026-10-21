# Accès depuis Internet pour les amis sans Tailscale ; adresse publiée sur la branche
# « adresse » du dépôt GitHub (adresse.json), que l'application lit quand le PC ne répond plus.
# 1. Tailscale Funnel (adresse fixe https://<pc>.<tailnet>.ts.net, port 443 : passe partout,
#    même pour le tailnet) : `tailscale funnel --bg --https=443 http://127.0.0.1:8001`.
# 2. À défaut, tunnel Cloudflare gratuit (trycloudflare), dont l'adresse change à chaque
#    démarrage et qui a besoin du port 7844 (bloqué par certains réseaux).
# Les deux arrivent sur le port public du backend (8001), où un code d'invitation est exigé.
# Lancé par la tâche planifiée « Lyrics Vocab Tunnel » (ouverture de session, puis toutes les
# 5 minutes si le script ne tourne plus).
param(
    [string]$Racine = "C:/lyrics-vocab",
    [string]$Depot = "JOHNNY-nick/lyrics-vocab",
    [int]$PortPublic = 8001,
    [int]$PortFunnel = 443
)

$Exe = "$Racine/outils/cloudflared/cloudflared.exe"
$Gh = "$Racine/outils/gh/bin/gh.exe"
$Journaux = "$Racine/logs"
$Sortie = "$Journaux/cloudflared.log"
New-Item -ItemType Directory -Force $Journaux, "$Racine/tunnel" | Out-Null
$Publiee = $null  # adresse publiée sur GitHub par ce script

function Journal([string]$Message) {
    Add-Content -Path "$Journaux/tunnel.log" -Encoding utf8 `
        -Value ("{0} {1}" -f (Get-Date).ToString("yyyy-MM-dd HH:mm:ss"), $Message)
}

function Publier([string]$Url) {
    Set-Content -Path "$Racine/tunnel/adresse.txt" -Value $Url -Encoding ascii
    $Contenu = @{ adresse = $Url; maj = (Get-Date).ToUniversalTime().ToString("o") } | ConvertTo-Json -Compress
    $Base64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Contenu))
    for ($Essai = 1; $Essai -le 5; $Essai++) {
        $Sha = & $Gh api "repos/$Depot/contents/adresse.json?ref=adresse" --jq .sha 2>$null
        & $Gh api -X PUT "repos/$Depot/contents/adresse.json" -f message="adresse du serveur" `
            -f content=$Base64 -f branch=adresse -f sha=$Sha *> $null
        if ($LASTEXITCODE -eq 0) { Journal "adresse publiée : $Url"; return $true }
        Start-Sleep -Seconds (10 * $Essai)
    }
    Journal "publication de l'adresse impossible (GitHub)"
    return $false
}

function Repond([string]$Url) {
    try {
        Invoke-WebRequest -Uri "$Url/api/health" -UseBasicParsing -TimeoutSec 20 | Out-Null
        return $true
    } catch {
        return $false
    }
}

# Adresse Funnel si Tailscale tourne et que le Funnel est ouvert sur le port 443.
function AdresseFunnel {
    try {
        $Etat = & tailscale status --json 2>$null | ConvertFrom-Json
        if ($Etat.BackendState -ne "Running") { return $null }
        $Nom = $Etat.Self.DNSName.TrimEnd('.')
        $Suffixe = if ($PortFunnel -eq 443) { "" } else { ":$PortFunnel" }
        $Config = (& tailscale funnel status 2>$null) -join "`n"
        if ($Config -match [regex]::Escape("https://$Nom$Suffixe (Funnel on)")) { return "https://$Nom$Suffixe" }
    } catch {}
    return $null
}

function ArreterCloudflared {
    Get-Process cloudflared -ErrorAction SilentlyContinue | ForEach-Object {
        Journal "arrêt de cloudflared (processus $($_.Id))"
        Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
    }
}

while ($true) {
    # --- 1. Tailscale Funnel : adresse fixe, rien à recréer ----------------------------------
    $Funnel = AdresseFunnel
    if ($Funnel -and (Repond $Funnel)) {
        ArreterCloudflared
        if ($Publiee -ne $Funnel -and (Publier $Funnel)) { $Publiee = $Funnel }
        Start-Sleep -Seconds 60
        continue
    }

    # --- 2. Tunnel Cloudflare ---------------------------------------------------------------
    Remove-Item $Sortie -ErrorAction SilentlyContinue
    # Un cloudflared resté d'une boucle précédente (script arrêté sans lui) : arrêté, sinon
    # deux tunnels tournent et l'adresse publiée peut être celle d'un tunnel mort.
    ArreterCloudflared
    # HTTP/2 (TCP) plutôt que QUIC (UDP), souvent bloqué : avec QUIC, la connexion prenait
    # parfois plus de 3 min et la surveillance recréait le tunnel en boucle.
    Journal "démarrage du tunnel"
    $Processus = Start-Process -FilePath $Exe -WindowStyle Hidden -PassThru `
        -ArgumentList @("tunnel", "--no-autoupdate", "--protocol", "http2", "--url", "http://127.0.0.1:$PortPublic") `
        -RedirectStandardError $Sortie
    $Url = $null
    for ($i = 0; $i -lt 90 -and -not $Url -and -not $Processus.HasExited; $i++) {
        Start-Sleep -Seconds 1
        $Trouve = Select-String -Path $Sortie -Pattern "https://[a-z0-9-]+\.trycloudflare\.com" -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($Trouve) { $Url = $Trouve.Matches[0].Value }
    }
    if ($Url) {
        if (Publier $Url) { $Publiee = $Url }
    } else {
        Journal "adresse du tunnel introuvable"
    }
    # Surveillance : Cloudflare peut supprimer un tunnel gratuit (« Tunnel not found ») ;
    # cloudflared réessaie alors sans fin sans s'arrêter, et l'adresse publiée ne répond plus.
    # Après 3 échecs d'affilée (environ 3 min) depuis Internet, le tunnel est recréé ; un échec
    # ne compte pas quand c'est le backend qui ne répond pas (le tunnel n'y est pour rien).
    # Funnel redevenu disponible : le tunnel est arrêté au profit de l'adresse fixe.
    $Echecs = 0
    while ($Url -and -not $Processus.HasExited -and $Echecs -lt 3) {
        Start-Sleep -Seconds 60
        $Funnel = AdresseFunnel
        if ($Funnel -and (Repond $Funnel)) { Journal "Funnel disponible : abandon du tunnel"; break }
        if (Repond $Url) {
            $Echecs = 0
            if ($Publiee -ne $Url -and (Publier $Url)) { $Publiee = $Url }  # GitHub indisponible au démarrage
        } elseif (Repond "http://127.0.0.1:8000") {
            $Echecs++
        }
    }
    if (-not $Processus.HasExited) {
        Journal "tunnel arrêté (injoignable depuis Internet, ou Funnel disponible)"
        Stop-Process -Id $Processus.Id -Force -ErrorAction SilentlyContinue
    }
    Journal "arrêt du tunnel (code $($Processus.ExitCode)), nouvelle tentative dans 30 s"
    Start-Sleep -Seconds 30
}
