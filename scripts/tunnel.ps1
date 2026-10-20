# Tunnel Cloudflare gratuit (trycloudflare) vers le backend, pour les amis sans Tailscale.
# L'adresse change à chaque démarrage : elle est publiée sur la branche « adresse » du dépôt
# GitHub (adresse.json), que l'application mobile lit quand le PC ne répond plus.
# Lancé par la tâche planifiée « Lyrics Vocab Tunnel » à l'ouverture de session.
param(
    [string]$Racine = "C:/lyrics-vocab",
    [string]$Depot = "JOHNNY-nick/lyrics-vocab"
)

$Exe = "$Racine/outils/cloudflared/cloudflared.exe"
$Gh = "$Racine/outils/gh/bin/gh.exe"
$Journaux = "$Racine/logs"
$Sortie = "$Journaux/cloudflared.log"
New-Item -ItemType Directory -Force $Journaux, "$Racine/tunnel" | Out-Null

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

while ($true) {
    Remove-Item $Sortie -ErrorAction SilentlyContinue
    # Un cloudflared resté d'une boucle précédente (script arrêté sans lui) : arrêté, sinon
    # deux tunnels tournent et l'adresse publiée peut être celle d'un tunnel mort.
    Get-Process cloudflared -ErrorAction SilentlyContinue | ForEach-Object {
        Journal "arrêt d'un ancien cloudflared (processus $($_.Id))"
        Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue
    }
    # HTTP/2 (TCP 443) plutôt que QUIC (UDP 7844), souvent bloqué : avec QUIC, la connexion
    # prenait parfois plus de 3 min et la surveillance recréait le tunnel en boucle.
    Journal "démarrage du tunnel"
    $Processus = Start-Process -FilePath $Exe -WindowStyle Hidden -PassThru `
        -ArgumentList @("tunnel", "--no-autoupdate", "--protocol", "http2", "--url", "http://127.0.0.1:8000") `
        -RedirectStandardError $Sortie
    $Url = $null
    for ($i = 0; $i -lt 90 -and -not $Url -and -not $Processus.HasExited; $i++) {
        Start-Sleep -Seconds 1
        $Trouve = Select-String -Path $Sortie -Pattern "https://[a-z0-9-]+\.trycloudflare\.com" -ErrorAction SilentlyContinue |
            Select-Object -First 1
        if ($Trouve) { $Url = $Trouve.Matches[0].Value }
    }
    if ($Url) { $Publiee = Publier $Url } else { Journal "adresse du tunnel introuvable" }
    # Surveillance : Cloudflare peut supprimer un tunnel gratuit (« Tunnel not found ») ;
    # cloudflared réessaie alors sans fin sans s'arrêter, et l'adresse publiée ne répond plus.
    # Après 3 échecs d'affilée (environ 3 min) depuis Internet, le tunnel est recréé ; un échec
    # ne compte pas quand c'est le backend qui ne répond pas (le tunnel n'y est pour rien).
    $Echecs = 0
    while ($Url -and -not $Processus.HasExited -and $Echecs -lt 3) {
        Start-Sleep -Seconds 60
        try {
            Invoke-WebRequest -Uri "$Url/api/health" -UseBasicParsing -TimeoutSec 20 | Out-Null
            $Echecs = 0
            if (-not $Publiee) { $Publiee = Publier $Url }  # GitHub indisponible au démarrage
        } catch {
            try {
                Invoke-WebRequest -Uri "http://127.0.0.1:8000/api/health" -UseBasicParsing -TimeoutSec 10 | Out-Null
                $Echecs++
            } catch {}
        }
    }
    if (-not $Processus.HasExited) {
        Journal "tunnel injoignable depuis Internet : redémarrage"
        Stop-Process -Id $Processus.Id -Force -ErrorAction SilentlyContinue
    }
    Journal "arrêt du tunnel (code $($Processus.ExitCode)), nouvelle tentative dans 30 s"
    Start-Sleep -Seconds 30
}
