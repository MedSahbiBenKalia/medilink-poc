# VM2 (Windows) : arrete l'agent du panneau (le node server.js qui ecoute sur le port 7070).
# Les conteneurs (PostgreSQL, RabbitMQ, Mailpit) ne sont PAS arretes (voir stop-data.ps1).
# Tant que l'agent est arrete, le panneau du PC affiche la machine vm2 comme "injoignable".
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm2\windows\stop-agent.ps1 [-Port 7070]
param(
    [int]$Port = 7070,
    [switch]$Silencieux
)

$ErrorActionPreference = 'Stop'
function Say([string]$t, [string]$c = 'Gray') { if (-not $Silencieux) { Write-Host $t -ForegroundColor $c } }

$ecoute = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $ecoute) { Say "Aucun agent n'ecoute sur le port $Port (deja arrete)."; exit 0 }

$p = Get-CimInstance Win32_Process -Filter "ProcessId = $($ecoute.OwningProcess)"
# Securite : ne tuer que le panneau (node server.js), jamais un autre programme qui tiendrait ce port.
if (-not $p -or $p.Name -notmatch '^node(\.exe)?$' -or $p.CommandLine -notmatch 'server\.js') {
    Say "Le port $Port est tenu par un autre programme (PID $($ecoute.OwningProcess)) : rien n'est arrete." 'Yellow'
    exit 1
}
Stop-Process -Id $p.ProcessId -Force
for ($i = 0; $i -lt 10; $i++) {
    Start-Sleep -Milliseconds 500
    if (-not (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)) { Say "Agent du panneau arrete (port $Port libre)." 'Green'; exit 0 }
}
Say "ATTENTION : le port $Port est encore ouvert (voir deploy\vm2\windows\ports.ps1)." 'Red'
exit 1
