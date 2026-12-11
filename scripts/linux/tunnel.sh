#!/usr/bin/env bash
# Accès depuis Internet pour les amis sans Tailscale : version Linux de tunnel.ps1.
# 1. Tailscale Funnel (adresse fixe https://<pc>.<tailnet>.ts.net, port 443) vers le port
#    public du backend (8001), où un code d'invitation est exigé.
# 2. À défaut, tunnel Cloudflare gratuit (trycloudflare), dont l'adresse change à chaque
#    démarrage. L'adresse en service est publiée sur la branche « adresse » du dépôt GitHub
#    (adresse.json), que l'application lit quand le PC ne répond plus.
# Lancé par le service lyrics-vocab-tunnel (systemd --user).
set -uo pipefail
RACINE="${RACINE:-/srv/lyrics-vocab}"
DEPOT="${DEPOT:-JOHNNY-nick/lyrics-vocab}"
PORT_PUBLIC="${PORT_PUBLIC:-8001}"
JOURNAUX="$RACINE/logs"
SORTIE="$JOURNAUX/cloudflared.log"
mkdir -p "$JOURNAUX" "$RACINE/tunnel"
PUBLIEE=""
ECHECS_FUNNEL=0
CLOUDFLARED_PID=""

journal() { echo "$(date '+%F %T') $1" >> "$JOURNAUX/tunnel.log"; }

publier() {
    local url="$1" contenu sha essai
    echo "$url" > "$RACINE/tunnel/adresse.txt"
    contenu="$(printf '{"adresse":"%s","maj":"%s"}' "$url" "$(date -u +%FT%T.%7NZ)" | base64 -w0)"
    for essai in 1 2 3 4 5; do
        sha="$(gh api "repos/$DEPOT/contents/adresse.json?ref=adresse" --jq .sha 2>/dev/null)"
        if gh api -X PUT "repos/$DEPOT/contents/adresse.json" -f message="adresse du serveur" \
            -f content="$contenu" -f branch=adresse -f sha="$sha" >/dev/null 2>&1; then
            journal "adresse publiée : $url"; return 0
        fi
        sleep $((10 * essai))
    done
    journal "publication de l'adresse impossible (GitHub)"
    return 1
}

repond() { curl -fs -m 20 -o /dev/null "$1/api/health"; }
backend_repond() { repond "http://127.0.0.1:8000"; }

adresse_funnel() {
    local nom
    nom="$(tailscale status --json 2>/dev/null | jq -r 'select(.BackendState == "Running") | .Self.DNSName' | sed 's/\.$//')"
    [ -n "$nom" ] || return 1
    # État lu en JSON : le texte de « tailscale funnel status » change selon les versions.
    tailscale funnel status --json 2>/dev/null \
        | jq -e --arg cle "$nom:443" '.AllowFunnel[$cle] == true' >/dev/null || return 1
    echo "https://$nom"
}

# Sur le PC, le nom se résout par le tailnet, sans passer par Funnel : l'adresse publique est
# demandée à un DNS public, puis la requête passe par le relais de Tailscale, comme un visiteur.
funnel_repond_depuis_internet() {
    local hote ip
    hote="${1#https://}"
    for ip in $(curl -fs -m 15 "https://dns.google/resolve?name=$hote&type=A" | jq -r '.Answer[]? | select(.type == 1) | .data' | head -2); do
        [ "$(curl -s -m 20 --resolve "$hote:443:$ip" -o /dev/null -w '%{http_code}' "$1/api/health")" = 200 ] && return 0
    done
    return 1
}

relancer_funnel() {
    journal "Funnel injoignable depuis Internet : remise en marche"
    tailscale funnel --https=443 off >/dev/null 2>&1
    sleep 3
    tailscale funnel --bg --https=443 "http://127.0.0.1:$PORT_PUBLIC" >/dev/null 2>&1
}

arreter_cloudflared() {
    if [ -n "$CLOUDFLARED_PID" ] && kill -0 "$CLOUDFLARED_PID" 2>/dev/null; then
        journal "arrêt de cloudflared (processus $CLOUDFLARED_PID)"
        kill "$CLOUDFLARED_PID" 2>/dev/null
    fi
    CLOUDFLARED_PID=""
}
trap 'arreter_cloudflared; exit 0' TERM INT

while true; do
    # --- 1. Funnel : vérifié chaque minute depuis Internet ; au 2e échec d'affilée, remis en
    # marche ; au 4e, le tunnel Cloudflare prend le relais. Un échec ne compte pas quand c'est
    # le backend qui ne répond pas.
    if FUNNEL="$(adresse_funnel)"; then
        if funnel_repond_depuis_internet "$FUNNEL"; then
            ECHECS_FUNNEL=0
        elif backend_repond; then
            ECHECS_FUNNEL=$((ECHECS_FUNNEL + 1))
            [ "$ECHECS_FUNNEL" -eq 2 ] && relancer_funnel
        fi
        if [ "$ECHECS_FUNNEL" -lt 4 ]; then
            arreter_cloudflared
            [ "$PUBLIEE" != "$FUNNEL" ] && publier "$FUNNEL" && PUBLIEE="$FUNNEL"
            sleep 60
            continue
        fi
        journal "Funnel injoignable depuis Internet : tunnel Cloudflare en secours"
    fi

    # --- 2. Tunnel Cloudflare (HTTP/2 plutôt que QUIC, souvent bloqué).
    arreter_cloudflared
    rm -f "$SORTIE"
    journal "démarrage du tunnel"
    cloudflared tunnel --no-autoupdate --protocol http2 --url "http://127.0.0.1:$PORT_PUBLIC" 2> "$SORTIE" &
    CLOUDFLARED_PID=$!
    URL=""
    for _ in $(seq 1 90); do
        sleep 1
        kill -0 "$CLOUDFLARED_PID" 2>/dev/null || break
        URL="$(grep -oE 'https://[a-z0-9]+(-[a-z0-9]+)+\.trycloudflare\.com' "$SORTIE" | head -1)"
        [ -n "$URL" ] && break
    done
    if [ -n "$URL" ]; then
        publier "$URL" && PUBLIEE="$URL"
    else
        journal "adresse du tunnel introuvable"
    fi
    # Surveillance : après 3 échecs d'affilée depuis Internet, le tunnel est recréé ; Funnel
    # redevenu disponible : le tunnel est arrêté au profit de l'adresse fixe.
    ECHECS=0
    while [ -n "$URL" ] && kill -0 "$CLOUDFLARED_PID" 2>/dev/null && [ "$ECHECS" -lt 3 ]; do
        sleep 60
        if FUNNEL="$(adresse_funnel)" && funnel_repond_depuis_internet "$FUNNEL"; then
            journal "Funnel de nouveau joignable : abandon du tunnel"
            ECHECS_FUNNEL=0
            break
        fi
        if repond "$URL"; then
            ECHECS=0
            [ "$PUBLIEE" != "$URL" ] && publier "$URL" && PUBLIEE="$URL"
        elif backend_repond; then
            ECHECS=$((ECHECS + 1))
        fi
    done
    arreter_cloudflared
    journal "arrêt du tunnel, nouvelle tentative dans 30 s"
    sleep 30
done
