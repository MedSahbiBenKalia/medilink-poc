# VM1 (Windows) : configure et demarre les 6 services Node MediLink.
#
# Usage (depuis le depot, apres un git pull) :
#   powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\start-services.ps1
#   ... -Pc 100.106.0.1        # autre adresse du PC (ESB Soins)
#   ... -Data 100.106.0.3      # PostgreSQL + RabbitMQ sur la VM2 Azure (par defaut : -Pc)
#
# Prerequis :
#   - Tailscale connecte ; ESB Soins en marche sur le PC ; PostgreSQL et RabbitMQ sur le PC ou la VM2 (-Data), ports ouverts
#
# Le script peut etre relance a volonte : il arrete d'abord les services deja lances.
# Les fichiers .env sont crees a partir de .env.example (jamais commites).
# Logs : %USERPROFILE%\logs\<service>.log (et .err.log)
param(
    [string]$Pc = '100.106.0.1',
    [string]$Data = '',
    [string]$Logs = (Join-Path $HOME 'logs')
)

$ErrorActionPreference = 'Stop'
if (-not $Data) { $Data = $Pc }
$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
Update-PathSession
$svc = Join-Path $racine 'services'
New-Item -ItemType Directory -Force $Logs | Out-Null

function Test-PortDistant([string]$hote, [int]$port) {
    $c = New-Object System.Net.Sockets.TcpClient
    try { $r = $c.BeginConnect($hote, $port, $null, $null); return ($r.AsyncWaitHandle.WaitOne(5000) -and $c.Connected) } catch { return $false } finally { $c.Close() }
}

# --- Verifications
if (-not (Get-IpTailscale)) { Write-Host 'ATTENTION : Tailscale non connecte : les connexions vers le PC et la VM2 vont echouer' -ForegroundColor Yellow }
if (Test-PortDistant $Data 5432) { Write-Host "PostgreSQL (${Data}:5432) : OPEN" } else { Write-Host "PostgreSQL (${Data}:5432) : CLOSED" -ForegroundColor Yellow }

# --- Fonctions
# Prepare le dossier : .env a partir de .env.example, dependances
function Initialize-Service([string]$dossier) {
    $d = Join-Path $svc $dossier
    if (-not (Test-Path (Join-Path $d '.env'))) { Copy-Item (Join-Path $d '.env.example') (Join-Path $d '.env') }
    Push-Location $d
    try { & cmd /c 'npm install --omit=dev --silent 2>&1' | Select-Object -Last 3 } finally { Pop-Location }
    return (Join-Path $d '.env')
}
# Demarre un service en arriere-plan (fenetre cachee), journal dans $Logs
function Start-ServiceMedilink([string]$dossier, [string]$nomLog, [string]$commande, [hashtable]$variables = @{}) {
    foreach ($k in $variables.Keys) { Set-Item -Path "Env:$k" -Value $variables[$k] }
    try {
        Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', $commande -WorkingDirectory (Join-Path $svc $dossier) -WindowStyle Hidden `
            -RedirectStandardOutput (Join-Path $Logs "$nomLog.log") -RedirectStandardError (Join-Path $Logs "$nomLog.err.log")
    } finally {
        foreach ($k in $variables.Keys) { Remove-Item -Path "Env:$k" -ErrorAction SilentlyContinue }
    }
}

# --- Arret des services deja lances
& (Join-Path $PSScriptRoot 'stop-services.ps1') -Silencieux | Out-Null

# --- Facturation (8095) et Commandes (8096) : PORT explicite (la variable PORT d'un hebergeur ne doit pas decider)
$env1 = Initialize-Service 'facturation'
Set-CleEnv $env1 'DB_HOST' $Data
Start-ServiceMedilink 'facturation' 'facturation' 'node src/server.js' @{ PORT = '8095' }

$env2 = Initialize-Service 'commandes'
Set-CleEnv $env2 'DB_HOST' $Data
Start-ServiceMedilink 'commandes' 'commandes' 'node src/server.js' @{ PORT = '8096' }

# --- Patient (8091) et Couverture (8092)
$env3 = Initialize-Service 'patient-couverture'
Set-CleEnv $env3 'DB_URL' "postgres://${Data}:5432/soins"
Set-CleEnv $env3 'ESB_SOINS_URL' "http://${Pc}:8081/esb-soins"
Set-CleEnv $env3 'ESB_MODE' 'real'
Start-ServiceMedilink 'patient-couverture' 'patient' 'npm run patient'
Start-ServiceMedilink 'patient-couverture' 'couverture' 'npm run couverture'

# --- Sejour (8093) et Stock (8094)
$env4 = Initialize-Service 'sejour-pharmacie'
Set-CleEnv $env4 'DB_URL' "postgres://${Data}:5432/soins"
Set-CleEnv $env4 'ESB_SOINS_URL' "http://${Pc}:8081/esb-soins"
Set-CleEnv $env4 'ESB_MODE' 'real'
Set-CleEnv $env4 'RABBITMQ_URL' "amqp://medilink:medilink@${Data}:5672"
Start-ServiceMedilink 'sejour-pharmacie' 'sejour' 'npm run sejour'
Start-ServiceMedilink 'sejour-pharmacie' 'stock' 'npm run stock'

# --- Controle
Start-Sleep -Seconds 6
foreach ($p in 8091, 8092, 8093, 8094, 8095, 8096) {
    try { $r = (Invoke-WebRequest "http://localhost:$p/health" -UseBasicParsing -TimeoutSec 10).Content } catch { $r = 'PAS DE REPONSE' }
    Write-Host "port $p : $r"
}
