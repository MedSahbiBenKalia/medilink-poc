# VM2 (Windows) : verifie ce qui est deja installe pour les donnees (Docker, PostgreSQL, RabbitMQ, Mailpit)
# et pour l'agent du panneau. Ne modifie rien. Code de sortie = nombre d'elements manquants.
#
# Usage :
#   powershell -ExecutionPolicy Bypass -File deploy\vm2\windows\check-install.ps1
#   ... -IpAttendue 100.106.0.3      # adresse Tailscale attendue
#   ... -Docker wsl                  # forcer le mode (defaut : automatique)
#
# Pour installer ce qui manque : deploy\vm2\windows\install-missing.ps1
param(
    [string]$IpAttendue = '100.106.0.3',
    [string]$RegleParefeu = 'MediLink VM2 (Tailscale)',
    [ValidateSet('auto', 'desktop', 'wsl')][string]$Docker = 'auto',
    [int]$NodeMin = 18
)

$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
$script:manque = 0
$portsDonnees = 5432, 5672, 15672, 1025, 8025

function Write-Etat([string]$nom, [bool]$ok, [string]$detail, [string]$aide = '') {
    if ($ok) {
        Write-Host ('  [OK]     {0,-24} {1}' -f $nom, $detail) -ForegroundColor Green
    } else {
        $script:manque++
        Write-Host ('  [MANQUE] {0,-24} {1}' -f $nom, $detail) -ForegroundColor Red
        if ($aide) { Write-Host ('           -> {0}' -f $aide) -ForegroundColor DarkGray }
    }
}

$mode = Get-ModeDocker $Docker
Write-Host "Machine : $env:COMPUTERNAME  ($((Get-CimInstance Win32_OperatingSystem).Caption))"
Write-Host "Depot   : $racine"
Write-Host "Docker  : mode $mode"
Write-Host ''
Write-Host '--- Logiciels'

$ts = Get-CheminCommande 'tailscale' @('C:\Program Files\Tailscale\tailscale.exe')
if ($ts) {
    $ip = Get-IpTailscale
    if ($ip -and $ip -eq $IpAttendue) { Write-Etat 'Tailscale' $true "connecte, $ip" }
    elseif ($ip) { Write-Etat 'Tailscale' $true "connecte, $ip (attendu $IpAttendue : adapter la config si besoin)" }
    else { Write-Etat 'Tailscale' $false 'installe mais non connecte' 'tailscale up' }
} else { Write-Etat 'Tailscale' $false 'absent' 'install-missing.ps1' }

$git = Get-CheminCommande 'git'
if ($git) { Write-Etat 'Git' $true ((& $git --version) -replace 'git version ', '') } else { Write-Etat 'Git' $false 'absent' 'install-missing.ps1' }

$node = Get-CheminCommande 'node'
if ($node) {
    $v = (& $node -v).TrimStart('v')
    Write-Etat 'Node.js' ([int]($v.Split('.')[0]) -ge $NodeMin) "v$v (minimum $NodeMin, conseille 22)" 'install-missing.ps1'
} else { Write-Etat 'Node.js' $false 'absent' 'install-missing.ps1' }

Write-Host ''
Write-Host "--- Docker ($mode)"
if ($mode -eq 'desktop') {
    $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
    Write-Etat 'Docker Desktop' (Test-Path $exe) $exe 'install-missing.ps1'
} else {
    $feat = @('Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform') | ForEach-Object { (Get-WindowsOptionalFeature -Online -FeatureName $_ -ErrorAction SilentlyContinue).State }
    Write-Etat 'Fonctionnalites WSL' (@($feat | Where-Object { $_ -eq 'Enabled' }).Count -eq 2) ($feat -join ' / ') 'install-missing.ps1 (en administrateur, puis redemarrer)'
    Write-Etat "Distribution WSL" (Test-DistroWsl) $script:DistroWsl 'install-missing.ps1 (Azure : taille Dlsv5/Dsv5/Fsv2..., pas la serie B)'
    Write-Etat 'Commande docker.cmd' (Test-Path (Join-Path $script:DossierShim 'docker.cmd')) $script:DossierShim 'install-missing.ps1'
}
$dk = Test-Commande 'docker'
Write-Etat 'Commande docker' $dk $(if ($dk) { (Get-Command docker).Source } else { 'introuvable dans le PATH' }) 'install-missing.ps1 puis relancer le terminal'
$pret = Test-DockerPret
Write-Etat 'Moteur Docker' $pret $(if ($pret) { "version $(& docker info --format '{{.ServerVersion}}')" } else { 'ne repond pas' }) 'start-data.ps1 le demarre (ou install-missing.ps1)'
if ($pret) {
    & docker compose version *> $null
    Write-Etat 'Docker Compose' ($LASTEXITCODE -eq 0) 'plugin compose'
}

