#!/usr/bin/env bash
# Script de contrôle (ENV-12, OBS-02, SQL-04) : version Linux de controle.ps1.
# Usage : bash /srv/lyrics-vocab/depot/scripts/linux/controle.sh
RACINE="${RACINE:-/srv/lyrics-vocab}"
BASE="${BASE:-lyrics_vocab}"

etat() {  # nom ok detail
    if [ "$2" = 1 ]; then printf '\033[32m[ OK ]\033[0m %-12s %s\n' "$1" "$3"
    else printf '\033[31m[ KO ]\033[0m %-12s %s\n' "$1" "$3"; fi
}
ok() { "$@" >/dev/null 2>&1 && echo 1 || echo 0; }

etat "PostgreSQL" "$(ok pg_isready -q)" "$(pg_isready 2>&1)"

URL_OLLAMA="$(grep -E '^OLLAMA_URL=' "$RACINE/depot/backend/.env" 2>/dev/null | tail -1 | cut -d= -f2-)"
URL_OLLAMA="${URL_OLLAMA:-http://127.0.0.1:11434}"
if MODELES="$(curl -fs -m 3 "$URL_OLLAMA/api/tags" | jq -r '[.models[].name] | join(", ")')"; then
    etat "Ollama" 1 "$URL_OLLAMA — $MODELES"
else
    etat "Ollama" 0 "$URL_OLLAMA arrêté ou injoignable (facultatif)"
fi

if SANTE="$(curl -fs -m 3 http://127.0.0.1:8000/api/health)"; then
    etat "Backend" "$(jq -r 'if .status == "ok" then 1 else 0 end' <<< "$SANTE")" \
        "$(jq -r '"version \(.version), base \(.base), IA \(.ollama), curseur \(.curseur)"' <<< "$SANTE")"
else
    etat "Backend" 0 "ne répond pas sur 127.0.0.1:8000 (voir $RACINE/logs/uvicorn.log)"
fi

ETAT_TS="$(tailscale status --json 2>/dev/null | jq -r '"\(.BackendState) — \(.Self.DNSName)"')"
etat "Tailscale" "$([[ "$ETAT_TS" == Running* ]] && echo 1 || echo 0)" "$ETAT_TS"
FUNNEL="$(tailscale funnel status --json 2>/dev/null | jq -r '(.AllowFunnel // {} | to_entries[] | select(.value) | .key) as $c | .Web[$c].Handlers["/"].Proxy as $p | "https://\($c) → \($p)"' | head -1)"
etat "Funnel" "$([[ "$FUNNEL" == *:8001 ]] && echo 1 || echo 0)" "${FUNNEL:-désactivé}"

for SERVICE in lyrics-vocab-backend lyrics-vocab-tunnel lyrics-vocab-sauvegarde.timer; do
    ACTIF="$(systemctl --user is-active "$SERVICE" 2>/dev/null)"
    etat "${SERVICE#lyrics-vocab-}" "$([ "$ACTIF" = active ] && echo 1 || echo 0)" "$ACTIF"
done

MARQUEUR="$RACINE/sauvegardes/derniere_reussie.txt"
if [ -f "$MARQUEUR" ]; then
    AGE=$(( ($(date +%s) - $(date -d "$(cat "$MARQUEUR")" +%s)) / 3600 ))
    etat "Sauvegarde" "$([ "$AGE" -lt 48 ] && echo 1 || echo 0)" "dernière réussie le $(cat "$MARQUEUR")"
else
    etat "Sauvegarde" 0 "aucune sauvegarde réussie trouvée (SAV-T02)"
fi

LIBRE="$(free -m | awk '/^Mem:/ {print $7}')"
etat "Mémoire" "$([ "$LIBRE" -ge 1024 ] && echo 1 || echo 0)" "$LIBRE Mo disponibles"

# Contrôle d'intégrité (SQL-04) : extraits sans mot, révisions planifiées multiples.
psql -d "$BASE" -At -F "=" -c "
SELECT 'extraits_orphelins', count(*) FROM extrait e LEFT JOIN mot m ON m.id = e.mot_id
  WHERE e.deleted_at IS NULL AND (m.id IS NULL OR m.deleted_at IS NOT NULL)
UNION ALL
SELECT 'planifiees_multiples', count(*) FROM (SELECT mot_id FROM revision
  WHERE statut = 'planifiee' AND deleted_at IS NULL GROUP BY mot_id HAVING count(*) > 1) x
UNION ALL
SELECT 'mots_sans_planifiee', count(*) FROM mot m WHERE m.deleted_at IS NULL AND NOT EXISTS
  (SELECT 1 FROM revision r WHERE r.mot_id = m.id AND r.statut = 'planifiee' AND r.deleted_at IS NULL);" 2>/dev/null |
while IFS== read -r NOM NOMBRE; do
    etat "Intégrité" "$([ "$NOMBRE" = 0 ] && echo 1 || echo 0)" "$NOM : $NOMBRE"
done
