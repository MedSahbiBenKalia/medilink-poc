# VM1 (Windows) : liste tous les ports TCP en ecoute avec le programme qui les tient.
# Les ports MediLink (8000-8002 : Kong, 8091 a 8096 : services, 7070 : agent du panneau) sont marques d'une etoile.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\ports.ps1
$medilink = 7070, 8000, 8001, 8002, 8091, 8092, 8093, 8094, 8095, 8096
$procs = @{}
Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }

'{0,-2} {1,-7} {2,-26} {3}' -f '', 'PORT', 'ADRESSE', 'PROGRAMME'
Get-NetTCPConnection -State Listen | Sort-Object LocalPort, LocalAddress | ForEach-Object {
    $marque = if ($medilink -contains [int]$_.LocalPort) { '*' } else { ' ' }
    '{0,-2} {1,-7} {2,-26} {3} (pid {4})' -f $marque, $_.LocalPort, "$($_.LocalAddress):$($_.LocalPort)", $procs[[int]$_.OwningProcess], $_.OwningProcess
}
