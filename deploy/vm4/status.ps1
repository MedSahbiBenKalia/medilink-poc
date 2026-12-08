# VM4 (Azure, Windows Server) : etat de Camunda (moteur, version, processus deployes, comptes), de l'agent du panneau et de Tailscale.
#
# Usage : powershell -ExecutionPolicy Bypass -File deploy\vm4\status.ps1
function Get-Json([string]$url) { try { return Invoke-RestMethod -Uri $url -TimeoutSec 6 } catch { return $null } }

$e = Get-NetTCPConnection -LocalPort 8080 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if ($e) {
    $v = Get-Json 'http://localhost:8080/engine-rest/version'
    $defs = Get-Json 'http://localhost:8080/engine-rest/process-definition?latestVersion=true'
    $users = Get-Json 'http://localhost:8080/engine-rest/user/count'
    $inst = Get-Json 'http://localhost:8080/engine-rest/process-instance/count'
    "Camunda          : EN MARCHE (port 8080, pid $($e.OwningProcess)) version $(if ($v) { $v.version } else { 'inconnue : le moteur ne repond pas encore' })"
    if ($defs -ne $null) { "                   processus deployes : $((@($defs) | ForEach-Object { "$($_.key) v$($_.version)" }) -join ', ')$(if (@($defs).Count -eq 0) { 'aucun (deploy\vm4\deploy-processes.ps1)' })" }
    if ($users) { "                   comptes : $($users.count) ; instances en cours : $(if ($inst) { $inst.count } else { '?' })" }
    "                   Tasklist : http://localhost:8080/camunda/app/tasklist/"
} else {
    "Camunda          : ARRETE (deploy\vm4\start-camunda.ps1)"
}

Write-Host ''
$a = Get-NetTCPConnection -LocalPort 7070 -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
if ($a) { "Agent du panneau : EN MARCHE (port 7070, pid $($a.OwningProcess))" } else { "Agent du panneau : ARRETE" }

$ts = Get-Command tailscale -ErrorAction SilentlyContinue
if (-not $ts -and (Test-Path 'C:\Program Files\Tailscale\tailscale.exe')) { $ts = 'C:\Program Files\Tailscale\tailscale.exe' }
if ($ts) {
    $ip = (& $ts ip -4 2>$null | Select-Object -First 1)
    if ($ip) { "Tailscale        : connecte ($ip)" } else { "Tailscale        : NON connecte (tailscale up)" }
} else { "Tailscale        : non installe (deploy\vm4\install-missing.ps1)" }
