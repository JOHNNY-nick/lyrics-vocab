# Crée les tâches planifiées (ENV-02, ENV-11, SAV-01).
# - « Lyrics Vocab Backend » : PostgreSQL puis le backend, fenêtre masquée, relancé s'il s'arrête.
# - « Lyrics Vocab Tunnel » : tunnel Cloudflare pour les amis sans Tailscale (scripts/tunnel.ps1).
# - « Lyrics Vocab Sauvegarde » : chaque jour à l'heure choisie, rattrapée si l'heure est manquée.
# Backend et tunnel sont aussi relancés toutes les 5 minutes s'ils ne tournent plus (une copie
# déjà lancée est laissée telle quelle : IgnoreNew) ; ils s'étaient arrêtés une nuit sans retour.
# Sans droits administrateur (par défaut) : démarrage à l'ouverture de la session Windows.
# Avec -AuDemarrage (console administrateur) : démarrage avec Windows, même sans session ouverte ;
# le mot de passe Windows est alors demandé une fois.
param(
    [string]$Racine = "C:/lyrics-vocab",
    [string]$HeureSauvegarde = "21:00",
    [switch]$AuDemarrage
)
$ErrorActionPreference = "Stop"
$Utilisateur = "$env:USERDOMAIN\$env:USERNAME"
$Parametres = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -MultipleInstances IgnoreNew

# Relance toutes les 5 minutes, pendant 10 ans (sans durée, Windows PowerShell 5.1 refuse).
$Surveillance = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
    -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)

# Console sans fenêtre (conhost --headless) : avec Windows Terminal comme terminal par défaut,
# -WindowStyle Hidden ouvre quand même une fenêtre, et la fermer arrête le backend ou le tunnel.
function Action([string]$Script) {
    New-ScheduledTaskAction -Execute "conhost.exe" `
        -Argument "--headless powershell.exe -ExecutionPolicy Bypass -NoProfile -WindowStyle Hidden -File `"$Racine/depot/scripts/$Script`""
}

if ($AuDemarrage) {
    $Mdp = Read-Host "Mot de passe Windows de $Utilisateur" -AsSecureString
    $Clair = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Mdp))
    $Declencheur = New-ScheduledTaskTrigger -AtStartup
    Register-ScheduledTask -TaskName "Lyrics Vocab Backend" -Action (Action "start_backend.ps1") `
        -Trigger @($Declencheur, $Surveillance) -Settings $Parametres -User $Utilisateur -Password $Clair -Force | Out-Null
    Register-ScheduledTask -TaskName "Lyrics Vocab Tunnel" -Action (Action "tunnel.ps1") `
        -Trigger @($Declencheur, $Surveillance) -Settings $Parametres -User $Utilisateur -Password $Clair -Force | Out-Null
    Register-ScheduledTask -TaskName "Lyrics Vocab Sauvegarde" -Action (Action "sauvegarde_quotidienne.ps1") `
        -Trigger (New-ScheduledTaskTrigger -Daily -At $HeureSauvegarde) -Settings $Parametres `
        -User $Utilisateur -Password $Clair -Force | Out-Null
} else {
    $Principal = New-ScheduledTaskPrincipal -UserId $Utilisateur -LogonType Interactive -RunLevel Limited
    $Ouverture = New-ScheduledTaskTrigger -AtLogOn -User $Utilisateur
    Register-ScheduledTask -TaskName "Lyrics Vocab Backend" -Action (Action "start_backend.ps1") `
        -Trigger @($Ouverture, $Surveillance) -Settings $Parametres -Principal $Principal -Force | Out-Null
    Register-ScheduledTask -TaskName "Lyrics Vocab Tunnel" -Action (Action "tunnel.ps1") `
        -Trigger @($Ouverture, $Surveillance) -Settings $Parametres -Principal $Principal -Force | Out-Null
    Register-ScheduledTask -TaskName "Lyrics Vocab Sauvegarde" -Action (Action "sauvegarde_quotidienne.ps1") `
        -Trigger (New-ScheduledTaskTrigger -Daily -At $HeureSauvegarde) -Settings $Parametres `
        -Principal $Principal -Force | Out-Null
}
Get-ScheduledTask -TaskName "Lyrics Vocab*" | Format-Table TaskName, State
