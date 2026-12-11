# VM2 (Windows) : installe ce qui manque pour les donnees (PostgreSQL, RabbitMQ, Mailpit dans Docker) et l'agent du panneau.
# Relancable : ce qui est deja installe est saute. A lancer dans PowerShell EN ADMINISTRATEUR.
#
# Usage :
#   powershell -ExecutionPolicy Bypass -File install-missing.ps1
#   powershell -ExecutionPolicy Bypass -File install-missing.ps1 -Jeton "<jeton du PC>"
#   ... -Docker wsl        # forcer le moteur Docker dans WSL 2 (defaut : automatique, voir ci-dessous)
#   ... -Docker desktop    # forcer Docker Desktop
#
# Premier lancement sur une VM vide (le depot n'est pas encore la) : telecharger ce seul fichier, puis le lancer
# (il telecharge lui-meme deploy\lib\windows-commun.ps1) :
#   curl.exe -L -o install-missing.ps1 https://raw.githubusercontent.com/MedSahbiBenKalia/medilink-poc/deploy/multi-machine/deploy/vm2/windows/install-missing.ps1
#
# Ce que le script fait, dans l'ordre : Git, Node.js 22, Tailscale, Docker (Windows Server : moteur Docker dans une
# distribution WSL 2 ; Windows 10/11 : Docker Desktop), clone du depot, jeton du panneau, regle du pare-feu Windows
# (5432, 5672, 15672, 1025, 8025 et 7070, depuis Tailscale seulement), redirections Tailscale -> WSL, images Docker, puis check-install.ps1.
# Windows Server : la 1re fois, l'activation de WSL demande UN redemarrage de la VM : le script s'arrete, redemarrer, le relancer.
# Il ne connecte PAS Tailscale (tailscale up demande une connexion dans un navigateur).
#
# AZURE : le moteur Docker dans WSL 2 exige la virtualisation imbriquee. Taille Dlsv5, Dsv5, Dasv5, Fsv2... (PAS la serie B),
# type de securite "Standard" (pas Trusted Launch).
param(
    [string]$Depot = (Join-Path $HOME 'medilink-poc'),
    [string]$Branche = 'deploy/multi-machine',
    [string]$UrlDepot = 'https://github.com/MedSahbiBenKalia/medilink-poc.git',
    [string]$Jeton = '',
    [ValidateSet('auto', 'desktop', 'wsl')][string]$Docker = 'auto',
    [int]$NodeMajeur = 22,
    [string]$RegleParefeu = 'MediLink VM2 (Tailscale)'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Fonctions communes : dans le depot, sinon telechargees (VM vide)
$lib = Join-Path $PSScriptRoot '..\..\lib\windows-commun.ps1'
if (-not $PSScriptRoot -or -not (Test-Path $lib)) {
    $lib = Join-Path $env:TEMP 'medilink-windows-commun.ps1'
    & curl.exe -L --fail --silent --show-error -o $lib "https://raw.githubusercontent.com/MedSahbiBenKalia/medilink-poc/$Branche/deploy/lib/windows-commun.ps1"
    if ($LASTEXITCODE -ne 0) { throw 'Impossible de telecharger deploy\lib\windows-commun.ps1.' }
}
. $lib

if (-not (Test-Admin)) { throw 'Lancer PowerShell en administrateur (clic droit > Executer en tant qu administrateur).' }
New-Item -ItemType Directory -Force $script:Temp | Out-Null
Update-PathSession

$portsDonnees = 5432, 5672, 15672, 1025, 8025

Write-Titre 'Git'
Install-Git
Write-Titre "Node.js $NodeMajeur"
Install-Node $NodeMajeur
Write-Titre 'Tailscale'
Install-Tailscale

# ---------------------------------------------------------------- Docker
$mode = Get-ModeDocker $Docker
Write-Titre "Docker (mode $mode)"
if ($mode -eq 'desktop') {
    $redemarrer = Install-DockerDesktop
    if (-not $redemarrer) {
        try { Start-DockerDesktop } catch { Write-Host "  $($_.Exception.Message)" -ForegroundColor Yellow }
    }
} else {
    if (Enable-FonctionnalitesWsl) {
        Write-Host ''
        Write-Host 'REDEMARRAGE NECESSAIRE : WSL vient d''etre active. Redemarrer la VM (shutdown /r /t 0), puis relancer ce script.' -ForegroundColor Yellow
        exit 3010
    }
    Install-NoyauWsl
    Install-DistroDocker
    Install-ShimDocker
    Start-DockerWsl
}

# ---------------------------------------------------------------- Depot
Write-Titre 'Depot MediLink'
if (Test-Path (Join-Path $Depot '.git')) {
    Write-Host "  deja clone : $Depot (faire git pull pour mettre a jour)"
} else {
    git clone -b $Branche $UrlDepot $Depot
    Write-Host "  clone dans $Depot (branche $Branche)"
}

# ---------------------------------------------------------------- Jeton du panneau
Write-Titre 'Jeton du panneau'
$fichierJeton = Join-Path $Depot 'panel\.token'
if ($Jeton) {
    Set-Content -Path $fichierJeton -Value $Jeton -Encoding ascii
    Write-Host '  panel\.token ecrit.'
} elseif ((Test-Path $fichierJeton) -and ((Get-Item $fichierJeton).Length -gt 0)) {
    Write-Host '  panel\.token deja present.'
} else {
    Write-Host '  ABSENT : relancer avec -Jeton "<jeton>" (le MEME que dans panel\.token sur le PC).' -ForegroundColor Yellow
}

# ---------------------------------------------------------------- Pare-feu et redirections
Write-Titre 'Pare-feu Windows'
Set-ReglePareFeu $RegleParefeu '5432,5672,15672,1025,8025,7070'

if ($mode -eq 'wsl') {
    Write-Titre 'Redirections Tailscale vers WSL'
    Update-PortProxy $portsDonnees
}

# ---------------------------------------------------------------- Images Docker (le 1er demarrage sera plus rapide)
Write-Titre 'Images Docker'
if (Test-DockerPret) {
    $infra = Join-Path $Depot 'infra'
    if (-not (Test-Path (Join-Path $infra '.env')) -and (Test-Path (Join-Path $infra '.env.example'))) {
        Copy-Item (Join-Path $infra '.env.example') (Join-Path $infra '.env')
        Write-Host '  infra\.env cree a partir de .env.example'
    }
    Push-Location $infra
    try { & docker compose --profile all pull } finally { Pop-Location }
} else {
    Write-Host '  Docker ne repond pas encore : images telechargees au premier demarrage (start-data.ps1).' -ForegroundColor Yellow
}

# ---------------------------------------------------------------- Controle final
Write-Titre 'Controle'
$check = Join-Path $Depot 'deploy\vm2\windows\check-install.ps1'
if (Test-Path $check) { & powershell -NoProfile -ExecutionPolicy Bypass -File $check -Docker $Docker } else { Write-Host '  check-install.ps1 introuvable (git pull ?)' -ForegroundColor Yellow }
