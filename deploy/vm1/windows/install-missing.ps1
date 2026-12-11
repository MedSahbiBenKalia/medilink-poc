# VM1 (Windows) : installe ce qui manque pour les 6 services Node, la gateway Kong (Docker) et l'agent du panneau.
# Relancable : ce qui est deja installe est saute. A lancer dans PowerShell EN ADMINISTRATEUR.
#
# Usage :
#   powershell -ExecutionPolicy Bypass -File install-missing.ps1
#   powershell -ExecutionPolicy Bypass -File install-missing.ps1 -Jeton "<jeton du PC>"
#   ... -Docker wsl        # forcer le moteur Docker dans WSL 2 (defaut : automatique, voir ci-dessous)
#   ... -Docker desktop    # forcer Docker Desktop
#   ... -Config config/pc-4vm.json    # config du panneau utilisee pour ecrire gateway\.env
#
# Premier lancement sur une machine vide (le depot n'est pas encore la) : telecharger ce seul fichier, puis le lancer
# (il telecharge lui-meme deploy\lib\windows-commun.ps1) :
#   curl.exe -L -o install-missing.ps1 https://raw.githubusercontent.com/MedSahbiBenKalia/medilink-poc/deploy/multi-machine/deploy/vm1/windows/install-missing.ps1
#
# Ce que le script fait, dans l'ordre : Git, Node.js 22, Tailscale, Docker (Windows 10/11 : Docker Desktop ;
# Windows Server : moteur Docker dans une distribution WSL 2), clone du depot, jeton du panneau, regle du pare-feu
# (8000, 8001, 8002, 8091-8096, 7070), redirections Tailscale -> WSL (mode wsl seulement), image Kong, gateway\.env, puis check-install.ps1.
# Windows Server : la 1re fois, l'activation de WSL demande UN redemarrage : le script s'arrete, redemarrer, le relancer.
# Il ne connecte PAS Tailscale (tailscale up demande une connexion dans un navigateur).
# Les adresses Tailscale des briques ne sont pas dans ce script : elles viennent de la config du panneau.
#
# AZURE : le moteur Docker dans WSL 2 exige la virtualisation imbriquee (Dlsv5, Dsv5, Dasv5, Fsv2... pas la serie B).
param(
    [string]$Depot = (Join-Path $HOME 'medilink-poc'),
    [string]$Branche = 'deploy/multi-machine',
    [string]$UrlDepot = 'https://github.com/MedSahbiBenKalia/medilink-poc.git',
    [string]$Jeton = '',
    [string]$Config = 'config/pc-4vm.json',
    [ValidateSet('auto', 'desktop', 'wsl')][string]$Docker = 'auto',
    [string]$ImageKong = 'kong:3.9',
    [int]$NodeMajeur = 22,
    [string]$RegleParefeu = 'MediLink VM1 (Tailscale)'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# Fonctions communes : dans le depot, sinon telechargees (machine vide)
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

Write-Titre 'Git'
Install-Git
Write-Titre "Node.js $NodeMajeur"
Install-Node $NodeMajeur
Write-Titre 'Tailscale'
Install-Tailscale

# ---------------------------------------------------------------- Docker (pour Kong)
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
        Write-Host 'REDEMARRAGE NECESSAIRE : WSL vient d''etre active. Redemarrer la machine (shutdown /r /t 0), puis relancer ce script.' -ForegroundColor Yellow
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
# 172.16.0.0/12 : le reseau de WSL / Docker, pour que Kong (dans Docker) joigne les services de cette machine par son adresse Tailscale
Write-Titre 'Pare-feu Windows'
Set-ReglePareFeu $RegleParefeu '8000,8001,8002,8091-8096,7070' '100.64.0.0/10,172.16.0.0/12'

if ($mode -eq 'wsl') {
    Write-Titre 'Redirections Tailscale vers WSL'
    Update-PortProxy @(8000, 8001, 8002)
}

# ---------------------------------------------------------------- Image Kong et gateway\.env
Write-Titre "Image $ImageKong"
if (Test-DockerPret) {
    if (@(& docker images -q $ImageKong).Count -gt 0) { Write-Host '  deja telechargee.' }
    else { & docker pull $ImageKong; if ($LASTEXITCODE -ne 0) { throw "Echec du telechargement de $ImageKong." } }
} else {
    Write-Host '  Docker ne repond pas encore : image telechargee au premier demarrage de Kong (start-gateway.ps1).' -ForegroundColor Yellow
}

Write-Titre 'gateway\.env'
# meme code que le bouton "Appliquer la configuration" du panneau
Push-Location (Join-Path $Depot 'panel')
try { & node ..\deploy\vm1\lib\appliquer-config.js --config $Config --machine railway } finally { Pop-Location }
if ($LASTEXITCODE -ne 0) { throw 'Echec de l''ecriture de la configuration.' }

# ---------------------------------------------------------------- Controle final
Write-Titre 'Controle'
$check = Join-Path $Depot 'deploy\vm1\windows\check-install.ps1'
if (Test-Path $check) { & powershell -NoProfile -ExecutionPolicy Bypass -File $check -Docker $Docker } else { Write-Host '  check-install.ps1 introuvable (git pull ?)' -ForegroundColor Yellow }
