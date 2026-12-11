# VM2 (Windows) : liste tous les ports TCP en ecoute avec le programme qui les tient.
# Les ports MediLink (5432, 5672, 15672, 1025, 8025 : donnees, 7070 : agent du panneau) sont marques d'une etoile.
# Avec Docker dans WSL 2, 5432... apparaissent tenus par "svchost" (redirection Tailscale) et "wslrelay" : c'est normal.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm2\windows\ports.ps1
$medilink = 1025, 5432, 5672, 7070, 8025, 15672
$procs = @{}
Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }

'{0,-2} {1,-7} {2,-26} {3}' -f '', 'PORT', 'ADRESSE', 'PROGRAMME'
Get-NetTCPConnection -State Listen | Sort-Object LocalPort, LocalAddress | ForEach-Object {
    $marque = if ($medilink -contains [int]$_.LocalPort) { '*' } else { ' ' }
    '{0,-2} {1,-7} {2,-26} {3} (pid {4})' -f $marque, $_.LocalPort, "$($_.LocalAddress):$($_.LocalPort)", $procs[[int]$_.OwningProcess], $_.OwningProcess
}
