#!/usr/bin/env bash
# Préparation du PC Ubuntu qui accueille le backend, la base et l'IA (voir DECISIONS.md,
# « Backend sur le PC Ubuntu »). Seule étape qui demande les droits administrateur ; tout le
# reste se fait avec le compte de l'utilisateur (services systemd --user).
# Usage : sudo bash installer_root.sh
set -euo pipefail

UTILISATEUR="${SUDO_USER:-}"
RACINE=/srv/lyrics-vocab
[ "$(id -u)" -eq 0 ] || { echo "Lancer avec sudo." >&2; exit 1; }
[ -n "$UTILISATEUR" ] && [ "$UTILISATEUR" != root ] || { echo "Lancer avec sudo depuis le compte de l'utilisateur, pas en root." >&2; exit 1; }
etape() { printf '\n\033[36m== %s\033[0m\n' "$1"; }

etape "Paquets : PostgreSQL et gh (publication de l'adresse sur GitHub)"
apt-get update -q
apt-get install -y -q postgresql gh
systemctl enable --now postgresql

etape "PostgreSQL : rôle $UTILISATEUR (connexion locale par le compte Linux, sans mot de passe)"
if ! sudo -u postgres psql -tAc "SELECT 1 FROM pg_roles WHERE rolname = '$UTILISATEUR'" | grep -q 1; then
    sudo -u postgres createuser --createdb "$UTILISATEUR"
fi
echo "rôle prêt (droit de créer les bases des amis)"

etape "Ollama : écoute sur ce PC seulement, un modèle chargé à la fois"
mkdir -p /etc/systemd/system/ollama.service.d
cat > /etc/systemd/system/ollama.service.d/lyrics-vocab.conf <<'EOF'
[Service]
Environment="OLLAMA_HOST=127.0.0.1:11434"
Environment="OLLAMA_MAX_LOADED_MODELS=1"
Environment="OLLAMA_NUM_PARALLEL=1"
Restart=always
RestartSec=5
EOF
systemctl daemon-reload
systemctl restart ollama

etape "Pare-feu : plus de port 11434 ouvert"
if command -v ufw >/dev/null; then
    for regle in "allow from 100.109.75.97 to any port 11434 proto tcp" \
                 "allow in on tailscale0 from 100.109.75.97 to any port 11434 proto tcp" \
                 "deny 11434/tcp"; do
        # shellcheck disable=SC2086
        ufw delete $regle >/dev/null 2>&1 || true
    done
    ufw status | head -1
fi

etape "Tailscale : $UTILISATEUR peut gérer Serve et Funnel sans sudo"
tailscale set --operator="$UTILISATEUR"

etape "Services de $UTILISATEUR lancés au démarrage, sans ouverture de session"
loginctl enable-linger "$UTILISATEUR"

etape "Dossier $RACINE"
install -d -o "$UTILISATEUR" -g "$UTILISATEUR" -m 755 "$RACINE"
install -d -o "$UTILISATEUR" -g "$UTILISATEUR" -m 700 "$RACINE/secrets"

printf '\n\033[32mTerminé. La suite se fait sans sudo.\033[0m\n'
