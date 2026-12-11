# VM2 (Windows) : etat des conteneurs, des ports, des bases, de l'agent du panneau et de Tailscale.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm2\windows\status.ps1
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
Update-PathSession
$ErrorActionPreference = 'Continue'

Write-Host "--- Docker ($(Get-ModeDocker))"
if (Test-DockerPret) {
    Push-Location (Join-Path $racine 'infra')
    try { & docker compose --profile all ps --format 'table {{.Service}}\t{{.Status}}' 2>$null } finally { Pop-Location }
} else {
    Write-Host 'Le moteur Docker ne repond pas (deploy\vm2\windows\start-data.ps1 le demarre).'
}

Write-Host ''
Write-Host '--- Ports (sur cette machine)'
$ports = @(@('postgres', 5432), @('rabbitmq-amqp', 5672), @('rabbitmq-console', 15672), @('mailpit-smtp', 1025), @('mailpit-web', 8025))
foreach ($p in $ports) { '{0,-18} {1,-6} {2}' -f $p[0], $p[1], $(if (Test-PortLocal $p[1]) { 'OUVERT' } else { 'ferme' }) }
$a = Get-NetTCPConnection -LocalPort 7070 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
'{0,-18} {1,-6} {2}' -f 'agent-panneau', 7070, $(if ($a) { "OUVERT (pid $($a.OwningProcess))" } else { 'ferme' })

if ((Get-ModeDocker) -eq 'wsl') {
    $ip = Get-IpTailscale
    if ($ip) {
        $ok = @(Get-PortProxyPresents @(5432, 5672, 15672, 1025, 8025) $ip)
        Write-Host "Redirections Tailscale : $($ok.Count) port(s) sur 5 ($ip vers WSL)$(if ($ok.Count -lt 5) { ' : lancer install-missing.ps1 en administrateur' })"
    }
}

Write-Host ''
Write-Host '--- Bases PostgreSQL'
if (Test-DockerPret) {
    Push-Location (Join-Path $racine 'infra')
    try {
        $bases = & docker compose --profile all exec -T postgres psql -U medilink -d postgres -Atc "select string_agg(datname, ', ' order by datname) from pg_database where not datistemplate and datname <> 'postgres'" 2>$null
        if ($LASTEXITCODE -eq 0 -and $bases) { $bases } else { 'PostgreSQL ne repond pas' }
    } finally { Pop-Location }
} else { 'Docker ne repond pas' }

Write-Host ''
$ip = Get-IpTailscale
if ($ip) { "Tailscale : $ip" } else { 'Tailscale : non connecte (tailscale up)' }
