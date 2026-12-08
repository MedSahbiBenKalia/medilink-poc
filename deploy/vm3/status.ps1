# VM3 (Azure, Windows Server) : etat des partenaires (CNAM SOAP, Assureur, Portail CNAM, Fournisseur),
# de l'agent du panneau et de Tailscale.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm3\status.ps1
$procs = @{}
Get-Process | ForEach-Object { $procs[$_.Id] = $_.ProcessName }

# Un partenaire "repond" s'il renvoie une reponse HTTP, meme 404 (le faux CNAM n'a pas de page d'accueil).
function Test-Http([string]$url) {
    try { Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 5 | Out-Null; return 'repond' }
    catch { if ($_.Exception.Response) { return "repond (HTTP $([int]$_.Exception.Response.StatusCode))" } else { return 'ne repond pas' } }
}

$services = @(
    @('cnam', 8101, '/cnam/droits?wsdl'),
    @('assureur', 8102, '/'),
    @('portail', 8103, '/'),
    @('fournisseur', 8104, '/')
)
'{0,-13} {1,-6} {2,-8} {3,-10} {4}' -f 'PARTENAIRE', 'PORT', 'PID', 'ETAT', 'REPONSE'
foreach ($s in $services) {
    $e = Get-NetTCPConnection -LocalPort $s[1] -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($e) { '{0,-13} {1,-6} {2,-8} {3,-10} {4}' -f $s[0], $s[1], $e.OwningProcess, 'EN MARCHE', (Test-Http "http://localhost:$($s[1])$($s[2])") }
    else { '{0,-13} {1,-6} {2,-8} {3,-10} {4}' -f $s[0], $s[1], '-', 'ARRETE', '-' }
}

Write-Host ''
$a = Get-NetTCPConnection -LocalPort 7070 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if ($a) { "Agent du panneau : EN MARCHE (port 7070, pid $($a.OwningProcess))" } else { "Agent du panneau : ARRETE" }

$ts = Get-Command tailscale -ErrorAction SilentlyContinue
if (-not $ts -and (Test-Path 'C:\Program Files\Tailscale\tailscale.exe')) { $ts = 'C:\Program Files\Tailscale\tailscale.exe' }
if ($ts) {
    $ip = (& $ts ip -4 2>$null | Select-Object -First 1)
    if ($ip) { "Tailscale        : connecte ($ip)" } else { "Tailscale        : NON connecte (tailscale up)" }
} else { "Tailscale        : non installe (deploy\vm3\install-missing.ps1)" }
