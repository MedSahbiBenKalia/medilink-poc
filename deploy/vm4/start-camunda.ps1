# VM4 (Azure, Windows Server) : demarre Camunda 7 (moteur + REST, Tasklist, Cockpit, Admin ; port 8080).
# Passe par l'agent du panneau (meme commande que le bouton du panneau du PC) : l'agent est demarre s'il ne tourne pas.
#
# Usage (PowerShell, depuis le depot, apres un git pull) :
#   powershell -ExecutionPolicy Bypass -File deploy\vm4\start-camunda.ps1
#
# Relancable : si le port 8080 repond deja, rien n'est fait. Attend jusqu'a 5 minutes (le 1er demarrage est lent).
# Apres le 1er demarrage : deployer les processus et creer les comptes : deploy\vm4\deploy-processes.ps1
param(
    [string]$Machine = 'vm4',
    [int]$Port = 7070,
    [int]$AttenteS = 300
)

$ErrorActionPreference = 'Stop'
$base = "http://localhost:$Port/api/m/$Machine"

function Test-Port([int]$p) { return [bool](Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue) }

if (-not (Test-Port $Port)) {
    Write-Host 'Agent du panneau absent : demarrage...'
    & (Join-Path $PSScriptRoot 'start-agent.ps1') -Machine $Machine -Port $Port
    if ($LASTEXITCODE -ne 0) { exit 1 }
}

if (Test-Port 8080) {
    Write-Host 'camunda : deja en marche.'
} else {
    $r = Invoke-RestMethod -Method Post -Uri "$base/brique/camunda/demarrer" -TimeoutSec 15
    Write-Host "camunda : demarrage lance (tache $($r.job))."
}

$debut = Get-Date
$pret = $false
do {
    Start-Sleep -Seconds 3
    $ecoule = [int]((Get-Date) - $debut).TotalSeconds
    try { $v = Invoke-RestMethod 'http://localhost:8080/engine-rest/version' -TimeoutSec 4; $pret = [bool]$v.version } catch { $pret = $false }
    if (-not $pret) { Write-Host ("  {0,3} s : en attente du moteur Camunda (port 8080)" -f $ecoule) }
} while (-not $pret -and $ecoule -lt $AttenteS)

Write-Host ''
& (Join-Path $PSScriptRoot 'status.ps1')
if (-not $pret) { Write-Host "ATTENTION : le moteur ne repond pas apres $AttenteS s (voir panel\logs\camunda.log)." -ForegroundColor Red; exit 1 }
