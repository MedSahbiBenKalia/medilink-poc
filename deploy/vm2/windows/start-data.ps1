# VM2 (Windows) : demarre PostgreSQL (5432), RabbitMQ (5672, 15672) et Mailpit (1025, 8025).
# Meme docker-compose que sur le PC (infra\docker-compose.yml, profil "all").
#
# Usage (PowerShell, depuis le depot, apres un git pull) :
#   powershell -ExecutionPolicy Bypass -File deploy\vm2\windows\start-data.ps1
#
# Demarre d'abord le moteur Docker s'il ne repond pas (Docker Desktop, ou la distribution WSL 2 sur Windows Server).
# Au tout premier demarrage, PostgreSQL cree les bases soins, pharmacie et gestion (scripts infra\postgres\init).
# Les donnees sont gardees dans le volume Docker "pgdata".
param(
    [ValidateSet('auto', 'desktop', 'wsl')][string]$Docker = 'auto'
)

$ErrorActionPreference = 'Stop'
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
Update-PathSession

# Mode WSL : toujours passer par Start-Docker (il relance le processus qui empeche Windows d'arreter la distribution,
# et donc les conteneurs, au bout de quelques minutes d'inactivite)
if ((Get-ModeDocker $Docker) -eq 'wsl' -or -not (Test-DockerPret)) {
    Write-Host 'Demarrage / verification du moteur Docker...'
    Start-Docker $Docker
    Update-PathSession
    if (-not (Test-Commande 'docker')) { throw "La commande docker est introuvable dans le PATH : relancer PowerShell (deploy\vm2\windows\install-missing.ps1 l'a ajoutee)." }
}

$infra = Join-Path $racine 'infra'
if (-not (Test-Path (Join-Path $infra '.env'))) {
    Copy-Item (Join-Path $infra '.env.example') (Join-Path $infra '.env')
    Write-Host '.env cree a partir de .env.example'
}

Push-Location $infra
try {
    # --wait : attend que PostgreSQL et RabbitMQ soient "healthy"
    & docker compose --profile all up -d --wait --wait-timeout 180
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'ERREUR : docker compose a echoue. Voir : docker compose --profile all logs --tail 50' -ForegroundColor Red
        exit 1
    }
} finally { Pop-Location }

Write-Host ''
& (Join-Path $PSScriptRoot 'status.ps1')
