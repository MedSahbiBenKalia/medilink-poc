# VM4 (Azure, Windows Server) : arrete Camunda (port 8080).
# Passe par l'agent du panneau s'il tourne ; sinon arrete directement le programme java qui tient le port.
# Les donnees (processus deployes, comptes, instances) sont gardees : base H2 dans C:\camunda\camunda-h2-default.
# N'arrete pas l'agent (voir stop-agent.ps1).
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm4\stop-camunda.ps1
param(
    [string]$Machine = 'vm4',
    [int]$Port = 7070
)

$ErrorActionPreference = 'Stop'
function Get-Ecoute([int]$p) { return Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1 }

if (Get-Ecoute $Port) {
    try { $r = Invoke-RestMethod -Method Post -Uri "http://localhost:$Port/api/m/$Machine/brique/camunda/arreter" -TimeoutSec 15; Write-Host "camunda : arret lance (tache $($r.job))." }
    catch { Write-Host "camunda : $($_.Exception.Message)" -ForegroundColor Yellow }
} else {
    Write-Host 'Agent absent : arret direct du programme qui tient le port 8080.'
}

for ($i = 0; $i -lt 30 -and (Get-Ecoute 8080); $i++) { Start-Sleep -Seconds 1 }

# Reste-t-il le port ouvert ? Arret direct, mais seulement un programme java (jamais un autre programme).
$e = Get-Ecoute 8080
if ($e) {
    $nom = (Get-Process -Id $e.OwningProcess -ErrorAction SilentlyContinue).ProcessName
    if ($nom -match '^java') {
        Write-Host "Port 8080 encore ouvert ($nom, pid $($e.OwningProcess)) : arret direct."
        & taskkill /F /T /PID $e.OwningProcess | Out-Null
        Start-Sleep -Seconds 2
    } else {
        Write-Host "Port 8080 tenu par '$nom' (pid $($e.OwningProcess)) : laisse tel quel." -ForegroundColor Yellow
    }
}
if (Get-Ecoute 8080) { Write-Host 'ATTENTION : le port 8080 est encore ouvert (voir deploy\vm4\ports.ps1).' -ForegroundColor Red; exit 1 }
Write-Host 'Camunda arrete (port 8080 libre).' -ForegroundColor Green
