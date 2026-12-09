# VM4 (Azure, Windows Server) : installe ce qui manque pour Camunda 7 et l'agent du panneau.
# Relancable : ce qui est deja installe est saute. A lancer dans PowerShell EN ADMINISTRATEUR.
#
# Usage (depuis le depot, ou le fichier seul sur une VM vide) :
#   powershell -ExecutionPolicy Bypass -File deploy\vm4\install-missing.ps1
#   powershell -ExecutionPolicy Bypass -File deploy\vm4\install-missing.ps1 -Jeton "<jeton du PC>"
#
# Premier lancement sur une VM vide (le depot n'est pas encore la) : telecharger ce seul fichier, puis le lancer :
#   curl.exe -L -o install-missing.ps1 https://raw.githubusercontent.com/MedSahbiBenKalia/medilink-poc/deploy/multi-machine/deploy/vm4/install-missing.ps1
#
# Ce que le script fait, dans l'ordre : Git, Node.js 22, Java 17 (Temurin), Tailscale, clone du depot, Camunda Run 7.24
# (dans C:\camunda), connecteur HTTP de Camunda (bpmn\setup-http-connector.ps1), jeton du panneau, regle du pare-feu Windows
# (8080 et 7070, depuis Tailscale seulement), puis check-install.ps1. Il ne connecte PAS Tailscale (tailscale up demande
# une connexion dans un navigateur) et ne demarre pas Camunda (deploy\vm4\start-camunda.ps1).
param(
    [string]$Depot = (Join-Path $HOME 'medilink-poc'),
    [string]$Branche = 'deploy/multi-machine',
    [string]$UrlDepot = 'https://github.com/MedSahbiBenKalia/medilink-poc.git',
    [string]$Jeton = '',
    [string]$DossierCamunda = 'C:\camunda',
    [string]$CamundaVersion = '7.24.0',
    [int]$NodeMajeur = 22,
    [string]$RegleParefeu = 'MediLink VM4 (Tailscale)'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$estAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $estAdmin) { throw 'Lancer PowerShell en administrateur (clic droit > Executer en tant qu administrateur).' }

$temp = Join-Path $env:TEMP 'medilink-install'
New-Item -ItemType Directory -Force $temp | Out-Null

function Update-PathSession {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}
function Test-Commande([string]$nom) { return [bool](Get-Command $nom -ErrorAction SilentlyContinue) }
function Get-Fichier([string]$url, [string]$sortie) {
    Write-Host "  telechargement : $url"
    & curl.exe -L --fail --silent --show-error -o $sortie $url
    if ($LASTEXITCODE -ne 0) { throw "Echec du telechargement : $url" }
}
function Add-PathMachine([string]$dossier) {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if (($machine -split ';') -notcontains $dossier) { [Environment]::SetEnvironmentVariable('Path', "$machine;$dossier", 'Machine') }
    Update-PathSession
}
function Write-Titre([string]$t) { Write-Host ''; Write-Host "=== $t" -ForegroundColor Cyan }
# Version majeure de Java installee (0 si absent) ; "java -version" ecrit sur stderr, d'ou cmd /c
function Get-JavaMajeur {
    if (-not (Test-Commande 'java')) { return 0 }
    $l = (cmd /c "java -version 2>&1" | Select-Object -First 1)
    if ($l -match '"(\d+)(?:\.(\d+))?') { $m = [int]$Matches[1]; if ($m -eq 1) { $m = [int]$Matches[2] }; return $m }
    return 0
}

Update-PathSession

# ---------------------------------------------------------------- Git
Write-Titre 'Git'
if (Test-Commande 'git') {
    Write-Host '  deja installe.'
} else {
    $release = Invoke-RestMethod 'https://api.github.com/repos/git-for-windows/git/releases/latest' -Headers @{ 'User-Agent' = 'medilink-install' }
    $asset = $release.assets | Where-Object { $_.name -match '^Git-.*-64-bit\.exe$' } | Select-Object -First 1
    if (-not $asset) { throw 'Installeur Git 64 bits introuvable dans la derniere release.' }
    $f = Join-Path $temp $asset.name
    Get-Fichier $asset.browser_download_url $f
    Start-Process $f -ArgumentList '/VERYSILENT', '/NORESTART', '/SP-' -Wait
    Update-PathSession
    if (-not (Test-Commande 'git')) { Add-PathMachine 'C:\Program Files\Git\cmd' }
    Write-Host "  installe : $(git --version)"
}

# ---------------------------------------------------------------- Node.js (agent du panneau)
Write-Titre "Node.js $NodeMajeur (agent du panneau)"
$nodeOk = $false
if (Test-Commande 'node') {
    if ([int]((node -v).TrimStart('v').Split('.')[0]) -ge 18) { $nodeOk = $true; Write-Host "  deja installe : $(node -v)" }
}
if (-not $nodeOk) {
    $index = Invoke-RestMethod 'https://nodejs.org/dist/index.json'
    $version = ($index | Where-Object { $_.version -like "v$NodeMajeur.*" } | Select-Object -First 1).version
    if (-not $version) { throw "Version $NodeMajeur de Node.js introuvable sur nodejs.org." }
    $f = Join-Path $temp "node-$version-x64.msi"
    Get-Fichier "https://nodejs.org/dist/$version/node-$version-x64.msi" $f
    Start-Process msiexec.exe -ArgumentList '/i', "`"$f`"", '/qn', '/norestart' -Wait
    Update-PathSession
    if (-not (Test-Commande 'node')) { Add-PathMachine 'C:\Program Files\nodejs' }
    Write-Host "  installe : $(node -v)"
}

# ---------------------------------------------------------------- Java 17 (Camunda)
Write-Titre 'Java 17 (Temurin)'
if ((Get-JavaMajeur) -ge 17) {
    Write-Host "  deja installe : Java $(Get-JavaMajeur)"
} else {
    $f = Join-Path $temp 'temurin17.msi'
    Get-Fichier 'https://api.adoptium.net/v3/installer/latest/17/ga/windows/x64/jdk/hotspot/normal/eclipse' $f
    # FeatureEnvironment : ajoute java au PATH ; FeatureJavaHome : definit JAVA_HOME
    Start-Process msiexec.exe -ArgumentList '/i', "`"$f`"", 'ADDLOCAL=FeatureMain,FeatureEnvironment,FeatureJavaHome', '/qn', '/norestart' -Wait
    Update-PathSession
    if ((Get-JavaMajeur) -lt 17) { throw 'Java 17 n est pas utilisable apres installation (ouvrir une nouvelle fenetre PowerShell et relancer).' }
    Write-Host "  installe : Java $(Get-JavaMajeur)"
}

