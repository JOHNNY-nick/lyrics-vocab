# Copie hors du PC (SAV-02) des sauvegardes faites sur le PC Ubuntu (scripts/linux/sauvegarde.sh) :
# ce PC Windows les récupère chaque soir dans OneDrive. La clé SSH dédiée ne permet que
# l'envoi d'une archive du dossier des sauvegardes (restrict, command="tar ..." dans
# authorized_keys) : aucune autre commande, aucun autre fichier.
# Lancé par la tâche planifiée « Lyrics Vocab Copie des sauvegardes » (23:30, rattrapage au démarrage).
param(
    # compte@adresse Tailscale du PC Ubuntu, donné par la tâche planifiée (hors du dépôt).
    [Parameter(Mandatory = $true)][string]$Serveur,
    [string]$Cle = "$env:USERPROFILE\.ssh\lyrics_vocab_sauvegardes",
    [string]$Hotes = "$env:USERPROFILE\.ssh\known_hosts_lyrics",
    [string]$Copie = $(if ($env:OneDrive) { "$env:OneDrive\lyrics-vocab-sauvegardes" } else { "C:\lyrics-vocab\sauvegardes-ubuntu" }),
    [string]$Journal = "C:\lyrics-vocab\logs\copie_sauvegardes.log",
    [int]$Retention = 14
)
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force $Copie, (Split-Path $Journal) | Out-Null
$Archive = Join-Path $env:TEMP "lyrics-vocab-sauvegardes.tar"

function Ecrire([string]$Message) {
    Add-Content -Path $Journal -Encoding utf8 -Value ("{0} {1}" -f (Get-Date).ToString("yyyy-MM-dd HH:mm:ss"), $Message)
}

try {
    # Redirection par cmd : l'archive est binaire, PowerShell ne doit pas la transformer.
    cmd /c "ssh -i `"$Cle`" -o BatchMode=yes -o IdentitiesOnly=yes -o ConnectTimeout=30 -o UserKnownHostsFile=`"$Hotes`" $Serveur archive > `"$Archive`""
    if ($LASTEXITCODE -ne 0) { throw "connexion au PC Ubuntu impossible (code $LASTEXITCODE)" }
    $Liste = tar -tf $Archive
    if ($LASTEXITCODE -ne 0 -or -not ($Liste -match '\.dump$')) { throw "archive vide ou illisible" }
    tar -xf $Archive -C $Copie
    if ($LASTEXITCODE -ne 0) { throw "extraction impossible (code $LASTEXITCODE)" }
    Get-ChildItem $Copie -Filter *.dump | Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-$Retention) } | Remove-Item
    $Derniere = (Get-Content (Join-Path $Copie "derniere_reussie.txt") -ErrorAction SilentlyContinue | Select-Object -First 1)
    Ecrire "OK : $(@($Liste -match '\.dump$').Count) sauvegarde(s) copiée(s) dans $Copie, dernière du $Derniere"
} catch {
    Ecrire "ECHEC : $($_.Exception.Message)"
    exit 1
} finally {
    Remove-Item $Archive -ErrorAction SilentlyContinue
}
