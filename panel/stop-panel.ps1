# Arrete le panneau MediLink de CE PC (le programme node qui ecoute sur le port du panneau).
#   .\stop-panel.ps1                # port 7070
#   .\stop-panel.ps1 -Port 7071     # un autre port (--port)
#
# Les briques demarrees par le panneau (services, Camunda, ESB...) ne sont PAS arretees : elles tournent
# independamment du panneau. Pour les arreter, utiliser "Tout arreter" dans le panneau avant de le fermer.
param(
    [int]$Port = 7070
)

$ErrorActionPreference = 'Stop'

$ecoute = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $ecoute) {
    Write-Host "Aucun panneau n'ecoute sur le port $Port."
    return
}

$pidPanneau = $ecoute.OwningProcess
$processus = Get-CimInstance Win32_Process -Filter "ProcessId = $pidPanneau"
$commande = if ($processus) { $processus.CommandLine } else { '' }

# Securite : ne tuer que le panneau (node server.js), jamais un autre programme qui tiendrait ce port.
if (-not $processus -or $processus.Name -notmatch '^node(\.exe)?$' -or $commande -notmatch 'server\.js') {
    Write-Host "Le port $Port est tenu par un autre programme que le panneau (PID $pidPanneau) : rien n'est arrete." -ForegroundColor Yellow
    Write-Host "  $commande"
    exit 1
}

Write-Host "Arret du panneau (PID $pidPanneau) : $commande"
Stop-Process -Id $pidPanneau -Force

for ($i = 0; $i -lt 10; $i++) {
    Start-Sleep -Milliseconds 500
    if (-not (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)) {
        Write-Host "Panneau arrete (port $Port libre)." -ForegroundColor Green
        return
    }
}
Write-Host "Le port $Port est toujours ouvert." -ForegroundColor Red
exit 1
