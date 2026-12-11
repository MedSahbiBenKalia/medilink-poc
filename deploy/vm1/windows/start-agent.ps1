# VM1 (Windows) : demarre le panneau MediLink en mode agent (machine "railway").
# Le panneau du PC peut alors demarrer / arreter / suivre les 6 services et la gateway Kong depuis son interface.
#
# Usage (PowerShell) :
#   powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\start-agent.ps1
#
# Prerequis :
#   - la machine "railway" existe dans panel\config\pc-4vm.json (git pull)
#   - panel\.token contient le MEME jeton que sur le PC (install-missing.ps1 -Jeton <jeton>)
#
# L'agent tourne en tache de fond (fenetre cachee) et survit a la deconnexion RDP (pas a la fermeture de session).
# Log : %USERPROFILE%\logs\panel.log (et panel.err.log). Machine : -Machine railway (par defaut, c'est l'identifiant de la VM1 dans les configs).
param(
    [string]$Machine = 'railway',
    [string]$Config = 'config/pc-4vm.json',
    [int]$Port = 7070
)

$ErrorActionPreference = 'Stop'
# PATH a jour (commande docker.cmd ajoutee par install-missing.ps1) : l'agent et ses briques en heritent
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$panel = Join-Path $racine 'panel'
$logs = Join-Path $HOME 'logs'
New-Item -ItemType Directory -Force $logs | Out-Null

if (-not (Get-Command node -ErrorAction SilentlyContinue)) { throw 'Node.js est introuvable (deploy\vm1\windows\install-missing.ps1).' }

$jeton = Join-Path $panel '.token'
if (-not $env:PANEL_TOKEN -and (-not (Test-Path $jeton) -or (Get-Item $jeton).Length -eq 0)) {
    Write-Host 'ERREUR : jeton absent. Creer panel\.token avec le meme jeton que sur le PC :'
    Write-Host "  Set-Content -Path '$jeton' -Value '<jeton>' -Encoding ascii"
    exit 1
}

if (-not (Select-String -Path (Join-Path $panel $Config) -Pattern "`"id`": `"$Machine`"" -Quiet)) {
    Write-Host "ERREUR : pas de machine `"$Machine`" dans panel\$Config (faire git pull)."
    exit 1
}

# Remplace l'agent deja lance (uniquement un node server.js qui ecoute sur ce port)
& (Join-Path $PSScriptRoot 'stop-agent.ps1') -Port $Port -Silencieux | Out-Null

$argsNode = @('server.js', '--config', $Config, '--machine', $Machine, '--port', $Port)
Start-Process -FilePath (Get-Command node).Source -ArgumentList $argsNode -WorkingDirectory $panel -WindowStyle Hidden `
    -RedirectStandardOutput (Join-Path $logs 'panel.log') -RedirectStandardError (Join-Path $logs 'panel.err.log')

$ok = $false
for ($i = 0; $i -lt 15; $i++) {
    Start-Sleep -Seconds 1
    if (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) { $ok = $true; break }
}
if (Test-Path (Join-Path $logs 'panel.log')) { Get-Content (Join-Path $logs 'panel.log') }
if (Test-Path (Join-Path $logs 'panel.err.log')) { Get-Content (Join-Path $logs 'panel.err.log') }
if (-not $ok) { Write-Host "ERREUR : l'agent n'ecoute pas sur le port $Port (voir les logs ci-dessus)." -ForegroundColor Red; exit 1 }
try { $etat = (Invoke-RestMethod "http://localhost:$Port/api/m/$Machine/etat" -TimeoutSec 5 | ConvertTo-Json -Depth 3 -Compress); if ($etat.Length -gt 300) { $etat = $etat.Substring(0, 300) + '...' }; $etat } catch { Write-Host "Etat : $($_.Exception.Message)" }
Write-Host "Agent demarre (machine $Machine, port $Port)." -ForegroundColor Green
