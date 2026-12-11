#!/usr/bin/env bash
# Installe l'IA (Ollama et son modèle) sur un DEUXIÈME PC sous Ubuntu, joignable seulement à
# travers Tailscale (voir DECISIONS.md, « IA sur un deuxième PC »).
# Usage, sur le deuxième PC :
#   sudo bash installer_ia_distante.sh <ip-tailscale-du-backend> [--sans-veille] [--modele NOM]
# <ip-tailscale-du-backend> : `tailscale ip -4` sur le PC du backend.
# --sans-veille : le PC ne se met plus en veille (sinon l'IA disparaît avec la veille).
set -euo pipefail

IP_BACKEND="${1:-}"
shift || true
MODELE="gemma3:4b"
SANS_VEILLE=0
while [ $# -gt 0 ]; do
    case "$1" in
        --sans-veille) SANS_VEILLE=1 ;;
        --modele) MODELE="$2"; shift ;;
        *) echo "Option inconnue : $1" >&2; exit 1 ;;
    esac
    shift
done

etape() { printf '\n\033[36m== %s\033[0m\n' "$1"; }
erreur() { printf '\033[31m%s\033[0m\n' "$1" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || erreur "Lancer avec sudo."
[[ "$IP_BACKEND" =~ ^100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] \
    || erreur "Premier argument : adresse Tailscale du PC du backend (100.x.y.z)."

etape "Tailscale"
command -v tailscale >/dev/null || erreur "Installer Tailscale (curl -fsSL https://tailscale.com/install.sh | sh), puis : sudo tailscale up"
MON_IP="$(tailscale ip -4 2>/dev/null | head -n1 || true)"
[ -n "$MON_IP" ] || erreur "Tailscale n'est pas connecté : sudo tailscale up (même compte que le PC du backend)."
echo "Ce PC : $(hostname), $MON_IP"

etape "Ollama"
if ! command -v ollama >/dev/null; then
    command -v zstd >/dev/null || apt-get install -y zstd
    command -v curl >/dev/null || apt-get install -y curl
    curl -fsSL https://ollama.com/install.sh | sh
fi
command -v ollama >/dev/null || erreur "Installation d'Ollama échouée."

# Écoute sur l'adresse Tailscale seulement : rien sur le réseau local ni sur Internet.
# Au démarrage, si Tailscale n'a pas encore son adresse, systemd relance Ollama jusqu'à ce
# qu'elle existe.
mkdir -p /etc/systemd/system/ollama.service.d
cat > /etc/systemd/system/ollama.service.d/lyrics-vocab.conf <<EOF
[Unit]
After=tailscaled.service network-online.target
Wants=tailscaled.service network-online.target
StartLimitIntervalSec=0

[Service]
Environment="OLLAMA_HOST=$MON_IP:11434"
Restart=always
RestartSec=5
EOF
systemctl daemon-reload
systemctl enable ollama >/dev/null 2>&1
systemctl restart ollama
for _ in $(seq 1 20); do
    curl -fs "http://$MON_IP:11434/api/tags" >/dev/null && break
    sleep 2
done
curl -fs "http://$MON_IP:11434/api/tags" >/dev/null || erreur "Ollama ne répond pas sur $MON_IP:11434 (journalctl -u ollama)."

etape "Pare-feu"
if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then
    ufw allow in on tailscale0 from "$IP_BACKEND" to any port 11434 proto tcp comment "Lyrics Vocab IA" >/dev/null
    ufw deny 11434/tcp comment "Lyrics Vocab IA : autres appareils" >/dev/null
    echo "ufw : port 11434 ouvert pour $IP_BACKEND seulement."
else
    echo "ufw inactif : Ollama n'écoute que sur Tailscale (joignable par les appareils de ton tailnet)."
fi

etape "Modèle $MODELE"
export OLLAMA_HOST="$MON_IP:11434"
ollama pull "$MODELE"

# Gemma 3 : version texte seul (sans la partie vision, environ 0,8 Go de moins) et contexte de
# 2048 jetons, assez pour les requêtes de l'application. Indispensable sur un PC de 8 Go.
MODELE_SERVI="$MODELE"
if [[ "$MODELE" == gemma3:* ]]; then
    MODELE_SERVI="gemma3-texte:${MODELE#gemma3:}"
    FICHIER="$(mktemp)"
    ollama show --modelfile "$MODELE" | awk '/^FROM / { n++; if (n > 1) next } { print }' > "$FICHIER"
    echo "PARAMETER num_ctx 2048" >> "$FICHIER"
    ollama create "$MODELE_SERVI" -f "$FICHIER"
    rm -f "$FICHIER"
fi

if [ "$SANS_VEILLE" -eq 1 ]; then
    etape "Veille"
    systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target >/dev/null 2>&1
    echo "Mise en veille désactivée (réactiver : systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target)."
fi

etape "Vérification"
echo "Modèles : $(curl -fs "http://$MON_IP:11434/api/tags" | grep -o '"name":"[^"]*"' | cut -d'"' -f4 | paste -sd, -)"
printf '\nSur le PC du backend, dans C:\\lyrics-vocab\\depot\\backend\\.env :\n'
printf '\033[33m    OLLAMA_URL=http://%s:11434\n    OLLAMA_MODEL=%s\033[0m\n' "$MON_IP" "$MODELE_SERVI"
echo "puis redémarrer le backend (tâche planifiée « Lyrics Vocab Backend »)."
echo "Commandes ollama sur ce PC : OLLAMA_HOST=$MON_IP:11434 ollama list"
