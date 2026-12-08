# VM3 (Azure, Windows Server) : liste tous les ports TCP en ecoute avec le programme qui les tient.
# Les ports MediLink (8101 a 8104 : partenaires, 7070 : agent du panneau) sont marques d'une etoile.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm3\ports.ps1
$medilink = 7070, 8101, 8102, 8103, 8104
$procs = @{}
Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }

'{0,-2} {1,-7} {2,-26} {3}' -f '', 'PORT', 'ADRESSE', 'PROGRAMME'
Get-NetTCPConnection -State Listen | Sort-Object LocalPort, LocalAddress | Group-Object LocalPort | ForEach-Object {
    $c = $_.Group | Select-Object -First 1
    $marque = if ($medilink -contains [int]$_.Name) { '*' } else { ' ' }
    '{0,-2} {1,-7} {2,-26} {3} (pid {4})' -f $marque, $c.LocalPort, "$($c.LocalAddress):$($c.LocalPort)", $procs[[int]$c.OwningProcess], $c.OwningProcess
}
