#!/usr/bin/env bash
# Sauvegarde quotidienne des bases (K.2, SAV-01 à SAV-05) : version Linux de
# sauvegarde_quotidienne.ps1. Connexion locale par le compte Linux (aucun mot de passe).
# Copie hors du PC (SAV-02) : dossier $COPIE s'il est donné, sinon avertissement au journal.
set -uo pipefail
RACINE="${RACINE:-/srv/lyrics-vocab}"
BASE="${BASE:-lyrics_vocab}"
RETENTION="${RETENTION:-14}"
COPIE="${COPIE:-}"
DOSSIER="$RACINE/sauvegardes"
JOURNAL="$RACINE/logs/sauvegarde.log"
mkdir -p "$DOSSIER" "$RACINE/logs"
DATE="$(date +%F)"
CIBLE="$DOSSIER/${BASE}_$DATE.dump"
DEBUT="$(date +%s%3N)"

journal() {  # resultat detail
    local niveau=info; [ "$1" = OK ] || niveau=erreur
    printf '{"horodatage": "%s", "evenement": "sauvegarde", "niveau": "%s", "fichier": "%s", "resultat": "%s", "detail": "%s", "duree_ms": %s}\n' \
        "$(date -u +%FT%T.%3NZ)" "$niveau" "$CIBLE" "$1" "$2" "$(( $(date +%s%3N) - DEBUT ))" >> "$JOURNAL"
}
echec() { journal ECHEC "$1"; exit 1; }

pg_dump -Fc -f "$CIBLE" "$BASE" || echec "pg_dump a échoué"
TAILLE="$(stat -c %s "$CIBLE")"
[ "$TAILLE" -ge 1024 ] || echec "fichier de sauvegarde anormalement petit ($TAILLE octets)"
FICHIERS=("$CIBLE")
# Bases des amis (une par compte Tailscale, voir backend/app/core/locataires.py).
AMIS="$(psql -d postgres -Atc "SELECT datname FROM pg_database WHERE datname LIKE '${BASE}_u_%'")" \
    || echec "liste des bases impossible"
for AMI in $AMIS; do
    pg_dump -Fc -f "$DOSSIER/${AMI}_$DATE.dump" "$AMI" || echec "pg_dump de $AMI a échoué"
    FICHIERS+=("$DOSSIER/${AMI}_$DATE.dump")
done
if [ -n "$COPIE" ]; then
    mkdir -p "$COPIE" && cp -f "${FICHIERS[@]}" "$COPIE/" || journal AVERTISSEMENT "copie impossible vers $COPIE"
fi
find "$DOSSIER" -name '*.dump' -mtime +"$RETENTION" -delete
journal OK "taille=$TAILLE bases=${#FICHIERS[@]}"
# Marqueur lu par le script de contrôle : date de la dernière sauvegarde réussie.
echo "$DATE" > "$DOSSIER/derniere_reussie.txt"
