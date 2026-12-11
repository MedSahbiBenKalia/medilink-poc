# VM1 (Windows) : arrete les 6 services Node MediLink (8091 a 8096).
# Arrete aussi ceux lances par le panneau. N'arrete PAS l'agent du panneau (voir stop-agent.ps1) ni Tailscale.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\stop-services.ps1
param([switch]$Silencieux)

$ports = 8091, 8092, 8093, 8094, 8095, 8096
function Say([string]$t, [string]$c = 'Gray') { if (-not $Silencieux) { Write-Host $t -ForegroundColor $c } }

foreach ($p in $ports) {
    $e = Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $e) { continue }
    $proc = Get-CimInstance Win32_Process -Filter "ProcessId = $($e.OwningProcess)" -ErrorAction SilentlyContinue
    # Securite : ne tuer que node, jamais un autre programme qui tiendrait le port
    if ($proc -and $proc.Name -match '^node(\.exe)?$') { & taskkill /PID $proc.ProcessId /T /F *> $null }
    else { Say "Le port $p est tenu par un autre programme (PID $($e.OwningProcess)) : laisse tel quel." 'Yellow' }
}
Start-Sleep -Seconds 2

$reste = @($ports | Where-Object { Get-NetTCPConnection -LocalPort $_ -State Listen -ErrorAction SilentlyContinue })
if ($reste.Count -eq 0) { Say "Services arretes (ports $($ports -join ' ') libres)." 'Green'; exit 0 }
Say "ATTENTION : ces ports sont encore ouverts : $($reste -join ' ')" 'Red'
Say 'Voir ce qui les tient : deploy\vm1\windows\ports.ps1' 'Red'
exit 1
