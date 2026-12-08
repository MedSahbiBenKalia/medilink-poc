# VM3 (Azure, Windows Server) : arrete les partenaires (faux CNAM 8101, Mockoon 8102-8104).
# Passe par l'agent du panneau s'il tourne ; sinon arrete directement les programmes java / node qui tiennent ces ports.
# N'arrete pas l'agent (voir stop-agent.ps1).
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm3\stop-partners.ps1
param(
    [string]$Machine = 'vm3',
    [int]$Port = 7070
)

$ErrorActionPreference = 'Stop'
$ports = 8101, 8102, 8103, 8104
function Get-Ecoute([int]$p) { return Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1 }

if (Get-Ecoute $Port) {
    foreach ($id in 'cnam', 'mockoon') {
        try { $r = Invoke-RestMethod -Method Post -Uri "http://localhost:$Port/api/m/$Machine/brique/$id/arreter" -TimeoutSec 15; Write-Host "$id : arret lance (tache $($r.job))." }
        catch { Write-Host "$id : $($_.Exception.Message)" -ForegroundColor Yellow }
    }
} else {
    Write-Host "Agent absent : arret direct des programmes qui tiennent les ports."
}

for ($i = 0; $i -lt 20 -and ($ports | Where-Object { Get-Ecoute $_ }); $i++) { Start-Sleep -Seconds 1 }

# Reste-t-il des ports ouverts ? Arret direct, mais seulement java / node (jamais un autre programme).
foreach ($p in $ports) {
    $e = Get-Ecoute $p
    if (-not $e) { continue }
    $nom = (Get-Process -Id $e.OwningProcess -ErrorAction SilentlyContinue).ProcessName
    if ($nom -match '^(java|node)$') {
        Write-Host "Port $p encore ouvert ($nom, pid $($e.OwningProcess)) : arret direct."
        & taskkill /F /T /PID $e.OwningProcess | Out-Null
    } else {
        Write-Host "Port $p tenu par '$nom' (pid $($e.OwningProcess)) : laisse tel quel." -ForegroundColor Yellow
    }
}
Start-Sleep -Seconds 2
$restants = @($ports | Where-Object { Get-Ecoute $_ })
if ($restants.Count -gt 0) { Write-Host "ATTENTION : ports encore ouverts : $($restants -join ', ') (voir deploy\vm3\ports.ps1)" -ForegroundColor Red; exit 1 }
Write-Host 'Partenaires arretes (ports 8101-8104 libres).' -ForegroundColor Green
