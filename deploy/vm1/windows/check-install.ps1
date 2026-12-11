# VM1 (Windows) : verifie ce qui est deja installe pour les 6 services, la gateway Kong et l'agent du panneau.
# Ne modifie rien. Code de sortie = nombre d'elements manquants.
#
# Usage :
#   powershell -ExecutionPolicy Bypass -File deploy\vm1\windows\check-install.ps1
#   ... -IpAttendue 100.106.0.2      # adresse Tailscale attendue
#   ... -Docker wsl                  # forcer le mode (defaut : automatique)
#
# Pour installer ce qui manque : deploy\vm1\windows\install-missing.ps1
param(
    [string]$IpAttendue = '100.106.0.2',
    [string]$RegleParefeu = 'MediLink VM1 (Tailscale)',
    [ValidateSet('auto', 'desktop', 'wsl')][string]$Docker = 'auto',
    [string]$ImageKong = 'kong:3.9',
    [int]$NodeMin = 18
)

$racine = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
. (Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1')
$script:manque = 0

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
    elseif ($ip) { Write-Etat 'Tailscale' $true "connecte, $ip (attendu $IpAttendue : adapter les configs si besoin)" }
    else { Write-Etat 'Tailscale' $false 'installe mais non connecte' 'tailscale up' }
} else { Write-Etat 'Tailscale' $false 'absent' 'install-missing.ps1' }

$git = Get-CheminCommande 'git'
if ($git) { Write-Etat 'Git' $true ((& $git --version) -replace 'git version ', '') } else { Write-Etat 'Git' $false 'absent' 'install-missing.ps1' }

$node = Get-CheminCommande 'node'
if ($node) {
    $v = (& $node -v).TrimStart('v')
    Write-Etat 'Node.js' ([int]($v.Split('.')[0]) -ge $NodeMin) "v$v (minimum $NodeMin, conseille 22)" 'install-missing.ps1'
} else { Write-Etat 'Node.js' $false 'absent' 'install-missing.ps1' }
$npm = Get-CheminCommande 'npm'
if ($npm) { Write-Etat 'npm' $true ((& cmd /c npm -v 2>$null) | Select-Object -First 1) } else { Write-Etat 'npm' $false 'absent (vient avec Node.js)' 'install-missing.ps1' }

Write-Host ''
Write-Host "--- Docker ($mode) et gateway Kong"
if ($mode -eq 'desktop') {
    $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
    Write-Etat 'Docker Desktop' (Test-Path $exe) $exe 'install-missing.ps1'
} else {
    $feat = @('Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform') | ForEach-Object { (Get-WindowsOptionalFeature -Online -FeatureName $_ -ErrorAction SilentlyContinue).State }
    Write-Etat 'Fonctionnalites WSL' (@($feat | Where-Object { $_ -eq 'Enabled' }).Count -eq 2) ($feat -join ' / ') 'install-missing.ps1 (en administrateur, puis redemarrer)'
    Write-Etat 'Distribution WSL' (Test-DistroWsl) $script:DistroWsl 'install-missing.ps1 (Azure : taille Dlsv5/Dsv5/Fsv2..., pas la serie B)'
    Write-Etat 'Commande docker.cmd' (Test-Path (Join-Path $script:DossierShim 'docker.cmd')) $script:DossierShim 'install-missing.ps1'
}
$dk = Test-Commande 'docker'
Write-Etat 'Commande docker' $dk $(if ($dk) { (Get-Command docker).Source } else { 'introuvable dans le PATH' }) 'install-missing.ps1 puis relancer le terminal'
$pret = Test-DockerPret
Write-Etat 'Moteur Docker' $pret $(if ($pret) { "version $(& docker info --format '{{.ServerVersion}}')" } else { 'ne repond pas' }) 'start-gateway.ps1 le demarre (ou install-missing.ps1)'
if ($pret) {
    & docker compose version *> $null
    Write-Etat 'Docker Compose' ($LASTEXITCODE -eq 0) 'plugin compose'
    $img = @(& docker images -q $ImageKong).Count -gt 0
    Write-Etat "Image $ImageKong" $img $(if ($img) { 'telechargee' } else { 'pas encore telechargee' }) 'install-missing.ps1'
}
Write-Etat 'gateway\.env' (Test-Path (Join-Path $racine 'gateway\.env')) 'present' 'install-missing.ps1 (ou start-gateway.ps1) l''ecrit depuis la config du panneau'
$cfg = Join-Path $racine 'panel\config\pc-4vm.json'
Write-Etat 'Config pc-4vm.json' ((Test-Path $cfg) -and (Select-String -Path $cfg -Pattern '"gateway"' -Quiet)) 'gateway sur la machine railway' 'git pull'

