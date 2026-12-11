# VM1 (Windows) : demarre la gateway Kong (Docker, mode sans base) a cote des 6 services.
#
# Usage (depuis le depot, apres un git pull et install-missing.ps1) :
#   powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\start-gateway.ps1
#   ... -Config config/pc-4vm.json     # autre config du panneau
#
# Ecrit gateway\.env a partir de la config du panneau (adresses Tailscale des briques), recree le conteneur
# medilink-kong, attend qu'il soit en bonne sante, puis fait un controle (une requete sans cle doit donner 401).
# Point d'entree : http://100.106.0.2:8000/api/...   Administration : http://localhost:8001 (sur la machine)
# Journal des requetes en direct : deploy\vm1\windows\logs-kong.ps1
param(
    [string]$Config = 'config/pc-4vm.json',
    [ValidateSet('auto', 'desktop', 'wsl')][string]$Docker = 'auto'
)

$ErrorActionPreference = 'Stop'
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
Update-PathSession

# Mode WSL : toujours passer par Start-Docker (il relance le processus qui empeche Windows d'arreter la distribution)
if ((Get-ModeDocker $Docker) -eq 'wsl' -or -not (Test-DockerPret)) {
    Write-Host 'Demarrage / verification du moteur Docker...'
    Start-Docker $Docker
    Update-PathSession
    if (-not (Test-Commande 'docker')) { throw "La commande docker est introuvable dans le PATH : relancer PowerShell (install-missing.ps1 l'a ajoutee)." }
}
if (-not (Get-IpTailscale)) { Write-Host 'ATTENTION : Tailscale non connecte : Kong ne joindra pas le PC (ESB) ni Camunda.' -ForegroundColor Yellow }

Write-Host "--- Configuration (panneau : $Config)"
Push-Location (Join-Path $racine 'panel')
try { & node ..\deploy\vm1\lib\appliquer-config.js --config $Config --machine railway } finally { Pop-Location }
if ($LASTEXITCODE -ne 0) { exit 1 }

Write-Host ''
Write-Host '--- Demarrage de Kong'
Push-Location (Join-Path $racine 'gateway')
try {
    & docker compose up -d --force-recreate --wait --wait-timeout 90
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'ERREUR : Kong n''est pas en bonne sante. Journal :' -ForegroundColor Red
        & docker compose logs --tail 30 kong
        exit 1
    }
} finally { Pop-Location }

Write-Host ''
Write-Host '--- Controle'
Start-Sleep -Seconds 1
$code = 0
try { $code = [int](Invoke-WebRequest 'http://localhost:8000/api/patients/IPG-0001' -UseBasicParsing -TimeoutSec 10).StatusCode }
catch { if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode } }
if ($code -eq 401) { Write-Host 'Sans cle : 401 (attendu) : la gateway repond et refuse bien.' -ForegroundColor Green }
else { Write-Host "ATTENTION : sans cle, code $code (attendu 401)" -ForegroundColor Yellow }
try {
    $s = (Invoke-RestMethod 'http://localhost:8001/services' -TimeoutSec 10).data.Count
    $r = (Invoke-RestMethod 'http://localhost:8001/routes' -TimeoutSec 10).data.Count
    $c = (Invoke-RestMethod 'http://localhost:8001/consumers' -TimeoutSec 10).data.Count
    Write-Host "Services : $s | Routes : $r | Consommateurs : $c"
} catch { Write-Host "API d'administration : $($_.Exception.Message)" -ForegroundColor Yellow }
Write-Host 'Depuis le PC : .\deploy\tests\vm1\test-gateway.ps1'
