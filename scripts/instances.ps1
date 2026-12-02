# Anciennes instances du démarrage (chargé par start_backend.ps1, voir DECISIONS.md).
#
# Stop-ScheduledTask "Lyrics Vocab Backend" ferme la console de la tâche (conhost), pas le
# script start_backend.ps1 ni son backend : l'ancien backend garde le port 8000 et l'ancien code
# continue de servir, pendant que le nouveau script réessaie toutes les 60 s. Au démarrage, le
# script arrête donc toute autre instance de lui-même et ce qu'elle a lancé (backend, veilleur).

# Ligne de commande d'une instance : « powershell.exe … -File …/start_backend.ps1 », ou la
# console « conhost.exe --headless powershell.exe … -File "…/start_backend.ps1" » qui l'enveloppe.
$MotifDemarrage = '-File\s+"?[^"\s]*start_backend\.ps1'

# Processus à arrêter, parmi $Processus (objets ProcessId, ParentProcessId, CommandLine) :
# chaque instance qui n'est ni ce script ni l'un de ses ancêtres (sa console, la tâche), puis
# tous leurs descendants. Fonction pure : testée sans processus réels.
function Select-AnciennesInstances {
    param([object[]]$Processus, [int]$MonPid, [string]$Motif = $MotifDemarrage)
    $ParId = @{}
    foreach ($P in $Processus) { $ParId[[int]$P.ProcessId] = $P }
    $Ancetres = @{}
    $Courant = $MonPid
    while ($ParId.ContainsKey($Courant) -and -not $Ancetres.ContainsKey($Courant)) {
        $Ancetres[$Courant] = $true
        $Courant = [int]$ParId[$Courant].ParentProcessId
    }
    $Ancetres[$MonPid] = $true
    $Cibles = New-Object System.Collections.Generic.List[int]
    $File = New-Object System.Collections.Generic.Queue[int]
    foreach ($P in $Processus) {
        if (-not $Ancetres.ContainsKey([int]$P.ProcessId) -and "$($P.CommandLine)" -match $Motif) {
            $Cibles.Add([int]$P.ProcessId)
            $File.Enqueue([int]$P.ProcessId)
        }
    }
    while ($File.Count -gt 0) {
        $Parent = $File.Dequeue()
        foreach ($P in $Processus) {
            $Id = [int]$P.ProcessId
            if ([int]$P.ParentProcessId -eq $Parent -and -not $Ancetres.ContainsKey($Id) -and -not $Cibles.Contains($Id)) {
                $Cibles.Add($Id)
                $File.Enqueue($Id)
            }
        }
    }
    # Les scripts d'abord (sinon leur boucle relancerait le backend arrêté), puis leurs enfants.
    return ,$Cibles.ToArray()
}

# Arrête les anciennes instances ; renvoie leur nombre. $Journal reçoit un message par processus.
function Stop-AnciennesInstances {
    param([string]$Motif = $MotifDemarrage, [scriptblock]$Journal = { param($Message) })
    $Processus = @(Get-CimInstance Win32_Process | Select-Object ProcessId, ParentProcessId, CommandLine)
    $Cibles = Select-AnciennesInstances -Processus $Processus -MonPid $PID -Motif $Motif
    foreach ($Id in $Cibles) {
        & $Journal "arrêt d'une ancienne instance du démarrage ou de son backend (processus $Id)"
        Stop-Process -Id $Id -Force -ErrorAction SilentlyContinue
    }
    return $Cibles.Count
}