Write-Host ''
Write-Host '--- Depot et services'
if (Test-Path (Join-Path $racine '.git')) {
    $branche = if ($git) { (& $git -C $racine rev-parse --abbrev-ref HEAD) } else { '?' }
    Write-Etat 'Depot MediLink' $true "branche $branche"
} else { Write-Etat 'Depot MediLink' $false 'pas un depot git' 'install-missing.ps1 (clone le depot)' }
foreach ($d in 'patient-couverture', 'sejour-pharmacie', 'facturation', 'commandes') {
    $s = Join-Path $racine "services\$d"
    if (-not (Test-Path $s)) { Write-Etat "service $d" $false 'dossier absent' 'git pull'; continue }
    $m = @()
    if (-not (Test-Path (Join-Path $s '.env'))) { $m += '.env' }
    if (-not (Test-Path (Join-Path $s 'node_modules'))) { $m += 'node_modules' }
    Write-Etat "service $d" ($m.Count -eq 0) $(if ($m.Count -eq 0) { '.env et node_modules presents' } else { "manque : $($m -join ' ')" }) 'start-services.ps1'
}
$jeton = Join-Path $racine 'panel\.token'
Write-Etat 'Jeton du panneau' ((Test-Path $jeton) -and ((Get-Item $jeton).Length -gt 0)) 'panel\.token (le MEME que sur le PC)' 'install-missing.ps1 -Jeton <jeton>'

Write-Host ''
Write-Host '--- Reseau'
Write-Etat 'Pare-feu Windows' ($null -ne (Get-NetFirewallRule -DisplayName $RegleParefeu -ErrorAction SilentlyContinue)) "regle '$RegleParefeu' (8000, 8001, 8002, 8091-8096, 7070)" 'install-missing.ps1 (en administrateur)'
if ($mode -eq 'wsl') {
    $ipTs = Get-IpTailscale
    if ($ipTs) {
        $presents = @(Get-PortProxyPresents @(8000, 8001, 8002) $ipTs)
        Write-Etat 'Redirections Tailscale' ($presents.Count -eq 3) "$($presents.Count) sur 3 ports Kong ($ipTs vers WSL)" 'install-missing.ps1 (en administrateur)'
    } else { Write-Etat 'Redirections Tailscale' $false 'adresse Tailscale inconnue' 'tailscale up' }
}

Write-Host ''
Write-Host '--- Etat des ports (information)'
foreach ($p in @(@('kong-proxy', 8000), @('kong-admin', 8001), @('patient', 8091), @('couverture', 8092), @('sejour', 8093), @('stock', 8094), @('facturation', 8095), @('commandes', 8096), @('agent-panneau', 7070))) {
    $e = Get-NetTCPConnection -LocalPort $p[1] -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    Write-Host ('  {0,-14} {1,-6} {2}' -f $p[0], $p[1], $(if ($e) { 'EN ECOUTE' } else { 'ferme' }))
}

Write-Host ''
if ($script:manque -eq 0) { Write-Host 'Tout est installe.' -ForegroundColor Green } else { Write-Host "$($script:manque) element(s) manquant(s) : lancer deploy\vm1\windows\install-missing.ps1" -ForegroundColor Yellow }
exit $script:manque
