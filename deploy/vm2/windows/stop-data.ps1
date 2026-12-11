# VM2 (Windows) : arrete PostgreSQL, RabbitMQ et Mailpit. Les donnees sont GARDEES (volume pgdata).
# N'arrete ni l'agent du panneau, ni Tailscale, ni le moteur Docker.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm2\windows\stop-data.ps1
#
# Remise a zero complete des bases (efface tout) : cd infra ; docker compose --profile all down -v
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
Update-PathSession

if (-not (Test-DockerPret)) { Write-Host 'Docker ne repond pas : rien a arreter.'; exit 0 }

Push-Location (Join-Path $racine 'infra')
try { & docker compose --profile all down } finally { Pop-Location }
Start-Sleep -Seconds 2

# Test sur 127.0.0.1 : les "redirections Tailscale" (portproxy) restent en ecoute meme sans conteneur
$reste = @(5432, 5672, 15672, 1025, 8025 | Where-Object { Test-PortLocal $_ })
if ($reste.Count -eq 0) { Write-Host 'Donnees arretees (ports 5432 5672 15672 1025 8025 libres).' -ForegroundColor Green }
else { Write-Host "ATTENTION : ces ports sont encore ouverts : $($reste -join ', ') (voir deploy\vm2\windows\ports.ps1)" -ForegroundColor Red; exit 1 }
