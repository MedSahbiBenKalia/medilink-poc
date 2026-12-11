# VM1 (Windows) : arrete la gateway Kong (supprime le conteneur medilink-kong). N'arrete ni les services ni l'agent.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\stop-gateway.ps1
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
Update-PathSession

if (Test-DockerPret) {
    Push-Location (Join-Path $racine 'gateway')
    try { & docker compose down } finally { Pop-Location }
} else {
    Write-Host 'Docker ne repond pas : rien a arreter.'
}
Start-Sleep -Seconds 1

# Test sur 127.0.0.1 : la redirection Tailscale (portproxy, mode WSL) reste en ecoute meme sans conteneur
$reste = @(8000, 8001 | Where-Object { Test-PortLocal $_ })
if ($reste.Count -eq 0) { Write-Host 'Gateway arretee (ports 8000 et 8001 libres).' -ForegroundColor Green }
else { Write-Host "ATTENTION : ces ports sont encore ouverts : $($reste -join ', '). Voir : deploy\vm1\windows\ports.ps1" -ForegroundColor Red; exit 1 }
