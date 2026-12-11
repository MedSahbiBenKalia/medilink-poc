# VM1 (Windows) : liste les services en marche (patient, couverture, sejour, stock, facturation, commandes),
# la gateway Kong (conteneur, ports, routes), l'agent du panneau et l'etat de Tailscale.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\status.ps1
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
Update-PathSession
$ErrorActionPreference = 'Continue'

$services = @(@('patient', 8091), @('couverture', 8092), @('sejour', 8093), @('stock', 8094), @('facturation', 8095), @('commandes', 8096))
'{0,-13} {1,-6} {2,-8} {3,-10} {4}' -f 'SERVICE', 'PORT', 'PID', 'ETAT', 'SANTE'
foreach ($s in $services) {
    $e = Get-NetTCPConnection -LocalPort $s[1] -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($e) {
        try { $sante = (Invoke-WebRequest "http://localhost:$($s[1])/health" -UseBasicParsing -TimeoutSec 5).Content } catch { $sante = 'ne repond pas' }
        '{0,-13} {1,-6} {2,-8} {3,-10} {4}' -f $s[0], $s[1], $e.OwningProcess, 'EN MARCHE', $sante
    } else {
        '{0,-13} {1,-6} {2,-8} {3,-10} {4}' -f $s[0], $s[1], '-', 'ARRETE', '-'
    }
}

Write-Host ''
$etatKong = $null
if (Test-DockerPret) { $etatKong = (& docker inspect -f '{{.State.Status}} / sante {{.State.Health.Status}}' medilink-kong 2>$null) }
if ($etatKong) {
    Write-Host "Gateway Kong     : $etatKong (proxy 8000, admin 8001)"
    try {
        $n1 = (Invoke-RestMethod 'http://localhost:8001/services' -TimeoutSec 5).data.Count
        $n2 = (Invoke-RestMethod 'http://localhost:8001/routes' -TimeoutSec 5).data.Count
        $n3 = (Invoke-RestMethod 'http://localhost:8001/consumers' -TimeoutSec 5).data.Count
        Write-Host "                   $n1 services, $n2 routes, $n3 consommateurs ; journal : deploy\vm1\windows\logs-kong.ps1"
    } catch { Write-Host "                   l'API d'administration ne repond pas" }
} elseif (-not (Test-DockerPret)) {
    Write-Host "Gateway Kong     : ARRETEE (le moteur Docker ne repond pas ; deploy\vm1\windows\start-gateway.ps1 le demarre)"
} else {
    Write-Host 'Gateway Kong     : ARRETEE (deploy\vm1\windows\start-gateway.ps1)'
}

Write-Host ''
$a = Get-NetTCPConnection -LocalPort 7070 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if ($a) { "Agent du panneau : EN MARCHE (port 7070, pid $($a.OwningProcess))" } else { 'Agent du panneau : ARRETE' }
"Docker           : mode $(Get-ModeDocker)"
$ip = Get-IpTailscale
if ($ip) { "Tailscale        : connecte ($ip)" } else { 'Tailscale        : NON connecte (tailscale up) : les services ne joindront pas le PC.' }