# ---------------------------------------------------------------- Tailscale
Write-Titre 'Tailscale'
$dirTs = 'C:\Program Files\Tailscale'
if (Test-Path (Join-Path $dirTs 'tailscale.exe')) {
    Write-Host '  deja installe.'
} else {
    $f = Join-Path $temp 'tailscale.msi'
    Get-Fichier 'https://pkgs.tailscale.com/stable/tailscale-setup-latest-amd64.msi' $f
    Start-Process msiexec.exe -ArgumentList '/i', "`"$f`"", '/quiet', '/norestart' -Wait
    Write-Host '  installe.'
}
Add-PathMachine $dirTs
$ip = (& (Join-Path $dirTs 'tailscale.exe') ip -4 2>$null | Select-Object -First 1)
if ($ip) { Write-Host "  connecte : $ip" } else { Write-Host '  NON connecte : lancer "tailscale up" puis ouvrir le lien affiche.' -ForegroundColor Yellow }

# ---------------------------------------------------------------- Depot
Write-Titre 'Depot MediLink'
if (Test-Path (Join-Path $Depot '.git')) {
    Write-Host "  deja clone : $Depot (faire git pull pour mettre a jour)"
} else {
    git clone -b $Branche $UrlDepot $Depot
    Write-Host "  clone dans $Depot (branche $Branche)"
}

# ---------------------------------------------------------------- Camunda Run
Write-Titre "Camunda Run $CamundaVersion"
if (Test-Path (Join-Path $DossierCamunda 'start.bat')) {
    Write-Host "  deja installe : $DossierCamunda"
} else {
    $zip = Join-Path $temp "camunda-bpm-run-$CamundaVersion.zip"
    $minor = ($CamundaVersion -split '\.')[0..1] -join '.'
    Get-Fichier "https://downloads.camunda.cloud/release/camunda-bpm/run/$minor/camunda-bpm-run-$CamundaVersion.zip" $zip
    $extrait = Join-Path $temp 'camunda-extrait'
    if (Test-Path $extrait) { Remove-Item $extrait -Recurse -Force }
    New-Item -ItemType Directory -Force $extrait | Out-Null
    & tar.exe -xf $zip -C $extrait
    if ($LASTEXITCODE -ne 0) { throw "Echec de l'extraction de $zip" }
    # le ZIP peut contenir directement start.bat, ou un dossier racine qui le contient
    $source = $extrait
    if (-not (Test-Path (Join-Path $extrait 'start.bat'))) {
        $source = (Get-ChildItem $extrait -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'start.bat') } | Select-Object -First 1).FullName
    }
    if (-not $source) { throw 'start.bat introuvable dans le ZIP de Camunda Run.' }
    New-Item -ItemType Directory -Force $DossierCamunda | Out-Null
    Copy-Item (Join-Path $source '*') $DossierCamunda -Recurse -Force
    Write-Host "  installe : $DossierCamunda"
}

# ---------------------------------------------------------------- Connecteur HTTP de Camunda
Write-Titre 'Connecteur HTTP de Camunda (bibliotheques userlib)'
$scriptConnecteur = Join-Path $Depot 'bpmn\setup-http-connector.ps1'
if (Test-Path $scriptConnecteur) {
    & $scriptConnecteur -CamundaRunPath $DossierCamunda
} else {
    Write-Host '  bpmn\setup-http-connector.ps1 introuvable (git pull ?)' -ForegroundColor Yellow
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

# ---------------------------------------------------------------- Pare-feu
Write-Titre 'Pare-feu Windows'
if (Get-NetFirewallRule -DisplayName $RegleParefeu -ErrorAction SilentlyContinue) {
    Write-Host "  regle deja presente : $RegleParefeu"
} else {
    New-NetFirewallRule -DisplayName $RegleParefeu -Direction Inbound -Protocol TCP -LocalPort 8080, 7070 -RemoteAddress '100.64.0.0/10' -Action Allow | Out-Null
    Write-Host "  regle creee : $RegleParefeu (TCP 8080 et 7070, depuis 100.64.0.0/10 = Tailscale)"
}

# ---------------------------------------------------------------- Controle final
Write-Titre 'Controle'
$check = Join-Path $Depot 'deploy\vm4\check-install.ps1'
if (Test-Path $check) { & powershell -NoProfile -ExecutionPolicy Bypass -File $check -DossierCamunda $DossierCamunda } else { Write-Host '  check-install.ps1 introuvable (git pull ?)' -ForegroundColor Yellow }