Write-Host ''
Write-Host '--- Depot et donnees'
if (Test-Path (Join-Path $racine '.git')) {
    $branche = if ($git) { (& $git -C $racine rev-parse --abbrev-ref HEAD) } else { '?' }
    Write-Etat 'Depot MediLink' $true "branche $branche"
} else { Write-Etat 'Depot MediLink' $false 'pas un depot git' 'install-missing.ps1 (clone le depot)' }
Write-Etat 'infra\.env' (Test-Path (Join-Path $racine 'infra\.env')) 'present' 'start-data.ps1 le cree'
$aVm2 = $false
foreach ($f in 'pc-4vm.json', 'pc-3vm-kong.json', 'pc-3vm.json', 'pc-2vm.json') {
    $c = Join-Path $racine "panel\config\$f"
    if ((Test-Path $c) -and (Select-String -Path $c -Pattern '"id": "vm2"' -Quiet)) { $aVm2 = $true }
}
Write-Etat 'Config machine vm2' $aVm2 'panel\config\pc-2vm.json a pc-4vm.json' 'git pull origin deploy/multi-machine'
$jeton = Join-Path $racine 'panel\.token'
Write-Etat 'Jeton du panneau' ((Test-Path $jeton) -and ((Get-Item $jeton).Length -gt 0)) 'panel\.token (le MEME que sur le PC)' 'install-missing.ps1 -Jeton <jeton>'
if ($pret) {
    Push-Location (Join-Path $racine 'infra')
    try { $n = @(& docker compose --profile all ps -q 2>$null).Count } finally { Pop-Location }
    Write-Etat 'Conteneurs infra' ($n -ge 3) "$n en marche sur 3" 'start-data.ps1'
}

Write-Host ''
Write-Host '--- Reseau'
$regle = Get-NetFirewallRule -DisplayName $RegleParefeu -ErrorAction SilentlyContinue
Write-Etat 'Pare-feu Windows' ($null -ne $regle) "regle '$RegleParefeu' (5432, 5672, 15672, 1025, 8025, 7070 depuis Tailscale)" 'install-missing.ps1 (en administrateur)'
if ($mode -eq 'wsl') {
    $ipTs = Get-IpTailscale
    if ($ipTs) {
        $presents = @(Get-PortProxyPresents $portsDonnees $ipTs)
        Write-Etat 'Redirections Tailscale' ($presents.Count -eq $portsDonnees.Count) "$($presents.Count) sur $($portsDonnees.Count) ports ($ipTs vers WSL)" 'install-missing.ps1 (en administrateur)'
    } else { Write-Etat 'Redirections Tailscale' $false 'adresse Tailscale inconnue' 'tailscale up' }
}

Write-Host ''
Write-Host '--- Etat des ports sur cette machine (information)'
foreach ($p in @(@('PostgreSQL', 5432), @('RabbitMQ AMQP', 5672), @('RabbitMQ console', 15672), @('Mailpit SMTP', 1025), @('Mailpit web', 8025), @('Agent du panneau', 7070))) {
    $ouvert = if ($p[1] -eq 7070) { [bool](Get-NetTCPConnection -LocalPort 7070 -State Listen -ErrorAction SilentlyContinue) } else { Test-PortLocal $p[1] }
    Write-Host ('  {0,-18} {1,-6} {2}' -f $p[0], $p[1], $(if ($ouvert) { 'EN ECOUTE' } else { 'ferme' }))
}

Write-Host ''
if ($script:manque -eq 0) { Write-Host 'Tout est installe.' -ForegroundColor Green } else { Write-Host "$($script:manque) element(s) manquant(s) : lancer deploy\vm2\windows\install-missing.ps1" -ForegroundColor Yellow }
exit $script:manque
