# VM4 (Azure, Windows Server) : deploie les 2 processus (BPMN + formulaires) dans Camunda et cree les groupes et comptes de demonstration.
# A lancer sur la VM4 une fois Camunda demarre. Relancable sans danger : le deploiement ignore les fichiers inchanges
# (enable-duplicate-filtering) et la creation des comptes saute ceux qui existent.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm4\deploy-processes.ps1
# Les scripts utilises sont ceux de bpmn\ (URL du moteur : CamundaRestUrl de bpmn\config.psd1, localhost:8080 = cette VM).
param(
    [int]$AttenteS = 120
)

$ErrorActionPreference = 'Stop'
$bpmn = (Resolve-Path (Join-Path $PSScriptRoot '..\..\bpmn')).Path

Write-Host 'Attente du moteur Camunda (http://localhost:8080)...'
$pret = $false
for ($i = 0; $i -lt ($AttenteS / 3) -and -not $pret; $i++) {
    try { $pret = [bool](Invoke-RestMethod 'http://localhost:8080/engine-rest/version' -TimeoutSec 4).version } catch { Start-Sleep -Seconds 3 }
}
if (-not $pret) { Write-Host 'Le moteur ne repond pas : lancer deploy\vm4\start-camunda.ps1' -ForegroundColor Red; exit 1 }

foreach ($s in 'deploy.ps1', 'setup-users.ps1', 'deploy-processus2.ps1', 'setup-users-processus2.ps1') {
    Write-Host ''
    Write-Host "=== $s" -ForegroundColor Cyan
    Push-Location $bpmn
    try { & (Join-Path $bpmn $s) | Select-Object -Last 6 } catch { Write-Host "ECHEC : $($_.Exception.Message)" -ForegroundColor Red; Pop-Location; exit 1 }
    Pop-Location
}

Write-Host ''
& (Join-Path $PSScriptRoot 'status.ps1')
